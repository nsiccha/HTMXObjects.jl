# A service front: one public address for a plan's services. It matches each
# request against the application's own route templates, forwards it to the
# service that serves that route, streams both ways, and switches targets with
# the peer-switch state machine of `services.jl`.

"""
    ReadBound(after; cap=after, every=1, extend=nothing, status="read_timeout")

A bound on how long a request forwarded by a [`ServiceFront`](@ref) waits for
its response head, returned by the front's `read_bounds` policy. Timed from the
arrival of the request head, the bound is checked at `after` seconds, then every
`every` seconds until `cap`, where it fires. At each check before `cap`,
`extend(front_activity(front))` returning `true` keeps the request waiting;
without `extend` the bound fires at `after`. A fired bound cancels the forwarded
request and answers it as a refusal with `status`, a lowercase token. When a
request has several bounds, the earliest to fire wins. A response whose head
arrived is never cut by a bound.
"""
struct ReadBound
    after::Float64
    cap::Float64
    every::Float64
    extend::Any
    status::String
end
function ReadBound(after::Real; cap::Real=after, every::Real=1, extend=nothing,
        status::AbstractString="read_timeout")
    isfinite(after) && after >= 0 || throw(ArgumentError("after must be finite and nonnegative"))
    isfinite(cap) && cap >= after || throw(ArgumentError("cap must be finite and at least after"))
    isfinite(every) && every > 0 || throw(ArgumentError("every must be finite and positive"))
    _front_status_token(status) || throw(ArgumentError("status must be a lowercase token, like read_timeout"))
    ReadBound(Float64(after), Float64(cap), Float64(every), extend, String(status))
end

_front_status_token(s) = occursin(r"^[a-z][a-z0-9_]*$", s)

# Refusals, cut responses, retries and relayed WebSocket sessions, per service.
Base.@kwdef mutable struct _FrontCounts
    known_clean::Int = 0
    unknown::Int = 0
    cut::Int = 0
    retried::Int = 0
    websockets::Int = 0
end

# One forwarded request waiting for its response head.
struct _FrontWait
    started::Float64
    method::String
    path::String
    route::String
    service::Symbol
    bounded::Bool
end

const _FRONT_WINDOW_SECONDS = 300.0
const _FRONT_SLOW_SECONDS = 90.0
const _FRONT_SLOW_WINDOW_SECONDS = 900.0
const _FRONT_SLOW_KEEP = 64
const _FRONT_SAMPLE_KEEP = 65536

"""
    ServiceFront(plan; default, targets, token, contract, connect_timeout=10,
                 read_bounds=nothing, admit=nothing, refusal=nothing,
                 forwarded_defaults=true, buffer_body_bytes=1 MiB,
                 identity_headers=["Authorization", "Cookie", "X-Request-ID"])

One public HTTP address in front of a [`ServicePlan`](@ref)'s services, served
with `serve(front; port)`. It needs the plan, not the application: each request
is matched against every route template of the plan's root (for a plan
composed from [`ServiceManifest`](@ref)s, every route its services' packages
define), plus every declared file/vendor mount (`mounts`) and raw HTTP handler
(`handlers`), exactly as the application's router would match it, and goes to
the service that claims it (a non-`default` service wins over `default`). A
request no route, mount or raw handler matches, or whose route no
service lists as public, goes to `default`, which therefore answers 404; a path
a route, mount or raw handler serves, requested with another method, goes to the
service of that path, which answers 405. `targets` maps `default` and every
claiming service to its HTTP origin; `token` and `contract` are the deployment
credentials its runtimes share, used to read their observations when a target
is switched or monitored. Such a read runs the services' middleware, so it
carries the `identity_headers` of the request that asked for it (the monitor's
or the admin route's), as a runtime's dispatch does.

Requests and responses stream both ways: the method, raw target, status,
end-to-end headers (`Host`, cookies, identity and authorization included) and
trailers pass unchanged; hop-by-hop headers are removed. The front appends the
client address to `X-Forwarded-For`. With `forwarded_defaults=true` it adds
`X-Forwarded-Proto: http` and `X-Forwarded-Host` (the `Host`) when they are
absent; existing `X-Forwarded-Prefix`, `-Proto` and `-Host` headers are never
changed. A request body with a `Content-Length` of at most `buffer_body_bytes`
is read whole and forwarded with its length; a larger or chunked body streams.
WebSocket upgrades are relayed frame by frame and event streams flow as they
are written; the front compresses an `@sse` stream itself for a client that
accepts zstd or gzip, so one it ends while draining is still complete. Each
request carries an `X-HTMXO-Front` hop header; a request that already passed
this front is refused with 508.

The target is chosen per request, so after [`switch_front_target!`](@ref) the
next request of a kept-alive connection reaches the new target. A request is
retried only when provably nothing reached a backend: its connection failed,
and the target changed meanwhile. The exception is HTTP.jl's own: a safe
request whose kept-alive connection fails before its answer is sent once more,
to the same target, although the service may have received it. Otherwise a
failure is answered as a refusal:
503 when the outcome is known-clean (nothing was forwarded, or the method is
safe), 502 when it is unknown. Each refusal carries `X-HTMXO-Front-Outcome:
known-clean` or `unknown`, `X-HTMXO-Front-Status` and a body starting with
`STATUS: <status>`. A response cut after its head stays unterminated, and its
connection closes. Unsafe methods, and safe ones by default, have no deadline.

Three policies hook in. `read_bounds(req)` returns the [`ReadBound`](@ref)s of
one request (every request, on every connection); `admit(req, activity)`
returns `nothing` to forward or a status token to refuse a request
known-clean before forwarding, with `activity` from [`front_activity`](@ref);
`refusal(req, status, outcome, observations)` returns `nothing` for the default
body, a body string, or a complete `HTTP.Response`, with `observations` from
[`front_observations`](@ref). `connect_timeout` bounds each connection attempt.
Requires HTTP.jl 2.
"""
mutable struct ServiceFront
    plan::ServicePlan
    default::Symbol
    claims::HTTP.Router
    local_routes::HTTP.Router
    routes::Vector{NamedTuple}
    peers::Dict{Symbol,_ServicePeerState}
    endpoints::Dict{Symbol,String}
    token::String
    contract::String
    id::String
    lock::ReentrantLock
    accepting::Bool
    active::Int
    metrics::Dict{Symbol,_ServiceMetric}
    counts::Dict{Symbol,_FrontCounts}
    loops::Int
    started_at::Float64
    connect_timeout::Float64
    buffer_body_bytes::Int
    forwarded_defaults::Bool
    identity_headers::Vector{String}
    read_bounds::Any
    admit::Any
    refusal::Any
    pooled::Any
    fresh::Any
    waits::Dict{Int,_FrontWait}
    next_wait::Int
    last_first_byte::Float64
    last_upstream_byte::Float64
    answered::Vector{Tuple{Float64,Float64,Bool}}
    refused::Vector{Tuple{Float64,String}}
    refusals::Dict{String,Int}
    slow::Vector{NamedTuple}
    # Open WebSocket relays and event streams: how to end each one early.
    streams::Dict{Int,Any}
    next_stream::Int
    ending_streams::Bool
    server::Any
    # The routes the front answers itself.
    mounted::Vector{Tuple{String,String}}
end

# A claim names the service a matched route belongs to, and whether the route
# is an `@sse` event stream; a local route names the front's own handler.
struct _FrontClaim
    service::Symbol
    events::Bool
end
_FrontClaim(service::Symbol) = _FrontClaim(service, false)
(c::_FrontClaim)(_) = c

# A request's route and the process it goes to. A target that was switched out
# drains until its leases are released.
mutable struct _FrontLease
    const claim::_FrontClaim
    const route::String
    const target::Union{Nothing,_ServicePeerTarget}
    leased::Bool
end

struct _FrontLocal
    handler::Any
end
(l::_FrontLocal)(_) = l
_front_no_local(_) = nothing

# A path some route serves, requested with another method, goes to a service
# serving that path, which answers 405 as the whole application would. The
# path router holds every route for any method.
struct _FrontPathClaim
    paths::HTTP.Router
end
(c::_FrontPathClaim)(req) = c.paths(req)
struct _FrontAnyMethod
    router::HTTP.Router
end
HTTP.register!(r::_FrontAnyMethod, _, path, handler) = HTTP.register!(r.router, "*", path, handler)

# The routes a front claims: the whole application's, or for a plan composed
# from service manifests, every route some service's package defines.
function _front_routes(plan::ServicePlan)
    plan.root === nothing || return NamedTuple[r for r in reflect(plan.root)]
    seen = Set{Tuple{Symbol,String}}()
    routes = NamedTuple[]
    for slice in plan.slices, route in slice.local_routes
        _service_route_key(route) in seen && continue
        push!(seen, _service_route_key(route))
        push!(routes, route)
    end
    routes
