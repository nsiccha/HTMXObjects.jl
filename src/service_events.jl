# Event channels between services. A channel is a declared resource; its
# owner delivers each marker in-process (subscribers first, then feeds), and any
# other service queues it for the owner. The owner fans out to declared
# listeners over the same authenticated, one-sender-per-peer transport.

# Keep the process-wide hub for unsplit applications and local owners. A
# remote listener in this process must wait for its own authenticated copy.
const _EventKey = Tuple{String,Symbol}

"""
    EventFeed

A coalescing queue of one event channel's markers, for a stream route to relay:
see [`event_feed`](@ref). A marker already waiting is not queued again, so a
consumer that stops reading holds at most one copy of each distinct marker.
"""
mutable struct EventFeed
    const channel::Symbol
    const key::_EventKey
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
    key::_EventKey
end

mutable struct _EventCallback
    const marker::Any
    const on_gap::Any
    const lock::ReentrantLock
    reload::Bool
    aborted::Bool
end

# Process-wide registrations. Keep the ordered callback vector immutable
# during delivery. Browser connections come and go in bursts, so add/remove
# feeds in a set and take a snapshot only when there is a marker to send.
mutable struct _EventHub
    const lock::ReentrantLock
    const subscribers::Dict{_EventKey,Vector{Pair{Int,_EventCallback}}}
    const feeds::Dict{_EventKey,Set{EventFeed}}
    next::Int
end
const _EVENT_HUB = _EventHub(ReentrantLock(), Dict(), Dict(), 0)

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

function _event_key(service, channel)
    if service === nothing || _service_channel_owner(service, channel) === service.name
        return ("", channel)
    end
    (service.generation, channel)
end

function _event_registration_key(service, channel)
    key = _event_key(service, channel)
    if !isempty(first(key)) && !service.event_channels[String(channel)].listening
        throw(ArgumentError("service $(service.name) must declare subscribes=[:$channel] to listen to $channel"))
    end
    key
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
open [`event_feed`](@ref) receives it. The owner queues a copy independently
for each declared remote listener. Returns `:delivered` for local delivery.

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

function _event_call(callback::_EventCallback, marker)
    if callback.on_gap === nothing
        marker === nothing || Base.invokelatest(callback.marker, marker)
        return
    end
    # A slow reload must finish before the next marker. If it throws,
    # keep the flag set and try again before calling the marker callback.
    lock(callback.lock) do
        callback.aborted && return
        if marker === nothing || callback.reload
            callback.reload = true
            Base.invokelatest(callback.on_gap)
            callback.reload = false
        end
        marker === nothing || Base.invokelatest(callback.marker, marker)
    end
end

function _event_deliver(service::Union{Nothing,ServiceRuntime}, channel::Symbol,
        marker::Union{String,Nothing};
        received::Bool=false)
    key = _event_key(service, channel)
    subscribers, feeds = lock(_EVENT_HUB.lock) do
        get(_EVENT_HUB.subscribers, key, ()),
        marker === nothing ? () : collect(get(_EVENT_HUB.feeds, key, ()))
    end
    errors = 0
    for (_, f) in subscribers
        try
            # A subscriber can be registered after the HTTP worker that
            # delivers the batch started, in a newer Julia world.
            _event_call(f, marker)
        catch err
            err isa InterruptException && rethrow()
            errors += 1
            @error "An event subscriber failed" channel marker exception=(err, catch_backtrace())
        end
    end
    for feed in feeds
        _event_feed_put!(feed, marker)
    end
    service === nothing && return nothing
    resource = service.event_channels[String(channel)]
    lock(service.lock) do
        counts = _service_event_counts!(service, channel, resource.owner)
        counts.delivered += marker !== nothing
        counts.gaps += marker === nothing
        counts.received += received
        counts.subscriber_errors += errors
    end
    if service.name === resource.owner
        for peer in resource.listeners
            _service_event_enqueue!(service, peer, channel, marker)
        end
    end
    nothing
