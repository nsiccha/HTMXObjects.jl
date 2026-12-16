using TestItemRunner

# A running `:auto` poller learned that its operation had ended at its next
# poll, and polled five times a second until then. Under `serve(;
# operation_stream=true)` the page holds one event stream that announces each
# operation's end, the poller then fetches its answer at once, and while the
# stream is open its timer polls go out at most once a second (todo `0p1mocj`,
# stage 2).
@testmodule OperationStreamFixtures begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h

    export StreamApp, StreamBrowserApp, StreamOvertakenApp, StreamImmediateApp,
        reset_stream!, release!, runs, poll_url, stream_token, open_stream,
        events_until, BEACONS, frames

    const stream_lock = ReentrantLock()
    const gates = Dict{String,Base.Event}()
    const counts = Dict{String,Int}()
    const BEACONS = Tuple{Float64,String}[]

    function reset_stream!()
        lock(stream_lock) do
            foreach(notify, values(gates))   # free what an earlier item left waiting
            empty!(gates)
            empty!(counts)
            empty!(BEACONS)
        end
        HTMXObjects._clear_operation_polls!()
        nothing
    end

    gate(key) = lock(() -> get!(Base.Event, gates, key), stream_lock)
    release!(key) = notify(gate(key))
    runs(key) = lock(() -> get(counts, key, 0), stream_lock)

    function work(key)
        lock(() -> (counts[key] = get(counts, key, 0) + 1), stream_lock)
        wait(gate(key))
        h.p("fragment-$key"; id="done-$key")
    end

    @htmx struct StreamApp
        "A page"
        @get stream_page() = h.p("page")
        "A slow fragment"
        @get stream_fragment(; key::String) = work(key)
        "A slow fragment that fails"
        @get stream_failing(; key::String) = (work(key); error("stream_failing $key"))
    end

    # A page in the full shell, for Chrome. Its driver reports to the server
    # when the fragment's poller is on the page and when the fragment landed,
    # then how many polls the page sent and how many htmx started as requests
    # (a poll held back in `htmx:confirm` is neither; one cancelled in
    # `htmx:beforeRequest` is started but never sent, and never ends).
    const BROWSER_DRIVER = h.script(HTMXObjects.Raw(raw"""
    (function () {
    const polls = { sent: 0, started: 0 };
    const isPoll = url => /[?&]__htmxo_poll=1(&|#|$)/.test(url || '');
    const open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (method, url) {
      this.__pollUrl = String(url);
      return open.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function () {
      if (isPoll(this.__pollUrl)) polls.sent++;
      return send.apply(this, arguments);
    };
    document.addEventListener('htmx:beforeRequest', function (e) {
      const d = e.detail || {};
      if (isPoll(d.requestConfig && d.requestConfig.path)) polls.started++;
    }, true);
    async function observeFragment() {
      const sleep = ms => new Promise(r => setTimeout(r, ms));
      const beacon = text => fetch('/stream_beacon?text=' + encodeURIComponent(text));
      let n = 0;
      for (; n < 400 && !document.querySelector('[data-htmxo-operation-stream]'); n++) await sleep(25);
      await beacon(n < 400 ? 'polling' : 'no-poller');
      // What the poller's badge says after more than five seconds of running.
      setTimeout(function () {
        const poller = document.querySelector('.treebar-poller');
        beacon('badge:' + (poller ? poller.innerText : ''));
      }, 6500);
      for (n = 0; n < 1200 && !document.querySelector('#done-browser'); n++) await sleep(25);
      const counted = 'polls:' + JSON.stringify(polls);
      await beacon(n < 1200 ? 'landed' : 'never-landed');
      await beacon(counted);
    }
    // A deferred page installs this driver after the document's load event.
    if (document.readyState === 'complete') observeFragment();
    else window.addEventListener('load', observeFragment, { once: true });
    })();
    """))

    @htmx struct StreamBrowserApp
        __page__(body) = htmx(h.main(body); assets=:vendor, pico_version=nothing,
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false)
        "The page"
        @get stream_browser() = h.section(
            lazy("/stream_browser_part?key=browser"; id="part"), BROWSER_DRIVER)
        "Its fragment"
        @get stream_browser_part(; key::String) = work(key)
        "Where the driver reports"
        @get stream_beacon(; text::String="") =
            (lock(() -> push!(BEACONS, (time(), text)), stream_lock); h.p("ok"))
    end

    # A page in the default shell whose poll the stream's first answer overtakes.
    # Its driver reports that answer and the poll's end, so the test can hold
    # each step until the one before has happened, then what the page logged.
    const OVERTAKEN_DRIVER = h.script(HTMXObjects.Raw(raw"""
    (function () {
    const seen = { errors: [], htmxErrors: 0, pollEnds: [] };
    const error = console.error;
    console.error = function () {
      seen.errors.push(Array.from(arguments).map(String).join(' '));
      return error.apply(console, arguments);
    };
    document.addEventListener('htmx:error', () => seen.htmxErrors++, true);
    const beacon = text => fetch('/stream_overtaken_beacon?text=' + encodeURIComponent(text));
    const isPoll = url => /[?&]__htmxo_poll=1(&|#|$)/.test(url || '');
    const open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (method, url) {
      this.__pollUrl = String(url);
      return open.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function () {
      if (isPoll(this.__pollUrl)) this.addEventListener('loadend', () => {
        seen.pollEnds.push(this.status);
        beacon('poll-ended');
      });
      return send.apply(this, arguments);
    };
    window.addEventListener('load', async function () {
      const sleep = ms => new Promise(r => setTimeout(r, ms));
      const update = window.treebarUpdatePoller;
      let pushed = false;
      window.treebarUpdatePoller = function () {
        if (!pushed) { pushed = true; beacon('pushed'); }
        return update.apply(this, arguments);
      };
      let n = 0;
      for (; n < 4800 && !document.querySelector('#done-overtaken'); n++) await sleep(25);
      await beacon(n < 4800 ? 'report:' + JSON.stringify(seen) : 'never-landed');
    });
    })();
    """))

    @htmx struct StreamOvertakenApp
        __page__(body) = htmx(h.main(body); assets=:vendor, pico_version=nothing,
            hyperscript_version=nothing)
        "The page"
        @get stream_overtaken() = h.section(
            lazy("/stream_overtaken_part?key=overtaken"; id="part"), OVERTAKEN_DRIVER)
        "Its fragment"
        @get stream_overtaken_part(; key::String) = work(key)
        "Where the driver reports"
        @get stream_overtaken_beacon(; text::String="") =
            (lock(() -> push!(BEACONS, (time(), text)), stream_lock); h.p("ok"))
    end

    const IMMEDIATE_DRIVER = h.script(HTMXObjects.Raw(raw"""
    (function () {
    const opens = [];
    const pollerLoad = {};
    const OrigES = window.EventSource;
    window.EventSource = function (url, init) {
      const m = /[?&]__htmxo_operations=([^&#]+)/.exec(String(url));
      if (m) opens.push({ t: performance.now(), tokens: m[1].split(',') });
      return new OrigES(url, init);
    };
    window.EventSource.CONNECTING = OrigES.CONNECTING;
    window.EventSource.OPEN = OrigES.OPEN;
    window.EventSource.CLOSED = OrigES.CLOSED;
    window.EventSource.prototype = OrigES.prototype;

    document.addEventListener('htmx:load', function (e) {
      const root = e.detail && e.detail.elt;
      if (!root || !root.querySelectorAll) return;
      const list = root.matches && root.matches('.treebar-poller-inner[data-htmxo-operation-stream]') ?
        [root] : Array.from(root.querySelectorAll('.treebar-poller-inner[data-htmxo-operation-stream]'));
      list.forEach(function (el) {
        const m = /[?&]__htmxo_operation=([^&#]+)/.exec(el.getAttribute('hx-get') || '');
        if (m && !(m[1] in pollerLoad)) pollerLoad[m[1]] = performance.now();
      });
    }, true);

    const beacon = text => fetch('/stream_immediate_beacon?text=' + encodeURIComponent(text));
    const sleep = ms => new Promise(r => setTimeout(r, ms));
    async function until(pred, label) {
      for (let i = 0; i < 800; i++) {
        if (pred()) return;
        await sleep(10);
      }
      throw new Error('timed out: ' + label);
    }
    async function run() {
      try {
        await htmx.ajax('get', '/stream_immediate_part?key=first', { target: '#slot-1', swap: 'innerHTML' });
        await until(() => opens.length >= 1, 'first stream open');
        const t0 = opens[0].tokens[0];
        const firstDelay = opens[0].t - pollerLoad[t0];

        // While the first stream is open, add two pollers together: they must
        // coalesce through the 50 ms gather window into one reopen of 3 tokens.
        await Promise.all([
          htmx.ajax('get', '/stream_immediate_part?key=second', { target: '#slot-2', swap: 'innerHTML' }),
          htmx.ajax('get', '/stream_immediate_part?key=third', { target: '#slot-3', swap: 'innerHTML' })
        ]);
        await until(() => opens.length >= 2 && opens[opens.length - 1].tokens.length === 3,
                    'coalesced reopen');
        const extraTimes = opens[opens.length - 1].tokens
          .filter(t => t !== t0)
          .map(t => pollerLoad[t]);
        const gatherDelay = opens[opens.length - 1].t - Math.min.apply(null, extraTimes);
        await beacon('ready-to-release');
        await until(() => document.querySelector('#done-first') &&
                          document.querySelector('#done-second') &&
                          document.querySelector('#done-third'), 'all fragments');
        await beacon('report:' + JSON.stringify({
          firstDelay: Math.round(firstDelay * 10) / 10,
          gatherDelay: Math.round(gatherDelay * 10) / 10,
          openCounts: opens.map(o => o.tokens.length)
        }));
      } catch (err) {
        await beacon('error:' + String(err));
      }
    }
    if (document.readyState === 'complete') run();
    else window.addEventListener('load', run, { once: true });
    })();
    """))

    @htmx struct StreamImmediateApp
        __page__(body) = htmx(h.main(body); assets=:vendor, pico_version=nothing,
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false)
        "The page"
        @direct @get stream_immediate() = h.section(
            h.div(; id="slot-1"), h.div(; id="slot-2"), h.div(; id="slot-3"),
            IMMEDIATE_DRIVER)
        "Its fragments"
        @get stream_immediate_part(; key::String) = work(key)
        "Where the driver reports"
        @direct @get stream_immediate_beacon(; text::String="") =
            (lock(() -> push!(BEACONS, (time(), text)), stream_lock); h.p("ok"))
    end

    function poll_url(body)
        found = match(r"hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\"", body)
        found === nothing && error("no poll URL in response:\n" * body)
        replace(only(found.captures), "&amp;" => "&")
    end
    stream_token(url) = only(match(r"__htmxo_operation=([0-9a-f]{64})", url).captures)

    # A raw connection reading a stream, so the test sees each event as the
    # server writes it. Returns the socket and a buffer its reader fills.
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
    # newlines as a browser joins it. The raw text is chunk-framed, but each
    # frame is written in one call, so its lines are contiguous.
    function frames(text)
        found = Tuple{String,String}[]
        for m in eachmatch(r"event: ([a-z]+)\n((?:data: [^\n]*\n)+)\n", text)
            data = join((line[7:end] for line in split(chomp(m[2]), '\n')), '\n')
            push!(found, (String(m[1]), data))
        end
        found
    end

    # The stream's text once it contains `needle`; an error after `timeout`.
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

