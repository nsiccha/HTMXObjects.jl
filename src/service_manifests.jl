# Service manifests: the serializable interface of one service slice, so a plan
# can be composed from several packages without loading their code.

const _SERVICE_MANIFEST_SCHEMA = "htmxobjects.service-manifest/v1"

# A task is declared as `name => owned_resource`, or as `name` (or
# `name => nothing`) when it writes no shared resource: a local task.
_service_task_pair(t::Pair) =
    Symbol(first(t)) => (last(t) === nothing ? nothing : Symbol(last(t)))
_service_task_pair(t::Union{Symbol,AbstractString}) = Symbol(t) => nothing
_service_task_pair(t) = throw(ArgumentError(
    "declare a task as `name => owned_resource`, or as `name` when it writes no shared resource; got $(repr(t))"))
_service_task_pairs(tasks) = Pair{Symbol,Union{Nothing,Symbol}}[_service_task_pair(t) for t in tasks]

# A root's stable, module-qualified name. `string(T)` depends on what `Main`
# imports, so it can differ between the process writing and the one reading.
_service_root_name(T::Type) =
    join((string.(fullname(parentmodule(T)))..., string(nameof(T))), ".")

_service_route_kind(verb::Symbol) =
    verb === :WEBSOCKET ? :ws : verb === :SSE ? :sse : :http

_service_path_param(@nospecialize(p)) = (; name=Symbol(p.name), source=:path,
    required=Bool(p.required), inherited=Bool(get(p, :inherited, false)))

function _service_manifest_route(@nospecialize(route), exposure::Symbol, resources, kind::Symbol)
    params = NamedTuple[]
    for p in route.params
        p.source === :path && push!(params, _service_path_param(p))
    end
    (; verb=route.verb::Symbol, path=route.path::String, name=Symbol(route.name),
       kind, exposure, params, resources=sort!(unique!(Symbol[r for r in resources])))
end

_service_order(record) = (string(record.verb), record.path)

"""
    ServiceManifest

The serializable interface of one service: its routes, file/vendor mounts, raw
HTTP handlers, forwards, owned resources and background tasks.

Its fields are:

- `service` — the service name;
- `root` — the module-qualified name of the root type that executes its routes;
- `htmxobjects` — the HTMXObjects version that wrote it;
- `routes` — each route the service executes, as `(; verb, path, name, kind,
  exposure, params, resources)`: `kind` is `:http`, `:ws`, `:sse` or `:stream`,
  `exposure` is `:public` or `:internal`, `params` lists the path parameters
  (`name`, `required`, `inherited`) and `resources` the declared resources the
  route touches;
- `forwards` — each route the service calls on a peer, as `(; verb, path,
  destination, exposure)`; `destination` is `nothing` until a plan resolves it;
- `owns` — the resources only this service initializes and writes;
- `subscribes` — the event channels requested from their owners;
- `tasks` — its background tasks, as `(; name, resource)`; `resource` is
  `nothing` for a local task;
- `mounts` — normalized file/vendor mount prefixes this service serves (such as
  `"/vendor"`, `"/docs"`);
- `handlers` — non-`@htmx` raw HTTP handlers this service executes, as
  `(; verb, path, resources)`;
- `contract` — a SHA-256 over everything above except `root` and `htmxobjects`,
  so it changes exactly when the service's interface or ownership does.

Build one with [`service_manifest`](@ref), store it with
[`write_service_manifest`](@ref) and [`read_service_manifest`](@ref), and
compose several with `service_plan(manifests)`.
"""
struct ServiceManifest
    service::Symbol
    root::String
    htmxobjects::String
    routes::Vector{NamedTuple}
    forwards::Vector{NamedTuple}
    owns::Vector{Symbol}
    subscribes::Vector{Symbol}
    tasks::Vector{NamedTuple}
    mounts::Vector{String}
    handlers::Vector{NamedTuple}
    contract::String
end

function _service_manifest_contract(service, routes, forwards, owns, tasks,
        mounts=String[], handlers=NamedTuple[], subscribes=Symbol[])
    payload = isempty(mounts) && isempty(handlers) ?
        (; schema=_SERVICE_MANIFEST_SCHEMA, service, routes, forwards, owns, tasks) :
        (; schema=_SERVICE_MANIFEST_SCHEMA, service, routes, forwards, owns, tasks, mounts, handlers)
    # Preserve the hash of manifests written before remote listeners.
    isempty(subscribes) || (payload = merge(payload, (; subscribes)))
    body = _schema_json(payload)
    bytes2hex(SHA.sha256(body))
end

