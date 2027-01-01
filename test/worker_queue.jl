using TestItemRunner

# The HTMXObjects half of the frontend/backend process split (brief
# HTMXObjects:process-split `wworuo`, GO `1j4ws7y`): `configure_job_queue!`
# forwards the worker count and runs a stall watchdog; a part a worker-bound body
# sends ahead comes back as a DynamicObjects requester message; and a `@queued`
# route of a real package computes in the worker process end to end.

@testitem "configure_job_queue! takes workers and worker_stall" tags=[:unit] begin
    using HTMXObjects, Test

    settings = configure_job_queue!()
    @test settings.workers isa Int && settings.worker_stall == Inf
    @test configure_job_queue!(; workers=0).workers == 0
    @test_throws ArgumentError configure_job_queue!(; workers=-1)
    @test_throws ArgumentError configure_job_queue!(; worker_stall=0)
    @test configure_job_queue!(; worker_stall=120).worker_stall == 120
    @test configure_job_queue!(; worker_stall=Inf).worker_stall == Inf
    try
        @test configure_job_queue!(; workers=1).workers == 1
    finally
        configure_job_queue!(; workers=settings.workers)
    end
    # A workers call leaves the other settings as they were.
    @test configure_job_queue!(; workers=0).max_running == settings.max_running
    @test configure_job_queue!().abandon_after == settings.abandon_after

    # The watchdog's inputs: this process's CPU time is readable on Linux and
    # moves when it works; the stall exception names what happened.
    ticks = HTMXObjects._process_cpu_ticks(getpid())
    if Sys.islinux()
        @test ticks isa Int
        let s = 0.0, t0 = time()
            while time() - t0 < 0.15; s += rand(); end
        end
        @test HTMXObjects._process_cpu_ticks(getpid()) >= ticks
    else
        @test ticks === nothing
    end
    @test HTMXObjects._process_cpu_ticks(-1) === nothing
    msg = sprint(showerror, HTMXObjects._WorkerStalled(4242, 2, 61.4))
    @test occursin("pid 4242", msg) && occursin("2 computation", msg) && occursin("61 s", msg)
    @test haskey(HTMXObjects.runtime_snapshot().process, :worker)
end

@testitem "a pool of workers takes DynamicObjects' options, shows each process and restarts the stalled one" tags=[:unit] begin
    using HTMXObjects, Test
    settings = configure_job_queue!()
    # `worker_start=:lazy`: configuring the pool starts no process.
    try
        @test configure_job_queue!(; workers=3, worker_idle_timeout=600, worker_reply_warn_bytes=2^20).workers == 3
        @test_throws ArgumentError configure_job_queue!(; worker_idle_timeout=-1)
        @test contains(repr("text/html", system_load_panel("/load")), "<dt>Workers</dt><dd>configured, not running</dd>")
    finally
        configure_job_queue!(; workers=settings.workers, worker_idle_timeout=300, worker_reply_warn_bytes=2^26)
    end
    @test_throws MethodError configure_job_queue!(; worker_idle=3)

    process(pid, in_flight, at) = (; running=!isnothing(pid), pid, started_at=isnothing(pid) ? nothing : 0.0,
        in_flight, last_message_at=at)
    pool = (; workers=3, running=true, pid=nothing, started_at=nothing, in_flight=3, last_message_at=nothing,
        processes=[process(11, 2, 90.0), process(12, 1, 40.0), process(nothing, 0, nothing)])
    texts(status) = [repr("text/html", x) for x in HTMXObjects._worker_dl_items(status, 100.0)]
    @test texts(pool) == ["<dt>Workers</dt>", "<dd>pid 11, 2 in flight, last message 10 s ago</dd>",
        "<dd>pid 12, 1 in flight, last message 60 s ago</dd>", "<dd>1 more not running</dd>"]
    one = (; workers=1, process(11, 0, nothing)...)
    @test texts(one) == ["<dt>Worker</dt>", "<dd>pid 11, 0 in flight</dd>"]

    # Process 12 is silent and uses no CPU time; 11 sends messages; 13 is
    # silent while it computes; 14 has nothing to do.
    seen = Dict{Any,Any}()
    ticks = Dict(11 => 5, 12 => 5, 13 => 5, 14 => 5)
    step(now, processes) = HTMXObjects._stalled_workers!(seen, processes, 60, now; ticks=pid -> ticks[pid])
    busy(now) = [process(11, 1, now - 1), process(12, 2, 10.0), process(13, 1, 10.0), process(14, 0, 10.0)]
    @test isempty(step(20.0, busy(20.0)))
    ticks[13] = 9
    @test [(p.pid, p.in_flight, p.quiet) for p in step(100.0, busy(100.0))] == [(12, 2, 80.0)]
    @test sort(collect(keys(seen))) == [11, 12, 13]
    # A process that has ended is forgotten.
    @test isempty(step(110.0, [process(11, 1, 109.0)])) && collect(keys(seen)) == [11]
