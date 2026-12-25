using TestItemRunner

@testitem "serve(; parallel) picks the request threadpool and warns when threads sit unused or one handles every request" tags=[:unit] begin
    pool(parallel, interactive, default, http) =
        HTMXObjects._request_threadpool(parallel, interactive, default, VersionNumber(http))

    # HTTP.jl 2 already runs each connection on `:interactive`: the default uses a
    # sized interactive pool, so it must not warn that the pool is unused. With a
    # second interactive thread it spawns each request too, which keeps the
    # request off thread 1; with one or none there is nowhere else to go, and
    # thread 1 handles one request at a time.
    @test pool(false, 32, 32, "2.8.0") == (:interactive, nothing)
    @test pool(false, 2, 8, "2.8.0") == (:interactive, nothing)
    p, w = pool(false, 1, 8, "2.8.0")
    @test p === nothing
    @test w !== nothing && occursin("one at a time", w) && occursin("julia -t 8,4", w)
    p, w = pool(false, 0, 1, "2.8.0")
    @test p === nothing
    @test w !== nothing && occursin("one at a time", w) && occursin("julia -t 4,2", w)

    # Several threads but no interactive one: requests share thread 1, the I/O
    # loop's, with application code (snag cold-route-body-09f5f874).
    p, w = pool(false, 0, 8, "2.8.0")
    @test p === nothing
    @test occursin("No interactive threads", w) && occursin("julia -t 8,4", w)

    # HTTP.jl 1.x serves every connection on one thread.
    p, w = pool(false, 32, 32, "1.11.0")
    @test p === nothing
    @test occursin("leaving 32 interactive threads unused", w)
    @test occursin("parallel=:interactive", w)
    @test pool(false, 1, 8, "1.11.0") == (nothing, nothing)

    @test pool(:interactive, 4, 4, "2.8.0") == (:interactive, nothing)
    @test pool(:interactive, 4, 4, "1.11.0") == (:interactive, nothing)
    p, w = pool(:interactive, 1, 8, "2.8.0")
    @test p === :interactive && occursin("one at a time", w) && occursin("thread 1", w)
    p, w = pool(:interactive, 0, 8, "2.8.0")
    @test p === :interactive && occursin("run on the :default threadpool", w)

    @test pool(true, 4, 8, "2.8.0") == (:default, nothing)
    p, w = pool(true, 4, 1, "2.8.0")
    @test p === :default && occursin("only 1 thread", w)
end

@testitem "request placement falls back to Julia with zero or one interactive thread" tags=[:integration, :server] begin
    code = raw"""
    using HTMXObjects
    @assert isempty(HTMXObjects._REQUEST_THREADS)
    @assert isempty(HTMXObjects._REQUEST_DISPATCHERS)
    expected = Threads.nthreads(:interactive) == 0 ? :default : :interactive
    @assert fetch(HTMXObjects._spawn_placed(Threads.threadpool, :interactive)) === expected
    @assert fetch(HTMXObjects._spawn_placed(Threads.threadpool, :default)) === :default
    """
    # Julia 1.10 accepts a single count for no interactive pool, not "1,0".
    for threads in ("1", "1,1")
        cmd = `$(Base.julia_cmd()) --startup-file=no -t $threads --project=$(Base.active_project()) -e $code`
        @test success(pipeline(cmd; stdout, stderr))
    end
end

