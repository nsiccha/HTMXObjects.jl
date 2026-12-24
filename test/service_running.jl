using TestItemRunner

@testitem "replace_service! switches to a process something else started, also one restarted in place" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    import JSON
    import Random

    include(joinpath(@__DIR__, "..", "examples", "service_replace", "application.jl"))
    example = joinpath(@__DIR__, "..", "examples", "service_replace")
    project = dirname(Base.active_project())
    token = Random.randstring(32)
    contract = ReplaceExample.CONTRACT
    actor = ["X-Actor" => "test"]
    root = mktempdir()
    data_dir = mkpath(joinpath(root, "data"))
    entry = joinpath(root, "served.jl")
    write(entry, """
        include($(repr(joinpath(example, "application.jl"))))
        using .ReplaceExample, HTMXObjects
        role, data_dir, port = Symbol(ARGS[1]), ARGS[2], parse(Int, ARGS[3])
        endpoints = length(ARGS) >= 4 ? Dict(:counter => ARGS[4]) : Dict{Symbol,String}()
        runtime = ReplaceExample.runtime(role; data_dir, endpoints, token=ENV["HTMXO_SERVICE_TOKEN"])
        run_service(runtime; port, tasks=role === :counter ? ReplaceExample.tasks(data_dir) : nothing)
        """)
    http_timeout = pkgversion(HTTP) >= v"2" ? (; request_timeout=120) : (; readtimeout=120)
    call(url, method="GET") = HTTP.request(method, url, actor; status_exception=false,
        retry=false, http_timeout...)
    body(response) = JSON.parse(String(response.body))
    origin(port) = "http://127.0.0.1:$port"
    # What a service manager does: start the process, wait until it answers.
    started = Base.Process[]
    function start(role, port, args...; tasks="start")
        log = joinpath(root, "$role-$port-$(length(started)).log")
        cmd = addenv(`$(Base.julia_cmd()) --startup-file=no --project=$project $entry $role $data_dir $port $args`,
            "HTMXO_SERVICE_TOKEN" => token, "HTMXO_SERVICE_TASKS" => tasks)
        process = run(pipeline(cmd; stdout=log, stderr=log); wait=false)
        push!(started, process)
        answers() = try
            call(origin(port) * "/status").status > 0
        catch
            false
        end
        timedwait(() -> process_exited(process) || answers(), 300; pollint=0.2) === :ok &&
            process_running(process) || error("the $role process did not start:\n", read(log, String))
        process
    end

    first_port, second_port, third_port, pages_port = (free_port() for _ in 1:4)
    try
        first_process = start(:counter, first_port)
        start(:pages, pages_port, origin(first_port))
        front = ServiceFront(ReplaceExample.plan(); default=:pages,
            targets=Dict(:counter => origin(first_port), :pages => origin(pages_port)), token, contract,
            identity_headers=ReplaceExample.IDENTITY)
        front_server = serve(front; port=0, async=true)
        try
            url = "http://127.0.0.1:$(HTTP.port(front_server))"
            targets = [front, RemoteRuntime(origin(pages_port))]
            replace(launch; kwargs...) = replace_service!(targets, :counter; launch, headers=actor,
                timeout=60, kwargs...)
            serving() = body(call(url * "/status"))["pid"]
            counted_by() = match(r"counted by process (\d+)", String(call(url * "/report").body))[1]
            report(receipt) = receipt.outcome === :replaced && receipt.error === nothing ||
                @error "the replacement did not succeed" receipt.failed_phase receipt.error receipt.targets

            # Another process takes over under constant requests.
            second = start(:counter, second_port; tasks="wait")
            running = Ref(true)
            answered = Ref(0)
            failed = Any[]
            function load(path, method)
                while running[]
                    sleep(0.05)
                    # The seconds tell a time limit from a lost connection.
                    began = time()
                    try
                        response = call(url * path, method)
                        response.status == 200 ? (answered[] += 1) :
                            push!(failed, (path, response.status, String(response.body), time() - began))
                    catch err
                        push!(failed, (path, sprint(showerror, err), time() - began))
                    end
                end
            end
            loops = [@async(load("/add?value=1", "POST")), @async(load("/report", "GET"))]
            @test timedwait(() -> answered[] >= 5, 60) === :ok
            receipt = replace(RunningService(origin(second_port)); warm=["/total"])
            report(receipt)
            reached = answered[]
            @test timedwait(() -> answered[] >= reached + 5, 60) === :ok
            running[] = false
            foreach(wait, loops)
            @test isempty(failed)
            @test receipt.outcome === :replaced && receipt.error === nothing
            @test (receipt.phases.build, receipt.phases.start, receipt.phases.bind) == (nothing, nothing, nothing)
            @test receipt.new.origin == origin(second_port)
            @test receipt.tasks == (; stopped_old=:stopped, started=[:compactor])
            @test receipt.drained === true && receipt.stopped === true
            @test timedwait(() -> process_exited(first_process), 30) === :ok
            @test serving() == getpid(second) && counted_by() == string(getpid(second))

            # A candidate whose tasks already run is refused, and stays up
            # unless the caller wants it stopped.
            third = start(:counter, third_port)
            receipt = replace(RunningService(origin(third_port)))
            @test (receipt.outcome, receipt.failed_phase) == (:rolled_back, :check)
            @test occursin("HTMXO_SERVICE_TASKS=wait", receipt.error)
            @test !receipt.rollback.candidate_stopped && process_running(third)
            receipt = replace(RunningService(origin(third_port); stop_on_rollback=true))
            @test receipt.outcome === :rolled_back && receipt.rollback.candidate_stopped
            @test timedwait(() -> process_exited(third), 30) === :ok
            @test serving() == getpid(second)

            # Killed and started again on its port: the targets still expect
            # the process that is gone.
            generation = front_target(front, :counter).generation
            kill(second, Base.SIGKILL)
            wait(second)
            again = start(:counter, second_port)
            @test call(url * "/status").status == 502
            for _ in 1:2 # The call can be repeated.
                receipt = replace(RunningService(origin(second_port)))
                report(receipt)
                @test receipt.outcome === :replaced && receipt.error === nothing
                @test receipt.drained === nothing && receipt.stopped === nothing
                @test serving() == getpid(again) && counted_by() == string(getpid(again))
            end
            @test front_target(front, :counter).generation != generation
            @test process_running(again)
        finally
            close(front_server)
            close(front)
        end
    finally
        foreach(p -> process_running(p) && kill(p, Base.SIGKILL), started)
        foreach(wait, started)
    end
