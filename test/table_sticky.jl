@testitem "fractional sticky heights leave no seam and keep row scroll margins exact" setup=[TabsetBrowser] tags=[:browser] begin
    using HTMXObjects, HTTP
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        # Both upward and downward integer rounding must be observable. Use a
        # fractional header too, since its height contributes to row navigation.
        style = h.style(Raw("""
            .htmxo-table-toolbar { min-height: 0; height: 42.5625px; }
            .htmxo-sortable-table thead th { line-height: 20.25px; }
            """))
        table = sortable_table(["Name", "Value"],
            [h.tr(h.td("Row $i"), h.td(i)) for i in 1:80]; searchable=true)
        content = h.main(; class="container")(style, table)
        mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            page = joinpath(directory, "page.html")
            write(page, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing)))
            profile = joinpath(directory, "profile")
            process = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`;
                stdout=devnull, stderr=devnull); wait=false)
            try
                active = joinpath(profile, "DevToolsActivePort")
                @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                debug_port = strip(first(readlines(active)))
                targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                    b = Browser(ws, Ref(0))
                    for width in (1536, 1400, 980), scheme in ("light", "dark")
                        @testset "$width $scheme" begin
                            TabsetBrowser.call(b, "Emulation.setDeviceMetricsOverride",
                                "{\"width\":$width,\"height\":864,\"deviceScaleFactor\":1,\"mobile\":false}")
                            TabsetBrowser.call(b, "Emulation.setEmulatedMedia",
                                "{\"features\":[{\"name\":\"prefers-color-scheme\",\"value\":\"$scheme\"}]}")
                            @test open_page(b, "file://$page"; ready="document.querySelector('.table-wrap[data-htmxo-width=fits]')")
                            @test evaluate(b, "String(matchMedia('(prefers-color-scheme: dark)').matches)") == string(scheme == "dark")
                            evaluate(b, "window.tb = document.querySelector('.htmxo-table-toolbar'); window.t = document.querySelector('table'); 'ready'")
                            for height in (42.5625, 42.25), top in (0, 41.859375)
                                evaluate(b, "tb.style.height = '$(height)px'; document.documentElement.style.setProperty('--htmxo-sticky-top', '$(top)px'); 'sized'")
                                # This waits for the real ResizeObserver, rather than
                                # calling the measurement function from the test.
                                @test wait_for(b, "parseFloat(tb.parentElement.style.getPropertyValue('--htmxo-table-toolbar-h')) === $height")
                                values = parse.(Float64, split(evaluate(b, raw"""
                                    (() => {
                                        window.scrollTo(0, t.getBoundingClientRect().top + scrollY + 500);
                                        const bar = tb.getBoundingClientRect(), head = t.tHead.getBoundingClientRect();
                                        return [head.top - bar.bottom, bar.top, bar.height, head.height,
                                            parseFloat(t.style.getPropertyValue('--htmxo-table-head-h')),
                                            parseFloat(getComputedStyle(t.tBodies[0].rows[0]).scrollMarginTop),
                                            tb.offsetHeight - bar.height].join(' ');
                                    })()
                                    """)))
                                gap, bar_top, bar_h, head_h, held_head, margin, rounded_gap = values
                                @test abs(gap) <= 1 / 64
                                @test bar_top ≈ top atol=1/64
                                @test bar_h == height
                                @test head_h != round(head_h)
                                @test held_head ≈ head_h atol=1/64
                                @test margin ≈ top + bar_h + head_h atol=1/64
                                # Control: the former integer measurement actually
                                # opens a gap (or overlaps) on this same page.
                                evaluate(b, "tb.parentElement.style.setProperty('--htmxo-table-toolbar-h', tb.offsetHeight + 'px'); 'rounded'")
                                control = parse(Float64, evaluate(b, "String(t.tHead.getBoundingClientRect().top - tb.getBoundingClientRect().bottom)"))
                                @test abs(control) >= 0.25
                                @test control ≈ rounded_gap atol=1/64
                                evaluate(b, "htmxoStickyRestore(tb); 'restored'")
                            end
                        end
                    end
                end
            finally
                kill(process)
                timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
                wait(process)
            end
        end
    end
end

@testitem "a wide table's open detail is read in its box's visible width while the columns scroll" setup=[TabsetBrowser] tags=[:browser] begin
    using HTMXObjects, HTTP
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        # A recipe table whose 15 columns are wider than its 888 px room, so the
        # table scrolls in its own box, and whose details hold prose: steps that
        # wrap only where the detail ends, and a sub-table wider than the box.
        step = "Das Knoblauchöl in einer großen Pfanne erhitzen und die Zwiebeln darin " *
               "glasig dünsten, dann die Nudeln nach Packungsanweisung kochen und abgießen."
        items = [(; id=i, name="Rezept $i") for i in 1:30]
        prose(x) = h.div(h.ol((h.li(step) for _ in 1:3)...),
            render_table((; (Symbol("Zutat_$j") => ["$(j * 25) g"] for j in 1:24)...); download=false))
        headers = vcat(["Rezept"], ["Nährwert $j" for j in 1:14])
        master(x) = (h.td(x.name), (h.td("$(round(1234.5678 * j; digits=1)) kcal je Portion") for j in 1:14)...)
        # Eager details sit in `div.htmxo-md-detail`; lazy ones in the slot,
        # here showing their placeholder (no htmx on the page, nothing loads).
        eager = master_detail_table(headers, items; key=x -> "e$(x.id)", master, detail=prose,
            initially_open=x -> x.id == 2)
        lazy = master_detail_table(headers, items; key=x -> "l$(x.id)", master, detail=prose,
            detail_url=x -> "/detail/$(x.id)", initially_open=x -> x.id == 2)
        # Control: a table that fits keeps its detail at the table's width.
        fits = master_detail_table(["Rezept", "Nr."], items; key=x -> "f$(x.id)",
            master=x -> (h.td(x.name), h.td(x.id)), detail=prose, initially_open=x -> x.id == 2)
        room(id, t) = h.section(; id, style="width:888px")(t)
        content = h.main(room("s-eager", eager), room("s-lazy", lazy), room("s-fits", fits))
        mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            page = joinpath(directory, "page.html")
            write(page, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing)))
            profile = joinpath(directory, "profile")
            process = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`;
                stdout=devnull, stderr=devnull); wait=false)
            try
                active = joinpath(profile, "DevToolsActivePort")
                @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                debug_port = strip(first(readlines(active)))
                targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                    b = Browser(ws, Ref(0))
                    TabsetBrowser.call(b, "Emulation.setDeviceMetricsOverride",
                        "{\"width\":1400,\"height\":900,\"deviceScaleFactor\":1,\"mobile\":false}")
                    @test open_page(b, "file://$page"; ready="document.querySelectorAll('.table-wrap[data-htmxo-width]').length >= 3")
                    # `place`: where the detail sits in its box's visible part, in
                    # px from the box's left edge: its start, its end and the end
                    # of its last step; then the box's visible width, the table's
                    # width and the box's sideways scroll. (No `//` comments in
                    # evaluated scripts: `evaluate` joins their lines.)
                    evaluate(b, raw"""
                        (() => {
                            window.part = (name, key, slot) => {
                                const wrap = document.querySelector('#s-' + name + ' .table-wrap');
                                const body = document.querySelector('#detail-' + key + ' > td > ' + slot);
                                return {wrap, body, table: wrap.querySelector(':scope > table')};
                            };
                            window.place = (p) => {
                                const box = p.wrap.getBoundingClientRect(), r = p.body.getBoundingClientRect();
                                const li = p.body.querySelector('li:last-child').getBoundingClientRect();
                                return [r.left - box.left, r.right - box.left, li.right - box.left, p.wrap.clientWidth,
                                    p.table.offsetWidth, p.wrap.scrollLeft].map(v => v.toFixed(1)).join(' ');
                            };
                            return 'ready';
                        })()
                        """)
                    for (name, key, slot) in (("eager", "e2", ".htmxo-md-detail"), ("lazy", "l2", ".htmxo-md-detail-slot"))
                        @testset "$name" begin
                            p = "part('$name', '$key', '$slot')"
                            @test wait_for(b, "$p.wrap.dataset.htmxoWidth === 'wide'")
                            # The box's vertical scrollbar settles before the detail's
                            # width is read (the observer measures again).
                            @test wait_for(b, "Math.abs(parseFloat(getComputedStyle($p.body).maxInlineSize) - $p.wrap.clientWidth) <= 1")
                            start, stop, step_end, visible, table_width, _ = parse.(Float64, split(evaluate(b, "place($p)")))
                            # Control: the table really is wider than its box.
                            @test table_width > visible + 100
                            @test start >= -0.5
                            @test stop <= visible + 0.5
                            @test step_end <= visible + 0.5
                            # The columns scroll sideways; the detail stays in view.
                            evaluate(b, "$p.wrap.scrollLeft = 300; 'scrolled'")
                            @test wait_for(b, "$p.wrap.scrollLeft === 300")
                            start, stop, step_end, visible, _, scrolled = parse.(Float64, split(evaluate(b, "place($p)")))
                            @test scrolled == 300
                            @test abs(start) <= 0.5
                            @test stop <= visible + 0.5
                            @test step_end <= visible + 0.5
                            # The sub-table wider than the detail keeps a scroll box of its own.
                            @test evaluate(b, "String($p.body.querySelector('.table-wrap').dataset.htmxoWidth)") == "wide"
                            @test parse(Float64, evaluate(b, "String($p.body.querySelector('.table-wrap').getBoundingClientRect().width)")) <= visible + 0.5
                            evaluate(b, "$p.wrap.scrollLeft = 0; 'back'")
                        end
                    end
                    @testset "the box narrows" begin
                        # A narrower room: the observer measures the box again and
                        # the detail follows it.
                        evaluate(b, "document.getElementById('s-eager').style.width = '700px'; 'narrowed'")
                        p = "part('eager', 'e2', '.htmxo-md-detail')"
                        @test wait_for(b, "$p.wrap.clientWidth < 700 && Math.abs($p.body.getBoundingClientRect().width - $p.wrap.clientWidth) <= 1")
                    end
                    @testset "a table that fits" begin
                        p = "part('fits', 'f2', '.htmxo-md-detail')"
                        @test evaluate(b, "String($p.wrap.dataset.htmxoWidth)") == "fits"
                        @test evaluate(b, "getComputedStyle($p.body).position") == "static"
                        @test parse(Float64, evaluate(b, "String(Math.abs($p.body.getBoundingClientRect().width - $p.body.parentElement.clientWidth))")) <= 1
                    end
                end
            finally
                kill(process)
                timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
                wait(process)
            end
        end
    end