"""
Requests and the operations they start stay off thread 1, which runs Julia's
I/O loop, so a request blocked in a syscall cannot hold back every other
task's timers. It needs a process with several interactive threads, so it
starts one (`-t 3,4`: threads 1 to 4 are interactive). The timer probe runs on
`:default`. Its positive controls: a task pinned to thread 1 that blocks
delays the probe, and so do the same blocking requests under the handler
shape `serve(; parallel=:interactive)` installed before, which puts one of
them on thread 1.
"""
@testitem "serve keeps requests and their operations off thread 1, the I/O loop's thread" tags=[:integration, :server] begin
    code = raw"""
    using HTMXObjects, HTTP

    report(key, values) = (println("RESULT ", key, " ", join(values, ' ')); flush(stdout))

    # `@direct`: on the request's own thread, not on one for bodies.
    @htmx struct PlacementApp
        @direct @get where_am_i() = HTTP.Response(200, string(Threads.threadid()))
        @direct @get blocked_answer(; seconds::Float64=1.5) =
            (Libc.systemsleep(seconds); HTTP.Response(200, string(Threads.threadid())))
    end
    route!(PlacementApp(); operation_policy=:blocking)

    function get_all(port, path, n; concurrency=16)
        fetch(Threads.@spawn :default begin
            results = Vector{String}(undef, n)
            sem = Base.Semaphore(concurrency)
            @sync for i in 1:n
                Threads.@spawn :default Base.acquire(sem) do
                    results[i] = String(HTTP.get("http://127.0.0.1:$port$path"; retry=false).body)
                end
            end
            results
        end)
    end
    serve_on(parallel) = serve(; host="127.0.0.1", port=0, listenany=true, async=true,
                               revise=nothing, access_log=nothing, parallel)

    for parallel in (:interactive, false)
        server = serve_on(parallel)
        # A route's first request is answered on a `:default` thread
        # (`_answer_first`), so it comes before the ones counted here.
        first_tid = only(get_all(HTTP.port(server), "/where_am_i", 1))
        parallel === :interactive && report("first_handler", [first_tid])
        tids = parse.(Int, get_all(HTTP.port(server), "/where_am_i", 400))
        report("handlers_$(parallel)", sort(unique(tids)))
        terminate()
    end

    # Operations that hold their thread a little, started from `:default`, so
    # an idle thread 1 would take some of them if it could.
    ops = fetch(Threads.@spawn :default [HTMXObjects._spawn_operation(:interactive) do
        Libc.systemsleep(0.02); Threads.threadid()
    end for _ in 1:64])
    report("operations", sort(unique(fetch.(ops))))

    # The latest a `sleep(0.02)` on `:default` woke while `scenario()` ran. GC is
    # off meanwhile: a thread blocked in a syscall would otherwise also hold up
    # a collection, and with it every thread.
    function worst_timer_delay(scenario)
        GC.enable(false)
        stop = Threads.Atomic{Bool}(false)
        probe = Threads.@spawn :default begin
            worst = 0.0
            while !stop[]
                t0 = time()
                sleep(0.02)
                worst = max(worst, time() - t0 - 0.02)
            end
            worst
        end
        sleep(0.3)
        try
            scenario()
        finally
            sleep(0.3)
            stop[] = true
        end
        worst = fetch(probe)
        GC.enable(true)
        worst
    end

    report("thread1_block", [worst_timer_delay() do
        task = Task(() -> Libc.systemsleep(1.5))
        task.sticky = true
        ccall(:jl_set_task_tid, Cint, (Any, Cint), task, 0)
        wait(schedule(task))
    end])

    # As many blocking requests at once as there are interactive threads.
    blockers(port) = get_all(port, "/blocked_answer?seconds=1.5",
        Threads.nthreads(:interactive); concurrency=Threads.nthreads(:interactive))
    answered = Ref{Vector{String}}()
    function blocked(port)
        get_all(port, "/blocked_answer?seconds=0.01", 8)   # compiled beforehand
        delay = worst_timer_delay(() -> (answered[] = blockers(port)))
        delay, sort(parse.(Int, answered[]))
    end

    server = serve_on(:interactive)
    delay, tids = blocked(HTTP.port(server))
    report("placed_delay", [delay]); report("placed_threads", tids)
    terminate()

    inner = HTMXObjects._stream_handler(HTMXObjects._request_pipeline([], nothing, nothing))
    server = HTTP.listen!(stream -> wait(Threads.@spawn :interactive inner(stream)),
                          "127.0.0.1", 0; listenany=true)
    delay, tids = blocked(HTTP.port(server))
    report("unpinned_delay", [delay]); report("unpinned_threads", tids)
    close(server)
    report("request_threads", HTMXObjects._REQUEST_THREADS)
    include(joinpath(ARGS[1], "support", "request_placement.jl"))
    """
    mktempdir() do dir
        out, err = joinpath(dir, "child.out"), joinpath(dir, "child.err")
        cmd = `$(Base.julia_cmd()) --startup-file=no -t 3,4 --project=$(Base.active_project()) -e $code $(@__DIR__)`
        process = run(pipeline(cmd; stdout=out, stderr=err); wait=false)
        finished = timedwait(() -> process_exited(process), 900; pollint=0.5) === :ok
        finished || (kill(process, Base.SIGKILL); wait(process))
        output = read(out, String)
        @test finished && success(process)
        results = Dict(String(m[1]) => parse.(Float64, split(m[2]))
                       for m in eachmatch(r"^RESULT (\S+) ?(.*)$"m, output))
        finished && success(process) ||
            @info "Placement child output" stdout=Text(output) stderr=Text(read(err, String))

        @test results["request_threads"] == [2, 3, 4]
        @test results["first_handler"][1] in 5:7
        @test results["handlers_interactive"] == [2, 3, 4]
        @test results["handlers_false"] == [2, 3, 4]
        @test !isempty(results["operations"]) && issubset(results["operations"], 2:7)
        @test results["thread1_block"][1] >= 1.0
        @test results["placed_delay"][1] < 0.5
        @test length(results["placed_threads"]) == 4 && 1 ∉ results["placed_threads"]
        @test results["unpinned_delay"][1] >= 1.0
        @test 1 in results["unpinned_threads"]
        @test results["queue_placement"] == [1]
    end
end