end

# `serve` alone answers no control request, so nothing can ask the old process
# to stop its tasks. The rollback used to throw a field error instead of
# returning its receipt, and left a launched candidate running.
@testitem "replace_service! rolls back when the old process runs tasks but takes no control requests" setup=[HTMXOTestImports] tags=[:integration, :server] begin
    import JSON
    import Random

    example = joinpath(@__DIR__, "..", "examples", "service_replace")
    include(joinpath(example, "application.jl"))
    token = Random.randstring(32)
    actor = ["X-Actor" => "test"]
    dir = mktempdir()
    tasks = [:compactor => () -> while service_task_sleep(0.05) end]
    old = ReplaceExample.runtime(:counter; data_dir=dir, token)
    old_server = serve(old; port=0, async=true)
    old_origin = "http://127.0.0.1:$(HTTP.port(old_server))"
    start_service_tasks!(old, tasks)
    pages = ReplaceExample.runtime(:pages; data_dir=dir, token, endpoints=Dict(:counter => old_origin))
    replace(launch) = replace_service!(pages, :counter; launch, headers=actor, timeout=60)
    function rolled_back(receipt)
        @test (receipt.outcome, receipt.failed_phase) == (:rolled_back, :handover)
        @test occursin("takes no control requests", receipt.error)
        @test only(receipt.rollback.switched_back).switched
        @test receipt.rollback.candidate_stopped
        @test service_peer(pages, :counter).origin == old_origin
        @test only(service_observations(old).snapshot.tasks).state === :running
    end
    try
        # A process this call launches.
        receipt = replace(ServiceLaunch(dirname(Base.active_project()), joinpath(example, "service.jl"),
            :counter; args=[dir], env=["HTMXO_SERVICE_TOKEN" => token], build=false, dir))
        rolled_back(receipt)
        @test process_exited(receipt.new.process)

        # A process something else started.
        announcement = joinpath(dir, "candidate.json")
        candidate = ReplaceExample.runtime(:counter; data_dir=dir, token)
        run = @async run_service(candidate; announce=announcement, start_tasks=false, tasks, drain_timeout=5)
        @test timedwait(() -> isfile(announcement) || istaskdone(run), 60) === :ok
        origin = JSON.parse(read(announcement, String))["origin"]
        rolled_back(replace(RunningService(origin; stop_on_rollback=true)))
        @test timedwait(() -> istaskdone(run), 30) === :ok
    finally
        stop_service_tasks!(old; timeout=10)
        close(old_server)
    end
