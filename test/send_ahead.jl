using TestItemRunner

# A running `:auto` read showed only its progress tree until the route
# returned. `send_ahead(content)` puts finished parts in front of the reader:
# each lands once, in order, above the tree, and the finished answer replaces
# them (snag `an-auto-read-on-8585ef04`, design decision `036a5ea`).
@testmodule SentAheadFixtures begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h, Raw

    export AheadApp, AheadFailingApp, AheadSharedApp, AheadBrowserApp, AheadRowsApp, reset_ahead!, reset_cells!, ran!,
        release!, runs, poll_url, stream_token, open_stream, events_until, frames, carriers,
        BEACONS, beacon, seen, outcome, ahead_frames, aheads_until

    const ahead_lock = ReentrantLock()
    const gates = Dict{String,Base.Event}()
    const counts = Dict{String,Int}()
    const BEACONS = Tuple{Float64,String}[]

    function reset_ahead!()
        lock(ahead_lock) do
            foreach(notify, values(gates))   # free what an earlier item left waiting
            empty!(gates)
            empty!(counts)
            empty!(BEACONS)
        end
        HTMXObjects._clear_operation_polls!()
        nothing
    end

    gate(key) = lock(() -> get!(Base.Event, gates, key), ahead_lock)
    release!(key) = notify(gate(key))
    runs(key) = lock(() -> get(counts, key, 0), ahead_lock)
    beacon(text) = lock(() -> findfirst(b -> b[2] == text, BEACONS), ahead_lock)

    # Sends a part, waits for `<key>-1`, sends another, waits for `<key>-2`.
    function staged(key)
        lock(() -> (counts[key] = get(counts, key, 0) + 1), ahead_lock)
        send_ahead(h.p("first-$key"; id="first-$key"))
        wait(gate("$key-1"))
        send_ahead() do
            lock(() -> (counts["preview-$key"] = get(counts, "preview-$key", 0) + 1), ahead_lock)
            h.p("second-$key"; id="second-$key")
        end
        wait(gate("$key-2"))
        h.p("final-$key"; id="final-$key")
    end

    @htmx struct AheadApp
        "A page"
        @get ahead_page() = h.p("page")
        "A slow fresh read that sends two parts ahead"
        @fresh @get ahead_fresh(; key::String) = staged(key)
        "A slow read that sends nothing ahead"
        @fresh @get ahead_quiet(; key::String) = (wait(gate("$key-1")); h.p("quiet-$key"))
        "A read that finishes within the grace period"
        @fresh @get ahead_fast(; key::String) =
            (send_ahead(h.p("fast-part-$key"));
             send_ahead(() -> error("ineligible preview was built")); h.p("fast-$key"))
    end

    # Sends a part, and fails: at once, or after `<key>-1` and another part.
    function failing(key; slow=false)
        send_ahead(h.p("first-$key"))
        slow || send_ahead(() -> error("ineligible preview was built"))
        if slow
            wait(gate("$key-1"))
            send_ahead(h.p("second-$key"))
        end
        error("failed-$key")
    end

    @htmx struct AheadFailingApp
        __error__(err, uid) = contains(sprint(showerror, err), "failed-hook") ?
            hx_response(h.p("told by the app"); toast="Failed") : default_error()
        "A page"
        @get ahead_page() = h.p("page")
        "A read that fails within the grace period"
        @fresh @get ahead_fails(; key::String) = failing(key)
        "One that fails on the request's own task"
        @direct @get ahead_fails_direct(; key::String) = failing(key)
        "An action that fails later"
        @post ahead_fails_late(; key::String) = failing(key; slow=true)
    end

    # Run `path`, a `staged` route, to its end before a page asks for it. The
    # first poller of a route whose body still compiles comes before its parts.
    function ran!(path)
        foreach(release!, ("ran-1", "ran-2"))
        dispatch(:GET, "$path?key=ran"; operation_policy=:blocking)
    end

    # A memoized read on a retained root, so several requests follow one
    # computation (the default root is built fresh for each request).
    @htmx struct AheadSharedApp
        "A slow memoized read that sends two parts ahead"
        @get ahead_shared(; key::String) = staged(key)
        @get ahead_preview_page() = lazy("/ahead_previews?key=survey"; id="survey")
        @fresh @get ahead_inline() = begin
            send_ahead(() -> error("built an inline preview"))
            h.p("inline")
        end
        "A slow memoized read whose first run fails after its part"
        @get ahead_flaky(; key::String) = flaky(key)
        @get ahead_previews(; key::String) = preview_stages(key)
    end

    # Every run sends one part that names it. The first run then fails.
    function flaky(key)
        run = lock(() -> (counts[key] = get(counts, key, 0) + 1), ahead_lock)
        send_ahead(h.p("run-$run-$key"; id="run-$run-$key"))
        wait(gate("$key-$run"))
        run == 1 && error("run 1 of $key failed")
        h.p("final-$key"; id="final-$key")
    end

    function preview_stages(key)
        first = true
        for stage in 1:4
            wait(gate("$key-$stage"))
            send_ahead() do
                nested = dispatch(:GET, "/ahead_inline"; operation_policy=:blocking)
                nested.status == 200 || error("nested blocking preview ran")
                lock(() -> (counts["built-$stage"] = 1), ahead_lock)
                node = first ? h.div(; id="preview")("frame") :
                               h.div(; id="preview", hx_swap_oob="true")("update")
                first = false
                node
            end
            lock(() -> (counts["attempted-$stage"] = 1), ahead_lock)
        end
        h.p("done")
    end

    # The beacon the browser driver sent that starts with `prefix`, or `nothing`.
    seen(prefix) = lock(ahead_lock) do
        i = findfirst(b -> startswith(b[2], prefix), BEACONS)
        i === nothing ? nothing : BEACONS[i][2]
    end
    # That beacon, or the one the driver sent when it gave up waiting for it
    # (`no-` before the prefix), which says what it saw instead.
    outcome(prefix) = something(seen(prefix), seen("no-" * prefix), Some(nothing))

    # The browser item's route: a typed-empty "figure" (a list), a script part
    # that adds one row and counts how often it ran, then an out-of-band part
    # that adds another row, then the finished answer.
    function browser_staged(key)
        send_ahead(h.div(; id="frame-$key")(h.p("frame"), h.ul(; id="rows-$key")))
        send_ahead(h.script(Raw("""
            window.__aheadRuns = window.__aheadRuns || {};
            window.__aheadRuns['$key'] = (window.__aheadRuns['$key'] || 0) + 1;
            var li = document.createElement('li'); li.textContent = 'scripted';
            document.getElementById('rows-$key').appendChild(li);
            """)))
        wait(gate("$key-1"))
        send_ahead(() -> h.div(; hx_swap_oob="beforeend:#rows-$key")(h.li("swapped")))
        wait(gate("$key-2"))
        h.p("final-$key"; id="final-$key")
    end

    # Reports to the server: the first part on the page, both rows and how
    # often the script part ran, the finished answer and what is left of the
    # parts; then the same for a refresh of a live element holding a result.
    const BROWSER_DRIVER = h.script(Raw(raw"""
    (function () {
    const start = async function () {
      const sleep = ms => new Promise(r => setTimeout(r, ms));
      const beacon = text => fetch('/ahead_beacon?text=' + encodeURIComponent(text));
      const until = async (test, n) => { for (let i = 0; i < n; i++) { if (test()) return true; await sleep(25); } return false; };
      const runs = key => (window.__aheadRuns || {})[key] || 0;
      const regions = () => document.querySelectorAll('.htmxo-sent-ahead').length;
      await beacon(await until(() => document.querySelector('.htmxo-sent-ahead #frame-browser'), 1200) ? 'frame' : 'no-frame');
      await beacon(await until(() => document.querySelectorAll('#rows-browser li').length === 2, 1200) ?
        'rows:' + runs('browser') : 'no-rows');
      await beacon(await until(() => document.querySelector('#final-browser'), 1200) ?
        'final:' + regions() + ':' + runs('browser') + ':' + !!document.querySelector('#frame-browser') : 'no-final');
      // A live element already shows a result; its refresh's first part replaces it.
      htmx.ajax('GET', '/ahead_browser_part?key=live', { target: '#live', swap: 'innerHTML' });
      await beacon(await until(() => document.querySelector('#live #frame-live'), 1200) ?
        'live-frame:' + !!document.querySelector('#old') : 'no-live-frame');
      await beacon(await until(() => document.querySelector('#live #final-live'), 1200) ?
        'live-final:' + regions() + ':' + runs('live') : 'no-live-final');
    };
    // A page whose route still compiles arrives after `load`, in place of its progress.
    if (document.readyState === 'complete') start(); else window.addEventListener('load', start);
    })();
    """))

    @htmx struct AheadBrowserApp
        __page__(body) = htmx(h.main(body); assets=:vendor, pico_version=nothing,
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false)
        "The page"
        @get ahead_browser() = h.section(
            lazy("/ahead_browser_part?key=browser"; id="part"),
            h.div(; id="live", data_htmxo_live="")(h.p(; id="old")("old result")),
            BROWSER_DRIVER)
        "Its fragment"
        @fresh @get ahead_browser_part(; key::String) = browser_staged(key)
        "Where the driver reports"
        @get ahead_beacon(; text::String="") =
            (lock(() -> push!(BEACONS, (time(), text)), ahead_lock); h.p("ok"))
    end

    # A table's rows sent ahead (snag `sent-ahead-row-u-7508d28c`): a read
    # beside the table sends each row as it is ready; the refresh of a live
    # element holding a table sends one of that table's rows.
    const cells = Dict{String,String}()
    reset_cells!() = lock(ahead_lock) do
        merge!(empty!(cells), Dict("a" => "unread-a", "b" => "unread-b", "c" => "unread-c",
                                   "x" => "old-x", "y" => "old-y"))
    end
    cell(k) = lock(() -> cells[k], ahead_lock)
    set_cell!(k, v) = lock(() -> (cells[k] = v), ahead_lock)
    cells_table(keys, id; kw...) = master_detail_table(["Recipe"], keys; key=identity,
        master=k -> (h.td(h.span(cell(k); id="cell-$k")),), detail=k -> h.p("about $k"), id, kw...)
    recipes(; kw...) = cells_table(["a", "b", "c"], "recipes"; kw...)
    live_recipes(; kw...) = cells_table(["x", "y"], "live-recipes"; kw...)

    function read_rows()
        for (stage, k) in enumerate(("a", "b"))
            wait(gate("rows-$stage"))
            set_cell!(k, "read-$k")
            send_ahead(() -> recipes(; update_rows=k))
        end
        wait(gate("rows-3"))
        h.p("done"; id="rows-done")
    end

    function refresh_live()
        wait(gate("live-1"))
        set_cell!("x", "new-x")
        send_ahead(() -> live_recipes(; update_rows="x"))
        wait(gate("live-2"))
        set_cell!("x", "final-x")
        live_recipes()
    end

    # Reports each row as it changes, with whether the poller still runs,
    # the next row, and how many updates sit inert in a parts region; then the
    # live refresh's row, whether its table is still there, and what is left.
    const ROWS_DRIVER = h.script(Raw(raw"""
    (function () {
    const errors = [];
    const error = console.error;
    console.error = function () {
      errors.push(Array.from(arguments).map(String).join(' '));
      return error.apply(console, arguments);
    };
    window.addEventListener('error', e => errors.push(String(e.message)));
    const start = async function () {
      const sleep = ms => new Promise(r => setTimeout(r, ms));
      const beacon = text => fetch('/ahead_rows_beacon?text=' + encodeURIComponent(text));
      const until = async (test, n) => { for (let i = 0; i < n; i++) { if (test()) return true; await sleep(25); } return false; };
      const text = id => { const el = document.getElementById(id); return el ? el.textContent : null; };
      const polling = () => document.querySelectorAll('.treebar-poller').length > 0;
      const inert = () => document.querySelectorAll('.htmxo-sent-ahead template[data-htmxo-row-updates]').length;
      const regions = sel => document.querySelectorAll(sel + ' .htmxo-sent-ahead').length;
      await beacon((await until(polling, 2400) ? '' : 'no-') + 'rows-polling');
      await beacon((await until(() => text('cell-a') === 'read-a', 2400) ? '' : 'no-') +
        'row-a:' + polling() + ':' + text('cell-a') + ':' + text('cell-b') + ':' + inert());
      await beacon((await until(() => text('cell-b') === 'read-b', 2400) ? '' : 'no-') +
        'row-b:' + polling() + ':' + text('cell-b') + ':' + text('cell-c') + ':' + inert());
      await beacon((await until(() => document.getElementById('rows-done'), 2400) ? '' : 'no-') +
        'rows-done:' + regions('body') + ':' + text('cell-a') + ':' + text('cell-b'));
      htmx.ajax('GET', '/ahead_rows_live', { target: '#live', swap: 'innerHTML' });
      await beacon((await until(polling, 2400) ? '' : 'no-') + 'live-polling');
      await beacon((await until(() => text('cell-x') === 'new-x', 2400) ? '' : 'no-') +
        'live-row:' + polling() + ':' + text('cell-x') + ':' + text('cell-y') + ':' +
        !!document.querySelector('#live table') + ':' + regions('#live'));
      await beacon((await until(() => text('cell-x') === 'final-x', 2400) ? '' : 'no-') +
        'live-final:' + text('cell-x') + ':' + regions('body') + ':' + JSON.stringify(errors));
    };
    // A page whose route still compiles arrives after `load`, in place of its progress.
    if (document.readyState === 'complete') start(); else window.addEventListener('load', start);
    })();
    """))

    @htmx struct AheadRowsApp
        __page__(body) = htmx(h.main(body); assets=:vendor, pico_version=nothing,
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false)
        "The page: a table, the read that fills it, and a live element holding another"
        @get ahead_rows() = h.section(
            h.div(recipes(); id="rows-wrap"),
            lazy("/ahead_rows_read"; id="read"),
            h.div(; id="live", data_htmxo_live="")(live_recipes()),
            ROWS_DRIVER)
        "Reads the rows, sending each ahead"
        @fresh @get ahead_rows_read() = read_rows()
        "Refreshes the live table, sending one row ahead"
        @fresh @get ahead_rows_live() = refresh_live()
        "Where the driver reports"
        @get ahead_rows_beacon(; text::String="") =
            (lock(() -> push!(BEACONS, (time(), text)), ahead_lock); h.p("ok"))
    end

    function poll_url(body)
        found = match(r"hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\"", body)
        found === nothing && error("no poll URL in response:\n" * body)
        replace(only(found.captures), "&amp;" => "&")
    end
    stream_token(url) = only(match(r"__htmxo_operation=([0-9a-f]{64})", url).captures)

    # The numbers of the parts an answer carries.
    carriers(body) = [parse(Int, m[1]) for m in eachmatch(r"data-htmxo-part=\"([0-9]+)\"", body)]

    # A raw connection reading a stream, so the test sees each event as the
    # server writes it.
    function open_stream(port, target; headers=["Accept" => "text/event-stream"])
        sock = Sockets.connect("127.0.0.1", port)
        head = join(("$k: $v\r\n" for (k, v) in headers), "")
        write(sock, "GET $target HTTP/1.1\r\nHost: localhost\r\n$(head)\r\n")
        buffer = IOBuffer()
        buffer_lock = ReentrantLock()
        reader = @async try
            while isopen(sock)
                chunk = readavailable(sock)
                isempty(chunk) && eof(sock) && break
                lock(() -> write(buffer, chunk), buffer_lock)
            end
        catch err
            err isa Base.IOError || err isa EOFError || rethrow()
        end
        received() = lock(() -> String(copy(buffer.data[1:buffer.size])), buffer_lock)
        (; sock, received, reader)
    end

    # The `(event, data)` frames in a stream's text so far, `data` joined with
    # newlines as a browser joins it.
    function frames(text)
        found = Tuple{String,String}[]
        for m in eachmatch(r"event: ([a-z]+)\n((?:data: [^\n]*\n)+)\n", text)
            data = join((line[7:end] for line in split(chomp(m[2]), '\n')), '\n')
            push!(found, (String(m[1]), data))
        end
        found
    end

    # The data of the `ahead` frames in a stream's text so far.
    ahead_frames(text) = [f[2] for f in frames(text) if f[1] == "ahead"]

    # The stream's text once it holds `n` `ahead` frames.
    function aheads_until(stream, n; timeout=15)
        t0 = time()
        while length(ahead_frames(stream.received())) < n
            time() - t0 > timeout &&
                error("stream sent fewer than $n parts: $(repr(stream.received()))")
            sleep(0.005)
        end
        stream.received()
    end

    function events_until(stream, needle; timeout=15)
        t0 = time()
        while !contains(stream.received(), needle)
            time() - t0 > timeout &&
                error("stream never sent $(repr(needle)): $(repr(stream.received()))")
            sleep(0.005)
        end
        stream.received()
    end