@testitem "a stream request is a GET with __htmxo_operations that accepts an event stream" tags=[:unit] begin
    using HTMXObjects, HTTP, Test
    tokens(target, headers=["Accept" => "text/event-stream"]; method="GET") =
        HTMXObjects._operation_stream_tokens(HTTP.Request(method, target, headers, UInt8[]))
    a, b = repeat("a", 64), repeat("b", 64)
    @test tokens("/page") === nothing
    @test tokens("/page?x=1") === nothing
    @test tokens("/page?__htmxo_operations=$a", ["Accept" => "text/html"]) === nothing
    @test tokens("/page?__htmxo_operations=$a"; method="POST") === nothing
    @test tokens("/page?__htmxo_operations=$a") == [a]
    # Malformed and repeated tokens are dropped; at most 32 are followed.
    @test tokens("/page?__htmxo_operations=$a,nope,$a,$b") == [a, b]
    many = [string(i; base=16, pad=64) for i in 1:40]
    @test tokens("/x?__htmxo_operations=" * join(many, ",")) == many[1:32]
    # The stream-failure probe asks for no event stream, and is one too.
    @test tokens("/page?__htmxo_operations=$a", ["X-HTMXO-Probe" => "stream"]) == [a]

    # Only a poller rendered for a request `serve` received is marked.
    HTMXObjects._OPERATION_STREAM[] = true
    try
        served = HTTP.Request("GET", "/")
        served.context[:htmxo_served] = true
        @test HTMXObjects._operation_stream_wanted(served)
        @test !HTMXObjects._operation_stream_wanted(HTTP.Request("GET", "/"))
    finally
        HTMXObjects._OPERATION_STREAM[] = false
    end
    @test !HTMXObjects._operation_stream_wanted(HTTP.Request("GET", "/"))
