using TestItemRunner

@testitem "a service starts only the background tasks it owns and stops them cooperatively" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct TaskApp
        @get status() = "ok"
        @post append(; value::Int) = string(value)
        @get forecast() = "0"
    end
    plan = service_plan(TaskApp, [
        ServiceSlice(:writer; routes=[:status, :append], owns=[:stream],
            tasks=[:compactor => :stream, :flusher => :stream]),
        ServiceSlice(:reader; routes=[:forecast], owns=[:cache], tasks=[:refresher => :cache]),
    ]; resources=[:stream => [:append], :cache => []])
    writer = ServiceRuntime(plan, :writer, TaskApp(); token="t", contract="c")
    reader = ServiceRuntime(plan, :reader, TaskApp(); token="t", contract="c")
    states(rt) = Dict(String(t.name) => t.state for t in service_observations(rt).snapshot.tasks)

    # Before anything starts, every declared task is visible and not running.
    @test states(writer) == Dict("compactor" => :declared, "flusher" => :declared)
    @test states(reader) == Dict("refresher" => :declared)

    ticks = Dict(:compactor => Threads.Atomic{Int}(0), :flusher => Threads.Atomic{Int}(0),
                 :refresher => Threads.Atomic{Int}(0))
    seen_stopping = Threads.Atomic{Bool}(false)
    loop(name) = () -> begin
        while service_task_sleep(0.01)
            Threads.atomic_add!(ticks[name], 1)
        end
        seen_stopping[] = service_task_stopping()
    end
    # A task the body starts itself sees the same stop request (documented on
    # `service_task_stopping`).
    child_saw_stop = Threads.Atomic{Bool}(false)
    flusher() = wait(Threads.@spawn begin
        while service_task_sleep(0.01)
            Threads.atomic_add!(ticks[:flusher], 1)
        end
        child_saw_stop[] = service_task_stopping()
    end)
    # One table for every process: each runtime starts only its own tasks.
    table = [:compactor => loop(:compactor), :flusher => flusher, :refresher => loop(:refresher)]

    # Refusals start nothing.
    @test_throws ArgumentError start_service_tasks!(writer, [:compactor => loop(:compactor)])
    @test_throws ArgumentError start_service_tasks!(writer, vcat(table, [:unknown => () -> nothing]))
    @test_throws ArgumentError start_service_tasks!(writer, [table; :compactor => () -> nothing])
    @test_throws ArgumentError start_service_tasks!(writer, [:compactor])
    @test states(writer) == Dict("compactor" => :declared, "flusher" => :declared)

    @test start_service_tasks!(writer, table) == [:compactor, :flusher]
    @test timedwait(() -> ticks[:compactor][] > 2 && ticks[:flusher][] > 2, 30) === :ok
    @test ticks[:refresher][] == 0
    @test states(writer) == Dict("compactor" => :running, "flusher" => :running)
    @test states(reader) == Dict("refresher" => :declared)
    # A running task cannot be started twice.
    @test_throws ArgumentError start_service_tasks!(writer, table)

    started = time()
    @test stop_service_tasks!(writer; timeout=30)
    @test time() - started < 10
    @test seen_stopping[]
    @test child_saw_stop[]
    @test states(writer) == Dict("compactor" => :stopped, "flusher" => :stopped)
    record = only(filter(t -> t.name === :compactor, service_observations(writer).snapshot.tasks))
    @test record.resource === :stream && record.starts == 1 && record.error === nothing
    @test record.started_at <= record.ended_at
    # Stopping again is immediate, and a stopped task can start again.
    @test stop_service_tasks!(writer; timeout=0)
    @test start_service_tasks!(writer, table) == [:compactor, :flusher]
    @test stop_service_tasks!(writer; timeout=30)
    @test only(filter(t -> t.name === :compactor, service_observations(writer).snapshot.tasks)).starts == 2

    @test start_service_tasks!(reader, table) == [:refresher]
    @test stop_service_tasks!(reader; timeout=30)
    @test states(reader) == Dict("refresher" => :stopped)

    # Outside a service task the helpers are inert.
    @test !service_task_stopping()
    @test service_task_sleep(0)
    @test_throws ArgumentError service_task_sleep(-1)
    @test_throws ArgumentError service_task_sleep(Inf)
    @test_throws ArgumentError stop_service_tasks!(writer; timeout=-1)
