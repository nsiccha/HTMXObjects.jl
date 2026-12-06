# Phones (snag gallery-and-deck-4a9edd54, reporter Portfolio:mobile; the user's
# pick on Portfolio:mobile's decision 05kr94b). On a touch screen narrower than
# 576 px a gallery's tag chips and a card deck's group pills are one row that
# swipes sideways, each item a 44 px target, the row's current item kept in
# view and the edge it is cut at faded and marked by a 44 px button that
# scrolls the row (snag swipe-row-cut-sh-0acbadf0); the gallery's toolbar is slimmer, and
# the deck's bar holds the search box and that one row. A phone's desktop
# view, a tablet and a mouse keep the layout as it was.

@testitem "swipe rows: a gallery's and a deck's phone rules sit under one media text" tags=[:unit] begin
    using HTMXObjects
    media = HTMXObjects._SWIPE_ROW_MEDIA
    @test media == "(max-width: 575.98px) and (pointer: coarse)"
    css(x) = replace(repr("text/html", x), r"/\*.*?\*/"s => "")
    # Each `@media <media> { … }` block of `s`, with how deep in `{ }` it opens.
    function blocks(s)
        found = Tuple{String,Int}[]
        i = firstindex(s)
        while (at = findnext("@media $media {", s, i)) !== nothing
            depth, j = 0, first(at)
            while true
                c = codeunit(s, j)
                c == UInt8('{') && (depth += 1)
                c == UInt8('}') && (depth -= 1; depth == 0 && break)
                j += 1
            end
            before = s[1:prevind(s, first(at))]
            push!(found, (s[first(at):j], count(==('{'), before) - count(==('}'), before)))
            i = j + 1
        end
        found
    end
    cuts(block, row) = all(occursin("$row[data-htmxo-swipe-cut=\"$side\"]", block) for side in ("left", "right", "both"))

    # The gallery: a slimmer toolbar that keeps its place, one swiping row of
    # 44 px chips, by padding and not larger text. Elsewhere the row wraps.
    gallery = css(htmxo_gallery_styles())
    gb = blocks(gallery)
    @test length(gb) == 1 && gb[1][2] == 0
    g = gb[1][1]
    @test occursin(r"\.htmxo-gallery-toolbar > input\[type=\"search\"\] \{ height: 44px; margin: 0; \}", g)
    @test !occursin("position", g)
    row = ".htmxo-gallery section > [data-role=\"tag-filters\"]"
    @test occursin(Regex("\\Q$row\\E \\{[^}]*flex-wrap: nowrap;[^}]*overflow-x: auto;"), g)
    @test occursin(Regex("\\Q$row > button\\E \\{[^}]*flex: none;[^}]*min-height: 44px;[^}]*white-space: nowrap;"), g)
    # The cut edge's fade and button are the runtime's own style, below.
    @test !occursin("data-htmxo-swipe-cut", g)
    @test !occursin("font-size", g)
    @test occursin(Regex("\\Q$row\\E \\{[^}]*flex-wrap: wrap;"), gallery[1:first(findfirst("@media $media", gallery))])

    # The deck: its bar's padding inside its layer, as the bar's layout is; the
    # search box and the group pills unlayered, as Pico's inputs and labels
    # are. A long list of groups (`.htmxo-choice-list`) is left as it is.
    deck = css(card_deck_styles())
    db = blocks(deck)
    @test length(db) == 2
    @test db[1][2] == 1 && occursin(".htmxo-deck-bar { padding: .25rem 0; }", db[1][1])
    @test db[2][2] == 0
    d = db[2][1]
    @test occursin(".htmxo-deck-bar .htmxo-deck-search { height: 44px; }", d)
    pills = ".htmxo-deck-groups > fieldset:not([role], .htmxo-choice-list)"
    @test occursin(Regex("\\Q$pills\\E \\{[^}]*display: flex; flex-wrap: nowrap;[^}]*overflow-x: auto;"), d)
    @test occursin(Regex("\\Q.htmxo-deck-groups > fieldset:not([role]) > label:has(> input[type=\"radio\"])\\E \\{[^}]*min-height: 44px;[^}]*white-space: nowrap;"), d)
    @test !occursin("data-htmxo-swipe-cut", d)
    @test !occursin("font-size", d)

    # The rows' own style, one for every component: under the same media text
    # each cut edge fades, clear of the 44 px button's chevron (transparent
    # from 28 px in, opaque from 68 px), and the button sits over that edge,
    # in the row's parent made a containing block. Elsewhere no button shows.
    style = HTMXObjects._SWIPE_ROW_STYLE
    sb = blocks(style)
    @test length(sb) == 1 && sb[1][2] == 0
    s = sb[1][1]
    @test cuts(s, "[data-htmxo-swipe-row]")
    @test occursin("#000 calc(100% - 68px), transparent calc(100% - 28px)", s)
    @test occursin("[data-htmxo-swipe-host] { position: relative; }", s)
    @test occursin(r"\.htmxo-swipe-cue:not\(\[hidden\]\) \{[^}]*position: absolute;[^}]*width: 44px;", s)
    @test occursin(".htmxo-swipe-cue { display: none; }", style[1:first(findfirst("@media", style))])

    # One runtime, carried by both scripts, installs once, measures under the
    # same media text, and moves a row sideways only: `scrollIntoView` would
    # move the page.
    runtime = HTMXObjects._SWIPE_ROW_SCRIPT
    @test occursin("matchMedia('$media')", runtime) && occursin("if (window.htmxoSwipeRow) return;", runtime)
    # It installs the rows' style, and keeps an item it scrolls into view
    # clear of a cut edge's fade and button.
    @test occursin("style.textContent = $(HTMXObjects.JSON.json(style));", runtime)
    @test occursin("var EDGE = 68;", runtime)
    @test !occursin("scrollIntoView", runtime)
    gs, ds = gallery_controls_script(), repr("text/html", card_deck_script())
    @test count(runtime, gs) == 1 && count(runtime, ds) == 1
    @test occursin("window.htmxoSwipeRow(group, '[aria-pressed=\"true\"]')", gs)
    @test occursin("window.htmxoSwipeRow(pills(deck), 'input:checked')", ds)
