# Phones and touch screens (snag used-htmxobjects-1608a157, reporter
# Portfolio:mobile; user design pick 1d0jya5). On a touch screen the small
# controls are targets at least 44 px tall, and on a phone a tab bar too wide
# for the screen is one row that swipes sideways, its open tab scrolled into
# view, instead of wrapping onto rows that push the panel down: the swipe-row
# runtime of a gallery's chips and a deck's pills (`swipe_row.jl`) serves it. A
# mouse keeps both as they were, and so does a phone's desktop view for the tab
# bar. A column's ⓘ keeps its size and place, and a 44 px target laid over its
# glyph takes no room, so a table's heading is the same with a finger as with
# a mouse (snag help-mark-44px-g-e892bc1c, reporter Portfolio:mobile: a 44 px
# inline box made headings 20 px higher and pushed a 13-column table out of
# its frame). The pills of a choice are such controls too (snag
# choice-pills-34p-187ea69a, reporter Portfolio:brr-caesium).

@testitem "touch targets and the swiping tab row are rules for touch screens only" tags=[:unit] begin
    using HTMXObjects
    css(x) = replace(repr("text/html", x), r"/\*.*?\*/"s => "")
    # How deep in `{ }` the text at `i` sits.
    depth(s, i) = count(==('{'), s[1:prevind(s, i)]) - count(==('}'), s[1:prevind(s, i)])

    utility = css(htmxo_utility_styles())
    at = findfirst("@media (pointer: coarse) {", utility)
    @test !isnothing(at)
    # Unlayered, as the column menu and contents rules it enlarges are, and as
    # Pico's `button`, `label` and `nav` rules are.
    @test depth(utility, first(at)) == 0
    block = match(r"@media \(pointer: coarse\) \{(.*?)\n\}"s, utility)[1]
    for selector in (".htmxo-term[data-htmxo-term-pinned] .htmxo-term-more",
                     ".htmxo-column-menu-holder > .htmxo-column-menu-toggle",
                     ".htmxo-column-menu > .htmxo-column-reset", ".htmxo-column-menu label",
                     "nav.htmxo-contents li > a", ".htmxo-column-help-glyph::before",
                     "fieldset:not([role]) > label:has(> input[type=\"radio\"])",
                     "fieldset[data-htmxo-checkbox-group] > label")
        @test occursin(selector, block)
    end
    @test count("min-height: 44px", block) == 5
    # A choice's pills keep round corners at that height, after the rules that
    # shape them for a mouse.
    @test occursin("fieldset[data-htmxo-checkbox-group] > label { box-sizing: border-box; min-height: 44px; border-radius: 22px; }", block)
    @test first(at) > first(findfirst(".htmxo-record fieldset[data-htmxo-checkbox-group] > label {", utility))
    # The ⓘ's target: a 44 px square on its glyph, out of the line's flow, at
    # the glyph's start and on its line. The mark itself keeps its mouse size.
    @test occursin(r"\.htmxo-column-help-glyph \{ position: relative; white-space: nowrap; \}", block)
    @test occursin(r"\.htmxo-column-help-glyph::before \{[^}]*position: absolute;[^}]*width: 44px; height: 44px; margin: -22px 0 0 -22px;"s, block)
    @test !occursin(".htmxo-column-help-mark", block) && !occursin("::after", block)
    # Padding, not larger text.
    @test !occursin("font-size", block)

    # The caption's buttons and its long text's toggle: the same, in
    # `caption_style`, unlayered after the rules they enlarge (snag
    # used-the-control-4dbb92a0's co-report: AlgebraOfVega's caption buttons
    # are `.caption-action`s too).
    captions = css(caption_style())
    at = findfirst("@media (pointer: coarse) {", captions)
    @test !isnothing(at) && depth(captions, first(at)) == 0
    @test first(at) > first(findfirst(".caption-actions > .caption-action { padding", captions))
    cblock = match(r"@media \(pointer: coarse\) \{(.*?)\n\}"s, captions)[1]
    @test occursin(r"\.caption-actions > \.caption-action,\s*figcaption\.caption > details\.caption-long > summary \{ min-height: 44px; \}", cblock)
    # A button stays a button: as a flex box its label's pieces lose their
    # spaces. Only a link and the toggle are made flex boxes.
    @test occursin(r"\.caption-actions > a\.caption-action,\s*figcaption\.caption > details\.caption-long > summary \{ display: inline-flex; align-items: center; \}", cblock)
    @test count("display", cblock) == 1 && !occursin("font-size", cblock)

    # The tab bar swipes where a gallery's chips and a deck's pills do, under
    # their media text; the edge the swipe-row runtime names fades and shows
    # its button by the runtime's own style (`_SWIPE_ROW_STYLE`).
    tabs = css(tabset_styles())
    media = HTMXObjects._SWIPE_ROW_MEDIA
    row = match(Regex("@media \\Q$media\\E \\{(.*)\\n\\}", "s"), tabs)
    @test !isnothing(row)
    @test occursin(r"\.tabset > nav > ul \{[^}]*flex-wrap: nowrap;[^}]*overflow-x: auto;"s, row[1])
    @test occursin(r"\.tabset > nav > ul > li > a \{[^}]*white-space: nowrap;"s, row[1])
    @test !occursin("data-htmxo-swipe-cut", row[1])
    # Elsewhere the bar wraps, as before.
    @test occursin(r"\.tabset > nav > ul \{[^}]*flex-wrap: wrap;"s, tabs[1:first(findfirst("@media", tabs))])
    # The script carries the one runtime, which installs once, and hands it
    # each tab bar with its open tab; neither moves the page (`scrollIntoView`).
    script = repr("text/html", tabset_script())
    @test count(HTMXObjects._SWIPE_ROW_SCRIPT, script) == 1
    @test occursin("window.htmxoSwipeRow(ts.querySelector(':scope > nav > ul'), '[role=tab][aria-selected=\"true\"]')", script)
    @test !occursin("scrollIntoView", script)
