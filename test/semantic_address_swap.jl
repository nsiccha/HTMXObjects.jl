using TestItemRunner

@testmodule QueuedAddressFixtures begin
    using HTMXObjects, HTTP
    using HTMXObjects.DynamicObjects: option_domain
    export QueuedAddressApp, QUEUED_GATES, QUEUED_DONE, reset_queued_gates!

    const QUEUED_GATES = Dict{String,Base.Event}()
    const QUEUED_DONE = Dict{String,Base.Event}()

    function reset_queued_gates!()
        for k in ("queued_ready", "queued_poll")
            QUEUED_GATES[k] = Base.Event()
            QUEUED_DONE[k] = Base.Event()
        end
    end

    const ADDRESS_DRIVER = h.script(Raw(raw"""
    window.addEventListener('load', async function() {
      const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
      async function until(check, label) {
        const end = Date.now() + 15000;
        while (!check()) {
          if (Date.now() > end) throw new Error('timeout: ' + label + ' at ' + location.search);
          await sleep(25);
        }
      }
      const shown = () => {
        const el = document.querySelector('[data-htmxo-follow^="/timecourse"] .result');
        return el ? el.textContent.trim() : '';
      };
      const field = name => document.querySelector('input[name="' + name + '"]');
      const checked = name => {
        const el = document.querySelector('input[name="' + name + '"]:checked');
        return el ? el.value : null;
      };
      const relevant = name => {
        const el = document.querySelector('[data-htmxo-relevant="' + name + '"]');
        return !!el && !el.hidden;
      };
      const choose = (name, value) => document.querySelector('input[name="' + name + '"][value="' + value + '"]').click();
      const params = () => new URLSearchParams(location.search);
      const out = {};
      try {
        const mode = params().get('mode') || 'lazy';
        if (mode === 'lazy') {
          await until(() => shown() === 'tc:one/cohort/64/parametric/std/a', 'lazy initial');
          out.basis = checked('basis');
          out.subjects = field('subjects').value;
          out.sampling = checked('sampling');
          out.relevantSubjects = relevant('subjects');
          out.relevantSampling = relevant('sampling');
          out.shown = shown();
        } else {
          await until(() => shown() === 'tc:one/typical/100/bootstrap/std/a', 'initial typical');
          // Wait one settle turn so any spurious address-triggered refresh would fire.
          await sleep(250);
          out.initialCounts = await (await fetch('/test-counts')).json();
          out.hiddenSubjects = field('subjects').value;
          out.hiddenSampling = checked('sampling');
          out.relevantBefore = relevant('subjects');
          choose('basis', 'cohort');
          await until(() => shown().startsWith('tc:one/cohort/'), 'cohort result');
          await until(() => params().get('basis') === 'cohort', 'cohort address');
          out.cohortShown = shown();
          out.cohortSubjects = field('subjects').value;
          out.cohortSampling = checked('sampling');
          out.cohortAddressSubjects = params().get('subjects');
          out.cohortAddressSampling = params().get('sampling');
          // Edit subjects to 32, then trigger a partial control refresh (fit -> two)
          // and confirm the edited value is kept rather than re-overwritten by the URL.
          const subj = field('subjects');
          subj.value = '32';
          subj.dispatchEvent(new Event('change', {bubbles: true}));
          await until(() => shown() === 'tc:one/cohort/32/parametric/std/a', 'edited 32');
          await until(() => params().get('subjects') === '32', 'address 32');
          choose('fit', 'two');
          await until(() => relevant('output') && shown().startsWith('tc:two/cohort/'), 'fit two');
          out.afterRefreshShown = shown();
          out.afterRefreshSubjects = field('subjects').value;
          out.afterRefreshOutput = field('output').value;
        }
        out.status = 'passed';
      } catch (err) {
        out.status = String(err);
      }
      await fetch('/test-complete', {method: 'POST', body: JSON.stringify(out)});
    }, {once: true});
    """))

    function _wait_mode(req)
        req isa HTTP.Request || return nothing
        mode = get(HTTP.URIs.queryparams(HTTP.URI(req.target)), "mode", "")
        if haskey(QUEUED_GATES, mode)
            wait(QUEUED_GATES[mode])
        end
        mode
    end

    @htmx struct QueuedAddressApp
        "Fit"
        @param fit::String = "one"
        @options(fit) = option_domain(["one" => "One output", "two" => "Two outputs"])
        "Prediction basis"
        @param basis::String = "typical"
        @options(basis) = option_domain(["typical" => "Typical subject", "cohort" => "New subjects"])
        "Subjects"
        @param subjects::Int = 100
        @relevant(subjects) = basis != "typical"
        "Sampling"
        @param sampling::String = "bootstrap"
        @options(sampling) = option_domain(["bootstrap" => "Bootstrap", "parametric" => "Parametric"])
        @relevant(sampling) = basis != "typical"
        "Summary"
        @param summary::String = "std"
        @options(summary) = subjects > 50 ? ["std", "wide"] : ["std"]
        "Output"
        @param output::String = "a"
        outputs = fit == "two" ? ["a", "b"] : ["a"]
        @relevant(output) = length(outputs) > 1
        "Time course"
        @get timecourse() = h.p("tc:", fit, "/", basis, "/", subjects, "/", sampling, "/", summary, "/", output; class="result")
        "Other"
        @get other() = h.p("other:", fit, "/", basis, "/", subjects, "/", sampling, "/", summary, "/", output; class="result")
        @get sub() = semantic_app(__self__; presentation=:tabs,
            select=e -> e.name in (:timecourse, :other), active="timecourse")
        @get embedded() = lazy("/sub")
        @get index() = begin
            mode = _wait_mode(HTMXObjects._req_of(__self__))
            res = semantic_app(__self__; presentation=:tabs,
                select=e -> e.name in (:timecourse, :other), active="timecourse")
            mode !== nothing && haskey(QUEUED_DONE, mode) && notify(QUEUED_DONE[mode])
            res
        end
        __page__(body) = htmx(h.main(body), ADDRESS_DRIVER; assets=:vendor, pico_version=nothing,
            hyperscript_version=nothing, compose=false, overlay=false, feedback=false)
    end
