# Service events

When a user moves a card on a board, the writer saves the move and the reader
updates browsers watching the board. An event channel connects these
[service slices](service-slices.md). Any service can send a short marker
such as `"card:42"` to the channel's owner. The owner runs its subscribers
first, then hands the marker to the feeds that its stream routes relay to
browsers.

Local subscriptions and publication require HTMXObjects 0.1.294. Remote
listeners and gap notifications require 0.1.296 on all participating services.

## Channels

A channel is an ordinary declared resource, owned by exactly one slice. List
the stream route that relays it, so that route runs only in the owner.

```@example service-events
using HTMXObjects
import HTTP

@htmx struct Board
    @post move(; card::String) = (publish_event!(:board, "card:$card"); "moved")
    @ws events() = begin
        feed = event_feed(:board)
        relay = Threads.@spawn while (batch = take_events!(feed)) !== nothing
            foreach(marker -> HTTP.WebSockets.send(__ws__, marker), batch)
        end
        try
            for _ in __ws__ end
        finally
            close(feed)
            wait(relay)
        end
    end
    @sse updates() = begin
        feed = event_feed(:board)
        try
            while isopen(__sse__)
                batch = take_events!(feed; timeout=1)
                batch === nothing && break
                foreach(marker -> HTTP.WebSockets.send(__sse__, marker), batch)
            end
        finally
            close(feed)
        end
    end
end

plan = service_plan(Board, [
    ServiceSlice(:writer; routes=[:move]),
    ServiceSlice(:reader; routes=[:events, :updates], owns=[:board]),
]; resources=[:board => [:events, :updates]])

reader = ServiceRuntime(plan, :reader, Board(); token="t", contract="c")
nothing # hide
```

## Delivery in the owner

[`publish_event!`](@ref) in the owning service delivers at once. Every
[`subscribe_events`](@ref) callback runs, in registration order, and only then
does each open [`event_feed`](@ref) get the marker. A subscriber can therefore
prepare what the woken reader will fetch, for example bump a cache generation,
before any browser hears about the change. A feed coalesces: a marker already
waiting is not queued again, so a client that stops reading holds at most one
copy of each distinct marker. [`take_events!`](@ref) takes everything waiting,
in first-arrival order.

```@example service-events
generation = Threads.Atomic{Int}(0)
subscription = subscribe_events(_ -> Threads.atomic_add!(generation, 1), reader, :board)
feed = event_feed(reader, :board)
publish_event!(reader, :board, "card:7")
publish_event!(reader, :board, "card:7")
(generation=generation[], markers=take_events!(feed))
```

Keep callbacks short. Two publishers can call the same subscriber concurrently.
If a callback throws, the runtime logs and counts the error and continues to
the other subscribers and feeds. Local owner registrations are process-wide.
In another service, declare the channel before opening a subscription or feed.

## Publishing from another service

Give the writer the reader's address. In a deployment, use the same secret
token and contract on both services.

```@example service-events
writer = ServiceRuntime(plan, :writer, Board(); token="t", contract="c",
    endpoints=Dict(:reader => "http://127.0.0.1:9182"))
service_owns(writer, :board)
```

With the reader serving on port 9182, `publish_event!(writer, :board, "card:8")`
returns `:queued` without waiting for the reader. A background task batches
pending markers, posts them to the owner's current peer target and exits
when the queue empties. It follows [`switch_service_peer!`](@ref).
The runtime authenticates `POST /__htmxobjects/services/events` with the
deployment token and contract before applying the owner's middleware.
One batch can combine many users' changes. It carries no browser identity.
Account for that in middleware that checks individual requests.

Markers must be nonempty UTF-8 strings of at most 4096 bytes. A duplicate
still waiting for the same channel returns `:coalesced`. A new marker returns
`:dropped` if the writer lacks an endpoint for the owner or already has
10,000 distinct markers waiting for that owner.

Delivery is at most once. The writer counts a failed post, refusal or generation
mismatch as a drop and never retries. A lost reply can mean the reader already
ran its callbacks. A draining owner still accepts markers. Markers waiting
when a process exits are lost. Use markers to trigger a fresh read of current
state and resynchronise when a browser reconnects.

## Receiving events in more than one service