end

@testitem "send_ahead outside an operation does nothing, and a started computation keeps its parts" tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h

    @test send_ahead(h.p("nowhere")) === nothing
    @test send_ahead(() -> error("built outside an operation")) === nothing
    @test HTMXObjects._SENT_AHEAD[] === nothing
    # A start whose result is no running computation binds nothing lasting.
    @test HTMXObjects._with_sent_ahead(() -> (send_ahead(h.p("x")); 1)) == 1

    html(x) = repr(MIME"text/html"(), x)
    gate = Base.Event()
    started = HTMXObjects._with_sent_ahead() do
        HTMXObjects._FreshOperation(Threads.@spawn(begin
            send_ahead(h.p("one"))
            wait(gate)
            send_ahead(h.p("two"))
            1
        end), nothing)
    end
    sink = HTMXObjects._sent_ahead_of(started)
    @test sink !== nothing
    @test timedwait(() -> length(HTMXObjects._sent_ahead_parts(sink, 0)) == 1, 10.0;
                    pollint=0.01) === :ok
    # A second start that joins the same computation: what its own list held
    # goes to the computation's, and so does everything it sends later.
    worker_probe = Ref("")
    joined = HTMXObjects._with_sent_ahead() do
        send_ahead(h.p("joined"))
        worker_probe[] = HTMXObjects._wire_preview_reader(HTMXObjects._PREVIEW_READER[])
        started
    end
    @test joined === started
    @test HTMXObjects._sent_ahead_of(joined) === sink
    # A worker wired before the join sees the same live eligibility, including
    # expiry without a request coming back to prune the registry.
    now = HTMXObjects._operation_poll_now()
    HTMXObjects._set_preview_deadline!(sink, "reader", now + 60)
    @test HTMXObjects._has_preview_reader(worker_probe[])
    HTMXObjects.ScopedValues.with(HTMXObjects._PREVIEW_READER => sink) do
        @test_throws ErrorException send_ahead(() -> error("builder failed"))
    end
    HTMXObjects._set_preview_deadline!(sink, "reader", now - 1)
    @test !HTMXObjects._has_preview_reader(sink)
    @test !HTMXObjects._has_preview_reader(worker_probe[])
    HTMXObjects._set_preview_deadline!(sink, "reader", 0.0)
    @test !ispath(worker_probe[])
    notify(gate)
    @test fetch(started) == 1
    @test last.(HTMXObjects._sent_ahead_parts(sink, 0)) ==
        html.([h.p("one"), h.p("joined"), h.p("two")])
    @test first.(HTMXObjects._sent_ahead_parts(sink, 1)) == [2, 3]