end

function _front_plan_service(plan::ServicePlan, name)::Symbol
    text = string(name)
    index = findfirst(s -> string(s.name) == text, plan.slices)
    index === nothing && throw(ArgumentError("unknown service $(repr(name))"))
    plan.slices[index].name
end

# The one service that serves `key`: the services listing it as public, the
# default left out when another remains, then the one that executes it.
function _front_owner(plan, public, key, default)
    candidates = Symbol[s.name for s in plan.slices if key in public[s.name]]
    isempty(candidates) && return default
    length(candidates) > 1 && filter!(!=(default), candidates)
    length(candidates) == 1 && return only(candidates)
    executing = filter(n -> !haskey(_service_slice(plan, n).forwards, key), candidates)
    length(executing) == 1 && return only(executing)
    throw(ArgumentError(string(key[1], " ", key[2], " is a public route of services ",
        join(candidates, ", "), "; a front needs one service per route")))
end

function _front_mount_owner(plan::ServicePlan, prefix::String, default::Symbol)
    candidates = Symbol[s.name for s in plan.slices if prefix in s.mounts]
    isempty(candidates) && return default
    length(candidates) > 1 && filter!(!=(default), candidates)
    length(candidates) == 1 && return only(candidates)
    throw(ArgumentError(string("mount ", prefix, " is declared by services ",
        join(candidates, ", "), "; a front needs one service per mount")))
end

function _front_raw_owner(plan::ServicePlan, key::Tuple{Symbol,String}, default::Symbol)
    candidates = Symbol[s.name for s in plan.slices if any(h -> (h.verb, h.path) == key, s.handlers)]
    isempty(candidates) && return default
    length(candidates) > 1 && filter!(!=(default), candidates)
    length(candidates) == 1 && return only(candidates)
    throw(ArgumentError(string(key[1], " ", key[2], " is a raw handler of services ",
        join(candidates, ", "), "; a front needs one service per raw handler")))
end

function _front_register_get!(router::HTTP.Router, path::String, claim::_FrontClaim)
    HTTP.register!(router, "GET", path, claim)
    HTTP.register!(router, "HEAD", path, claim)
    nothing
end

# How a front routes `plan`: the routers and routes it holds, and the services
# they name. A front replaces them as a whole.
function _front_routing(plan::ServicePlan, default::Symbol)
    public = Dict(s.name => _service_keys(s.public) for s in plan.slices)
    routes = _front_routes(plan)
    all_mounts = sort!(unique!(String[m for s in plan.slices for m in s.mounts]);
                       by=p -> (length(p), p))
    all_raw = sort!(unique!(Tuple{Symbol,String}[(h.verb, h.path) for s in plan.slices for h in s.handlers]);
                    by=k -> (string(k[1]), k[2]))
    occupied_get = Set{String}()
    occupied_any = Set{String}()
    for route in routes
        rpaths = _service_route_paths(route)
        union!(occupied_any, rpaths)
        _service_http_verb(route.verb::Symbol) === :GET && union!(occupied_get, rpaths)
    end
    for (verb, path) in all_raw
        push!(occupied_any, path)
        _service_verbs_overlap(verb, :GET) && push!(occupied_get, path)
    end
    paths = HTTP.Router(_FrontClaim(default), _FrontClaim(default))
    claims = HTTP.Router(_FrontClaim(default), _FrontPathClaim(paths))
    claimed = Set([default])
    for prefix in all_mounts
        owner = _front_mount_owner(plan, prefix, default)
        claim = _FrontClaim(owner)
        glob = _service_mount_metric_path(prefix)
        _front_register_get!(claims, glob, claim)
        HTTP.register!(paths, "*", glob, claim)
        prefix in occupied_get || _front_register_get!(claims, prefix, claim)
        prefix in occupied_any || HTTP.register!(paths, "*", prefix, claim)
        push!(claimed, owner)
    end
    raw_keys = Set(all_raw)
    raw_paths = Set(last.(all_raw))
    for route in routes
        owner = _front_owner(plan, public, _service_route_key(route), default)
        claim = _FrontClaim(owner, route.verb === :SSE)
        _service_register_route!(claims, route, claim)
        if _service_http_verb(route.verb::Symbol) === :GET
            for path in _service_route_paths(route)
                (:HEAD, path) in raw_keys || HTTP.register!(claims, "HEAD", path, claim)
            end
        end
        for path in _service_route_paths(route)
            path in raw_paths || HTTP.register!(paths, "*", path, _FrontClaim(owner))
        end
        push!(claimed, owner)
    end
    for key in all_raw
        owner = _front_raw_owner(plan, key, default)
        claim = _FrontClaim(owner)
        HTTP.register!(claims, string(key[1]), key[2], claim)
        if key[1] === :GET && !((:HEAD, key[2]) in raw_keys)
            HTTP.register!(claims, "HEAD", key[2], claim)
        end
        HTTP.register!(paths, "*", key[2], claim)
        push!(claimed, owner)
    end
    (; plan, claims, routes, claimed)
end

function ServiceFront(plan::ServicePlan; default, targets, token, contract,
        connect_timeout::Real=10, read_bounds=nothing, admit=nothing, refusal=nothing,
        forwarded_defaults::Bool=true, buffer_body_bytes::Integer=1 << 20,
        identity_headers=["Authorization", "Cookie", "X-Request-ID"])
    pkgversion(HTTP) >= v"2" || throw(ArgumentError("ServiceFront requires HTTP.jl 2"))
    isempty(token) && throw(ArgumentError("a service deployment token must not be empty"))
    isempty(contract) && throw(ArgumentError("an explicit service contract version is required"))
    isfinite(connect_timeout) && connect_timeout > 0 ||
        throw(ArgumentError("connect_timeout must be finite and positive"))
    buffer_body_bytes >= 0 || throw(ArgumentError("buffer_body_bytes must be nonnegative"))
    any(_service_header, identity_headers) && throw(ArgumentError(
        "identity_headers must not contain reserved service headers"))
    default = _front_plan_service(plan, default)
    addresses = Dict{Symbol,String}()
    for (name, url) in targets
        name = _front_plan_service(plan, name)
        addresses[name] = _service_origin(name, url)
    end
    (; claims, routes, claimed) = _front_routing(plan, default)
    for name in claimed
        haskey(addresses, name) || throw(ArgumentError("missing target for service $name"))
    end
    peers = Dict{Symbol,_ServicePeerState}()
    for (name, origin) in addresses
        peers[name] = _ServicePeerState(_ServicePeerTarget(1, origin, nothing, 0), _ServicePeerTarget[], 2)
    end
    # Unsafe requests and request bodies get a connection of their own, so a
    # connection failure proves the request was never sent.
    pooled = HTTP.Client(; transport=HTTP.Transport(; proxy=nothing, max_idle_per_host=16),
        cookiejar=nothing)
    fresh = HTTP.Client(; transport=HTTP.Transport(; proxy=nothing), cookiejar=nothing)
    ServiceFront(plan, default, claims, HTTP.Router(_front_no_local, _front_no_local), routes,
        peers, addresses, String(token), String(contract), Random.randstring(16),
        ReentrantLock(), true, 0, Dict(n => _ServiceMetric() for n in keys(addresses)),
        Dict(n => _FrontCounts() for n in keys(addresses)), 0, time(), Float64(connect_timeout),
        Int(buffer_body_bytes), forwarded_defaults, String[h for h in identity_headers],
        read_bounds, admit, refusal, pooled, fresh,
        Dict{Int,_FrontWait}(), 0, 0.0, 0.0, Tuple{Float64,Float64,Bool}[],
        Tuple{Float64,String}[], Dict{String,Int}(), NamedTuple[], Dict{Int,Any}(), 0, false,
        nothing, Tuple{String,String}[])
end

function Base.show(io::IO, front::ServiceFront)
    print(io, "ServiceFront(", something(front.plan.root, "composed plan"), "; default=",
        repr(front.default), ", ", length(front.endpoints), " targets)")
end

# The peer-switch code reads a front's targets as a runtime's peers. A front
# reads a service's observations as that service, a caller its plan knows.
_service_credentials(front::ServiceFront, peer) = (front.token, front.contract, string(peer))
_service_identity_headers(front::ServiceFront) = front.identity_headers

# The identity headers of `req`, for the front's own reads of its services.
_front_identity(front::ServiceFront, req) = Pair{String,String}[
    h => String(HTTP.header(req, h)) for h in front.identity_headers if !isempty(HTTP.header(req, h, ""))]

