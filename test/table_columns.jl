using TestItemRunner

# A whole-table morph keeps the table element. Longer numbers used to wrap
# inside the columns of the previous result, unlike a fresh copy of the same
# answer. Check before a resize or another task can correct the first frame.
@testitem "a table redrawn in place sizes its columns for the new text" tags=[:browser] begin
    using HTMXObjects, HTMXObjects.BrowserChecks
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        table(value) = sortable_table(["Name", "A", "B", "C", "D", "E", "F"],
            [h.tr(h.td("First"), [h.td(value) for _ in 1:6])];
            sortable=false, sticky=false, column_menu=false)
        short = table("10 (5–20)")
        long = table("40,000 (10,000–100,000)")
        style = h.style(Raw("""
            main { width: 640px; }
            table { width: 100%; border-collapse: collapse; font: 16px monospace; }
            th, td { padding: 8px 16px; }
            """))
        content = h.main(style, h.div(short; id="room"), h.div(long; id="fresh"),
            h.template(long; id="answer"), h.template(short; id="initial"))
        mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:htmx, :idiomorph))
            page = joinpath(directory, "page.html")
            write(page, repr("text/html", htmx(content; assets="vendor",
                idiomorph_version=HTMXObjects._IDIOMORPH_VERSION, hyperscript_version=nothing,
                preload_version=nothing, sse_version=nothing, ws_version=nothing)))
            with_browser() do b
                @test open_page(b, "file://$page"; ready="window.htmx && window.Idiomorph")
                evaluate(b, raw"""
                    const room = document.getElementById('room'), old = room.querySelector('table');
                    const held = () => htmxoColumnsHeld.get(old);
                    const initial = held();
                    const layout = t => {
                        const cell = t.tBodies[0].rows[0].cells[1], range = document.createRange();
                        range.selectNodeContents(cell);
                        return [t.offsetWidth, Array.from(t.tHead.rows[0].cells, c => c.getBoundingClientRect().width),
                            new Set(Array.from(range.getClientRects(), r => r.top)).size];
                    };
                    const redraw = async id => {
                        // htmx finds the morph extension through the initiating element.
                        htmx.swap(room, document.getElementById(id).innerHTML,
                            {swapStyle: 'morph:innerHTML', settleDelay: 0}, {contextElement: room});
                        await Promise.resolve();
                        return layout(room.querySelector('table'));
                    };
                    """)
                before = evaluate(b, "layout(old)")
                fresh = evaluate(b, "layout(document.querySelector('#fresh table'))")
                @test before[1] == 640 < fresh[1]
                @test evaluate(b, "redraw('answer')") == fresh
                @test evaluate(b, "old === room.querySelector('table')")
                @test evaluate(b, "held() !== initial")
                # The same answer again restores the hold without measuring.
                @test evaluate(b, "const saved = held(); redraw('answer').then(() => saved === held())")
                @test evaluate(b, "redraw('initial')") == before
            end
        end
    end
end

@testitem "many tables share column measurements on load and on updates" tags=[:browser] begin
    using HTMXObjects, HTMXObjects.BrowserChecks
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        # Mix the ordinary, narrowing and interval passes. The nested table's
        # room depends on the outer table having finished narrowing first.
        rounds = 10
        tables = map(1:rounds) do i
            plain = render_table((Name=["Item $i"], Count=[i]); sticky=false, download=false)
            nested = render_table((A=["A"], B=["B"]); sticky=false, download=false)
            long = sortable_table(["Name", "Value"],
                [h.tr(h.td("identifier_"^8), h.td(nested))]; sticky=false)
            bounds = [interval_cell(9_800, 7_400, 12_800; digits=0, compact=false) for _ in 1:3]
            intervals = sortable_table(["A", "B", "C"], [h.tr(bounds...)]; sticky=false, sortable=false)
            h.div(plain, long, h.div(intervals; style="width:300px"); style="width:480px")
        end
        driver = h.script(Raw(raw"""
            const room = document.getElementById('room');
            const source = document.getElementById('source');
            function fill() {
                room.replaceChildren(source.content.cloneNode(true));
                return Array.from(room.querySelectorAll('table[data-htmxo-columns]'));
            }
            function widths() {
                return Array.from(room.querySelectorAll('table[data-htmxo-columns]'), t => [
                    t.dataset.htmxoColumns, t.style.width, t.getBoundingClientRect().width,
                    t.hasAttribute('data-htmxo-columns-tight'), window.htmxoColumnsHeld.get(t)?.room,
                    Array.from(t.querySelectorAll(':scope > colgroup > col'), c => c.style.width)
                ]);
            }
            fill();
            """))
        content = h.main(h.template(tables; id="source"), h.div(; id="room")(), driver)
        mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            page = joinpath(directory, "page.html")
            write(page, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing)))
            with_browser() do b
                devtools(b, "Performance.enable")
                function counts()
                    metrics = devtools(b, "Performance.getMetrics")["metrics"]
                    [only(m["value"] for m in metrics if m["name"] == name)
                        for name in ("LayoutCount", "RecalcStyleCount")]
                end
                # Navigation resets both counters. Leave room for the rest
                # of the shell, but never a pass per table.
                @test open_page(b, "file://$page")
                loaded = evaluate(b, "widths()")
                @test length(loaded) == 4rounds
                @test all(w -> w[1] == "held" && w[5] > 0 && !isempty(w[6]), loaded)
                @test any(w -> w[4], loaded)
                @test all(counts() .<= 20)

                # Positive control for both counters, and the same widths
                # measured one table at a time, outer tables first.
                before = counts()
                single = evaluate(b, "fill().forEach(t => htmxoColumnsMeasure(t, true)); widths()")
                @test all(counts() - before .> 3rounds)
                @test loaded == single
                for action in ("fill(); htmxoColumnsTrack(room)",
                               "fill().forEach(t => htmxoColumnsSizeSoon(t)); await Promise.resolve()",
                               "fill().forEach(t => htmxoColumnsQueue(t, true)); await new Promise(r => setTimeout(r, 0))")
                    before = counts()
                    @test evaluate(b, "(async () => { $action; return widths(); })()") == single
                    @test all(counts() - before .<= 12)
                end
            end
        end
    end
end