function _service_build_manifest(service::Symbol, root::String, routes, forwards, owns, tasks;
        htmxobjects::String=string(pkgversion(@__MODULE__)),
        mounts=String[], handlers=NamedTuple[], subscribes=Symbol[])
    routes = sort!(NamedTuple[r for r in routes]; by=_service_order)
    forwards = sort!(NamedTuple[f for f in forwards]; by=_service_order)
    owns = sort!(unique!(Symbol[o for o in owns]))
    subscribes = _service_subscriptions(subscribes)
    tasks = sort!(NamedTuple[t for t in tasks]; by=t -> string(t.name))
    mounts = sort!(_service_mount_prefixes(mounts))
    handlers = sort!(NamedTuple[(; verb=_service_raw_method(h.verb),
        path=_service_raw_path(h.path),
        resources=sort!(unique!(Symbol[Symbol(r) for r in get(h, :resources, Symbol[])])))
        for h in handlers]; by=_service_order)
    _service_validate_manifest(service, routes, forwards, owns, tasks, mounts, handlers)
    ServiceManifest(service, root, htmxobjects, routes, forwards, owns, subscribes, tasks, mounts, handlers,
        _service_manifest_contract(service, routes, forwards, owns, tasks, mounts, handlers, subscribes))
end

function _service_validate_manifest(service, routes, forwards, owns, tasks,
        mounts=String[], handlers=NamedTuple[])
    keys = Set{Tuple{Symbol,String}}()
    for route in routes
        key = _service_route_key(route)
        key in keys && throw(ArgumentError("service $service lists route $key twice"))
        push!(keys, key)
        route.kind in (:http, :ws, :sse, :stream) ||
            throw(ArgumentError("route $key has unknown kind $(repr(route.kind))"))
        route.exposure in (:public, :internal) ||
            throw(ArgumentError("route $key has unknown exposure $(repr(route.exposure))"))
        # As in `service_plan(root, slices)`: a stream answers its own public
        # connection, while internal operations are buffered dispatch calls.
        route.kind in (:ws, :sse) && route.exposure === :internal && throw(ArgumentError(
            "$key can only be a public route of service $service: internal operations are buffered dispatch calls"))
        for resource in route.resources
            resource in owns || throw(ArgumentError(
                "service $service executes $resource operation $key but does not own $resource; " *
                "forward it to the owner instead"))
        end
    end
    forwarded = Set{Tuple{Symbol,String}}()
    for forward in forwards
        key = _service_route_key(forward)
        key in keys && throw(ArgumentError("service $service both executes and forwards $key"))
        key in forwarded && throw(ArgumentError("duplicate forwarding boundary $key"))
        push!(forwarded, key)
        forward.verb in (:SSE, :WEBSOCKET) && throw(ArgumentError(
            "service boundaries require buffered HTTP operations, not $key"))
        forward.destination === service && throw(ArgumentError("service $service forwards to itself"))
    end
    names = Set{Symbol}()
    for task in tasks
        task.name in names && throw(ArgumentError("service $service declares task $(task.name) twice"))
        push!(names, task.name)
        task.resource === nothing || task.resource in owns || throw(ArgumentError(
            "service $service declares task $(task.name) for $(task.resource), which it does not own"))
    end
    _service_check_reserved_mounts(service, mounts)
    _service_check_reserved_raw(service, handlers)
    raw_keys = Set{Tuple{Symbol,String}}()
    for h in handlers
        key = (h.verb, h.path)
        key in raw_keys && throw(ArgumentError("service $service lists raw handler $(h.verb) $(h.path) twice"))
        push!(raw_keys, key)
        for resource in h.resources
            resource in owns || throw(ArgumentError(
                "service $service executes $resource raw handler $(h.verb) $(h.path) but does not own $resource"))
        end
    end
    _service_check_raw_handlers([(service, r) for r in routes], [(service, h) for h in handlers])
    nothing
end

# A single-root plan leaves this to `ServiceRuntime`, which refuses any root
# route at a reserved path; a manifest is checked where it is built or composed.
function _service_check_reserved(service, routes)
    for route in routes
        route.path in _SERVICE_RESERVED_PATHS && throw(ArgumentError(
            "service $service: $(route.path) is reserved for authenticated service operations"))
    end
end

# A peer route named without its package: `(:GET, "/path")` or `"GET /path"`.
_service_foreign_ref(x::Tuple{Symbol,AbstractString}) = (x[1], String(x[2]))
function _service_foreign_ref(x::AbstractString)
    m = match(r"^([A-Z]+) (/\S*)$", x)
    m === nothing ? nothing : (Symbol(m[1]), String(m[2]))
end
_service_foreign_ref(_) = nothing

function _service_forward_entries(inv_ref, root, selection)
    out = Tuple{Symbol,String}[]
    for entry in (selection isa AbstractVector ? selection : (selection,))
        ref = _service_foreign_ref(entry)
        if ref === nothing
            for route in _service_resolve_lazy!(inv_ref, root, entry)
                push!(out, _service_route_key(route))
            end
        else
            push!(out, ref)
        end
    end
    out
end