end

@testitem "an operation past its parts bound refuses the rest and records the first refusal once" tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h

    dir = mktempdir()
    previous = HTMXObjects.ERROR_DIR[]
    HTMXObjects.ERROR_DIR[] = dir
    try
        sink = HTMXObjects._SentAhead()
        for i in 1:(HTMXObjects._SENT_AHEAD_PART_LIMIT + 3)
            HTMXObjects._add_part!(sink, "<p>$i</p>")
        end
        @test length(HTMXObjects._sent_ahead_parts(sink, 0)) == HTMXObjects._SENT_AHEAD_PART_LIMIT
        @test sink.refused == 3
        logs = filter(endswith(".log"), readdir(dir))
        @test length(logs) == 1
        @test contains(read(joinpath(dir, only(logs)), String), "send_ahead refused a part")
    finally
        HTMXObjects.ERROR_DIR[] = previous
    end
end

@testitem "a running poller carries the parts its page has not applied, and the stream sends each as it is added" setup=[SentAheadFixtures, HTMXOTestPorts] tags=[:integration, :server] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: h

    reset_ahead!()
    route!(AheadApp())
    html(x) = repr(MIME"text/html"(), x)
    hx = ["HX-Request" => "true", "HX-Current-URL" => "http://localhost/ahead_page"]
    port = free_port()
    base = "http://127.0.0.1:$port"
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing)
    ran!("/ahead_fresh")
    try
        first = String(HTTP.get(base * "/ahead_fresh?key=a", hx; retry=false).body)
        @test contains(first, "treebar-poller-inner")
        @test carriers(first) == [1]
        @test contains(first, "first-a")
        url = poll_url(first)
        token = stream_token(url)
        sink = HTMXObjects._operation_poll_snapshot()[token].preview_sink
        @test HTMXObjects._has_preview_reader(sink)
        # A poll says how many parts its page applied, and gets only the rest.
        applied(n) = carriers(String(HTTP.get(base * url,
            [hx; "HTMXO-Sent-Ahead" => string(n)]; retry=false).body))
        @test applied(1) == Int[]
        @test applied(0) == [1]
        @test carriers(String(HTTP.get(base * url, hx; retry=false).body)) == [1]

        # A stream that pushes no answers still sends every part: the ones so
        # far when it opens, and each later one when it is added, not at a
        # clock tick (this stream has none).
        stream = open_stream(port, "/ahead_page?__htmxo_operations=$token")
        try
            @test ahead_frames(aheads_until(stream, 1)) ==
                [string(token, "\n1\n", html(h.p("first-a"; id="first-a")))]
            release!("a-1")
            text = aheads_until(stream, 2)
            @test ahead_frames(text) ==
                [string(token, "\n1\n", html(h.p("first-a"; id="first-a"))),
                 string(token, "\n2\n", html(h.p("second-a"; id="second-a")))]
            @test !any(f -> f[1] == "progress", frames(text))
            @test applied(1) == [2]
            release!("a-2")
            text = events_until(stream, "event: close")
            @test length(ahead_frames(text)) == 2
            @test any(f -> f[1] == "ready" && f[2] == token, frames(text))
        finally
            close(stream.sock)
        end
        # The computation ended without an end record or a final browser poll.
        @test timedwait(() -> !HTMXObjects._has_preview_reader(sink), 10.0) === :ok
        final = HTTP.get(base * url, hx; retry=false, status_exception=false)
        @test final.status == 286
        @test contains(String(final.body), "final-a")
        @test carriers(String(final.body)) == Int[]
        @test runs("a") == 1
        @test runs("preview-a") == 1

        # A pushing stream: its running answers carry no parts (the stream
        # sends them as `ahead` events), nor does the final answer.
        second = String(HTTP.get(base * "/ahead_fresh?key=b", hx; retry=false).body)
        token_b = stream_token(poll_url(second))
        stream = open_stream(port, "/ahead_page?__htmxo_operations=$token_b&__htmxo_push=1";
            headers=["Accept" => "text/event-stream",
                     "Referer" => "http://localhost/ahead_page"])
        try
            events_until(stream, "event: progress"; timeout=10)
            release!("b-1")
            text = aheads_until(stream, 2)
            @test ahead_frames(text)[2] ==
                string(token_b, "\n2\n", html(h.p("second-b"; id="second-b")))
            progress = [f[2] for f in frames(text) if f[1] == "progress"]
            @test !isempty(progress)
            @test all(p -> isempty(carriers(p)), progress)
            release!("b-2")
            text = events_until(stream, "event: close")
            result = only(f[2] for f in frames(text) if f[1] == "result")
            @test contains(result, "final-b")
            @test isempty(carriers(result))
        finally
            close(stream.sock)
        end

        # A read that sends nothing carries no parts.
        quiet = String(HTTP.get(base * "/ahead_quiet?key=q", hx; retry=false).body)
        @test contains(quiet, "treebar-poller-inner")
        @test isempty(carriers(quiet))
        @test !contains(quiet, "htmxo-sent-ahead")
        release!("q-1")
    finally
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
end

