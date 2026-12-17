using TestItemRunner

# Event channels are process-wide registrations, so each item uses its own
# channel names and closes its feeds and subscriptions.

@testitem "events deliver in this process: subscribers before feeds, coalescing feeds, timeouts" setup=[HTMXOTestImports] tags=[:unit] begin
    previous = default_service_runtime()
    default_service_runtime!(nothing)
    feed = event_feed(:ev_unsplit)
    order = Int[]
    seen = Tuple{String,Bool}[]
    first_sub = subscribe_events(:ev_unsplit) do marker
        push!(order, 1)
        # The feed gets a marker only after every subscriber ran.
        push!(seen, (marker, isready(feed)))
    end
    second_sub = subscribe_events(_ -> push!(order, 2), :ev_unsplit)
    try
        @test sprint(show, feed) == "EventFeed(:ev_unsplit, 0 pending)"
        @test publish_event!(:ev_unsplit, "a") === :delivered
        @test seen == [("a", false)]
        @test order == [1, 2]
        @test isready(feed)
        @test publish_event!(:ev_unsplit, "a") === :delivered
        @test publish_event!("ev_unsplit", SubString("b!", 1, 1)) === :delivered
        @test sprint(show, feed) == "EventFeed(:ev_unsplit, 2 pending)"
        # A waiting marker is not queued again; a later one is.
        @test take_events!(feed; timeout=0) == ["a", "b"]
        @test length(seen) == 3
        @test take_events!(feed; timeout=0.05) == String[]
        @test take_events!(feed; timeout=0) == String[]

        # A waiting take wakes for a marker delivered from another task.
        waiting = Threads.@spawn take_events!(feed; timeout=30)
        sleep(0.05)
        publish_event!(:ev_unsplit, "c")
        @test fetch(waiting) == ["c"]

        # A failing subscriber is logged; later subscribers and feeds still run.
        failing = subscribe_events(_ -> error("subscriber broke"), :ev_unsplit)
        @test_logs (:error, r"An event subscriber failed") match_mode=:any publish_event!(:ev_unsplit, "d")
        @test order[end] == 2
        @test take_events!(feed; timeout=0) == ["d"]
        close(failing)

        close(second_sub)
        publish_event!(:ev_unsplit, "e")
        @test order[end] == 1
        @test take_events!(feed; timeout=0) == ["e"]

        @test_throws ArgumentError publish_event!(:ev_unsplit, "")
        @test_throws ArgumentError publish_event!(:ev_unsplit, "x"^4097)
        @test_throws ArgumentError publish_event!(:ev_unsplit, 1)
        @test_throws ArgumentError take_events!(feed; timeout=-1)

        other = event_feed(:ev_unsplit)
        waiting = Threads.@spawn take_events!(feed; timeout=30)
        close(feed)
        @test fetch(waiting) === nothing
        @test !isopen(feed)
        @test take_events!(feed) === nothing
        @test sprint(show, feed) == "EventFeed(:ev_unsplit, closed)"
        publish_event!(:ev_unsplit, "f")
        @test take_events!(other; timeout=0) == ["f"]
        publish_event!(:ev_unsplit, "g")
        close(other)
        @test !isready(other) && take_events!(other) === nothing
    finally
        close(first_sub)
        close(second_sub)
        close(feed)
        default_service_runtime!(previous)
    end
end

