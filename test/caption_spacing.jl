using TestItemRunner

# A caption sits on the chart or table it heads, and a titled tabset's sidebar
# and panels start just under its title row (snag i-measured-the-v-4a847598,
# reporter Portfolio:brr-caesium; design decision 0ee60qb). Pico styles
# `figure` and `figcaption` unlayered, and an unlayered rule beats every
# `@layer htmxo` one, so before: 8 px of Pico padding above and below every
# caption, a 0.5rem gap to the content, and no margin under a captioned figure.
# A heading then sat 16 px above its own chart and 9 px below the one above.

@testitem "a caption's and a titled tabset's spacing are unlayered rules" tags=[:unit] begin
    using HTMXObjects
    css = repr("text/html", caption_style())
    # The text of the `@layer htmxo { … }` block, and what follows it.
    function split_layer(css)
        from = first(findfirst("@layer htmxo {", css))
        depth = 0
        for i in eachindex(css)
            i < from && continue
            css[i] == '{' && (depth += 1)
            if css[i] == '}'
                depth -= 1
                depth == 0 && return css[from:i], css[nextind(css, i):end]
            end
        end
        error("caption_style's `@layer htmxo` block is not closed")
    end
    layered, unlayered = split_layer(css)
    @test contains(unlayered, "figure.captioned { margin: 0 0 1rem 0; }")
    @test contains(unlayered, "figcaption.caption { padding-block: 0; margin-bottom: 0.15rem; }")
    # One source for each: the layered rules state neither.
    @test !contains(layered, "figure.captioned {")
    @test !occursin(r"figcaption\.caption \{[^}]*margin", layered)
    # A compact table's caption keeps its own, stronger rule.
    tables = repr("text/html", HTMXObjects.sortable_table_styles())
    @test occursin(r"figure\.captioned:has\(> \.table-wrap > table\[data-htmxo-density=\"compact\"\]\) > figcaption\.caption \{\s*padding-block: 0; margin-bottom: \.25rem;", tables)

    tabs = repr("text/html", tabset_styles())
    @test contains(tabs, ".tabset.htmxo-tabset-titled > .tab-panel,\n.tabset.htmxo-tabset-titled:not([data-htmxo-sidebar-panel]) > aside { padding-top: 0.4rem; }")
    @test contains(tabs, ".tabset > .tab-panel {\n    padding: 1rem 0 0;\n}")
end

@testitem "a caption sits on its own figure and a titled tabset under its title, under Pico" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        # Each fact as `name=value`, lengths in rem at the page's root size,
        # rounded to 0.01 rem (0.16 px).
        driver = h.script(Raw(raw"""
            window.addEventListener('load', function() {
                const out = document.body.dataset, css = e => getComputedStyle(e), box = e => e.getBoundingClientRect();
                const rem = parseFloat(css(document.documentElement).fontSize);
                const r = px => (Math.round(px / rem * 100) / 100).toFixed(2);
                const q = s => document.querySelector(s);
                const pad = e => r(parseFloat(css(e).paddingTop)) + '/' + r(parseFloat(css(e).paddingBottom));
                const cap = id => q('#' + id + ' figcaption.caption');
                const header = id => q('#' + id + ' .caption-header');
                const body = id => q('#' + id + ' figure.captioned > :last-child');
                // Positive controls: Pico pads a plain caption, and caption_style
                // and tabset_styles are on the page.
                out.controls = [
                    'pico=' + pad(q('#plain figcaption')),
                    'flex=' + css(cap('one')).display,
                ].join(' ');
                out.chart = [
                    'pad=' + pad(cap('one')),
                    'gap=' + r(parseFloat(css(cap('one')).marginBottom)),
                    'below=' + r(parseFloat(css(q('#one figure')).marginBottom)),
                    // Its heading to its own chart, the chart above to the next heading.
                    'own=' + r(box(body('one')).top - box(header('one')).bottom),
                    'above=' + r(box(header('two')).top - box(body('one')).bottom),
                ].join(' ');
                out.table = 'pad=' + pad(cap('normal')) + ' gap=' + r(parseFloat(css(cap('normal')).marginBottom));
                out.compact = 'pad=' + pad(cap('compact')) + ' gap=' + r(parseFloat(css(cap('compact')).marginBottom));
                const top = (id, part) => r(parseFloat(css(q('#' + id + ' > ' + part)).paddingTop));
                out.tabsets = ['card', 'under', 'side'].map(id =>
                    id + '=' + top(id, '.tab-panel:not(.u-hidden)') + (q('#' + id + ' > aside') ? '/' + top(id, 'aside') : '')).join(' ');
                // A sidebar folded into a panel keeps its own padding.
                q('#card').setAttribute('data-htmxo-sidebar-panel', '');
                out.folded = top('card', 'aside');
                out.done = '1';
            });
            """))
        plot(text) = h.div(text; style="height: 80px; background: #ddd")
        data = (name=["A", "B"], value=[2.0, 1.0])
        content = h.main(; class="container")(
            h.div(; id="plain")(h.figure(h.figcaption("A plain figure"), plot("plain"))),
            h.div(; id="one")(with_caption(CaptionSpec(; title="Decay", short="the first chart"), plot("one"))),
            h.div(; id="two")(with_caption(CaptionSpec(; title="Trend"), plot("two"))),
            h.div(; id="normal")(render_table(data; caption=CaptionSpec(; title="Rows"))),
            h.div(; id="compact")(render_table(data; caption=CaptionSpec(; title="Rows"), density=:compact)),
            h.article(tabset("Picture" => plot("p"), "Table" => h.p("rows"); id="card",
                title=h.h4("Radioactive decay"), sidebar=h.aside(h.label("Level")), bar=:buttons)),
            tabset("A" => h.p("a"), "B" => h.p("b"); id="under", url_param="under", title=h.h4("Underlined")),
            tabset("A" => h.p("a"), "B" => h.p("b"); id="side", url_param="side", sidebar=h.aside("c")),
            driver)
        page_dom(width) = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing,
                feedback=false, compose=false, thread=false, treebars_assets=false)))
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --hide-scrollbars --window-size=$width,1000 --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        fact(dom, name) = match(Regex("data-$name=\"([^\"]*)\""), dom)
        for width in (1400, 390)
            @testset "$width px" begin
                dom = page_dom(width)
                @test contains(dom, "data-done=\"1\"")
                @test fact(dom, "controls")[1] == "pico=0.50/0.50 flex=flex"
                # The heading 0.15rem above its own chart, 1rem below the one above.
                @test fact(dom, "chart")[1] == "pad=0.00/0.00 gap=0.15 below=1.00 own=0.15 above=1.00"
                @test fact(dom, "table")[1] == "pad=0.00/0.00 gap=0.15"
                @test fact(dom, "compact")[1] == "pad=0.00/0.00 gap=0.25"
                # A titled tabset's panel and sidebar 0.4rem under its title row;
                # one without a title keeps 1rem under its bar.
                @test fact(dom, "tabsets")[1] == "card=0.40/0.40 under=0.40 side=1.00/1.00"
                @test fact(dom, "folded")[1] == "0.00"
            end
        end
    end
end
