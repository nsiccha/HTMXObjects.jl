# Event channels between services. A channel is a declared resource; its
# owner delivers each marker in-process (subscribers first, then feeds), and any
# other service queues it for the owner and posts batches over the peer channel.

"""
    EventFeed

A coalescing queue of one event channel's markers, for a stream route to relay:
see [`event_feed`](@ref). A marker already waiting is not queued again, so a
consumer that stops reading holds at most one copy of each distinct marker.
"""
mutable struct EventFeed
    const channel::Symbol
    const cond::Threads.Condition
    const pending::Vector{String}   # first-arrival order
    const queued::Set{String}       # the same markers, for the coalescing test
    closed::Bool
end

"""
    EventSubscription

An in-process callback on an event channel, returned by
[`subscribe_events`](@ref). `close(subscription)` removes it.
"""
struct EventSubscription
    channel::Symbol
    id::Int
end

# Process-wide registrations. Keep the ordered callback vector immutable
# during delivery. Browser connections come and go in bursts, so add/remove
# feeds in a set and take a snapshot only when there is a marker to send.
mutable struct _EventHub
    const lock::ReentrantLock
    const subscribers::Dict{Symbol,Vector{Pair{Int,Any}}}
    const feeds::Dict{Symbol,Set{EventFeed}}
    next::Int
end
const _EVENT_HUB = _EventHub(ReentrantLock(), Dict{Symbol,Vector{Pair{Int,Any}}}(),
    Dict{Symbol,Set{EventFeed}}(), 0)

# Distinct markers one outbox holds before it drops new ones.
const _SERVICE_EVENT_PENDING_MAX = 10_000
const _SERVICE_EVENT_MARKER_BYTES = 4096

function _event_marker(marker)
    marker isa AbstractString || throw(ArgumentError("an event marker must be a string"))
    m = String(marker)
    isempty(m) && throw(ArgumentError("an event marker must not be empty"))
    ncodeunits(m) <= _SERVICE_EVENT_MARKER_BYTES && isvalid(m) || throw(ArgumentError(
        "an event marker must be valid UTF-8 of at most $_SERVICE_EVENT_MARKER_BYTES bytes"))
    m
end

# The runtime an event call without one uses: the calling request's, else the
# process default, else none (an unsplit application).
function _event_runtime()
    scope = _SERVICE_SCOPE[]
    scope !== nothing && scope.service isa ServiceRuntime && return scope.service
    default_service_runtime()
end

function _service_channel_owner(service::ServiceRuntime, channel::Symbol)
    resource = get(service.event_channels, String(channel), nothing)
    resource === nothing && throw(ArgumentError(
        "unknown event channel $(repr(channel)): declare it as a resource of the service plan, owned by one service"))
    resource.owner
end

function _event_check_owner(service::Union{Nothing,ServiceRuntime}, channel::Symbol, what)
    service === nothing && return nothing
    owner = _service_channel_owner(service, channel)
    owner === service.name || throw(ArgumentError(
        "service $(service.name) does not own event channel $(repr(channel)), so its $what would never receive a marker; use it in $owner"))
    nothing
end

# Call under the runtime's lock.
_service_event_counts!(service::ServiceRuntime, channel::Symbol, owner::Symbol) =
    get!(() -> _ServiceEventCounts(; owner), service.events, channel)

"""
    publish_event!(channel, marker) -> Symbol
    publish_event!(runtime, channel, marker) -> Symbol

Announce `marker`, a short string such as `"card:42"`, on the
event `channel`. Without `runtime`, the calling request's
[`ServiceRuntime`](@ref) is used, else [`default_service_runtime`](@ref), so a
background loop or a data-layer write can publish without a runtime passed to
it. With no runtime at all (an unsplit application) and in the service that
owns `channel`, the marker is delivered in this process at once: each
[`subscribe_events`](@ref) callback runs, in registration order, and then every
open [`event_feed`](@ref) receives it. Returns `:delivered`.

Any other service queues the marker for the owner without blocking and returns
`:queued`, or `:coalesced` when the same marker is already waiting for the same
channel. A background task posts the waiting markers in one batch to the
owner's current peer target, so it follows [`switch_service_peer!`](@ref).
Delivery is at most once: when the owner is unreachable, refuses the batch or
answers from another generation, the batch is dropped and counted, never
retried. `:dropped` means the marker was dropped at once: the runtime has no
endpoint for the owner, or 10,000 distinct markers are already waiting.
[`service_observations`](@ref) reports the counts as `events`.

`channel` must be a resource of the runtime's plan (`resources=[channel =>
routes]`, owned by one slice); markers must be nonempty UTF-8 of at most 4096
bytes. Markers are wake signals: a receiver reloads current state rather than
reading data from them.
"""
publish_event!(channel, marker) = publish_event!(_event_runtime(), channel, marker)

