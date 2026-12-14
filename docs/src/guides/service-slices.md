# Service slices

One authored application can run as a colocated service or as several Julia
processes. A `ServiceSlice` selects public routes, internal operations, explicit
forwarding boundaries and compile targets. Selections may overlap and may omit
parts of the application.

This API requires HTMXObjects 0.1.101 and DynamicObjects 0.5.19 or newer.

```@example service-plan
using HTMXObjects

@htmx struct Calculation
    twice(x::Int) = 2x
    @get assess(; x::Int) = string(twice(x))
    @get forecast(; x::Int) = dispatch(:GET, "/assess?x=$x")
    @get omitted() = "not selected"
end

plan = service_plan(Calculation, [
    ServiceSlice(:assessment; routes=[], internal=[:assess]),
    ServiceSlice(:forecast; routes=[:forecast], forwards=[:assess => :assessment],
                 compile=[:forecast, :assess]),
]);
[(s.name, public=[r.path for r in s.public], internal=[r.path for r in s.internal])
 for s in plan.slices]
```

The assessment process executes `/assess`, but that route is available only to
the forecast peer. The forecast process exposes `/forecast`. Neither exposes
`/omitted`. `compile=[:forecast, :assess]` makes both handler shapes compilation
targets in the forecast process; it does not expose or execute `/assess` there.
`precompile_routes!(plan, :forecast)` compiles without running operation bodies.

Collections accept route descriptors, names, concrete URLs and regular
expressions, as in [`precompile_routes!`](@ref). Use route descriptors or URLs
to distinguish the same operation mounted at different paths. Inherited mount
parameters and typed request parameters keep their ordinary route semantics.

## Local work and forwarding

Each slice has `execution` and `compilation` declaration selections.
DynamicObjects follows declared dependencies; HTMXObjects adds operation and
mount edges. Selections retain required declarations, context, external
boundaries, original records and edge-based reasons.

```@example service-plan
[(s.name, local_declarations=length(s.execution.required),
  external_boundaries=length(s.execution.boundaries)) for s in plan.slices]
```

Inspect `slice.execution.unresolved` for opaque, nested or missing declared
reads. These diagnostics remain visible while all definitions are retained;
they are not silently treated as a complete call graph. An empty list proves
neither purity nor complete coverage of arbitrary Julia helpers.

All application definitions are loaded in each process. Normal Julia property
calls and their dependencies remain local; service extraction does not rewrite
arbitrary Julia calls. Call [`dispatch`](@ref) at an explicit operation boundary.
Inside a service, it uses that slice's local and forwarded routes. A missing
local operation yields 404. A forwarding declaration must name a destination
which executes that operation locally; unresolved destinations fail at planning.

Internal routes are separate from the public interface. A peer is admitted only
to the routes that its slice explicitly forwards to this service. A caller cannot
turn every internal operation into a remotely callable endpoint.

```@example service-plan
function run_service(role; port, token)
    runtime = ServiceRuntime(plan, role, Calculation(); token,
        endpoints=Dict(:assessment => "http://127.0.0.1:9181"),
        contract="calculation/v1")
    serve(runtime; port)
end
nothing # hide
```

Call `run_service(:assessment; port=9181, token=ENV["HTMXO_SERVICE_TOKEN"])`
in one process and `run_service(:forecast; port=9182, token=ENV["HTMXO_SERVICE_TOKEN"])`
in another, loading the same application and plan in each.

Use one application instance and one service runtime per process. The shared
token identifies trusted deployment peers, and `contract` is an explicit
application protocol version. Configure trusted HTTP origins in `endpoints`;
use HTTPS when crossing an untrusted network. A contract mismatch returns 409.

## State, policy and process lifetime

Declare every operation which reads or writes a mutable resource, including
effectful GET routes, in `resources=[:stream => [:append, :assess]]`. Exactly
one slice must declare `owns=[:stream]`. Other slices must forward those
operations. Mutation routes cannot have two local owners even without a resource
declaration. Pure operations may overlap.

A local property dependency on an operation assigned to another resource owner
is rejected too: use `dispatch` at that boundary. The framework does not convert
a direct property call into a remote call.

Check [`service_owns`](@ref) before initializing owner state or starting singleton
background work. Use a retained [`RootProvider`](@ref) when state and caches must
survive requests. Ownership validation is a plan check: run only one active
generation of each mutable owner. Persistence and writer failover remain the
application's responsibility.

Put authentication and authorization middleware on `ServiceRuntime`, so public
requests, local dispatch and remote dispatch all apply it. `identity_headers`
selects headers inherited by nested dispatch (defaults: Authorization, Cookie
and X-Request-ID). Audience, language and request ID propagate; deployment
credentials are removed before application middleware runs. Application-specific
objects in request context are not serialized across processes.