@testitem "Markdown, a blocking dispatch and an answer within the grace period get the finished answer alone" setup=[SentAheadFixtures, HTMXOTestPorts] tags=[:integration, :server] begin
    using HTMXObjects, HTTP, Test

    reset_ahead!()
    route!(AheadApp())
    hx = ["HX-Request" => "true"]
    port = free_port()
    base = "http://127.0.0.1:$port"
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing)
    try
        # A Markdown read waits for the finished answer and never shows parts.
        markdown = @async String(HTTP.get(base * "/ahead_fresh?key=m&plain", hx; retry=false).body)
        @test timedwait(() -> runs("m") == 1, 10.0; pollint=0.01) === :ok
        release!("m-1"); release!("m-2")
        text = fetch(markdown)
        @test contains(text, "final-m")
        @test !contains(text, "first-m")
        @test !contains(text, "second-m")
        @test runs("preview-m") == 0

        # Neither does a blocking in-process dispatch.
        blocking = @async String(dispatch(:GET, "/ahead_fresh?key=d"; headers=hx,
                                          operation_policy=:blocking).body)
        @test timedwait(() -> runs("d") == 1, 10.0; pollint=0.01) === :ok
        release!("d-1"); release!("d-2")
        body = fetch(blocking)
        @test contains(body, "final-d")
        @test isempty(carriers(body))
        @test !contains(body, "first-d")
        @test runs("preview-d") == 0
        recorded = dispatch(:GET, "/ahead_fast?key=static"; headers=hx, static=StaticExport())
        @test recorded.status == 200
        @test contains(String(recorded.body), "fast-static")

        # An answer within the grace period is the bare result.
        fast = String(HTTP.get(base * "/ahead_fast?key=f", hx; retry=false).body)
        @test contains(fast, "fast-f")
        @test !contains(fast, "fast-part-f")
        @test isempty(carriers(fast))
    finally
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
end