end

@testitem "service task failures, early returns and slow stops stay visible" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct TaskFailureApp
        @get status() = "ok"
    end
    plan = service_plan(TaskFailureApp, [
        ServiceSlice(:worker; routes=[:status], owns=[:queue],
            tasks=[:crasher => :queue, :oneshot => :queue, :stubborn => :queue]),
    ]; resources=[:queue => []])
    runtime = ServiceRuntime(plan, :worker, TaskFailureApp(); token="t", contract="c")
    release = Base.Event()
    tasks = [
        :crasher => () -> error("queue went away"),
        :oneshot => () -> nothing,
        # Ignores the stop request until released.
        :stubborn => () -> wait(release),
    ]
    @test_logs (:error, r"service task failed") match_mode=:any begin
        start_service_tasks!(runtime, tasks)
        @test timedwait(() -> begin
            byname = Dict(t.name => t for t in service_observations(runtime).snapshot.tasks)
            byname[:crasher].state === :failed && byname[:oneshot].state === :finished
        end, 30) === :ok
    end
    byname = Dict(t.name => t for t in service_observations(runtime).snapshot.tasks)
    @test occursin("queue went away", byname[:crasher].error)
    @test byname[:crasher].ended_at !== nothing
    @test byname[:oneshot].error === nothing
    @test byname[:stubborn].state === :running

    # A task that does not cooperate keeps the stop pending, visibly.
    @test !stop_service_tasks!(runtime; timeout=0.2)
    byname = Dict(t.name => t for t in service_observations(runtime).snapshot.tasks)
    @test byname[:stubborn].state === :stopping
    # A restart is refused while it still runs.
    @test_throws ArgumentError start_service_tasks!(runtime, tasks)
    notify(release)
    @test stop_service_tasks!(runtime; timeout=30)
    byname = Dict(t.name => t for t in service_observations(runtime).snapshot.tasks)
    @test byname[:stubborn].state === :stopped
    # Failed and finished tasks keep their state through a later stop.
    @test byname[:crasher].state === :failed
    @test byname[:oneshot].state === :finished
end