end

@testitem "serve announces when a poller's operation ends, after the app's middleware" setup=[OperationStreamFixtures, HTMXOTestPorts] tags=[:integration, :server] begin
    using HTMXObjects, HTTP, Test

    reset_stream!()
    route!(StreamApp())
    seen = String[]
    recorder(handler) = req -> (push!(seen, req.target); handler(req))
    hx = ["HX-Request" => "true"]
    port = free_port()
    base = "http://127.0.0.1:$port"
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing,
          middleware=[recorder])
    try
        first = String(HTTP.get(base * "/stream_fragment?key=a", hx; retry=false).body)
        @test contains(first, "data-htmxo-operation-stream")
        url = poll_url(first)
        token = stream_token(url)
        unknown = repeat("0", 64)

        stream = open_stream(port, "/stream_page?__htmxo_operations=$token,$unknown")
        try
            # A token the server does not hold is gone at once; the running
            # one is announced only when its computation has ended.
            text = events_until(stream, "event: gone\ndata: $unknown\n\n")
            @test contains(text, "text/event-stream")
            sleep(0.3)
            @test !contains(stream.received(), "event: ready")
            release!("a")
            text = events_until(stream, "event: ready\ndata: $token\n\n")
            # Every operation sent: the stream closes.
            text = events_until(stream, "event: close")
            @test count("event: ready", text) == 1
        finally
            close(stream.sock)
        end
        # The stream went through the app's middleware like any request.
        @test any(t -> contains(t, "__htmxo_operations=$token"), seen)

        # The poll the page then sends answers the result and ends the poll.
        final = HTTP.get(base * url, hx; retry=false, status_exception=false)
        @test final.status == 286
        @test contains(String(final.body), "fragment-a")
        @test runs("a") == 1

        # An operation that ended before the stream opened is ready at once.
        second = String(HTTP.get(base * "/stream_fragment?key=b", hx; retry=false).body)
        token_b = stream_token(poll_url(second))
        release!("b")
        @test timedwait(() -> runs("b") == 1, 10.0; pollint=0.01) === :ok
        sleep(0.1)
        stream = open_stream(port, "/stream_page?__htmxo_operations=$token_b")
        try
            events_until(stream, "event: ready\ndata: $token_b\n\n")
        finally
            close(stream.sock)
        end

        # A stream request that accepts no event stream is an ordinary request.
        plain = HTTP.get(base * "/stream_page?__htmxo_operations=$token_b";
                         retry=false, status_exception=false)
        @test plain.status == 200
        @test !contains(HTTP.header(plain, "Content-Type", ""), "event-stream")
        # The stream-failure probe gets the stream routes' empty answer.
        probe = HTTP.get(base * "/stream_page?__htmxo_operations=$token_b",
                         ["X-HTMXO-Probe" => "stream"]; retry=false, status_exception=false)
        @test probe.status == 204
    finally
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
    @test HTMXObjects._OPERATION_STREAM[] == false