end

@testitem "worker routes preserve request parameters through parent and nested mounts" setup=[FreshTransportFixtures, WorkerAppFixtures] tags=[:integration, :workers] begin
    using HTMXObjects, Test
    import HTMXObjects: _clear_operation_polls!

    function completed(response)
        body = body_text(response)
        running(body) || return body
        url = poll_url(body)
        answer = Ref(body)
        timedwait(240.0; pollint=0.25) do
            answer[] = body_text(hx_get(url))
            !running(answer[])
        end === :ok || error("worker parameter request never settled: $url\n$(answer[])")
        answer[]
    end
    try
        for workers in (0, 1), kind in (:request, :retained, :custom)
            configure_job_queue!(; workers)
            _clear_operation_polls!()
            provider = kind === :retained ? RootProvider(; scope=:job, key=_->:parameters,
                retention=RootRetention()) : kind === :custom ?
                RootProvider((T, ctx) -> T(; __req__=ctx.request)) : RootProvider()
            route!(WorkerApp.ParamApp(); root_provider=provider)
            for (dataset, version) in (("tiny", 1), ("another", 2))
                query = "dataset=$dataset&data_version=$version&tags=a&tags=b&child=9&method=sample&level=2&optional=7&enabled=true"
                body = completed(hx_get("/fit/results?$query"))
                @test contains(body, "dataset=$dataset version=$version tags=a,b child=9 method=sample")
                @test contains(body, "level=2 optional=7")
                pid = match(r"pid=(\d+)", body)
                @test pid !== nothing
                @test (parse(Int, pid.captures[1]) == getpid()) == (workers == 0)
                nested = completed(hx_get("/nested/deeper/results?$query"))
                @test contains(nested, "dataset=$dataset version=$version tags=a,b")
            end
            # The form wins over the query; a blank form field falls back to it.
            body = completed(hx_post("/fit/results?dataset=query&data_version=7&tags=q",
                "dataset=form&data_version=&tags=x&tags=y&child=11&method=post"))
            @test contains(body, "dataset=form version=7 tags=x,y child=11 method=post")
            untyped = completed(dispatch(:POST, "/fit/results";
                headers=["HX-Request" => "true"], body="dataset=no-content-type&data_version=8"))
            @test contains(untyped, "dataset=no-content-type version=8")
            json = completed(dispatch(:POST, "/fit/results?dataset=query&data_version=7&tags=q&note=query";
                headers=["HX-Request" => "true", "Content-Type" => "application/json"],
                body="""{"dataset":"","data_version":8,"tags":[],"child":12,"method":"json","note":null}"""))
            @test contains(json, "dataset= version=8 tags= child=12 method=json note=nothing")
            pid = match(r"pid=(\d+)", json)
            @test pid !== nothing
            @test (parse(Int, pid.captures[1]) == getpid()) == (workers == 0)
            defaults = completed(hx_get("/fit/results?optional=99"))
            @test contains(defaults, "dataset=default version=0 tags=default child=3 method=pathfinder")
            @test contains(defaults, "level=1 optional=4")
        end
        route!(WorkerApp.UploadApp())
        form = "--boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"tiny.txt\"\r\nContent-Type: text/plain\r\n\r\nrequested bytes\r\n--boundary--\r\n"
        body = completed(dispatch(:POST, "/received"; headers=["HX-Request" => "true",
            "Content-Type" => "multipart/form-data; boundary=boundary"], body=form))
        @test contains(body, "name=tiny.txt data=requested bytes")
        @test !contains(body, "pid=$(getpid()) ")
    finally
        configure_job_queue!(; workers=0, worker_stall=Inf)
        _clear_operation_polls!()
    end
end