function publish_event!(service::Union{Nothing,ServiceRuntime}, channel, marker)
    channel = Symbol(channel)
    marker = _event_marker(marker)
    if service === nothing
        _event_deliver(nothing, channel, marker)
        return :delivered
    end
    owner = _service_channel_owner(service, channel)
    if owner === service.name
        lock(() -> _service_event_counts!(service, channel, owner).published += 1, service.lock)
        _event_deliver(service, channel, marker)
        return :delivered
    end
    _service_event_enqueue!(service, owner, channel, marker)
end

function _event_deliver(service::Union{Nothing,ServiceRuntime}, channel::Symbol, marker::String;
        received::Bool=false)
    subscribers, feeds = lock(_EVENT_HUB.lock) do
        get(_EVENT_HUB.subscribers, channel, ()),
        collect(get(_EVENT_HUB.feeds, channel, ()))
    end
    errors = 0
    for (_, f) in subscribers
        try
            # A subscriber can be registered after the HTTP worker that
            # delivers the batch started, in a newer Julia world.
            Base.invokelatest(f, marker)
        catch err
            err isa InterruptException && rethrow()
            errors += 1
            @error "An event subscriber failed; the marker still goes to the feeds" channel marker exception=(err, catch_backtrace())
        end
    end
    for feed in feeds
        _event_feed_put!(feed, marker)
    end
    service === nothing || lock(service.lock) do
        counts = _service_event_counts!(service, channel, _service_channel_owner(service, channel))
        counts.delivered += 1
        counts.received += received
        counts.subscriber_errors += errors
    end
    nothing
end

function _service_event_enqueue!(service::ServiceRuntime, owner::Symbol, channel::Symbol, marker::String)
    status, start, warn = lock(service.lock) do
        counts = _service_event_counts!(service, channel, owner)
        counts.published += 1
        box = get!(_ServiceEventOutbox, service.outboxes, owner)
        if !haskey(service.peers, owner)
            counts.dropped += 1
            counts.last_error = "no endpoint for service $owner"
            warn = !box.warned
            box.warned = true
            return :dropped, false, warn
        end
        key = (channel, marker)
        if key in box.queued
            counts.coalesced += 1
            return :coalesced, false, false
        end
        if length(box.pending) >= _SERVICE_EVENT_PENDING_MAX
            counts.dropped += 1
            counts.last_error = "$_SERVICE_EVENT_PENDING_MAX markers already waiting for service $owner"
            return :dropped, false, false
        end
        push!(box.queued, key)
        push!(box.pending, (channel, marker, time_ns()))
        start = !box.sending
        box.sending = true
        :queued, start, false
    end
    warn && @warn "Service $(service.name) has no endpoint for service $owner, which owns event channel $(repr(channel)); its events are dropped and counted"
    if start
        # A sender outlives the request that started it: it must not report
        # its transport outcome to that request or use a probe's pinned target.
        ScopedValues.with(_SERVICE_SCOPE => nothing, _SERVICE_PEER_OVERRIDE => nothing,
                _SERVICE_BEFORE_FORWARD_IO => nothing) do
            errormonitor(Threads.@spawn _service_event_sender(service, owner))
        end
    end
    status
end

# Post waiting markers until none remain, then end; the next queued marker
# starts a new sender.
function _service_event_sender(service::ServiceRuntime, owner::Symbol)
    finished = false
    try
        while true
            batch = lock(service.lock) do
                box = service.outboxes[owner]
                if isempty(box.pending)
                    box.sending = false
                    return nothing
                end
                taken = copy(box.pending)
                empty!(box.pending)
                empty!(box.queued)
                taken
            end
            if batch === nothing
                finished = true
                return nothing
            end
            failure = try
                _service_event_post(service, owner, batch)
            catch err
                err isa InterruptException && rethrow()
                @error "Posting events to service $owner failed" exception=(err, catch_backtrace())
                sprint(showerror, err)
            end
            answered = time_ns()
            lock(service.lock) do
                for (channel, _, queued_at) in batch
                    counts = _service_event_counts!(service, channel, owner)
                    if failure === nothing
                        counts.forwarded += 1
                        seconds = (answered - queued_at) / 1.0e9
                        counts.total_seconds += seconds
                        counts.max_seconds = max(counts.max_seconds, seconds)
                    else
                        counts.dropped += 1
                        counts.last_error = failure
                    end
                end
            end
        end
    finally
        # An unexpected exit must not leave the outbox marked as being sent.
        finished || lock(() -> (service.outboxes[owner].sending = false), service.lock)
    end
end

