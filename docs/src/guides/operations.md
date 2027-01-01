# Operations

Choose whether a route answers inline or uses the framework's operation
lifecycle, and inspect the requests and jobs that the application tracks.

## Execution policy

```@example operations
using HTMXObjects
@htmx struct ReadyRoutes
    @get index() = h.p("Ready")
end
route!(ReadyRoutes(); prefix="/ready", operation_policy=:blocking);
response = dispatch(:GET, "/ready/";
    headers=["HX-Request" => "true"]);
result = (status=response.status, body=String(response.body))
@assert result == (status=200, body="<p>Ready</p>") # hide
foreach(println, pairs(result))
```

`:blocking` answers in the current request and is appropriate for this small,
deterministic example. The default [`OperationPolicy`](@ref) is `:auto`, which
waits up to `grace_period` seconds (default `0.25`; pass any non-negative
finite number of seconds, with `0` deferring immediately) before switching a
pending-capable HTMX request or direct page visit to a progress poller.
`:polling` explicitly chooses the polling transport. Read the policy's
conditions before relying on a response being the final result of expensive
work.

Keep an expensive calculation on its owning data object. A request can then
refer to that calculation without creating a separate data cache in the web
layer. If work continues after the initial response, the browser must follow
the returned lifecycle rather than treating a pending fragment as a completed
result. A build-time example should dispatch with a policy that waits for the
output it claims to show.

### Words and controls of the progress display

An app states how its progress displays read once, on its root struct. The
declarations reach every automatic poller, progress tree and job board of its
pages:

```@example operations
using Treebars: treebar_texts
@htmx struct Simulator
    __progress_texts__ = treebar_texts(:en,
        DynamicObjects.progress_notes => (loading_packages = "Starting the simulator",);
        polling = "Calculating")
    __progress_pause__ = false
    @get index() = h.p(HTMXObjects.page_progress_texts().polling)
end
route!(Simulator(); prefix="/simulator", operation_policy=:blocking);
response = dispatch(:GET, "/simulator/"; headers=["HX-Request" => "true"]);
body = String(response.body)
@assert body == "<p>Calculating</p>" # hide
body
```

`__progress_texts__` replaces the built-in words of the language it is written
in, here English; the page's `__lang__` still chooses the language. An app in two
languages declares a tuple with one `treebar_texts(…)` for each. It needs
Treebars 0.1.23 or newer; an older one keeps its built-in words.
`__progress_pause__ = false` leaves out the pause control, which only freezes the
display while the work runs on. A struct mounted below the root can declare its
own, and `nothing` keeps the enclosing struct's.

## Run a bounded graph operation

A route, a build job and a deployment check can all call the same graph
property. This example translates a small arithmetic expression to a stack
instruction. Both callers get the same permission check and byte limit.

```@example operations
function compile_add(source, envelope, output, diagnostics)
    expr = Meta.parse(source)
    if Meta.isexpr(expr, :call, 3) && expr.args[1] === :(+) &&
            all(x -> x isa Int, expr.args[2:3])
        return ExecutionResult(value=(op=:add, operands=Tuple(expr.args[2:3])))
    end
    print(diagnostics, "expected two integer literals joined by +")
    ExecutionResult(:failed)
end

@htmx struct CompilePage
    compiler::Executor
    permissions::CapabilityPolicy
    limits::ResourceEnvelope
    addition::ApplicationWorkload = ApplicationWorkload(:compile_model, "2 + 3";
        check=r -> r.value == (op=:add, operands=(2, 3)))
    @fresh compile_model(source; context) = execute(compiler, source;
        capability=permissions, envelope=limits, context)
    @fresh readiness(caller) = execution_availability(compiler;
        capability=permissions, envelope=limits, context=caller)
    @post compile(; source::String) = let caller = get(__req__.context, :principal, :guest)
        outcome = compile_model(source; context=caller)
        status = outcome.status === :ok ? 200 : outcome.status === :refused ? 403 : 422
        HTTP.Response(status, string(outcome.status))
    end
end

app = CompilePage(Executor(compile_add), CapabilityPolicy(==(:builder)),
    ResourceEnvelope(input_bytes=128, stdout_bytes=1024, stderr_bytes=256))
result = run_workload(app, application_workloads(app).addition; context=:builder)
@assert result.status === :ok # hide
@assert app.readiness(:guest) === :refused # hide
result.value
```

The application supplies caller identity. In this example its middleware sets
`req.context[:principal]`, and the tool supplies its own trusted context.
`@fresh` rechecks permission and capacity on every invocation. To show current
availability in a `semantic_app` form, read the same `readiness(caller)` property
in its `submit` and `submit_attrs` callbacks. Type-level
`application_descriptor(CompilePage)` exposes the declared dependencies without
checking permission or starting a compile.

