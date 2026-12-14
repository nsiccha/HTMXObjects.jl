using TestItemRunner

@testitem "a service front claims each request for one service, from a whole application's plan or a composed one" setup=[HTMXOTestImports] tags=[:unit] begin
    if pkgversion(HTTP) < v"2"
        @test_skip "ServiceFront requires HTTP.jl 2"
    else
    @htmx struct FrontClaimWriter
        @get status() = "ok"
        @post append(; value::Int) = string(value)
    end
    @htmx struct FrontClaimReader
        @get forecast(; scale::Int=1) = string(scale)
        @get rows(id::Int) = string(id)
        @get unlisted() = "?"
        @sse ticks() = "done"
    end
    @htmx struct FrontClaimWhole
        @get status() = "ok"
        @post append(; value::Int) = string(value)
        @get forecast(; scale::Int=1) = string(scale)
        @get rows(id::Int) = string(id)
        @get unlisted() = "?"
        @sse ticks() = "done"
    end
    whole = service_plan(FrontClaimWhole, [ServiceSlice(:writer; routes=[:status, :append]),
        ServiceSlice(:reader; routes=[:forecast, :rows, :ticks])])
    composed = service_plan([service_manifest(FrontClaimWriter; name=:writer, routes=[:status, :append]),
        service_manifest(FrontClaimReader; name=:reader, routes=[:forecast, :rows, :ticks],
            internal=[:unlisted])])
    @test composed.root === nothing
    for plan in (whole, composed)
        front = ServiceFront(plan; default=:writer, token="token", contract="v1",
            targets=Dict(:writer => "http://127.0.0.1:1", :reader => "http://127.0.0.1:2"))
        claimed(method, target) = first(HTMXObjects._front_claim(front, HTTP.Request(method, target)))
        claim(method, target) = claimed(method, target).service
        # A route goes to the service listing it, a wrong method to the
        # path's service (its 405), anything else to the default (its 404).
        @test claim("GET", "/forecast?scale=2") === :reader
        @test claim("HEAD", "/rows/3") === :reader
        @test claim("PUT", "/rows/3") === :reader
        @test claim("POST", "/append") === :writer
        @test claim("GET", "/append") === :writer
        @test claim("GET", "/unlisted") === :writer
        @test claim("GET", "/no/such/page") === :writer
        # The front compresses an event stream itself (see `drain_front!`).
        @test claim("GET", "/ticks") === :reader && claimed("GET", "/ticks").events
        @test !claimed("GET", "/rows/3").events
        @test occursin("ServiceFront(", sprint(show, front))
    end
    end
end

@testitem "a service front matches raw path ids and forwards the target byte for byte" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:unit, :server] begin
    if pkgversion(HTTP) < v"2"
        @test_skip "ServiceFront requires HTTP.jl 2"
    else
    @htmx struct FrontRawIds
        @get status() = "ok"
        @get item(id::String) = id
    end
    plan = service_plan(FrontRawIds, [ServiceSlice(:writer; routes=[:status]),
        ServiceSlice(:reader; routes=[:item])])
    # Each backend echoes the target it received, so a decoded or re-encoded
    # id shows as a changed target.
    echo(name) = req -> HTTP.Response(200, "$name $(req.target)")
    writer_port, reader_port, front_port = free_port(), free_port(), free_port()
    writer = HTTP.serve!(echo("writer"), "127.0.0.1", writer_port; verbose=false)
    reader = HTTP.serve!(echo("reader"), "127.0.0.1", reader_port; verbose=false)
    front = ServiceFront(plan; default=:writer, token="token", contract="v1",
        targets=Dict(:writer => "http://127.0.0.1:$writer_port",
                     :reader => "http://127.0.0.1:$reader_port"))
    try
        serve(front; port=front_port, async=true)
        relayed(target) = String(HTTP.request("GET", "http://127.0.0.1:$front_port$target";
            retry=false, status_exception=false).body)
        # Ids such as `repo:feature` and `<id>@<model>%25<host>` reach the
        # service as sent, so the service decodes them exactly once.
        for target in ("/item/repo:feature", "/item/a@b%25c", "/item/x%2541?q=%2F&r=a%20b")
            @test relayed(target) == "reader $target"
        end
        @test relayed("/no/such%2Fpage") == "writer /no/such%2Fpage"
    finally
        close(front)
        close(writer)
        close(reader)
    end
    end