"""
    service_manifest(Root; name, routes=nothing, internal=[], forwards=[], owns=[],
                     resources=[], subscribes=[], tasks=[], streams=[], mounts=[], handlers=[]) -> ServiceManifest
    service_manifest(plan::ServicePlan, service) -> ServiceManifest

Describe one service as plain data, from the slice package's own root type.
`routes` selects the public routes (default: every route of `Root`) and
`internal` the routes only peers may call; both take the collections of
[`precompile_routes!`](@ref). `forwards` names the routes this service calls on
a peer through [`dispatch`](@ref): an entry is `selection` or
`selection => destination`, where `selection` is a collection over `Root` or a
peer route given as `"GET /path/{id}"` or `(:GET, "/path/{id}")`. A forward
without a destination is resolved when a plan composes the manifests.

`subscribes` lists event channels to receive from the owning services.
`owns` names the resources this service alone initializes and writes;
`resources` maps each resource to the routes and declared raw handlers of
`Root` that touch it (`resource => collection`), as in `service_plan`. A service
may execute such a route or raw handler only for a resource it owns. `tasks`
declares background tasks as `task_name => owned_resource` pairs, or as a bare
`task_name` for a local task that writes no shared resource (see
[`ServiceSlice`](@ref)). `streams` marks executed HTTP routes whose response is
streamed (kind `:stream`); `@ws` and `@sse` routes are `:ws` and `:sse`.
`mounts` lists file or vendor mount prefixes this service serves (such as
`["/vendor", "/docs"]`), and `handlers` lists non-`@htmx` raw HTTP handlers
(such as `["* /p/{slug}", "* /p/{slug}/**"]`). A selection over `Root` that
names an unknown route is an error.

The second form derives the manifest of one slice of a single-root plan, so an
application can first run a slice from its whole package and later move that
slice into its own package with the same manifest. A plan composed from
manifests returns the manifest it was given.

Nothing is constructed or executed: the manifest comes from reflection only.
"""
function service_manifest(root::Type; name, routes=nothing, internal=[], forwards=[],
        owns=[], resources=[], subscribes=[], tasks=[], streams=[], mounts=[], handlers=[])
    service = Symbol(name)
    inv_ref = Ref{Union{Nothing,Vector{Tuple{Type,NamedTuple}}}}(nothing)
    resolve(selection) = _service_resolve_lazy!(inv_ref, root, selection)
    public = routes === nothing ? NamedTuple[r for (_, r) in _service_inventory!(inv_ref, root)] :
             resolve(routes)
    hidden = resolve(internal)
    mount_prefixes = _service_mount_prefixes(mounts)
    raw_specs = _service_raw_specs(handlers)
    declared_raw = Set(raw_specs)
    forward_records = NamedTuple[]
    forward_keys = Dict{Tuple{Symbol,String},Int}()
    public_keys = _service_keys(public)
    for entry in forwards
        selection, destination = entry isa Pair ? (first(entry), Symbol(last(entry))) : (entry, nothing)
        for key in _service_forward_entries(inv_ref, root, selection)
            haskey(forward_keys, key) && throw(ArgumentError("duplicate forwarding boundary $key"))
            push!(forward_records, (; verb=key[1], path=key[2], destination,
                exposure=key in public_keys ? :public : :internal))
            forward_keys[key] = length(forward_records)
        end
    end
    touched = Dict{Tuple{Symbol,String},Vector{Symbol}}()
    raw_touched = Dict{Tuple{Symbol,String},Vector{Symbol}}()
    for (resource, selection) in resources
        rname = Symbol(resource)
        res_routes, res_raw = _service_resolve_resource_selection(inv_ref, root, selection, declared_raw)
        for route in res_routes
            push!(get!(Vector{Symbol}, touched, _service_route_key(route)), rname)
        end
        for key in res_raw
            push!(get!(Vector{Symbol}, raw_touched, key), rname)
        end
    end
    streamed = _service_keys(resolve(streams))
    records = NamedTuple[]
    seen = Set{Tuple{Symbol,String}}()
    for (group, exposure) in ((public, :public), (hidden, :internal)), route in group
        key = _service_route_key(route)
        (haskey(forward_keys, key) || key in seen) && continue
        push!(seen, key)
        kind = _service_route_kind(route.verb)
        if key in streamed
            kind === :http || throw(ArgumentError("$key is a $kind route; only HTTP routes can be marked as streams"))
            kind = :stream
        end
        push!(records, _service_manifest_route(route, exposure, get(touched, key, Symbol[]), kind))
    end
    for key in streamed
        key in seen || throw(ArgumentError("service $service marks $key as a stream but does not execute it"))
    end
    handler_records = NamedTuple[(; verb=k[1], path=k[2],
        resources=sort!(unique!(copy(get(raw_touched, k, Symbol[]))))) for k in raw_specs]
    _service_check_reserved(service, records)
    _service_build_manifest(service, _service_root_name(root), records, forward_records,
        Symbol[Symbol(o) for o in owns],
        [(; name=t, resource=r) for (t, r) in _service_task_pairs(tasks)];
        mounts=mount_prefixes, handlers=handler_records, subscribes)
end
service_manifest(root; kwargs...) = service_manifest(typeof(root); kwargs...)
service_manifest(plan::ServicePlan, service) = _service_slice(plan, service).manifest

function _service_inventory!(inv_ref, root)
    inv = inv_ref[]
    if inv === nothing
        inv = _route_inventory(root)
        inv_ref[] = inv
    end
    inv
end