end

# Active links send their high-water marks even when there are no new
# markers. A missing last batch is then visible without another write.
const _SERVICE_EVENT_INTERVAL = 2.0
const _SERVICE_EVENT_QUIET_NS = UInt64(3 * _SERVICE_EVENT_INTERVAL * 1e9)

# Announce the owner's generation to declared listeners even before its
# first write. Other publishers join lazily, on their first publication.
function _service_event_listen!(service)
    lock(service.lock) do
        for r in service.plan.resources
            r.owner === service.name && !isempty(r.listeners) || continue
            _service_event_counts!(service, r.name, r.owner)
            for peer in r.listeners
                box = get!(_ServiceEventOutbox, service.outboxes, peer)
                get!(box.sequences, r.name, 0)
            end
            _service_event_watch!(service)
        end
    end
end

# Called under service.lock. Neither a request nor its probe override should
# be retained by the timer or a sender. The timer does not own the runtime.
function _service_event_watch!(service)
    service.accepting && service.event_timer === nothing || return
    ref = WeakRef(service)
    ScopedValues.with(_SERVICE_SCOPE => nothing, _SERVICE_PEER_OVERRIDE => nothing,
            _SERVICE_BEFORE_FORWARD_IO => nothing) do
        service.event_timer = Timer(_SERVICE_EVENT_INTERVAL; interval=_SERVICE_EVENT_INTERVAL) do t
            runtime = ref.value
            runtime === nothing ? close(t) : _service_event_tick!(runtime)
        end
    end
end

function _service_event_tick!(service)
    links = lock(service.lock) do
        service.accepting || return nothing
        for (peer, box) in service.outboxes
            isempty(box.sequences) && continue
            box.pulse = true
            _service_event_start!(service, peer, box)
        end
        collect(service.inboxes)
    end
    links === nothing && return
    for ((_, channel), inbox) in links
        # A receiver handling a batch already knows the sender is live.
        trylock(inbox.lock) || continue
        try
            if !inbox.disconnected && inbox.seen != 0 &&
                    time_ns() - inbox.seen >= _SERVICE_EVENT_QUIET_NS
                inbox.disconnected = true
                _event_deliver(service, channel, nothing)
            end
        finally
            unlock(inbox.lock)
        end
    end
end

# Called at the same commit point as the target swap. Even a switch followed
# by rollback before the next write breaks continuity at the old destination.
function _service_events_switched!(service, peer)
    box = get(service.outboxes, peer, nothing)
    box === nothing && return
    union!(box.gaps, keys(box.sequences))
    isempty(box.gaps) || _service_event_start!(service, peer, box)
end

# At most one sender per destination. Stalling one listener cannot stop
# the publisher, the local feeds, or another listener's sender.
function _service_event_start!(service, peer, box)
    box.sending && return
    box.sending = true
    _service_event_watch!(service)
    ScopedValues.with(_SERVICE_SCOPE => nothing, _SERVICE_PEER_OVERRIDE => nothing,
            _SERVICE_BEFORE_FORWARD_IO => nothing) do
        errormonitor(Threads.@spawn _service_event_sender(service, peer))
    end
end

function _service_event_enqueue!(service::ServiceRuntime, peer::Symbol, channel::Symbol,
        marker::Union{Nothing,String})
    owner = _service_channel_owner(service, channel)
    lock(service.lock) do
        counts = _service_event_counts!(service, channel, owner)
        counts.published += service.name !== owner
        box = get!(_ServiceEventOutbox, service.outboxes, peer)
        if !haskey(service.peers, peer)
            counts.dropped += 1
            counts.last_error = "no endpoint for service $peer"
            push!(box.gaps, channel)
            box.warned || @warn "Service $(service.name) has no endpoint for service $peer, which owns event channel $(repr(channel)); its events are dropped and counted"
            box.warned = true
            return :dropped
        end
        if marker === nothing
            push!(box.gaps, channel)
        elseif (channel, marker) in box.queued
            counts.coalesced += 1
            return :coalesced
        elseif length(box.pending) >= _SERVICE_EVENT_PENDING_MAX
            counts.dropped += 1
            counts.last_error = "$_SERVICE_EVENT_PENDING_MAX markers already waiting for service $peer"
            push!(box.gaps, channel)
            return :dropped
        else
            push!(box.queued, (channel, marker))
            push!(box.pending, (channel, marker, time_ns()))
        end
        _service_event_start!(service, peer, box)
        :queued
    end
