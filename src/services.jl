# Service composition uses the ordinary registrar and operation runner. A service
# has separate public and internal routers; loading a definition never exposes it.

"""
    ServiceSlice(name; routes=[], internal=[], forwards=[], compile=nothing,
                 owns=[], subscribes=[], tasks=[], mounts=[], handlers=[])

Select a service's public routes, file/vendor mounts, raw HTTP handlers and
additional internally callable operations. Collections use the same
descriptors, names, URLs and regexes as [`precompile_routes!`](@ref).
`forwards` contains `collection => service_name` pairs: calls to these routes
cross an explicit HTTP boundary instead of running locally. `compile` defaults
to the local public and internal routes declared in the root's package.
An explicit list can include mounted routes from other packages and
unexposed operations. `owns` names application resources whose initialization and writes
belong to this service alone. `subscribes` lists event channels to receive
from their owners (see [`subscribe_events`](@ref)). Owners receive their
own channels without a declaration. `@ws` and `@sse` routes may be public `routes`
(and compiled), never `internal` or forwarded: those are buffered calls.
`tasks` declares the service's background tasks: a `task_name => resource` pair
is a task on a resource this slice owns, and its name belongs to this service
alone. A bare `task_name` (or `task_name => nothing`) is a local task, which
writes no shared resource, such as a per-process health probe or a refresher of
in-memory caches. Any service may declare a local task, and several services
may declare the same one: each runs its own copy, under the same name. A name
cannot be a local task in one service and a resource's task in another.

`mounts` declares file or vendor mount prefixes this slice serves (such as
`["/vendor", "/docs"]`, normalized from [`vendorfiles`](@ref),
[`staticfiles`](@ref) or [`dynamicfiles`](@ref)). `handlers` declares
non-`@htmx` raw HTTP handlers as `"METHOD /path"` strings, `method => "/path"`
pairs or `(method, "/path")` tuples (such as `"* /p/{slug}"` or
`"* /p/{slug}/**"`), whose live functions are passed to
[`ServiceRuntime`](@ref); a mutating or `"*"` raw handler may execute in at
most one service of a plan, and `resources` may guard raw handlers alongside
`@htmx` routes. Both declarations appear in the slice's
[`service_manifest`](@ref), and [`ServiceFront`](@ref) routes matching requests
to the claiming slice.

Selections may overlap and need not cover the application. Pure Julia property
calls remain local; this does not rewrite arbitrary calls into RPC. Use
[`dispatch`](@ref) for a declared HTTP operation boundary.
"""
struct ServiceSlice
    name::Symbol
    routes::Any
    internal::Any
    forwards::Vector{Pair}
    compile::Any
    owns::Vector{Symbol}
    subscribes::Vector{Symbol}
    tasks::Vector{Pair{Symbol,Union{Nothing,Symbol}}}
    mounts::Vector{String}
    handlers::Vector{Tuple{Symbol,String}}
end
ServiceSlice(name; routes=[], internal=[], forwards=[], compile=nothing, owns=[], tasks=[],
             mounts=[], handlers=[], subscribes=[]) =
    ServiceSlice(Symbol(name), routes, internal, Pair[p for p in forwards],
                 compile, Symbol[x for x in owns], _service_subscriptions(subscribes),
                 _service_task_pairs(tasks),
                 _service_mount_prefixes(mounts), _service_raw_specs(handlers))

_service_subscriptions(names) = sort!(unique!(Symbol[Symbol(x) for x in names]))

# Resolve once per plan, never per publication. Both plan constructors have
# already checked resource ownership by this point.
function _service_event_listeners(slices, resources)
    by_name = Dict(r.name => (; r.owner, listeners=Symbol[]) for r in resources)
    for slice in slices, channel in slice.subscribes
        resource = get(by_name, channel, nothing)
        resource === nothing && throw(ArgumentError(
            "service $(slice.name) subscribes to unknown event channel $channel"))
        slice.name === resource.owner || push!(resource.listeners, slice.name)
    end
    NamedTuple[merge(r, (; listeners=sort!(by_name[r.name].listeners))) for r in resources]
end

"""
    ServicePlan

Resolved service routes, ownership and a service descriptor. A plan built by
`service_plan(root, slices)` keeps its single authored `root`; one composed by
`service_plan(manifests)` from [`ServiceManifest`](@ref)s has `root === nothing`
and each slice names its own root type in `slice.root`.
"""
struct ServicePlan
    root::Union{Type,Nothing}
    slices::Vector{NamedTuple}
    resources::Vector{NamedTuple}
    descriptor::NamedTuple
end

_service_route_key(@nospecialize(route)) = (route.verb::Symbol, route.path::String)

function _service_keys(routes)
    out = Set{Tuple{Symbol,String}}()
    for route in routes
        push!(out, _service_route_key(route))
    end
    out
end

function _service_routes(inventory::Vector{Tuple{Type,NamedTuple}}, selection)
    selection isa AbstractVector && isempty(selection) && return NamedTuple[]
    out = NamedTuple[]
    for (_, route) in _resolve_collection_from_inventory(inventory, selection)
        push!(out, route)
    end
    out
end
_service_routes(T::Type, selection) =
    selection isa AbstractVector && isempty(selection) ? NamedTuple[] :
    _service_routes(_route_inventory(T), selection)

function _service_records!(nodes, edges, plans, resources; targets, service_metadata, fragment=identity)
    service_ids = Dict{Symbol,String}()
    extra_route_ids = Set{String}()
    function extra_route!(service, verb, path, name, kind)
        route_id = _service_route_node_id((verb, path))
        if !(route_id in extra_route_ids)
            push!(extra_route_ids, route_id)
            push!(nodes, _architecture_node(route_id, :route, string(verb, " ", path),
                (; verb, path, name=Symbol(name), kind, parameters=NamedTuple[])))
        end
        push!(edges, fragment(_architecture_edge(:depends_on, service, route_id;
            metadata=(; role=:local, exposure=:public))))
    end
    for plan in plans
        id = "htmx:service:" * _architecture_component(plan.name)
        service_ids[plan.name] = id
        push!(nodes, fragment(_architecture_node(id, :service, string(plan.name), service_metadata(plan))))
        public = _service_keys(plan.public)
        for route in plan.local_routes
            key = _service_route_key(route)
            exposure = key in public ? :public : :internal
            for target in targets(key)
                push!(edges, fragment(_architecture_edge(:depends_on, id, target;
                    metadata=(; role=:local, exposure))))
            end
        end
        if !isempty(plan.forwards)
            for (key, destination) in sort!(collect(plan.forwards); by=first)
                exposure = key in public ? :public : :internal
                for target in targets(key)
                    push!(edges, fragment(_architecture_edge(:depends_on, id, target;
                        metadata=(; role=:forward, destination, exposure))))
                end
            end
        end
        for prefix in plan.mounts
            extra_route!(id, :GET, _service_mount_metric_path(prefix), prefix, :mount)
        end
        for handler in plan.handlers
            extra_route!(id, handler.verb, handler.path, handler.path, :raw)
        end
    end
    for resource in resources
        id = "htmx:resource:" * _architecture_component(resource.name)
        push!(nodes, fragment(_architecture_node(id, :resource, string(resource.name),
            (; name=resource.name))))
        push!(edges, fragment(_architecture_edge(:owns, service_ids[resource.owner], id)))
        for listener in resource.listeners
            push!(edges, fragment(_architecture_edge(:subscribes, service_ids[listener], id)))
        end
        for route in resource.routes, target in targets(_service_route_key(route))
            push!(edges, fragment(_architecture_edge(:guards, id, target)))
        end
        for handler in resource.handlers
            target = _service_route_node_id((handler.verb, handler.path))
            push!(edges, fragment(_architecture_edge(:guards, id, target)))
        end
    end
    (; service_ids, extra_routes=length(extra_route_ids))
end

# Only HTTP/mount wiring is inferred here. DynamicObjects owns requirement
# traversal, containment context, boundary stopping and uncertainty diagnostics.
function _service_declarations(root::Type, plans::Vector{NamedTuple}, resources::Vector{NamedTuple})
    (; htmx_fragment, statistics) = _application_descriptor_parts(root)
    route_nodes = Dict{Tuple{Symbol,String},Vector{String}}()
    properties = Dict{Tuple{Symbol,String},Set{String}}()
    mounts = Set{String}()
    for node in htmx_fragment.nodes
        if node.kind === :mount
            push!(mounts, node.id::String)
        elseif node.kind === :route
            meta = node.metadata
            key = (meta.verb::Symbol, meta.path::String)
            push!(get!(Vector{String}, route_nodes, key), node.id::String)
            property = meta.property_node
            property === nothing || push!(get!(Set{String}, properties, key), property::String)
        end
    end
    edges = NamedTuple[]
    for edge in htmx_fragment.edges
        if edge.kind === :reads
            push!(edges, _architecture_edge(:depends_on, edge.from, edge.to;
                metadata=(; via=edge.id, role=:operation_or_mount)))
        elseif edge.kind === :serves ||
                (edge.kind === :contains && edge.from in mounts && edge.to in mounts)
            push!(edges, _architecture_edge(:depends_on, edge.to, edge.from;
                metadata=(; via=edge.id, role=:mount_context)))
        end
    end
    nodes = NamedTuple[]
    (; service_ids) = _service_records!(nodes, edges, plans, resources;
        targets=key -> route_nodes[key], service_metadata=plan -> (; name=plan.name))
    services_fragment = (; namespace="htmxobjects.services", nodes, edges)
    descriptor = _finalize_application_descriptor(root, htmx_fragment, statistics, (services_fragment,))
    graph = _declaration_graph_from_application(descriptor)
    selected = NamedTuple[]
    for plan in plans
        boundaries = String[]
        for key in keys(plan.forwards)
            append!(boundaries, route_nodes[key])
        end
        execution = DynamicObjects.declaration_selection(graph, service_ids[plan.name]; boundaries)
        compile_roots = String[]
        for route in plan.compile
            append!(compile_roots, route_nodes[_service_route_key(route)])
        end
        compilation = DynamicObjects.declaration_selection(graph, compile_roots)
        push!(selected, merge(plan, (; execution, compilation)))
    end
    (; descriptor, selected, properties)
end

function _service_resolve_lazy!(
        inv_ref::Base.RefValue{Union{Nothing,Vector{Tuple{Type,NamedTuple}}}},
        root::Type, selection)
    selection isa AbstractVector && isempty(selection) && return NamedTuple[]
    inv = inv_ref[]
    if inv === nothing
        inv = _route_inventory(root)
        inv_ref[] = inv
    end
    _service_routes(inv, selection)
end

_service_http_verb(verb::Symbol) = verb in (:WEBSOCKET, :SSE) ? :GET : verb
_service_verbs_overlap(a::Symbol, b::Symbol) = a === b || a === :* || b === :*

function _service_check_reserved_mounts(service::Symbol, mounts)
    for m in mounts
        (m in ("/__htmxobjects", "/__htmxobjects/services") ||
         m in _SERVICE_RESERVED_PATHS ||
         startswith(m, "/__htmxobjects/services/")) && throw(ArgumentError(
            "service $service: mount $m overlaps reserved service paths"))
    end
    nothing
end

function _service_check_reserved_raw(service::Symbol, handlers)
    for h in handlers
        path = h isa Tuple ? h[2] : h.path
        (path in _SERVICE_RESERVED_PATHS ||
         path == "/__htmxobjects/services/**" ||
         startswith(path, "/__htmxobjects/services/")) && throw(ArgumentError(
            "service $service: raw handler $path is reserved for authenticated service operations"))
    end
    nothing
end

function _service_route_paths(@nospecialize(route))
    verb = string(route.verb::Symbol)
    stream_verb = get(_TRANSPORT_HTTP_METHODS, verb, nothing)
    paths = String[route.path::String]
    if stream_verb === nothing
        path_params = NamedTuple[]
        for p in route.params
            p.source === :path && !p.inherited && push!(path_params, p)
        end
        for idx in lastindex(path_params):-1:firstindex(path_params)
            p = path_params[idx]
            p.required && break
            endswith(last(paths), "/{" * string(p.name) * "}") || break
            push!(paths, _service_parent_path(last(paths)))
        end
    end
    String[isempty(p) ? "/" : p for p in paths]
end

function _service_check_raw_handlers(service_routes, service_handlers)
    raw_by_shape = Dict{String,Vector{Tuple{Symbol,Symbol,String}}}()
    raw_mut_owner = Dict{Tuple{Symbol,String},Symbol}()
    for (svc, h) in service_handlers
        verb = h isa Tuple ? h[1] : h.verb
        path = h isa Tuple ? h[2] : h.path
        key = (verb, path)
        if _service_raw_mutating(verb)
            prev = get(raw_mut_owner, key, svc)
            prev === svc || throw(ArgumentError(
                "raw handler $verb $path has two local owners: $prev and $svc"))
            raw_mut_owner[key] = svc
        end
        shape = _route_shape(path)
        existing = get!(Vector{Tuple{Symbol,Symbol,String}}, raw_by_shape, shape)
        for (other_svc, other_verb, other_path) in existing
            _service_verbs_overlap(verb, other_verb) || continue
            if other_path != path || other_verb != verb
                throw(ArgumentError(
                    "raw handlers $other_verb $other_path (service $other_svc) and $verb $path (service $svc) collide on the router"))
            end
        end
        push!(existing, (svc, verb, path))
    end
    isempty(raw_by_shape) && return nothing
    for (svc, route) in service_routes
        rverb = _service_http_verb(route.verb::Symbol)
        for rpath in _service_route_paths(route)
            shape = _route_shape(rpath)
            haskey(raw_by_shape, shape) || continue
            for (hsvc, hverb, hpath) in raw_by_shape[shape]
                _service_verbs_overlap(hverb, rverb) && throw(ArgumentError(
                    "raw handler $hverb $hpath (service $hsvc) collides with route $(route.verb) $(route.path) (service $svc)"))
            end
        end
    end
    nothing