@testitem "remounting a parameter snapshot with a live request uses the new request" setup=[WorkerAppFixtures] tags=[:unit] begin
    using HTMXObjects, Test, HTTP
    first = HTTP.Request("GET", "/?dataset=first&data_version=1")
    second = HTTP.Request("GET", "/?dataset=second&data_version=2")
    app = DynamicObjects.remount(WorkerApp.ParamApp(); __req__=first,
        __param_request__=HTMXObjects._param_request(first))
    @test app.fit.dataset == "first"
    rebound = DynamicObjects.remount(app; __req__=second)
    @test rebound.fit.dataset == "second"
    @test rebound.nested.deeper.data_version == 2
    @test app.fit.dataset == "first"
end

@testitem "a part sent ahead from a worker lands on the requesting operation's list through DynamicObjects' requester message" tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, _SentAhead, _SENT_AHEAD, _sent_ahead_parts, _receive_sent_ahead!

    send = HTMXObjects.DynamicObjects.send_to_requester
    # In the requesting operation's scope (where DynamicObjects runs the
    # handler for a message from the worker), the part lands on its list.
    sink = _SentAhead()
    HTMXObjects.ScopedValues.with(_SENT_AHEAD => sink) do
        send(:htmxo_sent_ahead, "<p>from the worker</p>")
        send(:htmxo_sent_ahead, "<p>and again</p>")
    end
    @test last.(_sent_ahead_parts(sink, 0)) == ["<p>from the worker</p>", "<p>and again</p>"]
    @test first.(_sent_ahead_parts(sink, 1)) == [2]
    # Outside an operation the message is dropped, as `send_ahead` is.
    @test send(:htmxo_sent_ahead, "<p>nowhere</p>") === nothing
    @test send_ahead(h.p("nowhere")) === nothing
    @test length(_sent_ahead_parts(sink, 0)) == 2
    @test _receive_sent_ahead!("<p>outside</p>") === nothing
end

# The toy application is a real package (`test/fixtures/worker_app/WorkerApp`):
# the worker loads the package that defines the root object's type.
@testmodule WorkerAppFixtures begin
    const FIXTURES = joinpath(@__DIR__, "fixtures", "worker_app")
    FIXTURES in LOAD_PATH || push!(LOAD_PATH, FIXTURES)
    using WorkerApp
    export WorkerApp
end

@testitem "configure_job_queue! preloads a worker with its launch flags before the first job and after restart" setup=[WorkerAppFixtures] tags=[:integration, :workers] begin
    using HTMXObjects, Test
    import DynamicObjects

    initial = configure_job_queue!()
    @test_throws ArgumentError configure_job_queue!(; worker_start=:invalid, worker_stall=30)
    @test_throws ArgumentError configure_job_queue!(; worker_preload=[42], abandon_after=30)
    @test configure_job_queue!() == initial

    mktempdir() do dir
        withenv("HTMXO_TEST_WORKER_LAUNCH_DIR" => dir) do
            # The worker status alone can become ready before package initialization.
            function preloaded_worker(previous_pid)
                ready = timedwait(240; pollint=0.1) do
                    s = DynamicObjects.worker_status()
                    s.running && s.pid != previous_pid && isfile(joinpath(dir, string(s.pid)))
                end
                ready === :ok || error("worker package did not initialize: $(DynamicObjects.worker_status())")
                pid = DynamicObjects.worker_status().pid
                @test pid != getpid()
                @test parse.(Int, readlines(joinpath(dir, string(pid)))) == [2, 1, 1, 768 * 1024^2]
                pid
            end
            try
                flags = ["--threads=2,1", "--gcthreads=1", "--heap-size-hint=768M"]
                settings = configure_job_queue!(; workers=1, worker_start=:now,
                    worker_preload=[WorkerApp], worker_exeflags=flags)
                @test keys(settings) == keys(initial)
                @test settings.workers == 1
                first_pid = preloaded_worker(nothing)
                @test configure_job_queue!(; max_running=1).max_running == 1
                DynamicObjects.restart_worker!()
                second_pid = preloaded_worker(first_pid)
                @test WorkerApp.FaultApp().heavy_probe(1).pid == second_pid

                # A stale preload entry would fail the next job. Empty lists must
                # reach the backend even in a call that does not set workers.
                configure_job_queue!(; workers=0, worker_start=:lazy)
                missing_pkg = Base.PkgId(Base.UUID("d043fb38-d12e-45e2-a8cc-60fe004b8950"), "AbsentWorkerTestPackage")
                configure_job_queue!(; worker_preload=[missing_pkg])
                configure_job_queue!(; worker_preload=[], worker_exeflags=[])
                configure_job_queue!(; workers=1)
                @test !DynamicObjects.worker_status().running
                pid = WorkerApp.FaultApp().heavy_probe(2).pid
                @test pid != getpid() && pid != second_pid
                @test last(readlines(joinpath(dir, string(pid)))) == string(Int(Base.JLOptions().heap_size_hint))
            finally
                configure_job_queue!(; workers=0, worker_start=:lazy, worker_exeflags=[],
                    worker_preload=[], max_running=initial.max_running,
                    worker_stall=initial.worker_stall, abandon_after=initial.abandon_after)
            end
        end
    end
