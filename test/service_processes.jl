using TestItemRunner

@testitem "independent service generations preserve writer state and drain in-flight readers" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    import JSON
    import Random

    script = joinpath(@__DIR__, "..", "examples", "service_slices", "server.jl")
    token = Random.randstring(32)
    children = []
    root = mktempdir()
    # `peer_url` is the other service's address (see server.jl).
    function start_service(role; port=free_port(), peer_url="")
        control = mktempdir(root; prefix=string(role) * "-")
        logfile = joinpath(control, "server.log")
        io = open(logfile, "w")
        command = `$(Base.julia_cmd()) --project=$(dirname(Base.active_project())) --threads=2,1 $script $role $port $control $peer_url`
        started = time()
        process = run(pipeline(addenv(command, "HTMXO_SERVICE_TOKEN" => token,
            "HTMXO_SERVICE_LAUNCHED_AT" => string(started)), stdout=io, stderr=io); wait=false)
        child = (; role, process, port, control, logfile, io, started,
                   url="http://127.0.0.1:$port")
        push!(children, child)
        child
    end
    function await_file(child, name; timeout=600)
        path = joinpath(child.control, name)
        status = timedwait(() -> isfile(path) || process_exited(child.process), timeout; pollint=0.05)
        status === :ok && isfile(path) || error(
            "$(child.role) did not produce $name: " * read(child.logfile, String))
        path
    end
    ready(child) = JSON.parse(read(await_file(child, "ready.json"), String))
    function request(child, path; method="GET", actor="demo")
        timeout = pkgversion(HTTP) >= v"2" ? (; request_timeout=300) : (; readtimeout=300)
        HTTP.request(method, child.url * path,
            ["X-Actor" => actor, "X-Request-ID" => "process-fixture", "Accept" => "application/json"];
            retry=false, status_exception=false, timeout...)
    end
    function payload(child, path; kwargs...)
        response = request(child, path; kwargs...)
        response.status == 200 || error("$(child.role) $path: $(response.status) $(String(response.body))")
        JSON.parse(String(response.body))
    end
    function memory(child)
        touch(joinpath(child.control, "measure"))
        JSON.parse(read(await_file(child, "memory.json"), String))["rss_bytes"]
    end
    # Wait for the stream's own ready marker before writing. Surface a failed
    # request or an early EOF instead of waiting for a marker that cannot come.
    function follow(child, path)
        opened = Channel{Nothing}(1)
        task = @async begin
            seen = UInt8[]
            HTTP.open("GET", child.url * path, ["X-Actor" => "demo"]; retry=false) do io
                HTTP.startread(io)
                while !eof(io)
                    append!(seen, readavailable(io))
                    !isready(opened) && occursin("data: ready", String(copy(seen))) && put!(opened, nothing)
                end
            end
            String(seen)
        end
        timedwait(() -> isready(opened) || istaskdone(task), 120; pollint=0.05) === :ok ||
            error("Timed out opening $path: " * read(child.logfile, String))
        isready(opened) || error("$path ended before the feed opened: $(fetch(task))")
        task
    end
    service_events(child, service) = only(filter(o -> o["service"] == service,
        payload(child, "/services/observations")))["snapshot"]["events"]
    # The one channel's counts, or nothing before its first marker.
    appends_events(child, service) = (events = service_events(child, service);
        isempty(events) ? nothing : only(events))
    try
        whole = start_service(:whole)
        # The writer publishes to the reader's `appends` channel, so it needs
        # the reader's address before the reader runs.
        reader_port = free_port()
        writer = start_service(:writer; peer_url="http://127.0.0.1:$reader_port")
        reader = start_service(:reader; port=reader_port, peer_url=writer.url)
        whole_ready, writer_ready, reader_ready = ready(whole), ready(writer), ready(reader)
        @test length(Set([whole_ready["pid"], writer_ready["pid"], reader_ready["pid"]])) == 3
        @test "compile_only" in reader_ready["compile_routes"]
        writer_before = payload(writer, "/status")
        reader_before = payload(reader, "/status")
        appended = follow(reader, "/appended?count=2")
        for service in (whole, writer), (sequence, value) in enumerate([2.0, 4.0])
            @test payload(service, "/append?sequence=$sequence&value=$value"; method="POST")["sequence"] == sequence
        end
        # Each of the writer's appends reaches the reader's stream, after the
        # reader's subscriber counted it.
        timedwait(() -> istaskdone(appended), 120; pollint=0.05) === :ok ||
            error("Waiting for append markers: $(appends_events(writer, "writer"))")
        relayed = collect(eachmatch(r"stream:(\d+) after (\d+)", fetch(appended)))
        @test [parse(Int, m[1]) for m in relayed] == [1, 2]
        @test all(m -> parse(Int, m[2]) >= parse(Int, m[1]), relayed)
        @test timedwait(() -> something(appends_events(writer, "writer"), Dict("forwarded" => 0))["forwarded"] == 2,
            60; pollint=0.1) === :ok
        @test payload(whole, "/forecast?scale=3") == payload(reader, "/forecast?scale=3") ==
              Dict("sequence" => 2, "forecast" => 27.0, "actor" => "demo")
        @test payload(whole, "/overlap?x=5") == payload(reader, "/overlap?x=5") == payload(writer, "/overlap?x=5")
        @test request(reader, "/forecast?scale=invalid").status == request(whole, "/forecast?scale=invalid").status == 400
        @test request(reader, "/forecast"; actor="denied").status == request(whole, "/forecast"; actor="denied").status == 401
        @test request(writer, "/append?sequence=1&value=9"; method="POST").status ==
              request(whole, "/append?sequence=1&value=9"; method="POST").status == 409
        @test HTTP.header(request(reader, "/forecast"), "X-Request-ID") == "process-fixture"
        for service in (whole, writer, reader)
            @test request(service, "/omitted").status == 404
            @test request(service, "/compile_only?value=1"; method="POST").status == 404
            @test request(service, "/assess").status == 404
        end
        @test request(reader, "/append?sequence=3&value=6"; method="POST").status == 404
        observed = payload(reader, "/services/observations")
        reader_observation = only(filter(o -> o["service"] == "reader", observed))
        writer_observation = only(filter(o -> o["service"] == "writer", observed))
        @test writer_observation["status"] == "ok"
        @test writer_observation["snapshot"]["generation"] == writer_ready["generation"]
        @test only(reader_observation["snapshot"]["forwards"])["lifetime"]["requests"] >= 1
        writer_appends = only(writer_observation["snapshot"]["events"])
        @test (writer_appends["channel"], writer_appends["owner"]) == ("appends", "reader")
        @test (writer_appends["forwarded"], writer_appends["dropped"], writer_appends["pending"]) == (2, 0, 0)
        @test only(reader_observation["snapshot"]["events"])["received"] == 2
        # A writer can listen via the owner. It must not see a local copy
        # on publication or send a received marker back to the owner.
        @test timedwait(() -> payload(writer, "/notices")["markers"] == 2,
            60; pollint=0.1) === :ok
        @test appends_events(writer, "writer")["received"] == 2
        @test payload(writer, "/notices")["refreshes"] >= 1
        @test only(service_events(whole, "whole"))["delivered"] == 2
        @test length(payload(reader, "/services/topology")["connections"]) == 1
        @test isempty(payload(whole, "/services/topology")["connections"])
        @test request(reader, "/services"; actor="denied").status == 401

        # Measure equivalent completed work before replacement. Each number is
        # process RSS, including Julia and shared library pages; sums may count
        # shared pages twice. This is neither PSS nor peak memory.
        measurements = (; whole_startup_seconds=whole_ready["startup_seconds"],
            writer_startup_seconds=writer_ready["startup_seconds"],
            reader_startup_seconds=reader_ready["startup_seconds"],
            whole_rss_bytes=memory(whole), writer_rss_bytes=memory(writer),
            reader_rss_bytes=memory(reader))
        println("SERVICE_MEASUREMENTS ", JSON.json(measurements))

        held = @async request(reader, "/held")
        await_file(reader, "entered"; timeout=180)
        before_gaps = appends_events(writer, "writer")["gaps"]
        touch(joinpath(reader.control, "drain"))
        pending = JSON.parse(read(await_file(reader, "drain.json"), String))
        @test pending["drained"] === false
        @test pending["active"] >= 1
        @test request(reader, "/status").status == 503
        draining = only(filter(o -> o["service"] == "reader", payload(reader, "/services/observations")))
        @test draining["snapshot"]["accepting"] == false
        @test draining["snapshot"]["active"] >= 1
        @test payload(writer, "/append?sequence=3&value=6"; method="POST")["sequence"] == 3
        # A draining reader still takes authenticated batches. Confirm delivery
        # before letting it exit, so only the next append can count as a drop.
        @test timedwait(() -> appends_events(writer, "writer")["forwarded"] == 3,
            15; pollint=0.1) === :ok
        @test timedwait(() -> payload(writer, "/notices")["markers"] == 3,
            60; pollint=0.1) === :ok
        writer_at_replacement = payload(writer, "/status")
        @test writer_at_replacement["pid"] == writer_before["pid"]
        @test writer_at_replacement["identity"] == writer_before["identity"]
        touch(joinpath(reader.control, "release"))
        @test timedwait(() -> istaskdone(held), 60; pollint=0.05) === :ok
        completed = fetch(held)
        @test completed.status == 200
        @test JSON.parse(String(completed.body))["pid"] == reader_ready["pid"]
        @test timedwait(() -> process_exited(reader.process), 30; pollint=0.05) === :ok
        @test success(reader.process)
        @test JSON.parse(read(joinpath(reader.control, "drain.json"), String))["drained"] === true
        # With no reader, the writer's marker is dropped and counted.
        @test payload(writer, "/append?sequence=4&value=0"; method="POST")["sequence"] == 4
        @test timedwait(() -> appends_events(writer, "writer")["dropped"] == 1, 60; pollint=0.1) === :ok
        @test startswith(appends_events(writer, "writer")["last_error"], "HTTP 502 from service reader")

        # No later append is needed to reveal the interrupted owner link.
        @test timedwait(() -> appends_events(writer, "writer")["gaps"] > before_gaps,
            60; pollint=0.1) === :ok
        interrupted = payload(writer, "/notices")
        @test interrupted["markers"] == 3
        replacement = start_service(:reader; port=reader.port, peer_url=writer.url)
        replacement_ready = ready(replacement)
        @test replacement_ready["pid"] != reader_ready["pid"]
        @test replacement_ready["generation"] != reader_ready["generation"]
        replaced = only(filter(o -> o["service"] == "reader", payload(replacement, "/services/observations")))
        @test replaced["snapshot"]["generation"] == replacement_ready["generation"]
        @test all(o -> o["lifetime"]["requests"] == 0, replaced["snapshot"]["operations"])
        @test payload(replacement, "/status")["identity"] != reader_before["identity"]
        @test payload(writer, "/status") == writer_at_replacement
        @test timedwait(() -> payload(writer, "/notices")["refreshes"] > interrupted["refreshes"],
            90; pollint=0.1) === :ok
        @test payload(writer, "/notices")["markers"] == 3
        @test payload(replacement, "/forecast?scale=3") ==
              Dict("sequence" => 4, "forecast" => 54.0, "actor" => "demo")
        # The replacement receives the writer's markers again.
        @test payload(writer, "/append?sequence=5&value=0"; method="POST")["sequence"] == 5
        @test timedwait(() -> something(appends_events(replacement, "reader"),
            Dict("received" => 0))["received"] == 1, 60; pollint=0.1) === :ok
        @test timedwait(() -> payload(writer, "/notices")["markers"] == 4,
            60; pollint=0.1) === :ok
        @test appends_events(writer, "writer")["published"] == 5
        println("SERVICE_REPLACEMENT ", JSON.json((; writer_pid=writer_ready["pid"],
            old_reader_pid=reader_ready["pid"], new_reader_pid=replacement_ready["pid"],
            replacement_startup_seconds=replacement_ready["startup_seconds"])))
    finally
        # Tear down only children created by this fixture, with a bounded wait.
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