"""
A route's first operation compiles its body without yielding the thread, so it
starts on a `:default` thread other than thread 1 when one is free, and on its
request's pool when none is (snag cold-route-body-09f5f874). Each shape needs
its own process.
"""
@testitem "a route's first operation starts on a free :default thread other than thread 1" tags=[:integration, :server] begin
    code = raw"""
    using HTMXObjects, HTTP
    const H = HTMXObjects
    interactive, default = Threads.nthreads(:interactive), Threads.nthreads(:default)
    pool = interactive == 0 ? :default : :interactive      # a request's pool
    free = [t for t in 2:interactive+default if Threads.threadpool(t) === :default]
    @assert H._FIRST_THREADS == free && length(H._FIRST_DISPATCHERS) == length(free)

    # Each operation holds its thread a little, so an idle thread 1 would take
    # some of them if it could.
    H._FIRST_CLAIM_DELAY[] = 60.0
    where_am_i() = (Libc.systemsleep(0.01); Threads.threadid())
    seen = unique(fetch.([H._spawn_first(where_am_i, pool) for _ in 1:32]))
    @assert isempty(free) ? seen == [1] : issubset(seen, free)
    # They may wait for one another, and a failure ends neither the dispatcher
    # nor the next operation.
    @assert fetch(H._spawn_first(() -> fetch(H._spawn_first(() -> 42, pool)), pool)) == 42
    failed = H._spawn_first(() -> error("first run"), pool)
    @assert timedwait(() -> istaskfailed(failed), 30) === :ok
    @assert fetch(H._spawn_first(() -> :alive, pool)) === :alive

    # Through a route: a run that failed leaves the next one a first run. Later
    # ones start on a free thread too. Treebars is not loaded, so a request
    # answers its operation's own result.
    const FAIL = Ref(true)
    @htmx struct FirstRunApp
        @fresh @get placed() = begin
            FAIL[] && error("first run")
            HTTP.Response(200, string(Threads.threadid()))
        end
        # A memoized computation keeps its failure for whoever reads it.
        @get kept() = FAIL[] ? error("first run") : HTTP.Response(200, "kept")
    end
    route!(FirstRunApp())
    ran(name=:placed) = H._route_ran((FirstRunApp, name, H.Verb{:GET}))
    ask(path="/placed") = String(H._message_body_bytes(
        dispatch(:GET, path; headers=["HX-Request" => "true"])))
    ask(), ask("/kept")
    @assert !ran() && !ran(:kept)
    FAIL[] = false
    @assert ask("/kept") == "kept" && ran(:kept)
    tid = parse(Int, ask())
    @assert isempty(free) ? tid == 1 : tid in free
    @assert ran()
    tid = parse(Int, ask())
    @assert isempty(free) ? tid == 1 : tid in free

    # Application compute holds every one of those threads: the operation
    # starts on its request's pool, before any of them is free again.
    if !isempty(free)
        H._FIRST_CLAIM_DELAY[] = 0.05
        stop, held = Threads.Atomic{Bool}(false), Threads.Atomic{Int}(0)
        hold() = (Threads.atomic_add!(held, 1); while !stop[]; GC.safepoint(); end)
        holders = [schedule(H._pin_request_task!(Task(hold), t, :default)) for t in free]
        @assert timedwait(() -> held[] == length(free), 30) === :ok
        late = H._spawn_first(Threads.threadid, pool)
        started = timedwait(() -> istaskdone(late), 30)
        stop[] = true
        foreach(wait, holders)
        @assert started === :ok && fetch(late) ∉ free

        # So does a later body. While another body is unfinished it waits for
        # that one instead, `limit` seconds at most: a body that has yielded
        # may hold a thread again. Returns whether `late` did as expected.
        function later_body(; paused::Bool, limit::Float64, starts::Bool)
            H._FIRST_CLAIM_LIMIT[] = limit
            stop[] = false
            held[] = 0
            wake = Base.Event()
            body = paused ? H._spawn_later(() -> wait(wake), pool) : nothing
            paused && @assert timedwait(H._bodies_unfinished, 30) === :ok
            tasks = [schedule(H._pin_request_task!(Task(hold), t, :default)) for t in free]
            @assert timedwait(() -> held[] == length(free), 30) === :ok
            later = H._spawn_later(Threads.threadid, pool)
            expected = starts ? timedwait(() -> istaskdone(later), 30) === :ok :
                                (sleep(0.5); !istaskstarted(later))
            stop[] = true
            notify(wake)
            foreach(wait, tasks)
            body === nothing || wait(body)
            expected && (fetch(later) in free) == !starts
        end
        @assert later_body(; paused=false, limit=60.0, starts=true)
        @assert later_body(; paused=true, limit=60.0, starts=false)
        @assert later_body(; paused=true, limit=0.5, starts=true)
        H._FIRST_CLAIM_LIMIT[] = 10.0
    end

    # Bodies that hold their threads, as compiling does, leave one to answers.
    # Further bodies wait for their turn there, and start on their request's
    # pool only after `_FIRST_CLAIM_LIMIT`.
    if length(free) > 1
        H._FIRST_CLAIM_DELAY[], H._FIRST_CLAIM_LIMIT[] = 0.05, 60.0
        places = length(free) - 1
        stop = Threads.Atomic{Bool}(false)
        hold() = (while !stop[]; GC.safepoint(); end; Threads.threadid())
        bodies = [H._spawn_first(hold, pool) for _ in 1:places]
        @assert timedwait(() -> H._FIRST_HOLDING[] == places, 30) === :ok
        answer = H._offer_first(H._first_start(Threads.threadid, pool; answers=true))
        @assert timedwait(() -> istaskdone(answer), 30) === :ok && fetch(answer) in free
        waiting = H._spawn_first(Threads.threadid, pool)
        sleep(0.3)
        @assert !istaskstarted(waiting)
        stop[] = true
        @assert fetch(waiting) in free && all(in(free), fetch.(bodies))

        # The limit counts outside compilation, also outside one compile that
        # outlasts it.
        H._FIRST_CLAIM_LIMIT[] = 0.5
        chunk = Expr(:block, (:(x = muladd(x, 1.0001, $(Float64(i))) +
                                    (x > $(Float64(i)) ? sin(x) : cos(x))) for i in 1:1200)...)
        @eval long_compile(x) = ($chunk; x)
        compile() = H._with_compile_clock(() -> @elapsed Base.invokelatest(long_compile, 1.0))
        bodies = [H._spawn_first(compile, pool) for _ in 1:places]
        waiting = [H._spawn_first(Threads.threadid, pool) for _ in 1:3]
        @assert all(in(free), fetch.(waiting))
        @assert maximum(fetch.(bodies)) > H._FIRST_CLAIM_LIMIT[]

        stop[] = false
        bodies = [H._spawn_first(hold, pool) for _ in 1:places]
        @assert timedwait(() -> H._FIRST_HOLDING[] == places, 30) === :ok
        waiting = H._spawn_first(Threads.threadid, pool)
        started = timedwait(() -> istaskdone(waiting), 30)
        stop[] = true
        @assert started === :ok && fetch(waiting) ∉ fetch.(bodies)
        @assert timedwait(() -> H._FIRST_BODIES[] == H._FIRST_HOLDING[] == 0, 30) === :ok
    end
    """
    # Julia 1.10 accepts a single count for no interactive pool, not "3,0".
    children = map(("1", "3", "2,1", "2,2")) do threads
        cmd = `$(Base.julia_cmd()) --startup-file=no -t $threads --project=$(Base.active_project()) -e $code`
        run(pipeline(cmd; stdout, stderr); wait=false)
    end
    @test all(success, children)