end

@testitem "a @queued route of a package computes in the worker process, and its part sent ahead reaches the page" setup=[FreshTransportFixtures, WorkerAppFixtures] tags=[:integration, :workers] begin
    using HTMXObjects, Test
    import HTMXObjects: _clear_operation_polls!

    _clear_operation_polls!()
    route!(WorkerApp.App())
    # A cold worker loads HTMXObjects and the fixture package first.
    function settle_slowly(url; seconds=240.0)
        body = Ref("")
        ok = timedwait(seconds; pollint=0.25) do
            body[] = body_text(hx_get(url))
            !running(body[])
        end
        ok === :ok || error("operation never settled within $(seconds) s: $(url)\n$(body[])")
        body[]
    end
    try
        configure_job_queue!(; workers=1)
        # A live request's reader is private; the fixtures' `dispatch` is
        # public outside any request, so the private requests say so.
        private_get(target) = dispatch(:GET, target;
            headers=["HX-Request" => "true"], audience=:private)
        # The heavy route's value names the worker's pid, not this process's.
        first = body_text(private_get("/heavy?n=1"))
        done = running(first) ? settle_slowly(poll_url(first)) : first
        pid = match(r"heavy pid=(\d+)", done)
        @test pid !== nothing
        @test parse(Int, pid.captures[1]) != getpid()
        status = HTMXObjects.DynamicObjects.worker_status()
        @test status.running && status.pid == parse(Int, pid.captures[1])
        # The worker binds the answer's page language (the app declares
        # `__lang__ = "de"`) and the reader's audience around the
        # computation, as this process does for its light route: a private
        # request's answer reads private, a public request's public.
        light = body_text(private_get("/light"))
        @test contains(light, "light pid=$(getpid()) lang=de audience=private")
        @test contains(done, "n=1 lang=de audience=private")
        public = body_text(hx_get("/heavy?n=2"))
        public = running(public) ? settle_slowly(poll_url(public)) : public
        @test contains(public, "heavy pid=$(status.pid) n=2 lang=de audience=public report=false")
        # A report's request is one in the worker too (`page_report`).
        report = body_text(dispatch(:GET, "/heavy?n=3"; headers=["HX-Request" => "true"], report=true))
        report = running(report) ? settle_slowly(poll_url(report)) : report
        @test contains(report, "heavy pid=$(status.pid) n=3 lang=de audience=public report=true")
        # The app's own progress words (`__progress_texts__`) are there for a
        # tree the worker draws, its words for a package's note included.
        drawn = body_text(hx_get("/drawn"))
        drawn = running(drawn) ? settle_slowly(poll_url(drawn)) : drawn
        @test contains(drawn, "drawn pid=$(status.pid)")
        @test contains(drawn, "Simulator startet") && !contains(drawn, "Pakete werden geladen")
        # A part the worker sends ahead reaches the running poller's answer
        # before the route finishes, and the finished answer replaces it.
        gate = tempname()
        started = body_text(hx_get("/ahead?gate=$(gate)"))
        @test running(started)
        poll = poll_url(started)
        seen = Ref("")
        @test timedwait(240.0; pollint=0.25) do
            seen[] = body_text(hx_get(poll))
            contains(seen[], "ahead-part pid=") || !running(seen[])
        end === :ok
        @test contains(seen[], "ahead-part pid=$(status.pid)")
        @test running(seen[])
        touch(gate)
        @test timedwait(30.0; pollint=0.1) do
            contains(body_text(hx_get(poll)), "lazy-part pid=$(status.pid)")
        end === :ok
        touch(gate * ".finish")
        finished = settle_slowly(poll)
        @test contains(finished, "ahead-done pid=$(status.pid) built=true")
        blocking = dispatch(:GET, "/ahead"; headers=["HX-Request" => "true"],
                            operation_policy=:blocking)
        @test contains(body_text(blocking), "ahead-done pid=$(status.pid) built=false")
        @test !contains(finished, "ahead-part pid=")
        # The runtime panel names the worker.
        panel = repr(MIME"text/html"(), system_load_panel("/load"))
        @test contains(panel, "Worker") && contains(panel, "pid $(status.pid)")
    finally
        configure_job_queue!(; workers=0, worker_stall=Inf)
        _clear_operation_polls!()
    end