@testitem "live peer replacement switches independent worker processes without restarting the caller" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    import JSON
    import Random

    include(joinpath(@__DIR__, "..", "examples", "service_slices", "application.jl"))
    script = joinpath(@__DIR__, "..", "examples", "service_slices", "server.jl")
    token = Random.randstring(32)
    children = []
    root = mktempdir()
    function start_writer(; tok=token)
        port = free_port()
        control = mktempdir(root; prefix="writer-")
        logfile = joinpath(control, "server.log")
        io = open(logfile, "w")
        command = `$(Base.julia_cmd()) --project=$(dirname(Base.active_project())) --threads=2,1 $script writer $port $control`
        process = run(pipeline(addenv(command, "HTMXO_SERVICE_TOKEN" => tok), stdout=io, stderr=io); wait=false)
        child = (; process, port, control, logfile, io, url="http://127.0.0.1:$port")
        push!(children, child)
        child
    end
    function await_file(child, name; timeout=600)
        path = joinpath(child.control, name)
        status = timedwait(() -> isfile(path) || process_exited(child.process), timeout; pollint=0.05)
        status === :ok && isfile(path) || error("writer did not produce $name: " * read(child.logfile, String))
        path
    end
    ready_info(child) = JSON.parse(read(await_file(child, "ready.json"), String))
    function post_append(child, seq, val)
        timeout = pkgversion(HTTP) >= v"2" ? (; request_timeout=300) : (; readtimeout=300)
        res = HTTP.request("POST", child.url * "/append?sequence=$seq&value=$val",
            ["X-Actor" => "demo", "Accept" => "application/json"]; retry=false, status_exception=false, timeout...)
        res.status == 200 || error("append failed: $(res.status) $(String(res.body))")
        JSON.parse(String(res.body))
    end
    try
        writer_a = start_writer()
        writer_b = start_writer()
        writer_bad = start_writer(; tok=Random.randstring(32))
        info_a, info_b, info_bad = ready_info(writer_a), ready_info(writer_b), ready_info(writer_bad)
        @test length(Set([info_a["pid"], info_b["pid"], info_bad["pid"]])) == 3
        @test info_a["generation"] != info_b["generation"]

        post_append(writer_a, 1, 2.0) # assess total=2 -> forecast(scale=3) = 9.0
        post_append(writer_b, 1, 10.0) # assess total=10 -> forecast(scale=3) = 45.0

        caller = ServiceExample.runtime(:reader; writer_url=writer_a.url, token)
        mount_service_monitor!(caller; path="/services", timeout=30)
        caller_gen = caller.generation
        caller_started = caller.started_at
        auth = ["X-Actor" => "demo", "Accept" => "application/json"]

        status_before = JSON.parse(String(caller(HTTP.Request("GET", "/status", auth)).body))
        @test JSON.parse(String(caller(HTTP.Request("GET", "/forecast?scale=3", auth)).body))["forecast"] == 9.0
        qual_a = switch_service_peer!(caller, :writer, writer_a.url; headers=auth, timeout=120,
            ready=c -> c.generation == info_a["generation"] && c(:GET, "/forecast?scale=3").status == 200)
        @test qual_a.switched && qual_a.current.generation == info_a["generation"]

        # Bad token candidate is refused; writer A stays live.
        bad_res = switch_service_peer!(caller, :writer, writer_bad.url; headers=auth, timeout=60)
        @test !bad_res.switched && bad_res.status == :denied
        @test service_peer(caller, :writer).generation == info_a["generation"]

        # Switch live caller to writer B at its distinct port, preserving caller identity, RootProvider cache and metrics.
        sw_b = switch_service_peer!(caller, :writer, writer_b.url; headers=auth,
            expected_generation=info_a["generation"], timeout=120, drain_timeout=10,
            ready=c -> c.generation == info_b["generation"] &&
                JSON.parse(String(c(:GET, "/forecast?scale=3").body))["forecast"] == 45.0)
        @test sw_b.switched && sw_b.drained === true && sw_b.current.generation == info_b["generation"]
        @test caller.generation == caller_gen && caller.started_at == caller_started
        @test JSON.parse(String(caller(HTTP.Request("GET", "/status", auth)).body)) == status_before
        @test JSON.parse(String(caller(HTTP.Request("GET", "/forecast?scale=3", auth)).body))["forecast"] == 45.0

        obs = service_observations(caller).snapshot
        @test obs.generation == caller_gen
        @test only(obs.forwards).peer_generation == info_b["generation"]
        @test only(obs.forwards).lifetime.requests >= 2
        @test service_observations(caller; peer=:writer, headers=auth, timeout=60).snapshot["generation"] == info_b["generation"]

        # Drain and stop old writer A while caller keeps serving on writer B.
        touch(joinpath(writer_a.control, "drain"))
        @test timedwait(() -> process_exited(writer_a.process), 30; pollint=0.05) === :ok
        @test success(writer_a.process)
        @test JSON.parse(String(caller(HTTP.Request("GET", "/forecast?scale=3", auth)).body))["forecast"] == 45.0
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
