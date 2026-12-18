# `tabset(…; title, sidebar, bar=:buttons)`: the tabs as small buttons in the
# title's row, with the controls and the panel below (snag
# semantic-app-vie-f23c5214, reporter Portfolio:brr-caesium; user design pick
# 14zqwoy). The parts stay the tabset's own children, so what opens a tab, keeps
# it in the URL and answers the keyboard is the script every tabset has.

@testitem "a tabset draws its title row, sidebar and button bar from its own children" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: HTMX, Node, to_markdown_string
    html(x) = repr("text/html", x)
    two(; kw...) = tabset("Picture" => h.p("chart"), "Table" => h.p("rows"); kw...)
    # The tabset's children as `tag.class`, in document order.
    node(p) = p isa HTMXObjects._TabsetPart ? p.node : p
    parts(ts) = [string(HTMX.tag(n), ".", first(split(get(HTMX.attrs(n), :class, "-"), ' ')))
                 for n in map(node, HTMX.children(ts))]

    # Asking for nothing draws what a tabset always drew.
    plain = html(two(; id="ts"))
    @test startswith(plain, "<div id=\"ts\" class=\"tabset\"")
    @test plain == html(two(; id="ts", title=nothing, sidebar=nothing, bar=:underline))
    @test !contains(plain, "htmxo-tabset-") && !contains(plain, "aria-labelledby=\"ts-title\"")

    card = two(; id="ts", title=h.h4("Decay"), sidebar=h.aside("controls"), bar=:buttons)
    @test parts(card) == ["div.htmxo-tabset-title", "nav.-", "aside.-", "div.tab-panel", "div.tab-panel", "script.-"]
    s = html(card)
    @test contains(s, "class=\"tabset htmxo-app-layout htmxo-tabset-titled htmxo-tabset-buttons\"")
    @test contains(s, "<div id=\"ts-title\" class=\"htmxo-tabset-title\"><h4>Decay</h4></div>")
    # Each alone.
    @test parts(two(; title=h.h4("T"))) == ["div.htmxo-tabset-title", "nav.-", "div.tab-panel", "div.tab-panel", "script.-"]
    @test contains(html(two(; title=h.h4("T"))), "class=\"tabset htmxo-tabset-titled\"")
    @test contains(html(two(; bar=:buttons)), "class=\"tabset htmxo-tabset-buttons\"")
    @test contains(html(two(; sidebar=h.aside("c"))), "class=\"tabset htmxo-app-layout\"")
    # The layout places an <aside>; other content is put in one.
    @test contains(html(two(; sidebar=h.form("c"))), "<aside><form>c</form></aside>")
    @test contains(html(two(; sidebar="c")), "<aside>c</aside>")
    @test count("<aside", html(two(; sidebar=h.aside("c"; id="own")))) == 1
    @test_throws "`bar` is :underline or :buttons, not :pills" two(; bar=:pills)

    # The title names the tab bar, unless `label` does.
    @test contains(s, "<ul role=\"tablist\" aria-labelledby=\"ts-title\">")
    labelled = html(two(; id="ts", title=h.h4("Decay"), label="View"))
    @test contains(labelled, "<ul role=\"tablist\" aria-label=\"View\">")

    # Cards that differ only in their title have ids of their own; the sidebar
    # and the look leave the id alone.
    id(ts) = match(r"^<div id=\"([^\"]+)\"", html(ts))[1]
    @test id(two(; title=h.h4("A"))) != id(two(; title=h.h4("B")))
    @test id(two(; title=h.h4("A"))) == id(two(; title=h.h4("A"), sidebar=h.aside("c"), bar=:buttons))
    @test id(two()) == id(two(; sidebar=h.aside("c"), bar=:buttons))

    # Read as Markdown: the title once, then the controls, then every tab.
    md = to_markdown_string(card)
    at(x) = first(findfirst(x, md))
    @test count("Decay", md) == 1 && contains(md, "#### Decay")
    @test at("Decay") < at("controls") < at("**Picture**") < at("**Table**")

    # A static export keeps the row and the tabs' own opener.
    exported = html(static_transform(htmx(card), StaticExport()))
    @test contains(exported, "htmxo-tabset-titled htmxo-tabset-buttons") && contains(exported, "aria-controls=\"ts-tab-2\"")

    # Unlayered, as the underline bar's rules are: Pico's nav and heading rules
    # beat every layered one.
    css = repr("text/html", tabset_styles())
    @test contains(css, ".tabset.htmxo-tabset-titled {") && contains(css, ".tabset.htmxo-tabset-buttons > nav > ul > li > a {")
    @test !contains(css, "@layer")
end