# The manifest of one slice of a single-root plan (built by `service_plan`).
function _service_slice_manifest(slice::NamedTuple, resources::Vector{NamedTuple})
    touched = Dict{Tuple{Symbol,String},Vector{Symbol}}()
    for resource in resources, route in resource.routes
        push!(get!(Vector{Symbol}, touched, _service_route_key(route)), resource.name)
    end
    public = _service_keys(slice.public)
    routes = NamedTuple[_service_manifest_route(route,
        _service_route_key(route) in public ? :public : :internal,
        get(touched, _service_route_key(route), Symbol[]), _service_route_kind(route.verb))
        for route in slice.local_routes]
    forwards = NamedTuple[(; verb=route.verb, path=route.path,
        destination=slice.forwards[_service_route_key(route)],
        exposure=_service_route_key(route) in public ? :public : :internal)
        for route in slice.forward_routes]
    _service_build_manifest(slice.name, slice.root, routes, forwards, slice.owns, slice.tasks;
        mounts=slice.mounts, handlers=slice.handlers, subscribes=slice.subscribes)
end

# --- JSON ---------------------------------------------------------------------

_service_manifest_value(m::ServiceManifest) = (; schema=_SERVICE_MANIFEST_SCHEMA,
    service=m.service, root=m.root, htmxobjects=m.htmxobjects, contract=m.contract,
    routes=m.routes, forwards=m.forwards, owns=m.owns, tasks=m.tasks,
    mounts=m.mounts, handlers=m.handlers, subscribes=m.subscribes)

"""
    write_service_manifest(path, manifest) -> path

Write `manifest` as JSON (`htmxobjects.service-manifest/v1`) through a
temporary file and an atomic rename, so a reader never sees a partial file.
"""
function write_service_manifest(path::AbstractString, manifest::ServiceManifest)
    path = String(path)
    temporary = path * ".tmp-" * Random.randstring(8)
    try
        write(temporary, _schema_json(_service_manifest_value(manifest)))
        mv(temporary, path; force=true)
    finally
        isfile(temporary) && rm(temporary; force=true)
    end
    path
end

_service_json_field(d, key, T) = begin
    value = get(d, key, nothing)
    value isa T || throw(ArgumentError("service manifest field $(repr(key)) must be a $T"))
    value
end

function _service_manifest_from_json(d::AbstractDict)
    get(d, "schema", nothing) == _SERVICE_MANIFEST_SCHEMA || throw(ArgumentError(
        "expected a $(_SERVICE_MANIFEST_SCHEMA) document, got schema $(repr(get(d, "schema", nothing)))"))
    sym(x) = Symbol(x::AbstractString)
    routes = NamedTuple[]
    for r in _service_json_field(d, "routes", AbstractVector)
        params = NamedTuple[(; name=sym(p["name"]), source=:path, required=p["required"]::Bool,
                              inherited=p["inherited"]::Bool) for p in r["params"]]
        push!(routes, (; verb=sym(r["verb"]), path=String(r["path"]), name=sym(r["name"]),
            kind=sym(r["kind"]), exposure=sym(r["exposure"]), params,
            resources=Symbol[sym(x) for x in r["resources"]]))
    end
    forwards = NamedTuple[(; verb=sym(f["verb"]), path=String(f["path"]),
        destination=f["destination"] === nothing ? nothing : sym(f["destination"]),
        exposure=sym(f["exposure"])) for f in _service_json_field(d, "forwards", AbstractVector)]
    owns = Symbol[sym(x) for x in _service_json_field(d, "owns", AbstractVector)]
    channels = get(d, "subscribes", String[])
    channels isa AbstractVector && all(x -> x isa AbstractString, channels) ||
        throw(ArgumentError("service manifest field \"subscribes\" must be a vector of channel names"))
    tasks = NamedTuple[(; name=sym(t["name"]), resource=t["resource"] === nothing ? nothing : sym(t["resource"]))
                       for t in _service_json_field(d, "tasks", AbstractVector)]
    mounts_raw = get(d, "mounts", String[])
    mounts_raw isa AbstractVector || throw(ArgumentError("service manifest field \"mounts\" must be a Vector"))
    mounts = String[String(m::AbstractString) for m in mounts_raw]
    handlers_raw = get(d, "handlers", NamedTuple[])
    handlers_raw isa AbstractVector || throw(ArgumentError("service manifest field \"handlers\" must be a Vector"))
    handlers = NamedTuple[(; verb=sym(h["verb"]), path=String(h["path"]),
        resources=Symbol[sym(x) for x in get(h, "resources", String[])]) for h in handlers_raw]
    service = sym(_service_json_field(d, "service", AbstractString))
    manifest = _service_build_manifest(service,
        String(_service_json_field(d, "root", AbstractString)), routes, forwards, owns, tasks;
        htmxobjects=String(_service_json_field(d, "htmxobjects", AbstractString)),
        mounts, handlers, subscribes=channels)
    recorded = _service_json_field(d, "contract", AbstractString)
    manifest.contract == recorded || throw(ArgumentError(
        "service manifest for $service does not match its contract hash $(recorded); it was edited or written by an incompatible version"))
    manifest
end