end

# Snag `caller-fault-in-53f41794`: a refusal raised in the worker reaches this
# process as itself (DynamicObjects 0.5.13), so nothing about the answer depends
# on `workers`. Before, each of these answered 500 with the message lost.
@testitem "a caller fault raised in a worker answers as it does in this process" setup=[FreshTransportFixtures, WorkerAppFixtures] tags=[:integration, :workers] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: _clear_operation_polls!

    # With Revise loaded, a server fault names its log file instead of its id.
    masked(body) = replace(body, r"Error ID: (<code>|`)[0-9a-f]+(</code>|`)" => "Error ID: <id>",
        r"caught an error: (<code>|`)[^<`]+(</code>|`)" => "caught an error: <log>",
        r"pid=\d+" => "pid=<pid>")
    # A cold worker loads HTMXObjects and the fixture package first.
    function polled(path; seconds=240.0)
        answer = Ref(body_text(hx_get(path)))
        running(answer[]) || return answer[]
        url = poll_url(answer[])
        timedwait(seconds; pollint=0.25) do
            answer[] = body_text(hx_get(url))
            !running(answer[])
        end === :ok || error("operation never settled within $(seconds) s: $path\n$(answer[])")
        answer[]
    end
    # An operation's terminal wraps its answer when it ends a poll, and the poll's
    # status depends on timing, so a browser's row compares the answer itself.
    article(body) = masked(something(match(r"<article.*</article>"s, body), (; match=body)).match)

    # path => (status, what the message says)
    faults = [
        "/timecourse?n=0" => (400, "new subjects need at least 1 subject, got 0"),
        "/options?fit=not-a-fit" => (400, "Invalid value for parameter fit"),
        "/memoized?k=0" => (404, "unknown k 0"),
        "/required" => (400, "Missing required parameter: must"),
        "/typed?n=abc" => (400, "Invalid value for parameter n"),
        "/typed?colour=blue" => (400, "red"),
        "/typed?wait=soon" => (400, "Millis"),
        "/probe?k=0" => (409, "probe 0 is refused"),
    ]
    old_dir = HTMXObjects.ERROR_DIR[]
    try
        mktempdir() do dir
            HTMXObjects.ERROR_DIR[] = dir
            log_of(response) = read(joinpath(dir, HTTP.header(response, "X-HTMXO-Error-Id") * ".log"), String)
            answers = Dict{Int,Dict{Any,Any}}()
            printouts = Dict{Int,Any}()
            for workers in (0, 1)
                configure_job_queue!(; workers)
                _clear_operation_polls!()
                route!(WorkerApp.FaultApp(); root_provider=RootProvider())
                # The worker path is really taken: a computation names its process.
                pid = parse(Int, only(match(r"pid=(\d+)", polled("/timecourse?n=2")).captures))
                @test (pid == getpid()) == (workers == 0)
                seen = answers[workers] = Dict{Any,Any}()
                for (path, (status, message)) in faults
                    for (kind, headers) in (:markdown => ["Accept" => "text/markdown"], :html => Pair{String,String}[])
                        response = dispatch(:GET, path; headers, operation_policy=:blocking)
                        body = masked(body_text(response))
                        @test (path, kind, response.status) == (path, kind, status)
                        @test contains(body, message)
                        seen[(path, kind)] = (response.status, body)
                        contains(log_of(response), "status:    $status\n") || @test "log of $path" == "names $status"
                    end
                    seen[(path, :polled)] = article(polled(path))
                    @test contains(seen[(path, :polled)], message)
                end
                # The control: a server fault stays a 500 and says nothing more.
                boom = dispatch(:GET, "/boom"; headers=["Accept" => "text/markdown"], operation_policy=:blocking)
                @test boom.status == 500
                seen[:boom] = (boom.status, masked(body_text(boom)))
                @test !contains(seen[:boom][2], "server fault in the body")
                @test contains(log_of(boom), "server fault in the body")
                # The log keeps what the worker printed, for a refusal and a server fault.
                refused = dispatch(:GET, "/timecourse?n=0"; operation_policy=:blocking)
                printouts[workers] = map((refused, boom)) do response
                    contains(log_of(response), "RemoteComputationError: in worker process $pid")
                end
                route!(WorkerApp.FaultHookApp())
                hooked = dispatch(:GET, "/hooked"; operation_policy=:blocking)
                seen[:hook] = (hooked.status, masked(body_text(hooked)))
                @test contains(seen[:hook][2], "hook saw CallerFault status=422 message=hooked fault")
                @test hooked.status == 422
            end
            @test sort!(collect(keys(answers[1])); by=repr) == sort!(collect(keys(answers[0])); by=repr)
            for (row, answer) in answers[0]
                @test (row => answers[1][row]) == (row => answer)
            end
            @test printouts[0] == (false, false)
            @test printouts[1] == (true, true)
        end
    finally
        HTMXObjects.ERROR_DIR[] = old_dir
        configure_job_queue!(; workers=0, worker_stall=Inf)
        _clear_operation_polls!()
    end
