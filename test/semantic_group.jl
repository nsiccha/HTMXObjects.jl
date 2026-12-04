@testitem "a semantic group is an even grid in Chrome: a short last row keeps the column width, a row shares one height" setup=[ChromeDump] tags=[:unit, :browser, :semantic] begin
    using HTMXObjects, HTTP, Sockets
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        # One line per probe: the group's width, then each item's left, top,
        # width and height relative to the group.
        driver = h.script(Raw(raw"""
        window.addEventListener('load', function() {
            const r = Math.round, out = [];
            for (const probe of document.querySelectorAll('[data-probe]')) {
                const group = probe.querySelector('.htmxo-semantic-group');
                const g = group.getBoundingClientRect();
                const items = [...group.children].map(c => c.getBoundingClientRect());
                out.push(probe.dataset.probe + ': ' + [r(g.width), ...items.flatMap(b =>
                    [r(b.left - g.left), r(b.top - g.top), r(b.width), r(b.height)])].join(' '));
            }
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = out.join('\n');
            document.body.appendChild(result);
        });
        """))
        short = "Leitfaden und Auswahl."
        long = "Das gemeinsame Bayes-Modell: Spezifikation, Stan-Programm, Diagnostik, " *
               "Ergebnisse und Prüfungen, mit mehr Text als jede andere Karte dieser Reihe."
        # The reporter's overview (snag semanticgroup-la-391da51c): five cards,
        # four to a row at 1400 px, the second with the longest text.
        five = SemanticGroup(SemanticCard("Rohdaten", short), SemanticCard("Modell", long),
            SemanticCard("Befragung", short), SemanticCard("Interviews", short),
            SemanticCard("Datenquellen", short))
        # Fewer items than fit in one row still fill it.
        pair = SemanticGroup(SemanticCard("Links", short), SemanticCard("Rechts", short))
        # An open disclosure beside a closed one: the closed one keeps its height.
        disclosures = SemanticGroup(h.details(h.summary("Offen"), h.p(long); open=true),
            h.details(h.summary("Zu"), h.p(short)))
        content = h.main(; class="container")(
            h.div(; data_probe="five")(Raw(repr("text/html", five))),
            h.div(; data_probe="pair")(Raw(repr("text/html", pair))),
            h.div(; data_probe="disclosures")(Raw(repr("text/html", disclosures))))
        page = repr("text/html", htmx(content, driver; assets=:vendor, lang="de",
            pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        rule = r"\.htmxo-semantic-group \{\n    display: grid;.*?\.htmxo-semantic-group > details \{ align-self: start; \}\n"s
        @test occursin(rule, page)
        # The control is the same page with the flex row this rule replaced.
        flexrow = """
        .htmxo-semantic-group {
            display: flex;
            flex-wrap: wrap;
            align-items: start;
            gap: var(--htmxo-semantic-group-gap, 1rem);
        }
        .htmxo-semantic-group > * {
            flex: 1 1 var(--htmxo-semantic-group-min, 20rem);
            min-width: 0;
            container-type: inline-size;
            contain-intrinsic-inline-size: var(--htmxo-semantic-group-min, 20rem);
        }
        """
        control = replace(page, rule => flexrow)
        # And the page with only the disclosure exception removed.
        nodetails = replace(page, ".htmxo-semantic-group > details { align-self: start; }\n" => "")
        @test control != page && nodetails != page
        pages = Dict("/" => page, "/control" => control, "/nodetails" => nodetails,
            "/vendor/pico.min.css" => read(HTMXObjects._vendor_file(:pico), String))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            haskey(pages, path) || return HTTP.Response(404)
            HTTP.Response(200, ["Content-Type" => endswith(path, ".css") ? "text/css" : "text/html"], pages[path])
        end
        # Each probe: the group's width and one (left, top, width, height) per item.
        measure(path) = mktempdir() do profile
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --hide-scrollbars --window-size=1400,1000 --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port$path`)
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            isnothing(checks) ? Dict{String,Any}() : Dict(String(k) => begin
                v = parse.(Int, split(rest))
                (width=v[1], items=[(left=v[i], top=v[i+1], width=v[i+2], height=v[i+3]) for i in 2:4:length(v)])
            end for (k, rest) in (split(l, ": "; limit=2) for l in split(checks[1], '\n')))
        end
        try
            m = measure("/")
            cards = m["five"].items
            first_row = filter(c -> c.top == cards[1].top, cards)
            # Several columns fit, and the fifth card wraps on its own.
            @test 2 <= length(first_row) <= 4
            lone = cards[end]
            @test lone.top > cards[1].top
            # It keeps the column width and sits in the first column.
            @test abs(lone.width - cards[1].width) <= 1
            @test abs(lone.left - cards[1].left) <= 1
            @test lone.width < m["five"].width ÷ 2
            # The cards in one row share a height, the long one's.
            @test maximum(c.height for c in first_row) - minimum(c.height for c in first_row) <= 1
            # A pair fills its row.
            a, b = m["pair"].items
            @test a.top == b.top
            @test a.width + b.width >= m["pair"].width - 32
            # A closed disclosure keeps its own height beside an open one.
            opened, shut = m["disclosures"].items
            @test shut.height < opened.height - 20

            # The flex row brings the reported layout back: the lone last card
            # spans the row and the cards in a row keep their own heights.
            c = measure("/control")
            ccards = c["five"].items
            crow = filter(x -> x.top == ccards[1].top, ccards)
            @test ccards[end].width >= c["five"].width - 1
            @test maximum(x.height for x in crow) - minimum(x.height for x in crow) > 20
            # Without the exception, the closed disclosure is as tall as the open one.
            n = measure("/nodetails")
            nopened, nshut = n["disclosures"].items
            @test abs(nshut.height - nopened.height) <= 1
        finally
            close(server)
        end
    end
end
