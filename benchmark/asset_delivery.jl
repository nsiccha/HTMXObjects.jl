# Run from a test consumer env: julia --project=<env> benchmark/asset_delivery.jl
# Synthetic KB-style shell only; never contacts a deployed app or loads KB state.
# Baseline drops the encoding hint after the handler, exercising the unchanged
# per-request CodecZlib path. Paired samples share process, bytes and versions.
using HTMXObjects, Treebars, Sockets, SHA
const H = HTMXObjects
const HTTP = H.HTTP

function report(label, trials)
    times = sort([t.time for t in trials])
    bytes = sort([t.bytes for t in trials])
    println(label, " median_ms=", 1000times[cld(length(times), 2)],
        " min_ms=", 1000first(times), " max_ms=", 1000last(times),
        " median_alloc=", bytes[cld(length(bytes), 2)])
end

function asset_delivery_benchmark(; samples=21)
    println("Julia=", VERSION, " HTMXObjects=", Base.pkgversion(H),
        " HTTP=", Base.pkgversion(HTTP), " CodecZlib=", Base.pkgversion(H.CodecZlib),
        " Treebars=", Base.pkgversion(Treebars),
        " DynamicObjects=", Base.pkgversion(H.DynamicObjects))
    @assert Base.get_extension(H, :HTMXObjectsTreebarsExt) !== nothing
    # Full content: table rows, a draft control, a disclosure and a shared PDF
    # panel, like the surrounding controls of KB's inline detail surfaces.
    content = h.main(h.h1("Synthetic work queue"),
        h.textarea("Keep this draft"; id="draft"),
        master_detail_table(["Item", "Status"], 1:100; key=string,
            master=i -> h.tr(h.td("Item $i"), h.td("Open")),
            detail=i -> h.p("Complete detail $i")),
        pdf_overlay(pdf_panel(Any[]; id="bench-pdf")))
    page(runtime) = htmx(content; assets="/bench-vendor", runtime,
        extra_head=(sortable_table_styles(),), title="Synthetic queue")
    inline = repr("text/html", page(:inline))
    linked = repr("text/html", page(:linked))
    gzip(s) = transcode(H.CodecZlib.GzipCompressor, codeunits(s))
    println("shell inline_bytes=", sizeof(inline), " inline_gzip=", length(gzip(inline)),
        " linked_bytes=", sizeof(linked), " linked_gzip=", length(gzip(linked)))
    vendorfiles("bench-vendor")
    # KaTeX and Prism URLs in inert templates are fetched only on demand.
    # This fixture has neither math nor code, so exclude those templates.
    eager = replace(linked, r"<template\b[^>]*>.*?</template>"s => "")
    urls = unique([m.captures[1] for m in eachmatch(r"(?:src|href)=\"(/bench-vendor/[^\"]+)\"", eager)])
    assets = [(url, dispatch(:GET, url)) for url in urls]
    println("linked_requests=", length(urls),
        " asset_identity_bytes=", sum(length(H._buffered_bytes(r.body)) for (_, r) in assets))

    # Both paths include fresh response/body construction and the shared
    # negotiation/header logic. No timing includes route compilation.
    runtime = [H._runtime_asset(n) for n in H._available_runtime_names()]
    function cycle(cached)
        total = 0
        for asset in runtime
            req = HTTP.Request("GET", "/htmxo/" * asset.file,
                ["Accept-Encoding" => "gzip"])
            r = H._vendor_file_response(req, asset.file,
                cached ? asset.encoding : asset.text, asset.version, [])
            total += length(H._buffered_bytes(H._compress_buffered(req, r).body))
        end
        total
    end
    # Compile both branches before measuring the first actual encoding. This
    # reset is confined to this standalone benchmark's private process.
    cycle(false); cycle(true)
    for asset in runtime
        lock(asset.encoding.lock) do
            asset.encoding.gzip[] = nothing
        end
    end
    cold = @timed cycle(true)
    @assert cycle(false) == cold.value
    println("first_encoded_cycle_ms=", 1000cold.time,
        " first_encoded_cycle_alloc=", cold.bytes,
        " retained_gzip_bytes=", sum(a.encoding.gzip[] === nothing ? 0 : sizeof(a.encoding.gzip[]) for a in runtime))
    cycle(false); cycle(true)
    before = []; after = []
    for i in 1:samples
        for cached in (isodd(i) ? (false, true) : (true, false))
            push!(cached ? after : before, @timed cycle(cached))
        end
    end
    report("asset_cycle_baseline", before)
    report("asset_cycle_cached", after)

    # Real serve() transport for the shell's eager script/style resources,
    # requested sequentially with a warm server. These times exclude browser
    # parsing/layout and are not an end-to-end page-load measurement.
    function baseline_middleware(handler)
        req -> begin
            r = handler(req)
            HTTP.header(req, "X-Benchmark-Baseline", "") == "1" &&
                pop!(req.context, :htmxo_asset_encoding, nothing)
            r
        end
    end
    listener = listen(ip"127.0.0.1", 0)
    port = Int(getsockname(listener)[2]); close(listener)
    serve(; port, async=true, access_log=nothing, middleware=[baseline_middleware])
    function wire(cached; verify=false)
        total = 0
        for (url, original) in assets
            r = HTTP.get("http://127.0.0.1:$port$url",
                ["Accept-Encoding" => "gzip", "X-Benchmark-Baseline" => (cached ? "0" : "1")];
                decompress=false, retry=false)
            bytes = Vector{UInt8}(H._buffered_bytes(r.body))
            total += length(bytes)
            if verify
                decoded = HTTP.header(r, "Content-Encoding", "") == "gzip" ?
                    transcode(H.CodecZlib.GzipDecompressor, bytes) : bytes
                @assert decoded == H._buffered_bytes(original.body)
                @assert parse(Int, HTTP.header(r, "Content-Length")) == length(bytes)
                @assert HTTP.header(r, "Cache-Control") == "public, max-age=31536000, immutable"
            end
        end
        total
    end
    try
        @assert wire(false; verify=true) == wire(true; verify=true)
        println("asset_wire_bytes=", wire(true), " linked_shell_sha256=", bytes2hex(sha256(linked)))
        empty!(before); empty!(after)
        for i in 1:samples
            for cached in (isodd(i) ? (false, true) : (true, false))
                push!(cached ? after : before, @timed wire(cached))
            end
        end
        report("http_asset_cycle_baseline", before)
        report("http_asset_cycle_cached", after)
    finally
        terminate()
    end
end

asset_delivery_benchmark()