end

@testitem "a server fault raised in a worker shows its cause where the app shows causes" setup=[FreshTransportFixtures, WorkerAppFixtures] tags=[:integration, :workers] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: _clear_operation_polls!

    unescaped(s) = replace(s, "&#39;" => "'", "&quot;" => "\"", "&lt;" => "<", "&gt;" => ">", "&amp;" => "&")
    function cause(body)
        m = match(r"<p><strong>(\w+)</strong></p><pre class=\"htmxo-error-cause\">(.*?)</pre>"s, body)
        m === nothing ? nothing : [unescaped(String(c)) for c in m.captures]
    end
    old_dir = HTMXObjects.ERROR_DIR[]
    try
        mktempdir() do dir
            HTMXObjects.ERROR_DIR[] = dir
            for workers in (0, 1)
                configure_job_queue!(; workers)
                _clear_operation_polls!()
                route!(WorkerApp.ShownFaultApp(); root_provider=RootProvider())
                # A cold worker loads HTMXObjects and the fixture package first.
                boom = dispatch(:GET, "/boom"; headers=["HX-Request" => "true"], operation_policy=:blocking)
                @test cause(body_text(boom)) == ["ErrorException", "server fault shown\nits second line"]
                @test contains(body_text(boom), "<summary>Log entry <code>")
                # An exception that holds the app cannot cross: the worker's
                # printout up to its backtrace stands for it.
                held = cause(body_text(dispatch(:GET, "/held"; headers=["HX-Request" => "true"],
                                                operation_policy=:blocking)))
                # A caller fault that names its input names it across the process boundary.
                named = dispatch(:GET, "/param_fault"; headers=["HX-Request" => "true"],
                                 operation_policy=:blocking)
                @test HTTP.header(named, "X-HTMXO-Error-Param") == "regimen"
                @test contains(body_text(named), "data-htmxo-param=\"regimen\"")
                if workers == 0
                    @test held == ["HeldFault", "the held fault's message"]
                else
                    @test held[1] == "RemoteComputationError"
                    @test contains(held[2], "HeldFault: the held fault's message")
                    @test !contains(held[2], "Stacktrace:")
                end
            end
        end
    finally
        HTMXObjects.ERROR_DIR[] = old_dir
        configure_job_queue!(; workers=0, worker_stall=Inf)
        _clear_operation_polls!()
    end
end

