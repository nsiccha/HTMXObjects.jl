# Kept parts: `send_ahead(content; keep=true)` (snag `streamed-plain-t-d79feb34`,
# design decision `1clw4yg`). A kept part is the beginning of its route's
# answer. A Markdown read on a live connection gets each part the moment it is
# kept and the returned value's answer after them, in one chunked response;
# every other reader gets the same answer whole.

@testmodule KeptFixtures begin
    using HTMXObjects, HTTP, Sockets, Treebars
    import HTMXObjects: h
    import CodecZlib

    export KeptApp, reset_kept!, release!, release_all!, runs, raw_get, until_body,
        response_parts, gunzip_prefix, text_of, closed

    const kept_lock = ReentrantLock()
    const GATES = Dict{String,Base.Event}()
    const RUNS = Dict{String,Int}()

    gate(key) = lock(() -> get!(Base.Event, GATES, key), kept_lock)
    release!(key) = notify(gate(key))
    # Every route still waiting, so `terminate()` does not wait for it: an item
    # that fails before releasing its gate ends instead of hanging.
    release_all!() = lock(() -> foreach(notify, values(GATES)), kept_lock)
    hit!(key) = lock(() -> (RUNS[key] = get(RUNS, key, 0) + 1), kept_lock)
    runs(key) = lock(() -> get(RUNS, key, 0), kept_lock)
    reset_kept!() = lock(() -> (empty!(GATES); empty!(RUNS)), kept_lock)

    # The KB's retire check, reduced: cheap lines at once, the slow line when
    # its gate opens.
    function status_lines(key)
        hit!(key)
        send_ahead("## Status of $key\n\n- cheap line one\n- cheap line two\n"; keep=true)
        send_ahead(h.p("a node part for $key"); keep=true)
        wait(gate(key))
        "- slow line for $key\n"
    end

    @htmx struct KeptApp
        "Cheap lines first, the slow line after"
        @fresh @get kept_status(; key::String) = status_lines(key)
        "The same, memoized"
        @get kept_memo(; key::String) = status_lines(key)
        "Fails after its first part"
        @fresh @get kept_fails(; key::String) = begin
            send_ahead("cheap line before the failure"; keep=true)
            wait(gate(key))
            error("the slow read failed for $key")
        end
        "Refuses before its first part"
        @fresh @get kept_refused() = throw(CallerFault(409, "refused before any part"))
        "Keeps nothing"
        @get kept_none() = "just the answer\n"
        "Keeps a part from a task it waits for, between progress phases"
        @fresh @get kept_phased() = begin
            @progress "Cheap"
            wait(Threads.@spawn send_ahead("kept from a task"; keep=true))
            @progress "Slow"
            "after the phases"
        end
        "Returns a finished response after a kept part"
        @fresh @get kept_finalized() = begin
            send_ahead("a part"; keep=true)
            HTTP.Response(200, "finished")
        end
    end

    # A GET on a raw connection, so the test sees each byte as the server
    # writes it, framing included. `received()` is everything so far.
    function raw_get(port, target; headers=Pair{String,String}[])
        sock = Sockets.connect("127.0.0.1", port)
        head = join(("$k: $v\r\n" for (k, v) in headers), "")
        write(sock, "GET $target HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n$(head)\r\n")
        buffer = UInt8[]
        buffer_lock = ReentrantLock()
        reader = @async try
            while true
                chunk = readavailable(sock)
                isempty(chunk) && eof(sock) && break
                lock(() -> append!(buffer, chunk), buffer_lock)
            end
        catch err
            err isa Base.IOError || err isa EOFError || rethrow()
        end
        received() = lock(() -> copy(buffer), buffer_lock)
        (; sock, received, reader)
    end

    function crlf(bytes, from)
        for i in from:length(bytes)-1
            bytes[i] == 0x0d && bytes[i+1] == 0x0a && return i
        end
        nothing
    end

    # The status line, the headers (lowercase names), the body decoded from its
    # chunks so far and whether the terminating chunk arrived; a body with a
    # Content-Length is returned as it is, `ended` when all of it arrived.
    function response_parts(raw::Vector{UInt8})
        stop = nothing
        for i in 1:length(raw)-3
            raw[i:i+3] == UInt8['\r', '\n', '\r', '\n'] && (stop = i; break)
        end
        stop === nothing && return nothing
        lines = split(String(raw[1:stop-1]), "\r\n")
        status = parse(Int, split(lines[1])[2])
        headers = Dict(lowercase(strip(k)) => strip(v) for (k, v) in
            (split(line, ':'; limit=2) for line in lines[2:end]))
        rest = raw[stop+4:end]
        if get(headers, "transfer-encoding", "") != "chunked"
            n = parse(Int, get(headers, "content-length", "-1"))
            return (; status, headers, body=rest, chunked=false, ended=length(rest) == n)
        end
        body = UInt8[]
        i = 1
        while true
            j = crlf(rest, i)
            j === nothing && return (; status, headers, body, chunked=true, ended=false)
            size = parse(Int, String(rest[i:j-1]); base=16)
            size == 0 && return (; status, headers, body, chunked=true, ended=true)
            j + 1 + size <= length(rest) ||
                return (; status, headers, body, chunked=true, ended=false)
            append!(body, rest[j+2:j+1+size])
            i = j + 2 + size + 2
        end
    end

    # The response so far once `test(response)` holds, or an error naming what
    # had arrived when `timeout` passed.
    function until_body(test, stream; timeout=30.0)
        seen = Ref{Any}(nothing)
        timedwait(timeout; pollint=0.01) do
            seen[] = response_parts(stream.received())
            seen[] !== nothing && test(seen[])
        end === :ok || error("the response never matched; it was:\n" *
            String(stream.received()))
        seen[]
    end

    # Wait for the server to close the connection.
    closed(stream; timeout=30.0) =
        timedwait(() -> istaskdone(stream.reader), timeout; pollint=0.01) === :ok ||
            error("the server never closed the connection; it sent:\n" * String(stream.received()))

    # The text a gzip stream decodes to so far: everything up to its last
    # flush, also when it has no end yet.
    # A response body as text: bytes on a raw connection, a `String` or bytes
    # from `dispatch` (HTTP.jl 2 keeps a buffered body as it was given).
    text_of(body::AbstractVector{UInt8}) = String(copy(body))
    text_of(body::AbstractString) = String(body)
    text_of(r::HTTP.Response) = text_of(r.body)

    function gunzip_prefix(bytes::Vector{UInt8})
        stream = CodecZlib.GzipDecompressorStream(IOBuffer(bytes))
        out = UInt8[]
        try
            while !eof(stream)
                push!(out, read(stream, UInt8))
            end
        catch err
            # A stream without its end yet: what came before it was decoded.
            err isa CodecZlib.ZlibError || err isa EOFError || rethrow()
        end
        String(out)
    end
