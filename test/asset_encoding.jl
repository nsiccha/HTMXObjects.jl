using TestItemRunner

@testitem "asset encodings are lazy, shared and guarded by the final response bytes" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: _AssetEncoding, _vendor_file_response, _compress_buffered, _buffered_bytes
    text = repeat("const message = 'asset with Unicode λ and full content';\n", 100)
    asset = _AssetEncoding(text)
    request(accept="gzip"; method="GET", headers=[]) =
        HTTP.Request(method, "/asset.js?v=one", ["Accept-Encoding" => accept, headers...])
    response(req; headers=[]) = _vendor_file_response(req, "asset.js", asset, "one", headers)
    body(r) = Vector{UInt8}(_buffered_bytes(r.body))
    decoded(r) = String(transcode(HTMXObjects.CodecZlib.GzipDecompressor, body(r)))

    # A client that also lists zstd gets the retained gzip; one that admits only
    # zstd gets a frame of its own, and nothing is retained for it.
    let only_zstd = request("zstd"), retained = _AssetEncoding(asset.text)
        respond(req) = _compress_buffered(req, _vendor_file_response(req, "asset.js", retained, "one", []))
        r = respond(only_zstd)
        @test HTTP.header(r, "Content-Encoding") == "zstd"
        @test String(transcode(HTMXObjects.CodecZstd.ZstdDecompressor, body(r))) == asset.text
        @test retained.gzip[] === nothing
        r = respond(request("gzip, deflate, br, zstd"))
        @test HTTP.header(r, "Content-Encoding") == "gzip"
        @test decoded(r) == asset.text
        @test retained.gzip[] isa String
    end

    # Route construction and identity/conditional requests do no compression.
    @test asset.gzip[] === nothing
    for accept in ("", "br", "gzip;q=0")
        req = request(accept)
        r = _compress_buffered(req, response(req))
        @test String(body(r)) == text
        @test HTTP.header(r, "Vary") == "Accept-Encoding"
        @test !HTTP.hasheader(r, "Content-Encoding")
        @test asset.gzip[] === nothing
    end
    req = request(; headers=["If-None-Match" => "W/\"one\""])
    r = _compress_buffered(req, response(req))
    @test r.status == 304
    @test isempty(body(r))
    @test asset.gzip[] === nothing
    for headers in (["Cache-Control" => "no-transform"], ["Content-Encoding" => "br"])
        local req = request()
        original = response(req; headers)
        @test _compress_buffered(req, original) === original
        @test asset.gzip[] === nothing
    end

    # Every reader receives the same encoding, but fresh response headers.
    function fetch_asset()
        req = request()
        _compress_buffered(req, response(req))
    end
    results = fetch.([Threads.@spawn fetch_asset() for _ in 1:8])
    encoding = asset.gzip[]
    @test encoding isa String
    for r in results
        @test decoded(r) == text
        @test body(r) == codeunits(encoding)
        @test HTTP.header(r, "ETag") == "W/\"one\""
        @test HTTP.header(r, "Cache-Control") == "public, max-age=31536000, immutable"
    end
    HTTP.setheader(results[1], "X-Reader" => "one")
    @test !HTTP.hasheader(fetch_asset(), "X-Reader")
    @test asset.gzip[] === encoding

    # Middleware may edit a writable file body in place, replace the whole
    # body, or return an unrelated response. The hint never overrides it.
    req = request()
    original = response(req)
    bytes = _buffered_bytes(original.body)
    bytes[1] = UInt8('X')
    @test decoded(_compress_buffered(req, original)) == "X" * text[2:end]
    replacement = repeat("request-dependent replacement\n", 200)
    r = HTTP.Response(200, ["Content-Type" => "text/javascript"], replacement)
    @test decoded(_compress_buffered(req, r)) == replacement
    @test asset.gzip[] === encoding
    @test decoded(fetch_asset()) == text

    # Different content gets its own representation even at the same path.
    newer = _AssetEncoding(replacement)
    req = request()
    r = _vendor_file_response(req, "asset.js", newer, "two", [])
    @test decoded(_compress_buffered(req, r)) == replacement
    @test HTTP.header(r, "Cache-Control") == "no-cache"
    @test newer.gzip[] !== encoding

    # Remember a non-shrinking result without keeping an inflated copy.
    noise = String(rand(Random.MersenneTwister(44), UInt8, 4096))
    incompressible = _AssetEncoding(noise)
    for _ in 1:2
        local req = request()
        local r = _vendor_file_response(req, "asset.js", incompressible, "one", [])
        r = _compress_buffered(req, r)
        @test String(body(r)) == noise
        @test !HTTP.hasheader(r, "Content-Encoding")
        @test incompressible.gzip[] == ""
    end