function _front_target_name(front::ServiceFront, service)::Symbol
    name = _front_plan_service(front.plan, service)
    haskey(front.peers, name) || throw(ArgumentError("service $name has no target on this front"))
    name
end

const _FRONT_SAFE_METHODS = ("GET", "HEAD", "OPTIONS", "TRACE")
_front_safe(method) = method in _FRONT_SAFE_METHODS

const _FRONT_HOP_HEADERS = Set(["connection", "keep-alive", "proxy-authenticate",
    "proxy-authorization", "te", "trailer", "transfer-encoding", "upgrade", "content-length",
    "expect", "x-htmxo-front"])
const _FRONT_WEBSOCKET_HEADERS = Set(["sec-websocket-key", "sec-websocket-version",
    "sec-websocket-extensions", "sec-websocket-protocol", "sec-websocket-accept"])
const _FRONT_RESPONSE_HOP_HEADERS = Set(["connection", "keep-alive", "proxy-authenticate",
    "te", "transfer-encoding", "upgrade"])

_front_listed(message) =
    Set(lowercase(strip(s)) for s in split(HTTP.header(message, "Connection", ""), ',') if !isempty(strip(s)))

function _front_client_ip(stream)
    addr = try
        HTTP.peeraddr(stream)
    catch
        nothing
    end
    addr === nothing && return nothing
    text = string(addr)
    i = findlast(':', text)
    host = i === nothing ? text : text[1:prevind(text, i)]
    strip(host, ['[', ']'])
end

function _front_request_headers(front::ServiceFront, stream, req; websocket::Bool=false)
    drop = union(_FRONT_HOP_HEADERS, _front_listed(req))
    websocket && union!(drop, _FRONT_WEBSOCKET_HEADERS)
    headers = Pair{String,String}[]
    forwarded_for = String[]
    for (k, v) in req.headers
        name = lowercase(k)
        if name == "x-forwarded-for"
            push!(forwarded_for, String(v))
        elseif !(name in drop)
            push!(headers, String(k) => String(v))
        end
    end
    ip = _front_client_ip(stream)
    ip === nothing || push!(forwarded_for, ip)
    isempty(forwarded_for) || push!(headers, "X-Forwarded-For" => join(forwarded_for, ", "))
    if front.forwarded_defaults
        isempty(HTTP.header(req, "X-Forwarded-Proto", "")) && push!(headers, "X-Forwarded-Proto" => "http")
        host = HTTP.header(req, "Host", "")
        isempty(HTTP.header(req, "X-Forwarded-Host", "")) && !isempty(host) &&
            push!(headers, "X-Forwarded-Host" => String(host))
    end
    hops = strip(HTTP.header(req, "X-HTMXO-Front", ""))
    push!(headers, "X-HTMXO-Front" => isempty(hops) ? front.id : string(hops, ", ", front.id))
    headers
end

_front_looped(front::ServiceFront, req) =
    any(h -> strip(h) == front.id, split(HTTP.header(req, "X-HTMXO-Front", ""), ','))

# The request body a streaming request carries, read as the backend asks.
mutable struct _FrontBody <: IO
    stream::Any
    consumed::Int
end
function Base.readbytes!(body::_FrontBody, dest::AbstractVector{UInt8}, nb::Integer=length(dest))
    n = readbytes!(body.stream, dest, nb)
    body.consumed += n
    n
end
Base.eof(body::_FrontBody) = eof(body.stream)

# `nothing`, the whole body, or a `_FrontBody` for a chunked or large one.
function _front_request_body(front::ServiceFront, stream, req)
    if !isempty(HTTP.header(req, "Transfer-Encoding", ""))
        return _FrontBody(stream, 0)
    end
    length_text = HTTP.header(req, "Content-Length", "")
    isempty(length_text) && return nothing
    n = tryparse(Int, strip(length_text))
    n === nothing && throw(ArgumentError("invalid Content-Length"))
    n == 0 && return nothing
    n <= front.buffer_body_bytes || return _FrontBody(stream, 0)
    read(stream)
end

# The response body as the backend writes it, chunk by chunk; an event stream
# the front compresses goes through its compressor, flushed at every write
# so each event reaches the client at once.
struct _FrontSink <: IO
    front::ServiceFront
    stream::Any
    attempt::Any
end
function Base.unsafe_write(sink::_FrontSink, p::Ptr{UInt8}, n::UInt)
    _front_upstream_byte!(sink.front)
    compressor = sink.attempt.compressor
    compressor === nothing && return unsafe_write(sink.stream, p, n)
    _compress_write(compressor, sink.stream, p, n)
    n
end
Base.write(sink::_FrontSink, x::UInt8) = write(sink, UInt8[x])
Base.isopen(sink::_FrontSink) = isopen(sink.stream)

_front_upstream_byte!(front::ServiceFront) = lock(() -> (front.last_upstream_byte = time(); nothing), front.lock)

# First-byte bookkeeping. Every forwarded request records its wait for a
# response head; the front keeps when a head, and any byte, last arrived.
function _front_wait_begin!(front::ServiceFront, started, req, service, route, bounded)
    target = String(req.target)
    q = findfirst('?', target)
    path = q === nothing ? target : target[1:prevind(target, q)]
    lock(front.lock) do
        id = (front.next_wait += 1)
        front.waits[id] = _FrontWait(started, String(req.method), path, route, service, bounded)
        id
    end
end

function _front_prune!(front::ServiceFront, now)
    keep = now - _FRONT_WINDOW_SECONDS
    i = findfirst(r -> r[1] >= keep, front.answered)
    i === nothing ? empty!(front.answered) : deleteat!(front.answered, 1:i-1)
    i = findfirst(r -> r[1] >= keep, front.refused)
    i === nothing ? empty!(front.refused) : deleteat!(front.refused, 1:i-1)
    filter!(r -> r.finished_at >= now - _FRONT_SLOW_WINDOW_SECONDS, front.slow)
    nothing
end

# A request's wait ended: `outcome` is "answered" when its head arrived, else a
# refusal status or what ended it.
function _front_wait_end!(front::ServiceFront, id::Int, outcome::String; now=time())
    lock(front.lock) do
        wait = pop!(front.waits, id, nothing)
        wait === nothing && return nothing
        seconds = max(0.0, now - wait.started)
        if outcome == "answered"
            front.last_first_byte = now
            front.last_upstream_byte = now
            push!(front.answered, (now, seconds, wait.bounded))
            length(front.answered) > _FRONT_SAMPLE_KEEP && popfirst!(front.answered)
        end
        if seconds >= _FRONT_SLOW_SECONDS
            push!(front.slow, (; finished_at=now, wait_seconds=seconds, method=wait.method,
                path=wait.path, route=wait.route, service=wait.service, outcome))
            length(front.slow) > _FRONT_SLOW_KEEP && popfirst!(front.slow)
        end
        _front_prune!(front, now)
        nothing
    end
end

"""
    front_activity(front) -> NamedTuple

A cheap, locked snapshot for a [`ServiceFront`](@ref)'s policies: `now` (Unix
seconds), `waiting` (requests waiting for a response head), `oldest_wait_seconds`,
`first_byte_seconds_ago` (since any backend last sent a response head),
`upstream_byte_seconds_ago` (since any backend last sent any byte, on any
connection), `active` requests and open `streams`. A time with no event yet is
`Inf`. `ReadBound(…; extend)` and the front's `admit` hook receive it.
"""
function front_activity(front::ServiceFront)
    lock(front.lock) do
        now = time()
        oldest = isempty(front.waits) ? 0.0 :
            max(0.0, now - minimum(w.started for w in values(front.waits)))
        ago(t) = t <= 0 ? Inf : max(0.0, now - t)
        (; now, waiting=length(front.waits), oldest_wait_seconds=oldest,
            first_byte_seconds_ago=ago(front.last_first_byte),
            upstream_byte_seconds_ago=ago(front.last_upstream_byte),
            active=front.active, streams=length(front.streams))
    end
end

function _front_wait_stats(waits)
    sort!(waits)
    (; answered=length(waits),
        median_seconds=isempty(waits) ? nothing : waits[(length(waits) + 1) ÷ 2],
        max_seconds=isempty(waits) ? nothing : last(waits))
end

function _front_counts(counts::_FrontCounts)
    (; known_clean=counts.known_clean, unknown=counts.unknown, cut=counts.cut,
        retried=counts.retried, websockets=counts.websockets)
end