@testitem "every page that follows a memoized read on a retained root gets its parts" setup=[SentAheadFixtures, HTMXOTestPorts] tags=[:integration, :server] begin
    using HTMXObjects, HTTP, Test

    reset_ahead!()
    route!(AheadSharedApp(); root_provider=RootProvider(scope=:job, key=_ -> "shared",
        retention=RootRetention(max_entries=4, ttl=600)))
    hx = ["HX-Request" => "true"]
    port = free_port()
    base = "http://127.0.0.1:$port"
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing)
    ran!("/ahead_shared")
    try
        one = String(HTTP.get(base * "/ahead_shared?key=c", hx; retry=false).body)
        two = String(HTTP.get(base * "/ahead_shared?key=c", hx; retry=false).body)
        url_one, url_two = poll_url(one), poll_url(two)
        @test stream_token(url_one) != stream_token(url_two)
        @test carriers(one) == [1]
        @test carriers(two) == [1]
        release!("c-1")
        poll(url) = carriers(String(HTTP.get(base * url, hx; retry=false).body))
        @test timedwait(() -> poll(url_one) == [1, 2], 10.0; pollint=0.05) === :ok
        @test poll(url_two) == [1, 2]
        release!("c-2")
        @test runs("c") == 1
        @test runs("preview-c") == 1
    finally
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
end