end

# Allocate a sequence per channel in the batch, after coalescing. A gap
# advances by two, a pulse carries the last number without advancing it.
function _service_event_batch!(box)
    if isempty(box.pending) && isempty(box.gaps) && !box.pulse
        box.sending = false
        return nothing
    end
    events = copy(box.pending)
    sequences = box.pulse ? copy(box.sequences) : Dict{Symbol,Int}()
    for (channel, _, _) in events
        sequences[channel] = get(box.sequences, channel, 0) + 1
    end
    for channel in box.gaps
        sequences[channel] = get(box.sequences, channel, 0) + 2
    end
    merge!(box.sequences, sequences)
    empty!(box.pending)
    empty!(box.queued)
    empty!(box.gaps)
    box.pulse = false
    (; events, sequences)
end

function _service_event_sender(service::ServiceRuntime, peer::Symbol)
    finished = false
    try
        while true
            batch = lock(() -> _service_event_batch!(service.outboxes[peer]), service.lock)
            if batch === nothing
                finished = true
                return nothing
            end
            failure = try
                _service_event_post(service, peer, batch)
            catch err
                err isa InterruptException && rethrow()
                @error "Posting events to service $peer failed" exception=(err, catch_backtrace())
                sprint(showerror, err)
            end
            answered = time_ns()
            lock(service.lock) do
                if failure !== nothing
                    for channel in keys(batch.sequences)
                        service.events[channel].last_error = failure
                    end
                end
                for (channel, _, queued_at) in batch.events
                    counts = service.events[channel]
                    if failure === nothing
                        counts.forwarded += 1
                        seconds = (answered - queued_at) / 1.0e9
                        counts.total_seconds += seconds
                        counts.max_seconds = max(counts.max_seconds, seconds)
                    else
                        counts.dropped += 1
                    end
                end
            end
        end
    finally
        # An unexpected exit must not leave the outbox marked as being sent.
        finished || lock(() -> (service.outboxes[peer].sending = false), service.lock)
    end
end

# No acknowledgement can also mean the answer was lost after delivery.
# Use the ordinary forwarding path for leases, generation checks and timeouts.
function _service_event_post(service::ServiceRuntime, peer::Symbol, batch)::Union{Nothing,String}
    body = JSON.json((; destination=peer, generation=service.generation, sequences=batch.sequences,
        events=[[string(channel), marker] for (channel, marker, _) in batch.events]))
    req = HTTP.Request("POST", _SERVICE_EVENTS_PATH, ["Content-Type" => "application/json"], body)
    response = _service_forward(service, peer, req)
    response.status == 204 && return nothing
    detail = strip(first(split(String(_message_body_bytes(response)), '\n'; limit=2)))
    string("HTTP ", response.status, " from service ", peer, isempty(detail) ? "" : ": " * detail)
end

