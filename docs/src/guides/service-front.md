# Service front

A [`ServiceFront`](@ref) gives the services of one [service plan](service-slices.md)
a single public address. It needs the plan, not an application instance: each
request is matched against the application's route templates, exactly as the
application's own router matches them, and forwarded to the process of the
service that serves that route. Services restart, or move to new processes,
behind it; clients keep one origin, their cookies and their WebSockets.

This requires HTMXObjects 0.1.285 or newer and HTTP.jl 2.

```@example service-front
using HTMXObjects
import HTTP

@htmx struct Shop
    @get status() = "ok"
    @get orders(; id::Int=0) = "order $id"
    @post order(; item::String) = "ordered $item"
    @ws updates() = for message in __ws__
        HTTP.WebSockets.send(__ws__, message)
    end
end

shop_plan = service_plan(Shop, [
    ServiceSlice(:control; routes=[:status, :order]),
    ServiceSlice(:reads; routes=[:orders, :updates])])

# Safe reads wait 30 s for a response head, and up to 120 s while other
# requests keep receiving theirs. Writes are never cut.
read_bounds(req) = req.method == "GET" ?
    [ReadBound(30; cap=120, every=5, extend=activity -> activity.first_byte_seconds_ago < 10)] :
    ReadBound[]

front = ServiceFront(shop_plan; default=:control,
    targets=Dict(:control => "http://127.0.0.1:9201", :reads => "http://127.0.0.1:9202"),
    token="deployment-secret", contract="shop/v1", read_bounds)
mount_front_admin!(front)
[(t.peer, t.origin) for t in (front_target(front, :control), front_target(front, :reads))]
```

`serve(front; port=8080)` listens; constructing the front contacts no service.
`targets` names every service that serves a route, and `default`; `token` and
`contract` are the deployment credentials the services' runtimes share. The
front uses them to read a service's observations when it switches or monitors
it.

## Routing

The front registers every route of the plan's root (of a plan composed from
service manifests, every route its services' packages define), with the
registrar the runtimes use, so the same template wins: a literal path before a path
parameter, a `@ws` or `@sse` route at its full path. Templates match the raw
path, and the raw target is forwarded byte for byte, so an id such as
`repo:feature` or `a@b%25c` is decoded once, by the service.

- A route goes to the service that lists it in its public `routes`. When
  `default` and another service both list it, the other one serves it; when
  several do, the one that executes it rather than forwarding it. A route
  still ambiguous after that is an `ArgumentError` at construction.
- A request no route matches, or whose route no service lists as public, goes
  to `default`, which answers 404 as the application would.
- A path a route serves, requested with another method, goes to the service of
  that path, which answers 405.

## What passes through

Method, raw target, status, end-to-end headers and trailers pass unchanged:
`Host`, cookies, `Authorization` and application headers included, and every
repeated header line kept as its own line. Hop-by-hop headers are removed. The
front appends the client address to `X-Forwarded-For`. With
`forwarded_defaults=true` (the default) it adds `X-Forwarded-Proto: http` and
`X-Forwarded-Host` when a request has none; it never changes an existing
`X-Forwarded-Prefix`, `-Proto` or `-Host`. Pass `forwarded_defaults=false` when
an upstream relay owns those headers and their absence means something.

Request bodies with a `Content-Length` up to `buffer_body_bytes` (1 MiB) are
read whole; larger and chunked bodies stream to the service as they arrive.
Responses stream as the service writes them, so an event stream or a streamed
answer reaches the client part by part. The front compresses an `@sse` stream
itself for a client that accepts zstd or gzip, so a stream it ends while
draining still ends as a complete compressed stream. WebSocket upgrades are
relayed message by message in both directions, close codes included.

The target is chosen per request. After a switch, the next request of a
kept-alive connection reaches the new process; only a draining front closes
kept-alive connections.

## Refusals

Every request carries an `X-HTMXO-Front` hop header naming the front. A request
that already passed this front is refused with 508, so a misconfigured target
cannot loop. Each answer the front makes itself has a body starting with
`STATUS: <status>`, the headers `X-HTMXO-Front-Status` and
`X-HTMXO-Front-Outcome`, and `Retry-After: 1`:

| Status | Code | Outcome | When |
|---|---|---|---|
| `loop_detected` | 508 | known-clean | The request already passed this front. |
| `front_restarting` | 503 | known-clean | The front drains; the connection closes. |
| `backend_unavailable` | 503 | known-clean | No connection to the service could be opened. |
| `backend_gone` | 503 or 502 | known-clean for safe methods, else unknown | The service closed or reset the connection before answering. |
| `generation_mismatch` | 502 | as `backend_gone` | A switched target answered from another process. |
| a read bound's status | 503 or 502 | as `backend_gone` | A [`ReadBound`](@ref) fired. |
| an `admit` status | 503 | known-clean | The `admit` policy refused the request. |
| `websocket_refused` | the service's | known-clean | The service refused a WebSocket handshake. |