# ProjectPlans snag master-detail-ta-717528d3: eight ordinary columns and
# open notes overflowed by 54px because only interval tables shed padding,
# and long text could not become narrower than 16rem.
@testitem "crowded ordinary tables shed padding before narrowing long text" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        headers = ["Item"; ["N$j" for j in 1:6]; "Evidence"]
        function fixture(id; kw...)
            table = master_detail_table(headers, 1:3; id, key=i -> "$id-$i",
                master=i -> (h.td("Item000$i"), (h.td("12345678") for _ in 1:6)...,
                    h.td(h.a(h.code("https://example.org/" * "evidence"^7); href="#target"))),
                detail=i -> h.p("An open full-width note "^15), initially_open_detail=true,
                searchable=true, kw...)
            h.div(table; id="$id-frame", class="case")
        end
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async () => {
          const out = {}, pause = () => new Promise(r => setTimeout(r, 200));
          const table = id => document.getElementById(id).closest('table');
          const cells = t => Array.from(t.querySelectorAll(':scope > tbody > tr[id^="row-"] > td'));
          const widths = t => Array.from(t.querySelectorAll(':scope > colgroup > col')).map(c => c.style.width).join(' ');
          const lines = td => { const r = document.createRange(); r.selectNodeContents(td);
            return new Set(Array.from(r.getClientRects()).map(b => Math.round(b.top))).size; };
          const measure = id => {
            const t = table(id), all = cells(t), td = all[0], evidence = all[7];
            return {
              over: t.getBoundingClientRect().width - t.parentElement.clientWidth,
              pad: parseFloat(getComputedStyle(td).paddingInlineStart),
              tight: t.hasAttribute('data-htmxo-columns-tight'),
              evidence: evidence.getBoundingClientRect().width,
              spill: Math.max(0, ...all.map(c => c.scrollWidth - c.clientWidth)),
              codeSpill: Math.max(0, ...all.flatMap(c => Array.from(c.querySelectorAll('code')).map(code =>
                code.getBoundingClientRect().right - c.getBoundingClientRect().right))),
              brokenNumbers: all.filter(c => c.cellIndex > 0 && c.cellIndex < 7 && lines(c) !== 1).length,
              openNotes: t.querySelectorAll(':scope > tbody > tr[id^="detail-"]:not([hidden])').length
            };
          };
          try {
            await pause();
            for (const theme of ['light', 'dark']) {
              document.documentElement.dataset.theme = theme;
              await pause();
              out[theme] = Object.fromEntries(['normal', 'styled', 'compact', 'own', 'wide'].map(id => [id, measure(id)]));
            }
            // Search and detail controls keep the geometry already chosen.
            const t = table('normal'), before = widths(t);
            const search = document.querySelector('#normal-frame input[type="search"]');
            search.value = 'Item0002'; search.dispatchEvent(new Event('input', {bubbles:true}));
            await pause();
            out.filtered = Array.from(t.tBodies[0].rows).filter(r => r.id.startsWith('row-') && !r.hidden).length;
            out.searchStable = widths(t) === before;
            search.value = ''; search.dispatchEvent(new Event('input', {bubbles:true}));
            await pause();
            const toggle = t.querySelector('[data-htmxo-disclosure]');
            toggle.click(); await pause();
            out.closedNotes = measure('normal').openNotes;
            toggle.click(); await pause();
            out.reopenedNotes = measure('normal').openNotes;
            out.detailStable = widths(t) === before;
            // Tightening is reversible when measured with more room. Force
            // the measurement here: dump-dom's virtual clock can advance
            // the timers without delivering a ResizeObserver frame. The
            // live-browser item below covers automatic resizing.
            document.getElementById('normal-frame').style.width = '1800px';
            htmxoColumnsMeasure(t, true);
            await pause(); out.resizedWide = measure('normal');
            document.getElementById('normal-frame').style.width = '948px';
            htmxoColumnsMeasure(t, true);
            await pause(); out.resizedBack = measure('normal');
          } catch (error) { out.error = String(error); }
          const pre = document.createElement('pre'); pre.id = 'out';
          pre.textContent = JSON.stringify(out); document.body.appendChild(pre);
        }, {once:true});
        """))
        content = h.main(fixture("normal"), fixture("styled"), fixture("compact"; density=:compact),
            fixture("own"; style="width:1600px"), fixture("wide"), driver)
        dom = mktempdir() do dir
            copy_vendorfiles(joinpath(dir, "vendor"); packages=(:pico,))
            page = htmx(content; assets="vendor", pico_version=HTMXObjects._PICO_VERSION,
                htmx_version=nothing, hyperscript_version=nothing, preload_version=nothing)
            # Geometry/font only: the styled case keeps ordinary author-owned
            # padding, making the long-text fallback necessary even after the
            # runtime has tried tightening. No column width is prescribed.
            css = "<style>.case{width:948px}.case table{font:16px monospace}" *
                  "#wide-frame{width:1800px}#styled-frame :is(td,th){padding-inline:16px}</style>"
            path = joinpath(dir, "page.html")
            write(path, replace(repr("text/html", page), "</head>" => css * "</head>"))
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1920,1080 --virtual-time-budget=8000 --dump-dom --user-data-dir=$(joinpath(dir, "profile")) file://$path`)
        end
        m = match(r"<pre id=\"out\">([^<]*)</pre>", dom)
        @test !isnothing(m)
        out = HTMXObjects.JSON.parse(replace(m[1], "&quot;" => "\"", "&amp;" => "&"))
        @test !haskey(out, "error")
        for theme in ("light", "dark")
            v = out[theme]
            for id in ("normal", "styled", "compact", "wide")
                @test v[id]["over"] <= 1
                @test v[id]["spill"] <= 1 && v[id]["codeSpill"] <= 1
                @test v[id]["brokenNumbers"] == 0 && v[id]["openNotes"] == 3
            end
            @test v["normal"]["pad"] == 8 && v["normal"]["tight"]
            @test v["styled"]["pad"] == 16 && v["styled"]["evidence"] < 256
            @test v["compact"]["pad"] == 8 && !v["compact"]["tight"]
            @test v["own"]["pad"] == 16 && !v["own"]["tight"] && v["own"]["over"] > 100
            @test v["wide"]["pad"] == 16 && !v["wide"]["tight"]
        end
        @test out["filtered"] == 1 && out["searchStable"] && out["detailStable"]
        @test out["closedNotes"] == 2 && out["reopenedNotes"] == 3
        @test out["resizedWide"]["pad"] == 16 && !out["resizedWide"]["tight"]
        @test out["resizedBack"]["pad"] == 8 && out["resizedBack"]["tight"]
        @test out["resizedBack"]["over"] <= 1
    end
end

# Snag zaehlstellenbaye-ad399819: ZaehlstellenBayes' nine-column station table
# in a 487 px pane (its overview at a 980 px window) is too wide for its room
# even with every column at its narrowest. One name ("Schweigbach/Halbergmoos")
# is wider than 40% of the room, which makes Name a long column. From 0.1.221
# that column then fell to what it needs with words broken anywhere, its
# header's width: every name broke inside its words while the table still
# scrolled. A long column goes below its preferred width only when that lets
# the table fit; the fitting case is the "styled" table of the item above.
@testitem "a table too wide either way keeps its long column at its preferred width" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        names = ["Weiden i.d. Opf.", "Fladungen", "Schneizlreuth-Baumgarten", "Waltenhofen-Herzmanns",
                 "Untermeitingen-Lagerle.", "Schweigbach/Halbergmoos", "Unterwössen-Oberwössen", "Eggenfelden (n)"]
        rows = [(; nr=string(9100 + i), name, road="B $(10 + i)", basis=isodd(i) ? "BASt" : "BASt, nur Rohdaten",
                  values=("1$i.804", "1.0$(i)9", "0,9$i", "0,5$i", "1,0$i")) for (i, name) in enumerate(names)]
        headers = ["Nr.", "Name", "Straße", ColumnSpec("Daten"; help="Datenbasis"),
            (ColumnSpec(l; help="Wert laut Anlage 5") for l in ("DTV 2024", "DTV SV", "fer", "bSo", "bFr"))...]
        table = master_detail_table(headers, rows; key=r -> "dz-" * r.nr,
            master=r -> (h.td(r.nr), h.td(r.name), h.td(r.road), h.td(r.basis), (h.td(v) for v in r.values)...),
            detail=r -> h.p(r.name), searchable=true, id="dz")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async () => {
          const out = {};
          try {
            await new Promise(r => setTimeout(r, 300));
            const t = document.getElementById('dz').closest('table');
            const room = t.parentElement.clientWidth;
            const rem = parseFloat(getComputedStyle(document.documentElement).fontSize);
            const lines = td => { const r = document.createRange(); r.selectNodeContents(td);
              return new Set(Array.from(r.getClientRects()).map(b => Math.round(b.top))).size; };
            out.room = room;
            out.bound = Math.min(16 * rem, 0.4 * room);
            out.over = t.getBoundingClientRect().width - room;
            out.held = t.dataset.htmxoColumns;
            out.widths = Array.from(t.querySelectorAll(':scope > colgroup > col')).map(c => parseFloat(c.style.width));
            out.lines = Object.fromEntries(Array.from(t.querySelectorAll(':scope > tbody > tr[id^="row-"] > td:nth-child(2)'))
              .map(td => [td.textContent.trim(), lines(td)]));
          } catch (error) { out.error = String(error); }
          const pre = document.createElement('pre'); pre.id = 'out';
          pre.textContent = JSON.stringify(out); document.body.appendChild(pre);
        }, {once:true});
        """))
        dom = mktempdir() do dir
            copy_vendorfiles(joinpath(dir, "vendor"); packages=(:pico,))
            page = htmx(h.main(h.div(table; class="pane"), driver); assets="vendor", pico_version=HTMXObjects._PICO_VERSION,
                htmx_version=nothing, hyperscript_version=nothing, preload_version=nothing)
            # Monospace keeps the word widths the same on every host: the
            # over-long name is 23 characters, 221 px, beside a 195 px bound.
            css = "<style>.pane{width:487px}.pane table{font:16px monospace}</style>"
            path = joinpath(dir, "page.html")
            write(path, replace(repr("text/html", page), "</head>" => css * "</head>"))
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=980,2400 --virtual-time-budget=8000 --dump-dom --user-data-dir=$(joinpath(dir, "profile")) file://$path`)
        end
        m = match(r"<pre id=\"out\">([^<]*)</pre>", dom)
        @test !isnothing(m)
        out = HTMXObjects.JSON.parse(replace(m[1], "&quot;" => "\"", "&amp;" => "&"))
        @info "A table too wide either way" out
        @test !haskey(out, "error")
        @test out["held"] == "held" && length(out["widths"]) == 9
        # Too wide either way: it scrolls in its own box, Name at its bound.
        @test out["over"] > 1
        @test out["widths"][2] >= out["bound"] - 0.5
        # Names break between their words, not inside them.
        @test out["lines"]["Fladungen"] == 1
        @test out["lines"]["Weiden i.d. Opf."] == 1
        @test out["lines"]["Schneizlreuth-Baumgarten"] <= 2
        # Positive control: Name is a long column, so the narrowing ran and
        # only the name wider than the bound breaks inside its word.
        @test out["lines"]["Schweigbach/Halbergmoos"] == 2
        @test out["widths"][2] < 221
    end