end

@testitem "a service front answers a backend's connection reset as a refusal" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:unit, :server] begin
    using Sockets
    if pkgversion(HTTP) < v"2"
        @test_skip "ServiceFront requires HTTP.jl 2"
    else
    @htmx struct FrontReset
        @get status() = "ok"
    end
    plan = service_plan(FrontReset, [ServiceSlice(:writer; routes=[:status])])
    # The backend accepts each connection, leaves the request unread and
    # closes it: closing with unread input answers with a reset (RST), which
    # HTTP.jl raises as a `SystemError`, not as an `HTTP.HTTPError`.
    backend_port, front_port = free_port(), free_port()
    listener = listen(Sockets.localhost, backend_port)
    accepted = Threads.Atomic{Int}(0)
    backend = @async while isopen(listener)
        local connection = try
            accept(listener)
        catch
            break
        end
        Threads.atomic_add!(accepted, 1)
        @async (sleep(0.5); close(connection))
    end
    front = ServiceFront(plan; default=:writer, token="token", contract="v1",
        targets=Dict(:writer => "http://127.0.0.1:$backend_port"))
    refusal(response) = (response.status, HTTP.header(response, "X-HTMXO-Front-Status"),
        HTTP.header(response, "X-HTMXO-Front-Outcome"))
    request(method, headers=[], body=UInt8[]) = HTTP.request(method,
        "http://127.0.0.1:$front_port/reset", headers, body;
        retry=false, status_exception=false, request_timeout=30)
    try
        serve(front; port=front_port, async=true)
        # The request reached the backend, so an unsafe one may have run.
        @test refusal(request("POST", ["Content-Type" => "text/plain"], "text")) ==
            (502, "backend_gone", "unknown")
        @test refusal(request("GET")) == (503, "backend_gone", "known-clean")
        upgrade = ["Connection" => "Upgrade", "Upgrade" => "websocket",
            "Sec-WebSocket-Version" => "13", "Sec-WebSocket-Key" => "dGhlIHNhbXBsZSBub25jZQ=="]
        @test refusal(request("GET", upgrade)) == (503, "backend_gone", "known-clean")
        @test accepted[] >= 3
        counts = front_observations(front).services[1].front
        @test (counts.unknown, counts.known_clean) == (1, 2)
    finally
        close(front)
        close(listener)
        wait(backend)
    end
    end
end