end

@testitem "a stuck header lets no row show through its cells' edges on a page zoomed by a pinch" setup=[TabsetBrowser] tags=[:browser] begin
    # Snag recipes-consumer-73045290 (reporter Recipes:nutrition): on a phone in
    # its desktop view (412 x 915 at 2.625 device px, the page laid out 980 px
    # wide) zoomed to 0.87, the rows scrolled beneath a stuck header showed
    # through as dotted lines where two header cells meet and as a pixel row at
    # the header's top: at that scale the cells fall on fractions of a screen
    # pixel. What the screen shows is read from a real capture.
    using HTMXObjects, HTTP
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        step = "Das Fleisch herausnehmen und warm stellen, die Sauce passieren und abschmecken."
        long(x) = h.ol((h.li(step) for _ in 1:40)...)
        # 30 rows and an open detail: taller than the window, so the wide box scrolls.
        items = [(; id=i, name="Rezept $i") for i in 1:30]
        # A table wider than its room (a window-tall box), one that fits it (its
        # header sticks to the window) and a wide one in another table's detail.
        wide = master_detail_table(vcat(["Rezept", ColumnSpec("Port."; help="Portionen")], ["Nährwert $j" for j in 1:13]), items;
            key=x -> "w$(x.id)", master=x -> (h.td(x.name), (h.td("$(j * 111) kcal je Portion") for j in 1:14)...),
            detail=long, initially_open=x -> x.id == 1, header_groups=["Nährwerte pro Portion" => 3:15], searchable=true)
        fits = master_detail_table(["Rezept", "Zeit", "kcal"], items; key=x -> "f$(x.id)",
            master=x -> (h.td(x.name), h.td("20 min"), h.td("450")), detail=long, initially_open=x -> x.id == 1, searchable=true)
        sub = render_table((; (Symbol("Zutat_$j") => ["$(j * 25) g" for _ in 1:60] for j in 1:24)...); download=false)
        nested = master_detail_table(["Gruppe", "Anzahl"], items[1:2]; key=x -> "n$(x.id)",
            master=x -> (h.td(x.name), h.td(x.id)), detail=x -> sub, initially_open=x -> x.id == 1)
        # Body cells are red and header text is hidden, so red inside a header is
        # a row showing through it.
        style = h.style(Raw("""
            tbody :is(td, td *):not(thead, thead *) { background-color: rgb(255, 0, 0) !important; color: rgb(255, 0, 0) !important; }
            thead th { color: transparent !important; }
            thead th * { visibility: hidden !important; }"""))
        filler = h.p(repeat("Platz. ", 400))
        content = h.main(; class="container")(style, h.section(; id="s-wide")(wide), filler,
            h.section(; id="s-fits")(fits), filler, h.section(; id="s-nested")(nested), filler, filler)
        mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            page = joinpath(directory, "page.html")
            html = repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing))
            # A phone's desktop view lays the page out 980 px wide.
            @test occursin("width=device-width, initial-scale=1", html)
            write(page, replace(html, "width=device-width, initial-scale=1" => "width=980"))
            profile = joinpath(directory, "profile")
            process = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --hide-scrollbars --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`;
                stdout=devnull, stderr=devnull); wait=false)
            try
                active = joinpath(profile, "DevToolsActivePort")
                @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                debug_port = strip(first(readlines(active)))
                targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                    b = Browser(ws, Ref(0))
                    TabsetBrowser.call(b, "Emulation.setDeviceMetricsOverride",
                        "{\"width\":412,\"height\":915,\"deviceScaleFactor\":2.625,\"mobile\":true}")
                    tables = ("#s-wide .table-wrap > table", "#s-fits .table-wrap > table", "#s-nested td .table-wrap > table")
                    # `place(i)`: scroll table i's rows under its stuck header;
                    # `stuck(i)`: whether the header is stuck with a row crossing
                    # its top edge (read after the scroll's frame, when the
                    # runtime has placed a wide header). `seams(i, png)`: the red pixels of a capture inside
                    # that header, from two device px above its top to three above
                    # its bottom edge (which lies on the rows), and the area read.
                    helpers = raw"""
                        (() => {
                            const sel = [SELECTORS];
                            window.tableAt = i => document.querySelector(sel[i]);
                            window.place = i => {
                                const t = tableAt(i), w = t.parentElement;
                                if (i === 0) { window.scrollTo(0, 0); w.scrollTop = 400; }
                                if (i === 1) window.scrollTo(0, w.getBoundingClientRect().top + scrollY + 400);
                                if (i === 2) {
                                    const outer = w.parentElement.closest('table').tHead;
                                    window.scrollTo(0, w.getBoundingClientRect().top + scrollY - outer.getBoundingClientRect().height);
                                    w.scrollTop = 300;
                                }
                                return 'placed';
                            };
                            window.stuck = i => {
                                const t = tableAt(i), w = t.parentElement;
                                const r = t.tHead.getBoundingClientRect();
                                const edge = i === 1 ? w.closest('section').querySelector('.htmxo-table-toolbar').getBoundingClientRect().bottom : w.getBoundingClientRect().top;
                                const under = Array.from(t.tBodies[0].rows).some(row => {
                                    const q = row.getBoundingClientRect();
                                    return !row.hidden && q.top < r.top - 1 && q.bottom > r.top + 1; });
                                return String(w.dataset.htmxoWidth === (i === 1 ? 'fits' : 'wide') && Math.abs(r.top - edge) < 0.5 && under);
                            };
                            window.seams = (i, png) => new Promise(done => {
                                const t = tableAt(i), v = visualViewport, k = v.scale * devicePixelRatio;
                                const r = t.tHead.getBoundingClientRect(), img = new Image();
                                img.onload = () => {
                                    const c = document.createElement('canvas'); c.width = img.width; c.height = img.height;
                                    const g = c.getContext('2d'); g.drawImage(img, 0, 0);
                                    const x0 = Math.max(0, Math.floor((r.left - v.offsetLeft) * k)), x1 = Math.min(c.width, Math.floor((r.right - v.offsetLeft) * k));
                                    const y0 = Math.max(0, Math.floor((r.top - v.offsetTop) * k) - 2), y1 = Math.min(c.height, Math.floor((r.bottom - v.offsetTop) * k) - 3);
                                    const px = g.getImageData(x0, y0, x1 - x0, y1 - y0).data;
                                    let red = 0;
                                    for (let j = 0; j < px.length; j += 4) {
                                        const R = px[j], G = px[j + 1], B = px[j + 2];
                                        if (R - Math.max(G, B) > 12 && Math.abs(G - B) <= 12) red++;
                                    }
                                    done([red, (x1 - x0) * (y1 - y0)].join(' '));
                                };
                                img.src = 'data:image/png;base64,' + png;
                            });
                            return 'ready';
                        })()
                        """
                    helpers = replace(helpers, "[SELECTORS]" => "[" * join(("'$s'" for s in tables), ", ") * "]")
                    function capture()
                        reply = TabsetBrowser.call(b, "Page.captureScreenshot", "{\"format\":\"png\"}")
                        String(match(r"\"data\":\"([^\"]+)\"", reply)[1])
                    end
                    # Red pixels in table i's stuck header at page scale `scale`.
                    function shown_through(i, scale)
                        TabsetBrowser.call(b, "Emulation.setPageScaleFactor", "{\"pageScaleFactor\":$scale}")
                        @test wait_for(b, "Math.abs(visualViewport.scale - $scale) < 0.01")
                        @test evaluate(b, "place($(i - 1))") == "placed"
                        @test wait_for(b, "stuck($(i - 1)) === 'true'")
                        sleep(0.2)
                        red, area = parse.(Int, split(evaluate(b, "seams($(i - 1), '$(capture())')")))
                        @test area > 10_000
                        red
                    end
                    for scheme in ("light", "dark")
                        @testset "$scheme" begin
                            TabsetBrowser.call(b, "Emulation.setEmulatedMedia",
                                "{\"features\":[{\"name\":\"prefers-color-scheme\",\"value\":\"$scheme\"}]}")
                            @test open_page(b, "file://$page"; ready="document.querySelectorAll('.table-wrap[data-htmxo-width]').length >= 4")
                            @test evaluate(b, "String(Math.abs(innerWidth - 980) <= 1)") == "true"
                            @test evaluate(b, helpers) == "ready"
                            for (i, name) in enumerate(("wide", "fits", "nested")), scale in (0.87, 1.3)
                                @testset "$name at $scale" begin
                                    @test shown_through(i, scale) == 0
                                end
                            end
                            # Control: without the background laid beneath the cells the rows show.
                            evaluate(b, "document.head.insertAdjacentHTML('beforeend', '<style>table[data-htmxo-sticky] > thead > tr > th::after { content: none !important; }</style>'); 'control'")
                            for (i, name) in enumerate(("wide", "fits", "nested"))
                                @testset "control $name" begin
                                    @test shown_through(i, 0.87) > 0
                                end
                            end
                        end
                    end
                end
            finally
                kill(process)
                timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
                wait(process)
            end
        end
    end
end

@testitem "a stuck header's background patch adds no sideways scroll to the page or a wide table's box" setup=[TabsetBrowser] tags=[:browser] begin
    # Snag opened-the-kb-s-230268d4 (reporter Claude): the KB's published
    # branches table fits its column, which runs to the window's edge, and the
    # page scrolled one pixel sideways at 980 and 1400 px. The last header
    # cell's background patch (the item above) reached a pixel past the table's
    # edge, and a table that fits has no scroll box to hold it.
    using HTMXObjects, HTTP
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        # Two header rows, both ending at the table's edges, in a table that
        # fits a column as wide as the window; and a 2400 px table in its box.
        fits = sortable_table(["Branch", "Tip", "Landed", "Published", "Approval"],
            [h.tr(h.td("kb-impl/lane-$i"), h.td("93f7085"), h.td("yes"), h.td("no"), h.td(h.a(; href="#")("approve")))
             for i in 1:60]; header_groups=["State" => 3:5])
        wide = sortable_table(["Column $j" for j in 1:16], [h.tr((h.td("$i.$j") for j in 1:16)...) for i in 1:20])
        style = h.style(Raw("""
            body > main { margin: 0; padding-inline: 0; max-width: none; }
            #s-wide table { width: 2400px; }"""))
        content = h.main(style, h.section(; id="s-fits")(fits), h.section(; id="s-wide")(wide), h.p(repeat("Platz. ", 400)))
        mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            page = joinpath(directory, "page.html")
            write(page, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing)))
            profile = joinpath(directory, "profile")
            process = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --hide-scrollbars --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`;
                stdout=devnull, stderr=devnull); wait=false)
            try
                active = joinpath(profile, "DevToolsActivePort")
                @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                debug_port = strip(first(readlines(active)))
                targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                    b = Browser(ws, Ref(0))
                    # `geometry()`: whether both tables are where the snag needs
                    # them, the patch is drawn, and the page is not wider.
                    # `widths()`: the page's scroll width, window width, how far
                    # the page moves when asked to scroll sideways, and the wide
                    # box's scroll width.
                    helpers = raw"""
                        (() => {
                            const f = document.querySelector('#s-fits .table-wrap > table');
                            const w = document.querySelector('#s-wide .table-wrap > table');
                            window.geometry = () => {
                                const r = f.getBoundingClientRect(), cells = f.tHead.querySelectorAll('th');
                                const patch = getComputedStyle(cells[cells.length - 1], '::after');
                                return String(f.parentElement.dataset.htmxoWidth === 'fits'
                                    && w.parentElement.dataset.htmxoWidth === 'wide' && w.offsetWidth === 2400
                                    && f.tHead.rows.length === 2 && Math.abs(r.left) < 0.5 && Math.abs(r.right - innerWidth) < 0.5
                                    && patch.content !== 'none' && patch.boxShadow !== 'none'
                                    && document.documentElement.clientWidth === innerWidth);
                            };
                            window.widths = () => {
                                const rtl = document.documentElement.dir === 'rtl';
                                window.scrollTo(rtl ? -5 : 5, scrollY);
                                const moved = Math.abs(scrollX);
                                window.scrollTo(0, scrollY);
                                return [document.documentElement.scrollWidth, innerWidth, moved, w.parentElement.scrollWidth].join(' ');
                            };
                            return 'ready';
                        })()
                        """
                    # The patch as it was before this snag: inset past the cell.
                    control = raw"""
                        (() => {
                            const s = document.createElement('style'); s.id = 'control';
                            s.textContent = 'table[data-htmxo-sticky] > thead > tr > th::after { inset: -2px -1px calc(-1 * var(--pico-border-width, 0px)) -1px !important; box-shadow: none !important; }';
                            document.head.append(s);
                            return 'control';
                        })()
                        """
                    for width in (980, 1400), scheme in ("light", "dark")
                        @testset "$width $scheme" begin
                            TabsetBrowser.call(b, "Emulation.setDeviceMetricsOverride",
                                "{\"width\":$width,\"height\":900,\"deviceScaleFactor\":1,\"mobile\":false}")
                            TabsetBrowser.call(b, "Emulation.setEmulatedMedia",
                                "{\"features\":[{\"name\":\"prefers-color-scheme\",\"value\":\"$scheme\"}]}")
                            @test open_page(b, "file://$page"; ready="document.querySelectorAll('.table-wrap[data-htmxo-width]').length >= 2")
                            @test evaluate(b, "String(matchMedia('(prefers-color-scheme: dark)').matches)") == string(scheme == "dark")
                            @test evaluate(b, helpers) == "ready"
                            for dir in ("ltr", "rtl")
                                @testset "$dir" begin
                                    evaluate(b, "document.documentElement.dir = '$dir'; 'dir'")
                                    @test wait_for(b, "geometry() === 'true'")
                                    page_w, window_w, moved, box_w = parse.(Int, split(evaluate(b, "widths()")))
                                    @test window_w == width
                                    @test page_w == width
                                    @test moved == 0
                                    @test box_w == 2400
                                    # Control: the inset patch scrolls both by a pixel on this page.
                                    @test evaluate(b, control) == "control"
                                    page_w, window_w, moved, box_w = parse.(Int, split(evaluate(b, "widths()")))
                                    @test page_w == width + 1
                                    @test moved == 1
                                    @test box_w == 2401
                                    evaluate(b, "document.getElementById('control').remove(); 'removed'")
                                end
                            end
                        end
                    end
                end
            finally
                kill(process)
                timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
                wait(process)
            end
        end
    end