end

@testitem "a front takes over a replacement's changed routes with the switch" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    import Random

    root = mktempdir()
    app = joinpath(root, "app.jl")
    # Two services; the first argument of a process picks the left one's routes.
    write(app, raw"""
        module RoutesApp
        using HTMXObjects
        import HTTP
        @htmx struct Left
            @fresh @get left() = JSONResponse((; pid=getpid()))
        end
        @htmx struct Added
            @fresh @get left() = JSONResponse((; pid=getpid()))
            @fresh @get extra() = JSONResponse((; extra=getpid()))
        end
        @htmx struct Claiming
            @fresh @get left() = JSONResponse((; pid=getpid()))
            @post save() = JSONResponse((; saved="by the wrong service"))
        end
        @htmx struct Dropping
            @fresh @get other() = JSONResponse((; pid=getpid()))
        end
        @htmx struct Right
            @fresh @get right() = dispatch(:GET, "/left"; headers=["Accept" => "application/json"])
            @post save() = JSONResponse((; saved=getpid()))
        end
        const LEFT = Dict("left" => Left, "added" => Added, "untasked" => Left,
            "claiming" => Claiming, "dropping" => Dropping, "forwarding" => Left)
        left(variant) = service_manifest(LEFT[variant]; name=:left, tasks=[:tick],
            forwards=variant == "forwarding" ? ["POST /save"] : [])
        right(forwards=["GET /left"]) = service_manifest(Right; name=:right, forwards)
        const CONTRACT = "routes/1"
        function run(variant, port, token, peer_origin)
            # A service answers only callers its own plan names. What the last two
            # serve does not compose with the right service as it is.
            slices = variant == "right" ? [left("left"), right()] :
                variant == "claiming" ? [left(variant)] :
                [left(variant), variant == "dropping" ? right([]) : right()]
            name, app = variant == "right" ? (:right, Right()) : (:left, LEFT[variant]())
            runtime = ServiceRuntime(service_plan(slices), name, app; token, contract=CONTRACT,
                endpoints=isempty(peer_origin) ? Dict{Symbol,String}() :
                    Dict((name === :right ? :left : :right) => peer_origin))
            run_service(runtime; port, tasks=variant in ("right", "untasked") ? nothing :
                [:tick => () -> while service_task_sleep(0.1) end])
        end
        end
        """)
    entry = joinpath(root, "entry.jl")
    write(entry, """
        include($(repr(app)))
        RoutesApp.run(ARGS[1], parse(Int, ARGS[2]), ENV["HTMXO_SERVICE_TOKEN"], get(ARGS, 3, ""))
        """)
    include(app)
    token, contract = Random.randstring(32), RoutesApp.CONTRACT
    http_timeout = pkgversion(HTTP) >= v"2" ? (; request_timeout=120) : (; readtimeout=120)
    call(url, method="GET") = HTTP.request(method, url; status_exception=false, retry=false, http_timeout...)
    text(response) = String(response.body)
    project = dirname(Base.active_project())
    started = Dict{String,Base.Process}()
    ports = Dict(v => free_port() for v in ("left", "right", "added", "untasked", "claiming", "dropping", "forwarding"))
    origin(variant) = "http://127.0.0.1:$(ports[variant])"
    logfile(variant) = joinpath(root, "$variant.log")
    function start(variant, args...; tasks="wait")
        cmd = addenv(`$(Base.julia_cmd()) --startup-file=no --project=$project $entry $variant $(ports[variant]) $args`,
            "HTMXO_SERVICE_TOKEN" => token, "HTMXO_SERVICE_TASKS" => tasks)
        started[variant] = run(pipeline(cmd; stdout=logfile(variant), stderr=logfile(variant)); wait=false)
    end
    function await(variant)
        answers() = try
            call(origin(variant) * "/").status > 0
        catch
            false
        end
        timedwait(() -> process_exited(started[variant]) || answers(), 300; pollint=0.2) === :ok &&
            process_running(started[variant]) || error("$variant did not start:\n", read(logfile(variant), String))
    end

    try
        start("left"; tasks="start")
        start("right", origin("left"))
        foreach(await, ("left", "right"))
        front = ServiceFront(service_plan([RoutesApp.left("left"), RoutesApp.right()]); default=:right,
            targets=Dict(:left => origin("left"), :right => origin("right")), token, contract)
        mount_front_admin!(front)
        front_server = serve(front; port=0, async=true)
        try
            url = "http://127.0.0.1:$(HTTP.port(front_server))"
            peer = RemoteRuntime(origin("right"))
            replace(targets, variant) = replace_service!(targets, :left; launch=RunningService(origin(variant)),
                token, contract, timeout=60)
            pid(variant) = string(getpid(started[variant]))
            routed() = service_manifest(front.plan, :left).contract
            @test occursin(pid("left"), text(call(url * "/left"))) && occursin(pid("left"), text(call(url * "/right")))
            @test call(url * "/extra").status == 404

            # A route is added while requests keep coming.
            foreach(start, ("added", "untasked"))
            foreach(await, ("added", "untasked"))
            running, answered, failed = Ref(true), Ref(0), Any[]
            loops = map(("/left", "/right")) do path
                @async while running[]
                    sleep(0.02)
                    began = time()
                    try
                        response = call(url * path)
                        response.status == 200 ? (answered[] += 1) :
                            push!(failed, (path, response.status, text(response), time() - began))
                    catch err
                        push!(failed, (path, sprint(showerror, err), time() - began))
                    end
                end
            end
            @test timedwait(() -> answered[] >= 10, 60) === :ok
            receipt = replace([front, peer], "added")
            receipt.outcome === :replaced && receipt.error === nothing || @error "not replaced" receipt.failed_phase receipt.error receipt.targets
            reached = answered[]
            @test timedwait(() -> answered[] >= reached + 10, 60) === :ok
            running[] = false
            foreach(wait, loops)
            @test isempty(failed)
            @test receipt.outcome === :replaced && receipt.error === nothing
            @test receipt.routes == (; added=["GET /extra"], removed=String[])
            @test occursin(pid("added"), text(call(url * "/extra")))
            @test occursin(pid("added"), text(call(url * "/right")))
            @test routed() == RoutesApp.left("added").contract

            # A replacement that fails after the switch brings the old routes
            # back, here in a front addressed as from another process.
            receipt = replace([RemoteFront(url), peer], "untasked")
            @test (receipt.outcome, receipt.failed_phase) == (:rolled_back, :handover)
            @test receipt.routes == (; added=String[], removed=["GET /extra"])
            @test all(t -> t.switched, receipt.rollback.switched_back) && receipt.rollback.old_tasks_restarted
            @test process_running(started["untasked"])
            @test occursin(pid("added"), text(call(url * "/extra")))
            @test routed() == RoutesApp.left("added").contract

            # Refused before anything switches: another service's route, a route
            # another service still needs, and a call another service's running
            # process does not accept.
            foreach(start, ("claiming", "dropping"))
            start("forwarding", origin("right"))
            foreach(await, ("claiming", "dropping", "forwarding"))
            # A front of an older version does not know the check.
            older = HTTP.serve!("127.0.0.1", free_port(); verbose=false) do req
                endswith(req.target, "/check") && return HTTP.Response(404)
                headers = filter(h -> startswith(lowercase(first(h)), "x-htmxo") || lowercase(first(h)) == "content-type", collect(req.headers))
                answer = HTTP.request(req.method, url * req.target, headers, req.body; status_exception=false, retry=false, http_timeout...)
                HTTP.Response(answer.status, ["Content-Type" => HTTP.header(answer, "Content-Type")], answer.body)
            end
            older_front = RemoteFront("http://127.0.0.1:$(HTTP.port(older))")
            for (targets, variant, reason) in (([front, peer], "claiming", "two local owners"),
                    ([older_front], "claiming", "HTTP 404"),
                    ([front, peer], "dropping", "left must execute it locally"),
                    ([peer], "dropping", "no longer serves it"),
                    ([front, peer], "forwarding", "does not accept it from left"))
                receipt = replace(targets, variant)
                @test (receipt.outcome, receipt.failed_phase) == (:rolled_back, :check)
                @test occursin(reason, receipt.error)
                @test !any(t -> t.switched, receipt.targets)
            end
            close(older)
            @test_throws "two local owners" switch_front_target!(front, :left, origin("claiming"); adopt_routes=true)
            @test occursin(pid("right"), text(call(url * "/save", "POST")))
            @test occursin(pid("added"), text(call(url * "/left")))

            # A route the front answers itself may not hide a new one.
            @test_throws "shadows an application route" mount_front_route!(front, "GET", "/extra", _ -> HTTP.Response(200))
        finally
            close(front_server)
            close(front)
        end
    finally
        foreach(p -> process_running(p) && kill(p, Base.SIGKILL), values(started))
        foreach(wait, values(started))
    end
end