"""
    front_observations(front) -> NamedTuple

A locked snapshot of a [`ServiceFront`](@ref), schema
`htmxobjects.front-observations/v1`: `started_at`, `accepting`, `active`,
`streams` (open WebSocket relays and event streams), `loops` (requests refused
with 508), `default`, and for each service its target (`origin`, pinned
`generation` or `nothing`, `active` leases, superseded targets still
`draining`), its request statistics (as in [`service_observations`](@ref), one
metric per service) and its refusals by outcome, cut responses, retries and
WebSocket sessions.

`waits` holds the first-byte bookkeeping: the requests `waiting` for a response
head now (method, path without its query, route template, service, age, and
whether a [`ReadBound`](@ref) applies); `first_byte_seconds_ago` and
`upstream_byte_seconds_ago` (`nothing` before the first); the first-byte waits
answered in the last 300 s, for `all` requests and for `bounded` ones (count,
median, maximum); refusals by status, `lifetime` and `recent` (300 s); and
`slow`, the waits of 90 s or more that ended in the last 900 s (at most 64,
with their outcome). No request bodies, queries or headers are kept.
"""
function front_observations(front::ServiceFront)
    lock(front.lock) do
        now = time()
        _front_prune!(front, now)
        second = _service_second()
        ago(t) = t <= 0 ? nothing : max(0.0, now - t)
        services = [begin
            state = front.peers[name]
            (; service=name, origin=state.current.origin, generation=state.current.generation,
                active=state.current.active,
                draining=[_service_target_snapshot(t) for t in state.draining if t.active > 0],
                metric=_service_metric_snapshot(front.metrics[name], second),
                front=_front_counts(front.counts[name]))
        end for name in sort!(collect(keys(front.peers)))]
        waiting = sort!([(; method=w.method, path=w.path, route=w.route, service=w.service,
            age_seconds=max(0.0, now - w.started), bounded=w.bounded) for w in values(front.waits)];
            by=w -> -w.age_seconds)
        recent = Dict{String,Int}()
        for (_, status) in front.refused
            recent[status] = get(recent, status, 0) + 1
        end
        (; schema="htmxobjects.front-observations/v1", started_at=front.started_at,
            accepting=front.accepting, active=front.active, streams=length(front.streams),
            loops=front.loops, default=front.default, window_seconds=_FRONT_WINDOW_SECONDS,
            services,
            waits=(; waiting, first_byte_seconds_ago=ago(front.last_first_byte),
                upstream_byte_seconds_ago=ago(front.last_upstream_byte),
                all=_front_wait_stats([w for (_, w, _) in front.answered]),
                bounded=_front_wait_stats([w for (_, w, b) in front.answered if b]),
                refusals=(; lifetime=copy(front.refusals), recent),
                slow_seconds=_FRONT_SLOW_SECONDS, slow_window_seconds=_FRONT_SLOW_WINDOW_SECONDS,
                slow=copy(front.slow)))
    end
end

const _FRONT_OUTCOME_TEXT = Dict(
    :known_clean => "Outcome known-clean: the request took no effect, so it can be sent again as it is.",
    :unknown => "Outcome unknown: the request reached the service, which did not answer it. Read the outcome back before sending it again.")

function _front_refusal_text(status, outcome, service)
    detail = get(Dict(
        "front_restarting" => "This front is draining before a restart.",
        "loop_detected" => "The request already passed this front.",
        "backend_unavailable" => "Service $service could not be reached.",
        "backend_gone" => "Service $service ended the connection before answering.",
        "generation_mismatch" => "Service $service answered from a process generation other than the switched one."),
        status, "The front refused the request ($status).")
    string("STATUS: ", status, "\n", detail, "\n", _FRONT_OUTCOME_TEXT[outcome], "\n")
end

# Answer the client with a refusal before any response byte was written.
function _front_refuse!(front::ServiceFront, stream, req, service, status::String, outcome::Symbol;
        code=nothing, close::Bool=false)
    now = time()
    lock(front.lock) do
        front.refusals[status] = get(front.refusals, status, 0) + 1
        push!(front.refused, (now, status))
        length(front.refused) > _FRONT_SAMPLE_KEEP && popfirst!(front.refused)
        counts = service === nothing ? nothing : get(front.counts, service, nothing)
        if counts !== nothing
            outcome === :known_clean ? (counts.known_clean += 1) : (counts.unknown += 1)
        end
    end
    custom = nothing
    if front.refusal !== nothing
        custom = try
            front.refusal(req, status, outcome, front_observations(front))
        catch err
            @error "A service front's refusal hook failed; sending the default refusal" status exception=(err, catch_backtrace())
            nothing
        end
    end
    response = if custom isa HTTP.Response
        custom
    else
        body = custom === nothing ? _front_refusal_text(status, outcome, service) : string(custom)
        HTTP.Response(something(code, outcome === :known_clean ? 503 : 502),
            ["Content-Type" => "text/plain; charset=utf-8", "Cache-Control" => "no-store",
             "Retry-After" => "1"], body)
    end
    HTTP.setstatus(stream, response.status)
    for (k, v) in response.headers
        lowercase(k) in _FRONT_RESPONSE_HOP_HEADERS || lowercase(k) == "content-length" ||
            push!(stream.response.headers, String(k) => String(v))
    end
    HTTP.setheader(stream, "X-HTMXO-Front-Outcome" => outcome === :known_clean ? "known-clean" : "unknown")
    HTTP.setheader(stream, "X-HTMXO-Front-Status" => status)
    close && HTTP.setheader(stream, "Connection" => "close")
    bytes = response.body isa AbstractVector{UInt8} ? response.body : Vector{UInt8}(string(response.body))
    HTTP.setheader(stream, "Content-Length" => string(length(bytes)))
    HTTP.startwrite(stream)
    isempty(bytes) || write(stream, bytes)
    HTTP.closewrite(stream)
    (; status=response.status)
end

# Streams the front can end early on drain: a WebSocket relay or an event stream.
function _front_stream_open!(front::ServiceFront, end_early)
    id, ending = lock(front.lock) do
        id = (front.next_stream += 1)
        front.streams[id] = end_early
        id, front.ending_streams
    end
    ending && _service_end_stream(end_early)
    id
end
_front_stream_close!(front::ServiceFront, id::Int) =
    lock(() -> (delete!(front.streams, id); nothing), front.lock)

# One attempt to forward a request: its cancellation, bounds and response head.
mutable struct _FrontAttempt
    lock::ReentrantLock
    ctx::Any
    timer::Union{Nothing,Timer}
    settled::Bool
    fired::Union{Nothing,ReadBound}
    head::Bool
    mismatch::Bool
    ended::Bool
    stream_id::Int
    coding::Union{Nothing,String}
    compressor::Union{Nothing,_StreamCompressor}
end
_FrontAttempt(ctx; coding::Union{Nothing,String}=nothing) =
    _FrontAttempt(ReentrantLock(), ctx, nothing, false, nothing, false, false, false, 0, coding, nothing)

# An event stream the front compresses itself is ended as its coding ends one,
# so a client can tell a finished stream (or one a drain ended) from a cut one,
# which stops without it. Either way the compressor's memory is freed.
function _front_end_compression!(attempt::_FrontAttempt, stream; finish::Bool)
    compressor = attempt.compressor
    compressor === nothing && return nothing
    attempt.compressor = nothing
    try
        finish && _compress_finish(compressor, stream)
    finally
        _compress_free!(compressor)
    end
    nothing
end

# The response head arrived or the attempt ended: bounds no longer apply.
# Returns false when a bound already fired.
function _front_settle!(attempt::_FrontAttempt)
    lock(attempt.lock) do
        attempt.fired === nothing || return false
        attempt.settled = true
        attempt.timer === nothing || close(attempt.timer)
        true
    end
end

function _front_extend(front::ServiceFront, bound::ReadBound)
    bound.extend === nothing && return false
    extend = try
        bound.extend(front_activity(front))
    catch err
        @error "A read bound's extend policy failed; the bound fires" status=bound.status exception=(err, catch_backtrace())
        false
    end
    extend isa Bool || throw(ArgumentError("ReadBound extend must return a Bool, got $(typeof(extend))"))
    extend
end

function _front_watch_bounds!(front::ServiceFront, attempt::_FrontAttempt, bounds, started)
    isempty(bounds) && return nothing
    errormonitor(@async begin
        next = Float64[b.after for b in bounds]
        while true
            i = argmin(next)
            delay = started + next[i] - time()
            if delay > 0
                timer = lock(attempt.lock) do
                    attempt.settled ? nothing : (attempt.timer = Timer(delay))
                end
                timer === nothing && break
                try
                    wait(timer)
                catch
                    break
                end
            end
            lock(() -> attempt.settled, attempt.lock) && break
            bound = bounds[i]
            elapsed = time() - started
            if elapsed >= bound.cap || !_front_extend(front, bound)
                fire = lock(attempt.lock) do
                    attempt.settled && return false
                    attempt.fired = bound
                    true
                end
                fire && HTTP.cancel!(attempt.ctx; message="read bound $(bound.status)")
                break
            end
            next[i] = min(bound.cap, elapsed + bound.every)
        end
    end)
    nothing