"""
    read_service_manifest(path) -> ServiceManifest

Read a manifest written by [`write_service_manifest`](@ref). The schema, every
field and the contract hash are checked; a manifest whose content no longer
matches its hash is refused.
"""
read_service_manifest(path::AbstractString) =
    _service_manifest_from_json(JSON.parse(read(path, String)))

Base.:(==)(a::ServiceManifest, b::ServiceManifest) =
    all(getfield(a, f) == getfield(b, f) for f in fieldnames(ServiceManifest))
Base.hash(m::ServiceManifest, h::UInt) = hash((ServiceManifest, m.contract, m.root, m.htmxobjects), h)

function Base.show(io::IO, m::ServiceManifest)
    print(io, "ServiceManifest(", repr(m.service), ", ", length(m.routes), " routes, ",
          length(m.forwards), " forwards, owns=", m.owns, ", contract=", first(m.contract, 12), "…)")
end

# --- Composition ---------------------------------------------------------------

# Templates that the router cannot tell apart, such as `/x/{a}` and `/x/{b}`.
_service_template_shape(path::String) = replace(path, r"\{[^}]*\}" => "{}")

_service_param_signature(route) = [(p.name, p.required, p.inherited) for p in route.params]

function _service_check_manifest_root(manifest::ServiceManifest, T::Type, routes=nothing)
    _service_root_name(T) == manifest.root || throw(ArgumentError(
        "service $(manifest.service) runs root $(manifest.root), not $(_service_root_name(T))"))
    routes === nothing && (routes = reflect(T))
    inventory = Dict(_service_route_key(r) => r for r in routes)
    for record in manifest.routes
        key = _service_route_key(record)
        route = get(inventory, key, nothing)
        route === nothing && throw(ArgumentError(
            "the manifest of service $(manifest.service) is stale: $(manifest.root) has no route $key"))
        params = NamedTuple[_service_path_param(p) for p in route.params if p.source === :path]
        params == record.params && Symbol(route.name) == record.name || throw(ArgumentError(
            "the manifest of service $(manifest.service) is stale: $key changed in $(manifest.root)"))
    end
    nothing
end

