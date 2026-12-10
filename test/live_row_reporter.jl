using TestItemRunner

# The rows of a `master_detail_table` marked `data-htmxo-live`, whose slow
# per-row action answers with the table's own row update (`update_rows`),
# asked for from inside the row (`hx-target="closest tr"`). The live refresh
# keeps the row's cells on screen while its progress shows beside it, and the
# answered rows land where the full table puts them. A reporter used to be a
# `div` put after every marked row at page load, between each master and its
# detail row; a row update then placed rows after a master with its detail
# still to come, and the reporter of the row it answered stayed on the page,
# shown, as an empty strip under the table's rows (snag
# `live-reporter-br-4331f0a6`).
@testmodule LiveRowReporterFixtures begin
    using HTMXObjects, HTTP, Treebars
    import HTMXObjects: h, Raw

    export LiveRowApp, reset_live_rows!, release!, report_of, reported

    const rows_lock = ReentrantLock()
    const gates = Dict{String,Base.Event}()
    const cells = Dict{String,String}()
    const ranks = Dict{String,Float64}()
    const BEACONS = String[]
    const KEYS = ["a", "b", "c", "d"]

    function reset_live_rows!()
        lock(rows_lock) do
            foreach(notify, values(gates))   # free what an earlier run left waiting
            empty!(gates)
            empty!(BEACONS)
            merge!(empty!(cells), Dict(k => "old-$k" for k in KEYS))
            merge!(empty!(ranks), Dict(k => Float64(i) for (i, k) in enumerate(KEYS)))
        end
        HTMXObjects._clear_operation_polls!()
        nothing
    end

    gate(name) = lock(() -> get!(Base.Event, gates, name), rows_lock)
    release!(name) = notify(gate(name))
    reported(prefix) = lock(() -> findfirst(startswith(prefix), BEACONS), rows_lock)
    report_of(prefix) = lock(() -> BEACONS[findfirst(startswith(prefix), BEACONS)], rows_lock)

    # The driver runs each row action, looks at the table while it runs and
    # once its rows have landed, and reports every finding at the end.
    const DRIVER = h.script(Raw(raw"""
    (function () {
    const errors = [];
    window.addEventListener('error', e => errors.push(String(e.message)));
    const sleep = ms => new Promise(r => setTimeout(r, ms));
    const beacon = text => fetch('/live_row_beacon?text=' + encodeURIComponent(text));
    const release = key => fetch('/live_row_release?key=' + key);
    async function until(predicate, tries) {
      for (let n = 0; n < tries; n++) {
        if (predicate()) return true;
        await sleep(25);
      }
      return false;
    }
    const tbody = () => document.querySelector('#live-table table > tbody');
    const text = id => { const el = document.getElementById(id); return el ? el.textContent : null; };
    const reporters = () => Array.from(document.querySelectorAll('.htmxo-live-reporter'));
    // The body's children: a master and its detail, then the row's progress
    // while a refresh of it runs.
    const order = () => Array.from(tbody().children).map(n =>
      n.classList.contains('htmxo-live-reporter') ? 'progress:' + n.__htmxoLiveTarget.id : n.id || n.tagName);
    // What breaks the table's shape: a child that is no row, a master whose
    // next row is not its detail, a progress row away from its row, or one
    // on screen with nothing running in it.
    function broken() {
      const bad = [];
      const kids = Array.from(tbody().children);
      kids.forEach((n, i) => {
        if (n.tagName !== 'TR') bad.push('no row: ' + n.tagName + '.' + n.className);
        if (n.id.startsWith('row-') && (!kids[i + 1] || kids[i + 1].id !== 'detail-' + n.id.slice(4)))
          bad.push(n.id + ' apart from its detail');
        if (n.classList.contains('htmxo-live-reporter')) {
          const t = n.__htmxoLiveTarget;
          if (!t || !t.isConnected || kids[i - 1] !== document.getElementById('detail-' + t.id.slice(4)))
            bad.push('progress apart from ' + (t && t.id));
          if (!n.hidden && !n.querySelector('.treebar-poller')) bad.push('empty progress shown');
        }
      });
      return bad;
    }
    const report = {};
    const look = name => { report[name] = { order: order(), broken: broken() }; return report[name]; };
    // A refresh running in a row: its cells stay, its progress row spans the
    // table after the row's detail.
    function during(key, name) {
      const seen = look('during-' + (name || key));
      const row = document.getElementById('row-' + key);
      const rep = row && row.__htmxoReporter;
      seen.busy = Boolean(row && row.hasAttribute('data-htmxo-live-busy'));
      seen.cells = row ? row.cells.length : 0;
      seen.kept = text('cell-' + key);
      seen.progress = rep && rep.isConnected ? {
        tag: rep.tagName, hidden: rep.hidden, after: rep.previousElementSibling && rep.previousElementSibling.id,
        span: rep.firstElementChild && rep.firstElementChild.colSpan, poller: Boolean(rep.querySelector('.treebar-poller-inner'))
      } : null;
      return seen;
    }
    function after(name) {
      const seen = look(name);
      seen.reporters = reporters().length;
      seen.busy = document.querySelectorAll('[data-htmxo-live-busy]').length;
      seen.pollers = document.querySelectorAll('.treebar-poller, .treebar-terminal').length;
      return seen;
    }
    async function run(keys) {
      keys.forEach(k => document.getElementById('run-' + k).click());
      return until(() => keys.every(k => {
        const row = document.getElementById('row-' + k), rep = row && row.__htmxoReporter;
        return rep && rep.isConnected && !rep.hidden && rep.querySelector('.treebar-poller-inner[hx-get*="__htmxo_poll"]');
      }), 2400);
    }
    // Landed: the cell shows the answer. Its progress row then has a moment
    // to leave; what stays is for the checks to judge.
    async function landed(key) {
      const shown = await until(() => text('cell-' + key) === 'new-' + key, 2400);
      await until(() => !reporters().some(r => r.__htmxoLiveTarget && r.__htmxoLiveTarget.id === 'row-' + key), 80);
      return shown;
    }
    window.addEventListener('load', async function () {
      try {
        await sleep(300);
        after('load');
        // One row, answered in place.
        report.ranB = await run(['b']);
        during('b');
        await release('b');
        report.landedB = await landed('b');
        after('after-b');
        // One row the answer moves to the top.
        report.ranC = await run(['c']);
        during('c');
        await release('c');
        report.landedC = await landed('c');
        after('after-c');
        // Two rows at once: `d`'s answer puts it right after `a`, whose
        // refresh still runs, and the table is sorted before `a` answers.
        report.ranAD = await run(['a', 'd']);
        during('a');
        await release('d');
        report.landedD = await landed('d');
        during('a', 'a-after-d');
        sortTable(document.querySelector('#live-table thead th'));
        during('a', 'a-sorted');
        await release('a');
        report.landedA = await landed('a');
        await sleep(100);
        after('after-a');
        report.cells = ['a', 'b', 'c', 'd'].map(k => text('cell-' + k));
      } catch (err) {
        errors.push(String(err && err.stack || err));
      }
      report.errors = errors;
      await beacon('report:' + JSON.stringify(report));
    });
    })();
    """))

    live_table(self; kw...) = master_detail_table(["Row", "Action"],
        sort(KEYS; by=k -> lock(() -> ranks[k], rows_lock));
        key=identity,
        master=k -> (h.td(h.span(lock(() -> cells[k], rows_lock); id="cell-$k")),
                     h.td(h.button("run"; id="run-$k", type="button",
                                   hx_post=query_url(self / "live_row_run"; key=k),
                                   hx_target="closest tr"))),
        detail_url=k -> string(query_url(self / "live_row_detail"; key=k)),
        master_attrs=_ -> (data_htmxo_live="",),
        id="live-rows", kw...)

    @htmx struct LiveRowApp
        __page__(body) = htmx(h.main(body); assets=:vendor, pico_version=nothing,
            hyperscript_version=nothing)
        "The page"
        @get live_row_page() = h.section(h.div(live_table(__self__); id="live-table"), DRIVER)
        "A row's detail"
        @get live_row_detail(; key::String) = h.p("about $key")
        "A slow row action answering with its row"
        @post live_row_run(; key::String) = begin
            wait(gate(key))
            lock(rows_lock) do
                cells[key] = "new-$key"
                key == "c" && (ranks["c"] = 0.0)
                key == "d" && (ranks["d"] = 1.5)
            end
            live_table(__self__; update_rows=key)
        end
        "Let a row action answer"
        @get live_row_release(; key::String) = (release!(key); h.p("ok"))
        "Where the driver reports"
        @get live_row_beacon(; text::String="") =
            (lock(() -> push!(BEACONS, text), rows_lock); h.p("ok"))
    end