end

function _service_check_mount_raw_collisions(service_mounts, service_handlers)
    (isempty(service_mounts) || isempty(service_handlers)) && return nothing
    mount_shapes = Dict{String,Vector{Tuple{Symbol,String}}}()
    for (svc, prefix) in service_mounts
        shape = _route_shape(_service_mount_metric_path(prefix))
        push!(get!(Vector{Tuple{Symbol,String}}, mount_shapes, shape), (svc, prefix))
    end
    for (hsvc, h) in service_handlers
        hverb = h isa Tuple ? h[1] : h.verb
        hpath = h isa Tuple ? h[2] : h.path
        _service_verbs_overlap(hverb, :GET) || continue
        shape = _route_shape(hpath)
        haskey(mount_shapes, shape) || continue
        msvc, prefix = first(mount_shapes[shape])
        throw(ArgumentError(
            "raw handler $hverb $hpath (service $hsvc) collides with mount $prefix (service $msvc)"))
    end
    nothing
end

function _service_resolve_resource_selection(inv_ref, root::Type, selection,
        declared_raw::Set{Tuple{Symbol,String}})
    raw_keys = Tuple{Symbol,String}[]
    seen_raw = Set{Tuple{Symbol,String}}()
    if selection isa AbstractVector
        route_items = Any[]
        for item in selection
            spec = _service_try_raw_spec(item)
            if spec !== nothing && spec in declared_raw
                spec in seen_raw || (push!(seen_raw, spec); push!(raw_keys, spec))
            else
                push!(route_items, item)
            end
        end
        routes = _service_resolve_lazy!(inv_ref, root, route_items)
        return routes, raw_keys
    end
    spec = _service_try_raw_spec(selection)
    if spec !== nothing && spec in declared_raw
        return NamedTuple[], Tuple{Symbol,String}[spec]
    end
    _service_resolve_lazy!(inv_ref, root, selection), raw_keys
end

"""
    service_plan(root, slices; resources=[]) -> ServicePlan

Resolve explicit service slices against one authored application's route
inventory. `resources` contains `resource_name => route_collection` pairs naming
every operation that accesses that mutable resource. Exactly one slice must own
each resource, and only its owner may execute those operations locally. Mutation
routes cannot execute in two services. GET is not proof of purity: declare
resources used by effectful reads too.

The plan preserves full mount/parameter descriptors, distinguishes public,
internal, forwarded and compile-only routes, and retains all package definitions.
It neither constructs the root nor executes a property. Unknown selections,
missing destinations, conflicting owners and a task on a resource declared by
two services are errors; a local task may repeat (see [`ServiceSlice`](@ref)).

Each slice's `execution` and `compilation` fields are DynamicObjects declaration
selections: required IDs, external boundaries, containing context, original
records, selection reasons and unresolved diagnostics. Mount computations are
retained alongside operation dependencies. `execution.unresolved` reports
uncertain dynamic/nested reads; all definitions remain loaded conservatively,
so an empty diagnostic list is not a whole-program or purity proof.
"""
function service_plan(root::Type, slices; resources=[])
    names = Symbol[]
    seen_names = Set{Symbol}()
    for slice in slices
        sname = slice.name::Symbol
        sname in seen_names && throw(ArgumentError("duplicate service names"))
        push!(seen_names, sname)
        push!(names, sname)
    end
    isempty(names) && throw(ArgumentError("a service plan needs at least one slice"))
    inv_ref = Ref{Union{Nothing,Vector{Tuple{Type,NamedTuple}}}}(nothing)
    package_keys = nothing
    plans = NamedTuple[]
    for slice in slices
        public = _service_resolve_lazy!(inv_ref, root, slice.routes)
        internal = _service_resolve_lazy!(inv_ref, root, slice.internal)
        forwards = Dict{Tuple{Symbol,String},Symbol}()
        forward_routes = NamedTuple[]
        for (selection, destination) in slice.forwards
            destination = Symbol(destination)
            destination in seen_names || throw(ArgumentError("unknown destination service $destination"))
            destination == slice.name && throw(ArgumentError("service $(slice.name) forwards to itself"))
            for route in _service_resolve_lazy!(inv_ref, root, selection)
                route.verb in (:SSE, :WEBSOCKET) && throw(ArgumentError(
                    "service boundaries require buffered HTTP operations"))
                key = _service_route_key(route)
                haskey(forwards, key) && throw(ArgumentError("duplicate forwarding boundary $key"))
                forwards[key] = destination
                push!(forward_routes, route)
            end
        end
        local_routes = NamedTuple[]
        seen_local = Set{Tuple{Symbol,String}}()
        for group in (public, internal), r in group
            key = _service_route_key(r)
            (haskey(forwards, key) || key in seen_local) && continue
            push!(seen_local, key)
            push!(local_routes, r)
        end
        compile = if slice.compile !== nothing
            _service_resolve_lazy!(inv_ref, root, slice.compile)
        elseif isempty(local_routes)
            NamedTuple[]
        else
            # Keep all mounts in the runtime and manifest. Each package can
            # precompile its own handlers once, even when many slices mount it.
            if package_keys === nothing
                package_keys = _service_keys(r for (owner, r) in inv_ref[]
                    if _route_package(owner) === _route_package(root))
            end
            filter(r -> _service_route_key(r) in package_keys, local_routes)
        end
        # A stream answers its own public connection; `dispatch`, local or
        # from a peer, is a buffered call and cannot consume one.
        for route in internal
            route.verb in (:SSE, :WEBSOCKET) && throw(ArgumentError(
                "$(route.verb) $(route.path) can only be a public route of service $(slice.name): internal operations are buffered dispatch calls"))
        end
        for (task, resource) in slice.tasks
            resource === nothing || resource in slice.owns || throw(ArgumentError(
                "service $(slice.name) declares task $task for $resource, which it does not own"))
        end
        length(unique(first.(slice.tasks))) == length(slice.tasks) ||
            throw(ArgumentError("service $(slice.name) declares a task name twice"))
        _service_check_reserved_mounts(slice.name, slice.mounts)
        _service_check_reserved_raw(slice.name, slice.handlers)
        push!(plans, (; name=slice.name, root=_service_root_name(root), public, internal,
                       local_routes, forwards, forward_routes, compile, owns=copy(slice.owns),
                       subscribes=copy(slice.subscribes),
                       tasks=[(; name=t, resource=r) for (t, r) in slice.tasks],
                       mounts=copy(slice.mounts),
                       raw_keys=copy(slice.handlers)))
    end
    _service_check_task_names(plans)
    local_keys = Dict{Symbol,Set{Tuple{Symbol,String}}}()
    raw_key_sets = Dict{Symbol,Set{Tuple{Symbol,String}}}()
    all_raw_keys = Set{Tuple{Symbol,String}}()
    all_service_routes = Tuple{Symbol,NamedTuple}[]
    all_service_handlers = Tuple{Symbol,Tuple{Symbol,String}}[]
    all_service_mounts = Tuple{Symbol,String}[]
    for p in plans
        local_keys[p.name] = _service_keys(p.local_routes)
        raw_key_sets[p.name] = Set(p.raw_keys)
        union!(all_raw_keys, p.raw_keys)
        for r in Iterators.flatten((p.local_routes, p.forward_routes))
            push!(all_service_routes, (p.name, r))
        end
        for h in p.raw_keys
            push!(all_service_handlers, (p.name, h))
        end
        for m in p.mounts
            push!(all_service_mounts, (p.name, m))
        end
    end
    _service_check_raw_handlers(all_service_routes, all_service_handlers)
    _service_check_mount_raw_collisions(all_service_mounts, all_service_handlers)
    mutation_owner = Dict{Tuple{Symbol,String},Symbol}()
    for plan in plans
        for (key, destination) in plan.forwards
            key in local_keys[destination] || throw(ArgumentError(
                "unresolved boundary $key from $(plan.name): $destination must execute it locally"))
        end
        for key in local_keys[plan.name]
            _verb_mutation(string(first(key))) || continue
            owner = get(mutation_owner, key, plan.name)
            owner == plan.name || throw(ArgumentError(
                "mutation $key has two local owners: $owner and $(plan.name)"))
            mutation_owner[key] = plan.name
        end
    end
    resource_plans = NamedTuple[]
    declared_resources = Set{Symbol}()
    raw_touched = Dict{Tuple{Symbol,String},Vector{Symbol}}()
    for (name, selection) in resources
        name = Symbol(name)
        name in declared_resources && throw(ArgumentError("duplicate resource $name"))
        push!(declared_resources, name)
        owners = Symbol[p.name for p in plans if name in p.owns]
        length(owners) == 1 || throw(ArgumentError(
            "resource $name needs exactly one owner; found $(repr(owners))"))
        owner = only(owners)
        routes, guarded_raw = _service_resolve_resource_selection(inv_ref, root, selection, all_raw_keys)
        keys = _service_keys(routes)
        raw_set = Set(guarded_raw)
        for key in guarded_raw
            push!(get!(Vector{Symbol}, raw_touched, key), name)
        end
        for plan in plans
            plan.name == owner && continue
            overlap = intersect(keys, local_keys[plan.name])
            isempty(overlap) || throw(ArgumentError(
                "service $(plan.name) executes $name operations $(collect(overlap)); owner is $owner, declare a forward"))
            raw_overlap = intersect(raw_set, raw_key_sets[plan.name])
            isempty(raw_overlap) || throw(ArgumentError(
                "service $(plan.name) executes $name raw handlers $(collect(raw_overlap)); owner is $owner"))
        end
        push!(resource_plans, (; name, owner, routes,
            handlers=[(; verb=k[1], path=k[2]) for k in sort!(copy(guarded_raw); by=k -> (string(k[1]), k[2]))]))
    end
    for plan in plans, name in plan.owns
        name in declared_resources || throw(ArgumentError("owned resource $name has no operation declaration"))
    end
    plans = NamedTuple[(; name=p.name, root=p.root, public=p.public, internal=p.internal,
            local_routes=p.local_routes, forwards=p.forwards, forward_routes=p.forward_routes,
            compile=p.compile, owns=p.owns, subscribes=p.subscribes, tasks=p.tasks, mounts=p.mounts,
            handlers=[(; verb=k[1], path=k[2],
                resources=sort!(unique!(copy(get(raw_touched, k, Symbol[])))))
                for k in sort!(copy(p.raw_keys); by=k -> (string(k[1]), k[2]))]) for p in plans]
    resource_plans = _service_event_listeners(plans, resource_plans)
    (; descriptor, selected, properties) = _service_declarations(root, plans, resource_plans)
    for resource in resource_plans
        resource_properties = Set{String}()
        for route in resource.routes
            union!(resource_properties, get(properties, _service_route_key(route), Set{String}()))
        end
        for plan in selected
            plan.name === resource.owner && continue
            for req_id in plan.execution.required::Vector{String}
                req_id in resource_properties && throw(ArgumentError(
                    "service $(plan.name) directly requires $(resource.name) operations owned by $(resource.owner); use dispatch at the declared forwarding boundary"))
            end
        end
    end
    manifested = NamedTuple[merge(slice, (; manifest=_service_slice_manifest(slice, resource_plans)))
                            for slice in selected]
    ServicePlan(root, manifested, resource_plans, descriptor)
end
service_plan(root, slices; kwargs...) = service_plan(typeof(root), slices; kwargs...)

"""
    service_topology(plan_or_descriptor)

Project `htmxobjects.services` into `htmxobjects.service-topology/v1`, without
constructing an application or evaluating properties. `services` contain `id`,
`name`, `operations` and owned resource IDs. Each operation retains its route
`id`, `verb`, `path`, `role` (`:local`/`:forward`), `exposure`
(`:public`/`:internal`) and `destination`. `connections` group forwarded
operations by source/destination service ID. `resources` contain their owner
service ID, remote event listener IDs (`listeners`) and guarded route IDs.
Ordering is deterministic. Older fragments
without exposure metadata report `:unknown`, never an assumed public route.
"""
service_topology(plan::ServicePlan) = service_topology(plan.descriptor)
function service_topology(descriptor::NamedTuple)
    descriptor.schema == _APPLICATION_DESCRIPTOR_SCHEMA || throw(ArgumentError(
        "expected $(_APPLICATION_DESCRIPTOR_SCHEMA)"))
    nodes = Dict(n.id => n for n in descriptor.nodes)
    services = sort!([n for n in descriptor.nodes
        if n.fragment == "htmxobjects.services" && n.kind === :service]; by=n -> n.id)
    resources = sort!([n for n in descriptor.nodes
        if n.fragment == "htmxobjects.services" && n.kind === :resource]; by=n -> n.id)
    names = Dict(n.metadata.name => n.id for n in services)
    operations = Dict(n.id => NamedTuple[] for n in services)
    owned = Dict(n.id => String[] for n in services)
    owners = Dict{String,String}()
    guarded = Dict(n.id => String[] for n in resources)
    listeners = Dict(n.id => String[] for n in resources)
    connections = Dict{Tuple{String,String},Vector{NamedTuple}}()
    for edge in descriptor.edges
        edge.fragment == "htmxobjects.services" || continue
        if edge.kind === :owns
            push!(owned[edge.from], edge.to)
            owners[edge.to] = edge.from
        elseif edge.kind === :subscribes
            push!(listeners[edge.to], edge.from)
        elseif edge.kind === :guards
            push!(guarded[edge.from], edge.to)
        elseif haskey(operations, edge.from) && edge.kind === :depends_on
            route = nodes[edge.to]
            role = edge.metadata.role
            destination = role === :forward ? names[edge.metadata.destination] : nothing
            operation = (; id=route.id, verb=route.metadata.verb,
                path=route.metadata.path, role,
                exposure=get(edge.metadata, :exposure, :unknown), destination)
            push!(operations[edge.from], operation)
            if destination !== nothing
                push!(get!(Vector{NamedTuple}, connections, (edge.from, destination)), operation)
            end
        end
    end
    order = op -> (string(op.verb), op.path, op.id)
    (; schema="htmxobjects.service-topology/v1",
        services=[(; id=n.id, name=n.metadata.name,
            operations=sort!(operations[n.id]; by=order), resources=sort!(owned[n.id])) for n in services],
        connections=[(; source=key[1], destination=key[2],
            operations=sort!(connections[key]; by=order)) for key in sort!(collect(keys(connections)))],
        resources=[(; id=n.id, name=n.metadata.name, owner=owners[n.id],
            routes=sort!(guarded[n.id]), listeners=sort!(listeners[n.id])) for n in resources])