@testitem "a retry of a failed memoized read carries none of the failed run's parts" setup=[SentAheadFixtures, HTMXOTestPorts] tags=[:integration, :server] begin
    using HTMXObjects, HTTP, Test

    reset_ahead!()
    route!(AheadSharedApp(); root_provider=RootProvider(scope=:job, key=_ -> "shared",
        retention=RootRetention(max_entries=4, ttl=600)))
    hx = ["HX-Request" => "true"]
    port = free_port()
    base = "http://127.0.0.1:$port"
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing)
    ask(path) = String(HTTP.get(base * path, hx; retry=false, status_exception=false).body)
    # The first answer of `path`'s poller that carries a part.
    function with_part(path)
        page = ask(path)
        url = poll_url(page)
        @test timedwait(() -> !isempty(carriers(page)) || (page = ask(url); false),
                        20.0; pollint=0.05) === :ok
        url, page
    end
    try
        url, page = with_part("/ahead_flaky?key=f")
        @test carriers(page) == [1]
        @test contains(page, "run-1-f")
        release!("f-1")
        @test timedwait(() -> !contains(ask(url), "treebar-poller-inner"), 20.0;
                        pollint=0.05) === :ok
        @test runs("f") == 1

        _, page = with_part("/ahead_flaky?key=f")
        @test runs("f") == 2
        @test carriers(page) == [1]
        @test contains(page, "run-2-f")
        @test !contains(page, "run-1-f")
    finally
        foreach(release!, ("f-1", "f-2"))
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
end