end

@testitem "send_ahead(content; keep=true) needs a route computation, and blocks join with one blank line" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: _keeping_parts, _KeptAnswer, _md_block

    # Outside a route there is no answer to keep a part for.
    @test_throws ArgumentError send_ahead("lost"; keep=true)
    @test_throws ArgumentError send_ahead(() -> "lost"; keep=true)
    # A route computation that keeps nothing returns its value as it is.
    @test _keeping_parts(() -> 42) === 42
    kept = _keeping_parts() do
        send_ahead("first"; keep=true)
        send_ahead(() -> "second"; keep=true)
        :value
    end
    @test kept isa _KeptAnswer
    @test collect(kept) == ["first", "second", :value]
    # A part kept after the route answered has no answer to go to.
    late = Ref{Any}()
    _keeping_parts() do
        late[] = HTMXObjects._KEPT_PARTS[]
        nothing
    end
    @test_throws ArgumentError HTMXObjects._add_kept_part!(late[], "late")

    # One blank line between blocks, whatever newlines a block ends with; an
    # empty block adds nothing.
    function joined(blocks)
        io, n = IOBuffer(), -1
        for b in blocks
            text, n = _md_block(n, b)
            print(io, text)
        end
        String(take!(io))
    end
    @test joined(["a", "b"]) == "a\n\nb"
    @test joined(["a\n", "b\n"]) == "a\n\nb\n"
    @test joined(["a\n\n", "", "b"]) == "a\n\nb"
    @test joined(["a\n\n\n", "b"]) == "a\n\n\nb"
    @test joined(["", "a"]) == "a"

    # Only a Markdown read on a live connection streams: not a HEAD, not an
    # HTML read, not an `?error` read, not one without a connection.
    import HTMXObjects: _kept_stream_request
    live(method, target) = (r = HTTP.Request(method, target); r.context[:stream] = :live; r)
    @test _kept_stream_request(live("GET", "/r?plain"))
    @test _kept_stream_request(live("GET", "/r?markdown"))
    @test !_kept_stream_request(live("HEAD", "/r?plain"))
    @test !_kept_stream_request(live("GET", "/r"))
    @test !_kept_stream_request(live("GET", "/r?plain&error"))
    @test !_kept_stream_request(HTTP.Request("GET", "/r?plain"))
end