"""
    service_plan(manifests; resources=[]) -> ServicePlan

Compose a plan from the [`ServiceManifest`](@ref)s of several services, without
loading their code. The result is the same `ServicePlan` a single-root plan is:
[`ServiceRuntime`](@ref), the topology and the monitor take either.

Composition checks that service names are unique; that no two services define
the same route differently, or define templates the router cannot tell apart
(`/x/{a}` and `/x/{b}`); that a mutation (`POST`, `PUT`, `PATCH`, `DELETE`)
executes in at most one service; that every resource has exactly one owner;
and that no two services declare the same task on a resource (a local task may
repeat; see [`ServiceSlice`](@ref)). `resources` names further
resources that must have an owner. A forward resolves to the one other service
that executes its route, or to its named `destination`, which must execute it.

Each slice has the fields of a single-root plan's slices, plus its `root` name
and `manifest`. `execution` and `compilation` are `nothing`: the declaration
graph belongs to each service's own package. `plan.root` is `nothing`; compile
a slice with [`precompile_service`](@ref) in its own package.
"""
function service_plan(manifests::AbstractVector{ServiceManifest}; resources=[])
    isempty(manifests) && throw(ArgumentError("a service plan needs at least one manifest"))
    by_name = Dict{Symbol,ServiceManifest}()
    for m in manifests
        haskey(by_name, m.service) && throw(ArgumentError("duplicate service names"))
        by_name[m.service] = m
    end
    executors = Dict{Tuple{Symbol,String},Vector{Tuple{Symbol,NamedTuple}}}()
    shapes = Dict{Tuple{Symbol,String},Tuple{String,Symbol}}()
    for m in manifests
        _service_check_reserved(m.service, m.routes)
        _service_check_reserved_mounts(m.service, m.mounts)
        _service_check_reserved_raw(m.service, m.handlers)
    end
    _service_check_task_names([(; name=m.service, m.tasks) for m in manifests])
    _service_check_raw_handlers([(m.service, r) for m in manifests for r in m.routes],
        [(m.service, h) for m in manifests for h in m.handlers])
    _service_check_mount_raw_collisions([(m.service, p) for m in manifests for p in m.mounts],
        [(m.service, h) for m in manifests for h in m.handlers])
    for m in manifests, route in m.routes
        key = _service_route_key(route)
        others = get!(Vector{Tuple{Symbol,NamedTuple}}, executors, key)
        for (other, existing) in others
            (existing.kind == route.kind && existing.params == route.params) || throw(ArgumentError(
                "services $other and $(m.service) define $key differently"))
            _verb_mutation(string(key[1])) && throw(ArgumentError(
                "mutation $key has two local owners: $other and $(m.service)"))
        end
        push!(others, (m.service, route))
        shape = (route.verb, _service_template_shape(route.path))
        if haskey(shapes, shape)
            path, other = shapes[shape]
            path == route.path || throw(ArgumentError(
                "services $other and $(m.service) define indistinguishable routes $(route.verb) $path and $(route.path)"))
        else
            shapes[shape] = (route.path, m.service)
        end
    end
    owner = Dict{Symbol,Symbol}()
    for m in manifests, resource in m.owns
        haskey(owner, resource) && throw(ArgumentError(
            "resource $resource needs exactly one owner; found $(repr([owner[resource], m.service]))"))
        owner[resource] = m.service
    end
    # A route or raw handler that touches a resource in one manifest touches it
    # everywhere, so only the resource's owner may execute it.
    for (key, records) in executors
        touched = union(Symbol[], (r.resources for (_, r) in records)...)
        for (service, _) in records, resource in touched
            haskey(owner, resource) || throw(ArgumentError(
                "resource $resource needs exactly one owner; found Symbol[]"))
            owner[resource] === service || throw(ArgumentError(
                "service $service executes $resource operations $key; owner is $(owner[resource]), declare a forward"))
        end
    end
    raw_executors = Dict{Tuple{Symbol,String},Vector{Tuple{Symbol,NamedTuple}}}()
    for m in manifests, h in m.handlers
        push!(get!(Vector{Tuple{Symbol,NamedTuple}}, raw_executors, (h.verb, h.path)), (m.service, h))
    end
    for (key, records) in raw_executors
        touched = union(Symbol[], (h.resources for (_, h) in records)...)
        for (service, _) in records, resource in touched
            haskey(owner, resource) || throw(ArgumentError(
                "resource $resource needs exactly one owner; found Symbol[]"))
            owner[resource] === service || throw(ArgumentError(
                "service $service executes $resource raw handlers $key; owner is $(owner[resource])"))
        end
    end
    for name in resources
        haskey(owner, Symbol(name)) || throw(ArgumentError(
            "resource $(Symbol(name)) needs exactly one owner; found Symbol[]"))
    end
    slices = NamedTuple[]
    for m in manifests
        forwards = Dict{Tuple{Symbol,String},Symbol}()
        forward_routes = NamedTuple[]
        public_forwards = NamedTuple[]
        for forward in m.forwards
            key = _service_route_key(forward)
            candidates = [(s, r) for (s, r) in get(executors, key, Tuple{Symbol,NamedTuple}[])
                          if s !== m.service]
            if forward.destination !== nothing
                haskey(by_name, forward.destination) ||
                    throw(ArgumentError("unknown destination service $(forward.destination)"))
                filter!(c -> first(c) === forward.destination, candidates)
                isempty(candidates) && throw(ArgumentError(
                    "unresolved boundary $key from $(m.service): $(forward.destination) must execute it locally"))
            else
                isempty(candidates) && throw(ArgumentError(
                    "unresolved boundary $key from $(m.service): no other service executes it"))
                length(candidates) == 1 || throw(ArgumentError(
                    "forward $key from $(m.service) is ambiguous between $(first.(candidates)); name its destination"))
            end
            destination, route = only(candidates)
            forwards[key] = destination
            push!(forward_routes, route)
            forward.exposure === :public && push!(public_forwards, route)
        end
        local_routes = copy(m.routes)
        public = vcat(NamedTuple[r for r in m.routes if r.exposure === :public], public_forwards)
        internal = NamedTuple[r for r in m.routes if r.exposure === :internal]
        push!(slices, (; name=m.service, root=m.root, public, internal, local_routes,
            forwards, forward_routes, compile=copy(local_routes), owns=copy(m.owns),
            subscribes=copy(m.subscribes), tasks=copy(m.tasks), mounts=copy(m.mounts), handlers=copy(m.handlers),
            execution=nothing, compilation=nothing,
            manifest=_service_resolved_manifest(m, forwards)))
    end
    resource_plans = NamedTuple[]
    for name in sort!(collect(keys(owner)))
        routes = NamedTuple[]
        seen = Set{Tuple{Symbol,String}}()
        for m in manifests, route in m.routes
            name in route.resources && !(_service_route_key(route) in seen) || continue
            push!(seen, _service_route_key(route))
            push!(routes, route)
        end
        guarded_handlers = NamedTuple[]
        seen_raw = Set{Tuple{Symbol,String}}()
        for m in manifests, h in m.handlers
            hkey = (h.verb, h.path)
            name in h.resources && !(hkey in seen_raw) || continue
            push!(seen_raw, hkey)
            push!(guarded_handlers, (; verb=h.verb, path=h.path))
        end
        push!(resource_plans, (; name, owner=owner[name], routes, handlers=guarded_handlers))
    end
    resource_plans = _service_event_listeners(slices, resource_plans)
    ServicePlan(nothing, slices, resource_plans, _service_manifest_descriptor(slices, resource_plans))
end

# A forward the plan resolved keeps its destination in the slice's manifest, so
# the served manifest names what this process actually calls.
function _service_resolved_manifest(m::ServiceManifest, forwards)
    all(f -> f.destination !== nothing, m.forwards) && return m
    resolved = NamedTuple[merge(f, (; destination=forwards[_service_route_key(f)])) for f in m.forwards]
    _service_build_manifest(m.service, m.root, m.routes, resolved, m.owns, m.tasks;
                            htmxobjects=m.htmxobjects, mounts=m.mounts, handlers=m.handlers,
                            subscribes=m.subscribes)
