# Background tasks a service owns. A slice declares each task on a resource it
# owns (`ServiceSlice(...; tasks=[name => resource])` or a manifest's `tasks`);
# a process starts only its own slice's tasks, separately from `serve`, so a
# standby can warm without running writers. Stopping is cooperative: Julia
# cannot safely interrupt a task that is running on another thread.

const _SERVICE_TASK = ScopedValues.ScopedValue{Any}(nothing)
const _SERVICE_TASK_ERROR_BYTES = 2000

function _service_task_implementations(service::ServiceRuntime, implementations)
    declared = Set{Symbol}(t.name for s in service.plan.slices for t in s.tasks)
    table = Dict{Symbol,Any}()
    for entry in implementations
        entry isa Pair || throw(ArgumentError("a task implementation is a `task_name => function` pair"))
        name = Symbol(first(entry))
        haskey(table, name) && throw(ArgumentError("task $name has two implementations"))
        name in declared || throw(ArgumentError("task $name is not declared by any service of the plan"))
        table[name] = last(entry)
    end
    for name in keys(service.tasks)
        haskey(table, name) || throw(ArgumentError(
            "service $(service.name) declares task $name, but no implementation was given"))
    end
    table
end

function _service_task_run(service::ServiceRuntime, state::_ServiceTaskState, f)
    message = nothing
    try
        ScopedValues.with(() -> Base.invokelatest(f), _SERVICE_TASK => state)
    catch err
        message = sprint(showerror, err)
        sizeof(message) > _SERVICE_TASK_ERROR_BYTES &&
            (message = first(message, _SERVICE_TASK_ERROR_BYTES) * "…")
        @error "service task failed" service=service.name task=state.name resource=state.resource exception=(err, catch_backtrace())
    end
    lock(service.lock) do
        state.ended_at = time()
        state.error = message
        state.state = message !== nothing ? :failed : (@atomic state.stop) ? :stopped : :finished
    end
    nothing
end

"""
    start_service_tasks!(runtime, implementations) -> Vector{Symbol}

Start the background tasks this runtime's service declares, and no others.
`implementations` holds `task_name => f` pairs, where `f()` is the task's body,
run in its own task (`Threads.@spawn`). One table can serve every process of a
deployment: each runtime starts only the tasks its own slice declares (in
`ServiceSlice(...; tasks)` or its manifest), on resources that slice owns, and
its local tasks; a local task several services declare runs once in each. The
call is separate from `serve`, so a standby process can load and warm without
starting writers.

It refuses a declared task without an implementation, an implementation whose
name no service of the plan declares, and a start while any of these tasks is
still running or stopping. Returns the names it started.

A body that runs until it is stopped checks [`service_task_stopping`](@ref), or
waits with [`service_task_sleep`](@ref), which returns `false` as soon as
[`stop_service_tasks!`](@ref) asks it to stop. A body that throws is logged and
shows as `failed`, with its error, in [`service_observations`](@ref) and on the
monitor page; it is not restarted.
"""
function start_service_tasks!(service::ServiceRuntime, implementations)
    table = _service_task_implementations(service, implementations)
    lock(service.lock) do
        for (name, state) in service.tasks
            state.state in (:running, :stopping) && throw(ArgumentError(
                "task $name of service $(service.name) is still $(state.state); stop it first"))
        end
        started = sort!(collect(keys(service.tasks)); by=string)
        for name in started
            state, f = service.tasks[name], table[name]
            @atomic state.stop = false
            state.state = :running
            state.started_at = time()
            state.ended_at = nothing
            state.error = nothing
            state.starts += 1
            state.task = Threads.@spawn _service_task_run(service, state, f)
        end
        started
    end
end

"""
    stop_service_tasks!(runtime; timeout=30) -> Bool

Ask every running task of this runtime to stop, then wait at most `timeout`
seconds for them to return. Returns `true` only when none is still running.
Stopping is cooperative: [`service_task_stopping`](@ref) turns `true` and
[`service_task_sleep`](@ref) returns `false` at once, but a body that checks
neither keeps running until it returns, and its task shows as `stopping`.
Calling this again continues waiting. A stopped task can be started again with
[`start_service_tasks!`](@ref).

Before another process starts the same tasks, wait for `true`: one resource
must never have two running owners.
"""
function stop_service_tasks!(service::ServiceRuntime; timeout::Real=30)
    isfinite(timeout) && timeout >= 0 || throw(ArgumentError("timeout must be finite and nonnegative"))
    pending = lock(service.lock) do
        states = _ServiceTaskState[]
        for state in values(service.tasks)
            state.state === :running && (state.state = :stopping)
            state.state === :stopping || continue
            @atomic state.stop = true
            push!(states, state)
        end
        states
    end
    for state in pending
        lock(() -> notify(state.wake), state.wake)
    end
    stopped() = all(s -> s.task === nothing || istaskdone(s.task), pending)
    timedwait(stopped, timeout; pollint=0.01) === :ok
end

"""
    service_task_stopping() -> Bool

Whether [`stop_service_tasks!`](@ref) has asked the calling service task to
stop. Outside a task started by [`start_service_tasks!`](@ref) it is `false`.
Tasks the body starts itself inherit the answer.
"""
function service_task_stopping()
    state = _SERVICE_TASK[]
    state === nothing ? false : (@atomic state.stop)
end

"""
    service_task_sleep(seconds) -> Bool

Wait `seconds` inside a service task, ending early when the task is asked to
stop. Returns `true` after the full wait and `false` once a stop was requested,
so a loop reads `while service_task_sleep(interval) … end`. Outside a task
started by [`start_service_tasks!`](@ref) it is `sleep(seconds)` and returns
`true`.
"""
function service_task_sleep(seconds::Real)
    isfinite(seconds) && seconds >= 0 || throw(ArgumentError("seconds must be finite and nonnegative"))
    state = _SERVICE_TASK[]
    state === nothing && (sleep(seconds); return true)
    deadline = time() + seconds
    lock(state.wake) do
        while !(@atomic state.stop)
            remaining = deadline - time()
            remaining <= 0 && return true
            timer = Timer(_ -> lock(() -> notify(state.wake), state.wake), remaining)
            try
                wait(state.wake)
            finally
                close(timer)
            end
        end
        false
    end
end

# Observation records, in name order; read under the runtime's lock.
_service_task_records(service::ServiceRuntime) = [
    (; name=s.name, resource=s.resource, state=s.state, started_at=s.started_at,
        ended_at=s.ended_at, starts=s.starts, error=s.error)
    for s in sort!(collect(values(service.tasks)); by=s -> string(s.name))]

const _SERVICE_TASK_STATES = ("declared", "running", "stopping", "stopped", "finished", "failed")

function _service_valid_task(task)
    task isa AbstractDict && get(task, "name", nothing) isa AbstractString &&
        haskey(task, "resource") && (task["resource"] === nothing || task["resource"] isa AbstractString) &&
        get(task, "state", nothing) in _SERVICE_TASK_STATES &&
        all(k -> haskey(task, k) && _service_optional_number(task[k]), ("started_at", "ended_at")) &&
        get(task, "starts", nothing) isa Integer && !(task["starts"] isa Bool) && task["starts"] >= 0 &&
        haskey(task, "error") && (task["error"] === nothing || task["error"] isa AbstractString)
end