end

# One implementation table serves every process (`start_service_tasks!`), so a
# task on a resource belongs to one service of a plan. A local task (no
# resource) may be declared by several services, each running its own copy, but
# one name never means both.
function _service_check_task_names(slices)
    first_seen = Dict{Symbol,Tuple{Symbol,Union{Nothing,Symbol}}}()
    for slice in slices, task in slice.tasks
        seen = get(first_seen, task.name, nothing)
        if seen === nothing
            first_seen[task.name] = (slice.name, task.resource)
            continue
        end
        other, resource = seen
        other === slice.name && continue
        resource === nothing && task.resource === nothing && continue
        resource !== nothing && task.resource !== nothing && throw(ArgumentError(
            "services $other and $(slice.name) both declare task $(task.name); a task on a resource belongs to one service of a plan"))
        local_in, bound_in, bound = resource === nothing ?
            (other, slice.name, task.resource) : (slice.name, other, resource)
        throw(ArgumentError(
            "task $(task.name) is a local task in service $local_in but a task on $bound in service $bound_in; give them different names"))
    end
    nothing
end

function _service_slice(plan::ServicePlan, name)
    index = findfirst(p -> p.name == Symbol(name), plan.slices)
    index === nothing && throw(ArgumentError("unknown service $(repr(name))"))
    plan.slices[index]
end

"""
    service_owns(plan, service, resource) -> Bool

Check a declared resource's owner before constructing application state or
starting its singleton background work. This is a plan check, not a distributed
lock: a deployment must run only one active generation of a mutable owner.
"""
function service_owns(plan::ServicePlan, service, resource)
    slice = _service_slice(plan, service)
    any(r -> r.name == Symbol(resource), plan.resources) ||
        throw(ArgumentError("unknown resource $(repr(resource))"))
    Symbol(resource) in slice.owns
end

"""
    precompile_routes!(plan::ServicePlan, service)

Compile this slice's selected handler shapes without executing their bodies.
Compile-only operations remain absent from both public and internal routers.
A plan composed from manifests holds no root type: call
[`precompile_service`](@ref) with the slice package's own root instead.
"""
function precompile_routes!(plan::ServicePlan, name)
    plan.root === nothing && throw(ArgumentError(
        "a plan composed from service manifests loads no root type; " *
        "call precompile_service(Root, manifest) in the service's own package"))
    precompile_routes!(plan.root, _service_slice(plan, name).compile)
end

const _SERVICE_SCOPE = ScopedValues.ScopedValue{Any}(nothing)
const _SERVICE_PEER_OVERRIDE = ScopedValues.ScopedValue{Any}(nothing)
const _SERVICE_PROBE = ScopedValues.ScopedValue{Bool}(false)
const _SERVICE_BEFORE_FORWARD_IO = ScopedValues.ScopedValue{Any}(nothing)
const _SERVICE_OBSERVATIONS_PATH = "/__htmxobjects/services/observations"
const _SERVICE_MANIFEST_PATH = "/__htmxobjects/services/manifest"
# Task, peer and exit requests a process run by `run_service` answers.
const _SERVICE_CONTROL_PATH = "/__htmxobjects/services/control"
# Event batches another service of the plan posts to a channel's owner.
const _SERVICE_EVENTS_PATH = "/__htmxobjects/services/events"
const _SERVICE_RESERVED_PATHS = (_SERVICE_OBSERVATIONS_PATH, _SERVICE_MANIFEST_PATH,
    _SERVICE_CONTROL_PATH, _SERVICE_EVENTS_PATH)

mutable struct _ServicePeerTarget
    id::Int
    origin::String
    generation::Union{Nothing,String}
    active::Int
end

mutable struct _ServicePeerState
    current::_ServicePeerTarget
    draining::Vector{_ServicePeerTarget}
    next_id::Int
end

Base.@kwdef mutable struct _ServiceCounts
    requests::Int = 0
    completed::Int = 0
    failures::Int = 0
    client_errors::Int = 0
    server_errors::Int = 0
    exceptions::Int = 0
    transport_errors::Int = 0
    total_seconds::Float64 = 0.0
    max_seconds::Float64 = 0.0
end

mutable struct _ServiceMetric
    lifetime::_ServiceCounts
    buckets::Vector{Tuple{Int,_ServiceCounts}}
    active::Int
    last_activity::Union{Nothing,Float64}
    last_seconds::Union{Nothing,Float64}
end
_ServiceMetric() = _ServiceMetric(_ServiceCounts(),
    [(typemin(Int), _ServiceCounts()) for _ in 1:60], 0, nothing, nothing)

_service_second() = floor(Int, time_ns() / 1.0e9)
function _service_bucket!(metric, second)
    index = mod(second, length(metric.buckets)) + 1
    stamp, bucket = metric.buckets[index]
    if stamp != second
        bucket = _ServiceCounts()
        metric.buckets[index] = (second, bucket)
    end
    bucket
end

function _service_completed!(counts, status, seconds, transport)
    counts.completed += 1
    counts.failures += status == 0 || status >= 400
    counts.client_errors += 400 <= status < 500
    counts.server_errors += status >= 500
    counts.exceptions += status == 0
    counts.transport_errors += transport
    counts.total_seconds += seconds
    counts.max_seconds = max(counts.max_seconds, seconds)
end

function _service_counts(counts)
    (; requests=counts.requests, completed=counts.completed, failures=counts.failures,
        client_errors=counts.client_errors, server_errors=counts.server_errors,
        exceptions=counts.exceptions, transport_errors=counts.transport_errors,
        latency=(; total_seconds=counts.total_seconds,
            mean_seconds=counts.completed == 0 ? nothing : counts.total_seconds / counts.completed,
            max_seconds=counts.completed == 0 ? nothing : counts.max_seconds))
end

function _service_metric_snapshot(metric, second)
    recent = _ServiceCounts()
    for (stamp, bucket) in metric.buckets
        second - 60 < stamp <= second || continue
        for name in fieldnames(_ServiceCounts)
            value = getfield(bucket, name)
            setfield!(recent, name, name === :max_seconds ? max(recent.max_seconds, value) :
                getfield(recent, name) + value)
        end
    end
    (; active=metric.active, last_activity=metric.last_activity,
        last_seconds=metric.last_seconds, lifetime=_service_counts(metric.lifetime),
        recent=_service_counts(recent))
end

function _service_measure(f, service, key, req)
    metric = service.metrics[key]
    started = time_ns()
    lock(service.lock) do
        metric.active += 1
        metric.last_activity = time()
        metric.lifetime.requests += 1
        _service_bucket!(metric, _service_second()).requests += 1
    end
    status = 0
    # A new request scope owns its transport outcome, including nested dispatch.
    transport = Ref(false)
    try
        response = ScopedValues.with(_SERVICE_SCOPE => (; service, request=req, transport)) do
            f()
        end
        status = response.status
        response
    catch err
        # A finished `@ws` session: the connection switched protocols.
        err isa _WebSocketClosed && (status = 101)
        rethrow()
    finally
        seconds = (time_ns() - started) / 1.0e9
        lock(service.lock) do
            metric.active -= 1
            metric.last_activity = time()
            metric.last_seconds = seconds
            _service_completed!(metric.lifetime, status, seconds, transport[])
            _service_completed!(_service_bucket!(metric, _service_second()), status, seconds, transport[])
        end
    end
end

# One declared background task of a runtime's slice. `state`, the times, the
# error and `task` change under the runtime's lock; `stop` is read lock-free by
# the task itself (`service_task_stopping`).
mutable struct _ServiceTaskState
    const name::Symbol
    const resource::Union{Nothing,Symbol}  # `nothing`: a local task
    state::Symbol
    task::Union{Nothing,Task}
    @atomic stop::Bool
    const wake::Threads.Condition
    started_at::Union{Nothing,Float64}
    ended_at::Union{Nothing,Float64}
    error::Union{Nothing,String}
    starts::Int
end
_ServiceTaskState(name::Symbol, resource::Union{Nothing,Symbol}) =
    _ServiceTaskState(name, resource, :declared, nothing, false, Threads.Condition(),
                      nothing, nothing, nothing, 0)

# Event counts of one channel on one runtime (`publish_event!`,
# service_events.jl), changed under the runtime's lock.
Base.@kwdef mutable struct _ServiceEventCounts
    owner::Symbol
    published::Int = 0
    delivered::Int = 0
    received::Int = 0
    forwarded::Int = 0
    coalesced::Int = 0
    dropped::Int = 0
    gaps::Int = 0
    subscriber_errors::Int = 0
    total_seconds::Float64 = 0.0
    max_seconds::Float64 = 0.0
    last_error::Union{Nothing,String} = nothing
end

# Markers waiting for one peer: `(channel, marker, queued_at)` in
# first-arrival order, the same pairs as a set for coalescing, and whether a
# sender task is running. Changed under the runtime's lock.
Base.@kwdef mutable struct _ServiceEventOutbox
    pending::Vector{Tuple{Symbol,String,UInt64}} = Tuple{Symbol,String,UInt64}[]
    queued::Set{Tuple{Symbol,String}} = Set{Tuple{Symbol,String}}()
    sending::Bool = false
    warned::Bool = false
    # One sequence per channel, advanced only after coalescing. A gap
    # skips a number, so it survives a lost notification of the gap itself.
    sequences::Dict{Symbol,Int} = Dict{Symbol,Int}()
    gaps::Set{Symbol} = Set{Symbol}()
    pulse::Bool = false
end

Base.@kwdef mutable struct _ServiceEventInbox
    lock::ReentrantLock = ReentrantLock()
    generation::String = ""
    target::Int = 0
    sequence::Int = 0
    seen::UInt64 = 0
    disconnected::Bool = false
end

"""
    ServiceRuntime(plan, service, app; endpoints=Dict(), token,
                   contract, middleware=[], root_provider=nothing,
                   identity_headers=["Authorization", "Cookie", "X-Request-ID"],
                   request_timeout=60, metrics=true, handlers=[],
                   warn_unclaimed=true, operation_policy=OperationPolicy())
    ServiceRuntime(setup::Function, plan, service, app; kwargs...)

Build isolated public and internal routers using the ordinary route registrar.
`app` is an instance of the plan's root. For a plan composed from
[`ServiceManifest`](@ref)s, `app` is an instance of the root the service's own
manifest names, and its routes must still match that manifest; the other
services' code is never loaded. Run one instance of each application
type per process. Both local and forwarded `dispatch` calls pass through the
provided application `middleware`, as do public requests.

Declared file/vendor `mounts` (`ServiceSlice(...; mounts=["/vendor", ...])`)
attach from the process's [`vendorfiles`](@ref), [`staticfiles`](@ref) or
[`dynamicfiles`](@ref) mounts (refusing any declared mount not yet mounted).
To mount runtime-private copies without touching the process router or other
runtimes, pass a `do runtime ... end` `setup` callback calling
`vendorfiles(runtime, ...)`, `staticfiles(runtime, ...)` or
`dynamicfiles(runtime, ...)` (the same functions also replace a declared mount
on an existing runtime). Declared raw HTTP `handlers`
(`ServiceSlice(...; handlers=["* /p/{slug}/**"])`) bind from the `handlers`
table (`spec => f` pairs, where one shared table may be passed in every process
and each runtime mounts only its slice's declarations; missing declared
handlers or undeclared entries are refused). Raw handlers and file mounts run
under `middleware`, draining, bounded per-mount/per-template metrics and
provenance headers, without the `@htmx` blocking-poll guard so proxied apps'
polling and preload markers pass through. With `warn_unclaimed=true` (the
default), construction warns when process-global file/vendor mounts or raw
handlers are not claimed by any slice of `plan`.

`endpoints` maps destination service names to trusted HTTP base URLs. Peers must
share a nonempty deployment `token` and an explicit `contract` version. The
reserved service headers are accepted only with that token; a peer may call
only the boundaries its slice declares. Identity headers propagate through
nested dispatch, along with audience, language and request ID. A slice's public
`@ws` and `@sse` routes and streamed Markdown answers stream on the public
connection; calls between services, local or forwarded `dispatch`, stay
buffered. HTTP failures surface as 502 and mutations are never retried
automatically.

A browser's request to one of the slice's own routes runs under
`operation_policy` (an [`OperationPolicy`](@ref) or a mode Symbol), as the same
route does under [`route!`](@ref) with the same keyword and default: under
`:auto` a slow page answers with its shell and a load placeholder, a slow
fragment or mutation with a poller, and a `@preload` route preloads. Their
follow-up requests (`__htmxo_page_load`, `__htmxo_operation`, `__htmxo_poll`,
`HX-Preloaded`) carry the page's own path, which a [`ServiceFront`](@ref)
routes to this slice, so the runtime that started an operation answers its
polls. A poll that reaches a replacement process re-runs a read and answers a
mutation `OperationResultUnavailable`, as after a restart of an unsplit app;
[`drain_service!`](@ref) waits for running operations before the old process
stops. Everything else a runtime runs blocks and refuses those markers with 400:
local and peer `dispatch`, whose caller buffers the answer, and a public request
the runtime forwards to a peer. With `operation_policy=:blocking`, every request
blocks and refuses the markers. A plain `@get` is memoized, which also lets it
answer in the background once it outlasts the `:auto` grace, so a caller of
`runtime(req)` that needs finished answers, such as an in-process comparator,
passes `operation_policy=:blocking`.
`request_timeout` bounds each peer call (overall deadline on HTTP 2; read timeout
rounded up to whole seconds on HTTP 1); `dispatch(...; peer_timeout)` sets it for
one call. A process that gets its slice, peers, token and contract from
environment variables reads them with [`service_settings`](@ref) and passes the
result in place of `service`: `ServiceRuntime(plan, settings, app; ...)`. Arbitrary application context and
`StaticExport` do not cross peers.

Use `serve(service; ...)` to listen, [`switch_service_peer!`](@ref) and
[`drain_service_peer!`](@ref) to retarget a peer generation on a live runtime,
and [`drain_service!`](@ref) before replacing this process. Draining rejects new
requests with 503 and waits for active work; it never cancels work or claims a
timed-out operation completed.

`metrics=true` collects bounded per-operation counts and latency summaries,
including forwarded calls. Set `metrics=false` to disable collection. Read them
with [`service_observations`](@ref); expose a protected system page explicitly
with [`mount_service_monitor!`](@ref). No request bodies or raw URLs are retained.
"""
mutable struct ServiceRuntime
    plan::ServicePlan
    name::Symbol
    public::HTTP.Router
    local_router::HTTP.Router
    calls::HTTP.Router
    incoming::Dict{Symbol,HTTP.Router}
    endpoints::Dict{Symbol,String}
    peers::Dict{Symbol,_ServicePeerState}
    token::String
    contract::String
    generation::String
    middleware::Vector
    identity_headers::Vector{String}
    request_timeout::Float64
    lock::ReentrantLock
    accepting::Bool
    active::Int
    metrics::Union{Nothing,Dict{Tuple{Symbol,String},_ServiceMetric}}
    started_at::Float64
    monitors::Dict{String,Function}
    # Open `@ws` sessions and `@sse` streams: how to end each one early.
    streams::Dict{Int,Any}
    next_stream::Int
    ending_streams::Bool
    # The slice's declared background tasks (`start_service_tasks!`).
    tasks::Dict{Symbol,_ServiceTaskState}
    # What `run_service` lets control requests do: task implementations and
    # the process's exit request; `nothing` refuses control requests.
    control::Any
    # Declared file/vendor mounts (normalized prefix => isolated HTTP.Router).
    mounts::Dict{String,HTTP.Router}
    # The policy a browser's request to one of the slice's own routes runs
    # under (`_service_app_policy`); everything else the runtime runs blocks.
    operation_policy::OperationPolicy
    # GET resumes (`__htmxo_verb`) of the slice's own public mutations, at
    # their paths (`_service_public_answer`).
    resumes::HTTP.Router
    # Index the plan's resources by their wire names once, so validating a
    # batch never scans the plan per marker or interns a peer's strings.
    event_channels::Dict{String,@NamedTuple{name::Symbol, owner::Symbol, listeners::Vector{Symbol}, listening::Bool}}
    events::Dict{Symbol,_ServiceEventCounts}
    outboxes::Dict{Symbol,_ServiceEventOutbox}
    inboxes::Dict{Tuple{Symbol,Symbol},_ServiceEventInbox}
    event_timer::Union{Nothing,Timer}