end

@testitem "live master rows keep their detail beside them and leave no progress behind" setup=[LiveRowReporterFixtures, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, JSON, Test
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        route!(LiveRowApp())
        vendorfiles()
        reset_live_rows!()
        port = free_port()
        serve(; port, async=true, access_log=nothing, operation_log=nothing)
        try
            HTTP.get("http://127.0.0.1:$port/live_row_page"; retry=false)
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/live_row_page`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> reported("report:") !== nothing, 180.0; pollint=0.05) === :ok
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
            r = JSON.parse(chopprefix(report_of("report:"), "report:"))
            println("live row report: ", JSON.json(r))
            pairs(keys) = reduce(vcat, [["row-$k", "detail-$k"] for k in keys])
            @test r["errors"] == []
            # At rest the page holds no progress row: each master's next row
            # is its detail.
            @test r["load"]["reporters"] == 0
            @test r["load"]["order"] == pairs(["a", "b", "c", "d"])
            @test r["load"]["broken"] == []
            # While a row's refresh runs, the row keeps its cells, and its
            # progress is a row of its own, spanning both columns, after the
            # row's detail.
            @test r["ranB"] === true
            b = r["during-b"]
            @test b["busy"] === true
            @test b["cells"] == 2
            @test b["kept"] == "old-b"
            @test b["progress"]["tag"] == "TR"
            @test b["progress"]["hidden"] === false
            @test b["progress"]["after"] == "detail-b"
            @test b["progress"]["span"] == 2
            @test b["progress"]["poller"] === true
            @test b["order"] == [pairs(["a", "b"]); "progress:row-b"; pairs(["c", "d"])]
            @test b["broken"] == []
            # Answered in place: the table as the full render has it, and
            # nothing of the refresh left.
            @test r["landedB"] === true
            for (name, keys) in (("after-b", ["a", "b", "c", "d"]), ("after-c", ["c", "a", "b", "d"]))
                seen = r[name]
                @test seen["order"] == pairs(keys)
                @test seen["broken"] == []
                @test seen["reporters"] == 0
                @test seen["busy"] == 0
                @test seen["pollers"] == 0
            end
            # Answered elsewhere: the row moved to the top with its detail.
            @test r["ranC"] === true
            @test r["during-c"]["broken"] == []
            @test r["landedC"] === true
            # Two refreshes at once. `d` lands after `a`, past `a`'s detail
            # and running progress, and `a`'s progress stays with `a`,
            # through a sort as well.
            @test r["ranAD"] === true
            @test r["during-a"]["broken"] == []
            @test r["landedD"] === true
            ad = r["during-a-after-d"]
            @test ad["order"] == [pairs(["c", "a"]); "progress:row-a"; pairs(["d", "b"])]
            @test ad["busy"] === true
            @test ad["kept"] == "old-a"
            @test ad["broken"] == []
            @test ad["progress"]["after"] == "detail-a"
            sorted = r["during-a-sorted"]
            @test sorted["broken"] == []
            @test sorted["progress"]["after"] == "detail-a"
            @test count(==("progress:row-a"), sorted["order"]) == 1
            @test r["landedA"] === true
            last = r["after-a"]
            @test last["broken"] == []
            @test last["reporters"] == 0
            @test last["busy"] == 0
            @test last["pollers"] == 0
            @test sort(filter(startswith("row-"), last["order"])) == ["row-a", "row-b", "row-c", "row-d"]
            @test r["cells"] == ["new-a", "new-b", "new-c", "new-d"]
        finally
            foreach(release!, ["a", "b", "c", "d"])
            terminate()
        end
    end
end
