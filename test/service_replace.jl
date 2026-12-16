using TestItemRunner

@testitem "replace_service! refuses invalid arguments before starting anything" setup=[HTMXOTestImports] tags=[:unit, :server] begin
    include(joinpath(@__DIR__, "..", "examples", "service_replace", "application.jl"))
    example = joinpath(@__DIR__, "..", "examples", "service_replace")
    project = dirname(Base.active_project())
    entry = joinpath(example, "service.jl")
    launch = ServiceLaunch(project, entry, "counter"; args=["unused"], build=false)
    runtime = ReplaceExample.runtime(:pages; data_dir=mktempdir(), token="t",
        endpoints=Dict(:counter => "http://127.0.0.1:1"))
    @test_throws ArgumentError replace_service!(ServiceRuntime[], :counter; launch)
    @test_throws ArgumentError replace_service!(runtime, :counter; launch, token="other")
    @test_throws ArgumentError replace_service!(runtime, :unknown; launch)
    @test_throws ArgumentError replace_service!(runtime, :counter; launch,
        headers=["X-HTMXO-Service-Token" => "t"])
    @test_throws ArgumentError replace_service!(runtime, :counter; launch, timeout=0)
    @test_throws ArgumentError replace_service!(runtime, :counter; launch, warm=[42])
    @test_throws ArgumentError replace_service!(RemoteRuntime("http://127.0.0.1:1"), :counter; launch)
    # The launch sets the variables that tell a process it was launched.
    @test_throws ArgumentError ServiceLaunch(project, entry, "counter";
        env=["HTMXO_SERVICE_ANNOUNCE" => "x"])
    @test_throws ArgumentError ServiceLaunch(project, joinpath(example, "missing.jl"), "counter")
    @test_throws ArgumentError ServiceStandby(launch; timeout=0)
    @test_throws ArgumentError ServiceStandby(launch; idle_timeout=Inf)
    @test_throws ArgumentError ServiceStandby(launch; preload="SingleName")
    @test_throws ArgumentError ServiceStandby(launch; preload=["not a package"])
    # Control requests need `run_service`: a runtime served otherwise refuses them.
    request = HTTP.Request("POST", "/__htmxobjects/services/control",
        ["X-HTMXO-Service-Token" => "t", "X-HTMXO-Service-Contract" => ReplaceExample.CONTRACT,
         "X-HTMXO-Service-Caller" => "counter", "X-HTMXO-Service-Audience" => "private",
         "X-Actor" => "test", "Content-Type" => "application/x-www-form-urlencoded"],
        "action=exit")
    @test runtime(request).status == 404
    @test runtime(HTTP.Request("POST", "/__htmxobjects/services/control", [], "action=exit")).status == 403

    # A replacement whose targets disagree on the old process stops at once.
    front = ServiceFront(ReplaceExample.plan(); default=:pages, token="t",
        contract=ReplaceExample.CONTRACT, targets=Dict(:counter => "http://127.0.0.1:2",
            :pages => "http://127.0.0.1:3"))
    receipt = replace_service!([front, runtime], :counter; launch)
    @test receipt.outcome === :rolled_back
    @test receipt.failed_phase === :targets
    @test occursin("different processes", receipt.error)
    @test receipt.new === nothing
    @test receipt.standby === nothing
    @test receipt.phases.start === nothing && receipt.phases.total >= 0
    @test front_target(front, :counter).origin == "http://127.0.0.1:2"
end

