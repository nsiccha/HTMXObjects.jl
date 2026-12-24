using TestItemRunner

# A poller inside an element with `hx-sync="this:replace"`, as a tabs page's
# result is once the progress has taken its place (`progress_after`), when each
# answer takes longer than the poller's 200 ms tick to reach the page (snag
# followed-operati-5ddd99c5). htmx applies an inherited `replace` before
# `htmx:beforeRequest`, so every tick aborted the poll still out, and the
# result's own request for changed inputs with it.

@testmodule PollSyncFixtures begin
    using HTMXObjects
    using HTMXObjects.DynamicObjects: option_domain
    export PollSyncApp, hold!, release!

    const HELD = Dict{String,Base.Event}()
    hold!(keys...) = foreach(key -> HELD[key] = Base.Event(), keys)
    release!(key) = notify(HELD[key])
    release!() = foreach(notify, values(HELD))

    function answer(setting)
        haskey(HELD, setting) && wait(HELD[setting])
        h.p("Result ", setting; data_result=setting)
    end

    const driver = h.script(Raw(raw"""
    (function () {
      const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
      async function reached(check) {
        const end = performance.now() + 8000;
        while (!check()) {
          if (performance.now() > end) return false;
          await sleep(10);
        }
        return true;
      }
      const region = () => document.querySelector('[data-htmxo-follow="/view"]');
      const shown = key => !!region().querySelector('[data-result="' + key + '"]');
      const polling = () => !!region().querySelector('.treebar-poller-inner');
      const pick = value => document.querySelector('input[name="setting"][value="' + value + '"]').click();
      const report = {aborted: [], answered: 0};
      const path = e => e.detail.requestConfig.path;
      const poll = e => path(e).includes('__htmxo_poll=1');
      document.addEventListener('htmx:sendAbort', e => report.aborted.push(poll(e) ? 'poll' : path(e)));
      document.addEventListener('htmx:afterRequest', e => {
        if (poll(e) && e.detail.xhr.status === 200) report.answered++;
      });
      window.addEventListener('load', async () => {
        report.sync = region().getAttribute('hx-sync');
        report.first = await reached(() => shown('a'));
        // A slow result, polled inside the region for several ticks.
        pick('b');
        report.inside = await reached(polling);
        report.answered = 0;
        await sleep(1500);
        report.whileRunning = report.answered;
        await fetch('/test-release/b');
        report.slow = await reached(() => shown('b') && !polling());
        // An input changed while the poller stands in the region.
        pick('c');
        report.insideAgain = await reached(polling);
        pick('a');
        report.changed = await reached(() => shown('a') && !polling());
        await fetch('/test-release/c');
        await sleep(700);
        report.kept = shown('a') && !polling();
        await fetch('/test-report', {method: 'POST', body: JSON.stringify(report)});
      });
    })();
    """))

    @htmx struct PollSyncApp
        "Setting"
        @param setting::String = "a"
        @options(setting) = option_domain(["a", "b", "c"])
        "View"
        @get view() = answer(setting)
        @get index() = semantic_app(__self__; presentation=:tabs, select=e -> e.name === :view,
            progress_after=0.3)
        __page__(body) = htmx(h.main(body), driver; assets=:vendor, pico_version=nothing,
            feedback=false, compose=false, overlay=false)
    end
end

@testitem "a poll slower than its tick is answered inside a result that replaces its requests" setup=[PollSyncFixtures, HTMXOTestPorts] tags=[:browser, :semantic] begin
    using HTMXObjects, HTTP, JSON, Treebars
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        reports = Channel{String}(1)
        # Every answer of the view reaches the page 450 ms late, as through a
        # slow connection: more than two ticks of its poller.
        function control(handler)
            function (req)
                path = HTTP.URI(req.target).path
                if startswith(path, "/test-release/")
                    release!(String(last(split(path, '/'))))
                    return HTTP.Response(204)
                elseif path == "/test-report"
                    put!(reports, String(HTMXObjects._request_body_bytes(req)))
                    return HTTP.Response(204)
                end
                response = handler(req)
                path == "/view" && sleep(0.45)
                response
            end
        end
        hold!("b", "c")
        HTMXObjects._clear_operation_polls!()
        route!(PollSyncApp())
        vendorfiles()
        port = free_port()
        operation_log = HTMXObjects.OPERATION_LOG[]
        # Without the page's operation stream, every answer comes by a poll.
        serve(; port, async=true, access_log=nothing, operation_log=nothing,
              operation_stream=false, middleware=[control])
        try
            mktempdir() do profile
                chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> isready(reports) || process_exited(proc), 100.0) === :ok
                    isready(reports) || error("Chrome returned no poll-sync report")
                    report = JSON.parse(take!(reports))
                    println("Poll sync in a browser: ", JSON.json(report))
                    @test report["sync"] == "this:replace"
                    @test report["first"]
                    @test report["inside"] && report["insideAgain"]
                    @test report["whileRunning"] >= 1
                    @test report["slow"]
                    @test report["changed"] && report["kept"]
                    @test isempty(report["aborted"])
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
        finally
            release!()
            terminate()
            HTMXObjects.OPERATION_LOG[] = operation_log
        end
    end
end