end

struct _FrontMismatch <: Exception
    service::Symbol
end
Base.showerror(io::IO, e::_FrontMismatch) =
    print(io, "service $(e.service) answered from an unexpected process generation")

struct _FrontTrace
    front::ServiceFront
    stream::Any
    service::Symbol
    target::_ServicePeerTarget
    attempt::_FrontAttempt
    wait_id::Int
end

function (trace::_FrontTrace)(event)
    event isa HTTP.ResponseHeadEvent || return nothing
    (; front, stream, service, target, attempt) = trace
    response = event.response
    _front_settle!(attempt) || throw(HTTP.CanceledError("read bound $(attempt.fired.status)"))
    _front_wait_end!(front, trace.wait_id, "answered")
    if target.generation !== nothing &&
            HTTP.header(response, "X-HTMXO-Service-Generation", "") != target.generation
        attempt.mismatch = true
        throw(_FrontMismatch(service))
    end
    HTTP.setstatus(stream, response.status)
    drop = union(_FRONT_RESPONSE_HOP_HEADERS, _front_listed(response))
    for (k, v) in response.headers
        lowercase(k) in drop || push!(stream.response.headers, String(k) => String(v))
    end
    if startswith(lowercase(HTTP.header(response, "Content-Type", "")), "text/event-stream")
        if attempt.coding !== nothing && isempty(HTTP.header(response, "Content-Encoding", ""))
            HTTP.setheader(stream, "Content-Encoding" => attempt.coding)
            HTTP.setheader(stream, "Vary" => "Accept-Encoding")
            attempt.compressor = _stream_compressor(attempt.coding)
        end
        attempt.stream_id = _front_stream_open!(front, () -> begin
            attempt.ended = true
            HTTP.cancel!(attempt.ctx; message="front draining")
        end)
    end
    HTTP.startwrite(stream)
    attempt.head = true
    nothing
end

_front_not_sent(err) = err isa HTTP.ConnectError || err isa HTTP.DNSError ||
    (err isa HTTP.TimeoutError && err.operation in ("connect", "tls_handshake")) ||
    (err isa HTTP.RequestRetryError && _front_not_sent(err.err))

function _front_mark_transport!()
    scope = _SERVICE_SCOPE[]
    scope === nothing || (scope.transport[] = true)
    nothing
end

const _FRONT_ATTEMPTS = 3

function _front_forward(front::ServiceFront, stream, req, service::Symbol, route, started,
        first_lease::_FrontLease; events::Bool=false)
    body = _front_request_body(front, stream, req)
    headers = _front_request_headers(front, stream, req)
    # The front compresses an event stream itself, so that when it ends one
    # (`drain_front!`) the client still gets a complete compressed stream.
    coding = events ? _stream_coding(HTTP.header(req, "Accept-Encoding", "")) : nothing
    if events
        filter!(h -> lowercase(first(h)) != "accept-encoding", headers)
        push!(headers, "Accept-Encoding" => "identity")
    end
    safe = _front_safe(req.method)
    bounds = front.read_bounds === nothing ? ReadBound[] : collect(ReadBound, front.read_bounds(req))
    wait_id = _front_wait_begin!(front, started, req, service, route, !isempty(bounds))
    outcome = "error"
    try
        attempt_number = 0
        while true
            attempt_number += 1
            # A repeated attempt is routed again: a switch may have moved it.
            lease = attempt_number == 1 ? first_lease : _front_lease!(front, req)
            owner, target = lease.claim.service, lease.target
            if target === nothing
                outcome = "backend_unavailable"
                _front_mark_transport!()
                return _front_refuse!(front, stream, req, owner, outcome, :known_clean)
            end
            attempt = _FrontAttempt(HTTP.RequestContext(); coding)
            client = safe && body === nothing ? front.pooled : front.fresh
            sent = client === front.fresh ? vcat(headers, ["Connection" => "close"]) : headers
            try
                _front_watch_bounds!(front, attempt, bounds, started)
                response = HTTP.request(req.method, target.origin * req.target, sent, body;
                    client, context=attempt.ctx, response_stream=_FrontSink(front, stream, attempt),
                    trace=_FrontTrace(front, stream, owner, target, attempt, wait_id),
                    status_exception=false, retry=false, redirect=false, decompress=false,
                    cookies=false, connect_timeout=front.connect_timeout)
                _front_settle!(attempt)
                _front_end_compression!(attempt, stream; finish=true)
                if !isempty(response.trailers) && isempty(HTTP.header(stream.response, "Content-Length", ""))
                    HTTP.addtrailer(stream, response.trailers)
                end
                HTTP.closewrite(stream)
                outcome = "answered"
                return (; status=response.status)
            catch err
                _front_settle!(attempt)
                if attempt.head
                    if attempt.ended
                        # `drain_front!` ended this event stream: finish it cleanly.
                        _front_end_compression!(attempt, stream; finish=true)
                        HTTP.closewrite(stream)
                        outcome = "answered"
                        return (; status=stream.response.status)
                    end
                    lock(() -> (front.counts[owner].cut += 1), front.lock)
                    _front_mark_transport!()
                    rethrow()
                end
                _service_transport_error(err) || err isa _FrontMismatch || rethrow()
                _front_mark_transport!()
                if attempt.fired !== nothing
                    outcome = attempt.fired.status
                    return _front_refuse!(front, stream, req, owner, outcome,
                        safe ? :known_clean : :unknown)
                elseif attempt.mismatch
                    outcome = "generation_mismatch"
                    return _front_refuse!(front, stream, req, owner, outcome,
                        safe ? :known_clean : :unknown; code=502)
                elseif _front_not_sent(err)
                    replayable = !(body isa _FrontBody) || body.consumed == 0
                    switched = lock(() -> front.peers[owner].current !== target, front.lock)
                    if replayable && switched && attempt_number < _FRONT_ATTEMPTS
                        lock(() -> (front.counts[owner].retried += 1), front.lock)
                        continue
                    end
                    outcome = "backend_unavailable"
                    return _front_refuse!(front, stream, req, owner, outcome, :known_clean)
                else
                    outcome = "backend_gone"
                    return _front_refuse!(front, stream, req, owner, outcome,
                        safe ? :known_clean : :unknown)
                end
            finally
                # A stream cut by its backend stops without that end.
                _front_end_compression!(attempt, stream; finish=false)
                attempt.stream_id == 0 || _front_stream_close!(front, attempt.stream_id)
                _front_release!(front, lease)
            end
        end
    finally
        _front_wait_end!(front, wait_id, outcome)
    end
end

const _FRONT_RESERVED_CLOSE = Dict(1005 => 1000, 1006 => 1001, 1015 => 1001)

# Relay one direction's messages, then close the other side with the code
# this side closed with; whatever ends the relay, the other side is closed.
# `upstream` marks the backend's direction.
function _front_ws_pump(front::ServiceFront, from, to; upstream::Bool)
    body = nothing
    try
        for message in from
            upstream && _front_upstream_byte!(front)
            HTTP.WebSockets.send(to, message)
        end
        body = from.closebody
    catch err
        if err isa HTTP.WebSockets.WebSocketError
            body = err.message
        elseif !_service_transport_error(err)
            rethrow()
        end
    finally
        code = body === nothing ? 1001 : get(_FRONT_RESERVED_CLOSE, body.code, body.code)
        reason = body === nothing ? "" : body.reason
        HTTP.WebSockets.isclosed(to) || try
            close(to, HTTP.WebSockets.CloseFrameBody(code, reason))
        catch
        end
    end
    nothing
end

function _front_ws_end!(client, backend)
    for ws in (client, backend)
        HTTP.WebSockets.isclosed(ws) || try
            close(ws, HTTP.WebSockets.CloseFrameBody(1001, "Front draining"))
        catch
        end
    end
end

_front_ws_status(err) = let m = match(r"status (\d{3})", sprint(showerror, err))
    m === nothing ? nothing : parse(Int, m.captures[1])
end