end

"""
A route's first request renders the poller it may need before the route's body
starts, because the body's compilation would hold the compile lock the poller
needs, and it does so off the request threads (snag cold-route-body-09f5f874).
"""
@testitem "a route's first request has its poller before its body starts" tags=[:integration, :server] begin
    code = raw"""
    using HTMXObjects, HTTP, Treebars
    import HTMXObjects: h
    const H = HTMXObjects
    const LOG, GATE = Channel{Pair{Symbol,Any}}(Inf), Base.Event()
    const SETTLE = Base.Event()
    @htmx struct HeldApp
        @get slow() = (put!(LOG, :body => Threads.threadid()); wait(GATE); h.p("done"))
        @get other() = h.p("fine")
    end
    # Runs on the operation's task once its result can be read: that task does
    # not end before `SETTLE`.
    H.DynamicObjects.property_settled(::HeldApp, ::Val{:slow}, _value, _args...; _kw...) =
        wait(SETTLE)
    rehearse = H._operation_rehearsal_impl[]
    H._operation_rehearsal_impl[] = function (args...)
        answer = rehearse(args...)
        put!(LOG, :rehearsed => (H._operation_running_answer(answer), Threads.threadid()))
        answer
    end
    route!(HeldApp())
    server = serve(; host="127.0.0.1", port=0, listenany=true, async=true, access_log=nothing)
    base = "http://127.0.0.1:$(HTTP.port(server))"
    ask(path) = String(HTTP.get(base * path, ["HX-Request" => "true"]).body)

    # The retained operation is the only one: the rehearsal leaves no entry.
    answer = ask("/slow")
    @assert occursin("treebar-poller", answer)
    @assert length(H._operation_polls) == 1
    (kind, (running, tid)) = take!(LOG)
    @assert kind === :rehearsed && running && tid in H._FIRST_THREADS
    (kind, tid) = take!(LOG)
    @assert kind === :body && tid in H._FIRST_THREADS
    poll = replace(split(split(answer, "hx-get=")[2], '"')[2], "&amp;" => "&")
    @assert occursin("treebar-poller", ask(poll))
    notify(GATE)
    @assert timedwait(() -> occursin("done", ask(poll)), 60; pollint=0.2) === :ok
    @assert !isready(LOG)

    # The route has run, for whoever has seen its result, although the task of
    # that operation has not ended: its next one waits for no poller.
    @assert H._route_ran((HeldApp, :slow, H.Verb{:GET}))
    ask("/slow")
    (kind, tid) = take!(LOG)
    @assert kind === :body && tid in H._FIRST_THREADS && !isready(LOG)
    notify(SETTLE)

    # A rehearsal that fails holds nothing back.
    H._operation_rehearsal_impl[] = (_...) -> error("rehearsal")
    @assert occursin("fine", ask("/other"))
    @assert timedwait(() -> H._FIRST_ANSWERING[] == H._FIRST_HOLDING[] == 0, 30) === :ok
    close(server)
    """
    # Without interactive threads one thread, 2, takes first work: its body holds
    # that thread, as compiling does, until the client has its poller.
    one_thread = raw"""
    using HTMXObjects, HTTP, Treebars
    import HTMXObjects: h
    const ANSWERED, WAITED = Threads.Atomic{Bool}(false), Ref(NaN)
    @htmx struct HoldingApp
        @get hold() = begin
            started = time()
            while !ANSWERED[] && time() - started < 60
                GC.safepoint()
            end
            WAITED[] = time() - started
            h.p("done")
        end
    end
    route!(HoldingApp())
    server = serve(; host="127.0.0.1", port=0, listenany=true, async=true, access_log=nothing)
    answer = String(HTTP.get("http://127.0.0.1:$(HTTP.port(server))/hold", ["HX-Request" => "true"]).body)
    ANSWERED[] = true
    @assert occursin("treebar-poller", answer)
    @assert timedwait(() -> !isnan(WAITED[]), 30) === :ok
    @assert WAITED[] < 60
    close(server)
    """
    children = map(("2,2" => code, "2" => one_thread)) do (threads, script)
        cmd = `$(Base.julia_cmd()) --startup-file=no -t $threads --project=$(Base.active_project()) -e $script`
        run(pipeline(cmd; stdout, stderr); wait=false)
    end
    @test all(success, children)
