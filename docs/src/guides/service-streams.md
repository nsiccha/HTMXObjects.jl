# Service streams

A [service slice](service-slices.md) serves its own `@ws` and `@sse` routes, and its streamed Markdown
answers (`send_ahead(…; keep=true)`), on the public connection, exactly as
[`serve`](@ref) does: list them in the slice's public `routes`. They run under
the runtime's middleware, count in its statistics and stop being admitted when
it drains. Request bodies, chunked ones included, reach a route whole.

This requires HTMXObjects 0.1.281 or newer.

```@example service-streams
using HTMXObjects
import HTTP

@htmx struct Feed
    @ws echo() = for message in __ws__
        HTTP.WebSockets.send(__ws__, message)
    end
    @sse ticks(; n::Int=3) = foreach(i -> HTTP.WebSockets.send(__sse__, "tick $i"), 1:n)
    @get status() = "ok"
end

feed_plan = service_plan(Feed, [ServiceSlice(:feed; routes=[:echo, :ticks, :status])])
[(r.verb, r.path) for r in only(feed_plan.slices).public]
```

A stream belongs to the connection that opened it, so it cannot cross a service
boundary: a stream route can be neither `internal` nor forwarded, and
`service_plan` refuses both. Calls between services, local or forwarded
[`dispatch`](@ref), remain buffered requests.

An event stream and a streamed answer carry the runtime's
`X-HTMXO-Service-Generation` and `X-Request-ID` on the head they write. The
statistics count an `@ws` route as status 101 once its session ends; a stream
route's latency is the length of its sessions. `service_observations` reports
open streams as `streams` (they also count as `active`).

[`drain_service!`](@ref) refuses new stream connections at once and gives open
`@ws` sessions and `@sse` streams `stream_grace` seconds (5 by default, at most
`timeout`) to end on their own. Then it ends each one still open: a WebSocket
receives close code 1001 (Going Away), and an event stream ends without the
framework's `close` event, so the browser's `EventSource` reconnects, through a
front to the replacement process. A stream's body notices at its next `send` or
`isopen(__sse__)` check, and its request counts as active until the body
returns. Buffered requests and streamed Markdown answers are never cut: they
are finite work, and `drain_service!` waits for them.