@testitem "a Markdown read streams kept parts before the slow part, and every other reader gets the same answer" setup=[HTMXOTestImports, HTMXOTestPorts, KeptFixtures] tags=[:integration, :server] begin
    reset_kept!()
    # One retained root, so a memoized route's value outlives its request.
    route!(KeptApp(); root_provider=RootProvider(scope=:job, key=_ -> "shared",
        retention=RootRetention(max_entries=4, ttl=600)))
    port = free_port()
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing)
    try
        # The cheap lines arrive while the slow line still waits, with the
        # status and headers; the slow line follows when it is ready.
        stream = raw_get(port, "/kept_status?key=a&plain")
        early = until_body(r -> contains(text_of(r.body), "a node part for a"), stream)
        @test early.status == 200
        @test early.chunked && !early.ended
        @test early.headers["content-type"] == "text/markdown; charset=utf-8"
        @test !haskey(early.headers, "content-length")
        @test runs("a") == 1
        @test !contains(text_of(early.body), "slow line")
        release!("a")
        streamed = until_body(r -> r.ended, stream)
        text = String(copy(streamed.body))
        @test startswith(text, "## Status of a\n\n- cheap line one\n- cheap line two\n\na node part for a")
        @test endswith(text, "\n\n- slow line for a\n")
        closed(stream)

        # Every reader that cannot stream gets the same answer whole.
        markdown = dispatch(:GET, "/kept_status?key=a&plain")
        @test markdown.status == 200
        @test text_of(markdown) == text
        @test HTTP.header(markdown, "Content-Type") == "text/markdown; charset=utf-8"
        for headers in (Pair{String,String}[], ["HX-Request" => "true"])
            html = text_of(dispatch(:GET, "/kept_status?key=a"; headers))
            @test contains(html, "cheap line one")
            @test contains(html, "a node part for a")
            @test contains(html, "slow line for a")
            @test findfirst("cheap line one", html)[1] < findfirst("slow line for a", html)[1]
        end
        exported = dispatch(:GET, "/kept_status?key=a"; static=StaticExport())
        @test exported.status == 200
        @test contains(text_of(exported), "a node part for a")
        @test contains(text_of(exported), "slow line for a")
        exported_md = dispatch(:GET, "/kept_status?key=a&plain"; static=StaticExport())
        @test text_of(exported_md) == text
        # An htmx read whose answer is ready within the grace period.
        swapped = String(HTTP.get("http://127.0.0.1:$port/kept_status?key=a",
            ["HX-Request" => "true"]; retry=false).body)
        @test contains(swapped, "cheap line two") && contains(swapped, "slow line for a")
        @test !contains(swapped, "treebar-poller-inner")

        # A memoized route keeps its parts with its value: the first reader
        # streams them, a later one gets the same bytes from the cache.
        stream = raw_get(port, "/kept_memo?key=m&plain")
        until_body(r -> contains(text_of(r.body), "cheap line two"), stream)
        release!("m")
        first_read = until_body(r -> r.ended, stream)
        cached = HTTP.get("http://127.0.0.1:$port/kept_memo?key=m&plain"; retry=false)
        @test text_of(cached) == text_of(first_read.body)
        @test HTTP.header(cached, "Content-Length") == string(ncodeunits(text_of(cached)))
        @test runs("m") == 1

        # A route that keeps nothing answers as before: whole, with its length.
        stream = raw_get(port, "/kept_none?plain")
        none = until_body(r -> r.ended, stream)
        @test none.status == 200 && !none.chunked
        @test String(copy(none.body)) == text_of(dispatch(:GET, "/kept_none?plain"))

        # Parts kept from a task the route waits for, between inline progress
        # phases.
        phased = String(HTTP.get("http://127.0.0.1:$port/kept_phased?plain"; retry=false).body)
        @test startswith(phased, "kept from a task\n\nafter the phases")
    finally
        release_all!()
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
end

@testitem "a streamed answer is gzipped as one stream, flushed per part" setup=[HTMXOTestImports, HTMXOTestPorts, KeptFixtures] tags=[:integration, :server] begin
    import CodecZlib

    reset_kept!()
    route!(KeptApp())
    port = free_port()
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing)
    try
        stream = raw_get(port, "/kept_status?key=g&plain"; headers=["Accept-Encoding" => "gzip"])
        early = until_body(r -> contains(gunzip_prefix(r.body), "a node part for g"), stream)
        @test early.headers["content-encoding"] == "gzip"
        @test early.headers["vary"] == "Accept-Encoding"
        @test !contains(gunzip_prefix(early.body), "slow line")
        release!("g")
        done = until_body(r -> r.ended, stream)
        text = String(transcode(CodecZlib.GzipDecompressor, done.body))
        @test text == text_of(dispatch(:GET, "/kept_status?key=g&plain"))
        @test endswith(text, "- slow line for g\n")

        # Without gzip in Accept-Encoding the stream is plain, and says it varies.
        stream = raw_get(port, "/kept_status?key=g&plain")
        plain = until_body(r -> r.ended, stream)
        @test !haskey(plain.headers, "content-encoding")
        @test plain.headers["vary"] == "Accept-Encoding"
        @test String(copy(plain.body)) == text
    finally
        release_all!()
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
end