end

@testitem "a wide table's header stays below its line when the page scrolls past the box's top" setup=[TabsetBrowser] tags=[:browser] begin
    # Snag recipes-consumer-73045290, co-reports 6bb54ddf and 154c750f (Recipes:
    # nutrition): a wide table's header sticks at its box's top and the box
    # scrolls with the page, so `scrollIntoView` on a row (or a fling) that
    # scrolled the window past the box's top took the header under the table's
    # stuck toolbar: the toolbar covered the top half of the `header_groups` row.
    using HTMXObjects, HTTP
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        headers = vcat(["Rezept", "Zeit"], ["Nährwert $j" for j in 1:13])
        table(id; kw...) = master_detail_table(headers, 1:129; key=k -> "$id$k", id,
            master=k -> (h.td("Rezept $k mit einem längeren Namen"), (h.td("$(j * 111) kcal je Portion") for j in 1:14)...),
            detail=k -> h.p("Detail $k"), header_groups=["Nährwerte pro Portion" => 3:15], kw...)
        top = h.div(h.h1("Rezepte"), h.p("Text über der Tabelle."))
        below = h.div(; style="height: 1500px")("Text unter der Tabelle.")
        # The line is the toolbar's bottom; with no controls, the window's top or an
        # app's own sticky header (`--htmxo-sticky-top`).
        app = h.style(Raw(":root { --htmxo-sticky-top: 3rem; } .apphead { position: sticky; top: 0; height: 3rem; z-index: 10; background: #036; }"))
        pages = Dict(
            "toolbar" => h.main(; class="container")(top, table("t"; searchable=true), below),
            "no controls" => h.main(; class="container")(top, table("n"), below),
            "app header" => h.div(app, h.header(; class="apphead")(), h.main(; class="container")(top, table("a"; searchable=true), below)))
        mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            for (name, content) in pages
                write(joinpath(directory, replace(name, ' ' => '-') * ".html"), repr("text/html", htmx(content; assets="vendor",
                    pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                    hyperscript_version=nothing, preload_version=nothing)))
            end
            profile = joinpath(directory, "profile")
            process = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --hide-scrollbars --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`;
                stdout=devnull, stderr=devnull); wait=false)
            try
                active = joinpath(profile, "DevToolsActivePort")
                @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                debug_port = strip(first(readlines(active)))
                targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                    b = Browser(ws, Ref(0))
                    TabsetBrowser.call(b, "Emulation.setDeviceMetricsOverride",
                        "{\"width\":980,\"height\":1000,\"deviceScaleFactor\":1,\"mobile\":false}")
                    # `geo()`: the line, the box's top and the header's top, in px from
                    # the window's top. (No `//` comments: `evaluate` joins lines.)
                    helpers = raw"""
                        (() => {
                            window.wrap = () => document.querySelector('.table-wrap');
                            window.geo = () => {
                                const bar = document.querySelector('.htmxo-table-toolbar[data-htmxo-sticky]');
                                const app = document.querySelector('.apphead');
                                const line = bar ? bar.getBoundingClientRect().bottom : app ? app.getBoundingClientRect().bottom : 0;
                                const head = wrap().querySelector(':scope > table').tHead.getBoundingClientRect();
                                return [line, wrap().getBoundingClientRect().top, head.top, head.bottom].map(v => v.toFixed(2)).join(' ');
                            };
                            window.rowToMiddle = () => { window.scrollTo(0, 0); wrap().scrollTop = 0;
                                wrap().querySelectorAll(':scope > table > tbody > tr[id^="row-"]')[40].scrollIntoView({block: 'center'}); return 'scrolled'; };
                            window.pastTop = () => { rowToMiddle(); window.scrollBy(0, 100); return 'past'; };
                            return 'ready';
                        })()
                        """
                    place() = parse.(Float64, split(evaluate(b, "geo()")))
                    for (name, file) in (("toolbar", "toolbar"), ("no controls", "no-controls"), ("app header", "app-header"))
                        @testset "$name" begin
                            @test open_page(b, "file://$(joinpath(directory, file)).html"; ready="!!document.querySelector('.table-wrap[data-htmxo-width=wide]')")
                            @test evaluate(b, helpers) == "ready"
                            # As the reporter did: a row to the window's middle scrolls the
                            # box and the window, past the box's top under a toolbar. A box
                            # with no toolbar fills the window then; a further scroll passes it.
                            @test evaluate(b, "rowToMiddle()") == "scrolled"
                            name == "no controls" && evaluate(b, "window.scrollBy(0, 100); 'past'")
                            sleep(0.2)
                            line, box, head, _ = place()
                            @test box < line - 20
                            @test head ≈ line atol=0.5
                            # Further down the header stays at the line; back up, at the box's top.
                            for (dy, at) in ((150, :line), (-600, :box), (40, :box))
                                evaluate(b, "window.scrollBy(0, $dy); 'moved'")
                                sleep(0.2)
                                line, box, head, _ = place()
                                if box < line - 0.5
                                    @test at === :line
                                    @test head ≈ line atol=0.5
                                else
                                    @test at === :box
                                    @test head ≈ box atol=0.5
                                end
                            end
                            # A swap that dropped the header's style gets the value back.
                            evaluate(b, "pastTop()")
                            sleep(0.2)
                            held = evaluate(b, "wrap().querySelector(':scope > table').tHead.style.getPropertyValue('--htmxo-box-top')")
                            @test !isempty(held)
                            @test evaluate(b, "(t => { t.tHead.removeAttribute('style'); htmxoStickyRestore(t); " *
                                "return t.tHead.style.getPropertyValue('--htmxo-box-top'); })(wrap().querySelector(':scope > table'))") == held
                            line, _, head, _ = place()
                            @test head ≈ line atol=0.5
                            # Control: a header kept at the box's top goes under the line.
                            evaluate(b, "document.head.insertAdjacentHTML('beforeend', '<style>.table-wrap > table > thead { top: 0 !important; }</style>'); 'control'")
                            sleep(0.1)
                            line, box, head, _ = place()
                            @test head ≈ box atol=0.5
                            @test head < line - 20
                        end
                    end
                end
            finally
                kill(process)
                timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
                wait(process)
            end
        end
    end