end

"""
Several slow pages at once, each with a body that holds its thread. Every client
gets its poller while all the bodies still run, and another page answers: the
bodies end only after that. A body used to start on a request thread, where it
held the requests that had started there; as many bodies as request threads
stopped the server (snag second-concurren-3c7d294f). `/busy` is application
compute on every `:default` thread, the reason why a body may use a request
thread at all.

Requests without a poller (`plain`, as curl asks) wait for their whole answer.
Their bodies held the request threads in the same way.
"""
@testitem "slow pages at once each get their poller, and others are answered" tags=[:integration, :server] begin
    using HTTP
    code = raw"""
    using HTMXObjects, HTTP, Treebars
    import HTMXObjects: h
    const H = HTMXObjects
    const RELEASE, IDLE = Threads.Atomic{Bool}(true), Threads.Atomic{Bool}(true)
    const HOLDING, BUSY = Threads.Atomic{Int}(0), Threads.Atomic{Int}(0)
    function hold(count, release)
        Threads.atomic_add!(count, 1)
        until = time() + 120
        while !release[] && time() < until
            Libc.systemsleep(0.002)      # holds the thread, not a CPU
            GC.safepoint()
        end
        Threads.atomic_sub!(count, 1)
        release[]
    end
    text(x) = HTTP.Response(200, string(x))
    @htmx struct SlowPagesApp
        # `pause`: the body yields first, as one that logs a line does.
        @fresh @get slow(; n::Int, pause::Float64=0.0) = begin
            pause > 0 && sleep(pause)
            tid = Threads.threadid()
            h.p("computed $n on thread $tid: $(hold(HOLDING, RELEASE) ? "released" : "gave up")")
        end
        @fresh @get quick() = h.p("quick")
        @fresh @direct @get state() = text("$(HOLDING[]) $(BUSY[])")
        @fresh @direct @get release(; on::Bool) = (RELEASE[] = on; text(on))
        @fresh @direct @get busy(; on::Bool) = begin
            IDLE[] = !on
            on && for t in H._FIRST_THREADS
                schedule(H._pin_request_task!(Task(() -> hold(BUSY, IDLE)), t, :default))
            end
            text(on)
        end
    end
    route!(SlowPagesApp())
    server = serve(; host="127.0.0.1", port=0, listenany=true, async=true, access_log=nothing,
                   operation_log=nothing)
    println(join((HTTP.port(server), length(H._FIRST_THREADS), length(H._REQUEST_THREADS)), ' '))
    flush(stdout)
    readline(stdin)
    exit(0)
    """

    # Drive one server from here, so that no client shares its threads.
    function drive(threads)
        cmd = `$(Base.julia_cmd()) --startup-file=no -t $threads --project=$(Base.active_project()) -e $code`
        server = open(pipeline(cmd; stderr), "r+")
        failures = String[]
        check(ok, what) = (ok || push!(failures, "-t $threads: $what"); ok)
        try
            port, defaults, requests = parse.(Int, split(readline(server)))
            base = "http://127.0.0.1:$port"
            # At most `defaults + spare` bodies hold a thread at once, and `spare`
            # while `/busy` has all of `:default`. Without a request thread to
            # spare a body would then hold the requests' only one.
            spare = max(0, requests - 1)
            plain(path, headers=[]) = String(HTTP.get(base * path, headers;
                                                      readtimeout=60, retry=false).body)
            ask(path) = plain(path, ["HX-Request" => "true"])
            state() = parse.(Int, split(ask("/state")))
            running(answer) = occursin("treebar-poller", answer)
            poll_of(answer) = replace(split(split(answer, "hx-get=")[2], '"')[2], "&amp;" => "&")
            function finished(answer)
                running(answer) || return answer
                poll, page = poll_of(answer), ""
                timedwait(60; pollint=0.1) do
                    page = ask(poll)
                    occursin("computed ", page)
                end
                page
            end
            # Compile everything first; the bodies end at once.
            ask("/state")
            ask("/busy?on=false")
            foreach(pause -> finished(ask("/slow?n=0&pause=$pause")), (0.0, 0.5))
            plain("/slow?n=0")
            plain("/quick")

            asked = 0
            function slow_pages(n, places, pause, name)
                ask("/release?on=false")
                pages = asked .+ (1:n)
                asked += n
                answers = asyncmap(i -> ask("/slow?n=$i&pause=$pause"), pages; ntasks=n)
                check(all(running, answers), "$name: a page had no poller")
                # Several bodies that pause can share a thread.
                holding = pause > 0 ? (1:places) : (places:places)
                check(timedwait(() -> state()[1] in holding, 30; pollint=0.1) === :ok,
                      "$name: $(state()[1]) bodies hold a thread, not $holding")
                # More requests than there are request threads, and the pollers.
                more = asyncmap(_ -> state()[1], 1:12; ntasks=12)
                check(all(in(holding), more), "$name: bodies ended or started: $more")
                check(all(a -> running(ask(poll_of(a))), answers), "$name: a poll had no answer")
                ask("/release?on=true")
                done = map(finished, answers)
                check(all(d -> occursin("released", d) && !occursin("thread 1:", d), done),
                      "$name: finished as $done")
            end
            function plain_pages(n, holding, name)
                ask("/release?on=false")
                pages = asked .+ (1:n)
                asked += n
                answers = map(i -> @async(plain("/slow?n=$i")), pages)
                check(timedwait(() -> state()[1] in holding, 30; pollint=0.1) === :ok,
                      "$name: $(state()[1]) bodies hold a thread, not $holding")
                more = asyncmap(_ -> plain("/quick"), 1:12; ntasks=12)
                check(all(contains("quick"), more), "$name: a quick page answered $more")
                check(state()[1] in holding && !any(istaskdone, answers), "$name: bodies ended")
                ask("/release?on=true")
                done = map(fetch, answers)
                check(all(((i, d),) -> occursin("computed $i ", d) && occursin("released", d) &&
                                       !occursin("thread 1:", d), zip(pages, done)),
                      "$name: finished as $done")
            end
            for pause in (0.0, 0.05)
                slow_pages(defaults + spare + 1, defaults + spare, pause, "pause $pause")
            end
            plain_pages(defaults, defaults:defaults, "plain")
            if spare > 0
                # The rest compute on their request's thread, which two may share.
                plain_pages(defaults + spare, defaults+1:defaults+spare, "more plain")
                ask("/busy?on=true")
                check(timedwait(() -> state()[2] == defaults, 30; pollint=0.1) === :ok,
                      "application compute did not start")
                for pause in (0.0, 0.3)
                    slow_pages(spare + 1, spare, pause, "busy, pause $pause")
                end
                plain_pages(spare, 1:spare, "busy, plain")
                check(state()[2] == defaults, "application compute ended early")
                ask("/busy?on=false")
            end
        catch err
            check(false, sprint(showerror, err))
        finally
            process_running(server) && println(server)
            timedwait(() -> process_exited(server), 30) === :ok || kill(server, Base.SIGKILL)
        end
        failures
    end
    # "3" is without interactive threads before Julia 1.12, and "3,1" from then on.
    failures = asyncmap(drive, ("4,4", "2,1", "3"); ntasks=3)
    @test isempty(reduce(vcat, failures))
