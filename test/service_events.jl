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
        foreach(drain_service!, (owner, writer))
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
        foreach(drain_service!, (owner_a, owner_b, writer))
        close(server_a)
        close(server_b)
    end
end

@testitem "remote listeners validate sender, sequence and generation before delivery" setup=[HTMXOTestImports] tags=[:unit] begin
    import JSON
    @htmx struct EventReceiver
        @get status() = "ok"
    end
    plan = service_plan(EventReceiver, [
        ServiceSlice(:hub; owns=[:ev_news, :ev_other]),
        ServiceSlice(:sink; routes=[:status], subscribes=[:ev_news]),
        ServiceSlice(:writer),
    ]; resources=[:ev_news => [], :ev_other => []])
    sink = ServiceRuntime(plan, :sink, EventReceiver(); token="secret", contract="c")
    # Drive a fixed sequence without the wall-clock watchdog. As in the
    # process fixture, draining still accepts authenticated event batches.
    @test drain_service!(sink)
    state = String[]
    feed = event_feed(sink, :ev_news)
    @test_throws ErrorException subscribe_events(identity, sink, :ev_news; on_gap=() -> error("initial"))
    sub = subscribe_events(sink, :ev_news; on_gap=() -> push!(state, "reload")) do marker
        push!(state, isready(feed) ? "early feed" : marker)
    end
    function post(n, markers...; generation="a", caller="hub", token="secret", destination="sink",
            contract="c", sequences=Dict("ev_news" => n))
        headers = ["X-HTMXO-Service-Token" => token, "X-HTMXO-Service-Contract" => contract,
            "X-HTMXO-Service-Caller" => caller, "X-HTMXO-Service-Audience" => "private"]
        body = JSON.json((; destination, sequences, generation, events=[["ev_news", m] for m in markers]))
        sink(HTTP.Request("POST", HTMXObjects._SERVICE_EVENTS_PATH, headers, body)).status
    end
    try
        @test state == ["reload"]
        @test post(1, "denied"; token="other") == 403
        @test post(1, "denied"; contract="other") == 409
        @test post(1, "denied"; caller="writer") == 409
        @test post(1, "denied"; destination="writer") == 409
        @test post(1, "denied"; sequences=Dict("ev_news" => 1, "ev_other" => 1)) == 409
        @test post(1, "bad"; sequences=Dict()) == 400
        @test post(true, "bad") == 400
        @test post(0, "bad") == 400
        @test post(1, "valid", "") == 400
        @test post(1, "first") == 204
        @test take_events!(feed; timeout=0) == ["first"]
        @test post(1, "duplicate") == 204
        @test post(1) == 204 # quiet pulse
        @test state == ["reload", "first"]
        @test post(3, "third") == 204
        @test state[end-1:end] == ["reload", "third"]
        @test take_events!(feed; timeout=0) == ["third"]
        @test post(2, "late") == 409
        @test post(4) == 204 # missing final batch discovered by an idle pulse
        @test post(4) == 204
        @test post(1, "replacement"; generation="b") == 204
        @test state == ["reload", "first", "reload", "third", "reload", "reload", "replacement"]
        @test take_events!(feed; timeout=0) == ["replacement"]
        record = only(service_observations(sink).snapshot.events)
        @test (record.gaps, record.received, record.subscribers, record.feeds) == (3, 3, 1, 1)
        close(sub)
        close(feed)
        @test post(2, "closed"; generation="b") == 204
        @test last(state) == "replacement" && !isopen(feed)
        @test only(service_observations(sink).snapshot.events).subscribers == 0

        # A failed reload must not let a later marker run on stale state.
        attempts = Ref(0)
        function reload()
            attempts[] += 1
            attempts[] in (2, 3) && error("cannot reload")
        end
        retried = String[]
        retrying = subscribe_events(m -> push!(retried, m), sink, :ev_news; on_gap=reload)
        try
            @test_logs (:error, r"An event subscriber failed") post(4; generation="b")
            @test_logs (:error, r"An event subscriber failed") post(5, "blocked"; generation="b")
            @test isempty(retried)
            @test post(6, "recovered"; generation="b") == 204
            @test attempts[] == 4 && retried == ["recovered"]
            @test only(service_observations(sink).snapshot.events).subscriber_errors == 2
        finally
            close(retrying)
        end
    finally
        close(sub)
        close(feed)
        drain_service!(sink)
    end
    @test sink.event_timer === nothing
end