end

struct _ServiceStaticResponse
    status::Int
end
(h::_ServiceStaticResponse)(_) = HTTP.Response(h.status)

struct _ServiceNotFound
    service::ServiceRuntime
end
(h::_ServiceNotFound)(req) = _service_run(h.service, _ServiceStaticResponse(404), req)

struct _ServiceMethodNotAllowed
    service::ServiceRuntime
end
(h::_ServiceMethodNotAllowed)(req) = _service_run(h.service, _ServiceStaticResponse(405), req)

struct _ServiceLocalCall
    service::ServiceRuntime
    key::Tuple{Symbol,String}
end
(h::_ServiceLocalCall)(req) = _service_run(h.service, h.service.local_router, req;
    key=h.key, app_policy=_service_app_policy(h.service, req))

# A browser's request to one of the slice's own routes runs under the runtime's
# `operation_policy`, as the same route does in one process: a slow page
# answers with its shell and a load placeholder, a slow fragment with a poller,
# and their follow-ups (`__htmxo_page_load`, `__htmxo_operation`,
# `__htmxo_poll`, `HX-Preloaded`) come back to the same path, which a
# `ServiceFront` routes to this slice. In-process and peer `dispatch` and
# forwarded calls stay blocking: their caller buffers the answer.
_service_app_policy(service, req) =
    get(req.context, :htmxo_service_public, nothing) === service &&
        !_blocking_policy(service.operation_policy)

struct _ServiceForwarder
    service::ServiceRuntime
    peer::Symbol
end
(h::_ServiceForwarder)(req) = _service_forward(h.service, h.peer, req)

struct _ServiceForwardCall
    service::ServiceRuntime
    peer::Symbol
    key::Tuple{Symbol,String}
end
(h::_ServiceForwardCall)(req) =
    _service_run(h.service, _ServiceForwarder(h.service, h.peer), req; key=h.key)

struct _ServiceDispatchCall
    service::ServiceRuntime
end
(h::_ServiceDispatchCall)(req) = h.service.calls(req)

struct _ServiceMountCall
    service::ServiceRuntime
    prefix::String
    key::Tuple{Symbol,String}
end
function (h::_ServiceMountCall)(req)
    _service_run(h.service, request -> begin
        mount_router = lock(() -> get(h.service.mounts, h.prefix, nothing), h.service.lock)
        mount_router === nothing && return HTTP.Response(404)
        _with_report(_request_report(request)) do
            ScopedValues.with(() -> mount_router(request), _AUDIENCE => export_audience(request))
        end
    end, req; key=h.key, blocking_guard=false)
end

struct _ServiceRawCall{F}
    service::ServiceRuntime
    handler::F
    key::Tuple{Symbol,String}
end
function (h::_ServiceRawCall)(req)
    _service_run(h.service, request -> begin
        _runtime_note_route!(request, string(h.key[1]), h.key[2])
        _with_report(_request_report(request)) do
            ScopedValues.with(() -> begin
                result = h.handler(request)
                result isa HTTP.Response ? result : to_response(result)
            end, _AUDIENCE => export_audience(request))
        end
    end, req; key=h.key, blocking_guard=false)
end

struct _ServiceBlockingRouter{R}
    router::R
end
function (h::_ServiceBlockingRouter)(request)
    # These transports may detach work from the admitted HTTP request.
    # Refuse them before the ordinary registrar can start such work.
    if _preload_request(request) || _operation_poll_request(request) ||
            _operation_attach_request(request)
        return HTTP.Response(400, "Service slices require a new blocking request, without preload or polling markers.\n")
    end
    h.router(request)
end

# `service` is the process switching: a `ServiceRuntime` probing a peer
# service, or a `ServiceFront` probing a target.
struct _ServicePeerCandidate{O}
    service::O
    peer::Symbol
    origin::String
    generation::String
    observation::NamedTuple
    headers::Vector{Pair{String,String}}
    timeout::Float64
end

# ASCII `'/'` (0x2f) never appears inside a multi-byte UTF-8 sequence, so
# scanning codeunits avoids `rsplit`/`rstrip` calls that depend on AbstractString
# invalidation triggers (e.g. StyledStrings).
function _service_rstrip_slashes(s::String)::String
    i = ncodeunits(s)
    while i > 0 && @inbounds(codeunit(s, i)) == UInt8('/')
        i -= 1
    end
    i == ncodeunits(s) ? s : String(SubString(s, 1, i))
end

function _service_origin(peer, url)::String
    origin = _service_rstrip_slashes(String(url)::String)
    uri = HTTP.URI(origin)
    uri.scheme in ("http", "https") && !isempty(uri.host) &&
        isempty(uri.userinfo) && isempty(uri.path) && isempty(uri.query) &&
        isempty(uri.fragment) || throw(ArgumentError("service endpoint for $peer must be an HTTP origin"))
    origin
end

function _service_peer_name(service::ServiceRuntime, peer; allow_self::Bool=false)::Symbol
    name = string(peer)
    index = findfirst(s -> string(s.name) == name, service.plan.slices)
    index === nothing && throw(ArgumentError("unknown service $(repr(peer))"))
    resolved = service.plan.slices[index].name
    !allow_self && resolved === service.name &&
        throw(ArgumentError("service $(service.name) cannot target itself as a peer"))
    resolved
end

_service_target_snapshot(target::_ServicePeerTarget) =
    (; id=target.id, origin=target.origin, generation=target.generation, active=target.active)

function _service_parent_path(p::String)::String
    i = ncodeunits(p)
    while i > 0 && @inbounds(codeunit(p, i)) != UInt8('/')
        i -= 1
    end
    i <= 1 ? "" : String(SubString(p, 1, i - 1))
end

function _service_register_route!(router, @nospecialize(route), handler)
    # Include the same URLs as the registrar: `@ws` and `@sse` routes answer
    # GET requests at their full path, other routes also at the paths that
    # leave out trailing path parameters with defaults.
    verb = string(route.verb::Symbol)
    verb = get(_TRANSPORT_HTTP_METHODS, verb, verb)
    for path in _service_route_paths(route)
        HTTP.register!(router, verb, path, handler)
    end
end

function _service_register!(router, routes, handler)
    for route in routes
        _service_register_route!(router, route, handler)
    end
end

function _service_register_mount!(router, prefix::String, handler;
        occupied_get_paths::AbstractSet{String}=Set{String}())
    HTTP.register!(router, "GET", _service_mount_metric_path(prefix), handler)
    prefix in occupied_get_paths || HTTP.register!(router, "GET", prefix, handler)
    nothing
end

function _service_raw_implementations(plan::ServicePlan, slice::NamedTuple, implementations)
    plan_raw = Set{Tuple{Symbol,String}}()
    for s in plan.slices, h in s.handlers
        push!(plan_raw, (h.verb, h.path))
    end
    provided = Dict{Tuple{Symbol,String},Any}()
    for entry in implementations
        entry isa Pair || throw(ArgumentError(
            "pass raw handlers as `\"METHOD /path\" => f` pairs; got $(repr(entry))"))
        key = _service_raw_spec(first(entry))
        fn = last(entry)
        (fn isa Pair || fn isa AbstractString || fn === nothing) && throw(ArgumentError(
            "raw handler for $(key[1]) $(key[2]) must be callable; got $(repr(fn))"))
        haskey(provided, key) && throw(ArgumentError(
            "duplicate raw handler implementation for $(key[1]) $(key[2])"))
        key in plan_raw || throw(ArgumentError(
            "raw handler $(key[1]) $(key[2]) is not declared by any service in the plan"))
        provided[key] = fn
    end
    for h in slice.handlers
        key = (h.verb, h.path)
        haskey(provided, key) || throw(ArgumentError(
            "service $(slice.name) declares raw handler $(key[1]) $(key[2]), which is missing from handlers"))
    end
    provided
end

function _service_warn_unclaimed(plan::ServicePlan, slice_name::Symbol)
    claimed_mounts = Set{String}()
    claimed_raw = Set{Tuple{Symbol,String}}()
    for s in plan.slices
        union!(claimed_mounts, s.mounts)
        for h in s.handlers
            push!(claimed_raw, (h.verb, h.path))
        end
    end
    unclaimed_mounts = lock(_MOUNTED_ROUTERS_LOCK) do
        sort!([p for p in keys(_MOUNTED_ROUTERS) if !(p in claimed_mounts)])
    end
    unclaimed_raw = lock(_RAW_HANDLERS_LOCK) do
        sort!([string(k[1], " ", k[2]) for k in keys(_RAW_HANDLERS) if !(k in claimed_raw)])
    end
    isempty(unclaimed_mounts) && isempty(unclaimed_raw) && return nothing
    parts = String[]
    isempty(unclaimed_mounts) || push!(parts, "mounts: " * join(unclaimed_mounts, ", "))
    isempty(unclaimed_raw) || push!(parts, "raw handlers: " * join(unclaimed_raw, ", "))
    @warn string("ServiceRuntime(:", slice_name, "): process router has ",
        join(parts, "; "),
        " not claimed by any slice in the plan; declare mounts=[...] or handlers=[...] on the slice that should serve them (or pass warn_unclaimed=false)")
    nothing
end

function _service_local_router(T::Type, routes::Vector{NamedTuple}, provider, policy)
    routers = (; all=HTTP.Router(), get=HTTP.Router(_no_get_route, _no_get_route))
    task_local_storage(:htmxo_registration_routers, routers) do
        _register_routes(T; root_provider=provider, operation_policy=policy,
                         selection=_service_keys(routes))
    end
    routers.all
end