end

_service_route_node_id(key) = join(("htmx:route", "services", _architecture_component(key[1]),
                                    _architecture_component(key[2])), ":")

_service_fragment(record) = merge(record, (; fragment="htmxobjects.services"))

# The services fragment of a manifest-composed plan: the same service, resource,
# `owns`, `guards` and `depends_on` records `service_plan(root, slices)` adds to
# a whole application's descriptor, over route nodes taken from the manifests.
function _service_manifest_descriptor(slices, resources)
    nodes = NamedTuple[]
    edges = NamedTuple[]
    routes = Dict{Tuple{Symbol,String},NamedTuple}()
    for slice in slices, route in Iterators.flatten((slice.local_routes, slice.forward_routes))
        routes[_service_route_key(route)] = route
    end
    for key in sort!(collect(keys(routes)); by=k -> (string(k[1]), k[2]))
        route = routes[key]
        push!(nodes, _architecture_node(_service_route_node_id(key), :route,
            string(route.verb, " ", route.path),
            (; verb=route.verb, path=route.path, name=route.name, kind=route.kind,
               parameters=route.params)))
    end
    extra_route_ids = Set{String}()
    service_ids = Dict{Symbol,String}()
    for slice in slices
        id = "htmx:service:" * _architecture_component(slice.name)
        service_ids[slice.name] = id
        push!(nodes, _service_fragment(_architecture_node(id, :service, string(slice.name),
            (; name=slice.name, root=slice.root))))
        public = _service_keys(slice.public)
        for route in slice.local_routes
            key = _service_route_key(route)
            push!(edges, _service_fragment(_architecture_edge(:depends_on, id, _service_route_node_id(key);
                metadata=(; role=:local, exposure=key in public ? :public : :internal))))
        end
        for (key, destination) in sort!(collect(slice.forwards); by=first)
            push!(edges, _service_fragment(_architecture_edge(:depends_on, id, _service_route_node_id(key);
                metadata=(; role=:forward, destination,
                           exposure=key in public ? :public : :internal))))
        end
        for prefix in slice.mounts
            mpath = _service_mount_metric_path(prefix)
            rid = _service_route_node_id((:GET, mpath))
            if !(rid in extra_route_ids)
                push!(extra_route_ids, rid)
                push!(nodes, _architecture_node(rid, :route, "GET " * mpath,
                    (; verb=:GET, path=mpath, name=Symbol(prefix), kind=:mount, parameters=NamedTuple[])))
            end
            push!(edges, _service_fragment(_architecture_edge(:depends_on, id, rid;
                metadata=(; role=:local, exposure=:public))))
        end
        for h in slice.handlers
            rid = _service_route_node_id((h.verb, h.path))
            if !(rid in extra_route_ids)
                push!(extra_route_ids, rid)
                push!(nodes, _architecture_node(rid, :route, string(h.verb, " ", h.path),
                    (; verb=h.verb, path=h.path, name=Symbol(h.path), kind=:raw, parameters=NamedTuple[])))
            end
            push!(edges, _service_fragment(_architecture_edge(:depends_on, id, rid;
                metadata=(; role=:local, exposure=:public))))
        end
    end
    for resource in resources
        id = "htmx:resource:" * _architecture_component(resource.name)
        push!(nodes, _service_fragment(_architecture_node(id, :resource, string(resource.name),
            (; name=resource.name))))
        push!(edges, _service_fragment(_architecture_edge(:owns, service_ids[resource.owner], id)))
        for listener in resource.listeners
            push!(edges, _service_fragment(_architecture_edge(:subscribes, service_ids[listener], id)))
        end
        for route in resource.routes
            push!(edges, _service_fragment(_architecture_edge(:guards, id,
                _service_route_node_id(_service_route_key(route)))))
        end
        for h in resource.handlers
            push!(edges, _service_fragment(_architecture_edge(:guards, id,
                _service_route_node_id((h.verb, h.path)))))
        end
    end
    (; schema=_APPLICATION_DESCRIPTOR_SCHEMA, declaration_schema=nothing,
       root="htmx:services", nodes, edges,
       metadata=(; root_type=nothing, declarations=(;),
                  statistics=(; mounts=0, routes=length(routes) + length(extra_route_ids), artifacts=0),
                  contribution_namespaces=["htmxobjects.services"]))
end

# Every route a plan's monitor must not shadow.
_service_plan_routes(plan::ServicePlan) = plan.root === nothing ?
    NamedTuple[r for s in plan.slices for r in s.local_routes] : reflect(plan.root)

# --- Compile plan --------------------------------------------------------------

