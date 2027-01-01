using TestItemRunner

@testmodule OperationPollCapacityFixtures begin
    using HTMXObjects, HTTP, Logging
    import HTMXObjects: h
    import Test

    export ManyPollersApp, reset_many_pollers!, release_many_pollers!,
        many_poller_runs, many_poller_counts, hx_get, body_text, running,
        poll_url, with_oplog_records

    const mp_lock = ReentrantLock()
    const mp_gate = Ref{Base.Event}(Base.Event())
    const mp_runs = Dict{Int,Int}()

    function reset_many_pollers!()
        lock(mp_lock) do
            notify(mp_gate[])
            mp_gate[] = Base.Event()
            empty!(mp_runs)
        end
        HTMXObjects._clear_operation_polls!()
        nothing
    end

    release_many_pollers!() = lock(() -> notify(mp_gate[]), mp_lock)
    many_poller_runs(k::Int) = lock(() -> get(mp_runs, k, 0), mp_lock)
    many_poller_counts() = lock(() -> copy(mp_runs), mp_lock)

    function compute_output(k::Int)
        gate = lock(mp_lock) do
            mp_runs[k] = get(mp_runs, k, 0) + 1
            mp_gate[]
        end
        wait(gate)
        h.p("output-$k")
    end

    @htmx struct ManyPollersApp
        "Compute one report output"
        @queued @get report_output(; output::Int) = compute_output(output)
    end

    const hx_headers = ["HX-Request" => "true"]
    hx_get(target) = dispatch(:GET, target; headers=hx_headers)
    body_text(response) = String(HTMXObjects._message_body_bytes(response))
    running(body) = contains(body, "hx-trigger=\"every ")

    function poll_url(body)
        found = match(Regex("hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\""), body)
        found === nothing && error("no poll URL in response:\n" * body)
        replace(only(found.captures), "&amp;" => "&")
    end

    function with_oplog_records(f)
        records = HTMXObjects.OperationRecord[]
        format = (io, record) -> begin
            push!(records, record)
            HTMXObjects._default_operation_log(io, record)
        end
        logger = Test.TestLogger()
        previous = HTMXObjects.OPERATION_LOG[]
        HTMXObjects.OPERATION_LOG[] = format
        try
            with_logger(() -> f(records), logger)
        finally
            HTMXObjects.OPERATION_LOG[] = previous
        end
        records, logger
    end
end

@testitem "332 simultaneous @queued @get pollers complete once each without eviction thrashing" setup=[OperationPollCapacityFixtures] tags=[:integration, :semantic] begin
    using HTMXObjects, HTTP, Treebars, Test

    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing
    reset_many_pollers!()
    route!(ManyPollersApp();
           operation_policy=OperationPolicy(:auto; grace_period=0.0))
    n = 332
    try
        records, _ = with_oplog_records() do records
            # Start all 332 distinct `@queued @get` outputs before polling any of them,
            # reproducing Bruno's observed C-QTc report (332 outputs > 256 soft limit).
            urls = String[]
            for k in 1:n
                resp = hx_get("/report_output?output=$k")
                @test resp.status == 200
                body = body_text(resp)
                @test running(body)
                push!(urls, poll_url(body))
            end

            # Every one of the 332 live operations stays retained — zero evictions.
            @test length(HTMXObjects._operation_poll_snapshot()) == n
            @test isempty(records)

            # All 332 computations finish before the browser collects their answers.
            release_many_pollers!()
            @test timedwait(() -> begin
                counts = many_poller_counts()
                length(counts) == n && all(==(1), values(counts))
            end, 30.0; pollint=0.02) === :ok
            @test timedwait(() -> all(e -> HTMXObjects._operation_entry_finished(e),
                                      values(HTMXObjects._operation_poll_snapshot())),
                            30.0; pollint=0.02) === :ok

            # Poll all 332 in turn: every single one receives its 286 terminal on
            # the first poll, with zero heals/recomputations.
            for k in 1:n
                resp = hx_get(urls[k])
                @test resp.status == 286
                body = body_text(resp)
                @test !running(body)
                @test contains(body, "output-$k")
            end
        end

        @test isempty(HTMXObjects._operation_poll_snapshot())
        @test HTMXObjects._operation_poll_sweep_timer[] === nothing
        @test all(k -> many_poller_runs(k) == 1, 1:n)
        @test length(records) == n
        @test count(r -> r.outcome === :ok, records) == n
        @test count(r -> r.outcome === :evicted, records) == 0
    finally
        reset_many_pollers!()
    end
end