function ServiceRuntime(setup::Union{Nothing,Function}, plan::ServicePlan, name,
        @nospecialize(app); endpoints=Dict(), token, contract, middleware=[],
        root_provider=nothing, identity_headers=["Authorization", "Cookie", "X-Request-ID"],
        request_timeout::Real=60, metrics::Bool=true, handlers=[], warn_unclaimed::Bool=true,
        operation_policy=OperationPolicy())
    slice = _service_slice(plan, name)
    if plan.root === nothing
        # A manifest names its root and routes; the loaded package must match.
        _service_check_manifest_root(slice.manifest, typeof(app))
    else
        typeof(app) === plan.root || throw(ArgumentError("app type differs from the service plan"))
    end
    isempty(token) && throw(ArgumentError("a service deployment token must not be empty"))
    isempty(contract) && throw(ArgumentError("an explicit service contract version is required"))
    isfinite(request_timeout) && request_timeout > 0 ||
        throw(ArgumentError("request_timeout must be finite and positive"))
    any(_service_header, identity_headers) && throw(ArgumentError(
        "identity_headers must not contain reserved service headers"))
    for node in plan.descriptor.nodes
        node.kind === :route && get(node, :fragment, "") == "htmxobjects" &&
            node.metadata.path in _SERVICE_RESERVED_PATHS &&
            throw(ArgumentError(
                "$(node.metadata.path) is reserved for authenticated service operations"))
    end
    raw_impls = _service_raw_implementations(plan, slice, handlers)
    mount_routers = Dict{String,HTTP.Router}()
    if !isempty(slice.mounts)
        lock(_MOUNTED_ROUTERS_LOCK) do
            for prefix in slice.mounts
                entry = get(_MOUNTED_ROUTERS, prefix, nothing)
                entry === nothing || (mount_routers[prefix] = entry.router)
            end
        end
    end
    addresses = Dict{Symbol,String}()
    for (peer, url) in endpoints
        peer = Symbol(peer)
        addresses[peer] = _service_origin(peer, url)
    end
    for peer in values(slice.forwards)
        haskey(addresses, peer) || throw(ArgumentError("missing endpoint for service $peer"))
    end
    for r in plan.resources
        r.owner === slice.name || continue
        for peer in r.listeners
            haskey(addresses, peer) || throw(ArgumentError(
                "missing endpoint for service $peer, which subscribes to $(r.name)"))
        end
    end
    peers = Dict{Symbol,_ServicePeerState}()
    for (peer, origin) in addresses
        peers[peer] = _ServicePeerState(_ServicePeerTarget(1, origin, nothing, 0), _ServicePeerTarget[], 2)
    end
    (; provider, policy) = _configure_route_root!(app; root_provider, operation_policy)
    local_router = _service_local_router(typeof(app), slice.local_routes, provider, policy)
    metrics_map = if metrics
        d = Dict{Tuple{Symbol,String},_ServiceMetric}()
        for route in slice.local_routes
            d[_service_route_key(route)] = _ServiceMetric()
        end
        for key in keys(slice.forwards)
            haskey(d, key) || (d[key] = _ServiceMetric())
        end
        for prefix in slice.mounts
            mkey = (:GET, _service_mount_metric_path(prefix))
            haskey(d, mkey) || (d[mkey] = _ServiceMetric())
        end
        for h in slice.handlers
            hkey = (h.verb, h.path)
            haskey(d, hkey) || (d[hkey] = _ServiceMetric())
        end
        d
    else
        nothing
    end
    subscriptions = Set(slice.subscribes)
    service = ServiceRuntime(plan, slice.name, HTTP.Router(), local_router, HTTP.Router(),
        Dict{Symbol,HTTP.Router}(), addresses, peers, String(token), String(contract),
        Random.randstring(24), collect(middleware), String[h for h in identity_headers],
        Float64(request_timeout), ReentrantLock(), true, 0, metrics_map, time(),
        Dict{String,Function}(), Dict{Int,Any}(), 0, false,
        Dict{Symbol,_ServiceTaskState}(t.name => _ServiceTaskState(t.name, t.resource) for t in slice.tasks),
        nothing, mount_routers, policy, HTTP.Router(_no_get_route, _no_get_route),
        Dict(String(r.name) => (; r.name, r.owner, r.listeners, listening=r.name in subscriptions)
            for r in plan.resources),
        Dict{Symbol,_ServiceEventCounts}(), Dict{Symbol,_ServiceEventOutbox}(),
        Dict{Tuple{Symbol,Symbol},_ServiceEventInbox}(), nothing)
    setup === nothing || setup(service)
    if !isempty(slice.mounts)
        lock(service.lock) do
            for prefix in slice.mounts
                haskey(service.mounts, prefix) || throw(ArgumentError(
                    "service $(slice.name) declares mount $(repr(prefix)), which is not mounted; " *
                    "call vendorfiles/staticfiles/dynamicfiles before constructing ServiceRuntime, " *
                    "or mount it in ServiceRuntime(plan, name, app) do rt ... end"))
            end
        end
    end
    # Unknown routes still pass through application policy, but never allocate
    # a metric keyed by an arbitrary caller-controlled URL.
    service.public = _service_empty_router(service)
    service.calls = _service_empty_router(service)
    occupied_calls_get = Set{String}()
    for r in Iterators.flatten((slice.local_routes, slice.forward_routes))
        _service_http_verb(r.verb::Symbol) === :GET || continue
        union!(occupied_calls_get, _service_route_paths(r))
    end
    for h in slice.handlers
        _service_verbs_overlap(h.verb, :GET) && push!(occupied_calls_get, h.path)
    end
    occupied_public_get = Set{String}()
    for r in slice.public
        _service_http_verb(r.verb::Symbol) === :GET || continue
        union!(occupied_public_get, _service_route_paths(r))
    end
    for h in slice.handlers
        _service_verbs_overlap(h.verb, :GET) && push!(occupied_public_get, h.path)
    end
    dispatch_call = _ServiceDispatchCall(service)
    for prefix in slice.mounts
        mkey = (:GET, _service_mount_metric_path(prefix))
        _service_register_mount!(service.calls, prefix, _ServiceMountCall(service, prefix, mkey);
            occupied_get_paths=occupied_calls_get)
        _service_register_mount!(service.public, prefix, dispatch_call;
            occupied_get_paths=occupied_public_get)
    end
    for route in slice.local_routes
        key = _service_route_key(route)
        _service_register_route!(service.calls, route, _ServiceLocalCall(service, key))
    end
    for route in slice.forward_routes
        key = _service_route_key(route)
        _service_register_route!(service.calls, route,
            _ServiceForwardCall(service, slice.forwards[key], key))
    end
    _service_register!(service.public, slice.public, dispatch_call)
    # A mutation's poller polls by GETs of its own path that carry
    # `__htmxo_verb`; the local router resumes them (the registrar's
    # resume-only GET, or the GET route at that path).
    local_keys = Set(_service_route_key(r) for r in slice.local_routes)
    for route in slice.public
        _service_http_verb(route.verb::Symbol) === :GET && continue
        key = _service_route_key(route)
        key in local_keys || continue
        for path in _service_route_paths(route)
            HTTP.register!(service.resumes, "GET", path, _ServiceLocalCall(service, key))
        end
    end
    for h in slice.handlers
        key = (h.verb, h.path)
        HTTP.register!(service.calls, string(h.verb), h.path, _ServiceRawCall(service, raw_impls[key], key))
        HTTP.register!(service.public, string(h.verb), h.path, dispatch_call)
    end
    for caller in plan.slices
        allowed = NamedTuple[]
        for r in slice.local_routes
            get(caller.forwards, _service_route_key(r), nothing) == slice.name && push!(allowed, r)
        end
        isempty(allowed) && continue
        router = _service_empty_router(service)
        _service_register!(router, allowed, dispatch_call)
        service.incoming[caller.name] = router
    end
    warn_unclaimed && _service_warn_unclaimed(plan, slice.name)
    service
end

ServiceRuntime(plan::ServicePlan, name, @nospecialize(app); kwargs...) =
    ServiceRuntime(nothing, plan, name, app; kwargs...)

function _service_set_mount!(service::ServiceRuntime, prefix::String, mount_router::HTTP.Router)
    slice = _service_slice(service.plan, service.name)
    prefix in slice.mounts || throw(ArgumentError(
        "service $(service.name) did not declare mount $(repr(prefix)); add mounts=[$(repr(prefix))] to its ServiceSlice or service_manifest"))
    lock(service.lock) do
        service.mounts[prefix] = mount_router
    end
    nothing
end

function staticfiles(service::ServiceRuntime, folder::AbstractString,
        mountdir::AbstractString="static"; headers::Vector=[], loadfile=nothing,
        private::Bool=false)
    prefix = _service_mount_prefix(mountdir)
    mount_router = HTTP.Router()
    _mount_files(folder, mountdir; bundle=false, private, kind=:static,
            target_router=mount_router) do path
        body = _load_file(path, loadfile)
        _ -> _file_response(path, body, headers)
    end
    _service_set_mount!(service, prefix, mount_router)
end

function dynamicfiles(service::ServiceRuntime, folder::AbstractString,
        mountdir::AbstractString="static"; headers::Vector=[], loadfile=nothing,
        private::Bool=false)
    prefix = _service_mount_prefix(mountdir)
    mount_router = HTTP.Router()
    _mount_files(folder, mountdir; bundle=false, private, kind=:dynamic,
            target_router=mount_router) do path
        _ -> _file_response(path, _load_file(path, loadfile), headers)
    end
    _service_set_mount!(service, prefix, mount_router)
end

function vendorfiles(service::ServiceRuntime, mountdir::AbstractString="vendor";
        headers::Vector=[])
    prefix = _service_mount_prefix(mountdir)
    mount_router = HTTP.Router()
    _mount_vendor_files!(mountdir; headers) do path, handler
        HTTP.register!(mount_router, "GET", path, handler)
    end
    _service_set_mount!(service, prefix, mount_router)
end

"""
    service_owns(runtime::ServiceRuntime, resource) -> Bool

Whether the service this runtime runs owns `resource`:
`service_owns(runtime.plan, runtime.name, resource)`. Code that runs outside any
request, such as a data-layer write or a loop, asks
`service_owns(default_service_runtime(), resource)` (see
[`default_service_runtime`](@ref)).
"""
service_owns(service::ServiceRuntime, resource) = service_owns(service.plan, service.name, resource)
service_owns(::Nothing, resource) = throw(ArgumentError(
    "no service runtime to ask about $(repr(resource)): set this process's runtime with default_service_runtime!(runtime) first"))

mutable struct _ServiceDefaultRuntime
    @atomic runtime::Union{Nothing,ServiceRuntime}
end
const _SERVICE_DEFAULT_RUNTIME = _ServiceDefaultRuntime(nothing)

"""
    default_service_runtime() -> Union{ServiceRuntime,Nothing}

The [`ServiceRuntime`](@ref) of this process, for code that runs outside any
request and has no runtime passed to it: data-layer writes, background loops
and event publication. A process that runs one service sets it once at startup
with [`default_service_runtime!`](@ref); then
`service_owns(default_service_runtime(), resource)` answers whether this
process owns a resource, without threading the runtime through every call site.
Returns `nothing` until it is set, for example while an application runs
unsplit; `service_owns(nothing, resource)` is an error, so a process that must
be split fails visibly when no runtime was set.
"""
default_service_runtime() = @atomic _SERVICE_DEFAULT_RUNTIME.runtime

"""
    default_service_runtime!(runtime) -> runtime

Set this process's [`default_service_runtime`](@ref), replacing any earlier
one; `default_service_runtime!(nothing)` clears it. Nothing else changes: the
runtime is neither started nor served, and its tasks start only with
[`start_service_tasks!`](@ref). Several runtimes in one process, as in tests,
each remain usable directly.
"""
function default_service_runtime!(service::Union{Nothing,ServiceRuntime})
    @atomic _SERVICE_DEFAULT_RUNTIME.runtime = service
    service
end

_service_empty_router(service::ServiceRuntime) =
    HTTP.Router(_ServiceNotFound(service), _ServiceMethodNotAllowed(service))

_service_header(name) = startswith(lowercase(String(name)), "x-htmxo-service-")
const _SERVICE_HOP_HEADERS = Set(["connection", "keep-alive", "proxy-authenticate",
    "proxy-authorization", "te", "trailer", "transfer-encoding", "upgrade", "host", "content-length"])

function _service_headers(req)
    hop = union(_SERVICE_HOP_HEADERS,
        Set(lowercase(strip(s)) for s in split(HTTP.header(req, "Connection", ""), ',')))
    Pair{String,String}[String(k) => String(v) for (k,v) in req.headers
                       if !(lowercase(k) in hop) && !_service_header(k)]
end

# The peer-target state machine, shared by a `ServiceRuntime`'s peers and a
# `ServiceFront`'s targets: both keep `lock`, `peers`, `endpoints` and
# `accepting`. A call leases the current target; a switch replaces it and keeps
# a superseded target draining while it holds leases.
function _service_acquire_peer(service, peer::Symbol)
    override = _SERVICE_PEER_OVERRIDE[]
    if override !== nothing && override.service === service && override.peer === peer
        return override.target, false, override.timeout
    end
    lock(service.lock) do
        state = get(service.peers, peer, nothing)
        state === nothing && return nothing, false, nothing
        target = state.current
        target.active += 1
        return target, true, nothing
    end
end

function _service_release_peer!(service, peer::Symbol, target::_ServicePeerTarget)
    lock(service.lock) do
        target.active -= 1
        state = get(service.peers, peer, nothing)
        if state !== nothing && target.active == 0 && state.current !== target
            filter!(t -> t !== target, state.draining)
        end
    end
end

# The deployment credentials an authenticated call to `peer` carries: a
# runtime calls as itself; a front reads a service's observations as that
# service, a caller name its plan knows.
_service_credentials(service::ServiceRuntime, peer) =
    (service.token, service.contract, string(service.name))
_service_identity_headers(service::ServiceRuntime) = service.identity_headers

# A failure of the connection to a peer. HTTP.jl raises its own errors, but
# passes a reset (RST) on a plain connection through as a `SystemError`.
# HTTP.jl 2 names its error type `HTTP.HTTPError` and deprecates the 1.x name.
const _SERVICE_HTTP_ERROR = isdefined(HTTP, :HTTPError) ? HTTP.HTTPError : HTTP.Exceptions.HTTPError
_service_transport_error(err) = err isa _SERVICE_HTTP_ERROR ||
    err isa SystemError || err isa Base.IOError || err isa EOFError