end

@testitem "serve(; operation_stream=false) marks no poller and answers no stream" setup=[OperationStreamFixtures, HTMXOTestPorts] tags=[:integration, :server] begin
    using HTMXObjects, HTTP, Test

    reset_stream!()
    route!(StreamApp())
    hx = ["HX-Request" => "true"]
    port = free_port()
    base = "http://127.0.0.1:$port"
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing,
          operation_stream=false)
    try
        first = String(HTTP.get(base * "/stream_fragment?key=c", hx; retry=false).body)
        @test contains(first, "__htmxo_poll=1")
        @test !contains(first, "data-htmxo-operation-stream")
        token = stream_token(poll_url(first))
        page = HTTP.get(base * "/stream_page?__htmxo_operations=$token",
                        ["Accept" => "text/event-stream"]; retry=false, status_exception=false)
        @test page.status == 200
        @test contains(String(page.body), "page")
        @test !contains(HTTP.header(page, "Content-Type", ""), "event-stream")
    finally
        release!("c")
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
end

@testitem "a streamed fragment lands in Chrome when its operation ends, polling about once a second" setup=[OperationStreamFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Test
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        reset_stream!()
        route!(StreamBrowserApp())
        vendorfiles()
        requests = Tuple{Float64,String}[]
        # The page's own requests: the server's renders of pushed answers aside.
        recorder(handler) = req -> (get(req.context, :htmxo_push, false) ||
                                    push!(requests, (time(), req.target)); handler(req))
        beacon(text) = findfirst(b -> b[2] == text, BEACONS)
        port = free_port()
        operation_log = HTMXObjects.OPERATION_LOG[]
        serve(; port, async=true, access_log=nothing, operation_log=nothing,
              middleware=[recorder])
        released = Ref(NaN)
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/stream_browser`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> beacon("polling") !== nothing, 60.0; pollint=0.02) === :ok
                    @test timedwait(() -> any(r -> contains(r[2], "__htmxo_operations="), requests),
                                    10.0; pollint=0.01) === :ok
                    # Three seconds of a running operation on an open stream.
                    sleep(3.0)
                    released[] = time()
                    release!("browser")
                    @test timedwait(() -> beacon("landed") !== nothing ||
                                          beacon("never-landed") !== nothing,
                                    30.0; pollint=0.01) === :ok
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
            landed = beacon("landed")
            @test landed !== nothing
            # The result followed the end of the operation, not a once-a-second
            # timer poll.
            landed === nothing || @test BEACONS[landed][1] - released[] < 0.5
            # While the operation ran, its poller polled about once a second
            # instead of five times (3 s at 200 ms would be 15 polls).
            streamed_from = first(r[1] for r in requests if contains(r[2], "__htmxo_operations="))
            polls = count(r -> streamed_from <= r[1] <= released[] &&
                               contains(r[2], "__htmxo_poll=1"), requests)
            @test polls <= 5
            @test runs("browser") == 1
        finally
            release!("browser")
            terminate()
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end

@testitem "a pushing stream sends a poller's running and final answers, and its poll gets the same answer" setup=[OperationStreamFixtures, HTMXOTestPorts] tags=[:integration, :server] begin
    using HTMXObjects, HTTP, Test

    reset_stream!()
    route!(StreamApp())
    hx = ["HX-Request" => "true", "HX-Current-URL" => "http://localhost/stream_page"]
    port = free_port()
    base = "http://127.0.0.1:$port"
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing)
    # Numbers masked whole, decimal part included: the elapsed time shows a
    # whole second without its ".0" (`4.6s`, then `5s`), so masking only digit
    # runs told a poll rendered on a whole second apart from the push (todo
    # `0lv9cla`).
    numbers(text) = replace(text, r"[0-9]+(?:\.[0-9]+)?" => "#")
    try
        first = String(HTTP.get(base * "/stream_fragment?key=a", hx; retry=false).body)
        url = poll_url(first)
        token = stream_token(url)
        stream = open_stream(port, "/stream_page?__htmxo_operations=$token&__htmxo_push=1";
            headers=["Accept" => "text/event-stream",
                     "Referer" => "http://localhost/stream_page"])
        final = ""
        try
            # About once a second: the running poller, rendered as a poll of it.
            events_until(stream, "event: progress"; timeout=10)
            progress = Base.first(f for f in frames(stream.received()) if f[1] == "progress")
            @test startswith(progress[2], token * "\n")
            pushed = progress[2][length(token) + 2:end]
            @test contains(pushed, "treebar-poller-inner")
            @test contains(pushed, "data-htmxo-operation-stream")
            # The page's own poll of the same operation, numbers aside (they
            # are its elapsed time), answers the same.
            polled = HTTP.get(base * url, hx; retry=false)
            @test polled.status == 200
            @test numbers(String(polled.body)) == numbers(pushed)

            release!("a")
            text = events_until(stream, "event: result")
            text = events_until(stream, "event: close")
            result = only(f for f in frames(text) if f[1] == "result")
            @test startswith(result[2], token * "\n")
            final = result[2][length(token) + 2:end]
            @test contains(final, "fragment-a")
            @test !any(f -> f[1] == "ready", frames(text))
        finally
            close(stream.sock)
        end
        # A poll that arrives anyway gets the answer the stream rendered.
        replay = HTTP.get(base * url, hx; retry=false, status_exception=false)
        @test replay.status == 286
        @test String(replay.body) == final
        @test runs("a") == 1

        # The same final answer as a poll gets with no stream at all.
        other = String(HTTP.get(base * "/stream_fragment?key=b", hx; retry=false).body)
        other_url = poll_url(other)
        release!("b")
        @test timedwait(() -> runs("b") == 1, 10.0; pollint=0.01) === :ok
        sleep(0.1)
        polled = HTTP.get(base * other_url, hx; retry=false, status_exception=false)
        @test polled.status == 286
        keyless(text) = replace(text, r"(fragment|done)-[ab]\b" => s"\1-K")
        @test keyless(String(polled.body)) == keyless(final)
    finally
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
    @test HTMXObjects._OPERATION_PUSH_APP[] === nothing
end

@testitem "a final answer htmx must handle itself is announced, and its poll replays it" setup=[OperationStreamFixtures, HTMXOTestPorts] tags=[:integration, :server] begin
    using HTMXObjects, HTTP, Test

    reset_stream!()
    route!(StreamApp())
    hx = ["HX-Request" => "true"]
    port = free_port()
    base = "http://127.0.0.1:$port"
    operation_log = HTMXObjects.OPERATION_LOG[]
    serve(; port, async=true, access_log=nothing, operation_log=nothing)
    try
        first = String(HTTP.get(base * "/stream_failing?key=f", hx; retry=false).body)
        url = poll_url(first)
        token = stream_token(url)
        stream = open_stream(port, "/stream_page?__htmxo_operations=$token&__htmxo_push=1")
        try
            events_until(stream, "event: progress"; timeout=10)
            release!("f")
            text = events_until(stream, "event: close")
            @test any(f -> f == ("ready", token), frames(text))
            @test !any(f -> f[1] == "result", frames(text))
        finally
            close(stream.sock)
        end
        # The poll the page then sends gets the failure the stream rendered:
        # its recorded error, not a second run.
        failed = HTTP.get(base * url, hx; retry=false, status_exception=false)
        @test failed.status == 286
        error_id = HTTP.header(failed, "X-HTMXO-Error-Id", "")
        @test !isempty(error_id)
        @test contains(String(failed.body), error_id)
        @test runs("f") == 1
        again = HTTP.get(base * url, hx; retry=false, status_exception=false)
        @test HTTP.header(again, "X-HTMXO-Error-Id", "") == HTTP.header(failed, "X-HTMXO-Error-Id", "")
        @test runs("f") == 1
    finally
        terminate()
        HTMXObjects.OPERATION_LOG[] = operation_log
    end
end

@testitem "only an HTML poll end without htmx or page-runtime headers is pushed as a result" tags=[:unit] begin
    using HTMXObjects, HTTP, Test
    html = "Content-Type" => "text/html; charset=utf-8"
    pushable(status, headers...) =
        HTMXObjects._operation_pushable(HTTP.Response(status, [html, headers...]; body="<p>x</p>"))
    @test pushable(286)
    @test pushable(286, "X-HTMXO-Operation-Age" => "3")
    @test !pushable(200)
    @test !pushable(500)
    @test !pushable(286, "HX-Retarget" => "#x")
    @test !pushable(286, "HX-Trigger" => "done")
    @test !pushable(286, "X-HTMXO-Error-Id" => "abc")
    @test !pushable(286, "X-HTMXO-Toast" => "Saved")
    @test !HTMXObjects._operation_pushable(HTTP.Response(286,
        ["Content-Type" => "application/json"]; body="{}"))
end

@testitem "a pushed fragment lands in Chrome with no polls while it runs and stays current" setup=[OperationStreamFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Test
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        reset_stream!()
        route!(StreamBrowserApp())
        vendorfiles()
        requests = Tuple{Float64,String}[]
        # The page's own requests: the server's renders of pushed answers aside.
        recorder(handler) = req -> (get(req.context, :htmxo_push, false) ||
                                    push!(requests, (time(), req.target)); handler(req))
        beacon(text) = findfirst(b -> startswith(b[2], text), BEACONS)
        port = free_port()
        operation_log = HTMXObjects.OPERATION_LOG[]
        serve(; port, async=true, access_log=nothing, operation_log=nothing,
              middleware=[recorder])
        released = Ref(NaN)
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/stream_browser`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> beacon("polling") !== nothing, 60.0; pollint=0.02) === :ok
                    @test timedwait(() -> any(r -> contains(r[2], "__htmxo_push=1"), requests),
                                    10.0; pollint=0.01) === :ok
                    # Longer than Treebars' five seconds without news.
                    sleep(7.0)
                    released[] = time()
                    release!("browser")
                    @test timedwait(() -> beacon("landed") !== nothing ||
                                          beacon("never-landed") !== nothing,
                                    30.0; pollint=0.01) === :ok
                    @test timedwait(() -> beacon("polls:") !== nothing, 10.0; pollint=0.01) === :ok
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
            landed = beacon("landed")
            @test landed !== nothing
            landed === nothing || @test BEACONS[landed][1] - released[] < 0.5
            badge = beacon("badge:")
            @test badge !== nothing
            # Pushed answers kept the poller current: no "Updated … ago".
            badge === nothing || @test !occursin(r"\bago\b", BEACONS[badge][2])
            # The poller sent no polls at all: it waited for the stream's first
            # answer (a second after the stream opened) and then took every
            # answer from the stream; the result needed none.
            @test count(r -> contains(r[2], "__htmxo_poll=1"), requests) == 0
            # Nor did htmx start a poll as a request that never ended (a timer
            # poll cancelled in `htmx:beforeRequest`), which page listeners
            # counting requests would see as one still running.
            polls = beacon("polls:")
            @test polls !== nothing
            polls === nothing || @test BEACONS[polls][2] == """polls:{"sent":0,"started":0}"""
            @test runs("browser") == 1
        finally
            release!("browser")
            terminate()
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end