@testitem "two-tier operation poll retention preserves active entries, evicts stale entries above 256, and sweeps idle state" setup=[OperationPollCapacityFixtures] tags=[:unit] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: _OperationPollEntry, _OPERATION_POLL_LIMIT,
        _OPERATION_POLL_TTL, _OPERATION_POLL_IDLE_EVICT,
        _OPERATION_POLL_PRESTART_IDLE_EVICT, _clear_operation_polls!,
        _lookup_operation_poll, _operation_poll_now, _operation_poll_snapshot,
        _operation_poll_sweep_once!, _prestart_live_count,
        _retain_operation_poll!

    _clear_operation_polls!()
    request = HTTP.Request("GET", "/tier")
    make_entry(token, t; prestarted=false) = begin
        e = _OperationPollEntry(token, (; token), nothing, (), (;),
            nothing, nothing, request, t, t)
        e.prestarted = prestarted
        e
    end

    try
        records, _ = with_oplog_records() do records
            t0 = _operation_poll_now()

            # 1. Below soft limit (256), entries idle >120 s but <600 s stay
            # alive (backgrounded browser tabs keep the full 10-minute TTL).
            for i in 1:10
                _retain_operation_poll!(make_entry("bg-$i", t0 + i * 1e-3);
                                        now=t0 + i * 1e-3)
            end
            @test HTMXObjects._operation_poll_sweep_timer[] !== nothing
            t_mid = t0 + _OPERATION_POLL_IDLE_EVICT + 180.0 # 300 s (< 600 s)
            swept_mid = _operation_poll_sweep_once!(; now=t_mid)
            @test swept_mid == (; abandoned=0, evicted=0)
            @test length(_operation_poll_snapshot(; now=t_mid)) == 10

            # 2. Above soft limit (256): unclaimed prestarts idle >= 30 s are
            # evicted first (logged `:unclaimed`), followed by regular entries
            # idle >= 120 s (logged `:evicted`), while active entries stay.
            _clear_operation_polls!()
            @test HTMXObjects._operation_poll_sweep_timer[] === nothing
            @test _prestart_live_count() == 0

            # 5 unclaimed prestarts at t0 (will be 40 s old at t_active)
            for i in 1:5
                _retain_operation_poll!(make_entry("pre-old-$i", t0 + i * 1e-3;
                                                   prestarted=true);
                                        now=t0 + i * 1e-3)
            end
            # 1 prestart that gets claimed via lookup (polls 0 -> 1)
            _retain_operation_poll!(make_entry("pre-claimed", t0 + 0.01;
                                               prestarted=true);
                                    now=t0 + 0.01)
            @test _prestart_live_count() == 6
            hit = _lookup_operation_poll("pre-claimed", (; token="pre-claimed");
                                         now=t0 + 0.02)
            @test hit !== nothing && hit.polls == 1
            @test _prestart_live_count() == 5

            # 20 regular entries idle 130 s at t_push
            t_stale_base = t0 - 100.0
            for i in 1:20
                _retain_operation_poll!(make_entry("stale-$i", t_stale_base + i * 1e-3);
                                        now=t_stale_base + i * 1e-3)
            end

            # 260 active entries at t_push = t0 + 40.0 (pre-old-* are 40 s idle,
            # stale-* are 140 s idle, active-* are 0 s idle).
            # First 235 active entries evict the 5 unclaimed prestarts BEFORE
            # touching any of the 20 older regular stale entries.
            t_push = t0 + _OPERATION_POLL_PRESTART_IDLE_EVICT + 10.0
            for i in 1:235
                ti = t_push + i * 1e-4
                _retain_operation_poll!(make_entry("active-$i", ti); now=ti)
            end
            snap_mid = _operation_poll_snapshot(; now=t_push + 0.05)
            @test _prestart_live_count() == 0
            @test length(snap_mid) == _OPERATION_POLL_LIMIT
            @test all(i -> !haskey(snap_mid, "pre-old-$i"), 1:5)
            @test all(i -> haskey(snap_mid, "stale-$i"), 1:20)

            for i in 236:260
                ti = t_push + i * 1e-4
                _retain_operation_poll!(make_entry("active-$i", ti); now=ti)
            end
            snap = _operation_poll_snapshot(; now=t_push + 0.1)
            # All 5 old unclaimed prestarts and all 20 stale entries were evicted;
            # all 260 active entries plus the claimed prestart (only 40 s idle) stay.
            @test _prestart_live_count() == 0
            @test length(snap) == 261
            @test all(i -> !haskey(snap, "pre-old-$i"), 1:5)
            @test all(i -> !haskey(snap, "stale-$i"), 1:20)
            @test haskey(snap, "pre-claimed")
            @test all(i -> haskey(snap, "active-$i"), 1:260)

            # 3. Background sweeper trims over-soft-limit stale entries once
            # they pass 120 s idle, down to 256, then expires the rest at 600 s.
            t_idle = t_push + _OPERATION_POLL_IDLE_EVICT + 1.0
            swept_idle = _operation_poll_sweep_once!(; now=t_idle)
            @test swept_idle.abandoned == 0
            @test swept_idle.evicted == 5 # 261 -> 256
            @test length(_operation_poll_snapshot(; now=t_idle)) == _OPERATION_POLL_LIMIT

            t_exp = t_push + _OPERATION_POLL_TTL + 1.0
            swept_exp = _operation_poll_sweep_once!(; now=t_exp)
            @test swept_exp.abandoned == _OPERATION_POLL_LIMIT
            @test swept_exp.evicted == 0
            @test isempty(_operation_poll_snapshot(; now=t_exp))
            @test HTMXObjects._operation_poll_sweep_timer[] === nothing
        end

        @test count(r -> r.outcome === :unclaimed, records) == 5
        @test count(r -> r.outcome === :evicted, records) == 25 # 20 stale + 5 swept
        @test count(r -> r.outcome === :abandoned, records) == _OPERATION_POLL_LIMIT
    finally
        _clear_operation_polls!()
    end