*Known-clean* means the request took no effect and can be sent again as it is.
*Unknown* means it reached the service: read its outcome back before sending it
again. The front retries a request only when that is provable: its connection
attempt failed and the service's target was switched meanwhile. Requests with
unsafe methods or with bodies use a connection of their own, so a failed
connection proves nothing was sent. HTTP.jl itself sends a safe request once
more, to the same target, when the kept-alive connection it went out on fails
before the answer. A response whose head was already sent is
never replaced: when its service dies, the body stays unterminated and the
connection closes.

## Policies

Three keyword arguments of `ServiceFront` decide, per request, from the
front's own counts:

- `read_bounds(req)` returns the [`ReadBound`](@ref)s of a request. None apply
  by default, so no request has a deadline. A bound is timed from the arrival of
  the request head and checked at `after`; `extend(front_activity(front))`
  returning `true` keeps it waiting, rechecked every `every` seconds, until
  `cap`. When several bounds apply, the first to fire wins, so a caller's own
  deadline is a second bound without `extend`. Bounds apply to every request
  the policy returns them for, on every connection, until the response head
  arrives.
- `admit(req, activity)` runs before forwarding and returns `nothing` or a
  status that refuses the request known-clean, for example a breaker that
  refuses new requests while nothing has arrived from any service for a while.
- `refusal(req, status, outcome, observations)` returns the body of a refusal,
  or a complete `HTTP.Response`, or `nothing` for the default.

[`front_activity`](@ref) is the cheap snapshot the first two receive: requests
waiting for a response head, the oldest wait, and how long ago any service
sent a response head (`first_byte_seconds_ago`) or any byte, on any connection,
WebSocket and event-stream messages included (`upstream_byte_seconds_ago`).
[`front_observations`](@ref) adds the waits now open, the first-byte waits of
the last 300 seconds (median and maximum, all and bounded ones), refusals by
status, waits of 90 seconds or more of the last 900 seconds with their outcome,
and per-service statistics, refusals, cut responses and retries. It keeps no
queries, bodies or headers.

## Switching and draining

[`switch_front_target!`](@ref) moves one service to a new process with the
checks of [`switch_service_peer!`](@ref), which shares its code: the candidate
must answer its observations with the deployment credentials and accept
requests, `expected_origin` and `expected_generation` guard against a
concurrent switch, `ready` may send the candidate requests before traffic
does, and its process generation is pinned (a WebSocket handshake carries no
generation, so it is not checked). Requests already forwarded finish
on the old process; `drain_timeout` or [`drain_front_target!`](@ref) waits for
them. With `adopt_routes=true` (0.1.320) the front also takes over the
candidate's routes in the same step, or refuses the switch when they conflict
with another service's. [`mount_front_admin!`](@ref) offers the same as
authenticated routes for deployment scripts, and `check`, which only says
whether a switch would be accepted and which routes it changes:

```sh
curl -X POST localhost:8080/__htmxobjects/front/switch \
  -H "X-HTMXO-Service-Token: $TOKEN" -H "X-HTMXO-Service-Contract: shop/v1" \
  --data-urlencode service=reads --data-urlencode origin=http://127.0.0.1:9212 \
  --data-urlencode expected_origin=http://127.0.0.1:9202 --data-urlencode drain_timeout=30
```

[`drain_front!`](@ref) prepares the front's own replacement: it closes the
listener, answers later requests on kept-alive connections with
`front_restarting` and `Connection: close` without forwarding them, and waits
for forwarded requests. After `stream_grace` seconds, relayed WebSockets get
close code 1001 on both sides and event streams end, so browsers reconnect.

[`mount_front_route!`](@ref) answers a literal path on the front itself, also
while it drains; a path an application route matches is refused.
[`mount_front_monitor!`](@ref) mounts a page with the front's targets,
statistics and first-byte waits above every service's topology and
observations, plus their JSON.

## Process example

`examples/service_slices/front.jl` puts one address in front of the writer
and reader of `examples/service_slices/application.jl`, with read bounds
(`HTMXO_FRONT_READ_BOUND_S`, 30 s by default), a caller deadline header, an
`admit` policy and a refusal body that names the front's counts. Start the
writer and reader as in the [service slices
guide](service-slices.md), then:

```sh
julia --project=. -t2,1 examples/service_slices/front.jl 9180 /tmp/slice-front \
  http://127.0.0.1:9181 http://127.0.0.1:9182
```

`POST /append` on port 9180 reaches the writer, `GET /forecast` the reader;
`/services` shows the monitor. `test/service_front.jl` runs the four processes
and checks routing, streams in both directions, read bounds, a reader killed
before and after its first response byte, a switch under load with no failed
request, and a front drain.

The front listens on a port it binds, or on an HTTP.jl listener passed as
`serve(front; listener)`. It cannot yet adopt a socket inherited from systemd
socket activation.