An [`Executor`](@ref) applies its concurrency limit across calls sharing that
instance in one process. Use `@queued` when excess work should wait.
`execute` returns `:saturated` when its slots are occupied. Keep hard
wall-time, memory and task enforcement in the host adapter. Declare the limits
it can enforce using `hard_limits` and check the envelope before launching
work. An unsupported hard limit produces `:unavailable`. For custom inputs or
a syntax-node limit, pass `measure(input, Val(dimension))` to the executor.
Stream diagnostics to the two provided buffers. Adapters that launch children
own termination, bounded pipe draining and cleanup.

Precompile and acceptance tools read the same [`ApplicationWorkload`](@ref)
from the mounted object. [`run_workload`](@ref) throws when either the status
or the value differs from the example's expectation. Keep application behavior
on graph properties. A function below the graph can implement a compiler
primitive, a library callback or a process entry point.

## Run a command within limits

[`command_executor`](@ref) covers one common host adapter: a trusted command
that reads its request on standard input and answers on standard output. This
example counts the words of a text in a separate Julia process.

```@example operations
counter = `$(Base.julia_cmd()) --startup-file=no -e 'print(length(split(read(stdin, String))))'`
commands = command_executor(concurrency=2)
count_words(text; context) = execute(commands,
    BoundedCommand(counter, Vector{UInt8}(text); response_bytes=16);
    capability=CapabilityPolicy(==(:builder)), context,
    envelope=ResourceEnvelope(wall_seconds=60, stderr_bytes=4096))
counted = count_words("three short words"; context=:builder)
@assert counted.status === :ok # hide
@assert count_words("three short words"; context=:guest).status === :refused # hide
String(copy(counted.value))
```

A successful result holds the response as raw bytes in `value`. The
application validates and decodes them, because a child that processed
untrusted input can write anything. `stderr_raw` preserves bounded diagnostic
bytes; `stderr` is valid display text with invalid characters replaced by `?`.
An unsuccessful child's standard output likewise has `stdout_raw` and `stdout`;
successful stdout lives only in `value`. Decide separately what a public response
shows. An exit code outside the command's `success_codes` returns `:failed`
with that code in `exit_code`, and a terminating signal returns `:signaled`. A
compiler that exits with 1 after reporting diagnostics takes
`success_codes=(0, 1)`.

Starting with HTMXObjects 0.1.227, applications can strictly validate both streams
without losing invalid diagnostic bytes. Validate the command response above:

```@example operations
counted.status === :ok || error("command did not complete: $(counted.status)")
diagnostics = String(vcat(counted.value, counted.stderr_raw))
isvalid(diagnostics) || error("command returned invalid UTF-8 diagnostics")
@assert diagnostics == "3" # hide
diagnostics
```

The raw vectors own their storage and keep the exact prefix up to each byte
limit, even if it ends inside a character. The display strings keep complete
characters within those same limits. Concatenation above copies the bytes;
use `String(copy(result.stderr_raw))` to decode one vector without consuming it.

Both streams are read while the child runs. A response longer than
[`BoundedCommand`](@ref)'s `response_bytes`, or standard error longer than the
envelope's `stderr_bytes`, returns `:output_limit` without a value. At the
envelope's `wall_seconds` the child is stopped and the result is `:timeout`.
Interrupting the calling task stops the child the same way. Every outcome
releases its slot. A full executor answers `:saturated` at once and starts
nothing, so a retry policy calls `execute` again on each attempt.

Wall time is the only hard limit this executor enforces. It signals the
process it started and no other, and an envelope that requests `memory_bytes`
or `tasks` returns `:unavailable`. Put a sandbox or a resource-limiting
launcher in the command itself, and build that command from application
configuration.

## Runtime inspection

```@example operations
@htmx struct MonitoredApp
    @include runtime = RuntimeRoutes()
    @get index() = h.p("Application")
end
foreach(println, [(r.verb, r.path) for r in reflect(MonitoredApp)])
```

`RuntimeRoutes` provides the mountable runtime surface. `runtime_snapshot`
reads a tracker's state; `track_requests` supplies request instrumentation.
Application-owned background work can be registered with `track_job!`, and
`jobs_board` renders tracked jobs. Tracking a job and scheduling a job are
different responsibilities; `configure_job_queue!` configures the queue.

Expose operational controls only where the application's access policy allows
them. An administrative route is not an authentication mechanism. The
[runtime reference](../reference/runtime.md) groups the tracker, job, error and
streaming interfaces and links to their source contracts.

## Error boundary

A failed request has an HTTP status and a response body. Inspect both; a
successful transport does not imply that the returned HTML represents a
successful calculation. HTMXObjects records errors through its error recorder
and carries the error identifier in error responses. `CallerFault` distinguishes
caller-facing failures, while `ErrorTexts` supplies the words shown to readers.

Use `dispatch` to diagnose the route itself. Use an HTTP request through the
listener when diagnosing middleware or server behaviour, and a browser when
diagnosing polling, swapping or loaded assets. Each check observes a different
boundary.

The [sample browser](../examples/sample-browser.md) uses blocking dispatch and
asserts the response content before displaying it.