# Treebars aborted a poll still out at a poller's first pushed answer, and htmx
# reports every aborted request as an error: `console.error` and `htmx:error`
# for `htmx:afterRequest` and `htmx:sendAbort` on a healthy page (snag
# `completed-operat-3cd69da4`). Treebars 727eb1d lets that poll finish and drops
# its answer.
@testitem "a poll the stream's first answer overtakes ends without a browser error" setup=[OperationStreamFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Test
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        reset_stream!()
        route!(StreamOvertakenApp())
        vendorfiles()
        # The stream reaches the app only once a poll is out (the poller sends
        # one when a stream has brought nothing for three seconds), and that
        # poll's answer waits until the page has applied the stream's first.
        poll_out, answer_poll = Base.Event(), Base.Event()
        polls = Threads.Atomic{Int}(0)
        ordering(handler) = function (req)
            get(req.context, :htmxo_push, false) && return handler(req)
            if contains(req.target, "__htmxo_operations=")
                wait(poll_out)
            elseif contains(req.target, "__htmxo_poll=1")
                Threads.atomic_add!(polls, 1)
                notify(poll_out)
                wait(answer_poll)
            end
            handler(req)
        end
        beacon(text) = findfirst(b -> startswith(b[2], text), BEACONS)
        port = free_port()
        operation_log = HTMXObjects.OPERATION_LOG[]
        serve(; port, async=true, access_log=nothing, operation_log=nothing,
              middleware=[ordering])
        url = "http://127.0.0.1:$port/stream_overtaken"
        try
            # Compiled before Chrome asks, so the page itself is not polled.
            HTTP.get(url; retry=false)
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile $url`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> beacon("pushed") !== nothing, 120.0; pollint=0.02) === :ok
                    notify(answer_poll)
                    @test timedwait(() -> beacon("poll-ended") !== nothing, 30.0; pollint=0.02) === :ok
                    release!("overtaken")
                    @test timedwait(() -> beacon("report:") !== nothing ||
                                          beacon("never-landed") !== nothing,
                                    60.0; pollint=0.02) === :ok
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
            # One poll, which the app answered (an abort would end it with 0),
            # no error of any kind, and the fragment landed.
            report = beacon("report:")
            @test report !== nothing
            report === nothing ||
                @test BEACONS[report][2] == """report:{"errors":[],"htmxErrors":0,"pollEnds":[200]}"""
            @test polls[] == 1
            @test runs("overtaken") == 1
        finally
            notify(poll_out)
            notify(answer_poll)
            release!("overtaken")
            terminate()
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end

@testitem "a pushed poller whose stream brings no answer polls by itself" setup=[OperationStreamFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Test
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        reset_stream!()
        route!(StreamBrowserApp())
        vendorfiles()
        requests = Tuple{Float64,String}[]
        # A proxy that holds the stream back: the stream opens, and none of its
        # events reaches the page.
        held = Base.Event()
        holding(handler) = function (req)
            push!(requests, (time(), req.target))
            contains(req.target, "__htmxo_operations=") &&
                occursin("text/event-stream", HTTP.header(req, "Accept", "")) ||
                return handler(req)
            HTMXObjects._serve_sse(req, _ -> wait(held))
        end
        beacon(text) = findfirst(b -> startswith(b[2], text), BEACONS)
        port = free_port()
        operation_log = HTMXObjects.OPERATION_LOG[]
        serve(; port, async=true, access_log=nothing, operation_log=nothing,
              middleware=[holding])
        released = Ref(NaN)
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/stream_browser`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> beacon("polling") !== nothing, 60.0; pollint=0.02) === :ok
                    @test timedwait(() -> any(r -> contains(r[2], "__htmxo_push=1"), requests),
                                    10.0; pollint=0.01) === :ok
                    sleep(5.0)
                    released[] = time()
                    release!("browser")
                    @test timedwait(() -> beacon("landed") !== nothing ||
                                          beacon("never-landed") !== nothing,
                                    30.0; pollint=0.01) === :ok
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
            landed = beacon("landed")
            @test landed !== nothing
            # Its own poll brought the result, at most a second late.
            landed === nothing || @test BEACONS[landed][1] - released[] < 1.5
            opened = first(r[1] for r in requests if contains(r[2], "__htmxo_push=1"))
            polls = [r[1] for r in requests if contains(r[2], "__htmxo_poll=1")]
            # It waited three seconds for the stream's first answer, then polled
            # once a second, as an announcing stream's pollers do.
            @test !isempty(polls)
            isempty(polls) || @test first(polls) - opened >= 2.5
            @test length(polls) <= 5
            @test runs("browser") == 1
        finally
            notify(held)
            release!("browser")
            terminate()
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end