end

@testitem "swapped-in semantic_app forms apply the page address once without spurious hidden-input refreshes" setup=[QueuedAddressFixtures, HTMXOTestPorts] tags=[:browser, :semantic] begin
    using HTMXObjects, HTTP, JSON, Treebars
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        route!(QueuedAddressApp(); operation_policy=OperationPolicy(:auto; poll_interval="60ms"))
        vendorfiles()
        # Warm JIT on the sync route so mode=sync stays well inside the 100 ms inline budget.
        dispatch(:GET, "/?mode=sync&tab=timecourse&subjects=64&sampling=parametric&output=b")
        dispatch(:GET, "/timecourse")

        function run_trial(url, mode)
            reset_queued_gates!()
            HTMXObjects._clear_operation_polls!()
            receipt = Channel{String}(1)
            counts_lock = ReentrantLock()
            counts = Dict{String,Int}("timecourse" => 0, "form_refresh" => 0, "page_load" => 0, "poller" => 0)
            function middleware(handler)
                function (req)
                    uri = HTTP.URI(req.target)
                    path = uri.path
                    if path == "/test-complete"
                        isready(receipt) || put!(receipt, String(HTMXObjects._request_body_bytes(req)))
                        return HTTP.Response(204)
                    elseif path == "/test-counts"
                        snap = lock(counts_lock) do
                            copy(counts)
                        end
                        return HTTP.Response(200, ["Content-Type" => "application/json"], JSON.json(snap))
                    elseif path == "/favicon.ico"
                        return HTTP.Response(204)
                    end
                    if path == "/timecourse"
                        lock(counts_lock) do
                            if occursin("__htmxo_form=", req.target)
                                counts["form_refresh"] += 1
                            elseif !occursin("__htmxo_operation=", req.target)
                                counts["timecourse"] += 1
                            end
                        end
                    end
                    if mode == "queued_ready" && path == "/" && occursin("__htmxo_operation=", req.target) && !occursin("__htmxo_poll=", req.target)
                        timedwait(() -> QUEUED_DONE["queued_ready"].set, 5.0; pollint=0.01)
                    end
                    resp = handler(req)
                    if path == "/" && resp isa HTTP.Response
                        body = String(HTMXObjects._response_bytes(resp))
                        if occursin("data-htmxo-operation-load", body)
                            lock(counts_lock) do
                                counts["page_load"] += 1
                            end
                            mode == "queued_ready" && notify(QUEUED_GATES["queued_ready"])
                        elseif mode == "queued_poll" && occursin("treebar-poller", body)
                            lock(counts_lock) do
                                counts["poller"] += 1
                            end
                            notify(QUEUED_GATES["queued_poll"])
                        end
                    end
                    resp
                end
            end

            operation_log = HTMXObjects.OPERATION_LOG[]
            port = free_port()
            serve(; port, async=true, access_log=nothing, operation_log=nothing, middleware=[middleware])
            try
                mktempdir() do profile
                    cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port$url`
                    browser_log = joinpath(profile, "browser.log")
                    proc = run(pipeline(cmd; stdout=devnull, stderr=browser_log); wait=false)
                    try
                        @test timedwait(() -> isready(receipt) || process_exited(proc), 90; pollint=0.05) === :ok
                        isready(receipt) ? JSON.parse(take!(receipt)) : Dict("status" => read(browser_log, String))
                    finally
                        process_exited(proc) || kill(proc)
                        wait(proc)
                    end
                end
            finally
                foreach(notify, values(QUEUED_GATES))
                terminate()
                HTMXObjects.OPERATION_LOG[] = operation_log
            end
        end

        for mode in ("sync", "queued_ready", "queued_poll")
            url = "/?mode=$(mode)&tab=timecourse&subjects=64&sampling=parametric&output=b"
            out = run_trial(url, mode)
            @test (mode, get(out, "status", nothing)) == (mode, "passed")
            get(out, "status", nothing) == "passed" || continue
            counts = out["initialCounts"]
            if mode == "sync"
                @test (mode, counts["page_load"]) == (mode, 0)
            elseif mode == "queued_ready"
                @test (mode, counts["page_load"]) == (mode, 1)
                @test (mode, counts["poller"]) == (mode, 0)
            else
                @test (mode, counts["page_load"]) == (mode, 1)
                @test (mode, counts["poller"] >= 1) == (mode, true)
            end
            # Hidden address controls must not trigger spurious control refreshes or duplicate results.
            @test (mode, counts["form_refresh"]) == (mode, 0)
            @test (mode, counts["timecourse"]) == (mode, 1)
            @test (mode, out["relevantBefore"]) == (mode, false)
            @test (mode, out["hiddenSubjects"]) == (mode, "64")
            @test (mode, out["hiddenSampling"]) == (mode, "parametric")
            @test (mode, out["cohortShown"]) == (mode, "tc:one/cohort/64/parametric/std/a")
            @test (mode, out["cohortSubjects"]) == (mode, "64")
            @test (mode, out["cohortSampling"]) == (mode, "parametric")
            @test (mode, out["cohortAddressSubjects"]) == (mode, "64")
            @test (mode, out["cohortAddressSampling"]) == (mode, "parametric")
            @test (mode, out["afterRefreshShown"]) == (mode, "tc:two/cohort/32/parametric/std/b")
            @test (mode, out["afterRefreshSubjects"]) == (mode, "32")
            @test (mode, out["afterRefreshOutput"]) == (mode, "b")
        end

        # A semantic_app swapped into a page via a lazy fragment (server never saw location.search).
        lazy_out = run_trial("/embedded?basis=cohort&subjects=64&sampling=parametric&tab=timecourse", "lazy")
        @test get(lazy_out, "status", nothing) == "passed"
        if get(lazy_out, "status", nothing) == "passed"
            @test lazy_out["basis"] == "cohort"
            @test lazy_out["subjects"] == "64"
            @test lazy_out["sampling"] == "parametric"
            @test lazy_out["relevantSubjects"] == true
            @test lazy_out["relevantSampling"] == true
            @test lazy_out["shown"] == "tc:one/cohort/64/parametric/std/a"
        end
    end
end

@testitem "semantic_follow_script hooks applyAddress on htmx:load and guards hidden address events" tags=[:unit, :semantic] begin
    using HTMXObjects
    follow = repr("text/html", HTMXObjects.semantic_follow_script())
    refresh = string(HTMXObjects.semantic_refresh_script())
    # Register selections before restoring the address, then arm the results.
    @test occursin("addEventListener('htmx:load', function(e) { loadInputs(e.target); arm(e.target);", follow)
    @test occursin(r"querySelectorAll\(selectionSelector\)\.forEach\(register\);\s*applyAddress\(root\);", follow)
    @test occursin("htmxoHiddenAddress", follow)
    @test occursin("htmxoHiddenAddress", refresh)
    @test !occursin("hx-trigger=\"load\"", follow)
    @test !occursin("hx-trigger=\"load\"", refresh)
    @test !occursin("treebar-", follow)
    @test !occursin("treebar-", refresh)
end