end

@testitem "emergency hard ceiling protects finished-unfetched operations over prestarts and unfinished ones" setup=[OperationPollCapacityFixtures] tags=[:unit] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: _OperationPollEntry, _OPERATION_POLL_HARD_LIMIT,
        _FreshOperation, _clear_operation_polls!, _lookup_operation_poll,
        _operation_poll_now, _operation_poll_snapshot, _retain_operation_poll!

    _clear_operation_polls!()
    gate = Base.Event()
    running_task = @async (wait(gate); :done)
    running_handle = _FreshOperation(running_task, nothing)
    request = HTTP.Request("GET", "/hardcap")
    try
        t0 = _operation_poll_now()
        # Populate 4096 active entries:
        # - oldest entries (1..4093): finished-unfetched (started = nothing)
        # - entry 4094: polled running
        # - entry 4095: unpolled running
        # - entry 4096: unclaimed prestart
        for i in 1:(_OPERATION_POLL_HARD_LIMIT - 3)
            ti = t0 + i * 1e-5
            e = _OperationPollEntry("fin-$i", (; i), nothing, (), (;),
                nothing, nothing, request, ti, ti)
            _retain_operation_poll!(e; now=ti)
        end

        t1 = t0 + 0.1
        e_polled = _OperationPollEntry("run-polled", (; k=:polled), nothing, (), (;),
            running_handle, nothing, request, t1, t1)
        _retain_operation_poll!(e_polled; now=t1)
        _lookup_operation_poll("run-polled", (; k=:polled); now=t1 + 1e-4)

        t2 = t0 + 0.2
        e_unpolled = _OperationPollEntry("run-unpolled", (; k=:unpolled), nothing, (), (;),
            running_handle, nothing, request, t2, t2)
        _retain_operation_poll!(e_unpolled; now=t2)

        t3 = t0 + 0.3
        e_pre = _OperationPollEntry("pre-active", (; k=:pre), nothing, (), (;),
            nothing, nothing, request, t3, t3)
        e_pre.prestarted = true
        _retain_operation_poll!(e_pre; now=t3)

        @test length(_operation_poll_snapshot(; now=t3)) == _OPERATION_POLL_HARD_LIMIT

        # 1st overflow evicts the unclaimed prestart first (even though newest).
        t4 = t0 + 0.4
        _retain_operation_poll!(_OperationPollEntry("over-1", (; k=1), nothing, (), (;),
            nothing, nothing, request, t4, t4); now=t4)
        snap1 = _operation_poll_snapshot(; now=t4)
        @test length(snap1) == _OPERATION_POLL_HARD_LIMIT
        @test !haskey(snap1, "pre-active")
        @test haskey(snap1, "fin-1") && haskey(snap1, "run-unpolled") && haskey(snap1, "run-polled")

        # 2nd overflow evicts the unpolled running entry next.
        t5 = t0 + 0.5
        _retain_operation_poll!(_OperationPollEntry("over-2", (; k=2), nothing, (), (;),
            nothing, nothing, request, t5, t5); now=t5)
        snap2 = _operation_poll_snapshot(; now=t5)
        @test !haskey(snap2, "run-unpolled")
        @test haskey(snap2, "fin-1") && haskey(snap2, "run-polled")

        # 3rd overflow evicts the polled running entry before any finished-unfetched one.
        t6 = t0 + 0.6
        _retain_operation_poll!(_OperationPollEntry("over-3", (; k=3), nothing, (), (;),
            nothing, nothing, request, t6, t6); now=t6)
        snap3 = _operation_poll_snapshot(; now=t6)
        @test !haskey(snap3, "run-polled")
        @test haskey(snap3, "fin-1")

        # 4th overflow has only finished-unfetched entries left -> evicts oldest (`fin-1`).
        t7 = t0 + 0.7
        _retain_operation_poll!(_OperationPollEntry("over-4", (; k=4), nothing, (), (;),
            nothing, nothing, request, t7, t7); now=t7)
        snap4 = _operation_poll_snapshot(; now=t7)
        @test !haskey(snap4, "fin-1")
        @test haskey(snap4, "fin-2")
        @test haskey(snap4, "over-4")
    finally
        notify(gate)
        wait(running_task)
        _clear_operation_polls!()
    end
end

@testitem "auto_terminal_script prunes disconnected requesters before capping live ones" tags=[:unit] begin
    using HTMXObjects, Test

    js = repr("text/html", HTMXObjects.auto_terminal_script())
    @test contains(js, "if (requesters.size > 256)")
    @test contains(js, "!elt || !elt.isConnected")
    @test contains(js, "if (requesters.size > 4096)")
end