# No acknowledgement can also mean the answer was lost after delivery.
# Use the ordinary forwarding path for leases, generation checks and timeouts.
function _service_event_post(service::ServiceRuntime, owner::Symbol, batch)::Union{Nothing,String}
    body = JSON.json(Dict("events" => [[string(channel), marker] for (channel, marker, _) in batch]))
    req = HTTP.Request("POST", _SERVICE_EVENTS_PATH, ["Content-Type" => "application/json"], body)
    response = _service_forward(service, owner, req)
    response.status == 204 && return nothing
    detail = strip(first(split(String(_message_body_bytes(response)), '\n'; limit=2)))
    string("HTTP ", response.status, " from service ", owner, isempty(detail) ? "" : ": " * detail)
end

function _service_receive_events(service::ServiceRuntime, req)
    data = try
        JSON.parse(String(_request_body_bytes(req)))
    catch err
        # JSON.jl reports malformed text as an ArgumentError or ErrorException.
        err isa ArgumentError || err isa ErrorException || rethrow()
        nothing
    end
    events = data isa AbstractDict ? get(data, "events", nothing) : nothing
    events isa AbstractVector || return _service_text_response(400, "Expected an events batch.\n")
    length(events) <= _SERVICE_EVENT_PENDING_MAX ||
        return _service_text_response(400, "Too many events in one batch.\n")
    batch = Tuple{Symbol,String}[]
    for event in events
        event isa AbstractVector && length(event) == 2 && all(x -> x isa AbstractString, event) ||
            return _service_text_response(400, "Each event is a [channel, marker] pair of strings.\n")
        # Compare names, so request data is never interned as a Symbol.
        resource = get(service.event_channels, event[1], nothing)
        resource === nothing && return _service_text_response(400,
            "Unknown event channel $(repr(String(event[1]))).\n")
        resource.owner === service.name || return _service_text_response(409,
            "Service $(service.name) does not own event channel $(resource.name); $(resource.owner) does.\n")
        marker = try
            _event_marker(event[2])
        catch err
            err isa ArgumentError || rethrow()
            return _service_text_response(400, sprint(showerror, err) * "\n")
        end
        push!(batch, (resource.name, marker))
    end
    for (channel, marker) in batch
        _event_deliver(service, channel, marker; received=true)
    end
    HTTP.Response(204)
end

"""
    subscribe_events(f, channel) -> EventSubscription
    subscribe_events(f, runtime, channel) -> EventSubscription

Call `f(marker)` for each marker this process delivers on `channel`, before any
[`event_feed`](@ref) receives it, so a reader the marker wakes finds what `f`
prepared (for example a bumped cache generation). Subscribers run in
registration order, in the delivering task, and may run concurrently for
different markers. One that throws is logged and counted as a
`subscriber_errors` event count, and delivery continues. `close(subscription)`
removes it.

Registration is process-wide. Without `runtime`, the calling request's runtime
or [`default_service_runtime`](@ref) is checked: a runtime that does not own
`channel` never delivers its markers, so subscribing there is an
`ArgumentError`.
"""
subscribe_events(f, channel) = subscribe_events(f, _event_runtime(), channel)

function subscribe_events(f, service::Union{Nothing,ServiceRuntime}, channel)
    channel = Symbol(channel)
    _event_check_owner(service, channel, "subscriber")
    lock(_EVENT_HUB.lock) do
        id = (_EVENT_HUB.next += 1)
        current = get(_EVENT_HUB.subscribers, channel, Pair{Int,Any}[])
        _EVENT_HUB.subscribers[channel] = Pair{Int,Any}[current; id => f]
        EventSubscription(channel, id)
    end
end

function Base.close(subscription::EventSubscription)
    lock(_EVENT_HUB.lock) do
        current = get(_EVENT_HUB.subscribers, subscription.channel, nothing)
        current === nothing && return
        rest = filter(p -> first(p) != subscription.id, current)
        isempty(rest) ? delete!(_EVENT_HUB.subscribers, subscription.channel) :
            (_EVENT_HUB.subscribers[subscription.channel] = rest)
    end
    nothing
end

"""
    event_feed(channel) -> EventFeed
    event_feed(runtime, channel) -> EventFeed

Open a coalescing feed of the markers this process delivers on `channel`, after
its [`subscribe_events`](@ref) callbacks ran. Read it with
[`take_events!`](@ref) and `close` it when the stream that relays it ends. The
same ownership check as [`subscribe_events`](@ref) applies.

A `@ws` route relays a feed from a second task while its own loop reads client
frames, so the feed closes when the socket does:

```julia
@ws events() = begin
    feed = event_feed(:panels)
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
```

An `@sse` route waits with a timeout, so it notices a drain that ended the
stream: `while isopen(__sse__)`, take with `timeout=1`, and send each marker.
"""
event_feed(channel) = event_feed(_event_runtime(), channel)