end

# Snag table-fits-its-p-570f5f7f: SQKM's explorer table (five columns, German
# district names, grouped by Land) in a 498 px pane fitted only because its
# name column gave up everything: "Hochsauerlandkreis" broke into four lines.
# Below its preferred width (40% of the room here) a long column now keeps its
# ordinary words and numbers whole and at least half that width; a table that
# does not fit so keeps the preferred width and scrolls. A long identifier or
# path still breaks to make the table fit (0.1.221). The panes are 0.4 px
# narrower than `clientWidth` says, which broke a number that fills its column
# ("10.88|4"): the columns were shares of the rounded width.
@testitem "a long column narrowed to fit keeps ordinary words and numbers whole" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        # Beside the first column, four numbers that fill their columns.
        plain(id, cells) = h.div(sortable_table(["Name", "N1", "N2", "N3", "N4"],
            [h.tr(h.td(c), (h.td("1.234,5$j") for j in 1:4)...) for c in cells]; id); id="$id-pane", class="pane")
        url = "https://example.org/" * "evidence"^4
        hidden = h.span("Hochsauerlandkreis"; style="position:absolute;width:1px;height:1px;overflow:hidden;white-space:nowrap")
        districts = [("Nordrhein-Westfalen", "Gelsenkirchen, kreisfreie Stadt", 10749), ("Nordrhein-Westfalen", "Hochsauerlandkreis", 135),
            ("Mecklenburg-Vorpommern", "Nordwestmecklenburg, Landkreis", 78), ("Mecklenburg-Vorpommern", "Rostock, kreisfreie Stadt", 92)]
        german(n) = replace(string(n), r"(?<=\d)(?=(\d{3})+$)" => ".")
        explorer = master_detail_table(Any["Kreis / Stadt", "Integrativ", ColumnSpec("Kitas"; help="Einrichtungen"),
                "Kinder in Betreuung", "Landesregister"], districts; key=r -> first(split(r[2], r"\W")), id="explorer",
            master=r -> (h.td(r[2]), h.td("82,9 %"), h.td(german(r[3])), h.td(german(60r[3])), h.td(german(r[3] + 3))),
            detail=r -> h.p(r[2]), detail_toggle=:label, searchable=true, texts=HTMXObjects.table_texts(:de),
            groupings=Pair{String,Any}["Land" => first], group_by="Land",
            group_summary=["Kitas" => HTMXObjects.ColumnSummary(:sum, r -> r[3])])
        # A branch's label button, which keeps room for the ⓘ after it on each line.
        branch = (; key="kreis", label="Kreis Steinfurt", children=[(; key="url", label=url, children=())])
        beside = master_detail_table(["Name", "N1", "N2", "N3", "N4"], [branch]; key=r -> r.key, children=r -> r.children,
            master=r -> (h.td(r.label), (h.td("1.234,5$j") for j in 1:4)...), detail=r -> h.p("d"), initially_open=true)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async () => {
          const out = {}, pause = () => new Promise(r => setTimeout(r, 300));
          try {
            await pause();
            const lines = node => { const r = document.createRange(); r.selectNodeContents(node);
              return new Set(Array.from(r.getClientRects()).filter(b => b.width > 1).map(b => Math.round(b.bottom))).size; };
            // The lines each word of a cell takes: 2 or more, it is broken.
            const words = cell => {
              const found = [], texts = document.createTreeWalker(cell, NodeFilter.SHOW_TEXT), r = document.createRange();
              while (texts.nextNode()) for (const m of texts.currentNode.data.matchAll(/[^\s-]+-?/g)) {
                r.setStart(texts.currentNode, m.index); r.setEnd(texts.currentNode, m.index + m[0].length);
                found.push([m[0], new Set(Array.from(r.getClientRects()).map(b => Math.round(b.bottom))).size]);
              }
              return found;
            };
            document.querySelectorAll('#explorer tr[data-htmxo-group] [data-htmxo-tree-label]').forEach(b => b.click());
            await pause();
            const table = id => document.querySelector('#' + id + '-pane table');
            const measure = id => {
              const t = table(id), room = t.parentElement;
              const rows = Array.from(t.tBodies[0].rows).filter(r => !r.hidden && !r.id.startsWith('detail-'));
              return {
                held: t.dataset.htmxoColumns, rows: rows.length,
                pane: document.getElementById(id + '-pane').getBoundingClientRect().width, client: room.clientWidth,
                over: t.getBoundingClientRect().width - room.getBoundingClientRect().width,
                scrolls: room.dataset.htmxoWidth === 'wide',
                name: t.tHead.rows[0].cells[0].getBoundingClientRect().width,
                broken: rows.flatMap(r => words(r.cells[0])).filter(w => w[1] > 1).map(w => w[0]),
                numbers: rows.flatMap(r => Array.from(r.cells).slice(1)).filter(c => lines(c) > 1).map(c => c.textContent.trim()),
              };
            };
            for (const id of ['explorer', 'fits', 'scrolls', 'paths', 'aside', 'beside']) out[id] = measure(id);
            const after = table('beside').querySelector('[data-htmxo-tree-label]').closest('td, th');
            out.beside.past = after.querySelector(':scope > button').getBoundingClientRect().right -
                (after.getBoundingClientRect().right - parseFloat(getComputedStyle(after).paddingRight));
            // Positive controls. Shares of the pane rounded up break the numbers.
            const t = table('fits'), held = window.htmxoColumnsHeld.get(t), cols = t.querySelectorAll(':scope > colgroup > col');
            held.widths.forEach((w, i) => { cols[i].style.width = 100 * (i ? w : w + 0.5) / held.room + '%'; });
            out.rounded = measure('fits').numbers;
            // The width the explorer's name column had breaks its words.
            const e = table('explorer'), was = window.htmxoColumnsHeld.get(e).widths;
            const rest = was.slice(1).reduce((a, b) => a + b, 0);
            e.querySelector(':scope > colgroup > col').style.width = 570 - rest + 'px'; e.style.width = '570px';
            out.squeezed = measure('explorer').broken;
          } catch (error) { out.error = String(error) + error.stack; }
          const pre = document.createElement('pre'); pre.id = 'out';
          pre.textContent = JSON.stringify(out); document.body.appendChild(pre);
        }, {once:true});
        """))
        content = h.main(h.div(explorer; id="explorer-pane", class="pane"),
            plain("fits", ["Essen, Stadt", "Steinfurt, Kreis", url]),
            plain("scrolls", ["Essen, Stadt", "Hochsauerlandkreis", url]),
            plain("paths", ["src/a.jl", "test/fixtures.jl", "src/" * "table_columns"^2 * ".jl"]),
            plain("aside", [("Essen, Stadt", hidden), "Steinfurt, Kreis", url]),
            h.div(beside; id="beside-pane", class="pane"), driver)
        dom = mktempdir() do dir
            copy_vendorfiles(joinpath(dir, "vendor"); packages=(:pico,))
            page = htmx(content; assets="vendor", pico_version=HTMXObjects._PICO_VERSION,
                htmx_version=nothing, hyperscript_version=nothing, preload_version=nothing)
            # Monospace keeps the word widths the same on every host.
            css = "<style>.pane{width:497.6px}#explorer-pane{width:569.6px}#beside-pane{width:511.6px}.pane table{font:16px monospace}</style>"
            path = joinpath(dir, "page.html")
            write(path, replace(repr("text/html", page), "</head>" => css * "</head>"))
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=980,2400 --virtual-time-budget=8000 --dump-dom --user-data-dir=$(joinpath(dir, "profile")) file://$path`)
        end
        m = match(r"<pre id=\"out\">([^<]*)</pre>", dom)
        @test !isnothing(m)
        out = HTMXObjects.JSON.parse(replace(m[1], "&quot;" => "\"", "&amp;" => "&", "&gt;" => ">", "&lt;" => "<"))
        @info "Ordinary words in a long column narrowed to fit" out
        @test !haskey(out, "error")
        for id in ("explorer", "fits", "scrolls", "paths", "aside", "beside")
            @test out[id]["held"] == "held"
            @test out[id]["client"] > out[id]["pane"]    # rounded up
            @test isempty(out[id]["numbers"])
        end
        # Words that fit the preferred width would break: it is kept and the
        # table scrolls. Only a word longer than it breaks.
        @test out["explorer"]["rows"] == 6
        @test out["explorer"]["scrolls"] && out["explorer"]["name"] > 0.4 * 569
        @test out["explorer"]["broken"] == ["Nordwestmecklenburg,"]
        @test out["scrolls"]["scrolls"] && out["scrolls"]["name"] > 0.4 * 497
        @test out["scrolls"]["broken"] == [url]
        # The words fit a narrower column: the table fits, the URL breaks.
        for id in ("fits", "aside")
            @test !out[id]["scrolls"] && out[id]["over"] <= 0.5
            @test 0.2 * 497 < out[id]["name"] < 0.4 * 497
            @test out[id]["broken"] == [url]
        end
        # So does a label button's word, with the control after it in its cell.
        @test !out["beside"]["scrolls"] && 0.2 * 512 < out["beside"]["name"] < 0.4 * 512
        @test out["beside"]["broken"] == [url] && out["beside"]["past"] <= 0.05
        # Paths the preferred width would keep whole break, so the table fits.
        @test !out["paths"]["scrolls"] && out["paths"]["over"] <= 0.5
        @test "test/fixtures.jl" in out["paths"]["broken"] && !("src/a.jl" in out["paths"]["broken"])
        @test !isempty(out["rounded"])
        @test "Hochsauerlandkreis" in out["squeezed"] && "Gelsenkirchen," in out["squeezed"]
    end
end

# Snag master-detail-ta-244b9573: a table's columns jumped to new widths when
# a row's detail opened, a lazy detail loaded, a group or branch expanded,
# lazy group rows arrived or a search hid rows. Each scenario runs twice: on
# the table as rendered, and on a control copy without the column hold
# (`data-htmxo-columns` renamed) whose detail content sizes the columns again,
# as before the fix. The control must move, so the content is wide enough to
# move the columns at all.
@testitem "a table's columns keep their widths while its rows open, load and filter" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        long = "Rechnung Nr. 2026-0003 über Wartungsarbeiten an der Heizungsanlage im Erdgeschoss " *
            join(fill("Leistungsbeschreibung", 3), " ")
        items = [(; id="t$i", date="2026-10-$(10 + i)",
                  party=isodd(i) ? "Stadtwerke Musterstadt GmbH" : "Kanzlei Beispiel",
                  desc=i == 3 ? long : "Rechnung $i", amount=string(100 * i),
                  status=i == 5 ? "Wartet auf Freigabe durch die Buchhaltung" : "offen")
                 for i in 1:8]
        headers = ["Datum", "Gegenpartei", "Beschreibung", "Betrag", "Status"]
        cells(t) = (h.td(t.date), h.td(t.party), h.td(t.desc), h.td(t.amount), h.td(t.status))
        detail(t) = h.div(
            h.p(repeat("Ein langer Absatz im Detail, der die Spalten nicht verschieben darf. ", 6)),
            h.pre("DE89370400440532013000-Verwendungszweck-Rechnung-2026-0001-Wartungsarbeiten-Heizung"),
            h.form(h.label("Notiz", h.input(type="text", name="note", style="width: 40rem"))))
        groupings = ["Keine" => nothing, "Gegenpartei" => t -> t.party]
        branches = [(; id="b1", date="", party="Ordner A", desc="", amount="", status="", children=items[1:4]),
                    (; id="b2", date="", party="Ordner B", desc="", amount="", status="", children=items[5:8])]
        lazygroups(p; kw...) = master_detail_table(headers, items; key=t -> p * "lg-" * t.id, master=cells,
            detail, groupings, group_by=["Gegenpartei"], id=p * "lazygroups", group_by_url="/regroup",
            group_rows_url=(k, ms) -> "/rows/" * p * "?key=" * HTTP.escapeuri(k), kw...)
        tables(p) = (
            master_detail_table(headers, items; key=t -> p * "flat-" * t.id, master=cells, detail, id=p * "flat"),
            master_detail_table(headers, items; key=t -> p * "lazy-" * t.id, master=cells,
                detail_url=t -> "/detail/" * t.id, id=p * "lazy"),
            master_detail_table(headers, items; key=t -> p * "grp-" * t.id, master=cells, detail,
                groupings, group_by="Gegenpartei", id=p * "grouped"),
            lazygroups(p),
            master_detail_table(headers, branches; key=t -> p * "tree-" * t.id, master=cells,
                children=t -> hasproperty(t, :children) ? t.children : (),
                detail=t -> hasproperty(t, :children) ? nothing : detail(t), id=p * "tree"),
            master_detail_table(headers, items; key=t -> p * "s-" * t.id, master=cells, detail,
                searchable=true, id=p * "search"))
        unheld(x) = replace(repr("text/html", x), "data-htmxo-columns" => "data-control-columns")
        # Wider than its room for text kept on one line, which no column
        # narrows below (an over-long word alone no longer makes a table wider
        # than its room: snag table-wider-than-be5313e7).
        wide = [(; t..., desc=t.id == "t3" ? repeat("Verwendungszweck ", 12) : t.desc) for t in items]
        widecells(t) = (h.td(t.date), h.td(t.party),
            t.id == "t3" ? h.td(h.span(t.desc; style="white-space: nowrap")) : h.td(t.desc), h.td(t.amount), h.td(t.status))
        zoomable(p) = (
            master_detail_table(headers, items; key=t -> p * "zf-" * t.id, master=cells, detail, id=p * "zfill"),
            master_detail_table(headers, wide; key=t -> p * "zw-" * t.id, master=widecells, detail, id=p * "zwide"))
        tile(p, scale) = h.div(; id=p * "tile", style="transform: scale($scale); transform-origin: 0 0")(zoomable(p)...)
        driver = h.script(Raw(raw"""
        const pause = ms => new Promise(r => setTimeout(r, ms));
        // A lazy load lands, or the step reports that it never did.
        const until = async (ready, what) => {
          for (let t = 0; !ready(); t += 50) {
            if (t > 10000) throw new Error(what + ' did not happen within 10 s');
            await pause(50);
          }
          await pause(300);
        };
        const report = body => fetch('/complete', {method: 'POST', body});
        window.addEventListener('error', e => report('error ' + e.message));
        // Each column's left edge and width, from its header cell.
        const columns = id => Array.from(document.getElementById(id).closest('table').tHead.rows[0].cells)
          .map(c => { const r = c.getBoundingClientRect(); return [r.left, r.width]; });
        const moved = (a, b) => Math.max(...a.map((x, i) => Math.max(Math.abs(x[0] - b[i][0]), Math.abs(x[1] - b[i][1]))));
        const shown = tb => Array.from(tb.querySelectorAll(':scope > tr[id^="row-"]:not([hidden])'));
        const branch = tb => shown(tb)[0].querySelector('[data-htmxo-tree-toggle]');
        // Each action, and what shows that it is done.
        const actions = {
          flat: tb => { shown(tb)[2].click(); return pause(300); },
          lazy: tb => { const row = shown(tb)[2]; row.click();
            return until(() => document.getElementById(row.id.replace('row-', 'detail-slot-')).querySelector('pre'), 'the lazy detail'); },
          grouped: tb => { branch(tb).click(); return pause(300); },
          lazygroups: tb => { const row = shown(tb)[0]; branch(tb).click();
            return until(() => !('htmxoLazyRows' in row.dataset), 'the lazy group rows'); },
          tree: tb => { branch(tb).click(); return pause(300); },
          search: tb => { htmxoTableSearch(tb, 'Kanzlei'); return pause(300); },
        };
        // The width a table holds and the widths of its columns, the same at
        // any zoom; 1e9 where a unit differs (shares against pixels).
        const holding = id => { const t = document.getElementById(id).closest('table');
          return [t.style.width, ...Array.from(t.querySelectorAll(':scope > colgroup > col')).map(c => c.style.width)]; };
        const apart = (a, b) => a.length !== b.length || a.length < 2 ? 1e9 : Math.max(...a.map((x, i) =>
          x.replace(/[-\d.]/g, '') === b[i].replace(/[-\d.]/g, '') ? Math.abs(parseFloat(x) - parseFloat(b[i])) : 1e9));
        window.addEventListener('load', async () => {
          await pause(300);
          const out = {}, atLoad = columns('grouped');
          out.fills = holding('zfill')[0] === '100%' ? 0 : 1;
          out.overflows = holding('zwide')[0].endsWith('px') ? 0 : 1;
          for (const p of ['half-', 'tiny-']) for (const t of ['zfill', 'zwide']) out[p + t] = apart(holding(t), holding(p + t));
          // Sized again at another zoom (as a regroup sizes it), the same widths.
          const tile = document.getElementById('half-tile');
          tile.style.transform = 'scale(0.8)';
          tile.querySelectorAll('table[data-htmxo-columns]').forEach(t => htmxoColumnsMeasure(t, true));
          for (const t of ['zfill', 'zwide']) out['rezoomed-' + t] = apart(holding(t), holding('half-' + t));
          for (const prefix of ['', 'c-']) for (const [name, act] of Object.entries(actions)) {
            const id = prefix + name;
            try {
              const before = columns(id);
              await act(document.getElementById(id));
              out[id] = moved(before, columns(id));
            } catch (e) { return report('error ' + id + ': ' + e.message); }
          }
          // The held widths are those of every row shown: the control with
          // all its groups open.
          const control = document.getElementById('c-grouped');
          shown(control).map(r => r.querySelector('[data-htmxo-tree-toggle][aria-expanded="false"]'))
            .forEach(b => b && b.click());
          await pause(300);
          out.fit = moved(atLoad, columns('c-grouped'));
          // A morph to the server's markup drops the colgroup and the marks
          // (the search table, whose hidden rows sized it); the next swap
          // puts the held widths back.
          const searched = document.getElementById('search').closest('table'), held = columns('search');
          searched.querySelector(':scope > colgroup[data-htmxo-columns]').remove();
          searched.removeAttribute('style');
          searched.dataset.htmxoColumns = '';
          out.stripped = moved(held, columns('search'));
          const ping = document.getElementById('ping');
          htmx.trigger(ping, 'ping');
          await until(() => ping.textContent === 'pong', 'the swap');
          out.morph = moved(held, columns('search'));
          // A scrollbar's worth of room keeps the widths; a resize sizes them again.
          const widths = id => Array.from(document.getElementById(id).closest('table')
            .querySelectorAll(':scope > colgroup > col')).map(c => c.style.width).join(' ');
          const main = document.querySelector('main'), first = widths('flat');
          main.style.paddingRight = '30px';
          await pause(500);
          out.narrowed = widths('flat') === first ? 0 : 1;
          main.style.paddingRight = '500px';
          await pause(500);
          out.resized = widths('flat') === first ? 0 : 1;
          report(Object.entries(out).map(([k, v]) => k + ' ' + v).join('\n'));
        });
        """))
        vendor = Dict(HTMXObjects._vendor_files(:htmx)..., HTMXObjects._vendor_files(:pico)...)
        # The controls also let their detail content size the columns, as
        # before the fix.
        control = h.div(; class="control")(h.style(Raw(".control tr[id^=\"detail-\"] > td > * { contain: none; }")),
            Raw(join(unheld.(tables("c-")))))
        # Any swap on the page puts a dropped hold back.
        ping = h.div(; id="ping", hx_get="/ping", hx_trigger="ping", hx_swap="innerHTML")
        content = h.main(; class="container-fluid")(tables("")..., control, zoomable("")...,
            tile("half-", 0.5), tile("tiny-", 0.37), ping, driver)
        page = repr("text/html", htmx(content; assets="/vendor", pico_version=HTMXObjects._PICO_VERSION,
            sse_version=nothing, ws_version=nothing, hyperscript_version=nothing, preload_version=nothing,
            katex_version=nothing))
        html(s) = HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], s)
        result = Channel{String}(1)
        served = String[]
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            path = uri.path
            push!(served, req.target)
            path == "/" && return html(page)
            if startswith(path, "/vendor/") && haskey(vendor, path[9:end])
                type = endswith(path, ".css") ? "text/css" : "application/javascript"
                return HTTP.Response(200, ["Content-Type" => type], read(vendor[path[9:end]]))
            end
            startswith(path, "/detail/") &&
                return html(repr("text/html", detail(items[findfirst(t -> "/detail/" * t.id == path, items)])))
            if startswith(path, "/rows/")
                p = path[7:end]
                rows = lazygroups(p; group_rows=HTTP.queryparams(uri)["key"])
                return html(isempty(p) ? repr("text/html", rows) : unheld(rows))
            end
            path == "/ping" && return html("pong")
            path == "/complete" && (isready(result) || put!(result, String(req.body)); return HTTP.Response(204))
            HTTP.Response(404)
        end
        moved = try
            mktempdir() do profile
                log = joinpath(profile, "browser.log")
                browser = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1000 --enable-logging=stderr --v=0 --user-data-dir=$profile http://127.0.0.1:$port/`;
                    stdout=devnull, stderr=log); wait=false)
                try
                    timedwait(() -> isready(result) || process_exited(browser), 60; pollint=0.1)
                    isready(result) || error("the page reported nothing; requests: " * join(served, ", ") *
                        "\nbrowser log:\n" * read(log, String))
                    body = take!(result)
                    startswith(body, "error ") && error("the page failed: " * body[7:end] *
                        "\nrequests: " * join(served, ", "))
                    Dict(first(kv) => parse(Float64, last(kv)) for kv in split.(split(body, '\n')))
                finally
                    process_exited(browser) || kill(browser)
                    wait(browser)
                end
            end
        finally
            close(server)
        end
        @info "Column movement (px) per scenario" moved
        for name in ("flat", "lazy", "grouped", "lazygroups", "tree", "search")
            @test moved[name] <= 0.5
            @test moved["c-" * name] > 2
        end
        # The leaves of collapsed groups took part in sizing the columns.
        @test moved["fit"] <= 1
        # A morph's dropped hold moves the columns until the swap restores it.
        @test moved["stripped"] > 2
        @test moved["morph"] <= 0.5
        @test moved["narrowed"] == 0
        @test moved["resized"] == 1
        # A zoomed tile holds the widths the unzoomed table holds, up to the
        # last digit Chrome writes in a style length (six significant digits:
        # 0.01 px past 1000 px).
        @test moved["fills"] == 0
        @test moved["overflows"] == 0
        for p in ("half-", "tiny-", "rezoomed-"), t in ("zfill", "zwide")
            @test moved[p * t] <= 0.011
        end
    end
end

# Snag table-wider-than-be5313e7 (Dogfood): one word longer than a column can
# be (a 79-character symbol name, also in a `code` span, which Pico draws as an
# inline block, in a title or alone in a cell) held its column at that word's
# width, so the table was held
# wider than its room and became the window-tall scroll box with its last
# header cut off; and a status's glyph wrapped away from its label. On the base
# runtime `token`, `code` and `status` fail. Controls that must not change: a
# table wide for its number of columns keeps every number whole in pixels, and
# text kept on one line keeps its width.
@testitem "an over-long word breaks inside its column instead of widening the table" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        symbol = "_RNvCsbpInmopFggX_7___rustc19___rust_alloc_zeroed(__rustc::__rust_alloc_zeroed)"
        rows = [(; id="r$i", title=i == 2 ? "Regression: No augmented forward pass found for " * symbol :
                     "Issue $i: a gradient of a closure over a mutable struct is zero in reverse mode",
                  report="Enzyme.jl#23$i open · @contributor-$i",
                  fix="repair record · test/reverse_over_forward_collect.jl",
                  a=SemanticStatus(:pending; label="Unknown"), b=SemanticStatus(:available; label="Claimed fixed"))
                for i in 1:6]
        headers = ["Problem", "Upstream report", "Fix", "Upstream", "Fork"]
        rest(r) = (h.td(r.report), h.td(r.fix), h.td(r.a), h.td(r.b))
        md(id, master, items=rows; kw...) = master_detail_table(headers, items; key=r -> id * "-" * r.id, master,
            detail=r -> h.p(r.title), density=:compact, class="", id, kw...)
        token = md("token", r -> (h.td(r.title), rest(r)...))
        # As in a title written with backticks, and alone in a later column.
        code = md("code", r -> (h.td(r.id == "r2" ? ("Regression: No augmented forward pass found for ", h.code(symbol)) : r.title),
            h.td(r.report), h.td(r.id == "r4" ? h.code(symbol) : r.fix), h.td(r.a), h.td(r.b)))
        # A leading inline block must leave room for the flat row's disclosure.
        # Exercise plain and linked code, short labels, and row-header cells.
        leading_master(r) = (h.td(r.id == "r4" ? h.a(h.code("x"^80); href="#target") :
            h.code(r.id == "r2" ? "x"^80 : r.id)), rest(r)...)
        leading = md("leading", leading_master)
        leading_header = md("leadingheader", leading_master; row_header=true)
        # The same word in a column already wide enough for it: nothing narrows.
        roomy = md("roomy", r -> (h.td(r.title), h.td(r.id), h.td("–"), h.td(r.a), h.td(r.b)))
        nowrap = md("nowrap", r -> (h.td(r.title), h.td(h.span(r.fix * " · " * r.report; style="white-space: nowrap")),
            h.td(r.report), h.td(r.a), h.td(r.b)))
        nums = [(; id="n$i", v=[round(1000 * i * j / 7; digits=3) for j in 1:24]) for i in 1:4]
        numbers = master_detail_table(["Row"; ["Value $j" for j in 1:24]], nums; key=r -> "numbers-" * r.id,
            master=r -> (h.td(r.id), (h.td(string(x)) for x in r.v)...), detail=r -> h.p(r.id), id="numbers")
        driver = h.script(Raw(raw"""
        const pause = ms => new Promise(r => setTimeout(r, ms));
        const report = body => fetch('/complete', {method: 'POST', body});
        window.addEventListener('error', e => report('error ' + e.message));
        const table = id => document.getElementById(id).closest('table');
        const cells = id => Array.from(table(id).querySelectorAll(':scope > tbody > tr[id^="row-"] > :is(td, th)'));
        // How far the table reaches past its room, a cell's content past the
        // cell, and an inline block (`code`) past its cell (<= 0: inside).
        const over = id => { const t = table(id); return t.getBoundingClientRect().width - t.parentElement.clientWidth; };
        const spill = id => Math.max(0, ...cells(id).map(td => td.scrollWidth - td.clientWidth));
        const poke = id => Math.max(0, ...cells(id).flatMap(td => Array.from(td.querySelectorAll('code')).map(c =>
          c.getBoundingClientRect().right - td.getBoundingClientRect().right)));
        // Lines a cell's text takes: a number broken over two lines takes two.
        const lines = td => { const r = document.createRange(); r.selectNodeContents(td);
          return new Set(Array.from(r.getClientRects()).map(x => Math.round(x.top))).size; };
        const widths = id => Array.from(table(id).querySelectorAll(':scope > colgroup > col')).map(c => c.style.width);
        window.addEventListener('load', async () => {
          await pause(500);
          const out = {};
          for (const id of ['token', 'code', 'leading', 'leadingheader', 'roomy', 'nowrap']) {
            out[id + '-over'] = over(id);
            out[id + '-spill'] = spill(id);
            out[id + '-poke'] = poke(id);
            out[id + '-fills'] = table(id).style.width === '100%' ? 1 : 0;
            out[id + '-wide'] = table(id).parentElement.dataset.htmxoWidth === 'wide' ? 1 : 0;
          }
          // The disclosure remains beside the code's first line, including
          // short code that needs no wrapping. Compare actual text geometry.
          for (const id of ['leading', 'leadingheader']) {
            out[id + '-split'] = cells(id).filter(td => td.cellIndex === 0).filter(td => {
              const code = td.querySelector('code'), button = td.querySelector('[data-htmxo-disclosure]');
              const r = document.createRange(); r.setStart(code.firstChild, 0); r.setEnd(code.firstChild, 1);
              const c = r.getBoundingClientRect(), b = button.getBoundingClientRect();
              return !(b.top < c.bottom - 2 && c.top < b.bottom - 2);
            }).length;
          }
          // The column kept on one line holds its text's width.
          const kept = document.querySelector('#row-nowrap-r1 > td:nth-child(2)');
          out['nowrap-kept'] = kept.scrollWidth - kept.clientWidth;
          // A table wide for its number of columns: pixels, numbers whole.
          out['numbers-px'] = table('numbers').style.width.endsWith('px') ? 1 : 0;
          out['numbers-broken'] = cells('numbers').filter(td => td.cellIndex > 0 && lines(td) > 1).length;
          // Every status keeps its glyph on its label's first line.
          let split = 0, seen = 0;
          document.querySelectorAll('.htmxo-semantic-status > strong').forEach(s => {
            const r = document.createRange(), n = s.firstChild;
            r.setStart(n, 0); r.setEnd(n, 1); const g = r.getBoundingClientRect().top;
            r.setStart(n, 2); r.setEnd(n, 3); const l = r.getBoundingClientRect().top;
            seen++; if (Math.abs(g - l) > 2) split++;
          });
          out['status-seen'] = seen; out['status-split'] = split;
          // Sized again (a regroup, fonts loading), the same widths.
          const before = widths('token').join(' ');
          htmxoColumnsMeasure(table('token'), true);
          out['token-again'] = widths('token').join(' ') === before ? 1 : 0;
          // Positive control: Pico's original inline-block box still spills
          // past the same held cell, so this fixture reaches the defect.
          table('leading').querySelectorAll('[data-htmxo-row-label] code').forEach(c => c.style.display = 'inline-block');
          out['control-leading-poke'] = poke('leading');
          report(Object.entries(out).map(([k, v]) => k + ' ' + v).join('\n'));
        });
        """))
        # A room the reported table's columns do not fit, the word aside.
        style = h.style(Raw("main { width: 1000px; margin: 0 auto; }"))
        content = h.main(style, token, code, leading, leading_header, roomy, nowrap, numbers, driver)
        vendor = Dict(HTMXObjects._vendor_files(:htmx)..., HTMXObjects._vendor_files(:pico)...)
        page = repr("text/html", htmx(content; assets="/vendor", pico_version=HTMXObjects._PICO_VERSION,
            sse_version=nothing, ws_version=nothing, hyperscript_version=nothing, preload_version=nothing,
            katex_version=nothing))
        result = Channel{String}(1)
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" && return HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page)
            if startswith(path, "/vendor/") && haskey(vendor, path[9:end])
                type = endswith(path, ".css") ? "text/css" : "application/javascript"
                return HTTP.Response(200, ["Content-Type" => type], read(vendor[path[9:end]]))
            end
            path == "/complete" && (isready(result) || put!(result, String(req.body)); return HTTP.Response(204))
            HTTP.Response(404)
        end
        out = try
            mktempdir() do profile
                browser = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1000 --user-data-dir=$profile http://127.0.0.1:$port/`;
                    stdout=devnull, stderr=devnull); wait=false)
                try
                    timedwait(() -> isready(result) || process_exited(browser), 60; pollint=0.1)
                    isready(result) || error("the page reported nothing")
                    body = take!(result)
                    startswith(body, "error ") && error("the page failed: " * body[7:end])
                    Dict(first(kv) => parse(Float64, last(kv)) for kv in split.(split(body, '\n')))
                finally
                    process_exited(browser) || kill(browser)
                    wait(browser)
                end
            end
        finally
            close(server)
        end
        @info "Over-long words in held columns" sort(collect(out))
        # The word breaks inside its column; the table fills its room.
        for id in ("token", "code", "leading", "leadingheader", "roomy")
            @test out[id * "-over"] <= 0.5
            @test out[id * "-spill"] <= 0.5
            @test out[id * "-poke"] <= 0.5
            @test out[id * "-fills"] == 1
            @test out[id * "-wide"] == 0
        end
        @test out["leading-split"] == 0
        @test out["leadingheader-split"] == 0
        @test out["control-leading-poke"] > 0.5
        @test out["token-again"] == 1
        # Text kept on one line is never squeezed into its neighbours.
        @test out["nowrap-kept"] <= 0.5
        @test out["numbers-px"] == 1
        @test out["numbers-broken"] == 0
        @test out["status-seen"] == 72
        @test out["status-split"] == 0
    end
end

# Snag table-geometry-m-bec37646: every htmx swap anywhere on the page made the
# table runtime read layout for every table (`clientWidth` after each
# `htmx:afterSwap`, every sticky toolbar and header after each
# `htmx:afterSettle`), so the browser restyled and laid out the page inside
# those reads, once per swap and per settle. A swap that changes no size now
# reads nothing: it puts back what a morph dropped from the values last
# measured, and the ResizeObserver measures any change of size. Positive
# controls: the stripped values come back, and a taller toolbar is measured.
# On the base runtime the three read counts fail.
@testitem "a swap that changes no table's size reads no table geometry" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        items = [(; id="r$i", name="Agent $i", kind=isodd(i) ? "busy" : "idle") for i in 1:40]
        cell(t) = h.td(; id="act-" * t.id)(t.id * " s")
        roster = master_detail_table(["Name", "Kind", "Last activity"], items; key=t -> "row-" * t.id,
            master=t -> (h.td(t.name), h.td(t.kind), cell(t)), detail=t -> h.p(t.name),
            groupings=["None" => nothing, "Kind" => t -> t.kind], group_by="None", searchable=true, id="roster")
        driver = h.script(Raw(raw"""
        const pause = ms => new Promise(r => setTimeout(r, ms));
        const report = body => fetch('/complete', {method: 'POST', body});
        window.addEventListener('error', e => report('error ' + e.message));
        // Geometry reads made from the table runtime's own functions.
        let reads = 0;
        const counted = () => { if (/htmxo(Columns|Sticky)/.test(new Error().stack)) reads++; };
        [[Element.prototype, ['clientWidth', 'clientHeight', 'scrollWidth', 'scrollHeight']],
         [HTMLElement.prototype, ['offsetWidth', 'offsetHeight', 'offsetTop', 'offsetLeft', 'offsetParent']]]
          .forEach(([proto, names]) => names.forEach(name => {
            const get = Object.getOwnPropertyDescriptor(proto, name).get;
            Object.defineProperty(proto, name, {configurable: true, get() { counted(); return get.call(this); }});
          }));
        const rect = Element.prototype.getBoundingClientRect;
        Element.prototype.getBoundingClientRect = function() { counted(); return rect.call(this); };
        const style = window.getComputedStyle;
        window.getComputedStyle = function(...args) { counted(); return style.apply(this, args); };
        // A cell update also must not rediscover every table on the page.
        let scans = 0;
        [Document.prototype, Element.prototype].forEach(proto => {
          const query = proto.querySelectorAll;
          proto.querySelectorAll = function(selector) {
            if ((this === document || this === document.body || this === document.documentElement) &&
                /htmxo(Columns|Sticky)/.test(new Error().stack)) scans++;
            return query.call(this, selector);
          };
        });
        // A real htmx swap, then time for the observer and the queued tasks.
        const swap = (target, url, how) => new Promise(resolve => {
          document.addEventListener('htmx:afterSettle', () => setTimeout(resolve, 400), {once: true});
          htmx.ajax('GET', url, {target, swap: how, source: target});
        });
        window.addEventListener('load', async () => {
          await pause(500);
          const out = {}, table = document.querySelector('table[data-htmxo-sticky]'), wrap = table.parentElement;
          const toolbar = document.querySelector('.htmxo-table-toolbar[data-htmxo-sticky]');
          const state = () => [table.dataset.htmxoColumns, table.style.width,
            Array.from(table.querySelectorAll(':scope > colgroup > col')).map(c => c.style.width).join(' '),
            table.style.getPropertyValue('--htmxo-table-head-h'), wrap.dataset.htmxoWidth,
            toolbar.parentElement.style.getPropertyValue('--htmxo-table-toolbar-h')].join('|');
          const held = state();
          out.measured = held.startsWith('held|') && !held.includes('||') ? 1 : 0;
          try {
            // One cell of the table answered as it was, then a swap outside every table.
            reads = 0; scans = 0;
            await swap(document.getElementById('act-r7'), '/cell?id=r7', 'outerHTML');
            out.cellReads = reads;
            out.cellScans = scans;
            out.cellSame = state() === held ? 1 : 0;
            reads = 0; scans = 0;
            await swap(document.getElementById('panel'), '/panel', 'innerHTML');
            out.panelReads = reads;
            out.panelScans = scans;
            // A morph to the server's markup drops the colgroup and every measured
            // value during the swap; the swap puts them all back as they were.
            const panel = document.getElementById('panel');
            panel.addEventListener('htmx:afterSwap', () => {
              table.querySelector(':scope > colgroup[data-htmxo-columns]').remove();
              table.removeAttribute('style');
              table.dataset.htmxoColumns = '';
              delete wrap.dataset.htmxoWidth;
              toolbar.parentElement.removeAttribute('style');
              out.stripped = state() === held ? 0 : 1;
            }, {once: true});
            reads = 0;
            await swap(panel, '/panel', 'innerHTML');
            out.restored = state() === held ? 1 : 0;
            out.restoreReads = reads;
            // A toolbar grown taller is measured anew, by the observer: its padding
            // too, which leaves its content box as it was.
            reads = 0;
            toolbar.style.paddingBottom = '40px';
            await pause(500);
            const grown = toolbar.parentElement.style.getPropertyValue('--htmxo-table-toolbar-h');
            out.regrown = grown === toolbar.getBoundingClientRect().height + 'px' && grown !== held.split('|')[5] ? 1 : 0;
            out.growReads = reads;
          } catch (e) { return report('error ' + e.message); }
          report(Object.entries(out).map(([k, v]) => k + ' ' + v).join('\n'));
        });
        """))
        vendor = Dict(HTMXObjects._vendor_files(:htmx)..., HTMXObjects._vendor_files(:pico)...)
        content = h.main(; class="container")(h.div(; id="panel")("load 0"), roster, driver)
        page = repr("text/html", htmx(content; assets="/vendor", pico_version=HTMXObjects._PICO_VERSION,
            sse_version=nothing, ws_version=nothing, hyperscript_version=nothing, preload_version=nothing,
            katex_version=nothing))
        html(s) = HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], s)
        result = Channel{String}(1)
        served = String[]
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            path = uri.path
            push!(served, req.target)
            path == "/" && return html(page)
            if startswith(path, "/vendor/") && haskey(vendor, path[9:end])
                type = endswith(path, ".css") ? "text/css" : "application/javascript"
                return HTTP.Response(200, ["Content-Type" => type], read(vendor[path[9:end]]))
            end
            if path == "/cell"
                t = items[findfirst(t -> t.id == HTTP.queryparams(uri)["id"], items)]
                return html(repr("text/html", cell(t)))
            end
            path == "/panel" && return html("load 1")
            path == "/complete" && (isready(result) || put!(result, String(req.body)); return HTTP.Response(204))
            HTTP.Response(404)
        end
        got = try
            mktempdir() do profile
                log = joinpath(profile, "browser.log")
                browser = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1000 --enable-logging=stderr --v=0 --user-data-dir=$profile http://127.0.0.1:$port/`;
                    stdout=devnull, stderr=log); wait=false)
                try
                    timedwait(() -> isready(result) || process_exited(browser), 60; pollint=0.1)
                    isready(result) || error("the page reported nothing; requests: " * join(served, ", ") *
                        "\nbrowser log:\n" * read(log, String))
                    body = take!(result)
                    startswith(body, "error ") && error("the page failed: " * body[7:end] *
                        "\nrequests: " * join(served, ", "))
                    Dict(first(kv) => parse(Int, last(kv)) for kv in split.(split(body, '\n')))
                finally
                    process_exited(browser) || kill(browser)
                    wait(browser)
                end
            end
        finally
            close(server)
        end
        @info "Geometry reads per swap" got
        @test got["measured"] == 1
        @test got["cellReads"] == 0
        @test got["cellScans"] == 0
        @test got["cellSame"] == 1
        @test got["panelReads"] == 0
        @test got["panelScans"] == 0
        @test got["stripped"] == 1
        @test got["restored"] == 1
        @test got["restoreReads"] == 0
        @test got["regrown"] == 1
        @test got["growReads"] > 0
    end
end

# Snag placeholder-rows-b9ae166f (Recipes): an index renders every recipe as a
# stand-in row (its address, "–", "⏳ wird gelesen …") and a running read sends
# each real row ahead as a row update. The columns were sized over the
# stand-ins and held: 268 of 774 cells of the filled table ran past their
# column, where a reload of the same rows had none. Rows marked
# `data-htmxo-provisional` take no part in sizing once the table holds another
# row, and a row update that replaces one sizes the columns again. On the base
# runtime the marked table behaves as its unmarked control: `mid`, `end` and
# `fresh` fail.
@testitem "stand-in rows filled by row updates end with the widths a fresh load gives" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        names = ["Apfel-Quinoa-Mandel-Bowl", "Asiatische Sobanudeln mit Lachs", "Auberginen-Curry mit Reis",
                 "Bandnudeln mit Feldsalat-Pesto", "Bretonische Buchweizen-Pfannkuchen (Galettes)",
                 "Brokkoli-Linsen-Salat", "Curry-Ramen-Suppe", "Einfache Spaghetti Aglio e Olio",
                 "Erbsensuppe mit veganen Würstchen", "Feld- und Senfsalat mit Süßkartoffeln",
                 "Darm-Smoothie mit Hanfsamen", "Dinkelnudeln mit Spinat und Bohnen"]
        recipes = [(; key="r$i", name,
                    url="ndr.de/ratgeber/kochen/rezepte/" * replace(name, ' ' => '-') * ",rezept$(2500 + i).html",
                    minutes=10 * (i % 7 + 1), ingredients=6 + i, portions=2 + i % 3,
                    tags=isodd(i) ? ["gesund", "Vegane Pasta-Rezepte"] : ["Einfache vegane Rezepte für Anfänger*innen"])
                   for (i, name) in enumerate(names)]
        headers = ["Rezept", "Zeit", "Zutaten", "Port.", "Merkmale", "Korb"]
        # Text kept on one line, chips and a button: what a column too narrow
        # for them cannot wrap.
        one_line(x) = h.span(x; style="white-space: nowrap")
        chip(t) = h.span(t; style="display: inline-block; white-space: nowrap; margin-right: .25rem")
        real_cells(r) = (h.td(r.name), h.td(one_line("$(r.minutes) min")), h.td(string(r.ingredients)),
            h.td(string(r.portions)), h.td(chip.(r.tags)...),
            h.td(h.button("+ Korb"; type="button", class="outline", style="white-space: nowrap")))
        stand_in_cells(r) = (h.td(h.a(r.url; href="#")), h.td("–"), h.td("–"), h.td("–"), h.td("⏳ wird gelesen …"), h.td())
        detail(r) = h.p("Zutaten für ", r.name)
        # The keys read so far: "" is the marked table, "c-" its unmarked control.
        done = Dict("" => Set{String}(), "c-" => Set{String}())
        standins(p; kw...) = master_detail_table(headers, recipes; key=r -> p * "s-" * r.key,
            master=r -> r.key in done[p] ? real_cells(r) : stand_in_cells(r), detail,
            master_attrs=r -> p == "" && !(r.key in done[p]) ? (; data_htmxo_provisional="") : (;),
            id=p * "standins", kw...)
        fresh = master_detail_table(headers, recipes; key=r -> "f-" * r.key, master=real_cells, detail, id="fresh")
        renamed = Ref(false)
        held(; kw...) = master_detail_table(headers, recipes; key=r -> "h-" * r.key, detail,
            master=r -> real_cells(renamed[] && r.key == "r2" ?
                (; r..., name=r.name * " mit Sesam, Frühlingszwiebeln und Ingwer-Dressing", minutes=120) : r),
            id="held", kw...)
        driver = h.script(Raw("const keys = " * HTMXObjects.JSON.json([r.key for r in recipes]) * ";\n" * raw"""
        const pause = ms => new Promise(r => setTimeout(r, ms));
        const report = body => fetch('/complete', {method: 'POST', body});
        window.addEventListener('error', e => report('error ' + e.message));
        const table = id => document.getElementById(id).closest('table');
        const columns = id => Array.from(table(id).tHead.rows[0].cells)
          .map(c => { const r = c.getBoundingClientRect(); return [r.left, r.width]; });
        const moved = (a, b) => Math.max(...a.map((x, i) => Math.max(Math.abs(x[0] - b[i][0]), Math.abs(x[1] - b[i][1]))));
        // The cells of real rows (a real row has its basket button) whose
        // content runs past their column.
        const spills = id => Array.from(table(id).querySelectorAll(':scope > tbody > tr[id^="row-"]'))
          .filter(r => r.querySelector('button'))
          .flatMap(r => Array.from(r.cells)).filter(c => c.scrollWidth > c.clientWidth + 1).length;
        // A row read: half sent ahead as a part, half answering an htmx request.
        const read = async (p, k, i) => {
          const url = '/read?t=' + encodeURIComponent(p) + '&k=' + k;
          if (i % 2) htmxoPartRowUpdates(await (await fetch(url)).text());
          else await htmx.ajax('GET', url, {target: '#' + p + 'standins', swap: 'none'});
        };
        const fill = async (from, to) => {
          for (let i = from; i < to; i++) for (const p of ['', 'c-']) await read(p, keys[i], i);
          await pause(300);
        };
        window.addEventListener('load', async () => {
          try {
            await pause(400);
            const out = {};
            // Nothing but stand-ins: sized over them, as without the mark.
            out.load = moved(columns('standins'), columns('c-standins'));
            await fill(0, keys.length / 2);
            out.mid = spills('standins');
            out.midControl = spills('c-standins');
            await fill(keys.length / 2, keys.length);
            out.end = spills('standins');
            out.endControl = spills('c-standins');
            out.fresh = moved(columns('standins'), columns('fresh'));
            out.freshControl = moved(columns('c-standins'), columns('fresh'));
            out.heldState = table('standins').dataset.htmxoColumns === 'held' ? 1 : 0;
            // An update of a real row still moves no column.
            const before = columns('held');
            await htmx.ajax('GET', '/rename', {target: '#held', swap: 'none'});
            await pause(300);
            out.held = moved(before, columns('held'));
            out.renamed = document.getElementById('row-h-r2').textContent.includes('Sesam') ? 1 : 0;
            report(Object.entries(out).map(([k, v]) => k + ' ' + v).join('\n'));
          } catch (e) { report('error ' + e.message); }
        });
        """))
        vendor = Dict(HTMXObjects._vendor_files(:htmx)..., HTMXObjects._vendor_files(:pico)...)
        content = h.main(; class="container-fluid")(standins(""), standins("c-"), fresh, held(), driver)
        page = repr("text/html", htmx(content; assets="/vendor", pico_version=HTMXObjects._PICO_VERSION,
            sse_version=nothing, ws_version=nothing, hyperscript_version=nothing, preload_version=nothing,
            katex_version=nothing))
        html(s) = HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], s)
        result = Channel{String}(1)
        served = String[]
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            path = uri.path
            push!(served, req.target)
            path == "/" && return html(page)
            if startswith(path, "/vendor/") && haskey(vendor, path[9:end])
                type = endswith(path, ".css") ? "text/css" : "application/javascript"
                return HTTP.Response(200, ["Content-Type" => type], read(vendor[path[9:end]]))
            end
            if path == "/read"
                q = HTTP.queryparams(uri)
                p, k = get(q, "t", ""), q["k"]
                push!(done[p], k)
                return html(repr("text/html", standins(p; update_rows=p * "s-" * k)))
            end
            if path == "/rename"
                renamed[] = true
                return html(repr("text/html", held(; update_rows="h-r2")))
            end
            path == "/complete" && (isready(result) || put!(result, String(req.body)); return HTTP.Response(204))
            HTTP.Response(404)
        end
        out = try
            mktempdir() do profile
                log = joinpath(profile, "browser.log")
                browser = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1000 --enable-logging=stderr --v=0 --user-data-dir=$profile http://127.0.0.1:$port/`;
                    stdout=devnull, stderr=log); wait=false)
                try
                    timedwait(() -> isready(result) || process_exited(browser), 60; pollint=0.1)
                    isready(result) || error("the page reported nothing; requests: " * join(served, ", ") *
                        "\nbrowser log:\n" * read(log, String))
                    body = take!(result)
                    startswith(body, "error ") && error("the page failed: " * body[7:end] *
                        "\nrequests: " * join(served, ", "))
                    Dict(first(kv) => parse(Float64, last(kv)) for kv in split.(split(body, '\n')))
                finally
                    process_exited(browser) || kill(browser)
                    wait(browser)
                end
            end
        finally
            close(server)
        end
        @info "Stand-in rows filled by row updates" out
        # A table of nothing but stand-ins is sized over them.
        @test out["load"] <= 0.5
        # While the stand-ins are replaced, and once they all are, no real
        # row runs past its column; without the mark many do.
        @test out["mid"] == 0
        @test out["midControl"] > 0
        @test out["end"] == 0
        @test out["endControl"] > 0
        # The filled table has the widths a fresh load of its rows gives.
        @test out["fresh"] <= 1
        @test out["freshControl"] > 2
        @test out["heldState"] == 1
        # An update of a real row still moves no column.
        @test out["renamed"] == 1
        @test out["held"] <= 0.5
    end
end