function _front_websocket(front::ServiceFront, stream, req, service::Symbol, route, started,
        lease::_FrontLease)
    target = lease.target
    target === nothing && return _front_refuse!(front, stream, req, service, "backend_unavailable", :known_clean)
    wait_id = _front_wait_begin!(front, started, req, service, route, false)
    outcome = "error"
    try
        url = replace(target.origin, r"^http" => "ws") * req.target
        headers = _front_request_headers(front, stream, req; websocket=true)
        protocols = String[strip(p) for p in split(HTTP.header(req, "Sec-WebSocket-Protocol", ""), ',')
                           if !isempty(strip(p))]
        backend = try
            HTTP.WebSockets.open(url; headers, subprotocols=protocols, redirect=false,
                cookies=false, connect_timeout=front.connect_timeout, suppress_close_error=true)
        catch err
            _service_transport_error(err) || rethrow()
            _front_mark_transport!()
            outcome = _front_not_sent(err) ? "backend_unavailable" : "backend_gone"
            status = _front_ws_status(err)
            if status !== nothing && status != 101
                # The service refused the handshake: pass its status on.
                outcome = "answered"
                return _front_refuse!(front, stream, req, service, "websocket_refused",
                    :known_clean; code=status)
            end
            return _front_refuse!(front, stream, req, service, outcome, :known_clean)
        end
        _front_wait_end!(front, wait_id, "answered")
        outcome = "answered"
        # HTTP.jl 2 writes a server's 101 itself, so a service cannot stamp
        # its generation there: check it only when a handshake carries one.
        generation = backend.handshake_response === nothing ? "" :
            HTTP.header(backend.handshake_response, "X-HTMXO-Service-Generation", "")
        if target.generation !== nothing && !isempty(generation) && generation != target.generation
            close(backend)
            return _front_refuse!(front, stream, req, service, "generation_mismatch", :known_clean; code=502)
        end
        lock(() -> (front.counts[service].websockets += 1), front.lock)
        subprotocol = backend.subprotocol
        HTTP.WebSockets.upgrade(stream; check_origin=(_, _) -> true,
                subprotocols=subprotocol === nothing ? String[] : [subprotocol]) do client
            id = _front_stream_open!(front, () -> _front_ws_end!(client, backend))
            try
                up = errormonitor(@async _front_ws_pump(front, client, backend; upstream=false))
                _front_ws_pump(front, backend, client; upstream=true)
                wait(up)
            finally
                _front_stream_close!(front, id)
            end
        end
        (; status=101)
    finally
        _front_wait_end!(front, wait_id, outcome)
        _front_release!(front, lease)
    end
end

function _front_local!(front::ServiceFront, stream, req, handler)
    body = read(stream)
    local_req = HTTP.Request(req.method, req.target, copy(req.headers), body)
    for (k, v) in req.context
        local_req.context[k] = v
    end
    response = handler(local_req)
    response isa HTTP.Response || throw(ArgumentError("a front route must return an HTTP.Response"))
    HTTP.setstatus(stream, response.status)
    for (k, v) in response.headers
        lowercase(k) in _FRONT_RESPONSE_HOP_HEADERS || lowercase(k) == "content-length" ||
            push!(stream.response.headers, String(k) => String(v))
    end
    bytes = response.body isa AbstractVector{UInt8} ? response.body : Vector{UInt8}(string(response.body))
    HTTP.setheader(stream, "Content-Length" => string(length(bytes)))
    HTTP.startwrite(stream)
    isempty(bytes) || req.method == "HEAD" || write(stream, bytes)
    HTTP.closewrite(stream)
    nothing
end

# A request's lease comes from one state of the front: when a switch changes the routes in
# between, the request is routed again.
function _front_lease!(front::ServiceFront, req)
    while true
        claims = front.claims
        claim, route = _front_claim(front, claims, req)
        lease = lock(front.lock) do
            front.claims === claims || return nothing
            target, leased, _ = _service_acquire_peer(front, claim.service)
            _FrontLease(claim, route, target, leased)
        end
        lease === nothing || return lease
    end
end

function _front_release!(front::ServiceFront, lease::_FrontLease)
    lease.leased || return
    lease.leased = false
    _service_release_peer!(front, lease.claim.service, lease.target)
    nothing
end

# The service a request's route belongs to, and that route's template.
function _front_claim(front::ServiceFront, claims, req)
    startswith(req.target, "/") || return _FrontClaim(front.default), "(unmatched)"
    probe = HTTP.Request(req.method, req.target)
    claim = claims(probe)
    claim, String(get(probe.context, :route, "(unmatched)"))
end

function (front::ServiceFront)(stream::HTTP.Stream)
    started = time()
    req = HTTP.startread(stream)
    if startswith(req.target, "/")
        local_route = front.local_routes(req)
        local_route isa _FrontLocal && return _front_local!(front, stream, req, local_route.handler)
    end
    if _front_looped(front, req)
        lock(() -> (front.loops += 1), front.lock)
        return _front_refuse!(front, stream, req, nothing, "loop_detected", :known_clean; code=508)
    end
    admitted = lock(front.lock) do
        front.accepting || return false
        front.active += 1
        true
    end
    admitted || return _front_refuse!(front, stream, req, nothing, "front_restarting",
        :known_clean; close=true)
    lease = nothing
    try
        lease = _front_lease!(front, req)
        claim, route = lease.claim, lease.route
        service = claim.service
        if front.admit !== nothing
            status = front.admit(req, front_activity(front))
            if status !== nothing
                _front_status_token(status) || throw(ArgumentError(
                    "a front's admit hook must return nothing or a status token, got $(repr(status))"))
                return _front_refuse!(front, stream, req, service, String(status), :known_clean)
            end
        end
        websocket = HTTP.WebSockets.isupgrade(req)
        _service_measure(front, service, req) do
            websocket ? _front_websocket(front, stream, req, service, route, started, lease) :
                _front_forward(front, stream, req, service, route, started, lease;
                    events=claim.events && req.method == "GET")
        end
        nothing
    finally
        lease === nothing || _front_release!(front, lease)
        lock(() -> (front.active -= 1), front.lock)
    end
end

"""
    front_target(front, service)

A locked snapshot of `service`'s current target on a [`ServiceFront`](@ref) and
its superseded targets that still hold requests, with the fields of
[`service_peer`](@ref).
"""
front_target(front::ServiceFront, service) = _peer_snapshot(front, _front_target_name(front, service))

"""
    switch_front_target!(front, service, origin; expected_generation=nothing,
                         expected_origin=nothing, candidate_generation=nothing,
                         ready=nothing, headers=[], timeout=10, drain_timeout=nothing,
                         adopt_routes=false)

Check a candidate process for `service` at `origin` and switch a
[`ServiceFront`](@ref) to it, with the checks, refusals, generation pinning and
draining of [`switch_service_peer!`](@ref), which shares this code. The candidate's
observations are read with the front's `token` and `contract`; `ready(candidate)`
may send `candidate(method, target; headers, body)` public requests straight to
the candidate, outside live traffic. Requests already forwarded finish on the
old target; pass `drain_timeout` or call [`drain_front_target!`](@ref) to wait
for them.

The front keeps routing by its plan, also when the candidate serves other
routes. With `adopt_routes=true` it reads the candidate's manifest and, in the
same step as the switch, routes by the plan composed from it and the other
services' manifests. It throws an `ArgumentError` and switches nothing when they
do not compose (see [`service_plan`](@ref)), a service without a target would
get routes, or a route the front answers itself would hide one of them.
"""
function switch_front_target!(front::ServiceFront, service, origin; expected_generation=nothing,
        expected_origin=nothing, candidate_generation=nothing, ready=nothing, headers=[],
        timeout::Real=10, drain_timeout::Union{Nothing,Real}=nothing, adopt_routes::Bool=false)
    name = _front_target_name(front, service)
    # Composed before the switch and stored with it.
    prepare = !adopt_routes ? nothing : function (origin, headers, snapshot)
        read = _service_read_manifest_origin(front, name, origin; headers, timeout)
        read.status === :ok || return read.status
        read.manifest.contract == snapshot["manifest"] || return :generation_mismatch
        adopted = _front_adopted(front, name, read.manifest)
        adopted === nothing && return () -> true
        function ()
            front.plan === adopted.base || return false
            front.plan, front.claims, front.routes = adopted.plan, adopted.claims, adopted.routes
            true
        end
    end
    _switch_peer!(front, name, origin; expected_generation,
        expected_origin, candidate_generation, ready, headers, timeout, drain_timeout, prepare)
end

# What a manifest serves, a line each.
_manifest_lines(m::ServiceManifest) = Set{String}([
    [string(r.verb, " ", r.path) for r in m.routes];
    [string(x.verb, " ", x.path) for x in m.handlers];
    [string("mount ", path) for path in m.mounts]])