function event_feed(service::Union{Nothing,ServiceRuntime}, channel)
    channel = Symbol(channel)
    _event_check_owner(service, channel, "feed")
    feed = EventFeed(channel, Threads.Condition(), String[], Set{String}(), false)
    lock(_EVENT_HUB.lock) do
        push!(get!(Set{EventFeed}, _EVENT_HUB.feeds, channel), feed)
    end
    feed
end

# Queue `marker` unless it is already waiting or the feed is closed.
function _event_feed_put!(feed::EventFeed, marker::String)
    lock(feed.cond) do
        (feed.closed || marker in feed.queued) && return false
        push!(feed.queued, marker)
        push!(feed.pending, marker)
        notify(feed.cond)
        true
    end
end

"""
    take_events!(feed::EventFeed; timeout=Inf) -> Union{Vector{String},Nothing}

Wait until markers are pending, then take all of them, in first-arrival order.
Returns `String[]` when `timeout` seconds pass first and `nothing` once the
feed is closed. A marker delivered after a take is queued again, so a change
that lands while the previous batch is being sent is never lost.
"""
function take_events!(feed::EventFeed; timeout::Real=Inf)
    timeout >= 0 || throw(ArgumentError("timeout must be nonnegative"))
    lock(feed.cond) do
        started = time_ns()
        while isempty(feed.pending) && !feed.closed
            remaining = timeout - (time_ns() - started) / 1.0e9
            remaining <= 0 && return String[]
            timer = isfinite(remaining) ?
                Timer(_ -> lock(() -> notify(feed.cond), feed.cond), remaining) : nothing
            try
                wait(feed.cond)
            finally
                timer === nothing || close(timer)
            end
        end
        feed.closed && return nothing
        batch = copy(feed.pending)
        empty!(feed.pending)
        empty!(feed.queued)
        batch
    end
end

Base.isready(feed::EventFeed) = lock(() -> !isempty(feed.pending), feed.cond)
Base.isopen(feed::EventFeed) = lock(() -> !feed.closed, feed.cond)

function Base.close(feed::EventFeed)
    lock(_EVENT_HUB.lock) do
        current = get(_EVENT_HUB.feeds, feed.channel, nothing)
        current === nothing && return
        delete!(current, feed)
        isempty(current) && delete!(_EVENT_HUB.feeds, feed.channel)
    end
    lock(feed.cond) do
        feed.closed = true
        empty!(feed.pending)
        empty!(feed.queued)
        notify(feed.cond)
    end
    nothing
end

Base.show(io::IO, feed::EventFeed) = print(io, "EventFeed(", repr(feed.channel), ", ",
    lock(() -> feed.closed ? "closed" : string(length(feed.pending), " pending"), feed.cond), ")")

# Observation records, in channel order; read under the runtime's lock. The
# subscriber and feed counts are this process's.
function _service_event_records(service::ServiceRuntime)
    registered = lock(_EVENT_HUB.lock) do
        Dict(channel => (length(get(_EVENT_HUB.subscribers, channel, ())),
                         length(get(_EVENT_HUB.feeds, channel, ())))
             for channel in keys(service.events))
    end
    pending = Dict{Symbol,Int}()
    for box in values(service.outboxes), (channel, _, _) in box.pending
        pending[channel] = get(pending, channel, 0) + 1
    end
    [begin
        c = service.events[channel]
        subscribers, feeds = registered[channel]
        (; channel, owner=c.owner, published=c.published, delivered=c.delivered,
            received=c.received, forwarded=c.forwarded, coalesced=c.coalesced,
            dropped=c.dropped, subscriber_errors=c.subscriber_errors,
            pending=get(pending, channel, 0), subscribers, feeds,
            latency=(; mean_seconds=c.forwarded == 0 ? nothing : c.total_seconds / c.forwarded,
                max_seconds=c.forwarded == 0 ? nothing : c.max_seconds),
            last_error=c.last_error)
    end for channel in sort!(collect(keys(service.events)); by=string)]
end

const _SERVICE_EVENT_COUNT_KEYS = ("published", "delivered", "received", "forwarded",
    "coalesced", "dropped", "subscriber_errors", "pending", "subscribers", "feeds")

function _service_valid_event(event)
    event isa AbstractDict && get(event, "channel", nothing) isa AbstractString &&
        get(event, "owner", nothing) isa AbstractString &&
        all(k -> get(event, k, nothing) isa Integer && !(event[k] isa Bool) && event[k] >= 0,
            _SERVICE_EVENT_COUNT_KEYS) &&
        (latency = get(event, "latency", nothing); latency isa AbstractDict &&
            all(k -> haskey(latency, k) && _service_optional_number(latency[k]), ("mean_seconds", "max_seconds"))) &&
        haskey(event, "last_error") && (event["last_error"] === nothing || event["last_error"] isa AbstractString)
end