end

"""
A later body wakes one of the `:default` threads that wait for work, the last to
start waiting, and first work wakes all of them: before Julia 1.13 a thread woken
for nothing costs CPU on every request (snag plain-reads-cost-1ac64e26).
"""
@testitem "a later body wakes one waiting thread, first work all of them" tags=[:unit] begin
    using HTMXObjects
    const H = HTMXObjects
    # Tasks of this thread stand for the dispatchers, so nothing runs in between.
    function waiting_dispatchers(tids)
        queue, took = H._FirstQueue(tids), Pair{Int,Any}[]
        tasks = map(tids) do tid
            task = @async push!(took, tid => H._take_first!(queue, tid))
            yield()
            task
        end
        @test queue.idle == tids
        (; queue, took, tasks)
    end
    offer(; kw...) = H._first_start(() -> nothing, :interactive; kw...)

    (; queue, took, tasks) = waiting_dispatchers([4, 5, 6])
    later = offer(; later=true)
    put!(queue, later)
    @test queue.idle == [4, 5]
    wait(tasks[3])
    @test only(took) == (6 => later)
    # Nothing is on offer any more, so nobody is woken for it.
    H._offer_all!(queue)
    @test queue.idle == [4, 5]
    # The thread of the one that is woken may be held: then the others are.
    put!(queue, offer(; later=true))
    @test queue.idle == [4]
    H._offer_all!(queue)
    @test isempty(queue.idle)
    close(queue)
    foreach(wait, tasks)
    @test count(isnothing, last.(took)) == 1

    for first_work in (offer(), offer(; answers=true))
        (; queue, took, tasks) = waiting_dispatchers([4, 5, 6])
        put!(queue, first_work)
        @test isempty(queue.idle)
        close(queue)
        foreach(wait, tasks)
        @test count(isnothing, last.(took)) == 2
    end
end