@testitem "a failure after the first part is recorded, written last and leaves the body unterminated" setup=[HTMXOTestImports, HTMXOTestPorts, KeptFixtures] tags=[:integration, :server] begin
    import CodecZlib

    reset_kept!()
    route!(KeptApp())
    port = free_port()
    operation_log = HTMXObjects.OPERATION_LOG[]
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        serve(; port, async=true, access_log=nothing, operation_log=nothing)
        try
            stream = raw_get(port, "/kept_fails?key=f&plain")
            until_body(r -> contains(text_of(r.body), "cheap line before the failure"), stream)
            release!("f")
            closed(stream)   # the server closes the connection
            cut = response_parts(stream.received())
            @test cut.status == 200
            @test cut.chunked && !cut.ended
            text = String(copy(cut.body))
            @test startswith(text, "cheap line before the failure\n\n")
            logs = filter(endswith(".log"), readdir(dir))
            @test length(logs) == 1
            uid = first(splitext(only(logs)))
            @test contains(read(joinpath(dir, only(logs)), String), "the slow read failed for f")
            @test contains(text, uid)

            # Gzipped, the stream has no trailer either, so a decoder reports
            # it truncated; what it decodes holds the part and the failure.
            stream = raw_get(port, "/kept_fails?key=f&plain"; headers=["Accept-Encoding" => "gzip"])
            closed(stream)
            gz = response_parts(stream.received())
            @test gz.headers["content-encoding"] == "gzip" && !gz.ended
            @test_throws Exception transcode(CodecZlib.GzipDecompressor, gz.body)
            @test startswith(gunzip_prefix(gz.body), "cheap line before the failure\n\n")

            # A failure before the first part is the ordinary error answer,
            # with its status.
            refused = HTTP.get("http://127.0.0.1:$port/kept_refused?plain";
                retry=false, status_exception=false)
            @test refused.status == 409
            @test contains(String(refused.body), "refused before any part")
            # A finished response after a kept part is refused, before it starts.
            finalized = dispatch(:GET, "/kept_finalized?plain")
            @test finalized.status == 500
            @test contains(read(joinpath(dir, HTTP.header(finalized, "X-HTMXO-Error-Id") * ".log"), String),
                "must return content to follow them")
            # The server still answers after a cut.
            @test HTTP.get("http://127.0.0.1:$port/kept_none?plain"; retry=false).status == 200
        finally
            release_all!()
            terminate()
            HTMXObjects.ERROR_DIR[] = old_dir
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end

@testitem "a @queued route's parts kept in the worker stream to the reader, and its memoized answer keeps them" setup=[HTMXOTestImports, HTMXOTestPorts, KeptFixtures, WorkerAppFixtures] tags=[:integration, :workers] begin
    import HTMXObjects: _clear_operation_polls!

    if !HTMXObjects._has_queue_workers()
        @test_skip "DynamicObjects before 0.5.7: no worker executor"
    else
        _clear_operation_polls!()
        route!(WorkerApp.App(); root_provider=RootProvider(scope=:job, key=_ -> "kept",
            retention=RootRetention(max_entries=4, ttl=600)))
        port = free_port()
        operation_log = HTMXObjects.OPERATION_LOG[]
        try
            configure_job_queue!(; workers=1)
            serve(; port, async=true, access_log=nothing, operation_log=nothing)
            gate = tempname()
            # A cold worker loads HTMXObjects and the fixture package first.
            stream = raw_get(port, "/kept?gate=$(gate)&plain")
            early = until_body(r -> contains(text_of(r.body), "kept-part pid="), stream;
                timeout=240.0)
            pid = parse(Int, match(r"kept-part pid=(\d+)", text_of(early.body)).captures[1])
            @test pid != getpid()
            @test early.chunked && !early.ended
            @test !contains(text_of(early.body), "kept-done")
            touch(gate)
            text = String(copy(until_body(r -> r.ended, stream; timeout=60.0).body))
            @test startswith(text, "kept-part pid=$(pid)\n\n")
            @test contains(text, "kept-done pid=$(pid)")
            # The memoized value came back from the worker with its part.
            again = dispatch(:GET, "/kept?gate=$(gate)&plain")
            @test text_of(again) == text
        finally
            @isdefined(gate) && touch(gate)
            terminate()
            configure_job_queue!(; workers=0, worker_stall=Inf)
            _clear_operation_polls!()
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end
