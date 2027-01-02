using TestItemRunner

# Two mounted apps with inputs of the same names on one page: a mutation's
# answer sets the inputs of the app it lands in (todo `1mrimfp`).

@testmodule SetInputsFixtures begin
    using HTMXObjects
    using HTMXObjects.DynamicObjects: TrackedDirectory
    export SetInputsPage, offer!

    # The drugs on offer are the files of a directory, so one can be added.
    const DRUGS = mktempdir()
    offer!(drug) = touch(joinpath(DRUGS, drug))
    foreach(offer!, ("a", "b", "c"))
    const TABS = entry -> entry.name in (:result, :other, :save, :both, :open, :wait)
    @htmx struct DoseApp
        listing = TrackedDirectory(DRUGS; key = basename)
        "Drug"
        @param drug::String = "a"
        @options(drug) = sort!(collect(keys(listing)))
        "Dose"
        @param dose::Float64 = 10.0
        "Limit"
        @param limit::Float64 = 2 * dose
        "Result"
        @get result() = h.p("result:", drug, ":", dose, ":", limit)
        "Other"
        @get other() = h.p("other:", drug, ":", dose, ":", limit)
        "Save"
        @post save(; note::String="") = h.div(h.p("saved"), set_inputs(drug="b", limit=7))
        "Both"
        @post both(; note::String="") = h.div(h.p("saved"), set_inputs(dose=30, limit=7))
        "Open"
        @post open(; note::String="") = h.div(h.p("saved"), open_tab(:result; drug="b", limit=7))
        "Wait"
        @post wait(; note::String="") = h.div(h.p("saved"), set_inputs(drug="later"))
    end
    # An app without the inputs the others have.
    @htmx struct TitleApp
        "Title"
        @param title::String = "x"
        "Result"
        @get result() = h.p("result:", title)
        "Save"
        @post save(; note::String="") = h.div(h.p("saved"), set_inputs(drug="b", title="y"))
    end
    # A layout of its own, with the sidebar beside the tabset and no page class.
    apart(parts) = h.div(h.div(parts.sidebar),
        tabset(parts.tabs...; id=parts.id * "-tabs", names=parts.tab_names,
               active=parts.active, url_scope=parts.url_scope))
    @htmx struct SetInputsPage
        @include first = DoseApp()
        @include second = DoseApp()
        @include third = TitleApp()
        @get one() = h.section(semantic_app(first; presentation=:tabs, select=TABS); id="first")
        @get two() = h.div(
            h.section(semantic_app(first; presentation=:tabs, select=TABS); id="first"),
            h.section(semantic_app(second; presentation=:tabs, select=TABS); id="second"))
        @get two_apart() = h.div(
            h.section(semantic_app(first; presentation=:tabs, select=TABS, layout=apart); id="first"),
            h.section(semantic_app(second; presentation=:tabs, select=TABS, layout=apart); id="second"))
        @get mixed() = h.div(
            h.section(semantic_app(first; presentation=:tabs, select=TABS); id="first"),
            h.section(semantic_app(third; presentation=:tabs, select=TABS); id="third"))
        @get outside() = h.div(h.p("saved"), set_inputs(drug="b", limit=7))
    end
end