"""
Waking one thread for a body must not leave the body waiting for that thread. When
a computation of the app holds it, another one takes the body. A body that has
started and waits for something goes on without its thread too, when a computation
has taken that meanwhile and others are free: pinning bodies would save Julia's
wake-ups, but hold a page up for as long as the computation runs. A request whose
body is taken at once starts no task to follow that.
"""
@testitem "a body does not wait for a thread that other work holds" tags=[:integration, :server] begin
    code = raw"""
    using HTMXObjects, HTTP
    const H = HTMXObjects
    free, queue = copy(H._FIRST_THREADS), H._FIRST_QUEUE[]
    idle() = lock(() -> copy(queue.idle), queue.lock)
    await(f) = timedwait(f, 30; pollint=0.01) === :ok
    # Hold thread `tid` as a computation of the app does, while `f()` runs.
    function while_held(f, tid)
        stop, held = Threads.Atomic{Bool}(false), Threads.Atomic{Bool}(false)
        hold() = (held[] = true; while !stop[]; Libc.systemsleep(0.001); GC.safepoint(); end)
        holder = schedule(H._pin_request_task!(Task(hold), tid, :default))
        try
            @assert await(() -> held[])
            f()
        finally
            stop[] = true
            wait(holder)
        end
    end
    # However busy this process is, no body goes to a request thread meanwhile.
    H._LATER_CLAIM_DELAY[] = H._FIRST_CLAIM_DELAY[] = 60.0
    @assert length(free) > 1 && await(() -> length(idle()) == length(free))

    woken = last(idle())
    while_held(woken) do
        body = H._spawn_later(Threads.threadid, :interactive)
        @assert await(() -> istaskdone(body)) && fetch(body) in setdiff(free, woken)
    end

    @assert await(() -> length(idle()) == length(free))
    go_on, started = Base.Event(), Threads.Atomic{Int}(0)
    body = H._spawn_later(:interactive) do
        started[] = Threads.threadid()
        wait(go_on)
        Threads.threadid()
    end
    @assert await(() -> started[] in free)
    while_held(started[]) do
        notify(go_on)
        @assert await(() -> istaskdone(body)) && fetch(body) in setdiff(free, started[])
    end

    followed = Threads.Atomic{Int}(0)
    @eval H _follow_here(follow, pool::Symbol) =
        (Threads.atomic_add!($followed, 1); _follow(follow, pool))
    @htmx struct TakenApp
        @fresh @get where_am_i() = HTTP.Response(200, string(Threads.threadid()))
    end
    route!(TakenApp())
    server = serve(; host="127.0.0.1", port=0, listenany=true, async=true, access_log=nothing)
    ask() = parse(Int, String(HTTP.get("http://127.0.0.1:$(HTTP.port(server))/where_am_i";
                                       readtimeout=60, retry=false).body))
    ask()                               # the route's first run
    H._LATER_CLAIM_SPIN[] = 30.0        # "at once", on any host
    @assert all(in(free), [ask() for _ in 1:5]) && followed[] == 0
    H._LATER_CLAIM_SPIN[] = 0.0
    @assert all(in(free), [ask() for _ in 1:5]) && followed[] == 5
    close(server)
    """
    children = map(("2,2", "3,3")) do threads
        cmd = `$(Base.julia_cmd()) --startup-file=no -t $threads --project=$(Base.active_project()) -e $code`
        run(pipeline(cmd; stdout, stderr); wait=false)
    end
    @test all(success, children)
end

"""
The body of a request that waits for its whole answer runs on a `:default`
thread and is otherwise the request's own: it sees what a middleware put into the
task's storage, and its failure is recorded with the place it was thrown. A
`@direct` body stays on the request's thread. Waiting does not pin the request's
task to its thread: without interactive threads (`-t 3`) a slow body may take that
thread next, and with it the later requests of the connection.
"""
@testitem "a body computed for a waiting request belongs to that request" tags=[:integration, :server] begin
    code = raw"""
    using HTMXObjects, HTTP
    import HTMXObjects: h
    const H = HTMXObjects
    where_am_i() = "$(Threads.threadid()) $(get(task_local_storage(), :caller, "nobody"))"
    @noinline thrown_in_the_body() = throw(DomainError(-1, "body failed"))
    @htmx struct PlainApp
        @get memoized(; n::Int) = h.p("$n $(where_am_i())")
        @fresh @get fresh(; n::Int) = h.p("$n $(where_am_i())")
        @get response(; n::Int)::HTTP.Response = HTTP.Response(202, "<p>$n $(where_am_i())</p>")
        @post form(; n::Int) = h.p("$n $(where_am_i())")
        @fresh @direct @get direct(; n::Int) = h.p("$n $(where_am_i())")
        @get fails(; n::Int) = n == 0 ? h.p("fine") : thrown_in_the_body()
    end
    movable, pinned = Threads.Atomic{Int}(0), Threads.Atomic{Int}(0)
    named(handler) = req -> begin
        task_local_storage(:caller, HTTP.header(req, "X-Caller", "?"))
        current_task().sticky && return handler(req)
        Threads.atomic_add!(movable, 1)
        answer = handler(req)
        current_task().sticky && Threads.atomic_add!(pinned, 1)
        answer
    end
    requests = Threads.nthreads(:interactive) > 0 ? :interactive : :default
    route!(PlainApp())
    errors = H.ERROR_DIR[] = mktempdir()
    server = serve(; host="127.0.0.1", port=0, listenany=true, async=true, access_log=nothing,
                   middleware=[named])
    ask(path; method="GET", caller="me") =
        HTTP.request(method, "http://127.0.0.1:$(HTTP.port(server))$path", ["X-Caller" => caller];
                     status_exception=false, readtimeout=60)
    # The first request of a route is answered on a `:default` thread as a whole.
    for (path, method, status) in (("/memoized", "GET", 200), ("/fresh", "GET", 200),
            ("/response", "GET", 202), ("/form", "POST", 200), ("/direct", "GET", 200)), n in 1:3
        answer = ask("$path?n=$n"; method, caller="caller$n")
        @assert answer.status == status
        (_, asked, tid, caller) = match(r"((\d) (\d+) (\w+))</p>", String(answer.body)).captures
        @assert asked == string(n) && caller == "caller$n"
        pool = path == "/direct" ? requests : :default
        n == 1 || @assert Threads.threadpool(parse(Int, tid)) === pool
    end
    @assert ask("/fails?n=0").status == 200
    failed = ask("/fails?n=1")
    @assert failed.status == 500
    log = read(joinpath(errors, HTTP.header(failed, "X-HTMXO-Error-Id") * ".log"), String)
    @assert occursin("body failed", log) && occursin("thrown_in_the_body", log)
    # Requests on threads of their own are pinned from the start.
    @assert pinned[] == 0 && (movable[] > 0) == isempty(H._REQUEST_THREADS)
    close(server)
    """
    children = map(("2,3", "3")) do threads
        cmd = `$(Base.julia_cmd()) --startup-file=no -t $threads --project=$(Base.active_project()) -e $code`
        run(pipeline(cmd; stdout, stderr); wait=false)
    end
    @test all(success, children)