@testitem "a slow listener does not hold another listener or the publisher" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:unit, :server] begin
    import JSON
    @htmx struct FanoutEvents
        @get status() = "ok"
    end
    plan = service_plan(FanoutEvents, [
        ServiceSlice(:source; routes=[:status], owns=[:ev_fanout]),
        ServiceSlice(:writer; routes=[:status]),
        ServiceSlice(:fast; routes=[:status], subscribes=[:ev_fanout]),
        ServiceSlice(:slow; routes=[:status], subscribes=[:ev_fanout]),
    ]; resources=[:ev_fanout => []])
    runtime(name; endpoints=Dict(), middleware=[]) = ServiceRuntime(plan, name, FanoutEvents();
        endpoints, middleware, token="s", contract="v", request_timeout=120)
    url(port) = "http://127.0.0.1:$port"
    fast, slow, spare = runtime(:fast), runtime(:slow), runtime(:fast)
    fast_port, slow_port, source_port = free_port(), free_port(), free_port()
    # Refuse the last write but allow its sender's quiet heartbeat through.
    refuse_one = next -> req -> begin
        if req.target == HTMXObjects._SERVICE_EVENTS_PATH
            batch = JSON.parse(String(copy(HTMXObjects._request_body_bytes(req))))
            any(e -> e[2] == "lost", batch["events"]) && return HTTP.Response(503)
        end
        next(req)
    end
    source = runtime(:source; endpoints=Dict(:fast => url(fast_port), :slow => url(slow_port)),
        middleware=[refuse_one])
    writer = runtime(:writer; endpoints=Dict(:source => url(source_port)))
    start(s, port) = serve(s; port, async=true, access_log=nothing, operation_log=nothing,
        runtime_tracking=false)
    servers = Any[]
    local_feed = event_feed(source, :ev_fanout)
    fast_feed = event_feed(fast, :ev_fanout)
    spare_feed = event_feed(spare, :ev_fanout)
    slow_feed = event_feed(slow, :ev_fanout)
    entered, release = Channel{Nothing}(1), Base.Event()
    slow_sub = subscribe_events(slow, :ev_fanout) do marker
        marker == "hold" && (put!(entered, nothing); wait(release))
    end
    gaps = Threads.Atomic{Int}(0)
    fast_sub = subscribe_events(identity, fast, :ev_fanout;
        on_gap=() -> Threads.atomic_add!(gaps, 1))
    events(s) = only(service_observations(s).snapshot.events)
    try
        push!(servers, start(fast, fast_port))
        push!(servers, start(slow, slow_port))
        push!(servers, start(source, source_port))
        @test publish_event!(writer, :ev_fanout, "hold") == :queued
        @test timedwait(() -> isready(entered), 90; pollint=0.05) == :ok
        @test take_events!(local_feed; timeout=30) == ["hold"]
        @test take_events!(fast_feed; timeout=30) == ["hold"]
        @test !isready(slow_feed)
        @test timedwait(() -> events(writer).forwarded == 1, 30) == :ok
        lock(source.lock) do
            for _ in 1:2
                @test publish_event!(source, :ev_fanout, "same") == :delivered
            end
        end
        @test take_events!(fast_feed; timeout=30) == ["same"]
        @test !isready(slow_feed)
        @test events(source).coalesced == 2
        @test events(source).dropped == 0
        notify(release)
        @test timedwait(() -> events(source).forwarded == 4, 60) == :ok
        @test take_events!(slow_feed; timeout=30) == ["hold", "same"]
        before = gaps[]
        previous = events(source).gaps
        @test publish_event!(writer, :ev_fanout, "lost") == :queued
        @test timedwait(() -> events(writer).dropped == 1, 60) == :ok
        @test timedwait(() -> events(source).gaps > previous && gaps[] > before, 60) == :ok
        @test events(source).received == 1
        @test !isready(fast_feed) && !isready(slow_feed)
        # The publisher stops without a final write. Its owner notices
        # silence and propagates the discontinuity to listening peers.
        before = gaps[]
        previous = events(source).gaps
        @test drain_service!(writer)
        @test timedwait(() -> events(source).gaps > previous && gaps[] > before, 60; pollint=0.05) == :ok
        @test !isready(fast_feed)
        @test publish_event!(source, :ev_fanout, "after") == :delivered
        @test take_events!(fast_feed; timeout=30) == ["after"]
        # Route through a new listener process generation and then roll
        # back. The previous listener must reload even without another write.
        spare_port = free_port()
        push!(servers, start(spare, spare_port))
        @test switch_service_peer!(source, :fast, url(spare_port); timeout=60).switched
        @test publish_event!(source, :ev_fanout, "on spare") == :delivered
        @test take_events!(spare_feed; timeout=30) == ["on spare"]
        @test !isready(fast_feed)
        before = gaps[]
        @test switch_service_peer!(source, :fast, url(fast_port);
            expected_generation=spare.generation, timeout=60).switched
        @test timedwait(() -> gaps[] > before, 30) == :ok
        @test publish_event!(source, :ev_fanout, "back") == :delivered
        @test take_events!(fast_feed; timeout=30) == ["back"]
        @test !isready(spare_feed)
        # The receiver also honors a switch pin on the sending peer.
        @test switch_service_peer!(fast, :source, url(source_port); timeout=60).switched
        headers = ["X-HTMXO-Service-Token" => "s", "X-HTMXO-Service-Contract" => "v",
            "X-HTMXO-Service-Caller" => "source", "X-HTMXO-Service-Audience" => "private"]
        old = JSON.json((; generation="previous", destination="fast",
            sequences=Dict("ev_fanout" => 1), events=[["ev_fanout", "late"]]))
        @test fast(HTTP.Request("POST", HTMXObjects._SERVICE_EVENTS_PATH, headers, old)).status == 409
        @test !isready(fast_feed)
        @test publish_event!(source, :ev_fanout, "live") == :delivered
        @test take_events!(fast_feed; timeout=30) == ["live"]
    finally
        notify(release)
        foreach(close, (slow_sub, fast_sub, fast_feed, spare_feed, slow_feed, local_feed))
        foreach(drain_service!, (writer, source, fast, slow, spare))
        @test all(rt -> rt.event_timer === nothing, (writer, source, fast, slow, spare))
        foreach(close, servers)
    end
end
