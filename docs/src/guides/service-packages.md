# Service packages

A [service plan](service-slices.md) built from one root type loads the whole
application in every process, so a change anywhere rebuilds every service. To
build and restart one service on its own, put it in its own package (plus any
shared-core package) and describe its interface with a
[`ServiceManifest`](@ref). A manifest is plain JSON: each executed route's verb,
path template, kind (`:http`, `:ws`, `:sse` or `:stream`), exposure and the
resources it touches; the routes it forwards to peers; the resources it owns;
its background tasks; and a contract hash that changes exactly when that
interface does.

This requires HTMXObjects 0.1.282 or newer.

```@example service-packages
using HTMXObjects

@htmx struct Writer
    @post append(; value::Float64) = "appended"
    @get assess() = "total"
    @get status() = "writer"
end

@htmx struct Reader
    @get forecast() = dispatch(:GET, "/assess")
end

writer = service_manifest(Writer; name=:writer, routes=[:status, :append],
    internal=[:assess], owns=[:stream], resources=[:stream => [:append, :assess]])
reader = service_manifest(Reader; name=:reader, forwards=["GET /assess"])
```

In a real deployment `Writer` and `Reader` live in two packages, and neither
package loads the other. `service_manifest(Root; name, routes, internal,
forwards, owns, resources, tasks, streams)` takes the collections
`ServiceSlice` takes, over the package's own root. A forward names a peer route
as `"GET /assess"` or `(:GET, "/assess")`, optionally `=> :writer`; without a
destination the plan resolves it to the one other service that executes that
route. Only a resource's owner may execute a route that touches it, and a task
runs on an owned resource.

## Composing a plan from manifests

A deployment writes each manifest at build time with
[`write_service_manifest`](@ref). Every process reads them all with
[`read_service_manifest`](@ref), which refuses a file whose content no longer
matches its contract hash, and composes them with `service_plan(manifests;
resources)`:

```@example service-packages
dir = mktempdir()
write_service_manifest(joinpath(dir, "writer.json"), writer)
write_service_manifest(joinpath(dir, "reader.json"), reader)
plan = service_plan([read_service_manifest(joinpath(dir, "$name.json"))
                     for name in ("writer", "reader")])
[(s.name, public=[r.path for r in s.public], internal=[r.path for r in s.internal],
  forwards=s.forwards) for s in plan.slices]
```

Composition loads no service's code. It refuses two definitions of one route,
templates the router cannot tell apart (`/x/{a}` and `/x/{b}`), a mutation
executing in two services, a resource with no owner or two owners, a non-owner
executing a resource's route, and a forward no service or several services
execute. Each process then builds `ServiceRuntime(plan, name, app)` from an
instance of its own root; the runtime checks that the root still has the routes
its manifest names.

`service_manifest(plan, name)` derives the same manifest from a single-root
plan. An application can therefore run a slice from its whole package first and
move that slice into its own package later, keeping the manifest and its
contract. Composing the manifests of a single-root plan gives a plan with the
same routes, forwards and owners.

## Settings from the environment

One start script can serve any slice, or the whole application, when each
process takes its role from environment variables (0.1.317):

| variable | value |
| --- | --- |
| `HTMXO_SERVICE` | the slice this process serves |
| `HTMXO_SERVICE_TOKEN` | the deployment secret every service shares |
| `HTMXO_SERVICE_ENDPOINTS` | the peers it calls, `name=origin`, separated by commas |
| `HTMXO_SERVICE_CONTRACT` | the contract version, else the `contract` keyword |
| `HTMXO_SERVICE_MANIFEST_DIR` | optional: where to write `<slice>.json` |

[`service_settings`](@ref) reads and checks them. Without a token it returns
`nothing`, and the application runs unsplit:

```@example service-packages
function start(; port, env=ENV)
    settings = service_settings(env; contract="stream/v1")
    settings === nothing && return serve(; port)
    serve(ServiceRuntime(plan, settings, Reader()); port)
end
env = Dict("HTMXO_SERVICE" => "reader", "HTMXO_SERVICE_TOKEN" => "example-only",
    "HTMXO_SERVICE_ENDPOINTS" => "writer=http://127.0.0.1:9181")
settings = service_settings(env; contract="stream/v1")
```

The runtime writes its manifest when the directory is set, so a
[service front](service-front.md) can compose its plan from the files. An
incomplete setting is an `ArgumentError`, and the token never appears in an
error or when the settings are printed. `prefix="SHOP"` reads `SHOP`,
`SHOP_TOKEN` and so on. A [`ServiceLaunch`](@ref) passes the variables to a new
process as `env`.

## Manifests at run time

A running service answers authenticated peers at a reserved internal route with
its manifest; `service_manifest(runtime; peer, origin)` reads it from a peer or a
candidate process, and the observations snapshot carries its `manifest` contract
hash. When a candidate's hash differs from the plan's, its routes changed:
[`replace_service!`](@ref) moves a front to them
([Replacing a service process](service-replace.md)).

## Compiling and warming a service package

The compile plan stays inside the service package. `precompile_service(Root,
manifest)` uses [`precompile_routes!`](@ref) without running a body, so
routes that touch declared resources are compiled but never executed.
From 0.1.291 it selects the routes the service executes from its own
package. A mounted shared package can compile its routes once in its own
workload. To add one here use `precompile_service(Root, manifest;
compile=["/shared/status"])`. The compiler targets the required keywords
and defaults a request fills automatically, the fresh or memoized call
and, for an inferred result type, its renderer. A service package's module
defines its manifest and ends with
`@compile_workload precompile_service(Reader, manifest())` (PrecompileTools).
From 0.1.319 on the same call also compiles the methods an earlier process of
the service had to compile, which [`replace_service!`](@ref) stores in the
package ([replacing a service](service-replace.md)). A service with many routes
can pass `routes=false` and build with that list alone.
Once the service listens, `prewarm_routes!(base_url, service_warm_routes(Root,
manifest))` requests only its public `GET` routes that touch no declared
resource; mutations and streams are never requested:

```@example service-packages
precompile_service(Writer, writer)
[r.path for r in service_warm_routes(Writer, writer)]
```

## Example packages

`examples/service_packages/` holds a `SharedCore` package and the
`WriterService` and `ReaderService` packages; `serve.jl` writes a manifest or
serves one role. Each process loads only its own service package, and editing
`ReaderService` leaves `SharedCore` and `WriterService` built, which
`test/service_manifests.jl` checks with Julia's own cache state.