end

@testitem "many new tables are measured together, not laid out one by one" setup=[TabsetBrowser] tags=[:browser] begin
    using HTMXObjects, HTTP
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        # Per round: a wide table with an open detail that holds a table of its
        # own, which fits the wide table but not its box's visible width; a wide
        # table; and one that fits. The first is shorter than the window, so the
        # box its detail's table becomes makes it taller and moves all below it.
        columns(n, rows) = (; (Symbol("Spalte_$j") => ["Wert $i/$j" for i in 1:rows] for j in 1:n)...)
        rounds = 8
        tables = map(1:rounds) do r
            items = [(; id=i) for i in 1:3]
            outer = master_detail_table(vcat(["Name"], ["Wert $j" for j in 1:24]), items; key=x -> "r$r-$(x.id)",
                master=x -> (h.td("Zeile $(x.id)"), (h.td("$(100j + x.id) mg") for j in 1:24)...),
                detail=_ -> render_table(columns(14, 3); download=false), initially_open=x -> x.id == 2, searchable=true)
            h.section(outer, render_table(columns(30, 10 + r); download=false, searchable=true),
                render_table(columns(3, 10 + r); download=false, searchable=true))
        end
        content = h.main(h.template(; id="source")(tables...), h.div(; id="room", style="width:888px")())
        mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            page = joinpath(directory, "page.html")
            write(page, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing)))
            profile = joinpath(directory, "profile")
            process = run(pipeline(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`;
                stdout=devnull, stderr=devnull); wait=false)
            try
                active = joinpath(profile, "DevToolsActivePort")
                @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                debug_port = strip(first(readlines(active)))
                targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                    b = Browser(ws, Ref(0))
                    TabsetBrowser.call(b, "Performance.enable")
                    TabsetBrowser.call(b, "Emulation.setDeviceMetricsOverride",
                        "{\"width\":1400,\"height\":900,\"deviceScaleFactor\":1,\"mobile\":false}")
                    @test open_page(b, "file://$page"; ready="typeof htmxoStickyMeasure === 'function'")
                    # `fill`: the source's tables as new elements in the room.
                    # `state`: what the runtime wrote for each table, in order.
                    evaluate(b, raw"""
                        (() => {
                            const room = document.getElementById('room');
                            window.fill = () => {
                                room.replaceChildren(document.getElementById('source').content.cloneNode(true));
                                return Array.from(room.querySelectorAll('.htmxo-table-toolbar[data-htmxo-sticky], table[data-htmxo-sticky]'));
                            };
                            window.state = () => Array.from(room.querySelectorAll('table[data-htmxo-sticky]')).map(t => {
                                const wrap = t.parentElement, bar = wrap.parentElement;
                                return [wrap.dataset.htmxoWidth, t.closest('td') ? 'nested' : 'outer',
                                    t.style.getPropertyValue('--htmxo-table-head-h'),
                                    bar.style.getPropertyValue('--htmxo-table-toolbar-h'),
                                    wrap.style.getPropertyValue('--htmxo-detail-box-w'),
                                    wrap.style.getPropertyValue('--htmxo-detail-box-start'),
                                    t.tHead.style.getPropertyValue('--htmxo-box-top')].join(' ');
                            }).join(';');
                            return 'ready';
                        })()
                        """)
                    layouts() = parse(Int, match(r"\"name\":\"LayoutCount\",\"value\":(\d+)", TabsetBrowser.call(b, "Performance.getMetrics"))[1])
                    function measured(js)
                        before = layouts()
                        state = evaluate(b, js)
                        (; state, layouts=layouts() - before)
                    end
                    # Control: one table at a time, the outer ones first.
                    single = measured("(() => { fill().forEach(el => htmxoStickyMeasure([el])); return state(); })()")
                    @test single.layouts > 3rounds
                    @test count(startswith("wide outer"), split(single.state, ';')) == 2rounds
                    @test count(startswith("wide nested"), split(single.state, ';')) == rounds
                    @test count(startswith("fits outer"), split(single.state, ';')) == rounds
                    # Tables a swap brings in, read before any timer, resize
                    # notification or paint could correct them.
                    swapped = measured("(async () => { fill(); htmxoStickyTrack(document.getElementById('room')); " *
                        "await Promise.resolve(); return state(); })()")
                    @test swapped.state == single.state
                    @test swapped.layouts <= 12
                    # Tables the observer queues, each with its wrapper.
                    queued = measured("(async () => { fill().forEach(el => { htmxoStickyQueue(el); " *
                        "if (el.tagName === 'TABLE') htmxoStickyQueue(el.parentElement); }); " *
                        "await new Promise(resolve => setTimeout(resolve, 20)); return state(); })()")
                    @test queued.state == single.state
                    @test queued.layouts <= 12
                    # Measured again with nothing changed, the page is not laid out.
                    again = measured("(() => { const els = Array.from(document.querySelectorAll('#room table[data-htmxo-sticky]')); " *
                        "document.body.offsetHeight; htmxoStickyMeasure(els); return state(); })()")
                    @test again.state == single.state
                    @test again.layouts <= 1
                end
            finally
                kill(process)
                timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
                wait(process)
            end
        end
    end
end