function _service_forward_origin(service, peer, origin, expected_generation, req;
        request_timeout=service.request_timeout, generation_out::Union{Nothing,Base.RefValue{String}}=nothing)
    haskey(req.context, :htmxo_static_export) && throw(ArgumentError(
        "StaticExport dispatch cannot cross a service boundary"))
    headers = _service_headers(req)
    token, contract, caller = _service_credentials(service, peer)
    append!(headers, ["X-HTMXO-Service-Token" => token,
        "X-HTMXO-Service-Contract" => contract,
        "X-HTMXO-Service-Caller" => caller,
        "X-HTMXO-Service-Audience" => string(export_audience(req))])
    lang = get(req.context, :htmxo_lang, nothing)
    lang === nothing || push!(headers, "X-HTMXO-Service-Lang" => lang)
    _request_report(req) && push!(headers, "X-HTMXO-Service-Report" => "true")
    timeout = pkgversion(HTTP) >= v"2" ? (; request_timeout) :
              (; readtimeout=ceil(Int, request_timeout))
    hook = _SERVICE_BEFORE_FORWARD_IO[]
    hook === nothing || hook(peer, origin, expected_generation)
    try
        response = HTTP.request(req.method, origin * req.target,
            headers, req.body; status_exception=false, retry=false, redirect=false,
            connect_timeout=min(10, ceil(Int, request_timeout)), decompress=false, cookies=false, timeout...)
        got_generation = HTTP.header(response, "X-HTMXO-Service-Generation", "")
        generation_out === nothing || (generation_out[] = got_generation)
        if expected_generation !== nothing && got_generation != expected_generation
            scope = _SERVICE_SCOPE[]
            scope === nothing || (scope.transport[] = true)
            return HTTP.Response(502, ["Content-Type" => "text/plain; charset=utf-8"],
                "Service $peer generation mismatch; the operation outcome may be unknown.\n")
        end
        HTTP.Response(response.status, _service_headers(response), response.body)
    catch err
        _service_transport_error(err) || rethrow()
        scope = _SERVICE_SCOPE[]
        scope === nothing || (scope.transport[] = true)
        # No automatic retry: after a lost response a mutation may have committed.
        HTTP.Response(502, ["Content-Type" => "text/plain; charset=utf-8"],
            "Service $peer is unavailable; the operation outcome may be unknown.\n")
    end
end

function _service_forward(service, peer, req; request_timeout=service.request_timeout)
    haskey(req.context, :htmxo_static_export) && throw(ArgumentError(
        "StaticExport dispatch cannot cross a service boundary"))
    target, leased, override_timeout = _service_acquire_peer(service, peer)
    if target === nothing
        scope = _SERVICE_SCOPE[]
        scope === nothing || (scope.transport[] = true)
        return HTTP.Response(502, ["Content-Type" => "text/plain; charset=utf-8"],
            "Service $peer is unconfigured; the operation outcome may be unknown.\n")
    end
    # `dispatch(...; peer_timeout)` replaces the runtime's limit for this call; a
    # candidate check keeps its own as the upper bound.
    asked = get(req.context, :htmxo_peer_timeout, nothing)
    effective_timeout = override_timeout === nothing ? something(asked, request_timeout) :
        asked === nothing ? override_timeout : min(asked, override_timeout)
    try
        _service_forward_origin(service, peer, target.origin, target.generation, req;
            request_timeout=effective_timeout)
    finally
        leased && _service_release_peer!(service, peer, target)
    end
end

function _service_run(service, router, req; key=nothing, blocking_guard::Bool=true,
        app_policy::Bool=false)
    if key !== nothing && service.metrics !== nothing && !_SERVICE_PROBE[]
        return _service_measure(service, key, req) do
            _service_apply(service, router, req; blocking_guard, app_policy)
        end
    end
    ScopedValues.with(_SERVICE_SCOPE => (; service, request=req, transport=Ref(false))) do
        _service_apply(service, router, req; blocking_guard, app_policy)
    end
end

# `app_policy`: the request runs under the root's registered policy, the
# runtime's `operation_policy` (`_service_app_policy`). Otherwise it blocks.
function _service_apply(service, router, req; blocking_guard::Bool=true,
        app_policy::Bool=false)
    if !app_policy
        requested = get(req.context, :htmxo_operation_policy, nothing)
        requested === nothing || _blocking_policy(requested) || throw(ArgumentError(
            "dispatch within service slices is blocking; its caller buffers the answer, so a polling policy cannot be requested"))
        req.context[:htmxo_operation_policy] = OperationPolicy(:blocking)
    end
    isempty(HTTP.header(req, "X-Request-ID", "")) &&
        HTTP.setheader(req, "X-Request-ID" => Random.randstring(24))
    app = blocking_guard && !app_policy ? _ServiceBlockingRouter(router) : router
    for middleware in reverse(service.middleware)
        app = middleware(app)
    end
    app(req)
end

function _service_authenticate!(service, req; observations=false)
    HTTP.header(req, "X-HTMXO-Service-Token", "") == service.token || return HTTP.Response(403)
    HTTP.header(req, "X-HTMXO-Service-Contract", "") == service.contract ||
        return HTTP.Response(409, "Service contract mismatch.\n")
    # Do not intern arbitrary unauthenticated request data as Symbols.
    caller_name = HTTP.header(req, "X-HTMXO-Service-Caller", "")
    index = findfirst(s -> string(s.name) == caller_name, service.plan.slices)
    index === nothing && return HTTP.Response(403)
    caller = service.plan.slices[index].name
    (observations || haskey(service.incoming, caller)) || return HTTP.Response(403)
    audience = HTTP.header(req, "X-HTMXO-Service-Audience", "")
    audience in ("public", "private") || return HTTP.Response(400)
    req.context[:htmxo_audience] = Symbol(audience)
    lang = HTTP.header(req, "X-HTMXO-Service-Lang", "")
    isempty(lang) || (req.context[:htmxo_lang] = _check_lang(lang, "service request"))
    report = HTTP.header(req, "X-HTMXO-Service-Report", "")
    report in ("", "true") || return HTTP.Response(400)
    report == "true" && (req.context[:htmxo_report] = true)
    for name in [first(h) for h in req.headers if _service_header(first(h))]
        HTTP.removeheader(req, String(name))
    end
    caller
end

_service_text_response(status, text) =
    HTTP.Response(status, ["Content-Type" => "text/plain; charset=utf-8"], text)

# Stamp detached headers so a retained answer keeps its original metadata.
function _service_stamped(service::ServiceRuntime, answer)
    response = typeof(answer)(map(fieldnames(typeof(answer))) do name
        name === :headers ? copy(answer.headers) : getfield(answer, name)
    end...)
    HTTP.setheader(response, "X-HTMXO-Service-Generation" => service.generation)
    response
end

function (service::ServiceRuntime)(req::HTTP.Request)
    path = HTTP.URI(req.target).path
    if path == _SERVICE_OBSERVATIONS_PATH || path == _SERVICE_MANIFEST_PATH
        caller = _service_authenticate!(service, req; observations=true)
        caller isa HTTP.Response && return caller
        read_state = path == _SERVICE_MANIFEST_PATH ?
            () -> _service_manifest_value(_service_slice(service.plan, service.name).manifest) :
            () -> service_observations(service)
        answer = _service_run(service, request -> request.method == "GET" ?
            _service_json(read_state()) : HTTP.Response(405), req)
        return _service_stamped(service, answer)
    elseif path == _SERVICE_CONTROL_PATH || path == _SERVICE_EVENTS_PATH
        # A peer can post events or manage a process even while it drains.
        caller = _service_authenticate!(service, req; observations=true)
        caller isa HTTP.Response && return caller
        answer = _service_run(service, request -> begin
            request.method == "POST" || return HTTP.Response(405)
            path == _SERVICE_EVENTS_PATH ? _service_receive_events(service, request, caller) :
                _service_control(service, request)
        end, req)
        return _service_stamped(service, answer)
    elseif haskey(service.monitors, path)
        if any(h -> _service_header(first(h)), req.headers)
            caller = _service_authenticate!(service, req; observations=true)
            caller isa HTTP.Response && return caller
        end
        return _service_run(service, request -> request.method == "GET" ?
            service.monitors[path](request) : HTTP.Response(405), req)
    end
    admitted = lock(service.lock) do
        service.accepting || return false
        service.active += 1
        true
    end
    admitted || return HTTP.Response(503,
        ["Retry-After" => "1", "X-HTMXO-Service-Generation" => service.generation],
        "Service is draining.\n")
    try
        # A stream route stamps its own head and registers its session here.
        req.context[:htmxo_streams] = service
        router = service.public
        if any(h -> _service_header(first(h)), req.headers)
            caller = _service_authenticate!(service, req)
            caller isa HTTP.Response && return caller
            router = service.incoming[caller]
        else
            # A browser's request, not a peer's (`_service_app_policy`).
            req.context[:htmxo_service_public] = service
        end
        answer = router === service.public ? _service_public_answer(service, req) : router(req)
        # A route or middleware may keep its response for later requests.
        # Stamp this request's provenance on detached headers, as the trace
        # and compression middleware do, without rewriting that shared answer.
        # Preserve the complete response, including the metadata added in
        # HTTP 2.x, while sharing bodies (which may be streams) unchanged.
        response = _service_stamped(service, answer)
        HTTP.setheader(response, "X-Request-ID" => HTTP.header(req, "X-Request-ID"))
        response
    finally
        lock(service.lock) do
            service.active -= 1
        end
    end
end

# A GET that resumes one of the slice's own mutations goes to the local router
# at that exact path, as the one-process registrar's resume-only GET would;
# every other request, a plain GET of a mutation path included, is routed as
# before.
function _service_public_answer(service::ServiceRuntime, req::HTTP.Request)
    if req.method == "GET" && haskey(queryparams(req), "__htmxo_verb")
        answer = service.resumes(req)
        answer isa _NoGetRoute || return answer
    end
    service.public(req)
end

# The provenance a stream route stamps on the head it writes itself.
function _stream_head_headers(service::ServiceRuntime, req::HTTP.Request)
    headers = ["X-HTMXO-Service-Generation" => service.generation]
    id = HTTP.header(req, "X-Request-ID", "")
    isempty(id) || push!(headers, "X-Request-ID" => String(id))
    headers
end

# A session that opens after `drain_service!` ended the open ones is ended at
# once: it was admitted before draining began, so it gets no grace of its own.
function _stream_session_open!(service::ServiceRuntime, end_early)
    id, ending = lock(service.lock) do
        id = (service.next_stream += 1)
        service.streams[id] = end_early
        id, service.ending_streams
    end
    ending && _service_end_stream(end_early)
    id
end

_stream_session_close!(service::ServiceRuntime, id::Int) =
    lock(() -> (delete!(service.streams, id); nothing), service.lock)

# Ending a WebSocket waits up to five seconds for the client's close frame, so
# each stream ends on its own task.
_service_end_stream(end_early) = errormonitor(@async try
    end_early()
catch err
    @debug "Ending a draining service stream failed" exception=(err, catch_backtrace())
end)

_check_peer_timeout(::Nothing) = nothing
_check_peer_timeout(t) = t isa Real && !(t isa Bool) && isfinite(t) && t > 0 ? Float64(t) :
    throw(ArgumentError("dispatch: peer_timeout must be a finite, positive number of seconds; got $(repr(t))"))

function _service_dispatch(req)
    scope = _SERVICE_SCOPE[]
    scope === nothing && return ROUTER(req)
    service = scope.service
    if !haskey(req.context, :htmxo_lang)
        lang = get(scope.request.context, :htmxo_lang, nothing)
        lang === nothing || (req.context[:htmxo_lang] = lang)
    end
    for name in service.identity_headers
        isempty(HTTP.header(req, name, "")) || continue
        value = HTTP.header(scope.request, name, "")
        isempty(value) || HTTP.setheader(req, name => value)
    end
    service.calls(req)
end

_service_json(value) = HTTP.Response(200,
    ["Content-Type" => "application/json", "Cache-Control" => "no-store"], _schema_json(value))

function _service_sum_counts(records)
    counts = _ServiceCounts()
    for record in records
        for name in (:requests, :completed, :failures, :client_errors, :server_errors,
                     :exceptions, :transport_errors)
            setfield!(counts, name, getfield(counts, name) + getproperty(record, name))
        end
        counts.total_seconds += record.latency.total_seconds
        counts.max_seconds = max(counts.max_seconds, something(record.latency.max_seconds, 0.0))
    end
    _service_counts(counts)
end

function _service_snapshot(service)
    slice = _service_slice(service.plan, service.name)
    lock(service.lock) do
        operations = NamedTuple[]
        if service.metrics !== nothing
            second = _service_second()
            for key in sort!(collect(keys(service.metrics)))
                destination = get(slice.forwards, key, nothing)
                push!(operations, merge((; verb=key[1], path=key[2],
                    role=destination === nothing ? :local : :forward, destination),
                    _service_metric_snapshot(service.metrics[key], second)))
            end
        end
        grouped = Dict{Symbol,Vector{NamedTuple}}()
        for operation in operations
            operation.destination === nothing && continue
            push!(get!(Vector{NamedTuple}, grouped, operation.destination), operation)
        end
        forwards = [begin
            records = grouped[peer]
            times = [r.last_activity for r in records if r.last_activity !== nothing]
            state = get(service.peers, peer, nothing)
            (; destination=peer, active=sum(r.active for r in records),
                last_activity=isempty(times) ? nothing : maximum(times),
                lifetime=_service_sum_counts(r.lifetime for r in records),
                recent=_service_sum_counts(r.recent for r in records),
                peer_generation=state === nothing ? nothing : state.current.generation,
                draining_active=state === nothing ? 0 : sum(t.active for t in state.draining; init=0),
                draining_generations=state === nothing ? 0 : length(state.draining))
        end for peer in sort!(collect(keys(grouped)))]
        (; generation=service.generation, started_at=service.started_at,
            accepting=service.accepting, active=service.active,
            streams=length(service.streams),
            metrics=service.metrics !== nothing, window_seconds=60,
            manifest=slice.manifest.contract, tasks=_service_task_records(service),
            events=_service_event_records(service), operations, forwards)
    end
