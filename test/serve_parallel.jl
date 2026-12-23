using TestItemRunner

@testitem "serve(; parallel) picks the request threadpool and warns only when threads sit unused" tags=[:unit] begin
    pool(parallel, interactive, default, http) =
        HTMXObjects._request_threadpool(parallel, interactive, default, VersionNumber(http))

    # HTTP.jl 2 already runs each connection on `:interactive`: the default uses a
    # sized interactive pool, so it must not warn that the pool is unused. With a
    # second interactive thread it spawns each request too, which keeps the
    # request off thread 1; with one or none there is nowhere else to go.
    @test pool(false, 32, 32, "2.8.0") == (:interactive, nothing)
    @test pool(false, 2, 8, "2.8.0") == (:interactive, nothing)
    @test pool(false, 1, 8, "2.8.0") == (nothing, nothing)
    @test pool(false, 0, 1, "2.8.0") == (nothing, nothing)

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

    @htmx struct PlacementApp
        @get where_am_i() = HTTP.Response(200, string(Threads.threadid()))
        @get blocked_answer(; seconds::Float64=1.5) =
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
        @test !isempty(results["operations"]) && issubset(results["operations"], [2, 3, 4])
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

    # Through a route: a run that failed leaves the next one a first run; once
    # one has ended, operations start on the request's pool. Treebars is not
    # loaded, so a request answers its operation's own result.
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
    @assert Threads.threadpool(parse(Int, ask())) === pool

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
        @assert maximum(fetch.(bodies)) > 1.0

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
    # that operation has not ended: its next one neither waits nor moves.
    @assert H._route_ran((HeldApp, :slow, H.Verb{:GET}))
    ask("/slow")
    (kind, tid) = take!(LOG)
    @assert kind === :body && Threads.threadpool(tid) === :interactive && !isready(LOG)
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
