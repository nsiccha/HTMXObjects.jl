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

    export FailedRowApp, reset_failed_rows!, release_all!, report_of, reported

    const rows_lock = ReentrantLock()
    const gates = Dict{String,Base.Event}()
    const cells = Dict{String,String}()
    const runs = Dict{String,Int}()
    const BEACONS = String[]
    # Rows marked live, and rows of a table that marks none.
    const LIVE = ["slow", "quick", "ahead", "hooked", "hookslow", "silent", "ownrow"]
    const PLAIN = ["pslow", "pquick", "pdelete"]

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
        busy: Boolean(row && row.hasAttribute('data-htmxo-live-busy')),
        error: article ? article.textContent : null,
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
    window.addEventListener('load', async function () {
      try {
        await sleep(300);
        await fails('slow', true);
        sortTable(document.querySelector('#live-table thead th'));
        report['slow-sorted'] = look('slow');
        await succeeds('slow');
        await fails('quick', false);
        await succeeds('quick');
        await fails('ahead', true);
        await succeeds('ahead');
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
        await fails('pdelete', false);
      } catch (err) {
        errors.push(String(err && err.stack || err));
      }
      report.errors = errors;
      await fetch('/failed_row_beacon', { method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: 'text=' + encodeURIComponent('report:' + JSON.stringify(report)) });
    });
    })();
    """))

    row_table(self, keys; id, live, kw...) = master_detail_table(["Row", "Action"], keys;
        key=identity,
        master=k -> (h.td(h.span(lock(() -> cells[k], rows_lock); id="cell-$k")),
                     h.td(h.button("run"; id="run-$k", type="button",
                                   hx_post=query_url(self / "failed_row_run"; key=k),
                                   hx_target="closest tr",
                                   hx_swap=k == "pdelete" ? "delete" : "outerHTML"))),
        detail=k -> h.p("about $k"),
        master_attrs=_ -> live ? (data_htmxo_live="",) : (;),
        id, kw...)
    table_of(self, key; kw...) = key in LIVE ?
        row_table(self, LIVE; id="live-rows", live=true, kw...) :
        row_table(self, PLAIN; id="plain-rows", live=false, kw...)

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
        @get failed_row_page() = h.section(
            h.div(table_of(__self__, "slow"); id="live-table"),
            h.div(table_of(__self__, "pslow"); id="plain-table"), DRIVER)
        "A row action that fails the first time and answers with its row the next"
        @post failed_row_run(; key::String) = begin
            first_run = lock(() -> (runs[key] = get(runs, key, 0) + 1) == 1, rows_lock)
            if first_run
                key in ("slow", "ahead", "hookslow", "pslow") && wait(gate(key))
                if key == "ahead"
                    set_cell!(key, "failed-ahead")
                    send_ahead(() -> table_of(__self__, key; update_rows=key))
                end
                key in ("hooked", "hookslow") && set_cell!(key, "failed-$key")
                error("$key failed")
            end
            set_cell!(key, "new-$key")
            table_of(__self__, key; update_rows=key)
        end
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
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        route!(FailedRowApp())
        vendorfiles()
        reset_failed_rows!()
        port = free_port()
        serve(; port, async=true, access_log=nothing, operation_log=nothing)
        try
            HTTP.get("http://127.0.0.1:$port/failed_row_page"; retry=false)
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/failed_row_page`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> reported("report:") !== nothing, 180.0; pollint=0.05) === :ok
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
            r = JSON.parse(chopprefix(report_of("report:"), "report:"))
            println("failed row report: ", JSON.json(r))
            @test r["errors"] == []
            # Which rows took a poller, so that each way to fail is covered.
            @test all(k -> r["$k-polled"] === true, ["slow", "ahead", "hookslow", "pslow"])
            # What the row shows after its failure: the cells it had, or those
            # the route sent ahead, or the error hook put right.
            for (key, cell) in ("slow" => "old-slow", "quick" => "old-quick",
                                "ahead" => "failed-ahead", "hooked" => "failed-hooked",
                                "hookslow" => "failed-hookslow",
                                "pslow" => "old-pslow", "pquick" => "old-pquick",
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
            # The error moves with its row, and the row's next run clears it.
            @test r["slow-sorted"]["error"] == r["slow"]["error"]
            for key in ("slow", "quick", "ahead", "pslow", "pquick")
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
        finally
            release_all!()
            terminate()
        end
    end
end