end

_service_number(x) = x isa Real && !(x isa Bool) && isfinite(x) && x >= 0
_service_optional_number(x) = x === nothing || _service_number(x)
function _service_valid_counts(counts)
    counts isa AbstractDict || return false
    all(k -> get(counts, k, nothing) isa Integer && !(counts[k] isa Bool) && counts[k] >= 0,
        ("requests", "completed", "failures", "client_errors", "server_errors", "exceptions", "transport_errors")) || return false
    latency = get(counts, "latency", nothing)
    latency isa AbstractDict && _service_number(get(latency, "total_seconds", nothing)) &&
        all(k -> haskey(latency, k) && _service_optional_number(latency[k]), ("mean_seconds", "max_seconds"))
end
function _service_valid_metric(metric)
    metric isa AbstractDict && get(metric, "active", nothing) isa Integer && metric["active"] >= 0 &&
        haskey(metric, "last_activity") && _service_optional_number(metric["last_activity"]) &&
        all(k -> _service_valid_counts(get(metric, k, nothing)), ("lifetime", "recent"))
end
function _service_valid_snapshot(snapshot)
    snapshot isa AbstractDict || return false
    get(snapshot, "generation", nothing) isa AbstractString &&
        _service_number(get(snapshot, "started_at", nothing)) &&
        get(snapshot, "accepting", nothing) isa Bool && get(snapshot, "metrics", nothing) isa Bool &&
        get(snapshot, "active", nothing) isa Integer && snapshot["active"] >= 0 &&
        (!haskey(snapshot, "streams") || (snapshot["streams"] isa Integer &&
            !(snapshot["streams"] isa Bool) && snapshot["streams"] >= 0)) &&
        get(snapshot, "window_seconds", nothing) == 60 &&
        (!haskey(snapshot, "manifest") || snapshot["manifest"] isa AbstractString) &&
        (!haskey(snapshot, "tasks") || (snapshot["tasks"] isa AbstractVector &&
            all(_service_valid_task, snapshot["tasks"]))) &&
        (!haskey(snapshot, "events") || (snapshot["events"] isa AbstractVector &&
            all(_service_valid_event, snapshot["events"]))) || return false
    operations, forwards = get(snapshot, "operations", nothing), get(snapshot, "forwards", nothing)
    operations isa AbstractVector && forwards isa AbstractVector || return false
    all(op -> _service_valid_metric(op) && get(op, "verb", nothing) isa AbstractString &&
        get(op, "path", nothing) isa AbstractString && get(op, "role", nothing) in ("local", "forward") &&
        (get(op, "destination", nothing) === nothing || op["destination"] isa AbstractString), operations) &&
        all(f -> _service_valid_metric(f) && get(f, "destination", nothing) isa AbstractString &&
            (!haskey(f, "peer_generation") || f["peer_generation"] === nothing || f["peer_generation"] isa AbstractString) &&
            (!haskey(f, "draining_active") || (f["draining_active"] isa Integer && !(f["draining_active"] isa Bool) && f["draining_active"] >= 0)) &&
            (!haskey(f, "draining_generations") || (f["draining_generations"] isa Integer && !(f["draining_generations"] isa Bool) && f["draining_generations"] >= 0)), forwards)
end

function _service_observe_origin(service, peer::Symbol, origin::AbstractString;
        headers=[], timeout::Real=2)
    origin = String(origin)
    name = string(peer)
    envelope(status, snapshot=nothing; http_status=nothing, elapsed_seconds=0.0) =
        (; schema="htmxobjects.service-observations/v1", service=name, status,
            checked_at=time(), elapsed_seconds, http_status, snapshot)
    req = HTTP.Request("GET", _SERVICE_OBSERVATIONS_PATH, [String(k) => String(v) for (k, v) in headers])
    scope = _SERVICE_SCOPE[]
    if scope !== nothing
        for header in _service_identity_headers(service)
            isempty(HTTP.header(req, header, "")) || continue
            value = HTTP.header(scope.request, header, "")
            isempty(value) || HTTP.setheader(req, header => value)
        end
        req.context[:htmxo_audience] = export_audience(scope.request)
        lang = get(scope.request.context, :htmxo_lang, nothing)
        lang === nothing || (req.context[:htmxo_lang] = lang)
    end
    started = time_ns()
    got_generation = Ref("")
    # Observation transport failures must not contaminate an enclosing business call.
    response = ScopedValues.with(_SERVICE_SCOPE => (; service, request=req, transport=Ref(false))) do
        _service_forward_origin(service, peer, origin, nothing, req;
            request_timeout=Float64(timeout), generation_out=got_generation)
    end
    elapsed = (time_ns() - started) / 1.0e9
    if response.status != 200
        status = response.status in (401, 403) ? :denied :
            response.status == 409 ? :incompatible : :unavailable
        return envelope(status; http_status=response.status, elapsed_seconds=elapsed)
    end
    data = try
        JSON.parse(String(response.body))
    catch err
        err isa ArgumentError || rethrow()
        return envelope(:invalid; http_status=200, elapsed_seconds=elapsed)
    end
    if !(data isa AbstractDict) || get(data, "schema", nothing) != "htmxobjects.service-observations/v1" ||
            get(data, "service", nothing) != name || get(data, "status", nothing) != "ok" ||
            !_service_valid_snapshot(get(data, "snapshot", nothing))
        return envelope(:invalid; http_status=200, elapsed_seconds=elapsed)
    end
    snapshot = data["snapshot"]
    if !isempty(got_generation[]) && got_generation[] != snapshot["generation"]
        return envelope(:invalid; http_status=200, elapsed_seconds=elapsed)
    end
    envelope(:ok, snapshot; http_status=200, elapsed_seconds=elapsed)
end

"""
    service_observations(runtime; peer=runtime.name, headers=[], timeout=2)

Read `htmxobjects.service-observations/v1` without executing application work.
The local read is a consistent locked snapshot. A different `peer` performs one
authenticated, non-retried HTTP read using `endpoints` and the deployment
token/contract; runtime middleware still applies. Pass identity `headers` when
calling outside a request; within a request the configured identity headers,
audience and language are inherited. Timeout has the transport's HTTP 1/2 rules.

The result has `service`, `status`, `checked_at` (Unix seconds), `elapsed_seconds`,
`http_status` and `snapshot`. Status is `:ok`, `:unconfigured`, `:unavailable`,
`:denied`, `:incompatible` or `:invalid`; failed reads have no snapshot and are
never interpreted as zero traffic. Successful remote snapshots are plain JSON
records (string keys); local snapshots are named tuples. Both share the schema.

Snapshots contain the process `generation`, `started_at`, `accepting`, `active`,
`streams` (open `@ws` sessions and `@sse` streams, which also count as active;
absent from older peers), `metrics`, `manifest` (the contract hash of the
service's [`service_manifest`](@ref); absent from older peers), per-route
`operations`, per-destination `forwards` and `tasks`: each declared background
task's `name`, `resource` (`nothing` for a local task), `state` (`declared`,
`running`, `stopping`, `stopped`, `finished` or `failed`), `started_at`,
`ended_at`, `starts` and `error` (absent from older peers; see
[`start_service_tasks!`](@ref)), and `events`: one record per event channel
this runtime published to or delivered on (see [`publish_event!`](@ref)), with
its `channel`, `owner`, the counts `published`, `delivered`, `received` (from
other services), `forwarded` (to a peer, answered), `coalesced`, `dropped`,
`gaps` (possible interruptions), `subscriber_errors` and `pending`, this
runtime's `subscribers` and `feeds`, the `latency` from queueing to the peer's
answer (`mean_seconds`, `max_seconds`) and the `last_error` (absent from older
peers). A stream route's latency is the
length of its sessions, and a finished `@ws` session counts as status 101. Each metric
contains `lifetime` and `recent` counts: requests begun, completed, failures
(HTTP >=400 or thrown exceptions), client/server/exception/transport categories,
and total/mean/maximum latency in seconds. Operations also retain active calls,
last activity (Unix seconds) and last duration. The recent window comprises the
current monotonic-clock second and preceding 59 seconds; starts and completions
belong to their respective seconds. Storage never grows with request count or
URL parameters. Counts reset with the runtime's generation. Inspection does not
count itself, and lack of traffic says nothing about peer health.
"""
function service_observations(service::ServiceRuntime; peer=service.name, headers=[], timeout::Real=2)
    isfinite(timeout) && timeout > 0 || throw(ArgumentError("timeout must be finite and positive"))
    peer = _service_peer_name(service, peer; allow_self=true)
    name = string(peer)
    if peer === service.name
        return (; schema="htmxobjects.service-observations/v1", service=name, status=:ok,
            checked_at=time(), elapsed_seconds=0.0, http_status=200, snapshot=_service_snapshot(service))
    end
    origin = lock(service.lock) do
        state = get(service.peers, peer, nothing)
        state === nothing ? nothing : state.current.origin
    end
    origin === nothing && return (; schema="htmxobjects.service-observations/v1", service=name,
        status=:unconfigured, checked_at=time(), elapsed_seconds=0.0, http_status=nothing, snapshot=nothing)
    _service_observe_origin(service, peer, origin; headers, timeout)
end

function (candidate::_ServicePeerCandidate{ServiceRuntime})(req::HTTP.Request; timeout::Real=candidate.timeout)
    isfinite(timeout) && timeout > 0 || throw(ArgumentError("timeout must be finite and positive"))
    headers = Pair{String,String}[String(k) => String(v) for (k, v) in req.headers]
    req_copy = HTTP.Request(req.method, req.target, headers, req.body)
    for (k, v) in req.context
        req_copy.context[k] = v
    end
    for (k, v) in candidate.headers
        isempty(HTTP.header(req_copy, k, "")) && HTTP.setheader(req_copy, k => v)
    end
    scope = _SERVICE_SCOPE[]
    if scope !== nothing
        for header in candidate.service.identity_headers
            isempty(HTTP.header(req_copy, header, "")) || continue
            value = HTTP.header(scope.request, header, "")
            isempty(value) || HTTP.setheader(req_copy, header => value)
        end
        if !haskey(req_copy.context, :htmxo_audience)
            req_copy.context[:htmxo_audience] = export_audience(scope.request)
        end
        if !haskey(req_copy.context, :htmxo_lang)
            lang = get(scope.request.context, :htmxo_lang, nothing)
            lang === nothing || (req_copy.context[:htmxo_lang] = lang)
        end
    end
    target = _ServicePeerTarget(0, candidate.origin, candidate.generation, 0)
    ScopedValues.with(
        _SERVICE_PEER_OVERRIDE => (; service=candidate.service, peer=candidate.peer,
                                     target, timeout=Float64(timeout)),
        _SERVICE_PROBE => true) do
        candidate.service.calls(req_copy)
    end
end

function (candidate::_ServicePeerCandidate)(method::Union{AbstractString,Symbol},
        target::AbstractString; headers=[], body=UInt8[], timeout::Real=candidate.timeout)
    req = HTTP.Request(uppercase(string(method)), String(target),
        Pair{String,String}[String(k) => String(v) for (k, v) in headers], body)
    candidate(req; timeout)
end

# A locked, read-only snapshot of `peer`'s current target and its superseded
# targets that still hold leases; `service_peer` and `front_target` return it.
function _peer_snapshot(owner, peer::Symbol)
    lock(owner.lock) do
        state = get(owner.peers, peer, nothing)
        state === nothing && return (; peer, configured=false, id=nothing, origin=nothing,
            generation=nothing, active=0, draining=NamedTuple[])
        (; peer, configured=true, id=state.current.id, origin=state.current.origin,
            generation=state.current.generation, active=state.current.active,
            draining=[_service_target_snapshot(t) for t in state.draining if t.active > 0])
    end
end