@testitem "a list of records is typed in the worker process as in this one" setup=[FreshTransportFixtures, WorkerAppFixtures] tags=[:integration, :workers] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: _clear_operation_polls!

    try
        seen = Dict{Int,String}()
        for workers in (0, 1)
            configure_job_queue!(; workers)
            _clear_operation_polls!()
            route!(WorkerApp.RecordsWorkerApp(); root_provider=RootProvider())
            answer = body_text(dispatch(:GET, "/ages?scenarios.1.label=A&scenarios.1.age=40" *
                "&scenarios.2.label=B&scenarios.2.age=30&scenarios.2.on=false&scenarios.3.label=C";
                operation_policy=:blocking))
            pid = parse(Int, only(match(r"pid=(\d+)", answer).captures))
            @test (pid == getpid()) == (workers == 0)
            seen[workers] = replace(answer, r"pid=\d+" => "pid")
            # The request's other inputs reach each record: here, its age does not apply.
            cohort = body_text(dispatch(:GET, "/ages?basis=cohort&scenarios.1.label=A&scenarios.1.age=40";
                operation_policy=:blocking))
            @test contains(cohort, "A=50.0")
        end
        @test seen[0] == seen[1]
        @test contains(seen[1], "A=40.0,C=50.0")
    finally
        configure_job_queue!(; workers=0, worker_stall=Inf)
        _clear_operation_polls!()
    end
end

# Snag `query-url-in-a-w-b1bfa0bb`: `query_url(path, obj)`, `query_url(obj; …)`,
# `hidden_inputs(obj)` and `get_form(…; obj)` forward the `@param`s the request
# set. In the worker an object has no live request, only its snapshot
# (`__param_request__`); before, each raised `MethodError: queryparams(::Nothing)`.
@testitem "links and forms built from an object forward the request's parameters in the worker as in this process" setup=[FreshTransportFixtures, WorkerAppFixtures] tags=[:integration, :workers] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: _clear_operation_polls!

    try
        seen = Dict{Int,String}()
        for workers in (0, 1)
            configure_job_queue!(; workers)
            _clear_operation_polls!()
            route!(WorkerApp.LinkApp(); root_provider=RootProvider())
            answer = body_text(dispatch(:GET, "/sweep/links?dataset=tiny&cursor=2&band=high";
                operation_policy=:blocking))
            m = match(r"links pid=(\d+)", answer)
            m === nothing && error("workers=$workers answered no links:\n$answer")
            @test (parse(Int, only(m.captures)) == getpid()) == (workers == 0)
            seen[workers] = replace(answer, r"pid=\d+" => "pid")
        end
        @test seen[0] == seen[1]
        answer = seen[1]
        # What the request set travels; `level`, left at its default, stays implicit.
        # A URL's parameters, in whatever order `query_url` writes them.
        href(id) = replace(only(match(Regex("id=\"$id\" href=\"([^\"]*)\""), answer).captures), "&amp;" => "&")
        query(url) = (split(url, '?')[1], Set(split(split(url, '?')[2], '&')))
        @test query(href("report")) == ("/sweep/report/high", Set(["dataset=tiny", "cursor=2", "force=false"]))
        @test query(href("next")) == ("/sweep/links", Set(["dataset=tiny", "cursor=3"]))
        @test contains(answer, r"name=\"dataset\"[^>]*value=\"tiny\"|value=\"tiny\"[^>]*name=\"dataset\"")
        @test contains(answer, r"name=\"cursor\"[^>]*value=\"2\"|value=\"2\"[^>]*name=\"cursor\"")
        @test contains(answer, r"name=\"cursor\"[^>]*value=\"1\"|value=\"1\"[^>]*name=\"cursor\"")
        @test !contains(answer, "name=\"level\"")
        @test !contains(answer, "MethodError")
    finally
        configure_job_queue!(; workers=0, worker_stall=Inf)
        _clear_operation_polls!()
    end
end

@testitem "an object with only its request snapshot forwards what that request set; one with no request forwards nothing" setup=[WorkerAppFixtures] tags=[:unit] begin
    using HTMXObjects, Test, HTTP
    import HTMXObjects: _param_request
    req = HTTP.Request("GET", "/sweep/links?dataset=tiny&cursor=2")
    # As DynamicObjects' worker rebuilds it: the snapshot, no live request.
    snapshot_only = WorkerApp.LinkApp(; __param_request__=_param_request(req))
    @test snapshot_only.__req__ === nothing
    child = snapshot_only.sweep
    query(url) = (split(url, '?')[1], Set(split(split(url, '?')[2], '&')))
    @test query(query_url("/r", child; force=false)) == ("/r", Set(["dataset=tiny", "cursor=2", "force=false"]))
    html(nodes) = join(repr(MIME"text/html"(), n) for n in nodes)
    @test html(hidden_inputs(child)) == html(hidden_inputs(; dataset="tiny", cursor=2))
    # The live request wins over a snapshot, as for the `@param` values themselves.
    live = HTTP.Request("GET", "/sweep/links?level=2")
    remounted = DynamicObjects.remount(snapshot_only; __req__=live)
    @test query_url("/r", remounted.sweep) == "/r?level=2"
    # Outside any request nothing was set: only the overrides travel.
    plain = WorkerApp.LinkApp()
    @test query_url("/r", plain.sweep; cursor=4) == "/r?cursor=4"
    @test isempty(hidden_inputs(plain.sweep))
