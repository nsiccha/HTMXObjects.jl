# Replacing a service process

A [service front](service-front.md) and [peer runtimes](service-slices.md) can
switch a service to another process. [`replace_service!`](@ref) does the
whole deployment step in one call: it builds and starts the new process,
warms and checks it, switches every caller, hands the service's
[tasks](service-tasks.md) over, and drains and stops the old process. A
failure before the new process takes over rolls everything back, and the
receipt says which phase failed and how long each one took.

This requires HTMXObjects 0.1.286 or newer.

## The service process

A replaceable process is a script that builds its runtime and passes it to
[`run_service`](@ref), with the implementations of its tasks:
`examples/service_replace/service.jl` takes a role and a data directory and
ends in `run_service(runtime; tasks)`.

`run_service` binds an ephemeral port and serves until it is asked to exit;
then it drains, stops the tasks and closes the listener. Started by a
[`ServiceLaunch`](@ref), it writes an announcement with its origin,
generation, deployment contract and manifest hash for the launcher to read.
It starts its tasks once the port is bound, except as a replacement
candidate, which waits for the handover.

A process run this way also answers control requests at
`/__htmxobjects/services/control`: start or stop its tasks, read, switch or
drain one of its peers, and exit. They need the deployment token and contract
and the identity headers its middleware asks for, like observation reads. A
runtime served any other way refuses them.

## Launching

A [`ServiceLaunch`](@ref) says how to start one process: the project, the
script, the role and its arguments, extra environment variables, and Julia
options such as `--threads=2,1` or `--compile=min`. [`launch_service`](@ref)
starts it and returns a [`LaunchedService`](@ref) once the process has
announced itself; [`stop_service!`](@ref) asks it to drain and exit.

```@example service-replace
using HTMXObjects

@htmx struct Counter
    @post add(; value::Int) = "added"
    @get total() = "0"
    @get report() = "report"
end

plan = service_plan(Counter, [
    ServiceSlice(:counter; routes=[:add, :total], owns=[:journal], tasks=[:compactor => :journal]),
    ServiceSlice(:pages; routes=[:report], forwards=[:total => :counter]),
]; resources=[:journal => [:add, :total]])

example = joinpath(pkgdir(HTMXObjects), "examples", "service_replace")
launch = ServiceLaunch(pkgdir(HTMXObjects), joinpath(example, "service.jl"), "counter";
    args=["/srv/counter"], env=Dict("REPLACE_EXAMPLE_RELEASE" => "2"),
    julia_args=`--threads=2,1`, build=false)
```

With `build=true`, the default, a separate process precompiles the project
first, so a compile error fails the `build` phase. A
[quick start](service-quick-start.md) skips the build when only functions
changed.

## Building with the methods the old process compiled

Most of a new process's first minute is Julia compiling each method at its first
use. From HTMXObjects 0.1.319 on, a launched process records the methods it
compiles (`trace` of its [`LaunchedService`](@ref)). A replacement with
`build=true` asks the old process for them, stores the list in
`service_methods/<service>.jl` in the service's package, and builds the package
with it. The package takes part by calling
[`precompile_service`](@ref) in its [workload](service-packages.md).

`receipt.methods` counts the statements that were `compiled`, `renamed` (a
closure an edit renumbered), `skipped` (gone from this version) and `rejected`
(no `precompile` statement). A list with nothing new rebuilds nothing.
`record=false` records nothing. Without a build, the new process keeps the list
for the next build (`receipt.methods.list`: `:kept`, 0.1.322).

## Preparing a standby before an edit

With HTMXObjects 0.1.291 or newer, [`ServiceStandby`](@ref) can load Julia,
HTMXObjects and a shared package before you edit the service. Pass it the
same `ServiceLaunch` you would use for a fresh process. Only preload packages
that stay the same between replacements. Leave the service package and any
package that imports it out of `preload`.

```@example service-replace
function edit_counter!(edit!, launch, targets, actor)
    standby = ServiceStandby(launch; preload=[:SharedCore], idle_timeout=900)
    try
        edit!()
        replace_service!(targets, :counter; launch=standby, headers=actor)
    finally
        close(standby)
    end
end
```

The child waits without running the entry script, binding a port or starting
tasks. The build still runs when `launch.build` is true. At `start` the child
checks the active project, manifests and local preferences, and the project
files and Julia sources under `src` and `ext` of HTMXObjects and the named
packages. A change aborts activation. Prepare a new standby when other
inputs to those packages change, such as generated data or a dependency
outside the list.

Each standby activates once. `close` stops a child still waiting after a
failed build or an abandoned edit. It leaves an activated service alone.
An unused child exits after `idle_timeout` seconds (default 600).
`receipt.standby.prepare` is the time spent before the call and is outside
`phases.total`. Once the child announces itself, `receipt.standby.activate`
equals `phases.start`. Compare `start + bind` with a fresh launch, whose
`receipt.standby` is `nothing`.

## Replacing