Operations are blocking. A slice's own public `@ws` and `@sse` routes and
streamed Markdown answers stream to their client (see [Service streams](service-streams.md)
below); calls between services stay buffered. Speculative preload, polling
policies and cross-process `StaticExport` requests are unsupported. Automatic
page prestart, the process-global operation stream and Revise are disabled. Progress tokens
and cancellation handles do not migrate to a new process. A peer request has a
configurable `request_timeout` (60 seconds by default; overall deadline on HTTP
2; read timeout rounded up to whole seconds on HTTP 1). A transport failure returns 502; mutations are never
retried automatically because a lost response may follow a committed write.

Before stopping a process, call `drain_service!(runtime; timeout=30)`. It refuses
new requests with 503 (carrying `X-HTMXO-Service-Generation`) and waits for
admitted work to finish. `false` means work is still owned by that process; wait
again or handle the uncertain outcome before terminating it. The runtime never
cancels or transfers outstanding operations. Open streams are the exception:
after `stream_grace` seconds they are ended, as [Service streams](service-streams.md) describes. For same-origin replacement, close
the listener after draining and start the replacement on that port.

To replace one peer at a new HTTP origin without restarting the caller or
resetting its generation ID, `RootProvider` cache, metrics or other peers, use
[`switch_service_peer!`](@ref), [`drain_service_peer!`](@ref) and
[`service_peer`](@ref). `switch_service_peer!(runtime, peer, origin; ready,
expected_generation, candidate_generation, headers, timeout, drain_timeout)`
probes `origin` through authenticated `service_observations` (enforcing token,
contract, slice name and `accepting == true`) and runs any `ready(candidate)`
callback outside `runtime.lock`, isolating candidate requests from live traffic
and live metrics. On success, it atomically compare-and-swaps `peer`, pins the
target to its verified generation (rejecting mismatched replies with 502) and
tracks superseded targets while caller-side leases remain active. Wait on
`drain_service_peer!(runtime, peer; generation=result.previous, timeout=30)`
before draining the old worker so calls selected just before the switch finish
there cleanly. Refused switches leave the active peer intact; switching back to
a still-accepting previous origin rolls back. Unpinned static `endpoints` retain
same-port restart compatibility.

## Generated system view

Service topology and request observations require HTMXObjects 0.1.113 or newer.
The plan generates the system view with no separate diagram inventory.
[`service_topology`](@ref) projects `plan.descriptor` into `htmxobjects.service-topology/v1`
service blocks, one connection per source/destination pair and resource
ownership, with deterministic ordering and no property evaluation:

```@example service-plan
topology = service_topology(plan)
[(c.source, c.destination, [string(o.verb, " ", o.path) for o in c.operations])
 for c in topology.connections]
```

Its `htmxobjects.services` fragment holds service and resource nodes, `depends_on`
edges (`role=:local` or `:forward`, `exposure=:public` or `:internal`, forward
`destination`), `owns` edges and `guards` edges. `application_explorer_view(plan.descriptor)`
opens the compact Services view (`view=:map` or `selected` opens the full map);
`ReflectionRoutes(; plan)` mounts both through `@include`.

For a runtime page with live observations, mount the monitor before serving:

```@example service-plan
import HTTP
runtime = ServiceRuntime(plan, :forecast, Calculation(); token="example-only",
    endpoints=Dict(:assessment => "http://127.0.0.1:9181"),
    contract="calculation/v1", middleware=[next -> req -> begin
        HTTP.header(req, "X-Actor", "") == "operator" || return HTTP.Response(403)
        next(req)
    end])
mount_service_monitor!(runtime; path="/services", timeout=2)
service_observations(runtime).snapshot.metrics
```

This adds middleware-protected `/services`, `/services/topology` and
`/services/observations`, all readable while draining. Refresh reads peers
concurrently without background polling; unconfigured, denied, incompatible,
unavailable and stale peers stay distinct from an idle service. Cold compilation
counts toward the timeout.

## Request statistics

`ServiceRuntime` collects bounded statistics by default (`metrics=false` opts
out). Read local data with `service_observations(runtime)` or a peer with
`service_observations(runtime; peer=:assessment, headers=["X-Actor" => "operator"],
timeout=2)`. Peer reads apply deployment authentication, contract checks and
runtime middleware, inheriting request identity headers, audience and language.
The internal observation endpoint requires deployment authentication even when
no monitor page is mounted.

Each result carries status, check time and optional snapshot (JSON string keys
remotely, named tuples locally; failed reads omit the snapshot). Snapshots hold
the runtime's generation, start time, drain state, active requests, per-route
operations and per-destination forward aggregates (including pinned peer
generation and draining call counts). Counters reset on restart.
[`service_topology_view`](@ref) accepts observations from either accessor.