@testitem "service task names are unique in a plan" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct TaskNameApp
        @get a() = "a"
        @get b() = "b"
    end
    @test_throws ArgumentError service_plan(TaskNameApp, [
        ServiceSlice(:one; routes=[:a], owns=[:x], tasks=[:sweeper => :x]),
        ServiceSlice(:two; routes=[:b], owns=[:y], tasks=[:sweeper => :y]),
    ]; resources=[:x => [], :y => []])
    one = service_manifest(TaskNameApp; name=:one, routes=[:a], owns=[:x], tasks=[:sweeper => :x])
    two = service_manifest(TaskNameApp; name=:two, routes=[:b], owns=[:y], tasks=[:sweeper => :y])
    @test_throws ArgumentError service_plan([one, two])
    other = service_manifest(TaskNameApp; name=:two, routes=[:b], owns=[:y], tasks=[:reaper => :y])
    @test [t.name for s in service_plan([one, other]).slices for t in s.tasks] == [:sweeper, :reaper]

    # A local task (no resource) may repeat across services; one name cannot be
    # a local task in one service and a resource's task in another.
    plan = service_plan(TaskNameApp, [
        ServiceSlice(:one; routes=[:a], owns=[:x], tasks=[:sweeper => :x, :probe]),
        ServiceSlice(:two; routes=[:b], tasks=[:probe => nothing, "refresher"]),
    ]; resources=[:x => []])
    @test [(s.name, t.name, t.resource) for s in plan.slices for t in s.tasks] ==
        [(:one, :sweeper, :x), (:one, :probe, nothing), (:two, :probe, nothing), (:two, :refresher, nothing)]
    @test_throws ArgumentError service_plan(TaskNameApp, [
        ServiceSlice(:one; routes=[:a], owns=[:x], tasks=[:probe => :x]),
        ServiceSlice(:two; routes=[:b], tasks=[:probe]),
    ]; resources=[:x => []])
    @test_throws ArgumentError service_plan(TaskNameApp, [
        ServiceSlice(:one; routes=[:a], tasks=[:probe]),
        ServiceSlice(:two; routes=[:b], owns=[:y], tasks=[:probe => :y]),
    ]; resources=[:y => []])
    @test_throws ArgumentError service_plan(TaskNameApp, [
        ServiceSlice(:one; routes=[:a], tasks=[:probe, :probe => nothing]),
    ])
    @test_throws ArgumentError ServiceSlice(:one; routes=[:a], tasks=[1])

    # Manifests carry local tasks through JSON, and compose the same way.
    local_one = service_manifest(TaskNameApp; name=:one, routes=[:a], owns=[:x],
        tasks=[:sweeper => :x, :probe])
    local_two = service_manifest(TaskNameApp; name=:two, routes=[:b], tasks=[:probe])
    @test local_two.tasks == [(; name=:probe, resource=nothing)]
    path = tempname() * ".json"
    write_service_manifest(path, local_one)
    @test occursin("\"resource\":null", read(path, String))
    reread = read_service_manifest(path)
    @test reread.tasks == local_one.tasks && reread.contract == local_one.contract
    # The single-root plan derives the same manifest.
    @test service_manifest(plan, :one).tasks == local_one.tasks
    @test service_manifest(plan, :one).contract == local_one.contract
    rm(path)
    composed = service_plan([reread, local_two])
    @test [(s.name, t.name, t.resource) for s in composed.slices for t in s.tasks] ==
        [(:one, :probe, nothing), (:one, :sweeper, :x), (:two, :probe, nothing)]
    @test_throws ArgumentError service_plan([
        service_manifest(TaskNameApp; name=:one, routes=[:a], owns=[:x], tasks=[:probe => :x]),
        local_two])
end

@testitem "local tasks run in each service that declares them, and the process has one default runtime" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct LocalTaskApp
        @get page() = "page"
        @post write(; value::Int) = string(value)
    end
    plan = service_plan(LocalTaskApp, [
        ServiceSlice(:control; routes=[:write], owns=[:state],
            tasks=[:writer => :state, :watchdog]),
        # The read front owns nothing but refreshes its own memos.
        ServiceSlice(:front; routes=[:page], tasks=[:watchdog, :memo_refresher]),
    ]; resources=[:state => [:write]])
    control = ServiceRuntime(plan, :control, LocalTaskApp(); token="t", contract="c")
    front = ServiceRuntime(plan, :front, LocalTaskApp(); token="t", contract="c")
    runs = Dict(name => Threads.Atomic{Int}(0) for name in (:writer, :watchdog, :memo_refresher))
    body(name) = () -> while service_task_sleep(0.01)
        Threads.atomic_add!(runs[name], 1)
    end
    table = [:writer => body(:writer), :watchdog => body(:watchdog), :memo_refresher => body(:memo_refresher)]
    try
        @test start_service_tasks!(control, table) == [:watchdog, :writer]
        @test start_service_tasks!(front, table) == [:memo_refresher, :watchdog]
        records(rt) = Dict(t.name => t for t in service_observations(rt).snapshot.tasks)
        @test timedwait(() -> all(r -> r[] > 2, values(runs)), 30) === :ok
        @test records(control)[:watchdog].resource === nothing
        @test records(front)[:watchdog].state === :running
        @test records(front)[:memo_refresher].resource === nothing
        # Each service's copy stops with its own runtime.
        @test stop_service_tasks!(front; timeout=30)
        @test records(front)[:watchdog].state === :stopped
        @test records(control)[:watchdog].state === :running
        @test stop_service_tasks!(control; timeout=30)
        @test records(control)[:watchdog].state === :stopped

        # The runtime answers ownership itself.
        @test service_owns(control, :state) && !service_owns(front, :state)
        @test_throws ArgumentError service_owns(front, :unknown)

        # One process-wide default runtime, for code outside any request.
        @test default_service_runtime() === nothing
        @test_throws ArgumentError service_owns(default_service_runtime(), :state)
        @test default_service_runtime!(front) === front
        @test default_service_runtime() === front
        @test !service_owns(default_service_runtime(), :state)
        @test fetch(Threads.@spawn service_owns(default_service_runtime(), :state)) == false
        default_service_runtime!(control)
        @test service_owns(default_service_runtime(), :state)
        @test default_service_runtime!(nothing) === nothing
        @test default_service_runtime() === nothing
    finally
        stop_service_tasks!(control; timeout=5)
        stop_service_tasks!(front; timeout=5)
        default_service_runtime!(nothing)
    end