"""
    precompile_service(Root, manifest; compile=[]) -> Vector{NamedTuple}

The compile half of a service package's own PrecompileTools workload. It checks
that `manifest` still describes `Root` (same root name, every route present with
the same path parameters) and compiles the routes the service executes that
are declared in its own package. Add mounted routes from another package or
other operations with `compile`. The selection uses
[`precompile_routes!`](@ref). No route body runs and no root is constructed, so
routes that touch declared resources are compiled but never executed.

```julia
module ReaderService
using HTMXObjects, PrecompileTools
@htmx struct Reader ... end
manifest() = service_manifest(Reader; name=:reader, forwards=["GET /assess"])
@compile_workload precompile_service(Reader, manifest())
end
```

After the service listens, warm it over HTTP with
`prewarm_routes!(base_url, service_warm_routes(Root, manifest))`.
"""
function precompile_service(root::Type, manifest::ServiceManifest; compile=[])
    inventory = _route_inventory(root)
    _service_check_manifest_root(manifest, root, (r for (_, r) in inventory))
    keys = _service_keys(manifest.routes)
    selected = filter(inventory) do (owner, route)
        _service_route_key(route) in keys && _route_package(owner) === _route_package(root)
    end
    append!(selected, _resolve_collection_from_inventory(inventory, compile))
    unique!(e -> _service_route_key(last(e)), selected)
    _precompile_routes(root, selected)
end

"""
    service_warm_routes(Root, manifest; resources=false) -> Vector{NamedTuple}
    service_warm_routes(plan::ServicePlan, service; resources=false) -> Vector{NamedTuple}

The routes that are safe to request once a service listens: its public `GET`
routes of kind `:http`. Routes that touch a declared resource are left out
unless `resources=true`, because a `GET` is no proof of purity. Mutations,
streams, `@ws` and `@sse` routes are never included. The result holds
[`reflect`](@ref) descriptors, so it goes straight to
`prewarm_routes!(base_url, routes)`. The plan form needs a single-root plan.
"""
function service_warm_routes(root::Type, manifest::ServiceManifest; resources::Bool=false)
    _service_check_manifest_root(manifest, root)
    keys = Set(_service_route_key(r) for r in manifest.routes
        if r.verb === :GET && r.kind === :http && r.exposure === :public &&
           (resources || isempty(r.resources)))
    NamedTuple[r for r in reflect(root) if _service_route_key(r) in keys]
end
function service_warm_routes(plan::ServicePlan, service; resources::Bool=false)
    plan.root === nothing && throw(ArgumentError(
        "a plan composed from service manifests loads no root type; call service_warm_routes(Root, manifest)"))
    service_warm_routes(plan.root, service_manifest(plan, service); resources)
end

# --- Reading a running service's manifest -----------------------------------------

function _service_read_manifest_origin(service::ServiceRuntime, peer::Symbol, origin::String;
        headers=[], timeout::Real=2)
    envelope(status, manifest=nothing; http_status=nothing) =
        (; service=peer, status, http_status, origin, manifest)
    req = HTTP.Request("GET", _SERVICE_MANIFEST_PATH, [String(k) => String(v) for (k, v) in headers])
    response = ScopedValues.with(_SERVICE_SCOPE => (; service, request=req, transport=Ref(false))) do
        _service_forward_origin(service, peer, origin, nothing, req; request_timeout=Float64(timeout))
    end
    if response.status != 200
        return envelope(response.status in (401, 403) ? :denied :
            response.status == 409 ? :incompatible : :unavailable; http_status=response.status)
    end
    manifest = try
        _service_manifest_from_json(JSON.parse(String(response.body)))
    catch err
        err isa ArgumentError || err isa KeyError || err isa TypeError || rethrow()
        return envelope(:invalid; http_status=200)
    end
    manifest.service === peer || return envelope(:invalid; http_status=200)
    envelope(:ok, manifest; http_status=200)
end

"""
    service_manifest(runtime::ServiceRuntime; peer=runtime.name, origin=nothing,
                     headers=[], timeout=2)

Read the manifest a running service serves, for a switch or replacement check.
The local read returns this runtime's own manifest. For another `peer`, one
authenticated, non-retried GET goes to its current origin, or to `origin` (for
example a candidate process not yet switched in), through runtime middleware;
pass identity `headers` the middleware needs.

The result is `(; service, status, http_status, origin, manifest)`. `status` is
`:ok`, `:unconfigured`, `:unavailable`, `:denied`, `:incompatible` (contract
mismatch) or `:invalid` (no manifest of that service, or one whose content does
not match its contract hash); only `:ok` carries a manifest. Compare
`manifest.contract` with the plan's to know whether a candidate still serves the
interface the plan was composed from.
"""
function service_manifest(service::ServiceRuntime; peer=service.name, origin=nothing,
        headers=[], timeout::Real=2)
    isfinite(timeout) && timeout > 0 || throw(ArgumentError("timeout must be finite and positive"))
    peer = _service_peer_name(service, peer; allow_self=true)
    if peer === service.name && origin === nothing
        return (; service=peer, status=:ok, http_status=200, origin=nothing,
                manifest=service_manifest(service.plan, peer))
    end
    if origin === nothing
        origin = lock(service.lock) do
            state = get(service.peers, peer, nothing)
            state === nothing ? nothing : state.current.origin
        end
        origin === nothing && return (; service=peer, status=:unconfigured,
            http_status=nothing, origin=nothing, manifest=nothing)
    else
        origin = _service_origin(peer, origin)
    end
    _service_read_manifest_origin(service, peer, origin; headers, timeout)
end