@testitem "a service runtime delivers events on channels it owns and refuses subscriptions elsewhere" setup=[HTMXOTestImports] tags=[:unit] begin
    @htmx struct EventsLocal
        @get feed() = "feed"
        @get poke(; marker::String="r") = (publish_event!(:ev_local, marker); "ok")
    end
    plan = service_plan(EventsLocal, [
        ServiceSlice(:reader; routes=[:feed, :poke], owns=[:ev_local]),
        ServiceSlice(:writer; routes=[:poke], owns=[:ev_local_w]),
    ]; resources=[:ev_local => [:feed], :ev_local_w => []])
    owner = ServiceRuntime(plan, :reader, EventsLocal(); token="t", contract="v1")
    writer = ServiceRuntime(plan, :writer, EventsLocal(); token="t", contract="v1",
        endpoints=Dict(:reader => "http://127.0.0.1:9"))
    previous = default_service_runtime()
    @test_throws ArgumentError subscribe_events(identity, writer, :ev_local)
    @test_throws ArgumentError event_feed(writer, :ev_local)
    @test_throws ArgumentError publish_event!(owner, :ev_unknown, "x")
    @test_throws ArgumentError event_feed(owner, :ev_unknown)
    feed = event_feed(owner, :ev_local)
    seen = String[]
    sub = subscribe_events(m -> push!(seen, m), owner, :ev_local)
    try
        @test publish_event!(owner, :ev_local, "direct") === :delivered
        default_service_runtime!(owner)
        @test publish_event!(:ev_local, "default") === :delivered
        # Without a runtime argument, the default runtime is checked too.
        default_service_runtime!(writer)
        @test_throws ArgumentError event_feed(:ev_local)
        # Inside a request, its runtime publishes, not the default one.
        @test owner(HTTP.Request("GET", "/poke?marker=scoped")).status == 200
        @test take_events!(feed; timeout=0) == ["direct", "default", "scoped"]
        @test seen == ["direct", "default", "scoped"]
        record = only(service_observations(owner).snapshot.events)
        @test record.channel === :ev_local && record.owner === :reader
        @test (record.published, record.delivered, record.received, record.forwarded) == (3, 3, 0, 0)
        @test (record.subscribers, record.feeds, record.pending) == (1, 1, 0)
        @test record.latency.mean_seconds === nothing && record.last_error === nothing
        failing = subscribe_events(_ -> error("subscriber broke"), owner, :ev_local)
        after = subscribe_events(m -> push!(seen, "after:$m"), owner, :ev_local)
        try
            @test_logs (:error, r"An event subscriber failed") publish_event!(owner, :ev_local, "d")
            @test seen[end-1:end] == ["d", "after:d"]
            @test take_events!(feed; timeout=0) == ["d"]
            @test only(service_observations(owner).snapshot.events).subscriber_errors == 1
        finally
            close(failing)
            close(after)
        end
    finally
        close(sub)
        close(feed)
        default_service_runtime!(previous)
    end
end