end

@testitem "a request task's failure reaches HTTP.jl as the task's own error" tags=[:unit] begin
    # HTTP.jl tells a client that hung up (an `IOError` such as EPIPE, logged
    # at Debug) from a server fault by the error itself.
    epipe = Base.IOError("write: broken pipe (EPIPE)", Base.UV_EPIPE)
    handle = HTMXObjects._spawning_stream_handler(_ -> throw(epipe), :interactive)
    stack = try
        handle(nothing)
        nothing
    catch err
        @test err === epipe
        current_exceptions()
    end
    # The `TaskFailedException` stays beneath it, so a logged exception stack
    # still shows where in the task it failed.
    @test stack !== nothing &&
        [typeof(e.exception) for e in stack] == [TaskFailedException, Base.IOError]
    @test HTMXObjects._spawning_stream_handler(_ -> :done, :interactive)(nothing) === nothing
end

"""
A client that leaves while its answer is written: a buffered answer released
after the client closed, and an event stream the client closes after its first
event. HTTP.jl 2 fails the buffered write, HTTP.jl 1.x the head it writes once
more after the event stream ends; it logs either as a hang-up only when it sees
the error itself. The shape `serve(; parallel)` used before is the positive
control: it logs these hang-ups as Errors.
"""
@testitem "a client that hangs up is not a server error with serve(; parallel)" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    using Sockets, Logging
    using HTTP.WebSockets: send

    struct ServerRecords <: AbstractLogger
        levels::Vector{LogLevel}
        lock::ReentrantLock
    end
    Logging.min_enabled_level(::ServerRecords) = Logging.Debug
    Logging.shouldlog(::ServerRecords, args...) = true
    Logging.catch_exceptions(::ServerRecords) = true
    Logging.handle_message(r::ServerRecords, level, args...; kw...) =
        lock(() -> push!(r.levels, level), r.lock)

    const HANGUP_RELEASE = Channel{Nothing}(Inf)
    const HANGUP_BODY = repeat("x"^1023 * "\n", 8 * 1024)   # 8 MiB
    @htmx struct ServeHangupApp
        @get hangup_answer() = (take!(HANGUP_RELEASE);
            HTTP.Response(200, ["Content-Type" => "text/plain"], HANGUP_BODY))
        @sse hangup_feed() = begin
            for i in 1:2000
                send(__sse__, "event $i " * "y"^4000; event="tick") || break
                sleep(0.002)
            end
            "done"
        end
    end
    route!(ServeHangupApp())

    function hang_up_on_answer(port)
        sock = connect(ip"127.0.0.1", port)
        write(sock, "GET /hangup_answer HTTP/1.1\r\nHost: 127.0.0.1:$port\r\n\r\n")
        close(sock)
        sleep(0.2)
        put!(HANGUP_RELEASE, nothing)
    end
    function hang_up_on_stream(port)
        sock = connect(ip"127.0.0.1", port)
        watchdog = Timer(_ -> close(sock), 60)
        write(sock, "GET /hangup_feed HTTP/1.1\r\nHost: 127.0.0.1:$port\r\n" *
                    "Accept: text/event-stream\r\n\r\n")
        readuntil(sock, "event: tick")
        close(watchdog)
        close(sock)
    end

    inner = HTMXObjects._stream_handler(HTMXObjects._request_pipeline([], nothing, nothing))
    # Error-level records the server logs while clients hang up on `handle`.
    function server_errors(handle)
        records = ServerRecords(LogLevel[], ReentrantLock())
        port = free_port()
        server = with_logger(() -> HTTP.listen!(handle, "127.0.0.1", port), records)
        try
            for _ in 1:3
                hang_up_on_answer(port)
                hang_up_on_stream(port)
                sleep(0.5)
            end
            sleep(1)
        finally
            close(server)
        end
        lock(() -> count(>=(Logging.Error), records.levels), records.lock)
    end

    @test server_errors(stream -> wait(Threads.@spawn :interactive inner(stream))) >= 1
    @test server_errors(HTMXObjects._spawning_stream_handler(inner, :interactive)) == 0
end
