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
