# Service tasks

A [service slice](service-slices.md) that owns a resource often also runs
background work on it: a compactor, a flusher, a poller. Only the resource's
owner may run that work, and only while it is the active generation. A slice
declares such tasks on resources it owns; a process starts its own tasks
explicitly, separately from serving, so a standby process can load and warm
without starting writers.

This requires HTMXObjects 0.1.283 or newer.

```@example service-tasks
using HTMXObjects

@htmx struct Journal
    @post append(; entry::String) = "appended"
    @get latest() = "latest"
end

plan = service_plan(Journal, [
    ServiceSlice(:writer; routes=[:append], owns=[:journal], tasks=[:compactor => :journal]),
    ServiceSlice(:reader; routes=[:latest]),
]; resources=[:journal => [:append]])

writer = ServiceRuntime(plan, :writer, Journal(); token="t", contract="c")
reader = ServiceRuntime(plan, :reader, Journal(); token="t", contract="c")

compactions = Threads.Atomic{Int}(0)
tasks = [:compactor => () -> while service_task_sleep(0.01)
    Threads.atomic_add!(compactions, 1)
end]

(writer=start_service_tasks!(writer, tasks), reader=start_service_tasks!(reader, tasks))
```

`tasks` holds one `task_name => f` pair per task, where `f()` is the task's
body. Every process can pass the same table: each runtime starts only the
tasks its own slice declares, so the reader above starts nothing.
[`start_service_tasks!`](@ref) refuses a declared task without an
implementation, a name no service of the plan declares, and a second start
while a task still runs. A task on a resource belongs to one service of a
plan, and its resource must be one that service owns; manifests carry the same
declaration ([Service packages](service-packages.md)).

## Stopping

Stopping is cooperative. [`stop_service_tasks!`](@ref) asks every running task
of the runtime to stop and waits up to `timeout` seconds; it returns `true`
only when none is still running. Inside a task,
[`service_task_sleep`](@ref) waits like `sleep` but returns `false` as soon as
a stop is requested, so a loop reads `while service_task_sleep(interval) …
end`; [`service_task_stopping`](@ref) answers the same question without
waiting. A body that checks neither keeps running until it returns, and shows
as `stopping` meanwhile. Julia cannot safely interrupt a task that is running
on another thread, so nothing is interrupted.

```@example service-tasks
sleep(0.1)
stopped = stop_service_tasks!(writer; timeout=10)
(stopped, compacted=compactions[] > 0)
```

Before another process starts the same tasks, wait for `true`: a resource must
never have two running owners. A stopped task can be started again.

## Local tasks

Some background work writes no shared resource: a per-process health probe,
or a refresher that rebuilds a service's in-memory caches. Declare such a task
with its bare name, or as `name => nothing`. Any service may declare a local
task, even one that owns nothing, and several services may declare the same
name: each runs its own copy, and the monitor shows one row per service. A
name cannot be a local task in one service and a resource's task in another.

```@example service-tasks
plan = service_plan(Journal, [
    ServiceSlice(:writer; routes=[:append], owns=[:journal],
        tasks=[:compactor => :journal, :watchdog]),
    ServiceSlice(:reader; routes=[:latest], tasks=[:watchdog, :cache_refresher]),
]; resources=[:journal => [:append]])

writer = ServiceRuntime(plan, :writer, Journal(); token="t", contract="c")
reader = ServiceRuntime(plan, :reader, Journal(); token="t", contract="c")
idle = () -> while service_task_sleep(0.01) end
tasks = [:compactor => idle, :watchdog => idle, :cache_refresher => idle]
(writer=start_service_tasks!(writer, tasks), reader=start_service_tasks!(reader, tasks))
```

## The process's runtime

Code outside any request, such as a data-layer write or a loop, often needs
to know whether its process owns a resource, without a runtime passed to it. A
process that runs one service registers its runtime once, with
[`default_service_runtime!`](@ref), and such code asks
`service_owns(default_service_runtime(), resource)`.
[`default_service_runtime`](@ref) is `nothing` until a runtime is set, for
example while the application still runs unsplit, and `service_owns` refuses
`nothing`.

```@example service-tasks
default_service_runtime!(reader)
owns_journal = service_owns(default_service_runtime(), :journal)
default_service_runtime!(nothing)
(owns_journal, stopped=stop_service_tasks!(writer; timeout=10) && stop_service_tasks!(reader; timeout=10))
```

## Status and failures

Each runtime's [`service_observations`](@ref) snapshot lists its declared
tasks with their state (`declared`, `running`, `stopping`, `stopped`,
`finished` or `failed`), start and end times, number of starts and, for a
failed task, its error. A body that throws is logged and stays `failed`; it is
not restarted. A body that returns without being asked to stop shows as
`finished`. The page that [`mount_service_monitor!`](@ref) mounts shows the
same table for every service, read from each peer's observations.

```@example service-tasks
[(t.name, t.resource, t.state, t.starts) for t in service_observations(writer).snapshot.tasks]
```

A task's own background work, such as tasks its body starts, sees the same
stop request through `service_task_stopping()`.