`replace_service!(targets, name; launch, …)` takes the callers to switch: a
[`ServiceFront`](@ref) or [`ServiceRuntime`](@ref) in this process, or a
[`RemoteFront`](@ref) (through [`mount_front_admin!`](@ref)'s routes) or a
[`RemoteRuntime`](@ref) (through the control requests) in another. All of
them must send `name` to the same process; that process is replaced. The
phases, in order:

1. `targets`: read where each target sends the service.
2. `build`, `start`, `bind`: precompile with the old process's methods, start the candidate, and wait for
   its announcement. `start` ends when the script reaches `run_service`.
3. `warm`: send the `warm` requests to the candidate alone. A refused
   connection or a 5xx answer fails the phase.
4. `check`: the candidate's observations must show it accepting requests with
   the announced generation, its contract must be the deployment's, and every
   target must be able to route to it (see "Changed routes" below).
   Then `ready(candidate)` must return `true`; `candidate(method, target)`
   sends one request to the candidate.
5. `switch`: switch each target, guarded by the old origin and pinned to the
   candidate's generation.
6. `handover`: the old process stops the tasks within `task_timeout`. Only
   then does the candidate start them.
7. `drain`: wait for requests the targets had already sent to the old process.
8. `stop`: ask the old process to drain and exit, and wait for it to go.

`timeout` bounds each request the replacement sends (10 s by default). A
process's first requests compile their paths, so a loaded host may need more.
`warm` defaults to nothing, because warming every route of a large slice can
take longer than the compilation it saves. Name the routes callers will hit
first.

## A process that already runs

From HTMXObjects 0.1.320 on, `launch=RunningService(origin)` switches to a
process something else started, such as a service manager. It skips `build`,
`start` and `bind`. Start the process with `HTMXO_SERVICE_TASKS=wait`, so that
its tasks wait for the handover; a candidate whose tasks already run is
refused.

A rollback leaves that process running with its tasks stopped, or asks it to
exit with `RunningService(origin; stop_on_rollback=true)`.

The process may also be the old one restarted at the same origin. Its running
tasks are then accepted, and nothing is drained or stopped.

## Changed routes

From 0.1.320 on, the candidate may serve other routes than the old process. A
[`ServiceFront`](@ref) composes a new plan from the candidate's manifest and
those of the other services, and takes it over in the same step as the switch.
A [`ServiceRuntime`](@ref) keeps its plan: the routes it exchanges with `name`,
and their events, must still fit it. If a target cannot route to the
candidate, `check` fails with the reason and nothing switches. A rollback
restores the old routes.

A service answers only the calls its own plan lists. If the candidate forwards
a new route to another service, first replace that one with a process whose
plan has the forward. A runtime target checks this; a front cannot.

The receipt's `routes` lists what was `added` and `removed`.

## Failures and rollback

A failure up to and including the handover rolls back: the old process
restarts the tasks it stopped, the switched targets switch back to it, and
the candidate is stopped. The old process serves throughout. After the
handover the candidate serves and owns the tasks, so a `drain` or `stop` that
does not finish is reported, not undone.

Here the front and the pages runtime send the counter to different
processes, so the replacement stops in its first phase, before anything is
started:

```@example service-replace
front = ServiceFront(plan; default=:pages, token="t", contract="c",
    targets=Dict(:counter => "http://127.0.0.1:9201", :pages => "http://127.0.0.1:9202"))
pages = ServiceRuntime(plan, :pages, Counter(); token="t", contract="c",
    endpoints=Dict(:counter => "http://127.0.0.1:9211"))
receipt = replace_service!([front, pages], :counter; launch)
(receipt.outcome, receipt.failed_phase, receipt.error)
```

The receipt also holds the old process (`origin`, `generation`), the new one
as a `LaunchedService` (or `nothing` if it never announced itself), each
target's switch status, which tasks were stopped and started, whether the old
process drained and stopped, and what the rollback restored:

```@example service-replace
receipt.phases
```

Phases that did not run are `nothing`; `total` includes the time between
phases.

## Tasks change owner once

A task's resource never has two running owners. The candidate's tasks wait
until the old process reports its own as stopped; a task that ignores the
stop request for `task_timeout` fails the handover, which then rolls back.
The rollback waits another `task_timeout` for the old tasks to return, then
restarts them; the receipt's `rollback.old_tasks_restarted` is `false` if it
could not. An old process that
refuses connections runs no tasks. One that answers but takes no control
requests, because it was not started by `run_service`, fails the handover if
its observations show running tasks.

## Process example

`examples/service_replace/` has a counter service, which owns a journal
directory and runs a compactor task, and a pages service that asks it for the
total. `replace.jl` launches both, serves a front in its own process, and
replaces the counter with release 2 while requests keep arriving:

```sh
julia --project=. -t2,1 examples/service_replace/replace.jl
julia --project=. -t2,1 examples/service_replace/replace.jl --standby
```

The second command prepares a standby first. Both print the receipt's phases,
the front's answers during the replacement, and the compactor's runs by
process. `test/service_replace.jl`
checks the same services under load: no failed request, no lost write, a
rollback from each phase from `build` to `handover`, and no compactor running
in two processes at once.

The candidate keeps running when its launcher exits. Its log and the build's
stay in the launch's `dir`.