Suppose another process caches a summary of the board. Add `subscribes` to
its [`ServiceSlice`](@ref) or [`service_manifest`](@ref). Both plan constructors
check that each channel has an owner. Give the owner an endpoint for each
listener. The owner sends to each independently, so a stalled summary service
cannot hold up the reader's browser feeds.

```@example service-events
distributed = service_plan(Board, [
    ServiceSlice(:writer; routes=[:move]),
    ServiceSlice(:reader; routes=[:events, :updates], owns=[:board]),
    ServiceSlice(:summary; subscribes=[:board]),
]; resources=[:board => [:events, :updates]])
owner = ServiceRuntime(distributed, :reader, Board(); token="t", contract="c",
    endpoints=Dict(:summary => "http://127.0.0.1:9183"))
summary_service = ServiceRuntime(distributed, :summary, Board(); token="t", contract="c")
stale = Threads.Atomic{Bool}(false)
invalidate() = (stale[] = true)
listener = subscribe_events(summary_service, :board; on_gap=invalidate) do marker
    startswith(marker, "card:") && invalidate()
end
@assert stale[]  # registration itself may follow missed changes
close(listener)
only(service_topology(distributed).resources).listeners
```

In the running deployment, serve the summary on port 9183 and keep the
subscription open for its lifetime. Each listener runs its own callbacks
before its local feeds. There is no ordering between processes. Keep cache
invalidation and the browser feed it protects in the same service.

### Recovering current state

`on_gap` takes no arguments. It runs once at registration and again when
continuity is uncertain, before later marker callbacks on that subscription.
Invalidate the whole affected cache or read authoritative state. The callback
may run more than once for an outage. A failed initial refresh aborts registration.
If a later refresh throws, the next marker attempts the refresh again before
calling the subscriber. Other subscribers and feeds continue.

Each hop uses the sender's generation and a sequence per channel and
destination. Coalescing identical pending markers consumes one sequence.
Overflow, skipped batches, generation changes and switches can trigger a
refresh. A gap at the owner also travels to the listeners. No markers are
replayed. A feed receives only real markers.

Every two seconds, an active link sends its latest sequence numbers, so even
a lost final batch can be noticed. A serving owner announces its declared
channels this way. Publishers join on first use. About six seconds of silence
on an established link signals possible loss, as does reconnection. These
are best-effort checks. Load and overlapping generations can cause extra
refreshes. A sender that never reached a peer cannot signal its disappearance.
Draining stops the periodic checks. Close subscriptions and feeds when done.

## Outside a request

Without a runtime argument, `publish_event!` uses the calling request's
runtime, else the process's [`default_service_runtime`](@ref), so a
background loop or a data-layer write publishes with no runtime passed to it.
With no runtime at all, while the application still runs unsplit, every
channel is delivered in the process.

```@example service-events
previous = default_service_runtime()
try
    default_service_runtime!(reader)
    publish_event!(:board, "card:9")
finally
    default_service_runtime!(previous)
end
take_events!(feed)
```

## Streams and draining

The `@ws events` route above relays its feed from a second task while its
own loop reads client frames. When the client leaves or
[`drain_service!`](@ref) closes the socket, the loop ends and the feed closes.
The `@sse updates` route has no client frames to read. It checks the stream
between waits of at most one second. `take_events!` returns `String[]` on
timeout and `nothing` once the feed is closed.

## Status

Each runtime's [`service_observations`](@ref) snapshot has an `events` record
per channel it published to or delivered on: who owns it, how many markers it
published, delivered (`received` of them from other services), forwarded to
peers, coalesced, dropped and still has waiting, possible delivery gaps,
failed subscribers, local subscribers and feeds, the latency from queueing to
the peer's answer, and the last transport error. The page that
[`mount_service_monitor!`](@ref) mounts shows them as an Events table per
service.

```@example service-events
[(e.channel, e.published, e.delivered, e.subscribers, e.feeds)
 for e in service_observations(reader).snapshot.events]
```

```@example service-events
close(subscription)
close(feed)
nothing # hide
```

`examples/service_slices` publishes a marker on each append in the writer.
The reader's `GET /appended` event stream relays it. The writer also listens
to the reader and reports markers and refreshes at `GET /notices`.
`test/service_processes.jl` checks both directions across a reader replacement.