# Serialize the high-water mark, gap callback and subsequent markers for
# this one link. Never run application callbacks under the runtime lock.
function _service_event_accept!(service, caller, channel, generation, sequence, markers)
    inbox = lock(service.lock) do
        _service_event_watch!(service)
        get!(_ServiceEventInbox, service.inboxes, (caller, channel))
    end
    lock(inbox.lock) do
        target = lock(service.lock) do
            state = get(service.peers, caller, nothing)
            state === nothing ? nothing : state.current
        end
        if target !== nothing && target.generation !== nothing && target.generation != generation
            return _service_text_response(409, "Event sender generation mismatch.\n")
        end
        target_id = target === nothing ? 0 : target.id
        changed = !isempty(inbox.generation) && inbox.generation != generation
        if !changed && sequence < inbox.sequence
            return _service_text_response(409, "Stale event batch.\n")
        end
        duplicate = !changed && sequence == inbox.sequence
        switched = !isempty(inbox.generation) && inbox.target != target_id
        gap = changed || switched || inbox.disconnected ||
            (!duplicate && sequence != inbox.sequence + (isempty(markers) ? 0 : 1))
        inbox.generation = generation
        inbox.target = target_id
        inbox.sequence = sequence
        inbox.seen = time_ns()
        inbox.disconnected = false
        gap && _event_deliver(service, channel, nothing)
        duplicate && return nothing
        for marker in markers
            _event_deliver(service, channel, marker; received=true)
        end
        nothing
    end
end

function _service_receive_events(service::ServiceRuntime, req, caller::Symbol)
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
    legacy = !any(k -> haskey(data, k), ("sequences", "generation", "destination"))
    sequences = get(data, "sequences", nothing)
    generation = get(data, "generation", nothing)
    grouped = Dict{Symbol,Vector{String}}()
    if !legacy
        # A misrouted relay must never enter the owner's publication path.
        get(data, "destination", nothing) == String(service.name) && caller !== service.name ||
            return _service_text_response(409, "Wrong event destination.\n")
        sequences isa AbstractDict && generation isa AbstractString &&
            0 < ncodeunits(generation) <= 128 ||
            return _service_text_response(400, "Expected event sequences and generation.\n")
        for (name, sequence) in sequences
            sequence isa Integer && !(sequence isa Bool) && 0 <= sequence < typemax(Int) ||
                return _service_text_response(400, "Invalid event sequence.\n")
            resource = get(service.event_channels, name, nothing)
            resource === nothing && return _service_text_response(400, "Unknown event channel.\n")
            # Only the owner may relay markers, and only to a declared listener.
            resource.owner === service.name ||
                (resource.owner === caller && resource.listening) ||
                return _service_text_response(409, "Unexpected event channel or sender.\n")
            grouped[resource.name] = String[]
        end
    elseif lock(() -> haskey(service.peers, caller) &&
            service.peers[caller].current.generation !== nothing, service.lock)
        return _service_text_response(409, "A pinned event sender must supply its generation.\n")
    end
    for event in events
        event isa AbstractVector && length(event) == 2 && all(x -> x isa AbstractString, event) ||
            return _service_text_response(400, "Each event is a [channel, marker] pair of strings.\n")
        # Compare names, so request data is never interned as a Symbol.
        resource = get(service.event_channels, event[1], nothing)
        resource === nothing && return _service_text_response(400, "Unknown event channel.\n")
        if legacy
            resource.owner === service.name ||
                return _service_text_response(409, "Only an owner accepts unsequenced events.\n")
        elseif !haskey(grouped, resource.name) || iszero(sequences[event[1]])
            return _service_text_response(400, "Missing event sequence.\n")
        end
        marker = try
            _event_marker(event[2])
        catch err
            err isa ArgumentError || rethrow()
            return _service_text_response(400, sprint(showerror, err) * "\n")
        end
        push!(get!(Vector{String}, grouped, resource.name), marker)
    end
    for (channel, markers) in grouped
        if legacy
            # A pre-sequence publisher supplies no continuity evidence.
            _event_deliver(service, channel, nothing)
            for marker in markers
                _event_deliver(service, channel, marker; received=true)
            end
        else
            refusal = _service_event_accept!(service, caller, channel, generation,
                sequences[String(channel)], markers)
            refusal === nothing || return refusal
        end
    end
    HTTP.Response(204)
end