@testitem "operation_stream_script opens the first stream in a microtask and gathers only on an open stream" tags=[:unit] begin
    using HTMXObjects, Test
    js = repr("text/html", HTMXObjects.operation_stream_script())
    @test contains(js, "var GATHER_MS = 50;")
    @test contains(js, "Promise.resolve().then(function() { if (state.micro) sync(); });")
    @test contains(js, "function schedule() { queue(!!state.source); }")
    @test contains(js, "queue(wanted().some(function(t) { return prev[t]; }));")
end

@testitem "the first operation stream opens at once and an open stream gathers later pollers" setup=[OperationStreamFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, JSON, Test
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        reset_stream!()
        # `grace_period=0.0` defers immediately so the two follow-up fragments
        # answer within milliseconds of each other inside the 50 ms gather window.
        route!(StreamImmediateApp(); operation_policy=OperationPolicy(:auto; grace_period=0.0))
        vendorfiles()
        beacon(text) = findfirst(b -> startswith(b[2], text), BEACONS)
        port = free_port()
        operation_log = HTMXObjects.OPERATION_LOG[]
        serve(; port, async=true, access_log=nothing, operation_log=nothing)
        url = "http://127.0.0.1:$port/stream_immediate"
        try
            # Warm route compilation before Chrome times the first open.
            HTTP.get(url; retry=false)
            release!("warm")
            HTTP.get("http://127.0.0.1:$port/stream_immediate_part?key=warm",
                     ["HX-Request" => "true"]; retry=false)
            HTMXObjects._clear_operation_polls!()
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile $url`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> beacon("ready-to-release") !== nothing ||
                                          beacon("error:") !== nothing,
                                    60.0; pollint=0.02) === :ok
                    for k in ("first", "second", "third")
                        release!(k)
                    end
                    @test timedwait(() -> beacon("report:") !== nothing ||
                                          beacon("error:") !== nothing,
                                    60.0; pollint=0.02) === :ok
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
            @test beacon("error:") === nothing
            idx = beacon("report:")
            @test idx !== nothing
            if idx !== nothing
                report = JSON.parse(BEACONS[idx][2][8:end])
                # No 50 ms gather delay when opening the first stream.
                @test report["firstDelay"] < 35
                # Adding two pollers to the open stream coalesced into one reopen
                # after the 50 ms gather window: [1, 3], never [1, 2, 3].
                @test report["openCounts"] == [1, 3]
                @test report["gatherDelay"] >= 40
            end
            for k in ("first", "second", "third")
                @test runs(k) == 1
            end
        finally
            for k in ("warm", "first", "second", "third")
                release!(k)
            end
            terminate()
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end
