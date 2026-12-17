# Service events

When a user moves a card on a board, the writer saves the move and the reader
updates browsers watching the board. An event channel connects these
[service slices](service-slices.md). Any service can send a short marker
such as `"card:42"` to the channel's owner. The owner runs its subscribers
first, then hands the marker to the feeds that its stream routes relay to
browsers.

This requires HTMXObjects 0.1.293 or newer.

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
the other subscribers and feeds. Registrations are process-wide. Opening a
subscription or feed on a runtime that does not own the channel raises an
`ArgumentError`.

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
the owner, coalesced, dropped and still has waiting, failed subscribers, this
process's subscribers and feeds, the latency from queueing to the owner's
answer, and the error that last dropped markers. The page that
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

`examples/service_slices` publishes a marker on each append in the writer, and
the reader's `GET /appended` event stream relays it; `test/service_processes.jl`
checks it across processes, including a marker dropped while the reader is
replaced.