@testitem "lazy previews follow the first and last running reader of a prestarted computation" setup=[SentAheadFixtures, PrestartFixtures] tags=[:integration] begin
    using HTMXObjects, Test
    # The operation begins as the page renders. It can have a retained token
    # well before a poller exists, and two poll URLs may follow one computation.
    SentAheadFixtures.reset_ahead!()
    route!(AheadSharedApp(); root_provider=RootProvider(scope=:job, key=_ -> "shared",
        retention=RootRetention(max_entries=4, ttl=600)))
    hx = ("HX-Request" => "true",)
    request(url) = PrestartFixtures.body_text(PrestartFixtures.served_get(url, hx...))
    function stage(n)
        SentAheadFixtures.release!("survey-$n")
        @test timedwait(() -> SentAheadFixtures.runs("attempted-$n") == 1, 10.0) === :ok
        SentAheadFixtures.runs("built-$n")
    end
    try
        PrestartFixtures.with_prestart() do
            page = PrestartFixtures.body_text(PrestartFixtures.served_get(
                "/ahead_preview_page", "Accept" => "text/html"))
            token = PrestartFixtures.prestart_token(page, "survey")
            @test token !== nothing
            @test stage(1) == 0

            first = request("/ahead_previews?key=survey&__htmxo_operation=$token")
            first_url = SentAheadFixtures.poll_url(first)
            @test stage(2) == 1
            @test occursin("frame", request(first_url))
            second = request("/ahead_previews?key=survey")
            second_url = SentAheadFixtures.poll_url(second)
            @test SentAheadFixtures.stream_token(second_url) != token
            @test SentAheadFixtures.carriers(second) == [1]

            HTMXObjects._delete_operation_poll!(token)
            @test stage(3) == 1
            body = request(second_url)
            @test SentAheadFixtures.carriers(body) == [1, 2]
            @test occursin("hx-swap-oob", body)
            HTMXObjects._end_operation_poll!(SentAheadFixtures.stream_token(second_url), :evicted)
            @test stage(4) == 0
        end
        mktempdir() do dir
            record!(AheadSharedApp(); record_dir=dir, paths=["/ahead_inline"],
                    full=false, hx=true, markdown=false)
            @test contains(read(joinpath(dir, "hx", "ahead_inline.html"), String), "<p>inline</p>")
        end
    finally
        foreach(n -> SentAheadFixtures.release!("survey-$n"), 1:4)
        HTMXObjects._clear_operation_polls!()
    end
end