@testitem "set_inputs sets the inputs of the app its answer lands in, in a browser" setup=[SetInputsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        route!(SetInputsPage(); operation_policy=:blocking)
        receipt = Channel{String}(1)
        refresh = Ref(200)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          const stage = document.getElementById('stage'), out = {};
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) { if (Date.now() > end) throw new Error('timeout: ' + label); await sleep(25); }
          }
          // The drug chosen, the limit, and whether the limit still follows the dose.
          const state = id => {
            const app = document.getElementById(id), limit = app.querySelector('input[name="limit"]:not([type="range"])');
            if (!limit) return app.querySelector('[name="title"]').value;
            return [app.querySelector('input[name="drug"]:checked').value, Number(limit.value),
                    limit.hasAttribute('data-htmxo-follows')].join(' ');
          };
          // Until no request runs and nothing has changed for a while: a change
          // reaches the page address and the results after the controls.
          async function still() {
            const now = () => [document.querySelector('.htmx-request') ? Math.random() : '', location.search].concat(ids().map(state)).join();
            for (let last = now(), since = Date.now(), end = since + 15000; Date.now() - since < 500; await sleep(25)) {
              if (Date.now() > end) throw new Error('timeout: the page keeps changing');
              if (now() !== last) { last = now(); since = Date.now(); }
            }
          }
          const ids = () => ['first', 'second', 'third'].filter(id => document.getElementById(id));
          const shown = () => ids().every(id => document.getElementById(id).textContent.includes('result:'));
          // Draw `page`, let `from` answer with `set_inputs`, and note every app's inputs.
          async function answer(name, page, from, action = 'save', then = null) {
            try {
              history.replaceState(null, '', '/');
              await htmx.ajax('GET', page, {target: stage});
              await until(shown, 'results');
              const before = ids().map(state).join(', ');
              if (from) document.querySelector('#' + from + ' form[hx-post$="/' + action + '"]').requestSubmit();
              else await htmx.ajax('GET', '/outside', {target: '#outside'});
              await until(() => document.querySelector(from ? '#' + from : '#outside').textContent.includes('saved'), 'answer');
              if (then) await then();
              await still();
              out[name] = before + ' -> ' + ids().map(state).join(', ') + ' ' + decodeURIComponent(location.search);
              if (page === '/two_apart' && ids().some(id => document.querySelector('#' + id + ' .tabset input[name="drug"]')))
                out[name] += ' no sidebar beside the tabset';
              if (document.querySelector('template[data-htmxo-set-inputs]')) out[name] += ' template left';
            } catch (e) { out[name] = String(e); }
            document.getElementById('outside').textContent = '';
          }
          await answer('second of two', '/two', 'second');
          await answer('first of two', '/two', 'first');
          await answer('outside two', '/two', null);
          await answer('second of two, own layout', '/two_apart', 'second');
          await answer('first of two, own layout', '/two_apart', 'first');
          await answer('the only app', '/one', 'first');
          await answer('outside the only app', '/one', null);
          // The limit's default reads the dose, whose change draws it again.
          await answer('an input that redraws the next', '/one', 'first', 'both');
          await fetch('/refresh?status=500');
          await answer('a failed refresh', '/one', 'first');
          await fetch('/refresh?status=200');
          await answer('another app without the input', '/mixed', 'third');
          await answer('outside, one app has it', '/mixed', null);
          // The tab the answer lands in stays open unless `open_tab` moves on.
          const tabs = () => Array.from(document.querySelectorAll('[role="tab"][aria-selected="true"]')).map(a => a.dataset.tabName).join(' ');
          const save = id => document.querySelector('#' + id + ' a[data-tab-name="open"]').click();
          for (const page of ['/two', '/two_apart']) {
            await answer('open_tab in ' + page, page, null, '', async () => {
              document.getElementById('outside').textContent = '';
              ['first', 'second'].forEach(save);
              await sleep(100);
              document.querySelector('#second form[hx-post$="/open"]').requestSubmit();
            });
            out['open_tab in ' + page] += ' ' + tabs();
          }
          // The value is offered only once the whole page is drawn again.
          await answer('drawn again', '/two', 'second', 'wait', async () => {
            await fetch('/more');
            await htmx.ajax('GET', '/two', {target: stage});
            await until(shown, 'results again');
          });
          fetch('/complete', {method: 'POST', body: JSON.stringify(out)});
        });
        """))
        assets = Dict("/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String))
        page = repr("text/html", htmx(h.div(; id="stage"), h.div(; id="outside"), driver;
            assets="/test-assets", sse_version=nothing, ws_version=nothing, preload_version=nothing,
            pico_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], page)
            haskey(assets, path) &&
                return HTTP.Response(200, ["Content-Type" => "application/javascript"], assets[path])
            path == "/favicon.ico" && return HTTP.Response(204)
            path == "/refresh" && (refresh[] = parse(Int, last(split(req.target, '='))); return HTTP.Response(204))
            # A refresh of the controls that answers after the mutation has settled.
            if occursin("__htmxo_form=", req.target)
                sleep(0.15)
                refresh[] == 200 || return HTTP.Response(refresh[])
            end
            path == "/more" && (offer!("later"); return HTTP.Response(204))
            if path == "/complete"
                isready(receipt) || put!(receipt, String(HTMXObjects._request_body_bytes(req)))
                return HTTP.Response(204)
            end
            dispatch(req.method, req.target; headers=collect(req.headers),
                     body=HTMXObjects._request_body_bytes(req))
        end
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> isready(receipt) || process_exited(process), 90; pollint=0.05) === :ok
                    outcome = isready(receipt) ? HTMXObjects.JSON.parse(take!(receipt)) : Dict{String,Any}()
                    kept, set = "a 20 true", "b 7 false"
                    @test get(outcome, "second of two", "") == "$kept, $kept -> $kept, $set ?second.drug=b&second.limit=7"
                    @test get(outcome, "first of two", "") == "$kept, $kept -> $set, $kept ?first.drug=b&first.limit=7"
                    # No app receives it, so none is changed.
                    @test get(outcome, "outside two", "") == "$kept, $kept -> $kept, $kept "
                    @test get(outcome, "second of two, own layout", "") == "$kept, $kept -> $kept, $set ?second.drug=b&second.limit=7"
                    @test get(outcome, "first of two, own layout", "") == "$kept, $kept -> $set, $kept ?first.drug=b&first.limit=7"
                    @test get(outcome, "another app without the input", "") == "$kept, x -> $kept, y ?third.title=y"
                    @test get(outcome, "outside, one app has it", "") == "$kept, x -> $set, x ?first.drug=b&first.limit=7"
                    for page in ("/two", "/two_apart")
                        @test get(outcome, "open_tab in $page", "") ==
                            "$kept, $kept -> $kept, $set ?first.tab=open&second.tab=result&second.drug=b&second.limit=7 open result"
                    end
                    @test get(outcome, "drawn again", "") == "$kept, $kept -> $kept, later 20 true ?second.drug=later"
                    @test get(outcome, "the only app", "") == "$kept -> $set ?drug=b&limit=7"
                    @test get(outcome, "outside the only app", "") == "$kept -> $set ?drug=b&limit=7"
                    @test get(outcome, "an input that redraws the next", "") == "$kept -> a 7 false ?dose=30&limit=7"
                    @test get(outcome, "a failed refresh", "") == "$kept -> $set ?drug=b&limit=7"
                finally
                    process_exited(process) || kill(process)
                    wait(process)
                end
            end
        finally
            close(server)
        end
    end
end

# A page drawn again takes its inputs from the page address. The server holds a
# controls refresh and the page holds htmx's settle step, so each round meets
# the redraw at the same point however fast the host is.
@testitem "an input set just before the page is drawn again keeps its value, in a browser" setup=[SetInputsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP
        using HTMXObjects.BrowserChecks: with_browser, open_page, evaluate, wait_for

        route!(SetInputsPage(); operation_policy=:blocking)
        withdraw!() = rm(joinpath(SetInputsFixtures.DRUGS, "later"); force=true)
        held, waiting = Ref(false), Ref(false)
        assets = Dict("/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String))
        driver = h.script(Raw(raw"""
        const field = (id, name) => document.querySelector('#' + id + ' input[name="' + name + '"]' +
          (name === 'drug' ? ':checked' : ':not([type="range"])'));
        const state = () => ['first', 'second'].map(id => ['drug', 'dose', 'limit'].map(n => field(id, n).value).join(' ')).join(', ');
        const address = () => Array.from(new URLSearchParams(location.search), p => p.join('=')).sort().join('&');
        const shown = () => ['first', 'second'].every(id => (document.getElementById(id) || stage).textContent.includes('result:'));
        const quiet = () => shown() && !document.querySelector('.htmx-request');
        const answer = () => document.querySelector('#second form[hx-post$="/wait"]').requestSubmit();
        function dose(id, value) {
          const c = field(id, 'dose');
          c.value = value;
          c.dispatchEvent(new Event('change', {bubbles: true}));
        }
        // Draw both apps again; the new page settles once `settle()` is called.
        const HOLD = 86399999, timer = window.setTimeout;
        let settle = null, swapped = false, refreshed = false, left = null;
        window.setTimeout = (f, ms, ...rest) => ms === HOLD ? (settle = f, 0) : timer(f, ms, ...rest);
        document.addEventListener('htmx:beforeSend', e => {
          if (/^\/first.*__htmxo_form=/.test(e.detail.requestConfig.path))
            e.detail.xhr.addEventListener('loadend', () => { refreshed = true; });
        });
        document.addEventListener('htmx:afterSwap', e => { if (e.target.id === 'stage') swapped = true; });
        function redraw() {
          swapped = refreshed = false;
          left = state() + ' ?' + address();
          htmx.ajax('GET', '/two', {target: '#stage', swap: 'innerHTML settle:' + HOLD + 'ms'});
        }
        """))
        page = repr("text/html", htmx(h.div(; id="stage"), driver; assets="/test-assets",
            sse_version=nothing, ws_version=nothing, preload_version=nothing,
            pico_version=nothing, feedback=false, compose=false, overlay=false))
        server = HTTP.serve!("127.0.0.1", 0; verbose=false, listenany=true) do req
            path = HTTP.URI(req.target).path
            path == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], page)
            haskey(assets, path) &&
                return HTTP.Response(200, ["Content-Type" => "application/javascript"], assets[path])
            path == "/favicon.ico" && return HTTP.Response(204)
            if held[] && startswith(path, "/first") && occursin("__htmxo_form=", req.target)
                waiting[] = true
                timedwait(() -> !held[], 60; pollint=0.01)
            end
            dispatch(req.method, req.target; headers=collect(req.headers),
                     body=HTMXObjects._request_body_bytes(req))
        end
        try
            with_browser() do b
                function start()
                    withdraw!()
                    held[] = waiting[] = false
                    open_page(b, "http://127.0.0.1:$(HTTP.port(server))/")
                    evaluate(b, "htmx.ajax('GET', '/two', {target: '#stage'}); 1")
                    @test wait_for(b, "quiet()")
                end
                # A refresh of the first app's controls that stays on its way.
                function hold!()
                    held[] = true
                    evaluate(b, "dose('first', '11'); 1")
                    @test timedwait(() -> waiting[], 15; pollint=0.01) === :ok
                end
                # The held refresh answers once the new page is there, before it settles.
                function redraw()
                    evaluate(b, "redraw(); 1")
                    @test wait_for(b, "swapped && settle")
                    held[] = false
                    @test wait_for(b, "refreshed")
                    evaluate(b, "timer(settle, 20); 1")
                    @test wait_for(b, "quiet() && field('first', 'limit').value === '22'")
                    evaluate(b, "left"), evaluate(b, "state() + ' ?' + address()")
                end
                kept = "a 11 22, later 10 20 ?first.dose=11&second.drug=later"

                # The address does not name either value yet when the page leaves.
                start()
                hold!()
                offer!("later")
                evaluate(b, "answer(); 1")
                @test wait_for(b, "field('second', 'drug').value === 'later'")
                @test redraw() == ("a 11 20, later 10 20 ?", kept)

                # The address names the drug, and is written again before the new page reads it.
                start()
                offer!("later")
                evaluate(b, "answer(); 1")
                @test wait_for(b, "address() === 'second.drug=later'")
                hold!()
                @test redraw() == ("a 11 20, later 10 20 ?second.drug=later", kept)

                # The drug waits for its choice, which only the new page offers,
                # and that page has an older choice still to read.
                start()
                evaluate(b, "document.querySelector('#second input[name=\"drug\"][value=\"b\"]').click(); 1")
                @test wait_for(b, "address() === 'second.drug=b' && quiet()")
                evaluate(b, "answer(); 1")
                @test wait_for(b, "document.querySelector('#second').textContent.includes('saved') && quiet()")
                hold!()
                offer!("later")
                @test redraw() == ("a 11 20, b 10 20 ?second.drug=b", kept)
            end
        finally
            held[] = false
            close(server)
            withdraw!()
        end
    end
end
