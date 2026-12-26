using TestItemRunner

# A table row's own action (`hx-target="closest tr"`) that fails. The error
# article is no row, so it must not take the row's place: the row stays, or
# comes back once the poller that stood in for it leaves, and the article shows
# in a row of its own below the row's detail until the row's next request. It
# used to replace the row, which was then gone until the page was loaded again
# (snag `failed-action-on-e7690894`).
@testmodule FailedRowActionFixtures begin
    using HTMXObjects, HTTP, Treebars
    import HTMXObjects: h, Raw

    export FailedRowApp, reset_failed_rows!, browser_report

    const rows_lock = ReentrantLock()
    const gates = Dict{String,Base.Event}()
    const cells = Dict{String,String}()
    const runs = Dict{String,Int}()
    const BEACONS = String[]
    # Rows marked live, and rows of a table that marks none.
    const LIVE = ["slow", "quick", "ahead", "aheadquick", "aheaddirect", "aheadoob", "spare",
                  "hooked", "hookslow", "silent", "ownrow"]
    const PLAIN = ["pslow", "pquick", "pahead", "paheadquick", "pdelete"]

    function reset_failed_rows!()
        lock(rows_lock) do
            foreach(notify, values(gates))
            empty!(gates); empty!(BEACONS); empty!(runs)
            merge!(empty!(cells), Dict(k => "old-$k" for k in [LIVE; PLAIN]))
        end
        HTMXObjects._clear_operation_polls!()
        nothing
    end

    gate(name) = lock(() -> get!(Base.Event, gates, name), rows_lock)
    release_all!() = lock(() -> foreach(notify, values(gates)), rows_lock)
    reported(prefix) = lock(() -> findfirst(startswith(prefix), BEACONS), rows_lock)
    report_of(prefix) = lock(() -> BEACONS[findfirst(startswith(prefix), BEACONS)], rows_lock)
    set_cell!(key, text) = lock(() -> cells[key] = text, rows_lock)

    const DRIVER = h.script(Raw(raw"""
    (function () {
    const errors = [];
    window.addEventListener('error', e => errors.push(String(e.message)));
    const sleep = ms => new Promise(r => setTimeout(r, ms));
    const release = key => fetch('/failed_row_release?key=' + key);
    async function until(predicate, tries) {
      for (let n = 0; n < tries; n++) { if (predicate()) return true; await sleep(25); }
      return false;
    }
    const $ = id => document.getElementById(id);
    // A row that a failure took off the page has no button left to press: the
    // report says so for that row, and the next rows still run.
    const run = key => { const button = $('run-' + key); if (button) button.click(); };
    // What is on the page for one row: its cells, what follows its detail,
    // and how the table it is in is built.
    function look(key) {
      const row = $('row-' + key), detail = $('detail-' + key);
      const below = detail && detail.nextElementSibling;
      const strip = below && below.classList.contains('htmxo-live-reporter') ? below : null;
      const article = strip && strip.querySelector('article');
      const body = (detail || row || document.querySelector('table')).closest('tbody');
      return {
        rows: document.querySelectorAll('[id="row-' + key + '"]').length,
        details: document.querySelectorAll('[id="detail-' + key + '"]').length,
        cell: $('cell-' + key) ? $('cell-' + key).textContent : null,
        open: Boolean(detail) && !detail.hidden,
        busy: Boolean(row && row.hasAttribute('data-htmxo-live-busy')),
        error: article ? article.textContent : null,
        strip: strip ? strip.textContent.trim() : null,
        shown: Boolean(article) && article.getClientRects().length > 0,
        opacity: strip ? getComputedStyle(strip).opacity : null,
        span: strip ? strip.cells[0].colSpan : null,
        strips: body.querySelectorAll('.htmxo-live-reporter').length,
        pollers: body.querySelectorAll('.treebar-poller').length,
        strays: Array.from(body.children).filter(n => n.tagName !== 'TR').map(n => n.tagName)
      };
    }
    const failed = key => () => { const l = look(key); return l.error !== null && l.pollers === 0; };
    const polling = key => () => Boolean(document.querySelector('.treebar-poller-inner[hx-get*="__htmxo_poll"]'));
    const report = {};
    async function fails(key, slow) {
      run(key);
      if (slow) {
        report[key + '-polled'] = await until(polling(key), 1200);
        await release(key);
      }
      // A failure that is never shown is for the checks to judge.
      report[key + '-shown'] = await until(failed(key), 240);
      await sleep(60);
      report[key] = look(key);
    }
    async function succeeds(key) {
      run(key);
      await until(() => look(key).cell === 'new-' + key, 1200);
      await until(() => look(key).error === null, 80);
      await sleep(60);
      report[key + '-again'] = look(key);
    }
    const only = new URLSearchParams(location.search).get('only');
    window.addEventListener('load', async function () {
      try {
        await sleep(300);
        if (only) {
          for (const key of only.split(',')) { await fails(key, true); await succeeds(key); }
          return;
        }
        await fails('slow', true);
        sortTable(document.querySelector('#live-table thead th'));
        report['slow-sorted'] = look('slow');
        await succeeds('slow');
        await fails('quick', false);
        await succeeds('quick');
        await fails('ahead', true);
        await succeeds('ahead');
        await fails('aheadquick', false);
        report['aheadquick-status'] = $('ahead-status').textContent;
        await succeeds('aheadquick');
        await fails('aheaddirect', false);
        await succeeds('aheaddirect');
        await fails('aheadoob', false);
        report['spare'] = look('spare');
        await succeeds('aheadoob');
        report['aheadoob-status'] = $('ahead-status').textContent;
        await fails('hooked', false);
        await fails('hookslow', true);
        run('silent');
        await sleep(400);
        report['silent'] = look('silent');
        // An error hook that answers with a row of its own still replaces it.
        run('ownrow');
        await until(() => $('cell-ownrow') && $('cell-ownrow').textContent === 'own', 240);
        report['ownrow'] = look('ownrow');
        await fails('pslow', true);
        await succeeds('pslow');
        await fails('pquick', false);
        await succeeds('pquick');
        // The poller stands in for this row while its detail, open, stays.
        $('row-pahead').click();
        report['pahead-opened'] = look('pahead').open;
        await fails('pahead', true);
        await succeeds('pahead');
        await fails('paheadquick', false);
        await succeeds('paheadquick');
        await fails('pdelete', false);
      } catch (err) {
        errors.push(String(err && err.stack || err));
      } finally {
        report.errors = errors;
        await fetch('/failed_row_beacon', { method: 'POST',
          headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
          body: 'text=' + encodeURIComponent('report:' + JSON.stringify(report)) });
      }
    });
    })();
    """))

    # The page's report, from a run in headless Chrome.
    function browser_report(port, path; serve_kw...)
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        page = "http://127.0.0.1:$port$path"
        serve(; port, async=true, access_log=nothing, operation_log=nothing, serve_kw...)
        try
            HTTP.get(page; retry=false)
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile $page`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    timedwait(() -> reported("report:") !== nothing, 180.0; pollint=0.05) === :ok ||
                        error("the page never reported")
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
            chopprefix(report_of("report:"), "report:")
        finally
            release_all!()
            terminate()
        end
    end

    row_table(self, keys; id, live, kw...) = master_detail_table(["Row", "Action"], keys;
        key=identity,
        master=k -> (h.td(h.span(lock(() -> cells[k], rows_lock); id="cell-$k")),
                     h.td(h.button("run"; id="run-$k", type="button",
                                   hx_post=query_url(self / (k == "aheaddirect" ?
                                       "failed_row_direct" : "failed_row_run"); key=k),
                                   hx_target="closest tr",
                                   hx_swap=k == "pdelete" ? "delete" : "outerHTML"))),
        detail=k -> h.p("about $k"),
        master_attrs=_ -> live ? (data_htmxo_live="",) : (;),
        id, kw...)
    table_of(self, key; kw...) = key in LIVE ?
        row_table(self, LIVE; id="live-rows", live=true, kw...) :
        row_table(self, PLAIN; id="plain-rows", live=false, kw...)

    # What a row action does: it fails the first time and answers with its row
    # the next.
    function act(self, key)
        first_run = lock(() -> (runs[key] = get(runs, key, 0) + 1) == 1, rows_lock)
        if first_run
            key in ("slow", "ahead", "hookslow", "pslow", "pahead") && wait(gate(key))
            if key in ("ahead", "pahead")
                set_cell!(key, "failed-$key")
                send_ahead(() -> table_of(self, key; update_rows=key))
            elseif key in ("aheadquick", "aheaddirect", "paheadquick")
                set_cell!(key, "failed-$key")
                # Before a poller runs: content arrives, a function is skipped.
                send_ahead(h.p("one step done"))
                send_ahead(h.span("last failed: $key"; id="ahead-status", hx_swap_oob="true"))
                send_ahead(table_of(self, key; update_rows=key))
                send_ahead(() -> error("a preview was built with no poller"))
            elseif key == "aheadoob"
                # An out-of-band row in front of the error is not an answer
                # that is a row.
                send_ahead(h.tr(h.td(h.span("sent"; id="cell-spare")), h.td();
                                id="row-spare", hx_swap_oob="true"))
            end
            key in ("hooked", "hookslow") && set_cell!(key, "failed-$key")
            error("$key failed")
        end
        set_cell!(key, "new-$key")
        rows = table_of(self, key; update_rows=key)
        # A row and a status line in one answer: the update replaces the button
        # that asked, and the status line still finds its element.
        key == "aheadoob" ?
            h.div(rows, h.span("last done: $key"; id="ahead-status", hx_swap_oob="true")) : rows
    end

    @htmx struct FailedRowApp
        __page__(body) = htmx(h.main(body); assets=:vendor, pico_version=nothing,
            hyperscript_version=nothing)
        # Some rows' failures are rendered by the app: with the row put right
        # beside the message, as nothing at all, and as a row that takes the
        # row's place.
        __error__(err, uid) = begin
            message = sprint(showerror, unwrap_error(err))
            key = first(eachsplit(message, ' '))
            if key in ("hooked", "hookslow")
                h.div(table_of(__self__, key; update_rows=key), h.article("told by the app"))
            elseif key == "silent"
                nothing
            elseif key == "ownrow"
                h.tr(h.td(h.span("own"; id="cell-ownrow")), h.td(); id="row-ownrow")
            else
                default_error()
            end
        end
        "The page"
        @get failed_row_page(; only::String="") = h.section(
            h.p(h.span("nothing failed"; id="ahead-status")),
            h.div(table_of(__self__, "slow"); id="live-table"),
            h.div(table_of(__self__, "pslow"); id="plain-table"), DRIVER)
        "A row action that fails the first time and answers with its row the next"
        @post failed_row_run(; key::String) = act(__self__, key)
        "The same on the request's own task, which never answers with a poller"
        @direct @post failed_row_direct(; key::String) = act(__self__, key)
        "Let a waiting row action go on"
        @get failed_row_release(; key::String) = (notify(gate(key)); h.p("ok"))
        "Where the driver reports"
        @post failed_row_beacon(; text::String="") =
            (lock(() -> push!(BEACONS, text), rows_lock); h.p("ok"))
    end
end

@testitem "a table row stays when its action fails, the error in a row below it" setup=[FailedRowActionFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, JSON, Test
        route!(FailedRowApp())
        vendorfiles()
        reset_failed_rows!()
        text = browser_report(free_port(), "/failed_row_page")
        println("failed row report: ", text)
        r = JSON.parse(text)
        @test r["errors"] == []
        # Which rows took a poller, so that each way to fail is covered.
        @test all(k -> r["$k-polled"] === true, ["slow", "ahead", "hookslow", "pslow", "pahead"])
        # What the row shows after its failure: the cells it had, or those
        # the route sent ahead, or the error hook put right.
        for (key, cell) in ("slow" => "old-slow", "quick" => "old-quick",
                            "ahead" => "failed-ahead", "aheadquick" => "failed-aheadquick",
                            "aheaddirect" => "failed-aheaddirect", "aheadoob" => "old-aheadoob",
                            "hooked" => "failed-hooked", "hookslow" => "failed-hookslow",
                            "pslow" => "old-pslow", "pquick" => "old-pquick",
                            "pahead" => "failed-pahead", "paheadquick" => "failed-paheadquick",
                            "pdelete" => "old-pdelete")
            @testset "$key" begin
                seen = r[key]
                @test r["$key-shown"] === true
                @test seen["rows"] == 1
                @test seen["details"] == 1
                @test seen["cell"] == cell
                @test seen["strays"] == []
                @test seen["pollers"] == 0
                @test seen["busy"] === false
                # The article, with its error id, spans the table below the
                # row's detail and is as readable as the table.
                @test seen["shown"] === true
                @test occursin(startswith(key, "hook") ? "told by the app" : r"HTMXObjects caught an error|Error ID", something(seen["error"], ""))
                @test seen["span"] == 2
                @test seen["opacity"] == "1"
            end
        end
        # The other parts of a quick failure land too: one in front of the
        # error, an out-of-band one where its element is.
        @test startswith(something(r["aheadquick"]["strip"], ""), "one step done")
        @test r["aheadquick-status"] == "last failed: aheadquick"
        @test r["aheadoob-status"] == "last done: aheadoob"
        # A row sent ahead while a poller stands in for it keeps its detail open.
        @test r["pahead-opened"] === true
        @test r["pahead"]["open"] === true
        @test r["spare"]["cell"] == "sent"
        @test r["spare"]["rows"] == 1
        # The error moves with its row, and the row's next run clears it.
        @test r["slow-sorted"]["error"] == r["slow"]["error"]
        for key in ("slow", "quick", "ahead", "aheadquick", "aheaddirect", "aheadoob",
                    "pslow", "pquick", "pahead", "paheadquick")
            @testset "$key again" begin
                seen = r["$key-again"]
                @test seen["cell"] == "new-$key"
                @test seen["rows"] == 1
                @test seen["details"] == 1
                @test seen["error"] === nothing
                @test seen["strips"] == 0
                @test seen["pollers"] == 0
                @test seen["strays"] == []
            end
        end
        # An error hook that answers with nothing leaves the row alone, with
        # no empty strip below it.
        @test r["silent"]["cell"] == "old-silent"
        @test r["silent"]["rows"] == 1
        @test r["silent"]["span"] === nothing
        # An error hook that answers with a row still replaces the row.
        @test r["ownrow"]["cell"] == "own"
        @test r["ownrow"]["rows"] == 1
        @test r["ownrow"]["error"] === nothing
    end
end

# Without the operation stream only the poll's answers bring parts, and the last
# one, the failure's, used to leave out those sent since the one before.
@testitem "a row sent ahead of a slow failure lands on a page without the operation stream" setup=[FailedRowActionFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, JSON, Test
        route!(FailedRowApp())
        vendorfiles()
        reset_failed_rows!()
        text = browser_report(free_port(), "/failed_row_page?only=ahead,pahead";
                              operation_stream=false)
        println("failed row report without a stream: ", text)
        r = JSON.parse(text)
        @test r["errors"] == []
        for key in ("ahead", "pahead")
            @testset "$key" begin
                @test r["$key-polled"] === true
                @test r["$key-shown"] === true
                @test r[key]["cell"] == "failed-$key"
                @test r[key]["rows"] == 1
                @test r[key]["details"] == 1
                @test r[key]["strays"] == []
                @test r["$key-again"]["cell"] == "new-$key"
                @test r["$key-again"]["strips"] == 0
            end
        end
    end
end
