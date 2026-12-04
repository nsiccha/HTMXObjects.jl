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