end

@testitem "runtime encoding follows the installed extension provider" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: _polling_page_assets_impl, _runtime_asset,
        _vendor_file_response, _compress_buffered, _buffered_bytes
    original = _polling_page_assets_impl[]
    provider(text) = () -> (h.style(Raw("body {}")), h.script(Raw(text)))
    try
        for text in (repeat("/* first provider */", 100), repeat("/* changed provider */", 100))
            _polling_page_assets_impl[] = provider(text)
            asset = _runtime_asset(:treebars_script)
            @test asset.encoding.text === asset.text
            req = HTTP.Request("GET", "/htmxo/treebars_script.js", ["Accept-Encoding" => "gzip"])
            response = _vendor_file_response(req, asset.file, asset.encoding, asset.version, [])
            encoded = _compress_buffered(req, response)
            @test String(transcode(HTMXObjects.CodecZlib.GzipDecompressor,
                Vector{UInt8}(_buffered_bytes(encoded.body)))) == text
        end
    finally
        _polling_page_assets_impl[] = original
    end
end

@testitem "vendor and runtime encodings reach serve unchanged and respect middleware" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    using Treebars
    import HTMXObjects: _buffered_bytes, _runtime_asset
    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing
    vendorfiles("encoded-assets")
    # Change bytes after the vendor handler, where application middleware runs.
    function change_asset(handler)
        req -> begin
            r = handler(req)
            if contains(req.target, "changed=1")
                r.body = Vector{UInt8}(repeat("middleware owns the final body\n", 100))
            end
            r
        end
    end
    port = free_port()
    serve(; port, async=true, access_log=nothing, middleware=[change_asset])
    try
        for path in ("htmx.min.js", "htmxo/table_runtime.js", "htmxo/treebars_script.js")
            url = "http://127.0.0.1:$port/encoded-assets/$path"
            identity = HTTP.get(url; decompress=false, retry=false)
            expected = Vector{UInt8}(_buffered_bytes(identity.body))
            for _ in 1:2
                r = HTTP.get(url, ["Accept-Encoding" => "gzip"]; decompress=false, retry=false)
                @test r.status == 200
                @test HTTP.header(r, "Content-Encoding") == "gzip"
                @test parse(Int, HTTP.header(r, "Content-Length")) == length(_buffered_bytes(r.body))
                @test transcode(HTMXObjects.CodecZlib.GzipDecompressor,
                    Vector{UInt8}(_buffered_bytes(r.body))) == expected
            end
            r = HTTP.get(url * "?changed=1", ["Accept-Encoding" => "gzip"]; decompress=false, retry=false)
            @test String(transcode(HTMXObjects.CodecZlib.GzipDecompressor,
                Vector{UInt8}(_buffered_bytes(r.body)))) == repeat("middleware owns the final body\n", 100)
        end
        # In-process dispatch remains unencoded, even after the wire cache warms.
        r = dispatch(:GET, "/encoded-assets/htmxo/table_runtime.js";
            headers=["Accept-Encoding" => "gzip"])
        @test !HTTP.hasheader(r, "Content-Encoding")
        @test String(r.body) == _runtime_asset(:table_runtime).text
    finally
        terminate()
    end
    port = free_port()
    serve(; port, async=true, access_log=nothing, compress=false)
    try
        r = HTTP.get("http://127.0.0.1:$port/encoded-assets/htmxo/table_runtime.js",
            ["Accept-Encoding" => "gzip"]; decompress=false, retry=false)
        @test !HTTP.hasheader(r, "Content-Encoding")
        @test String(r.body) == _runtime_asset(:table_runtime).text
    finally
        terminate()
    end
end