@testitem "parts land once each in Chrome, and the finished answer replaces them" setup=[SentAheadFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Test
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        reset_ahead!()
        route!(AheadBrowserApp())
        vendorfiles()
        port = free_port()
        operation_log = HTMXObjects.OPERATION_LOG[]
        serve(; port, async=true, access_log=nothing, operation_log=nothing)
        wait_for(prefix; timeout=60) =
            timedwait(() -> seen(prefix) !== nothing, timeout; pollint=0.02) === :ok
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/ahead_browser`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test wait_for("frame")
                    @test seen("frame") == "frame"
                    # Several pushed answers replace the polling element while
                    # the operation waits; the script part must not run again.
                    sleep(2.5)
                    release!("browser-1")
                    @test wait_for("rows:")
                    @test seen("rows:") == "rows:1"
                    release!("browser-2")
                    @test wait_for("final:")
                    # No region is left, the script ran once, the frame is gone.
                    @test seen("final:") == "final:0:1:false"
                    @test wait_for("live-frame:")
                    # The first part replaced the live element's old result.
                    @test seen("live-frame:") == "live-frame:false"
                    release!("live-1")
                    release!("live-2")
                    @test wait_for("live-final:")
                    @test seen("live-final:") == "live-final:0:1"
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
        finally
            foreach(release!, ("browser-1", "browser-2", "live-1", "live-2"))
            terminate()
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end

@testitem "a part's table rows fill the table while the read runs, and leave a live result in place" setup=[SentAheadFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Test
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        reset_ahead!()
        reset_cells!()
        route!(AheadRowsApp())
        vendorfiles()
        port = free_port()
        operation_log = HTMXObjects.OPERATION_LOG[]
        serve(; port, async=true, access_log=nothing, operation_log=nothing)
        wait_for(prefix; timeout=90) =
            timedwait(() -> outcome(prefix) !== nothing, timeout; pollint=0.02) === :ok
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/ahead_rows`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test wait_for("rows-polling")
                    @test outcome("rows-polling") == "rows-polling"
                    # Each row changes as it is sent, while the poller still
                    # runs, and no update is left in the parts region.
                    release!("rows-1")
                    @test wait_for("row-a:")
                    @test outcome("row-a:") == "row-a:true:read-a:unread-b:0"
                    release!("rows-2")
                    @test wait_for("row-b:")
                    @test outcome("row-b:") == "row-b:true:read-b:unread-c:0"
                    release!("rows-3")
                    @test wait_for("rows-done:")
                    @test outcome("rows-done:") == "rows-done:0:read-a:read-b"
                    # A rows-only part of a live refresh updates the live
                    # table's row and leaves that table in place.
                    @test wait_for("live-polling")
                    @test outcome("live-polling") == "live-polling"
                    release!("live-1")
                    @test wait_for("live-row:")
                    @test outcome("live-row:") == "live-row:true:new-x:old-y:true:0"
                    release!("live-2")
                    @test wait_for("live-final:")
                    @test outcome("live-final:") == "live-final:final-x:0:[]"
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
        finally
            foreach(release!, ("rows-1", "rows-2", "rows-3", "live-1", "live-2"))
            terminate()
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end

# A quick failure's answer left out what the route had sent ahead, so a row the
# route put right before its error kept its old cells (snag
# `send-ahead-quick-71add879`).
@testitem "the answer of a failure carries the parts its page does not have" setup=[SentAheadFixtures, HTMXOTestPorts] tags=[:integration, :server] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: h

    reset_ahead!()
    route!(AheadFailingApp())
    hx = ["HX-Request" => "true", "HX-Current-URL" => "http://localhost/ahead_page"]
    port = free_port()
    base = "http://127.0.0.1:$port"
    ask(path, headers=hx) = HTTP.get(base * path, headers; retry=false,
                                     status_exception=false, readtimeout=30)
    failed(r) = HTTP.header(r, "X-HTMXO-Error-Id") != ""
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing)
    try
        for path in ("/ahead_fails", "/ahead_fails_direct")
            @testset "$path" begin
                r = ask("$path?key=q")
                body = String(r.body)
                @test r.status == 200 && failed(r)
                @test !contains(body, "treebar-poller-inner")
                @test carriers(body) == [1]
                @test contains(body, "first-q")
                @test contains(body, "<article")
                # Only a page has somewhere to land them.
                for (suffix, headers) in (("&plain", hx), ("", Pair{String,String}[]))
                    r = ask("$path?key=q$suffix", headers)
                    body = String(r.body)
                    @test failed(r)
                    @test !contains(body, "first-q")
                    @test !contains(body, "htmxo-sent-ahead-parts\"")
                end
                # An error hook's own headers stay.
                r = ask("$path?key=hook")
                body = String(r.body)
                @test failed(r)
                @test HTTP.header(r, "X-HTMXO-Toast") == "Failed"
                @test carriers(body) == [1]
                @test contains(body, "told by the app")
            end
        end

        # A poll says how many parts its page applied, and the failure brings
        # the rest: here what the action sent since the poller's first answer.
        # A slow mutation gets a poller only when its request names a swap that
        # can hold one, as the page's own requests do.
        late(key) = String(HTTP.post(base * "/ahead_fails_late?key=$key",
            [hx; "HTMXO-Swap" => "innerHTML"]; retry=false, readtimeout=30).body)
        first = late("l")
        @test carriers(first) == [1]
        token = stream_token(poll_url(first))
        handle = HTMXObjects._operation_poll_snapshot()[token].started
        release!("l-1")
        @test timedwait(() -> HTMXObjects.DynamicObjects.has_ended(handle), 10.0; pollint=0.01) === :ok
        r = ask(poll_url(first), [hx; "HTMXO-Sent-Ahead" => "1"])
        body = String(r.body)
        @test r.status == 286 && failed(r)
        @test carriers(body) == [2]
        @test contains(body, "second-l")

        # A pushing stream has sent both itself, so the failure it renders for
        # the page's next poll carries none.
        first = late("s")
        token = stream_token(poll_url(first))
        stream = open_stream(port, "/ahead_page?__htmxo_operations=$token&__htmxo_push=1";
            headers=["Accept" => "text/event-stream",
                     "Referer" => "http://localhost/ahead_page"])
        try
            aheads_until(stream, 1)
            release!("s-1")
            text = events_until(stream, "event: close")
            @test length(ahead_frames(text)) == 2
            @test any(f -> f[1] == "ready" && f[2] == token, frames(text))
        finally
            close(stream.sock)
        end
        r = ask(poll_url(first))
        @test failed(r)
        @test carriers(String(r.body)) == Int[]
    finally
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
end