end

@testitem "remote observations and the monitor page show a peer's tasks" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    import JSON
    @htmx struct TaskPeerApp
        @get status() = "ok"
        @get read() = "r"
    end
    plan = service_plan(TaskPeerApp, [
        ServiceSlice(:owner; routes=[:status], owns=[:journal], tasks=[:journaler => :journal, :probe]),
        ServiceSlice(:front; routes=[:read]),
    ]; resources=[:journal => []])
    owner = ServiceRuntime(plan, :owner, TaskPeerApp(); token="t", contract="c")
    port = free_port()
    server = HTTP.serve!(owner, "127.0.0.1", port; verbose=false)
    front = ServiceRuntime(plan, :front, TaskPeerApp(); token="t", contract="c",
        endpoints=Dict(:owner => "http://127.0.0.1:$port"))
    try
        start_service_tasks!(owner, [:journaler => () -> while service_task_sleep(0.05) end,
                                     :probe => () -> while service_task_sleep(0.05) end])
        observed = service_observations(front; peer=:owner, timeout=30)
        @test observed.status === :ok
        task, probe = observed.snapshot["tasks"]
        @test task["name"] == "journaler" && task["resource"] == "journal"
        @test task["state"] == "running" && task["starts"] == 1 && task["error"] === nothing
        @test HTMXObjects._service_valid_task(task)
        # A local task's resource is null.
        @test probe["name"] == "probe" && probe["resource"] === nothing && probe["state"] == "running"
        @test HTMXObjects._service_valid_task(probe)
        @test !HTMXObjects._service_valid_task(delete!(Dict{String,Any}(probe), "resource"))
        snapshot = Dict{String,Any}(observed.snapshot)
        @test !HTMXObjects._service_valid_task(merge(Dict{String,Any}(task), Dict("state" => "sleeping")))
        @test !HTMXObjects._service_valid_snapshot(merge(snapshot, Dict("tasks" => [Dict("name" => 1)])))
        # Older peers send no tasks.
        @test HTMXObjects._service_valid_snapshot(delete!(copy(snapshot), "tasks"))

        mount_service_monitor!(front; timeout=30)
        page = String(front(HTTP.Request("GET", "/services")).body)
        @test occursin("Tasks", page) && occursin("journaler", page) && occursin("running", page)
        @test occursin("<td>local</td>", page)
        @test stop_service_tasks!(owner; timeout=30)
        page = String(front(HTTP.Request("GET", "/services")).body)
        @test occursin("stopped", page)
    finally
        stop_service_tasks!(owner; timeout=5)
        close(server)
    end
end