# How the front routes once `service` serves `manifest`, or `nothing` when that
# changes nothing.
function _front_adopted(front::ServiceFront, service::Symbol, manifest::ServiceManifest)
    base = front.plan
    old = _service_slice(base, service).manifest
    old.contract == manifest.contract && return nothing
    plan = service_plan(ServiceManifest[s.name === service ? manifest : s.manifest for s in base.slices];
        resources=[r.name for r in base.resources])
    (; claims, routes, claimed) = _front_routing(plan, front.default)
    for name in claimed
        haskey(front.peers, name) || throw(ArgumentError("missing target for service $name"))
    end
    _front_check_shadows(plan, routes, front.mounted)
    before, after = _manifest_lines(old), _manifest_lines(manifest)
    (; base, plan, claims, routes, added=sort!(collect(setdiff(after, before))),
        removed=sort!(collect(setdiff(before, after))))
end

# Whether a target can take the process at `origin` for `service`, asked before
# any target switches: `changed` says that it must adopt other routes for it.
_routes_refused(message) = (; ok=false, error=message, changed=false, added=String[], removed=String[])
function _check_routes(f, target, service::Symbol, origin; headers, timeout)
    read = _service_read_manifest_origin(target, service, _service_origin(service, origin); headers, timeout)
    read.status === :ok || return _routes_refused("the candidate's manifest reads $(read.status)")
    try
        f(read.manifest)
    catch err
        err isa ArgumentError || rethrow()
        _routes_refused(err.msg)
    end
end

function _check_routes(front::ServiceFront, service, origin; headers, timeout)
    name = _front_target_name(front, service)
    _check_routes(front, name, origin; headers, timeout) do manifest
        adopted = _front_adopted(front, name, manifest)
        adopted === nothing ? (; ok=true, error=nothing, changed=false, added=String[], removed=String[]) :
            (; ok=true, error=nothing, changed=true, adopted.added, adopted.removed)
    end
end

"""
    drain_front_target!(front, service; generation=nothing, timeout=30) -> Bool

Wait at most `timeout` seconds for requests forwarded to superseded targets of
`service` to finish, as [`drain_service_peer!`](@ref) does for a peer. A
WebSocket relay or event stream holds its target until it ends.
"""
drain_front_target!(front::ServiceFront, service; generation=nothing, timeout::Real=30) =
    _drain_peer!(front, _front_target_name(front, service); generation, timeout)

function (candidate::_ServicePeerCandidate{ServiceFront})(req::HTTP.Request; timeout::Real=candidate.timeout)
    isfinite(timeout) && timeout > 0 || throw(ArgumentError("timeout must be finite and positive"))
    headers = Pair{String,String}[String(k) => String(v) for (k, v) in req.headers]
    for (k, v) in candidate.headers
        any(h -> lowercase(first(h)) == lowercase(k), headers) || push!(headers, k => v)
    end
    response = HTTP.request(req.method, candidate.origin * req.target, headers, req.body;
        status_exception=false, retry=false, redirect=false, decompress=false, cookies=false,
        request_timeout=timeout, connect_timeout=min(10, timeout))
    generation = HTTP.header(response, "X-HTMXO-Service-Generation", "")
    generation == candidate.generation || return HTTP.Response(502,
        ["Content-Type" => "text/plain; charset=utf-8"],
        "Service $(candidate.peer) generation mismatch.\n")
    response
end

"""
    drain_front!(front; timeout=30, stream_grace=min(5, timeout)) -> Bool

Prepare a [`ServiceFront`](@ref) for its replacement. It stops accepting
connections (closing the listener `serve(front)` opened), refuses each later
request on a kept-alive connection with 503 `front_restarting`, known-clean
and `Connection: close`, without forwarding it, and waits at most `timeout`
seconds for forwarded requests to finish. After `stream_grace` seconds, open
WebSocket relays get close code 1001 on both sides and event streams end, so
browsers reconnect. Returns `true` when no request remains.
"""
function drain_front!(front::ServiceFront; timeout::Real=30, stream_grace::Real=min(5, timeout))
    isfinite(timeout) && timeout >= 0 || throw(ArgumentError("timeout must be finite and nonnegative"))
    isfinite(stream_grace) && 0 <= stream_grace <= timeout ||
        throw(ArgumentError("stream_grace must be between 0 and timeout"))
    started = time()
    server = lock(front.lock) do
        front.accepting = false
        front.server
    end
    server === nothing || errormonitor(@async close(server))
    idle() = lock(() -> front.active == 0, front.lock)
    timedwait(idle, stream_grace; pollint=0.01) === :ok && return true
    ending = lock(front.lock) do
        front.ending_streams = true
        collect(values(front.streams))
    end
    foreach(_service_end_stream, ending)
    timedwait(idle, max(0.0, timeout - (time() - started)); pollint=0.01) === :ok
end

function _front_literal_path(path)
    path = String(path)
    startswith(path, "/") && path != "/" && !endswith(path, "/") && !occursin(r"[?#{\s]", path) ||
        throw(ArgumentError("a front route path must be a literal absolute path"))
    path
end

# A route the front answers itself must not hide one of the application's.
function _front_check_shadows(plan::ServicePlan, routes, mounted)
    isempty(mounted) && return
    probe = HTTP.Router(_ -> false, _ -> false)
    _service_register!(probe, routes, _ -> true)
    for prefix in unique!(String[m for s in plan.slices for m in s.mounts if m != "/"])
        _service_register_mount!(probe, prefix, _ -> true)
    end
    for (verb, path) in unique!(Tuple{Symbol,String}[(h.verb, h.path) for s in plan.slices for h in s.handlers])
        HTTP.register!(probe, string(verb), path, _ -> true)
    end
    for (verb, path) in mounted
        (probe(HTTP.Request(verb, path)) || (verb == "HEAD" && probe(HTTP.Request("GET", path)))) &&
            throw(ArgumentError("front route $verb $path shadows an application route"))
    end
end

"""
    mount_front_route!(front, verb, path, handler)

Answer `verb` requests for the literal `path` on the [`ServiceFront`](@ref)
itself, before routing and also while it drains: `handler(req)` receives the
whole request and returns an `HTTP.Response`. A path an application route
matches is refused. Protect private routes inside `handler`.
"""
function mount_front_route!(front::ServiceFront, verb, path, handler)
    verb = uppercase(string(verb))
    verb in ("GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS") ||
        throw(ArgumentError("unsupported front route verb $verb"))
    path = _front_literal_path(path)
    _front_check_shadows(front.plan, front.routes, [(verb, path)])
    front.local_routes(HTTP.Request(verb, path)) isa _FrontLocal &&
        throw(ArgumentError("front route $verb $path is already mounted"))
    HTTP.register!(front.local_routes, verb, path, _FrontLocal(handler))
    push!(front.mounted, (verb, path))
    front
end

function _front_compose(handler, middleware)
    app = handler
    for m in reverse(collect(middleware))
        app = m(app)
    end
    app
end

function _front_service_observations(front::ServiceFront, timeout; headers=Pair{String,String}[])
    names = sort!(collect(keys(front.peers)))
    origins = lock(() -> Dict(n => front.peers[n].current.origin for n in names), front.lock)
    records = Vector{Any}(undef, length(names))
    @sync for (i, name) in enumerate(names)
        @async records[i] = _service_observe_origin(front, name, origins[name]; headers, timeout)
    end
    records
end