Operations record starts, completions, failures (HTTP >=400 or exceptions),
client/server/exception/transport categories, active calls, last activity and
latency (total, mean, maximum seconds; middleware through buffered response).
Transport 502s count in both server and transport categories; nested dispatch
counts each operation. Failed deployment authentication, unknown routes,
draining rejections and candidate readiness probes stay outside operation
counters. Recent totals cover the current monotonic second and preceding 59
seconds. Storage is fixed by selected templates and 60 buckets per route; no raw
URLs, bodies or identity headers are retained. Observation reads never count
themselves or evaluate application properties.

## Service packages and manifests

Since HTMXObjects 0.1.282. A plan built from one root type loads the whole application in every process,
so a change anywhere rebuilds every service. To build and restart one service on
its own, put it in its own package (plus any shared-core package) and describe
its interface with a [`ServiceManifest`](@ref). A manifest is plain JSON: each
executed route's verb, path template, kind (`:http`, `:ws`, `:sse` or
`:stream`), exposure and the resources it touches; the routes it forwards to
peers; the resources it owns; its background tasks; and a contract hash that
changes exactly when that interface does.

```julia
module ReaderService
using HTMXObjects, PrecompileTools
@htmx struct Reader
    @get forecast() = dispatch(:GET, "/assess")
end
manifest() = service_manifest(Reader; name=:reader, forwards=["GET /assess"])
@compile_workload precompile_service(Reader, manifest())
end
```

`service_manifest(Root; name, routes, internal, forwards, owns, resources,
tasks, streams)` takes the collections `ServiceSlice` takes, over the package's
own root. A forward names a peer route as `"GET /assess"` or `(:GET, "/assess")`,
optionally `=> :writer`; without a destination the plan resolves it to the one
other service that executes that route. Only a resource's owner may execute a
route that touches it, and a task runs on an owned resource.

A deployment writes each manifest at build time with
[`write_service_manifest`](@ref). Every process reads them all with
[`read_service_manifest`](@ref), which refuses a file whose content no longer
matches its contract hash, and composes them with `service_plan(manifests;
resources)`. Composition loads no service's code. It refuses two definitions
of one route, templates the router cannot tell apart (`/x/{a}` and `/x/{b}`), a
mutation executing in two services, a resource with no owner or two owners, a
non-owner executing a resource's route, and a forward no service or several
services execute. Each process then builds `ServiceRuntime(plan, name, app)`
from an instance of its own root; the runtime checks that the root still has
the routes its manifest names.

`service_manifest(plan, name)` derives the same manifest from a single-root
plan. An application can therefore run a slice from its whole package first and
move that slice into its own package later, keeping the manifest and its
contract. Composing the manifests of a single-root plan gives a plan with the
same routes, forwards and owners.

A running service answers authenticated peers at a reserved internal route with
its manifest; `service_manifest(runtime; peer, origin)` reads it from a peer or a
candidate process, and the observations snapshot carries its `manifest` contract
hash. Compare that hash with the plan's before switching callers to a candidate.

The compile plan stays inside the service package. `precompile_service(Root,
manifest)` compiles every route the service executes, through
[`precompile_routes!`](@ref), without running a body, so routes that touch
declared resources are compiled but never executed. Once the service listens,
`prewarm_routes!(base_url, service_warm_routes(Root, manifest))` requests only
its public `GET` routes that touch no declared resource; mutations and streams
are never requested.

`examples/service_packages/` holds a `SharedCore` package and the
`WriterService` and `ReaderService` packages; `serve.jl` writes a manifest or
serves one role. Each process loads only its own service package, and editing
`ReaderService` leaves `SharedCore` and `WriterService` built, which
`test/service_manifests.jl` checks with Julia's own cache state.

## Runnable process example

`examples/service_slices/application.jl` defines an ordered stream, assessment,
forecast, shared pure computation and an omitted route; `server.jl` runs it as
`whole`, `writer` or `reader`. Set `HTMXO_SERVICE_TOKEN` in both shells:

```sh
julia --project=. -t2,1 examples/service_slices/server.jl writer 9181 /tmp/slice-writer
julia --project=. -t2,1 examples/service_slices/server.jl reader 9182 /tmp/slice-reader http://127.0.0.1:9181
```

The example requires `X-Actor: demo`. Append with `POST /append?sequence=1&value=2`
on the writer, then request `GET /forecast?scale=3` on the reader (or run `whole`
as a colocated baseline). Each control directory writes `ready.json`; touching
`drain` stops gracefully. Use a fresh control directory per generation. Each
process mounts `/services`.

`test/service_processes.jl` verifies parity, same-origin reader replacement and
live multi-origin peer switching while preserving caller identity, state and
metrics, recording startup readiness and RSS (which includes shared pages and is
not PSS or peak memory). Loading fewer routes does not load fewer package
definitions.