end

@testitem "on a phone the tab bar swipes in one row and the small controls are 44 px; a mouse keeps both" setup=[HTMXOTestImports, TabsetBrowser] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using Sockets
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        cdp = parentmodule(Browser).call

        G = Glossary([GlossaryTerm("biomarker", "A measured quantity that follows the effect of a drug.")])
        choice = ["level" => "Network level", "slope" => "Network extra slope", "long" => "Ploughed-soil slope difference"]
        soils = (; options=[(; value="a", label="Sand"), (; value="b", label="Clay")])
        rows = [h.tr(h.td("Historical population PK/PD"), h.td("1.008"), h.td("480"), h.td("945"), h.td("0"))]
        inner = tabset("Calibrated lot" => h.p("c"), "New lot with standards" => h.p("n"),
                       "New lot without standards" => h.p("w"); id="inner", url_param=nothing)
        body = h.main(; class="container")(
            link_terms(h.p("A biomarker responds to a dose."; id="prose"), G),
            numbered(contents(), SemanticSection("Purpose", h.p("p")), SemanticSection("Results", h.p("r"))),
            render_table((Dose=[1, 2], Response=[3, 4]); id="doses",
                caption=CaptionSpec(; title="Doses", short="per arm", long="Each arm received two doses.")),
            # AlgebraOfVega's caption actions: its Export button, a label in
            # pieces, and its download link.
            with_caption(CaptionSpec(; title="Response"), h.p("chart");
                actions=(h.button("⬇ ", h.span("Export"), " ▾"; type="button", class="outline caption-action"),
                         h.a("Data"; href="#", role="button", class="outline caption-action")), id="fig-response"),
            sortable_table(["Run", "Max R-hat", "Min bulk ESS", "Min tail ESS",
                            ColumnSpec("Divergences"; help="A move of the sampler that failed numerically.")], rows; id="diag"),
            # A choice's pills: of one option, of several, the smaller ones of
            # a record's card, and the switch between a deck's views.
            h.div(; id="one")(radio_group("prior", choice; label="Declared prior", value="level")),
            h.div(; id="several")(HTMXObjects._semantic_checkboxes(:soils, "Soils", soils, ["a"])),
            h.div(; id="record", class="htmxo-record")(radio_group("rows.1.prior", choice; label="Prior", value="level"),
                HTMXObjects._semantic_checkboxes("rows.1.soils", "Soils", soils, ["a"])),
            card_deck([("a", "Group A", h.p("a")), ("b", "Group B", h.p("b"))]; id="deck"),
            h.div(; style="height: 1200px"),
            tabset("Four spots + references" => h.p("one"), "One assay spot and references" => inner,
                   "Four assay spots" => h.p("three"), "Asymmetric response" => h.p("four"),
                   "Decreasing response" => h.p("five"), "Wider concentration prior" => h.p("six"); id="designs"),
            h.div(; style="height: 2000px"))
        page = repr("text/html", htmx(body; assets=:vendor, pico_version=HTMXObjects._PICO_VERSION,
            feedback=false, compose=false, thread=false, treebars_assets=false, preload_version=nothing))
        # The control: the same page without the rule blocks for touch (the
        # shared controls', the captions' and a button tab bar's targets, and
        # the tab bar's own swipe rules, not a deck's).
        coarse = r"\n@media \(pointer: coarse\) \{.*?\n\}"s
        swipe = match(Regex("\\n@media \\Q$(HTMXObjects._SWIPE_ROW_MEDIA)\\E \\{\\n    \\.tabset > nav > ul \\{.*?\\n\\}", "s"), page).match
        control = replace(page, coarse => "", swipe => "")
        @test count("@media (pointer: coarse) {", page) == 3 && occursin(swipe, page)
        @test !occursin("@media (pointer: coarse) {", control) && !occursin(swipe, control)
        vendorfiles()
        pages = Dict("/" => page, "/control" => control)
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

        # One line of `name=value` facts about the page as it is shown. The column
        # menu is opened as a reader opens it: its button fills in one row per
        # column. (`evaluate` joins the lines: no `//` comments in the script.)
        PROBE = raw"""
        (() => {
            const box = e => e ? Math.round(e.getBoundingClientRect().width) + 'x' + Math.round(e.getBoundingClientRect().height) : 'none';
            const tall = s => { const e = document.querySelector(s); return e ? Math.round(e.getBoundingClientRect().height) : -1; };
            const middle = s => { const e = document.querySelector(s), r = document.createRange(); r.selectNodeContents(e);
                const t = r.getBoundingClientRect(), b = e.getBoundingClientRect(); return Math.abs(t.top + t.bottom - b.top - b.bottom) <= 4; };
            const ul = document.querySelector('#designs > nav > ul');
            const lines = new Set(Array.from(ul.children).map(li => Math.round(li.getBoundingClientRect().top))).size;
            const term = document.querySelector('#prose .htmxo-term');
            term.setAttribute('data-htmxo-term-pinned', ''); term.setAttribute('data-htmxo-term-open', '');
            const more = tall('#prose .htmxo-term-more');
            term.removeAttribute('data-htmxo-term-pinned'); term.removeAttribute('data-htmxo-term-open');
            const toggle = document.querySelector('.htmxo-column-menu-toggle');
            htmxoColumnMenu(toggle);
            const row = tall('.htmxo-column-menu label'), reset = tall('.htmxo-column-menu > .htmxo-column-reset');
            htmxoColumnMenu(toggle);
            const mark = document.querySelector('.htmxo-column-help-mark');
            /* Every pill of a choice: the lowest one's height; and over all of them, round ends, the text in the middle, the widths. */
            const pills = s => Array.from(document.querySelectorAll(s + ' fieldset > label'));
            const low = s => Math.min(...pills(s).map(e => Math.round(e.getBoundingClientRect().height)));
            const all = ['#one', '#several', '#record', '#deck .htmxo-deck-views'].flatMap(pills);
            const centred = e => { const r = document.createRange(); r.selectNode(Array.from(e.childNodes).find(n => n.nodeType === 3));
                const t = r.getBoundingClientRect(), b = e.getBoundingClientRect(); return Math.abs(t.top + t.bottom - b.top - b.bottom) <= 4; };
            return ['one=' + low('#one'), 'several=' + low('#several'), 'record=' + low('#record'), 'views=' + low('#deck .htmxo-deck-views'),
                'round=' + all.every(e => 2 * parseFloat(getComputedStyle(e).borderTopLeftRadius) >= e.getBoundingClientRect().height - .5),
                'centred=' + all.every(centred), 'pillw=' + all.map(e => e.getBoundingClientRect().width.toFixed(1)).join(','),
                'coarse=' + matchMedia('(pointer: coarse)').matches, 'lines=' + lines,
                'swipes=' + (ul.scrollWidth > ul.clientWidth + 1), 'cut=' + (ul.getAttribute('data-htmxo-swipe-cut') || 'none'),
                'more=' + more, 'toggle=' + tall('.htmxo-column-menu-toggle'), 'row=' + row, 'reset=' + reset,
                'contents=' + tall('nav.htmxo-contents li > a'), 'csv=' + tall('#tbl-doses .caption-actions > .caption-action'),
                'long=' + tall('#tbl-doses figcaption.caption > details.caption-long > summary'),
                'export=' + tall('#fig-response button.caption-action'), 'link=' + tall('#fig-response a.caption-action'),
                'exportw=' + document.querySelector('#fig-response button.caption-action').getBoundingClientRect().width.toFixed(1),
                'mid=' + ['#fig-response button.caption-action', '#fig-response a.caption-action', '#tbl-doses details.caption-long > summary'].every(middle),
                'mark=' + box(mark) + '/' + mark.getClientRects().length].join(' ');
        })()
        """
        # The explained column's table (`id` names its body) as it is laid out: its size and each
        # heading cell's, how wide its scrolling frame scrolls, and which of the
        # points 20 px above, below, left and right of the ⓘ's centre a tap
        # sends to the ⓘ (`hits`), of those inside the frame (`inside`), and a
        # point 20 px beside it on its line (`tap`), where its open box never lies.
        # `sweep`: a copy of the explained heading cell, alone in a fixed-layout
        # copy of its table, at every half pixel from 70 px narrower to 40 px
        # wider: the cell's height, where the glyph lies in it, and how many
        # boxes the glyph and the mark have. A heading of any width breaks
        # where a mouse's does only if these are the same.
        HEAD = raw"""
        (() => {
            const table = document.querySelector('#diag').closest('table'), mark = table.querySelector('.htmxo-column-help-mark');
            const glyph = mark.querySelector('.htmxo-column-help-glyph');
            let frame = table.parentElement;
            while (frame !== document.body && getComputedStyle(frame).overflowX === 'visible') frame = frame.parentElement;
            const size = e => { const r = e.getBoundingClientRect(); return r.width.toFixed(1) + 'x' + r.height.toFixed(1); };
            glyph.scrollIntoView({block: 'center', inline: 'nearest'});
            const g = glyph.getBoundingClientRect(), f = frame.getBoundingClientRect();
            const cx = g.left + g.width / 2, cy = g.top + g.height / 2;
            let hits = '', inside = '';
            for (const [d, dx, dy] of [['u', 0, -20], ['d', 0, 20], ['l', -20, 0], ['r', 20, 0]]) {
                const x = cx + dx, y = cy + dy;
                if (x > f.left && x < f.right && y > f.top && y < f.bottom) inside += d;
                const e = document.elementFromPoint(x, y);
                if (e && e.closest('.htmxo-column-help-mark') === mark) hits += d;
            }
            const head = [table, ...table.tHead.rows[0].cells].map(size).join(','), fw = frame.scrollWidth + '/' + frame.clientWidth;
            const th = mark.closest('th'), t = table.cloneNode(false), tr = document.createElement('tr'), c = th.cloneNode(true);
            t.removeAttribute('id'); t.style.cssText = 'position: absolute; left: 0; top: 0; table-layout: fixed';
            tr.appendChild(c); t.appendChild(document.createElement('thead')).appendChild(tr); table.parentElement.appendChild(t);
            const w0 = Math.round(th.getBoundingClientRect().width), sweep = [];
            for (let w = w0 - 70; w <= w0 + 40; w += 0.5) {
                t.style.width = w + 'px';
                const r = c.getBoundingClientRect(), gs = c.querySelector('.htmxo-column-help-glyph').getClientRects(), q = gs[gs.length - 1];
                sweep.push([w, r.height.toFixed(1), (q.left - r.left).toFixed(1), (q.top - r.top).toFixed(1), gs.length,
                    c.querySelector('.htmxo-column-help-mark').getClientRects().length].join(':'));
            }
            t.remove();
            return ['head=' + head, 'frame=' + fw, 'hits=' + (hits || '-'), 'inside=' + (inside || '-'),
                'tap=' + Math.round(inside.includes('l') ? cx - 20 : cx + 20) + ',' + Math.round(cy), 'sweep=' + sweep.join(';')].join(' ');
        })()
        """
        facts(b) = Dict(String(p[1]) => String(p[2]) for p in split.(split(evaluate(b, PROBE) * " " * evaluate(b, HEAD)), '='))
        helpopen(b) = evaluate(b, "String(document.querySelector('#diag').closest('table').querySelector('.htmxo-column-help').hasAttribute('data-htmxo-term-open'))")
        sorted(b) = evaluate(b, "String(document.querySelector('#diag').closest('table').querySelector('.htmxo-column-help').closest('th').hasAttribute('aria-sort'))")
        num(f, k) = parse(Int, f[k])
        SMALL = ("more", "toggle", "row", "reset", "contents", "csv", "long", "export", "link",
                 "one", "several", "record", "views")
        # Whether `#<id>`'s open tab lies inside its row.
        INVIEW = raw"""
        (id => { const ul = document.querySelector('#' + id + ' > nav > ul'), a = ul.querySelector('[aria-selected=true]');
            const r = a.getBoundingClientRect(), u = ul.getBoundingClientRect();
            return a.textContent + ':' + (r.left >= u.left - 1 && r.right <= u.right + 1); })
        """
        inview(b, id) = evaluate(b, "$INVIEW('$id')")
        cut(b, id) = evaluate(b, "document.querySelector('#$id > nav > ul').getAttribute('data-htmxo-swipe-cut') || 'none'")
        touch(b, type, x, y) = cdp(b, "Input.dispatchTouchEvent",
            type == "touchEnd" ? "{\"type\":\"touchEnd\",\"touchPoints\":[]}" :
            "{\"type\":\"$type\",\"touchPoints\":[{\"x\":$x,\"y\":$y}]}")
        tap(b, x, y) = (touch(b, "touchStart", x, y); touch(b, "touchEnd", 0, 0); nothing)
        function drag(b, x, y, dx)
            touch(b, "touchStart", x, y)
            for k in 1:12
                touch(b, "touchMove", x + dx * k / 12, y)
            end
            touch(b, "touchEnd", 0, 0)
            nothing
        end
        function emulate(b; width, height, mobile, touch)
            cdp(b, "Emulation.setDeviceMetricsOverride",
                "{\"width\":$width,\"height\":$height,\"deviceScaleFactor\":$(mobile ? 2 : 1),\"mobile\":$mobile}")
            cdp(b, "Emulation.setTouchEmulationEnabled", "{\"enabled\":$touch,\"maxTouchPoints\":$(touch ? 5 : 1)}")
        end
        ready = "window.htmxoTabset && window.htmxoGlossary"

        mktempdir() do profile
            cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --hide-scrollbars --window-size=1200,900 --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`
            process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
            try
                active = joinpath(profile, "DevToolsActivePort")
                @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                debug_port = strip(first(readlines(active)))
                targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                    b = Browser(ws, Ref(0))

                    # A phone (390 px, touch): one swiping row, cut on the right
                    # where more tabs lie, and every small control 44 px.
                    emulate(b; width=390, height=844, mobile=true, touch=true)
                    @test open_page(b, "$base/"; ready)
                    @test wait_for(b, "document.querySelector('#designs > nav > ul').hasAttribute('data-htmxo-swipe-cut')")
                    f = facts(b)
                    @test f["coarse"] == "true"
                    @test f["lines"] == "1" && f["swipes"] == "true" && f["cut"] == "right"
                    for k in SMALL
                        @test num(f, k) >= 44
                    end
                    # A finger 20 px from the ⓘ, in every direction inside the
                    # table's frame, reaches it. A tap 20 px beside the glyph
                    # opens its help and does not sort the column; a second
                    # one there closes it.
                    @test f["hits"] == f["inside"] && length(f["inside"]) >= 3
                    xy = parse.(Int, split(f["tap"], ','))
                    @test helpopen(b) == "false"
                    tap(b, xy[1], xy[2])
                    @test wait_for(b, "document.querySelector('#diag').closest('table').querySelector('.htmxo-column-help').hasAttribute('data-htmxo-term-open')")
                    @test sorted(b) == "false"
                    tap(b, xy[1], xy[2])
                    @test wait_for(b, "!document.querySelector('#diag').closest('table').querySelector('.htmxo-column-help').hasAttribute('data-htmxo-term-open')")
                    @test sorted(b) == "false"
                    # Each caption control's label stays in its middle, as each
                    # pill's does between its round ends.
                    @test f["mid"] == "true" && f["centred"] == "true" && f["round"] == "true"
                    # The bar's cut edge shows its 44 px › (snag
                    # swipe-row-cut-sh-0acbadf0); a tap on it scrolls the bar,
                    # opens no tab and leaves the page where it was.
                    CUE = "document.querySelector('#designs > nav > .htmxo-swipe-cue[data-htmxo-swipe-cue=right]')"
                    @test evaluate(b, "(() => { const c = $CUE.getBoundingClientRect(), u = document.querySelector('#designs > nav > ul').getBoundingClientRect(); return String(Math.round(c.width) === 44 && Math.abs(c.right - u.right) <= 1 && Math.abs(c.height - u.height) <= 1); })()") == "true"
                    yc = evaluate(b, "(document.querySelector('#designs').scrollIntoView({block: 'center', behavior: 'instant'}), String(scrollY))")
                    sleep(0.3)
                    xy = split(evaluate(b, "(() => { const c = $CUE.getBoundingClientRect(); return Math.round(c.left + c.width / 2) + ' ' + Math.round(c.top + c.height / 2); })()"))
                    tap(b, parse(Int, xy[1]), parse(Int, xy[2]))
                    @test wait_for(b, "document.querySelector('#designs > nav > ul').scrollLeft > 50")
                    # The bar is put back only once that smooth scroll has
                    # ended: Chrome lands a bar set while it runs part way along.
                    @test evaluate(b, raw"""(row => new Promise(done => { let last = NaN, still = 0;
                        (function tick() { if (row.scrollLeft === last) { if (++still >= 10) return done('still'); } else { last = row.scrollLeft; still = 0; } requestAnimationFrame(tick); })(); }))(document.querySelector('#designs > nav > ul'))""") == "still"
                    @test evaluate(b, "document.querySelector('#designs [aria-selected=true]').id") == "designs-tablink-1"
                    @test evaluate(b, "String(scrollY)") == yc
                    @test evaluate(b, "location.search") == ""
                    evaluate(b, "(document.querySelector('#designs > nav > ul').scrollLeft = 0, '')")
                    @test wait_for(b, "document.querySelector('#designs > nav > ul').getAttribute('data-htmxo-swipe-cut') === 'right'")

                    # A tap on the half-shown second tab opens it, brings it into
                    # the row, and leaves the page where it was. Its panel's own
                    # tab bar, hidden until now, is fitted as it shows.
                    @test cut(b, "inner") == "none"
                    y0 = evaluate(b, "(document.querySelector('#designs').scrollIntoView({block: 'center', behavior: 'instant'}), String(scrollY))")
                    at = split(evaluate(b, raw"(() => { const r = document.querySelector('#designs-tablink-2').getBoundingClientRect(), u = document.querySelector('#designs > nav > ul').getBoundingClientRect(); return Math.round(Math.min(r.left + 20, u.right - 54)) + ' ' + Math.round(r.top + r.height / 2); })()"))
                    @test inview(b, "designs") == "Four spots + references:true"
                    @test startswith(evaluate(b, "document.querySelector('#designs-tablink-2').getBoundingClientRect().right > document.querySelector('#designs > nav > ul').getBoundingClientRect().right ? 'cut' : 'whole'"), "cut")
                    tap(b, parse(Int, at[1]), parse(Int, at[2]))
                    @test wait_for(b, "document.querySelector('#designs-tablink-2').getAttribute('aria-selected') === 'true'")
                    @test wait_for(b, "$INVIEW('designs').endsWith(':true')")
                    @test evaluate(b, "String(scrollY)") == y0
                    @test evaluate(b, "location.search") == "?tab=one-assay-spot-and-references"
                    @test wait_for(b, "document.querySelector('#inner > nav > ul').getAttribute('data-htmxo-swipe-cut') === 'right'")
                    @test cut(b, "designs") == "both"

                    # A finger swipe moves the row, not the page, and the cut
                    # follows: swiped to its end, the row is cut on the left only.
                    left0 = evaluate(b, "String(document.querySelector('#designs > nav > ul').scrollLeft)")
                    yx = split(evaluate(b, raw"(() => { const u = document.querySelector('#designs > nav > ul').getBoundingClientRect(); return Math.round(u.left + u.width * .8) + ' ' + Math.round(u.top + u.height / 2); })()"))
                    drag(b, parse(Int, yx[1]), parse(Int, yx[2]), -250)
                    @test wait_for(b, "document.querySelector('#designs > nav > ul').scrollLeft > $left0 + 50")
                    for _ in 1:6
                        drag(b, parse(Int, yx[1]), parse(Int, yx[2]), -250)
                        sleep(0.2)
                    end
                    @test wait_for(b, "document.querySelector('#designs > nav > ul').getAttribute('data-htmxo-swipe-cut') === 'left'")
                    @test evaluate(b, "String(scrollY) + ',' + String(scrollX)") == "$y0,0"

                    # A page opened on a far tab shows it in the row, cut on both sides.
                    @test open_page(b, "$base/?tab=decreasing-response"; ready)
                    @test wait_for(b, "$INVIEW('designs') === 'Decreasing response:true'")
                    @test wait_for(b, "document.querySelector('#designs > nav > ul').getAttribute('data-htmxo-swipe-cut') === 'both'")
                    @test evaluate(b, "String(scrollY)") == "0"

                    # The control, without the new rules: the bar wraps and the
                    # controls keep their small sizes, so the checks above are theirs.
                    @test open_page(b, "$base/control"; ready)
                    c = facts(b)
                    @test parse(Int, c["lines"]) > 1 && c["swipes"] == "false" && c["cut"] == "none"
                    for k in SMALL
                        @test 0 < num(c, k) < 44
                    end
                    # The ⓘ's target takes no room: its mark, the table, every
                    # heading cell and the frame's scroll width are as without
                    # the touch rules, where nothing 20 px away reaches it, and
                    # the heading breaks its lines as there at every width.
                    for k in ("mark", "head", "frame", "sweep")
                        @test f[k] == c[k]
                    end
                    @test c["hits"] == "-"
                    # The sweep is a real one: over its widths the glyph moves
                    # between lines and the heading changes height.
                    @test length(unique(split(r, ':')[4] for r in split(c["sweep"], ';'))) > 1
                    @test length(unique(split(r, ':')[2] for r in split(c["sweep"], ';'))) > 1
                    # Taller, not wider: the Export button keeps its label's spaces.
                    @test f["exportw"] == c["exportw"] && f["pillw"] == c["pillw"]

                    # A phone's desktop view (980 px, touch): the bar wraps as on
                    # a desktop, and the controls are 44 px for the finger.
                    emulate(b; width=980, height=1800, mobile=false, touch=true)
                    @test open_page(b, "$base/"; ready)
                    d = facts(b)
                    @test d["coarse"] == "true" && d["swipes"] == "false" && d["cut"] == "none"
                    for k in SMALL
                        @test num(d, k) >= 44
                    end
                    @test d["hits"] == d["inside"] && length(d["inside"]) >= 3

                    # A mouse, at 1400 and 980 px: nothing of the above.
                    for width in (1400, 980)
                        emulate(b; width, height=900, mobile=false, touch=false)
                        @test open_page(b, "$base/"; ready)
                        m = facts(b)
                        @test m["coarse"] == "false" && m["swipes"] == "false" && m["cut"] == "none"
                        for k in SMALL
                            @test 0 < num(m, k) < 44
                        end
                        @test m["hits"] == "-"
                        # The phone's desktop view lays the table out as a mouse does.
                        if width == 980
                            for k in ("mark", "head", "frame", "sweep")
                                @test d[k] == m[k]
                            end
                        end
                    end
                end
            finally
                kill(process)
                timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
            end
        end
        close(server)
    end
end