function _front_view(observations)
    waits = observations.waits
    ago(x) = x === nothing ? "never" : string(round(x; digits=1), " s ago")
    stats(s) = s.answered == 0 ? "none" : string(s.answered, " · median ",
        _service_ms(s.median_seconds), " · max ", _service_ms(s.max_seconds))
    h.section(
        h.header(h.h1("Front"),
            h.p(string(observations.accepting ? "Accepting" : "Draining", " · ",
                observations.active, " active · ", observations.streams, " open streams · ",
                observations.loops, " loops refused · default service ", observations.default))),
        h.section(h.h2("Targets"), h.div([begin
            counts = s.front
            h.article(
                h.header(h.h3(string(s.service)), h.p(h.code(s.origin))),
                h.p(h.small(s.generation === nothing ? "Unpinned target" : Any["Pinned generation ", h.code(s.generation)],
                    string(" · ", s.active, " active",
                        isempty(s.draining) ? "" : string(" · ", sum(t.active for t in s.draining), " draining")))),
                _service_metric_table(s.metric),
                h.p(string("Refusals: ", counts.known_clean, " known-clean · ", counts.unknown,
                    " unknown · ", counts.cut, " cut · ", counts.retried, " retried · ",
                    counts.websockets, " WebSocket sessions"));
                data_service=string(s.service))
        end for s in observations.services]...)),
        h.section(h.h2("First bytes"),
            h.p(string(length(waits.waiting), " waiting · last response head ",
                ago(waits.first_byte_seconds_ago), " · last byte ", ago(waits.upstream_byte_seconds_ago))),
            h.p(string("Answered in the last ", Int(observations.window_seconds), " s: ", stats(waits.all),
                " · bounded: ", stats(waits.bounded))),
            isempty(waits.refusals.lifetime) ? "" : h.p("Refusals: ", join(
                (string(k, " ", v, " (", get(waits.refusals.recent, k, 0), " recent)")
                 for (k, v) in sort!(collect(waits.refusals.lifetime))), " · ")),
            isempty(waits.waiting) ? "" : h.table(
                h.thead(h.tr(h.th("Waiting"), h.th("Service"), h.th("Age"))),
                h.tbody([h.tr(h.td(h.code(string(w.method, " ", w.route))), h.td(string(w.service)),
                    h.td(_service_ms(w.age_seconds))) for w in waits.waiting]...)),
            isempty(waits.slow) ? "" : h.table(
                h.thead(h.tr(h.th("Slow first byte"), h.th("Wait"), h.th("Outcome"), h.th("Ended"))),
                h.tbody([h.tr(h.td(h.code(string(w.method, " ", w.path))), h.td(_service_ms(w.wait_seconds)),
                    h.td(w.outcome), h.td(_service_time(w.finished_at))) for w in reverse(waits.slow)]...)));
        class="htmxo-services")
end

"""
    mount_front_monitor!(front; path="/services", middleware=[], timeout=2)

Mount a monitor page on a [`ServiceFront`](@ref) with [`mount_front_route!`](@ref),
plus `path * "/observations"` (JSON: the front's [`front_observations`](@ref)
and each service's observations) and `path * "/topology"`. The page shows the
front's targets, statistics and first-byte bookkeeping above the services'
[`service_topology_view`](@ref). Service observations are read concurrently
with the front's credentials and the page request's identity headers, at most
`timeout` seconds each. `middleware`
wraps the three handlers, as for [`serve`](@ref); use it to protect them.
"""
function mount_front_monitor!(front::ServiceFront; path="/services", middleware=[], timeout::Real=2)
    path = _front_literal_path(path)
    isfinite(timeout) && timeout > 0 || throw(ArgumentError("timeout must be finite and positive"))
    drawn = Ref((front.plan, service_topology(front.plan)))
    # A switch can replace the plan; the topology is drawn from the current one.
    function topology()
        plan, view = drawn[]
        plan === front.plan && return view
        plan = front.plan
        view = service_topology(plan)
        drawn[] = (plan, view)
        view
    end
    page = function (req)
        observations = _front_service_observations(front, timeout; headers=_front_identity(front, req))
        refresh = _request_prefix(req, "") * path
        html = pico_page(h.div(_front_view(front_observations(front)),
            service_topology_view(topology(); observations, refresh)); title="Services")
        HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8", "Cache-Control" => "no-store"],
            sprint(show, MIME"text/html"(), html))
    end
    json = req -> _service_json((; front=front_observations(front),
        services=_front_service_observations(front, timeout; headers=_front_identity(front, req))))
    mount_front_route!(front, "GET", path, _front_compose(page, middleware))
    mount_front_route!(front, "GET", path * "/observations", _front_compose(json, middleware))
    mount_front_route!(front, "GET", path * "/topology",
        _front_compose(_ -> _service_json(topology), middleware))
    front
end

function _front_admin_authenticate(front::ServiceFront, req)
    HTTP.header(req, "X-HTMXO-Service-Token", "") == front.token || return HTTP.Response(403)
    HTTP.header(req, "X-HTMXO-Service-Contract", "") == front.contract ||
        return HTTP.Response(409, "Service contract mismatch.\n")
    nothing
end

_front_number(form, key, default) =
    haskey(form, key) ? something(tryparse(Float64, form[key]), default) : default
_front_text(form, key) = isempty(get(form, key, "")) ? nothing : form[key]

"""
    mount_front_admin!(front; path="/__htmxobjects/front")

Mount authenticated target operations on a [`ServiceFront`](@ref), for scripts:
`GET path` lists every service's [`front_target`](@ref); `POST path/switch`
calls [`switch_front_target!`](@ref) with the form fields `service`, `origin`
and optionally `expected_generation`, `expected_origin`, `candidate_generation`,
`timeout`, `drain_timeout` and `adopt_routes`; `POST path/check` says whether
the front can route to the process at `origin`, and which routes that adds and
removes; `POST path/drain` calls
[`drain_front_target!`](@ref) with `service`, `generation` and `timeout`. Each
answers JSON. Requests must carry the deployment token and contract as
`X-HTMXO-Service-Token` and `X-HTMXO-Service-Contract`, and the identity
headers the services' middleware needs to answer the candidate's observations.
"""
function mount_front_admin!(front::ServiceFront; path="/__htmxobjects/front")
    path = _front_literal_path(path)
    form(req) = Dict(String(k) => String(v) for (k, v) in HTTP.URIs.queryparams(String(copy(req.body))))
    # A refused credential answers at once; a missing form field answers 400.
    guarded(f, required...) = function (req)
        refused = _front_admin_authenticate(front, req)
        refused === nothing || return refused
        fields = form(req)
        missing = [k for k in required if isempty(get(fields, k, ""))]
        isempty(missing) || return HTTP.Response(400, ["Content-Type" => "text/plain; charset=utf-8"],
            string("Missing form field", length(missing) == 1 ? " " : "s ", join(missing, ", "), ".\n"))
        try
            f(fields, req)
        catch err
            err isa ArgumentError || rethrow()
            HTTP.Response(400, ["Content-Type" => "text/plain; charset=utf-8"], err.msg * "\n")
        end
    end
    mount_front_route!(front, "GET", path, guarded((_, _) -> _service_json(
        [front_target(front, name) for name in sort!(collect(keys(front.peers)))])))
    mount_front_route!(front, "POST", path * "/switch", guarded("service", "origin") do f, req
        result = switch_front_target!(front, f["service"], f["origin"]; headers=_front_identity(front, req),
            expected_generation=_front_text(f, "expected_generation"),
            expected_origin=_front_text(f, "expected_origin"),
            candidate_generation=_front_text(f, "candidate_generation"),
            timeout=_front_number(f, "timeout", 10.0),
            drain_timeout=haskey(f, "drain_timeout") ? _front_number(f, "drain_timeout", 30.0) : nothing,
            adopt_routes=get(f, "adopt_routes", "") == "true")
        _service_json(result)
    end)
    mount_front_route!(front, "POST", path * "/check", guarded("service", "origin") do f, req
        _service_json(_check_routes(front, f["service"], f["origin"]; headers=_front_identity(front, req),
            timeout=_front_number(f, "timeout", 10.0)))
    end)
    mount_front_route!(front, "POST", path * "/drain", guarded("service") do f, _
        drained = drain_front_target!(front, f["service"]; generation=_front_text(f, "generation"),
            timeout=_front_number(f, "timeout", 30.0))
        _service_json((; service=f["service"], drained))
    end)
    front
end

"""
    serve(front::ServiceFront; host="127.0.0.1", port=8080, listener=nothing,
          async=false, kwargs...)

Listen for a [`ServiceFront`](@ref), on `host` and `port`, or on `listener`, an
existing listener `HTTP.listen!` accepts. Other keywords go to `HTTP.listen!`.
With `async=true` the server is returned at once; otherwise this waits until it
closes. [`drain_front!`](@ref) closes it.
"""
function serve(front::ServiceFront; host="127.0.0.1", port=8080, listener=nothing,
        async::Bool=false, kwargs...)
    handler = stream -> front(stream)
    server = listener === nothing ? HTTP.listen!(handler, host, port; kwargs...) :
        HTTP.listen!(handler, listener; kwargs...)
    lock(() -> (front.server = server), front.lock)
    @info "Service front on http://$host:$(HTTP.port(server))"
    flush(stderr)
    async && return server
    try
        wait(server)
    catch err
        err isa InterruptException || @error "Service front stopped" exception=(err, catch_backtrace())
    end
    server
end

"""
    close(front::ServiceFront)

Stop the server `serve(front)` started and close the front's connections to
its services. Call [`drain_front!`](@ref) first to let requests finish.
"""
function Base.close(front::ServiceFront)
    server = lock(() -> front.server, front.lock)
    server === nothing || isopen(server) && close(server)
    close(front.pooled)
    close(front.fresh)
    nothing
end