end

@testitem "on a phone a gallery's chips and a deck's pills swipe in one row; a desktop view and a mouse keep them" setup=[HTMXOTestImports, TabsetBrowser] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using Sockets
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        cdp = parentmodule(Browser).call
        media = HTMXObjects._SWIPE_ROW_MEDIA

        # A gallery section with 18 tags, some of them long, and a glossary of
        # nine topics, collapsed below the gallery as on the reporter's page.
        dir = mktempdir()
        tags = ["bayes", "stan", "hierarchical-models", "pharmacokinetics", "dose-finding", "survival",
                "gaussian-processes", "spatial", "time-series", "clinical-trials", "soil-carbon", "electricity",
                "sensing", "astronomy", "software", "sampling", "evaluation", "monitoring"]
        mkpath(joinpath(dir, "examples"))
        for (k, t) in enumerate(tags)
            # Zero-padded, so the files, and with them the chips, come in this order.
            write(joinpath(dir, "examples", "e$(lpad(k, 2, '0')).jl"), "# title: Example $k\n# tags: $t\n\n$k\n")
        end
        topics = ["Soil carbon", "Statistics and Bayesian modelling", "Sampling and computation",
                  "Drugs and clinical trials", "Monitoring and environment", "Electricity markets",
                  "Sensing and detection", "Gaussian processes", "Astronomy"]
        G = Glossary([topic => [GlossaryTerm("$topic $k", "Definition $k of $topic.") for k in 1:3] for topic in topics];
                     title="Glossary")
        body = h.main(; class="container")(
            h.h1("Examples"),
            # As on the reporter's page: a search box alone in the toolbar.
            gallery_grid(Gallery(dir).items; tag_filters=true, pagination=false),
            h.div(; style="height: 1500px"),
            glossary_section(G),
            h.div(; style="height: 2500px"))
        page = repr("text/html", htmx(body; assets=:vendor, pico_version=HTMXObjects._PICO_VERSION,
            feedback=false, compose=false, thread=false, treebars_assets=false, preload_version=nothing))
        # The control: the same page without the phone rules.
        function unphoned(s)
            parts, i = String[], firstindex(s)
            while (at = findnext("@media $media {", s, i)) !== nothing
                push!(parts, s[i:prevind(s, first(at))])
                depth, j = 0, first(at)
                while true
                    c = codeunit(s, j)
                    c == UInt8('{') && (depth += 1)
                    c == UInt8('}') && (depth -= 1; depth == 0 && break)
                    j += 1
                end
                i = j + 1
            end
            join(push!(parts, s[i:end]))
        end
        control = unphoned(page)
        # The gallery's block, the deck's two, and the tab bar's, which every
        # `htmx()` page carries in `tabset_styles` (snag used-htmxobjects-1608a157);
        # and the rows' own style, once in each copy of the runtime the page
        # carries (it installs once).
        runtimes = count(HTMXObjects._SWIPE_ROW_SCRIPT, page)
        @test runtimes >= 1
        @test count("@media $media {", page) == 4 + runtimes && !occursin("@media $media {", control)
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

        # Opens the glossary, so its bar has a size, and answers `name=value`
        # facts about the two rows and the two bars.
        PROBE = raw"""
        (() => {
            document.querySelector('.htmxo-glossary-disclosure').open = true;
            const tall = e => Math.round(e.getBoundingClientRect().height);
            const lines = els => new Set(els.map(e => Math.round(e.getBoundingClientRect().top))).size;
            const toolbar = document.querySelector('.htmxo-gallery-toolbar');
            const chipRow = document.querySelector('.htmxo-gallery section > [data-role=tag-filters]');
            const chips = Array.from(chipRow.querySelectorAll(':scope > button'));
            const bar = document.querySelector('.htmxo-deck-bar');
            const pillRow = document.querySelector('.htmxo-deck-groups > fieldset');
            const pills = Array.from(pillRow.querySelectorAll(':scope > label'));
            return ['coarse=' + matchMedia('(pointer: coarse)').matches,
                'toolbar=' + tall(toolbar), 'sticky=' + getComputedStyle(toolbar).position,
                'chiplines=' + lines(chips), 'chip=' + Math.min(...chips.map(tall)), 'chiprow=' + tall(chipRow),
                'chipswipes=' + (chipRow.scrollWidth > chipRow.clientWidth + 1),
                'chipcut=' + (chipRow.getAttribute('data-htmxo-swipe-cut') || 'none'),
                'bar=' + tall(bar), 'barsticky=' + getComputedStyle(bar).position,
                'pilllines=' + lines(pills), 'pill=' + Math.min(...pills.map(tall)),
                'pillswipes=' + (pillRow.scrollWidth > pillRow.clientWidth + 1),
                'pillcut=' + (pillRow.getAttribute('data-htmxo-swipe-cut') || 'none'),
                'cues=' + Array.from(document.querySelectorAll('.htmxo-swipe-cue')).filter(c => c.checkVisibility()).length].join(' ');
        })()
        """
        facts(b) = Dict(String(p[1]) => String(p[2]) for p in split.(split(evaluate(b, PROBE)), '='))
        num(f, k) = parse(Int, f[k])
        CHIPS = "document.querySelector('.htmxo-gallery section > [data-role=tag-filters]')"
        PILLS = "document.querySelector('.htmxo-deck-groups > fieldset')"
        # Whether `item` lies whole inside its row, and the row's cut edge.
        INVIEW = raw"""
        (item => { const row = item.parentElement, r = item.getBoundingClientRect(), u = row.getBoundingClientRect();
            return String(r.left >= u.left - 1 && r.right <= u.right + 1); })
        """
        cut(row) = "($row.getAttribute('data-htmxo-swipe-cut') || 'none')"
        # Brings the first wide item of `row` beyond its right edge to 100 px
        # inside it, so the edge cuts it and a finger can reach it left of the
        # edge's button; answers its id.
        CUTITEM = raw"""
        ((row, sel) => { const u = row.getBoundingClientRect();
            const item = Array.from(row.querySelectorAll(sel)).find(e => { const r = e.getBoundingClientRect(); return r.right > u.right + 1 && r.width > 110; });
            item.id = item.id || 'cut-item';
            row.scrollLeft += item.getBoundingClientRect().left - (u.right - 100);
            return item.id; })
        """
        # The button on `row`'s `side` edge: its width, whether it lies over
        # that edge, whether it is hidden from a screen reader, its place in
        # the Tab order and its chevron; `none` where it does not show. The
        # chevron comes as its code point, as `evaluate` reads plain ASCII.
        CUE = raw"""
        ((row, side) => { const c = row.parentElement.querySelector(':scope > .htmxo-swipe-cue[data-htmxo-swipe-cue=' + side + ']');
            if (!c || !c.checkVisibility()) return 'none';
            const r = c.getBoundingClientRect(), u = row.getBoundingClientRect();
            const over = Math.abs(side === 'right' ? r.right - u.right : r.left - u.left) <= 1 && Math.abs(r.top - u.top) <= 1 && Math.abs(r.height - u.height) <= 1;
            const chevron = Array.from(c.textContent).map(ch => 'U+' + ch.codePointAt(0).toString(16).toUpperCase()).join(',');
            return [Math.round(r.width), over, c.getAttribute('aria-hidden'), c.tabIndex, chevron].join(' '); })
        """
        cue(b, row, side) = evaluate(b, "$CUE($row, '$side')")
        # A 44 px button over its edge, hidden from a screen reader and out of
        # the Tab order, with a › (U+203A) on the right and a ‹ (U+2039) on
        # the left.
        RIGHT, LEFT = "44 true true -1 U+203A", "44 true true -1 U+2039"
        # Waits until `row` has stopped scrolling: a tap on a button scrolls
        # it smoothly.
        SETTLE = raw"""
        (row => new Promise(done => { let last = NaN, still = 0;
            (function tick() { if (row.scrollLeft === last) { if (++still >= 10) return done('still'); } else { last = row.scrollLeft; still = 0; } requestAnimationFrame(tick); })(); }))
        """
        settle(b, row) = evaluate(b, "$SETTLE($row)") == "still"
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
        ready = "window.htmxoSwipeRow && window.htmxoDeck && window.htmxoGlossary"
        # Brings `row` to the middle of the window and taps an item its right
        # edge cuts (`CUTITEM`); answers that item's id and the page's scroll.
        function tap_cut(b, row, sel)
            evaluate(b, "($row.scrollIntoView({block: 'center', behavior: 'instant'}), '')")
            sleep(0.3)
            id = evaluate(b, "$CUTITEM($row, '$sel')")
            sleep(0.3)
            x, y, hit = split(evaluate(b, "(() => { const e = document.getElementById('$id'), r = e.getBoundingClientRect(), x = Math.round(r.left + 16), y = Math.round(r.top + r.height / 2); return x + ' ' + y + ' ' + e.contains(document.elementFromPoint(x, y)); })()"))
            @test hit == "true"
            y0 = evaluate(b, "String(scrollY)")
            tap(b, parse(Int, x), parse(Int, y))
            id, y0
        end
        # Taps `row`'s button on its `side` edge; answers the page's scroll.
        function tap_cue(b, row, side)
            evaluate(b, "($row.scrollIntoView({block: 'center', behavior: 'instant'}), '')")
            sleep(0.3)
            x, y = split(evaluate(b, "(() => { const r = $row.parentElement.querySelector(':scope > .htmxo-swipe-cue[data-htmxo-swipe-cue=$side]').getBoundingClientRect(); return Math.round(r.left + r.width / 2) + ' ' + Math.round(r.top + r.height / 2); })()"))
            y0 = evaluate(b, "String(scrollY)")
            tap(b, parse(Int, x), parse(Int, y))
            y0
        end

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

                    # A phone (390 px, touch): a slim toolbar that still sticks,
                    # one row of 44 px chips cut on the right, and the opened
                    # glossary's bar the search box and one row of 44 px pills.
                    emulate(b; width=390, height=844, mobile=true, touch=true)
                    @test open_page(b, "$base/"; ready)
                    facts(b)
                    @test wait_for(b, "$(cut(PILLS)) === 'right'")
                    @test wait_for(b, "$(cut(CHIPS)) === 'right'")
                    f = facts(b)
                    @test f["coarse"] == "true"
                    @test num(f, "toolbar") <= 56 && f["sticky"] == "sticky"
                    @test f["chiplines"] == "1" && f["chipswipes"] == "true" && num(f, "chip") >= 44
                    @test num(f, "chiprow") <= 52
                    @test num(f, "bar") <= 116 && f["barsticky"] == "sticky"
                    @test f["pilllines"] == "1" && f["pillswipes"] == "true" && num(f, "pill") >= 44

                    # The cut edge shows a 44 px › over it, whatever lies under
                    # the cut, hidden from a screen reader and out of the Tab
                    # order; the other edge shows none.
                    @test cue(b, CHIPS, "right") == RIGHT
                    @test cue(b, CHIPS, "left") == "none"
                    @test cue(b, PILLS, "right") == RIGHT
                    # A tap on it scrolls the row towards the chips beyond,
                    # presses none, and leaves the page where it was; the row
                    # is then cut on both sides, each with its button.
                    left0 = evaluate(b, "String($CHIPS.scrollLeft)")
                    pressed0 = evaluate(b, "String(document.querySelectorAll('[aria-pressed=true]').length)")
                    y0 = tap_cue(b, CHIPS, "right")
                    @test wait_for(b, "$CHIPS.scrollLeft > $left0 + 50")
                    @test settle(b, CHIPS)
                    @test wait_for(b, "$(cut(CHIPS)) === 'both'")
                    @test cue(b, CHIPS, "left") == LEFT
                    @test cue(b, CHIPS, "right") == RIGHT
                    @test evaluate(b, "String(document.querySelectorAll('[aria-pressed=true]').length)") == pressed0
                    @test evaluate(b, "String(scrollY)") == y0
                    # The left one scrolls it back.
                    left1 = evaluate(b, "String($CHIPS.scrollLeft)")
                    tap_cue(b, CHIPS, "left")
                    @test wait_for(b, "$CHIPS.scrollLeft < $left1 - 50")
                    @test settle(b, CHIPS)

                    # A tap on a chip the row's edge cuts presses it, brings it
                    # into the row whole, and leaves the page where it was.
                    id, y0 = tap_cut(b, CHIPS, ":scope > button")
                    @test wait_for(b, "document.getElementById('$id').getAttribute('aria-pressed') === 'true'")
                    @test wait_for(b, "$INVIEW(document.getElementById('$id')) === 'true'")
                    @test evaluate(b, "String(scrollY)") == y0
                    @test wait_for(b, "$(cut(CHIPS)) === 'both'")

                    # A finger swipe moves the row, not the page; swiped to its
                    # end, the row is cut on the left only.
                    xy = split(evaluate(b, "(() => { const u = $CHIPS.getBoundingClientRect(); return Math.round(u.left + u.width * .8) + ' ' + Math.round(u.top + u.height / 2); })()"))
                    x, y = parse(Int, xy[1]), parse(Int, xy[2])
                    y1 = evaluate(b, "String(scrollY)")
                    for _ in 1:8
                        drag(b, x, y, -250)
                        sleep(0.2)
                    end
                    @test wait_for(b, "$(cut(CHIPS)) === 'left'")
                    @test cue(b, CHIPS, "right") == "none" && cue(b, CHIPS, "left") == LEFT
                    @test evaluate(b, "String(scrollY) + ',' + String(scrollX)") == "$y1,0"

                    # A page opened with the last chip pressed shows it in the row.
                    @test open_page(b, "$base/?tag.examples=$(last(tags))"; ready)
                    last_chip = "document.querySelector('[data-tag=$(last(tags))]')"
                    @test evaluate(b, "$last_chip.getAttribute('aria-pressed')") == "true"
                    @test wait_for(b, "$INVIEW($last_chip) === 'true'")
                    @test wait_for(b, "$(cut(CHIPS)) === 'left'")

                    # In the opened glossary a tap on a topic the row's edge cuts
                    # chooses it and brings it into the row whole.
                    facts(b)
                    @test wait_for(b, "$(cut(PILLS)) === 'right'")
                    id, y0 = tap_cut(b, PILLS, ":scope > label")
                    @test wait_for(b, "document.getElementById('$id').querySelector('input').checked")
                    @test wait_for(b, "$INVIEW(document.getElementById('$id')) === 'true'")
                    @test wait_for(b, "$(cut(PILLS)) !== 'right'")

                    # Turned into a phone's desktop view, the page drops its
                    # buttons with the cut.
                    @test wait_for(b, "document.querySelectorAll('.htmxo-swipe-cue:not([hidden])').length > 0")
                    emulate(b; width=980, height=900, mobile=false, touch=true)
                    @test wait_for(b, "document.querySelectorAll('.htmxo-swipe-cue:not([hidden])').length === 0")
                    @test wait_for(b, "$(cut(PILLS)) === 'none'")

                    # A phone's desktop view (980 px, touch) and a mouse at 980
                    # and 1400 px: every measured size as on the page without
                    # the phone rules, and no row is cut.
                    for (width, touch_on) in ((980, true), (980, false), (1400, false))
                        emulate(b; width, height=900, mobile=false, touch=touch_on)
                        @test open_page(b, "$base/control"; ready)
                        sleep(0.3)
                        want = facts(b)
                        @test open_page(b, "$base/"; ready)
                        sleep(0.3)
                        got = facts(b)
                        @test got["coarse"] == string(touch_on)
                        @test got == want
                        @test got["chipcut"] == "none" && got["pillcut"] == "none" && got["cues"] == "0"
                        # The rows wrap there, as they did.
                        @test num(got, "chiplines") >= 2 && got["chipswipes"] == "false"
                    end
                end
            finally
                kill(process)
                close(server)
            end
        end
    end
end