@testitem "events cross services: batches reach the owner's subscribers before its feeds and coalesce while waiting" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:unit, :server] begin
    import JSON
    @htmx struct EventsCross
        @get feed() = "feed"
        @get status() = "ok"
    end
    plan = service_plan(EventsCross, [
        ServiceSlice(:reader; routes=[:feed, :status], owns=[:ev_cross]),
        ServiceSlice(:writer; routes=[:status], owns=[:ev_cross_w]),
    ]; resources=[:ev_cross => [:feed], :ev_cross_w => []])
    owner = ServiceRuntime(plan, :reader, EventsCross(); token="secret", contract="v1")
    port = free_port()
    server = serve(owner; port, async=true, access_log=nothing, operation_log=nothing,
        runtime_tracking=false)
    writer = ServiceRuntime(plan, :writer, EventsCross(); token="secret", contract="v1",
        endpoints=Dict(:reader => "http://127.0.0.1:$port"))
    feed = event_feed(owner, :ev_cross)
    entered, release = Channel{Nothing}(1), Base.Event()
    seen = String[]
    # Register after starting the HTTP server. The worker must be able to
    # call a subscriber defined after the worker's own task was created.
    sub = subscribe_events(owner, :ev_cross) do marker
        push!(seen, marker)
        marker == "hold" && (put!(entered, nothing); wait(release))
    end
    events(runtime) = only(service_observations(runtime).snapshot.events)
    try
        @test publish_event!(writer, :ev_cross, "hold") === :queued
        timedwait(() -> isready(entered) || events(writer).dropped > 0 ||
            events(writer).forwarded > 0, 60; pollint=0.02)
        isready(entered) || error("subscriber never entered: $(events(writer)), $(service_observations(owner).snapshot.events)")
        # The first batch is held in the owner's subscriber; later markers wait,
        # and identical ones coalesce.
        @test publish_event!(writer, :ev_cross, "x") === :queued
        @test publish_event!(writer, :ev_cross, "x") === :coalesced
        @test publish_event!(writer, :ev_cross, "x") === :coalesced
        @test publish_event!(writer, :ev_cross, "y") === :queued
        @test events(writer).pending == 2
        @test !isready(feed)
        notify(release)
        taken = String[]
        @test timedwait(() -> (append!(taken, something(take_events!(feed; timeout=0.05), String[]));
            length(taken) == 3), 30; pollint=0.01) === :ok
        @test taken == ["hold", "x", "y"]
        @test seen == ["hold", "x", "y"]
        @test timedwait(() -> events(writer).pending == 0 && events(writer).forwarded == 3, 30; pollint=0.01) === :ok
        w = events(writer)
        @test w.owner === :reader
        @test (w.published, w.forwarded, w.coalesced, w.dropped, w.delivered) == (5, 3, 2, 0, 0)
        @test w.latency.mean_seconds isa Float64 && w.latency.max_seconds >= w.latency.mean_seconds
        @test w.last_error === nothing
        o = events(owner)
        @test (o.delivered, o.received, o.published) == (3, 3, 0)
        # Remote observers validate the new records.
        snapshot = JSON.parse(HTMXObjects._schema_json(service_observations(writer).snapshot))
        @test HTMXObjects._service_valid_snapshot(snapshot)
        only(snapshot["events"])["pending"] = -1
        @test !HTMXObjects._service_valid_snapshot(snapshot)
        delete!(snapshot, "events")
        @test HTMXObjects._service_valid_snapshot(snapshot)
        page = sprint(show, MIME"text/html"(), service_topology_view(plan;
            observations=[service_observations(writer), service_observations(owner)]))
        @test occursin("Events", page) && occursin("ev_cross", page) && occursin("3 from peers", page)

        # The owner refuses what it must not deliver.
        url = "http://127.0.0.1:$port/__htmxobjects/services/events"
        auth = ["X-HTMXO-Service-Token" => "secret", "X-HTMXO-Service-Contract" => "v1",
            "X-HTMXO-Service-Caller" => "writer", "X-HTMXO-Service-Audience" => "private"]
        post(body; headers=auth) = HTTP.request("POST", url, headers, body;
            status_exception=false, retry=false)
        @test post(JSON.json(Dict("events" => [["ev_cross", "z"]])); headers=auth[2:end]).status == 403
        # A bad second event invalidates the batch before the first can run.
        @test post(JSON.json(Dict("events" => [["ev_cross", "first"], ["ev_cross_w", "z"]]))).status == 409
        @test post(JSON.json(Dict("events" => [["ev_nope", "z"]]))).status == 400
        @test post(JSON.json(Dict("events" => [["ev_cross", ""]]))).status == 400
        @test post("not json").status == 400
        @test HTTP.request("GET", url, auth; status_exception=false, retry=false).status == 405
        @test !isready(feed)
        @test post(JSON.json(Dict("events" => [["ev_cross", "direct"]]))).status == 204
        @test take_events!(feed; timeout=0) == ["direct"]

        # A request handed to the runtime directly can have a string body.
        body = JSON.json(Dict("events" => [["ev_cross", "in-process"]]))
        request = HTTP.Request("POST", "/__htmxobjects/services/events", copy(auth), body)
        @test owner(request).status == 204
        @test take_events!(feed; timeout=0) == ["in-process"]
        @test String(HTMXObjects._request_body_bytes(request)) == body
    finally
        notify(release)
        close(sub)
        close(feed)
        close(server)
    end
end