@testitem "ServiceStandby loads shared packages before an edit and activates only once" setup=[HTMXOTestImports] tags=[:integration, :server] begin
    import JSON, Random
    example = joinpath(@__DIR__, "..", "examples", "service_replace")
    include(joinpath(example, "application.jl"))
    project = dirname(Base.active_project())
    token = Random.randstring(32)
    contract = ReplaceExample.CONTRACT
    headers = ["X-Actor" => "test"]
    dir = mktempdir()
    data_dir = mkpath(joinpath(dir, "data"))
    # A private package directory lets the test edit shared code without
    # changing any of the test project's own inputs.
    packages = mkpath(joinpath(dir, "packages"))
    shared = joinpath(mkpath(joinpath(packages, "StandbyCore", "src")), "StandbyCore.jl")
    marker = joinpath(dir, "loaded")
    write(shared, """
        module StandbyCore
        __init__() = write(ENV["CORE_MARKER"], string(getpid()))
        end
        """)
    entry = joinpath(dir, "counter.jl")
    write(entry, "error(\"entry ran before activation\")\n")
    spec(path) = ServiceLaunch(project, path, :counter; args=[data_dir], dir, build=false,
        env=["HTMXO_SERVICE_TOKEN" => token, "CORE_MARKER" => marker,
             "JULIA_LOAD_PATH" => join(["@", packages, "@stdlib"], Sys.iswindows() ? ";" : ":")])
    prepare(; kwargs...) = ServiceStandby(spec(entry); preload=[:StandbyCore], kwargs...)
    original = joinpath(example, "service.jl")
    old = launch_service(spec(original))
    current = Ref(old)
    try
        pages = ReplaceExample.runtime(:pages; data_dir, token, endpoints=Dict(:counter => old.origin))
        replace_counter(launch) = replace_service!(pages, :counter; launch, headers, timeout=60)
        standby = prepare()
        try
            @test !occursin(token, repr(standby))
            @test !isfile(standby.spawned.announce)
            @test parse(Int, read(marker, String)) == getpid(standby.spawned.process)
            open(shared, "a") do io
                println(io, "# shared package edited")
            end
            stale = replace_counter(standby)
            @test (stale.outcome, stale.failed_phase) == (:rolled_back, :bind)
            @test occursin("shared packages changed", stale.error)
            @test stale.rollback.candidate_stopped && process_exited(standby.spawned.process)
            @test stale.new === nothing && stale.standby.activate === nothing
            @test service_peer(pages, :counter).origin == old.origin
            @test !process_exited(old.process)
        finally
            close(standby)
        end
        standby = prepare()
        try
            # Only the service changed. Its entry sees the original command
            # line, in the same process that loaded StandbyCore.
            write(entry, """
                @assert abspath(PROGRAM_FILE) == @__FILE__
                @assert ARGS == ["counter", $(repr(data_dir))]
                ENV["REPLACE_EXAMPLE_RELEASE"] = "edited"
                include($(repr(original)))
                """)
            receipt = replace_counter(standby)
            @test receipt.outcome === :replaced
            current[] = something(receipt.new, old)
            @test receipt.standby.prepare > 0
            @test receipt.standby.activate == receipt.phases.start > 0
            @test receipt.phases.bind >= 0
            @test current[].pid == parse(Int, read(marker, String))
            @test current[].process === standby.spawned.process
            @test process_exited(old.process)
            again = replace_counter(standby)
            @test (again.outcome, again.failed_phase) == (:rolled_back, :start)
            @test service_peer(pages, :counter).origin == current[].origin
        finally
            close(standby)
        end
        response = HTTP.get(current[].origin * "/status", headers)
        @test JSON.parse(String(response.body))["release"] == "edited"
        unused = prepare()
        close(unused)
        close(unused)
        @test process_exited(unused.spawned.process)
        @test !isfile(unused.spawned.announce)
        expired = prepare(idle_timeout=2)
        try
            @test timedwait(() -> process_exited(expired.spawned.process), 30) === :ok
            @test replace_counter(expired).failed_phase === :start
            @test service_peer(pages, :counter).origin == current[].origin
        finally
            close(expired)
        end
    finally
        stop_service!(current[]; token, contract, headers)
        process_exited(old.process) || stop_service!(old; token, contract, headers)
    end
end