"""
    subscribe_events(f, channel; on_gap=nothing) -> EventSubscription
    subscribe_events(f, runtime, channel; on_gap=nothing) -> EventSubscription

Call `f(marker)` for each marker this process delivers on `channel`, before any
[`event_feed`](@ref) receives it, so a reader the marker wakes finds what `f`
prepared (for example a bumped cache generation). Subscribers run in
registration order, in the delivering task, and may run concurrently for
different markers. One that throws is logged and counted as a
`subscriber_errors` event count, and delivery continues. `close(subscription)`
removes it.

Registration is process-wide for local owners and unsplit applications. Other
services declare `subscribes=[channel]` in their slice or manifest, and receive
the owner's markers on that runtime. Without `runtime`, the calling request's
runtime or [`default_service_runtime`](@ref) is checked.

Pass `on_gap=reload` to call `reload()` synchronously at registration and
after a possible break in delivery, before subsequent markers. For that
subscription calls are serialized. A failed initial reload aborts registration.
Later reload failures are logged and counted, and the next marker attempts
the reload again. A gap does not enqueue a marker on browser feeds.
"""
subscribe_events(f, channel; kwargs...) = subscribe_events(f, _event_runtime(), channel; kwargs...)

function subscribe_events(f, service::Union{Nothing,ServiceRuntime}, channel; on_gap=nothing)
    channel = Symbol(channel)
    key = _event_registration_key(service, channel)
    callback = _EventCallback(f, on_gap, ReentrantLock(), false, false)
    lock(callback.lock) do
        sub = lock(_EVENT_HUB.lock) do
            id = (_EVENT_HUB.next += 1)
            current = get(_EVENT_HUB.subscribers, key, Pair{Int,_EventCallback}[])
            _EVENT_HUB.subscribers[key] = [current; id => callback]
            EventSubscription(channel, id, key)
        end
        try
            on_gap === nothing || _event_call(callback, nothing)
        catch
            # A concurrent delivery may already have copied the registration
            # and be waiting for this lock. It must skip a failed registration.
            callback.aborted = true
            close(sub)
            rethrow()
        end
        sub
    end
end

function Base.close(subscription::EventSubscription)
    lock(_EVENT_HUB.lock) do
        current = get(_EVENT_HUB.subscribers, subscription.key, nothing)
        current === nothing && return
        rest = filter(p -> first(p) != subscription.id, current)
        isempty(rest) ? delete!(_EVENT_HUB.subscribers, subscription.key) :
            (_EVENT_HUB.subscribers[subscription.key] = rest)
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
    key = _event_registration_key(service, channel)
    feed = EventFeed(channel, key, Threads.Condition(), String[], Set{String}(), false)
    lock(_EVENT_HUB.lock) do
        push!(get!(Set{EventFeed}, _EVENT_HUB.feeds, key), feed)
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
        current = get(_EVENT_HUB.feeds, feed.key, nothing)
        current === nothing && return
        delete!(current, feed)
        isempty(current) && delete!(_EVENT_HUB.feeds, feed.key)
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
        Dict(channel => (length(get(_EVENT_HUB.subscribers, _event_key(service, channel), ())),
                         length(get(_EVENT_HUB.feeds, _event_key(service, channel), ())))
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
            dropped=c.dropped, gaps=c.gaps, subscriber_errors=c.subscriber_errors,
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
        (!haskey(event, "gaps") || (event["gaps"] isa Integer &&
            !(event["gaps"] isa Bool) && event["gaps"] >= 0)) &&
        all(k -> get(event, k, nothing) isa Integer && !(event[k] isa Bool) && event[k] >= 0,
            _SERVICE_EVENT_COUNT_KEYS) &&
        (latency = get(event, "latency", nothing); latency isa AbstractDict &&
            all(k -> haskey(latency, k) && _service_optional_number(latency[k]), ("mean_seconds", "max_seconds"))) &&
        haskey(event, "last_error") && (event["last_error"] === nothing || event["last_error"] isa AbstractString)
end