@testitem "events follow a peer switch and count a drop when the owner is gone" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:unit, :server] begin
    @htmx struct EventsSwitch
        @get feed() = "feed"
        @get status() = "ok"
    end
    plan = service_plan(EventsSwitch, [
        ServiceSlice(:reader; routes=[:feed, :status], owns=[:ev_switch]),
        ServiceSlice(:writer; routes=[:status]),
    ]; resources=[:ev_switch => [:feed]])
    port_a, port_b = free_port(), free_port()
    owner_a = ServiceRuntime(plan, :reader, EventsSwitch(); token="secret", contract="v1")
    owner_b = ServiceRuntime(plan, :reader, EventsSwitch(); token="secret", contract="v1")
    server_a = serve(owner_a; port=port_a, async=true, access_log=nothing, operation_log=nothing,
        runtime_tracking=false)
    server_b = serve(owner_b; port=port_b, async=true, access_log=nothing, operation_log=nothing,
        runtime_tracking=false)
    writer = ServiceRuntime(plan, :writer, EventsSwitch(); token="secret", contract="v1",
        endpoints=Dict(:reader => "http://127.0.0.1:$port_a"))
    received(runtime) = (e = service_observations(runtime).snapshot.events;
        isempty(e) ? 0 : only(e).received)
    events(runtime) = only(service_observations(runtime).snapshot.events)
    stop = Threads.Atomic{Bool}(false)
    published = Threads.Atomic{Int}(0)
    publisher = Threads.@spawn begin
        while !stop[]
            publish_event!(writer, :ev_switch, "m$(published[] + 1)")
            Threads.atomic_add!(published, 1)
            sleep(0.002)
        end
    end
    try
        @test timedwait(() -> received(owner_a) >= 5, 30; pollint=0.01) === :ok
        switched = switch_service_peer!(writer, :reader, "http://127.0.0.1:$port_b"; timeout=30)
        @test switched.switched
        @test timedwait(() -> received(owner_b) >= 5, 30; pollint=0.01) === :ok
        stop[] = true
        wait(publisher)
        @test timedwait(() -> events(writer).pending == 0 &&
            events(writer).forwarded + events(writer).dropped == published[], 30; pollint=0.01) === :ok
        w = events(writer)
        # Distinct markers: none coalesce, and every one is delivered once.
        @test w.published == published[]
        @test w.coalesced == 0 && w.dropped == 0
        @test received(owner_a) + received(owner_b) == w.forwarded == published[]
        before_switch = received(owner_a)
        publish_event!(writer, :ev_switch, "after")
        @test timedwait(() -> events(writer).forwarded == published[] + 1, 30; pollint=0.01) === :ok
        @test received(owner_a) == before_switch

        # The owner is gone: the batch is dropped and counted, with its error.
        close(server_b)
        @test publish_event!(writer, :ev_switch, "gone") === :queued
        @test timedwait(() -> events(writer).dropped == 1, 60; pollint=0.02) === :ok
        w = events(writer)
        @test w.pending == 0
        @test startswith(something(w.last_error, ""), "HTTP 502 from service reader: Service reader is unavailable")

        # Keep the sender from taking this batch until the outbox is full.
        # The documented bound applies to distinct waiting markers per owner.
        lock(writer.lock) do
            @test all(i -> publish_event!(writer, :ev_switch, "batch:$i") === :queued, 1:10_000)
            @test publish_event!(writer, :ev_switch, "batch:1") === :coalesced
            @test publish_event!(writer, :ev_switch, "overflow") === :dropped
            @test events(writer).pending == 10_000
            @test events(writer).dropped == 2
        end
        @test timedwait(() -> events(writer).dropped == 10_002, 60; pollint=0.02) === :ok
        @test events(writer).pending == 0

        # No endpoint at all: dropped at once, and warned about once.
        lonely = ServiceRuntime(plan, :writer, EventsSwitch(); token="secret", contract="v1")
        @test (@test_logs (:warn, r"no endpoint for service reader") publish_event!(lonely, :ev_switch, "z")) === :dropped
        @test (@test_logs publish_event!(lonely, :ev_switch, "z")) === :dropped
        l = events(lonely)
        @test (l.published, l.dropped, l.last_error) == (2, 2, "no endpoint for service reader")
    finally
        stop[] = true
        wait(publisher)
        close(server_a)
        close(server_b)
    end
end
