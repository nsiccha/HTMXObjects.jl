# Service mounts and raw handlers

A [service slice](service-slices.md) isolates its own router from the
process-global router, so `@htmx` routes declared on other slices never leak
across processes. Applications often also serve two kinds of non-`@htmx`
endpoints:

1. **File and vendor mounts** created with [`vendorfiles`](@ref),
   [`staticfiles`](@ref) or [`dynamicfiles`](@ref) (for example `/vendor` for
   bundled client libraries and the linked HTMXObjects runtime, or `/docs` for
   static assets).
2. **Raw HTTP handlers** registered outside `@htmx`, such as catch-all reverse
   proxies (`* /p/{slug}`, `* /p/{slug}/**`) or raw health endpoints.

Both are declared as pure data on [`ServiceSlice`](@ref) and
[`service_manifest`](@ref), so a [`ServicePlan`](@ref), its JSON manifests and
a [`ServiceFront`](@ref) know which slice owns them without importing handler
functions. This requires HTMXObjects 0.1.287 or newer.

## File and vendor mounts

List the mount prefixes a slice should serve in `mounts=["/vendor", "/docs"]`
(normalized to a leading `/`, without a trailing slash except for `"/"`).
When `vendorfiles`, `staticfiles` or `dynamicfiles` has already been called in
the process, [`ServiceRuntime`](@ref) attaches each declared mount from
HTMXObjects' mount registry and refuses any declared prefix that was never
mounted.

For tests or multi-runtime processes that must not touch the process-global
router, mount runtime-private copies with `vendorfiles(runtime, ...)`,
`staticfiles(runtime, ...)` or `dynamicfiles(runtime, ...)` inside the
`ServiceRuntime` `do`-block constructor (or call them afterward to replace a
declared mount on an existing runtime):

```@example service-mounts
using HTMXObjects, HTTP

@htmx struct Portal
    @get index() = "portal"
    @post save(; note::String) = "saved:" * note
end

plan = service_plan(Portal, [
    ServiceSlice(:readfront; routes=[:index], mounts=["/docs"]),
    ServiceSlice(:control; routes=[:save], owns=[:store],
        handlers=["* /p/{slug}", "* /p/{slug}/**"]),
]; resources=[:store => [:save, "* /p/{slug}", "* /p/{slug}/**"]])

docs_dir = mktempdir()
write(joinpath(docs_dir, "hello.txt"), "hello from docs")

proxy_fn(req) = HTTP.Response(200, "proxied " * req.method * " " * req.target)
raw_handlers = [
    "* /p/{slug}" => proxy_fn,
    "* /p/{slug}/**" => proxy_fn,
]

readfront = ServiceRuntime(plan, :readfront, Portal();
        token="t", contract="1", handlers=raw_handlers, warn_unclaimed=false) do rt
    staticfiles(rt, docs_dir, "/docs")
end
control = ServiceRuntime(plan, :control, Portal();
        token="t", contract="1", handlers=raw_handlers, warn_unclaimed=false)

(
    doc = String(readfront(HTTP.Request("GET", "/docs/hello.txt")).body),
    proxied = String(control(HTTP.Request("POST", "/p/demo/run?__htmxo_poll=1")).body),
)
```

Each declared mount records one bounded metric key (`(:GET, "/docs/**")`)
instead of one bucket per mounted file, and preserves ETag revalidation,
`?v=` immutable caching, gzip encoding hints, `private=true` audience checks,
runtime `middleware`, draining and provenance headers.

## Raw HTTP handlers

Declare raw HTTP handlers on [`ServiceSlice`](@ref) or
[`service_manifest`](@ref) with `handlers=["* /p/{slug}", "* /p/{slug}/**"]`
(strings, `method => "/path"` pairs, or `(method, "/path")` tuples; supported
methods are `*`, `GET`, `HEAD`, `POST`, `PUT`, `PATCH`, `DELETE`, `OPTIONS`).
A raw handler cannot collide on the router with an `@htmx` route, a mount
prefix glob, or another raw handler of overlapping method and path shape. A
wildcard (`*`) or mutating raw handler (`POST`, `PUT`, `PATCH`, `DELETE`) has
at most one owning slice, and `resources` can guard raw handlers alongside
`@htmx` routes so only the resource's owner may declare them.

Pass live implementations explicitly to [`ServiceRuntime`](@ref) via
`handlers=[spec => f, ...]`. Every process may pass the same application-wide
table: each runtime mounts only the handlers its own slice declared, and
refuses missing declared handlers or entries no slice in the plan declared.

Raw handlers and file mounts run under the runtime's `middleware`, draining,
provenance headers and bounded per-template metrics, while bypassing the
`@htmx` blocking-poll guard (`?__htmxo_poll=1`, `?__htmxo_operation=`,
`HX-Preloaded`) so proxied HTMXObjects apps behind `/p/{slug}/**` work normally.
For unsplit apps migrating toward slices, register raw handlers with
[`route_handler!`](@ref) so `ServiceRuntime` can warn (`warn_unclaimed=true`,
the default) if any process-global mount or raw handler was left unclaimed by
the plan.

## Front routing

[`ServiceFront`](@ref) routes every declared mount (`<prefix>` and
`<prefix>/**`) and every declared raw handler (`(method, template)`) to the
slice that claims it, with a non-`default` slice winning over `default` and
two non-`default` claimants refused. Requests for an unsupported method on a
mounted prefix or raw handler path route to that slice so it answers 405, and
streaming bodies and WebSocket upgrades pass straight through to raw proxy
handlers.

```@example service-mounts
rm(docs_dir; recursive=true, force=true)
front = ServiceFront(plan; default=:control,
    targets=Dict(:readfront => "http://127.0.0.1:9001", :control => "http://127.0.0.1:9002"),
    token="t", contract="1")
topo = service_topology(plan)
(
    readfront_ops = [(op.verb, op.path) for op in first(s for s in topo.services if s.name === :readfront).operations],
    control_ops = [(op.verb, op.path) for op in first(s for s in topo.services if s.name === :control).operations],
    targets = [(t.peer, t.origin) for t in (front_target(front, :readfront), front_target(front, :control))],
)
```