@testitem "replace_service! replaces a service process under load and rolls back every failed phase" setup=[HTMXOTestImports] tags=[:integration, :server] begin
    import JSON
    import Random

    include(joinpath(@__DIR__, "..", "examples", "service_replace", "application.jl"))
    example = joinpath(@__DIR__, "..", "examples", "service_replace")
    project = dirname(Base.active_project())
    entry = joinpath(example, "service.jl")
    token = Random.randstring(32)
    contract = ReplaceExample.CONTRACT
    actor = ["X-Actor" => "test"]
    root = mktempdir()
    data_dir = mkpath(joinpath(root, "data"))
    launch_in(project, entry; kwargs...) = ServiceLaunch(project, entry, "counter"; merge((;
        args=[data_dir], env=["HTMXO_SERVICE_TOKEN" => token], build=false,
        dir=joinpath(root, "logs")), kwargs)...)
    counter(; kwargs...) = launch_in(project, entry; kwargs...)
    http_timeout = pkgversion(HTTP) >= v"2" ? (; request_timeout=120) : (; readtimeout=120)
    call(url, method="GET") = HTTP.request(method, url, actor; status_exception=false,
        retry=false, http_timeout...)
    body(response) = JSON.parse(String(response.body))
    # Each compactor run, in the order the processes wrote them.
    owners() = [(; event=Symbol(e), pid=parse(Int, p))
        for (e, p, _) in split.(readlines(ReplaceExample.owners_path(data_dir)))]
    # A task writes its record once it runs, after its start was answered.
    owners_end(records...) = timedwait(() -> isfile(ReplaceExample.owners_path(data_dir)) &&
        length(owners()) >= length(records) && owners()[end-length(records)+1:end] == collect(records),
        30; pollint=0.05) === :ok
    # The entry for the injected failures: a status route that fails, or a
    # process run without its task implementations.
    variant = joinpath(root, "variant.jl")
    write(variant, """
        include($(repr(joinpath(example, "application.jl"))))
        using .ReplaceExample, HTMXObjects
        import HTTP
        role, data_dir, mode = ARGS
        failing = next -> req -> HTTP.URI(req.target).path == "/status" ? HTTP.Response(500) : next(req)
        runtime = ReplaceExample.runtime(:counter; data_dir, token=ENV["HTMXO_SERVICE_TOKEN"],
            middleware=mode == "failing_status" ? [failing] : [])
        run_service(runtime; tasks=mode == "no_tasks" ? nothing : ReplaceExample.tasks(data_dir))
        """)
    crash = joinpath(root, "crash.jl")
    write(crash, "exit(3)\n")
    broken = mkpath(joinpath(root, "BrokenCounter"))
    write(joinpath(broken, "Project.toml"), """
        name = "BrokenCounter"
        uuid = "5c0a6a4e-58a2-4a3b-9d0e-2f3c1b7e8d11"
        version = "0.1.0"
        """)
    mkpath(joinpath(broken, "src"))
    write(joinpath(broken, "src", "BrokenCounter.jl"), "module BrokenCounter\nthis is not Julia\nend\n")

    old = launch_service(counter(); timeout=600)
    pages = ReplaceExample.runtime(:pages; data_dir, token, endpoints=Dict(:counter => old.origin))
    pages_announcement = joinpath(root, "pages.json")
    pages_task = @async run_service(pages; announce=pages_announcement, drain_timeout=5)
    @test timedwait(() -> isfile(pages_announcement) || istaskdone(pages_task), 120) === :ok
    pages_origin = JSON.parse(read(pages_announcement, String))["origin"]
    front = ServiceFront(ReplaceExample.plan(); default=:pages,
        targets=Dict(:counter => old.origin, :pages => pages_origin), token, contract,
        identity_headers=ReplaceExample.IDENTITY)
    mount_front_admin!(front)
    front_server = serve(front; port=0, async=true)
    url = "http://127.0.0.1:$(HTTP.port(front_server))"
    # The receipt of the successful replacement, for the cleanup below.
    final = Ref{Any}(nothing)
    try
        @test body(call(url * "/status"))["pid"] == old.pid
        @test call(url * "/add?value=1", "POST").status == 200
        @test body(call(url * "/total"))["total"] == 1
        @test owners_end((; event=:start, pid=old.pid))
        @test owners() == [(; event=:start, pid=old.pid)]

        # Each failure leaves the old process serving, owning its tasks, and
        # every caller sending to it; the candidate is stopped.
        function rolled_back(receipt, phase)
            @test (receipt.outcome, receipt.failed_phase) == (:rolled_back, phase) ||
                (@error "unexpected receipt" receipt; false)
            @test receipt.error isa String && !isempty(receipt.error)
            @test receipt.rollback.candidate_stopped
            receipt.new === nothing || @test process_exited(receipt.new.process)
            @test front_target(front, :counter).origin == old.origin
            @test service_peer(pages, :counter).origin == old.origin
            @test body(call(url * "/status"))["pid"] == old.pid
            @test occursin("counted by process $(old.pid)", String(call(url * "/report").body))
            @test owners_end((; event=:start, pid=old.pid))
            @test !process_exited(old.process)
        end
        targets = [front, pages]
        # A compile error must stop replacement at build, even on Julia 1.13.
        # Exclude @stdlib as Pkg.test does, including when run directly.
        receipt = replace_service!(targets, :counter;
            launch=launch_in(broken, entry; build=true, env=["JULIA_LOAD_PATH" => "@"]),
            headers=actor, timeout=60)
        rolled_back(receipt, :build)
        @test receipt.new === nothing && receipt.phases.build > 0
        build_output = last(split(receipt.error, "Last lines of"))
        @test occursin("BrokenCounter", build_output) && !occursin("Package Pkg not found", build_output)
        receipt = replace_service!(targets, :counter;
            launch=counter(julia=`$(joinpath(root, "no-such-julia"))`), headers=actor, timeout=60)
        rolled_back(receipt, :start)
        receipt = replace_service!(targets, :counter; launch=launch_in(project, crash),
            headers=actor, timeout=60)
        rolled_back(receipt, :bind)
        @test occursin("exited with code 3", receipt.error)
        receipt = replace_service!(targets, :counter;
            launch=launch_in(project, variant; args=[data_dir, "failing_status"]),
            headers=actor, warm=["/status"], timeout=60)
        rolled_back(receipt, :warm)
        @test occursin("500", receipt.error)
        # `ready` reaches the candidate alone.
        probed = Ref{Any}(nothing)
        receipt = replace_service!(targets, :counter; launch=counter(), headers=actor, timeout=60,
            ready=candidate -> (probed[] = body(candidate("GET", "/status")); false))
        rolled_back(receipt, :check)
        @test probed[]["pid"] == receipt.new.pid != old.pid
        # A caller that is draining refuses the switch; the front, switched
        # first, switches back.
        draining = ReplaceExample.runtime(:pages; data_dir, token, endpoints=Dict(:counter => old.origin))
        @test drain_service!(draining; timeout=1)
        receipt = replace_service!([front, draining], :counter; launch=counter(), headers=actor,
            timeout=60)
        rolled_back(receipt, :switch)
        @test [t.switched for t in receipt.targets] == [true, false]
        @test receipt.targets[2].status === :caller_draining
        @test only(receipt.rollback.switched_back).switched
        # The old process stops its tasks; the candidate cannot start them,
        # so the old process starts them again.
        receipt = replace_service!(targets, :counter;
            launch=launch_in(project, variant; args=[data_dir, "no_tasks"]),
            headers=actor, timeout=60)
        rolled_back(receipt, :handover)
        @test receipt.tasks.stopped_old === :stopped
        @test receipt.rollback.old_tasks_restarted === true
        @test owners_end((; event=:stop, pid=old.pid), (; event=:start, pid=old.pid))
        # Old tasks that outlast `task_timeout` fail the handover; the rollback
        # waits another `task_timeout` for them and restarts them. Here the
        # task takes 4 s to return, between one and two waits of 3 s.
        slow_dir = mkpath(joinpath(root, "slow"))
        slow = ReplaceExample.runtime(:counter; data_dir=slow_dir, token)
        slow_announcement = joinpath(root, "slow.json")
        slow_task = @async run_service(slow; announce=slow_announcement, drain_timeout=5,
            tasks=[:compactor => () -> (while service_task_sleep(0.05) end; sleep(4))])
        try
            @test timedwait(() -> isfile(slow_announcement) || istaskdone(slow_task), 120) === :ok
            slow_origin = JSON.parse(read(slow_announcement, String))["origin"]
            slow_pages = ReplaceExample.runtime(:pages; data_dir=slow_dir, token,
                endpoints=Dict(:counter => slow_origin))
            receipt = replace_service!(slow_pages, :counter; launch=counter(args=[slow_dir]),
                headers=actor, timeout=60, task_timeout=3)
            @test (receipt.outcome, receipt.failed_phase) == (:rolled_back, :handover) ||
                (@error "unexpected receipt" receipt; false)
            @test receipt.tasks.stopped_old === :stopping
            @test receipt.rollback.old_tasks_restarted === true
            @test receipt.rollback.candidate_stopped
            @test service_peer(slow_pages, :counter).origin == slow_origin
            compactor = only(service_observations(slow).snapshot.tasks)
            @test (compactor.state, compactor.starts) == (:running, 2)
        finally
            exit_slow = HTTP.Request("POST", "/__htmxobjects/services/control",
                ["X-HTMXO-Service-Token" => token, "X-HTMXO-Service-Contract" => contract,
                 "X-HTMXO-Service-Caller" => "pages", "X-HTMXO-Service-Audience" => "private",
                 "Content-Type" => "application/x-www-form-urlencoded", actor...],
                "action=exit&timeout=5")
            slow(exit_slow)
            @test timedwait(() -> istaskdone(slow_task), 30) === :ok
        end

        # The replacement, under load from requests that write and requests
        # that a peer forwards. The front and the pages runtime are addressed
        # through their own routes, as from another process.
        before = body(call(url * "/total"))["total"]
        running = Ref(true)
        added = Dict{Int,Int}()
        failed = Any[]
        # Each loop waits between requests: unpaced, three loops ran a
        # Windows runner out of client ports within a minute. A request that
        # fails in transport is recorded with the refused ones.
        function load_call(url, method="GET")
            sleep(0.05)
            try
                call(url, method)
            catch err
                push!(failed, (:transport, sprint(showerror, err)))
                nothing
            end
        end
        function write_loop()
            while running[]
                response = load_call(url * "/add?value=1", "POST")
                if response === nothing
                elseif response.status == 200
                    pid = body(response)["pid"]
                    added[pid] = get(added, pid, 0) + 1
                else
                    push!(failed, (response.status, String(response.body)))
                end
            end
        end
        reads = Ref(0)
        function read_loop()
            while running[]
                response = load_call(url * "/report")
                response === nothing && continue
                response.status == 200 ? (reads[] += 1) : push!(failed, (response.status, String(response.body)))
            end
        end
        writers = [@async(write_loop()) for _ in 1:2]
        reader = @async read_loop()
        @test timedwait(() -> sum(values(added); init=0) >= 5, 60) === :ok
        replaced = replace_service!([RemoteFront(url), RemoteRuntime(pages_origin)], :counter;
            launch=counter(build=true, env=["HTMXO_SERVICE_TOKEN" => token,
                                             "REPLACE_EXAMPLE_RELEASE" => "2"]),
            token, contract, headers=actor, warm=["/status", "/total"], timeout=60,
            # The build precompiles the whole test environment, which on a
            # slow host with a cold depot left too little of 600 s to start.
            launch_timeout=1800,
            ready=candidate -> candidate("GET", "/status").status == 200)
        final[] = replaced
        replaced.outcome === :replaced ||
            @error "the replacement did not succeed" replaced.failed_phase replaced.error replaced.phases replaced.targets
        new_pid = replaced.new === nothing ? nothing : replaced.new.pid
        @test timedwait(() -> get(added, new_pid, 0) >= 5, 60) === :ok
        running[] = false
        foreach(wait, writers)
        wait(reader)
        @test (replaced.outcome, replaced.failed_phase, replaced.error) == (:replaced, nothing, nothing)
        @test isempty(failed)
        @test get(added, old.pid, 0) >= 5 && get(added, new_pid, 0) >= 5
        @test reads[] > 0
        # No write was lost: every acknowledged value is in the journal.
        @test body(call(url * "/total"))["total"] == before + sum(values(added))
        @test body(call(url * "/status")) == Dict("pid" => new_pid, "release" => "2")
        @test front_target(front, :counter).origin == replaced.new.origin
        @test service_peer(pages, :counter).origin == replaced.new.origin
        @test [t.switched for t in replaced.targets] == [true, true]
        @test replaced.tasks == (; stopped_old=:stopped, started=[:compactor])
        @test replaced.drained === true && replaced.stopped === true
        @test replaced.rollback === nothing
        @test replaced.old == (; origin=old.origin, generation=old.generation)
        for phase in (:targets, :build, :start, :bind, :warm, :check, :switch, :handover, :drain, :stop)
            @test getproperty(replaced.phases, phase) >= 0
        end
        @test replaced.phases.total >= sum(getproperty(replaced.phases, p) for p in
            (:build, :start, :bind, :warm, :check, :switch, :handover))
        # The old process drained and exited on its own.
        @test process_exited(old.process) && success(old.process)
        # One compactor at a time: every run stopped before the next started.
        open_owner = nothing
        for record in owners()
            if record.event === :start
                @test open_owner === nothing
                open_owner = record.pid
            else
                @test open_owner == record.pid
                open_owner = nothing
            end
        end
        @test open_owner == new_pid
        @test owners_end((; event=:stop, pid=old.pid), (; event=:start, pid=new_pid))
        @test timedwait(() -> JSON.parse(read(ReplaceExample.summary_path(data_dir), String))["pid"] == new_pid,
            30) === :ok
    finally
        final[] === nothing || final[].new === nothing ||
            stop_service!(final[].new; token, contract, headers=actor, timeout=10)
        process_exited(old.process) || stop_service!(old; token, contract, headers=actor, timeout=10)
        exit_pages = HTTP.Request("POST", "/__htmxobjects/services/control",
            ["X-HTMXO-Service-Token" => token, "X-HTMXO-Service-Contract" => contract,
             "X-HTMXO-Service-Caller" => "counter", "X-HTMXO-Service-Audience" => "private",
             "Content-Type" => "application/x-www-form-urlencoded", actor...], "action=exit&timeout=5")
        pages(exit_pages)
        @test timedwait(() -> istaskdone(pages_task), 30) === :ok
        close(front_server)
        close(front)
    end
end