# The switch `switch_service_peer!` and `switch_front_target!` share: the same
# candidate checks, refusal set, generation pinning and commit, on the owner's
# `lock`, `peers`, `endpoints` and `accepting`.
function _switch_peer!(owner, peer::Symbol, origin; expected_generation=nothing,
        expected_origin=nothing, candidate_generation=nothing, ready=nothing, headers=[],
        timeout::Real, drain_timeout::Union{Nothing,Real}=nothing, prepare=nothing)
    origin = _service_origin(peer, origin)
    isfinite(timeout) && timeout > 0 || throw(ArgumentError("timeout must be finite and positive"))
    drain_timeout === nothing || (isfinite(drain_timeout) && drain_timeout >= 0) ||
        throw(ArgumentError("drain_timeout must be finite and nonnegative"))
    expected_origin === nothing || (expected_origin = _service_origin(peer, expected_origin))
    expected_generation === nothing || (expected_generation = String(expected_generation))
    candidate_generation === nothing || (candidate_generation = String(candidate_generation))
    header_pairs = Pair{String,String}[String(k) => String(v) for (k, v) in headers]
    any(h -> _service_header(first(h)), header_pairs) &&
        throw(ArgumentError("headers must not contain reserved service headers"))

    refusal(status, observation=nothing) = lock(owner.lock) do
        state = get(owner.peers, peer, nothing)
        snap = state === nothing ? nothing : _service_target_snapshot(state.current)
        (; switched=false, status, peer, previous=snap, current=snap, observation, drained=nothing)
    end

    # Fast pre-check before network I/O; re-checked atomically at commit.
    precheck = lock(owner.lock) do
        owner.accepting || return :caller_draining
        state = get(owner.peers, peer, nothing)
        if expected_generation !== nothing &&
                (state === nothing || state.current.generation != expected_generation)
            return :conflict
        end
        if expected_origin !== nothing &&
                (state === nothing || state.current.origin != expected_origin)
            return :conflict
        end
        nothing
    end
    precheck === nothing || return refusal(precheck)

    observation = _service_observe_origin(owner, peer, origin; headers=header_pairs, timeout)
    observation.status === :ok || return refusal(observation.status, observation)
    snapshot = observation.snapshot
    snapshot["accepting"] === true || return refusal(:draining, observation)
    observed_generation = String(snapshot["generation"])
    if candidate_generation !== nothing && observed_generation != candidate_generation
        return refusal(:generation_mismatch, observation)
    end

    if ready !== nothing
        candidate = _ServicePeerCandidate(owner, peer, origin, observed_generation,
            observation, header_pairs, Float64(timeout))
        ok = ready(candidate)
        ok isa Bool || throw(ArgumentError("ready callback must return a Bool, got $(typeof(ok))"))
        ok || return refusal(:not_ready, observation)
    end
    # What the owner changes with its target: a function run in the step that
    # switches, or the status that refuses it.
    change = prepare === nothing ? nothing : prepare(origin, header_pairs, snapshot)
    change isa Symbol && return refusal(change, observation)

    committed = lock(owner.lock) do
        owner.accepting || return (:caller_draining, nothing, nothing)
        state = get(owner.peers, peer, nothing)
        if expected_generation !== nothing &&
                (state === nothing || state.current.generation != expected_generation)
            return (:conflict, nothing, nothing)
        end
        if expected_origin !== nothing &&
                (state === nothing || state.current.origin != expected_origin)
            return (:conflict, nothing, nothing)
        end
        change === nothing || change() || return (:conflict, nothing, nothing)
        if state === nothing
            new_target = _ServicePeerTarget(1, origin, observed_generation, 0)
            owner.peers[peer] = _ServicePeerState(new_target, _ServicePeerTarget[], 2)
            previous = nothing
        else
            old = state.current
            old.active > 0 && push!(state.draining, old)
            new_target = _ServicePeerTarget(state.next_id, origin, observed_generation, 0)
            state.next_id += 1
            state.current = new_target
            previous = _service_target_snapshot(old)
        end
        owner.endpoints[peer] = origin
        owner isa ServiceRuntime && _service_events_switched!(owner, peer)
        (:ok, previous, _service_target_snapshot(new_target))
    end
    status, previous, current = committed
    status === :ok || return refusal(status, observation)
    drained = drain_timeout === nothing ? nothing :
        (previous === nothing ? true : _drain_peer!(owner, peer; generation=previous, timeout=drain_timeout))
    (; switched=true, status=:ok, peer, previous, current, observation, drained)
end

# The wait `drain_service_peer!` and `drain_front_target!` share.
function _drain_peer!(owner, peer::Symbol; generation=nothing, timeout::Real=30)
    isfinite(timeout) && timeout >= 0 || throw(ArgumentError("timeout must be finite and nonnegative"))
    mode, match_val = if generation === nothing
        (:all, nothing)
    elseif generation isa AbstractString
        (:generation, String(generation))
    elseif generation isa NamedTuple && haskey(generation, :id)
        (:id, Int(generation.id))
    else
        throw(ArgumentError("generation must be nothing, a generation string, or a previous peer record with :id"))
    end
    drained() = lock(owner.lock) do
        state = get(owner.peers, peer, nothing)
        state === nothing && return true
        if mode === :all
            all(t -> t.active == 0, state.draining)
        elseif mode === :generation
            all(t -> t.generation != match_val || t.active == 0, state.draining)
        else
            all(t -> t.id != match_val || t.active == 0, state.draining)
        end
    end
    timedwait(drained, timeout; pollint=0.005) === :ok
end

"""
    service_peer(service::ServiceRuntime, peer)

Return a locked, read-only snapshot of the active target and any still-draining
superseded targets for `peer` on `service`.

The returned named tuple has `peer`, `configured`, `id`, `origin`, `generation`,
`active` (caller-side leased requests in flight on the current target) and
`draining` (superseded targets that still hold `active > 0`). Retired targets
are removed as soon as their last leased call finishes, so storage stays bounded
by active in-flight work.
"""
service_peer(service::ServiceRuntime, peer) = _peer_snapshot(service, _service_peer_name(service, peer))

"""
    switch_service_peer!(service::ServiceRuntime, peer, origin;
                         expected_generation=nothing, expected_origin=nothing,
                         candidate_generation=nothing, ready=nothing,
                         headers=[], timeout=service.request_timeout,
                         drain_timeout=nothing)

Validate a candidate process for `peer` at `origin` and atomically switch
`service` to it without resetting caller identity, metrics, retained roots or
other peers.

Before acquiring `service.lock`, this probes `origin` through authenticated
[`service_observations`](@ref) (enforcing token, contract, peer slice name,
valid schema, `accepting == true`, and optional `candidate_generation`) and runs
any application `ready(candidate)` callback. The callback receives a candidate
object carrying `peer`, `origin`, `generation` and `observation`; calling
`candidate(req)` or `candidate(method, target; ...)` exercises routes against
the candidate under runtime middleware and pinned generation verification
without affecting live traffic or live operation metrics. A non-`Bool` return
raises `ArgumentError`; returning `false` refuses the switch with `:not_ready`
and keeps the active peer intact.

On commit, `expected_generation` and `expected_origin` act as compare-and-swap
guards (`:conflict` on mismatch). Switched targets are pinned to the observed
generation so `_service_forward` rejects mismatched replies with 502. Any
superseded target with active caller-side leases moves to the draining set until
those calls finish; pass `drain_timeout` or call [`drain_service_peer!`](@ref)
to wait for them before draining the old worker process.

Returns `(; switched, status, peer, previous, current, observation, drained)`.
A refusal has `switched == false` and keeps the active peer. Its `status` is
one of the following.

- A failed observation read: `:unavailable`, `:denied`, `:incompatible` or
  `:invalid` (see [`service_observations`](@ref)).
- `:draining`: the candidate does not accept requests.
- `:generation_mismatch`: it reports a generation other than
  `candidate_generation`.
- `:not_ready` or `:conflict`, as above.
- `:caller_draining`: `service` itself is draining.

Switching back to the previous origin undoes a switch.
"""
function switch_service_peer!(service::ServiceRuntime, peer, origin;
        expected_generation=nothing, expected_origin=nothing, candidate_generation=nothing,
        ready=nothing, headers=[], timeout::Real=service.request_timeout,
        drain_timeout::Union{Nothing,Real}=nothing)
    _switch_peer!(service, _service_peer_name(service, peer), origin; expected_generation,
        expected_origin, candidate_generation, ready, headers, timeout, drain_timeout)
end

"""
    drain_service_peer!(service::ServiceRuntime, peer; generation=nothing, timeout=30) -> Bool

Wait at most `timeout` seconds for caller-side leased requests on superseded
targets of `peer` to finish, including calls selected before the switch that
have not yet reached the old worker process.

Pass `generation=nothing` to wait for all superseded targets of `peer`, a
generation `String` to wait for superseded targets matching that generation, or
the `previous` record returned by [`switch_service_peer!`](@ref) to wait for
that exact target epoch. Returns `true` only when no matching superseded lease
remains active; never cancels or retries outstanding calls.
"""
drain_service_peer!(service::ServiceRuntime, peer; generation=nothing, timeout::Real=30) =
    _drain_peer!(service, _service_peer_name(service, peer); generation, timeout)

function _service_all_observations(service, timeout)
    records = Vector{Any}(undef, length(service.plan.slices))
    @sync for (i, slice) in enumerate(service.plan.slices)
        @async records[i] = service_observations(service; peer=slice.name, timeout)
    end
    records
end

"""
    mount_service_monitor!(runtime; path="/services", timeout=2)

Mount a Services page plus `path * "/topology"` and `path * "/observations"`
JSON endpoints directly on this runtime, without adding application routes or
changing its plan. All three apply runtime middleware and remain readable while
draining. The page and observations endpoint read all services concurrently,
using explicitly configured peer origins and a bounded timeout per read.
Unconfigured peers stay visible as unconfigured. No polling/background tasks
continue after the request: refresh the page to take another snapshot.

Mount before serving. Paths must be literal absolute paths without a trailing
slash; an existing application/monitor path is refused. Mounting is explicit:
protect it with runtime middleware like other private operational pages.
"""
function mount_service_monitor!(service::ServiceRuntime; path="/services", timeout::Real=2)
    path = String(path)
    startswith(path, "/") && path != "/" && !endswith(path, "/") &&
        !occursin(r"[?#{\s]", path) || throw(ArgumentError("monitor path must be a literal absolute path"))
    isfinite(timeout) && timeout > 0 || throw(ArgumentError("timeout must be finite and positive"))
    paths = [path, path * "/topology", path * "/observations"]
    any(p -> p in _SERVICE_RESERVED_PATHS || haskey(service.monitors, p), paths) &&
        throw(ArgumentError("monitor path is already reserved or mounted"))
    # Match through the normal registrar, so parameterized routes, mounts and
    # raw handlers conflict too.
    probe = HTTP.Router(_ -> false, _ -> true)
    _service_register!(probe, _service_plan_routes(service.plan), _ -> true)
    for prefix in unique!(String[m for s in service.plan.slices for m in s.mounts if m != "/"])
        _service_register_mount!(probe, prefix, _ -> true)
    end
    for (hverb, hpath) in unique!(Tuple{Symbol,String}[(h.verb, h.path) for s in service.plan.slices for h in s.handlers])
        HTTP.register!(probe, string(hverb), hpath, _ -> true)
    end
    any(p -> probe(HTTP.Request("GET", p)), paths) && throw(ArgumentError("monitor path shadows an application route"))
    topology = service_topology(service.plan)
    service.monitors[path * "/topology"] = _ -> _service_json(topology)
    service.monitors[path * "/observations"] = _ -> _service_json(_service_all_observations(service, timeout))
    service.monitors[path] = req -> begin
        observations = _service_all_observations(service, timeout)
        refresh = _request_prefix(req, "") * path
        page = pico_page(service_topology_view(topology; observations, refresh);
            title="Services")
        HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8", "Cache-Control" => "no-store"],
            sprint(show, MIME"text/html"(), page))
    end
    service
end

# The operations a browser's request to `service` started in the background
# (`_service_app_policy`) that are still computing: retained polled operations
# whose finish watcher has not stamped them yet (`_watch_operation_finish!`).
function _service_background_operations(service::ServiceRuntime)
    lock(_operation_poll_lock) do
        count(values(_operation_polls)) do entry
            get(entry.request.context, :htmxo_service_public, nothing) === service &&
                isnan(entry.finished_at[])
        end
    end
end

"""
    drain_service!(service; timeout=30, stream_grace=min(5, timeout)) -> Bool

Refuse new requests, including new `@ws` and `@sse` connections, then wait at
most `timeout` seconds for active requests to finish, and for the operations a
browser's request started in the background (a slow page's deferred load, a
polled fragment or mutation; see `operation_policy` on [`ServiceRuntime`](@ref))
to finish computing. Return `true` only when no work remains. A `false` result
leaves the service draining; outstanding requests and operations retain
ownership until they finish or their process exits. Calling this again
continues waiting. A finished operation whose answer no poll has fetched yet
does not hold the drain: its next poll reaches the replacement, which re-runs
a read and answers a mutation `OperationResultUnavailable`, as after a restart
of an unsplit app.

Open `@ws` sessions and `@sse` streams get `stream_grace` seconds to end on
their own. Then each one still open is ended: a WebSocket gets close code 1001
(Going Away), and an event stream ends without the framework's `close` event,
so a browser's `EventSource` reconnects (through a front, to the service's
replacement). The stream's body sees the end at its next `send` or `isopen`
check; until it returns, its request stays active. Buffered requests and
streamed Markdown answers are never cut.
"""
function drain_service!(service::ServiceRuntime; timeout::Real=30,
        stream_grace::Real=min(5, timeout))
    isfinite(timeout) && timeout >= 0 || throw(ArgumentError("timeout must be finite and nonnegative"))
    isfinite(stream_grace) && 0 <= stream_grace <= timeout ||
        throw(ArgumentError("stream_grace must be between 0 and timeout"))
    started = time()
    lock(service.lock) do
        service.accepting = false
        service.event_timer === nothing || close(service.event_timer)
        service.event_timer = nothing
    end
    idle() = lock(() -> service.active == 0, service.lock) &&
        _service_background_operations(service) == 0
    timedwait(idle, stream_grace; pollint=0.01) === :ok && return true
    ending = lock(service.lock) do
        service.ending_streams = true
        collect(values(service.streams))
    end
    foreach(_service_end_stream, ending)
    timedwait(idle, max(0.0, timeout - (time() - started)); pollint=0.01) === :ok
end

"""
    serve(service::ServiceRuntime; kwargs...)

Listen with this service's isolated router and the normal HTMXObjects HTTP
pipeline. A browser's request to one of the slice's own routes runs under the
runtime's `operation_policy` (see [`ServiceRuntime`](@ref)), so its pollers poll;
automatic page prestart and the process-global operation stream are disabled. The slice's public `@ws` and
`@sse` routes and streamed Markdown answers stream to their client, with the
runtime's middleware, metrics and draining; `check_origin` applies to its
WebSocket handshakes as for [`serve`](@ref). Request bodies, also chunked ones,
reach a route whole. Put application policy in the runtime's `middleware`, so
it applies to internal calls as well.
"""
function serve(service::ServiceRuntime; prestart=false, operation_stream=false,
        revise=nothing, middleware=[], kwargs...)
    prestart === false && operation_stream === false || throw(ArgumentError(
        "service slices require prestart=false and operation_stream=false"))
    revise in (nothing, :none) || throw(ArgumentError(
        "replace a service process to load new definitions; Revise is not supported"))
    isempty(middleware) || throw(ArgumentError(
        "put service policy in ServiceRuntime(middleware=...), so it also protects internal calls"))
    _service_event_listen!(service)
    _serve(service; prestart=false, operation_stream=false, revise, kwargs...)
end