@testitem "a tabset's title row holds its buttons at every width, in a real browser" setup=[HTMXOTestImports, TabsetBrowser] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using Sockets
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        cdp = parentmodule(Browser).call

        controls = h.aside(h.label("Level ", h.input(; type="range", id="level")), h.button("Reset"; type="button"))
        wide = h.p("A result as wide as its column. "^12)
        many = ["Tab number $i" => h.p("panel $i") for i in 1:8]
        body = h.main(; class="container")(
            h.article(tabset("Picture" => h.div(wide; id="result"), "Table" => h.p("rows"); id="card", names=["figure", "numbers"],
                title=h.h4("Radioactive decay, the extra trend and soil use"), sidebar=controls, bar=:buttons)),
            tabset("Picture" => wide, "Table" => h.p("rows"); id="short", url_param="short",
                title=h.h4("Short"), sidebar=h.aside("c"), bar=:buttons),
            tabset(many...; id="many", url_param="many", title=h.h4("A title beside more tabs than its row has room for"), bar=:buttons),
            tabset("A" => h.p("a"), "B" => h.p("b"); id="under", url_param="under", title=h.h4("Underlined")),
            tabset("A" => h.p("a"), "B" => h.p("b"); id="bare", url_param="bare", bar=:buttons),
            tabset("A" => h.p("a"), "B" => h.p("b"); id="side", url_param="side", sidebar=h.aside("c")),
            h.p("end"; id="end"))
        shell(pico) = repr("text/html", htmx(body; assets=:vendor, pico_version=pico,
            feedback=false, compose=false, thread=false, treebars_assets=false, preload_version=nothing))
        pico = shell(HTMXObjects._PICO_VERSION)
        pages = Dict("/" => pico, "/plain" => shell(nothing),
            "/dark" => replace(pico, "<html" => "<html data-theme=\"dark\""; count=1))
        vendorfiles()
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            haskey(pages, path) && return HTTP.Response(200, ["Content-Type" => "text/html"], pages[path])
            path == "/favicon.ico" && return HTTP.Response(204)
            startswith(path, "/vendor/") && return dispatch(:GET, req.target; headers=collect(req.headers))
            HTTP.Response(404)
        end
        base = "http://127.0.0.1:$port"

        # Where the tabset's parts stand, as `name=value` facts: `drop` is how
        # far tabs below their title stand under it, in rem, and `body` how far
        # the sidebar or the panel starts under the bar, in rem.
        PLACE = raw"""
        (id => {
            const ts = document.getElementById(id), box = e => e.getBoundingClientRect();
            const one = s => ts.querySelector(':scope > ' + s);
            const t = one('.htmxo-tabset-title'), n = one('nav'), a = one('aside'), p = one('.tab-panel:not(.u-hidden)');
            const T = t && box(t), N = box(n), A = a && box(a), P = box(p), W = box(ts);
            const near = (x, y) => Math.abs(x - y) <= 1.5;
            const rem = px => (Math.round(px / parseFloat(getComputedStyle(document.documentElement).fontSize) * 100) / 100).toFixed(2);
            const first = box(n.querySelector('li:first-child')), last = box(n.querySelector('li:last-child'));
            const row = T ? (N.top < T.bottom && T.top < N.bottom) : 'none';
            return [
                'row=' + row,
                'middle=' + (T ? near(T.top + T.bottom, N.top + N.bottom) : 'none'),
                'right=' + near(last.right, W.right),
                'left=' + near(first.left, W.left),
                'drop=' + (row === false ? rem(N.top - T.bottom) : 'none'),
                'body=' + rem(Math.min(P.top, A ? A.top : Infinity) - N.bottom),
                'below=' + (P.top >= Math.max(N.bottom, T ? T.bottom : 0) - 0.5),
                'aside=' + (!A ? 'none' : A.top < N.bottom - 0.5 ? 'over' : A.right <= P.left + 0.5 ? 'left' : A.bottom <= P.top + 0.5 ? 'above' : 'mixed'),
                'fits=' + (ts.scrollWidth <= ts.clientWidth + 1),
            ].join(' ');
        })
        """
        place(b, id) = evaluate(b, "$PLACE('$id')")
        # How the open and the other button look: filled in the text color and
        # legible, the other outlined on nothing; never Pico's blue.
        LOOK = raw"""
        (id => {
            const ts = document.getElementById(id), css = e => getComputedStyle(e);
            const open = ts.querySelector('a.contrast'), other = ts.querySelector('a.secondary');
            const probe = document.createElement('i');
            probe.style.color = 'var(--pico-primary, rgb(1, 2, 3))'; document.body.appendChild(probe);
            const blue = css(probe).color; probe.remove();
            const lum = c => { const v = c.match(/[0-9.]+/g).map(Number); return (v[0] * 299 + v[1] * 587 + v[2] * 114) / 1000; };
            const clear = 'rgba(0, 0, 0, 0)';
            return [
                'filled=' + (css(open).backgroundColor !== clear && css(open).backgroundColor !== blue),
                'legible=' + (Math.abs(lum(css(open).color) - lum(css(open).backgroundColor)) > 150),
                'outlined=' + (css(other).backgroundColor === clear && css(other).borderTopWidth === '1px' && css(other).borderTopColor === css(other).color),
                'height=' + (open.getBoundingClientRect().height <= 36),
                'rule=' + css(ts.querySelector('nav')).boxShadow,
            ].join(' ');
        })
        """
        look(b, id) = evaluate(b, "$LOOK('$id')")
        function emulate(b; width, height=900, mobile=false)
            cdp(b, "Emulation.setDeviceMetricsOverride",
                "{\"width\":$width,\"height\":$height,\"deviceScaleFactor\":1,\"mobile\":$mobile}")
            cdp(b, "Emulation.setTouchEmulationEnabled", "{\"enabled\":$mobile,\"maxTouchPoints\":$(mobile ? 5 : 1)}")
        end

        mktempdir() do profile
            cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --hide-scrollbars --window-size=1400,900 --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`
            process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
            try
                active = joinpath(profile, "DevToolsActivePort")
                @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                debug_port = strip(first(readlines(active)))
                targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                    b = Browser(ws, Ref(0))
                    # In the title's row the tabs end at its right; below it they
                    # start at its left, 0.4rem under the title, as a heading row
                    # that wraps (`justify-content: space-between`, a 0.4rem row
                    # gap) does. The sidebar and the panel start 0.2rem under the
                    # bar either way (snag titled-tabset-ke-ece9191a).
                    inrow = "row=true middle=true right=true left=false drop=none body=0.20 below=true"
                    under = "row=false middle=false right=false left=true drop=0.40 body=0.20 below=true"
                    for path in ("/", "/dark", "/plain")
                        emulate(b; width=1400)
                        @test open_page(b, base * path; ready="window.htmxoTabset")
                        @testset "$path" begin
                            @test place(b, "card") == "$inrow aside=left fits=true"
                            # A short title, its tabs and a narrow sidebar would fit one
                            # line together; the sidebar still starts the next.
                            @test place(b, "short") == "$inrow aside=left fits=true"
                            @test place(b, "under") == "$inrow aside=none fits=true"
                            # Without a title the bar stands over the sidebar and the panel.
                            @test startswith(place(b, "side"), "row=none middle=none right=false left=true drop=none body=0.00 below=true aside=left")
                            @test look(b, "card") == "filled=true legible=true outlined=true height=true rule=none"
                            @test look(b, "bare") == "filled=true legible=true outlined=true height=true rule=none"
                            # A tabset is one part of a page: not as tall as the window.
                            @test evaluate(b, "String(document.getElementById('side').offsetHeight < 300)") == "true"
                            emulate(b; width=390)
                            @test place(b, "card") == "$under aside=above fits=true"
                            @test startswith(place(b, "many"), "row=false")
                            @test endswith(place(b, "many"), "fits=true")
                        end
                    end

                    # The tabs open and keep their place as every tabset's do.
                    emulate(b; width=1400)
                    @test open_page(b, "$base/?tab=numbers"; ready="window.htmxoTabset")
                    selected() = evaluate(b, "document.querySelector('#card > nav [aria-selected=true]').id")
                    shown() = evaluate(b, "document.querySelector('#card > .tab-panel:not(.u-hidden)').id")
                    @test (selected(), shown()) == ("card-tablink-2", "card-tab-2")
                    x, y = parse.(Int, split(evaluate(b, "(() => { const r = document.getElementById('card-tablink-1').getBoundingClientRect(); return Math.round(r.left + r.width / 2) + ' ' + Math.round(r.top + r.height / 2); })()")))
                    mouse_click(b, x, y)
                    @test (selected(), shown()) == ("card-tablink-1", "card-tab-1")
                    @test evaluate(b, "location.search") == "?tab=figure"
                    press(b, "ArrowRight")
                    @test focused(b) == "card-tablink-2" && selected() == "card-tablink-1"
                    @test evaluate(b, "getComputedStyle(document.activeElement).outlineStyle + ' ' + getComputedStyle(document.activeElement).outlineWidth") == "solid 2px"
                    press(b, "Enter")
                    @test (selected(), shown()) == ("card-tablink-2", "card-tab-2")
                    @test evaluate(b, "location.search") == "?tab=numbers"
                    # Tab goes on from the tabs to the controls, as they are read.
                    evaluate(b, "document.getElementById('card-tablink-2').focus(); ''")
                    press(b, "Tab")
                    @test focused(b) == "level"

                    # On a phone each button is a finger's target, and a bar too wide
                    # for the screen swipes in one row below its title.
                    emulate(b; width=390, height=844, mobile=true)
                    @test open_page(b, "$base/"; ready="window.htmxoTabset")
                    target_size = raw"(id => Array.from(document.querySelectorAll('#' + id + ' > nav [role=tab]')).every(a => a.offsetWidth >= 44 && a.offsetHeight >= 44))"
                    @test evaluate(b, "String($target_size('card'))") == "true"
                    @test place(b, "card") == "$under aside=above fits=true"
                    @test evaluate(b, "(() => { const ul = document.querySelector('#many > nav > ul'); return new Set(Array.from(ul.children).map(li => Math.round(li.getBoundingClientRect().top))).size + ' ' + (ul.scrollWidth > ul.clientWidth) + ' ' + (ul.getBoundingClientRect().right <= innerWidth); })()") == "1 true true"
                end
            finally
                kill(process)
                wait(process)
            end
        end
        close(server)
    end
end