end

@testitem "whole site exports release only their own model values after all pages finish" setup=[WorkerAppFixtures] tags=[:integration, :workers] begin
    using HTMXObjects, Test, Treebars

    function get_body(url; static=nothing, headers=["HX-Request"=>"true"])
        response = dispatch(:GET, url; static, headers, operation_policy=:blocking)
        @test response.status == 200
        String(response.body)
    end
    function is_held(side, key; workers)
        body = get_body("/$(side)_census/$key")
        result = match(r"pid=(\d+) held=(true|false)", body)
        isnothing(result) && error("Unexpected census response for $side: $body")
        @test (parse(Int, result[1]) == getpid()) == (side == "app" || workers == 0)
        result[2] == "true"
    end

    route!(WorkerApp.ExportLifetimeApp())
    settings = configure_job_queue!()
    try
        for workers in (0, 1)
            configure_job_queue!(; workers)
            sides = ("app", "worker")
            live = rand(1:10^8) * 10
            # A standalone static dispatch retains ordinary reuse outside an export.
            cached = [get_body("/$(side)_fit/$live/1"; static=StaticExport()) for side in sides]
            for (i, side) in pairs(sides)
                @test is_held(side, live; workers)
                @test get_body("/$(side)_fit/$live/2") == cached[i]

                # A report groups HTML fragments and ordinary Markdown previews.
                key = live + 4
                DynamicObjects.with_compute_scope() do
                    html = get_body("/$(side)_fit/$key/1"; static=StaticExport())
                    markdown = get_body("/$(side)_fit/$key/2"; headers=["Accept"=>"text/markdown"])
                    @test occursin("fit=$key run=", markdown)
                    @test occursin(strip(markdown), html)
                end
                @test !is_held(side, key; workers)
            end

            for (j, (parallel, broken)) in enumerate(((false, false), (true, false), (true, true)))
                @testset "workers=$workers parallel=$parallel broken=$broken" begin
                    key = live + j
                    pages = ["/$(side)_fit/$key/$embed" for side in sides for embed in 1:2]
                    append!(pages, ["/$(side)_fit/$live/3" for side in sides])
                    first_generation = Dict{String,String}()
                    mktempdir() do dir
                        if broken
                            err = try
                                export_site(dir; pages=[pages; "/absent_export_page"], parallel)
                                nothing
                            catch err
                                err isa StaticSiteIncomplete || rethrow()
                                err
                            end
                            @test err isa StaticSiteIncomplete
                            @test !isnothing(err) && any(p -> first(p) == "/absent_export_page", err.failed)
                        else
                            @test export_site(dir; pages, parallel).files >= 6
                        end
                        for side in sides
                            page(k, embed) = read(joinpath(dir, static_file_name("/$(side)_fit/$k/$embed")), String)
                            first_page = page(key, 1)
                            @test occursin("fit=$key run=", first_page)
                            @test first_page == page(key, 2)
                            first_generation[side] = first_page
                            @test occursin(cached[side == "app" ? 1 : 2], page(live, 3))
                        end
                    end
                    for side in sides
                        @test !is_held(side, key; workers)
                        @test is_held(side, live; workers)
                    end
                    if broken
                        mktempdir() do dir
                            export_site(dir; pages, parallel)
                            for side in sides
                                path = static_file_name("/$(side)_fit/$key/1")
                                page = read(joinpath(dir, path), String)
                                @test occursin("fit=$key run=", page)
                                @test page != first_generation[side]
                                @test !is_held(side, key; workers)
                            end
                        end
                    end
                end
            end
        end
    finally
        configure_job_queue!(; workers=settings.workers)
    end
end