@testitem "a service front gives writer and reader processes one address: routing, streams, read bounds, failures, live switch and drain" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    import JSON

    if pkgversion(HTTP) < v"2"
        @test_skip "ServiceFront requires HTTP.jl 2"
    else
    examples = joinpath(@__DIR__, "..", "examples", "service_slices")
    token = Random.randstring(32)
    root = mktempdir()
    children = []
    function launch(label, script, port, control, args; env=[])
        logfile = joinpath(control, "process.log")
        io = open(logfile, "w")
        command = `$(Base.julia_cmd()) --project=$(dirname(Base.active_project())) --threads=2,1 $(joinpath(examples, script)) $args`
        process = run(pipeline(addenv(command, "HTMXO_SERVICE_TOKEN" => token, env...), stdout=io, stderr=io); wait=false)
        child = (; label, process, port, control, logfile, io, url="http://127.0.0.1:$port")
        push!(children, child)
        child
    end
    function start_service(role; writer_url="")
        port = free_port()
        control = mktempdir(root; prefix=string(role) * "-")
        launch(string(role), "server.jl", port, control,
            filter(!isempty, [string(role), string(port), control, writer_url]))
    end
    function start_front(writer, reader)
        port = free_port()
        control = mktempdir(root; prefix="front-")
        launch("front", "front.jl", port, control, [string(port), control, writer.url, reader.url];
            env=["HTMXO_FRONT_READ_BOUND_S" => "2"])
    end
    function await_file(child, name; timeout=600)
        path = joinpath(child.control, name)
        status = timedwait(() -> isfile(path) || process_exited(child.process), timeout; pollint=0.05)
        status === :ok && isfile(path) || error("$(child.label) did not produce $name: " * read(child.logfile, String))
        path
    end
    ready(child) = JSON.parse(read(await_file(child, "ready.json"), String))
    release(child) = touch(joinpath(child.control, "release"))
    # Hold the next gated request, clearing markers earlier requests left.
    hold(child) = foreach(f -> rm(joinpath(child.control, f); force=true),
        ("release", "entered", "noting", "streaming"))
    function marked(child, marker; timeout=60)
        path = joinpath(child.control, marker)
        timedwait(() -> isfile(path), timeout; pollint=0.01) === :ok || error("$(child.label) never marked $marker")
        rm(path)
    end
    demo(actor) = ["X-Actor" => actor, "Accept" => "application/json"]
    streaming = ["X-Actor" => "demo"]
    form = ["Content-Type" => "application/x-www-form-urlencoded"]
    call(method, path; actor="demo", headers=[], body=UInt8[], timeout=120) =
        HTTP.request(method, front.url * path, vcat(demo(actor), headers), body;
            retry=false, status_exception=false, request_timeout=timeout)
    function json(response)
        response.status == 200 || error(string("status ", response.status, " ",
            HTTP.header(response, "X-HTMXO-Front-Status"), ": ", String(copy(response.body))))
        JSON.parse(String(response.body))
    end
    refusal(response) = (response.status, HTTP.header(response, "X-HTMXO-Front-Status"),
        HTTP.header(response, "X-HTMXO-Front-Outcome"))
    timed(f) = (started = time(); value = f(); (value, time() - started))
    # An event stream read as it arrives: `first` holds the text up to the
    # first event, `text` the whole text, or the error that ended the read.
    function follow(path)
        first, text = Channel{String}(1), Ref{Any}("")
        task = @async try
            HTTP.open("GET", front.url * path, streaming; retry=false, status_exception=false) do io
                HTTP.startread(io)
                seen, announced = "", false
                while !eof(io)
                    seen *= String(readavailable(io))
                    text[] = seen
                    if !announced && occursin("step 1 of", seen)
                        announced = true
                        put!(first, seen)
                    end
                end
            end
        catch err
            text[] = err
            rethrow()
        end
        (; first, text, task)
    end
    # What `task` puts in `channel`; its error, or a timeout, rather than waiting forever.
    function taken(channel, task; timeout=60)
        timedwait(() -> isready(channel) || istaskdone(task), timeout; pollint=0.01)
        isready(channel) && return take!(channel)
        istaskdone(task) && (fetch(task); error("the task ended without a value"))
        error("nothing arrived within $timeout s")
    end
    admin(path; fields=nothing, credentials=true) = HTTP.request(fields === nothing ? "GET" : "POST",
        front.url * "/__htmxobjects/front" * path,
        vcat(credentials ? ["X-HTMXO-Service-Token" => token, "X-HTMXO-Service-Contract" => "ordered-stream/v1"] : [],
            form, streaming),
        something(fields, UInt8[]); retry=false, status_exception=false)
    try
        writer = start_service(:writer)
        reader = start_service(:reader; writer_url=writer.url)
        spare = start_service(:reader; writer_url=writer.url)
        global front = start_front(writer, reader)
        writer_ready, reader_ready, spare_ready, front_ready = ready(writer), ready(reader), ready(spare), ready(front)
        # Compile each route once, directly, so the timed checks below measure the front.
        for child in (reader, spare)
            direct(method, path; body=UInt8[]) = HTTP.request(method, child.url * path,
                vcat(demo("demo"), form), body; retry=false, status_exception=false, request_timeout=600)
            release(child)
            for path in ("/status", "/forecast?scale=1", "/overlap?x=1", "/held", "/progress?steps=2&hold=true")
                @test direct("GET", path).status == 200
            end
            @test direct("POST", "/note?hold=true"; body="text=warm").status == 200
            @test HTTP.WebSockets.open(replace(child.url, "http" => "ws") * "/calibrated"; headers=streaming) do ws
                HTTP.WebSockets.send(ws, "1")
                String(HTTP.WebSockets.receive(ws))
            end == "1.5"
            hold(child)
        end

        # Routes go to the service that serves them; the reader's dispatch reaches the writer.
        @test json(call("POST", "/append?sequence=1&value=2"))["sequence"] == 1
        forecast = call("GET", "/forecast?scale=3")
        @test json(forecast) == Dict("sequence" => 1, "forecast" => 9.0, "actor" => "demo")
        @test HTTP.header(forecast, "X-HTMXO-Service-Generation") == reader_ready["generation"]
        @test json(call("GET", "/status"))["pid"] == reader_ready["pid"]
        @test HTTP.header(call("GET", "/forecast"; headers=["X-Request-ID" => "front-fixture"]), "X-Request-ID") == "front-fixture"
        @test call("GET", "/forecast"; actor="denied").status == 401
        # 404 and 405 are the services' own answers, as from the whole application.
        for path in ("/omitted", "/assess", "/no/such/page")
            response = call("GET", path)
            @test response.status == 404
            @test HTTP.header(response, "X-HTMXO-Front-Outcome") == ""
        end
        @test call("DELETE", "/append").status == 405
        @test call("PUT", "/forecast").status == 405
        noted = json(call("POST", "/note"; headers=vcat(form, ["X-Forwarded-For" => "203.0.113.7"]), body="text=hi"))
        @test noted["bytes"] == 2
        @test noted["forwarded_for"] == "203.0.113.7, 127.0.0.1"
        looped = call("GET", "/status"; headers=["X-HTMXO-Front" => front_ready["id"]])
        @test refusal(looped) == (508, "loop_detected", "known-clean")
        @test startswith(String(looped.body), "STATUS: loop_detected\n")

        # Streams: events arrive as they are written, request bodies stream, sockets relay.
        events = HTTP.request("GET", front.url * "/progress?steps=3", streaming; retry=false, request_timeout=60)
        @test startswith(HTTP.header(events, "Content-Type"), "text/event-stream")
        @test String(events.body) == join(["data: step $i of 3\n\n" for i in 1:3]) *
              "event: done\ndata: done\n\nevent: close\ndata: \n\n"
        hold(reader)
        streamed = follow("/progress?steps=3&hold=true")
        @test occursin("step 1 of 3", taken(streamed.first, streamed.task))
        marked(reader, "streaming")
        @test !istaskdone(streamed.task)
        release(reader)
        @test timedwait(() -> istaskdone(streamed.task), 60) === :ok
        @test streamed.text[] isa String && occursin("event: done", streamed.text[])
        hold(reader)
        chunked = Ref("")
        HTTP.open("POST", front.url * "/note", vcat(demo("demo"), form); retry=false) do io
            write(io, "text=")
            write(io, "x"^1000)
            HTTP.closewrite(io)
            HTTP.startread(io)
            chunked[] = String(read(io))
        end
        @test JSON.parse(chunked[])["bytes"] == 1000
        @test json(call("POST", "/note"; headers=form, body="text=" * "y"^(2 << 20)))["bytes"] == 2 << 20
        socket = HTTP.WebSockets.open(replace(front.url, "http" => "ws") * "/calibrated"; headers=streaming) do ws
            HTTP.WebSockets.send(ws, "2")
            answer = String(HTTP.WebSockets.receive(ws))
            close(ws, HTTP.WebSockets.CloseFrameBody(4001, "finished"))
            (answer, ws.closebody.code)
        end
        @test socket == ("3.0", 4001)

        # Read bounds: a safe read is cut at 2 s while nothing else is answered,
        # waits on while other requests are, and a caller's deadline is never extended.
        (cut, seconds) = timed(() -> call("GET", "/held"))
        @test refusal(cut) == (503, "read_timeout", "known-clean")
        @test HTTP.header(cut, "Retry-After") == "1"
        @test occursin("Waiting now:", String(cut.body))
        @test 1.5 < seconds < 6
        busy = Ref(true)
        traffic = @async while busy[]
            call("GET", "/overlap?x=1")
            sleep(0.1)
        end
        (deadline, seconds) = timed(() -> call("GET", "/held"; headers=["X-Read-Deadline-S" => "0.5"]))
        @test refusal(deadline) == (503, "read_deadline", "known-clean")
        @test seconds < 1.9
        releaser = @async (sleep(3.5); release(reader))
        (extended, seconds) = timed(() -> call("GET", "/held"))
        @test extended.status == 200 && 3 < seconds < 9
        busy[] = false
        wait(traffic)
        wait(releaser)
        hold(reader)
        releaser = @async (sleep(3); release(reader))
        (unsafe, seconds) = timed(() -> call("POST", "/note?hold=true"; headers=form, body="text=late"))
        @test unsafe.status == 200 && seconds > 2.5
        wait(releaser)
        hold(reader)

        # The front's monitor reads its own counts and every service's observations.
        @test call("GET", "/services/observations"; actor="denied").status == 401
        observed = json(call("GET", "/services/observations"))
        waits = observed["front"]["waits"]
        @test waits["refusals"]["lifetime"] == Dict("loop_detected" => 1, "read_timeout" => 1, "read_deadline" => 1)
        @test waits["all"]["answered"] > 10
        @test observed["front"]["loops"] == 1
        @test Set(o["service"] for o in observed["services"]) == Set(["reader", "writer"])
        @test [o["status"] for o in observed["services"]] == ["ok", "ok"]
        page = call("GET", "/services")
        @test page.status == 200 && occursin("First bytes", String(page.body))

        # Switch the reader to the spare process under load: no request fails.
        @test admin(""; credentials=false).status == 403
        @test admin("/switch"; fields="service=reader").status == 400
        results = Channel{Any}(Inf)
        busy[] = true
        load = [@async while busy[]
            put!(results, (call("GET", "/forecast?scale=3").status, nothing))
            local answer = call("POST", "/note"; headers=form, body="text=load")
            put!(results, (answer.status, answer.status == 200 ? json(answer)["pid"] : nothing))
            put!(results, (HTTP.request("GET", front.url * "/progress?steps=1", streaming;
                retry=false, status_exception=false, request_timeout=120).status, nothing))
        end for _ in 1:4]
        sleep(1)
        switched = admin("/switch"; fields="service=reader&origin=$(HTTP.URIs.escapeuri(spare.url))&expected_origin=$(HTTP.URIs.escapeuri(reader.url))&drain_timeout=30")
        @test switched.status == 200
        switch = json(switched)
        @test (switch["switched"], switch["status"], switch["drained"]) == (true, "ok", true)
        @test switch["current"]["generation"] == spare_ready["generation"]
        sleep(1)
        busy[] = false
        foreach(wait, load)
        close(results)
        outcomes = collect(results)
        @test length(outcomes) > 12
        @test all(o -> o[1] == 200, outcomes)
        pids = [o[2] for o in outcomes if o[2] !== nothing]
        @test reader_ready["pid"] in pids && spare_ready["pid"] in pids && last(pids) == spare_ready["pid"]
        @test json(call("GET", "/status"))["pid"] == spare_ready["pid"]
        @test only(t for t in json(admin("")) if t["peer"] == "reader")["generation"] == spare_ready["generation"]

        # Back to the first reader, then kill it before and after its first response byte.
        @test json(admin("/switch"; fields="service=reader&origin=$(HTTP.URIs.escapeuri(reader.url))"))["switched"] === true
        hold(reader)
        unsafe = @async call("POST", "/note?hold=true"; headers=form, body="text=lost")
        marked(reader, "noting")
        cut_stream = follow("/progress?steps=3&hold=true")
        taken(cut_stream.first, cut_stream.task)
        marked(reader, "streaming")
        socket_ready = Channel{String}(1)
        socket = @async HTTP.WebSockets.open(replace(front.url, "http" => "ws") * "/calibrated";
                headers=streaming, suppress_close_error=true) do ws
            HTTP.WebSockets.send(ws, "4")
            put!(socket_ready, String(HTTP.WebSockets.receive(ws)))
            try
                for _ in ws
                end
            catch
            end
            ws.closebody === nothing ? nothing : ws.closebody.code
        end
        @test taken(socket_ready, socket) == "6.0"
        # A safe read is bounded at 2 s, extended while other requests are
        # answered: keep the writer answering, so the bound waits for the kill
        # and for the dead reader's refused connection, which takes about 2 s
        # on Windows. `/overlap` is the reader's; a path no route matches goes
        # to the default service, the writer, which answers 404.
        busy[] = true
        traffic = @async while busy[]
            call("GET", "/unrouted")
            sleep(0.1)
        end
        safe = @async call("GET", "/held")
        marked(reader, "entered")
        kill(reader.process, Base.SIGKILL)
        @test timedwait(() -> process_exited(reader.process), 30) === :ok
        safe_answer = fetch(safe)
        @test safe_answer.status == 503
        @test HTTP.header(safe_answer, "X-HTMXO-Front-Status") in ("backend_gone", "backend_unavailable")
        @test HTTP.header(safe_answer, "X-HTMXO-Front-Outcome") == "known-clean"
        @test refusal(fetch(unsafe)) == (502, "backend_gone", "unknown")
        @test timedwait(() -> istaskdone(cut_stream.task), 30) === :ok
        @test !(cut_stream.text[] isa String && occursin("event: done", cut_stream.text[]))
        @test fetch(socket) == 1001
        @test refusal(call("GET", "/forecast")) == (503, "backend_unavailable", "known-clean")
        busy[] = false
        wait(traffic)
        counts = only(s for s in json(call("GET", "/services/observations"))["front"]["services"]
                      if s["service"] == "reader")["front"]
        @test counts["cut"] >= 1 && counts["unknown"] >= 1 && counts["websockets"] >= 2

        # Drain the front: new connections are refused, open event streams end
        # after the grace, and requests already forwarded finish.
        @test json(admin("/switch"; fields="service=reader&origin=$(HTTP.URIs.escapeuri(spare.url))"))["switched"] === true
        hold(spare)
        draining = @async call("POST", "/note?hold=true"; headers=form, body="text=drain")
        marked(spare, "noting")
        open_stream = follow("/progress?steps=3&hold=true")
        taken(open_stream.first, open_stream.task)
        touch(joinpath(front.control, "drain"))
        # The front ends it with a complete gzip stream, which the client decodes.
        @test timedwait(() -> istaskdone(open_stream.task), 30) === :ok
        ended = open_stream.text[]
        @test ended isa String
        @test occursin("step 1 of 3", string(ended)) && !occursin("step 3 of 3", string(ended))
        # A new connection is refused; a kept-alive one is told the front restarts.
        late = try
            HTTP.request("GET", front.url * "/status", demo("demo"); retry=false,
                status_exception=false, connect_timeout=5)
        catch err
            err
        end
        @test late isa Exception || refusal(late) == (503, "front_restarting", "known-clean")
        release(spare)
        @test fetch(draining).status == 200
        @test timedwait(() -> process_exited(front.process), 60) === :ok
        @test success(front.process)
        @test JSON.parse(read(joinpath(front.control, "drain.json"), String))["drained"] === true
    finally
        for child in children
            touch(joinpath(child.control, "release"))
            touch(joinpath(child.control, "drain"))
        end
        for child in children
            if timedwait(() -> process_exited(child.process), 10; pollint=0.05) !== :ok
                kill(child.process, Base.SIGKILL)
                timedwait(() -> process_exited(child.process), 10; pollint=0.05)
            end
            close(child.io)
        end
    end
    end
end
