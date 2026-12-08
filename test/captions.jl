using TestItemRunner

@testitem "caption markdown joins title, short, and long with em-dash" tags=[:unit] begin
    using HTMXObjects

    title, short, long = "Fig 14", "amplitude is shown separately.", "Shape only: NPDE decorrelates."

    @test HTMXObjects.to_markdown_string(render_caption(
        CaptionSpec(; title, short, long))) == "**Fig 14** — amplitude is shown separately. — Shape only: NPDE decorrelates."
    @test !contains(HTMXObjects.to_markdown_string(render_caption(
        CaptionSpec(; title, short, long))), "separately.Shape")

    # Missing tiers keep the compact caption; a missing short still separates
    # the title from a present long.
    @test HTMXObjects.to_markdown_string(render_caption(
        CaptionSpec(; title, short))) == "**Fig 14** — amplitude is shown separately."
    @test HTMXObjects.to_markdown_string(render_caption(
        CaptionSpec(; title))) == "**Fig 14**"
    @test HTMXObjects.to_markdown_string(render_caption(
        CaptionSpec(; title, long))) == "**Fig 14** — Shape only: NPDE decorrelates."

    @test HTMXObjects.to_markdown_string(render_caption(
        CaptionSpec(; title, short, long=""))) == "**Fig 14** — amplitude is shown separately."
    blank_md = HTMXObjects.to_markdown_string(render_caption(
        CaptionSpec(; title, short, long="   ")))
    @test !contains(blank_md, "— Shape")
    @test strip(blank_md) == "**Fig 14** — amplitude is shown separately."
    @test HTMXObjects.to_markdown_string(render_caption(
        CaptionSpec(; title, short, long=h.div()))) == "**Fig 14** — amplitude is shown separately."

    node_md = HTMXObjects.to_markdown_string(render_caption(CaptionSpec(; title, short,
        long=h.div(h.p("Para one here."), h.p("Para two here.")))))
    @test contains(node_md, "separately. — Para one here.")
    @test contains(node_md, "Para one here.\n\nPara two here.")
    @test !contains(node_md, "More")

    # Figures and tables inherit the join through the shared `render_caption`.
    for node in (with_caption(CaptionSpec(; title, short, long), h.p("Figure content.")),
            render_table((dose=[1, 2], percent=[25, 75]);
                caption=CaptionSpec(; title, short, long), download=false))
        @test contains(HTMXObjects.to_markdown_string(node), "separately. — Shape only:")
    end

    # The separator is markdown-only: HTML is byte-identical to the pre-fix
    # rendering, so no consumer's app rendering changes.
    @test repr("text/html", render_caption(CaptionSpec(; title, short, long))) ==
        "<figcaption class=\"caption\"><div class=\"caption-header\">" *
        "<span><strong>Fig 14</strong> — amplitude is shown separately.</span></div>" *
        "<details class=\"caption-long\"><summary aria-label=\"More: Fig 14\">More</summary>" *
        "<div>Shape only: NPDE decorrelates.</div></details></figcaption>"

    @htmx struct CaptionTierApp
        @get caption_tier() = render_table((dose=[1, 2], percent=[25, 75]);
            caption=CaptionSpec(; title="Response", short="Synthetic results.",
                long="Crossing fractions are computed across subjects."),
            download=false)
    end
    route!(CaptionTierApp())
    response = dispatch(:GET, "/caption_tier"; headers=["Accept" => "text/markdown"])
    @test response.status == 200
    @test contains(HTMXObjects.HTTP.header(response, "Content-Type"), "text/markdown")
    @test contains(String(response.body), "Synthetic results. — Crossing fractions")
    @test !contains(String(response.body), "results.Crossing")
end

@testitem "a caption without a title shows its summary alone" tags=[:unit] begin
    using HTMXObjects

    # snag caption-empty-ti-4b05b833: `title=""` with a summary rendered an
    # empty bold and a leading " — " before the summary, in HTML and Markdown.
    short = "Plasma warfarin after one dose: measurements and fitted curves."
    html(node) = repr("text/html", node)
    markdown(node) = HTMXObjects.to_markdown_string(node)

    @test html(render_caption(CaptionSpec(; title="", short))) ==
        "<figcaption class=\"caption\"><div class=\"caption-header\">" *
        "<span>$short</span></div></figcaption>"
    @test markdown(render_caption(CaptionSpec(; title="", short))) == short
    # Whitespace is blank too, in either tier.
    @test markdown(render_caption(CaptionSpec(; title="  ", short))) == short
    @test markdown(render_caption(CaptionSpec(; title="Fig 1", short=" "))) == "**Fig 1**"

    # The long tier joins onto the summary, and opens a caption with neither.
    long = "Shape only."
    @test markdown(render_caption(CaptionSpec(; title="", short, long))) == "$short — $long"
    @test markdown(render_caption(CaptionSpec(; title="", long))) == long
    @test !contains(html(render_caption(CaptionSpec(; title="", short, long))), "<strong>")

    # Every caption entry point shares it, the figure and the table alike.
    for node in (with_caption(CaptionSpec(; title="", short), h.p("Figure content.")),
            render_table((dose=[1, 2], percent=[25, 75]);
                caption=CaptionSpec(; title="", short), download=false))
        @test !contains(html(node), "<strong></strong>")
        @test !contains(html(node), "— $short")
        @test !contains(markdown(node), "****")
        @test !contains(markdown(node), "— $short")
        @test contains(markdown(node), short)
    end
end

@testitem "a plain string is a caption with only that title" tags=[:unit] begin
    using HTMXObjects

    title = "AUC by dose"
    spec = CaptionSpec(; title)
    html(node) = repr("text/html", node)
    markdown(node) = HTMXObjects.to_markdown_string(node)
    same(a, b) = html(a) == html(b) && markdown(a) == markdown(b)

    table = (dose=[10.0, 20.0], auc=[1.5, 3.25])
    rows = [h.tr(h.td("10"), h.td("1.5"))]
    items = [(; id="a", dose="10")]
    actions = (h.button("Export"; class="caption-action"),)
    texts = caption_texts(:de)

    # Every entry point draws the same figure from the string as from its spec,
    # with the keywords that reach the caption.
    @test same(render_caption(title), render_caption(spec))
    @test same(render_caption(title; actions, texts), render_caption(spec; actions, texts))
    @test same(with_caption(title, h.p("Plot.")), with_caption(spec, h.p("Plot.")))
    @test same(with_caption(title, h.p("Plot."); actions, id="fig", texts),
        with_caption(spec, h.p("Plot."); actions, id="fig", texts))
    @test same(render_table(table; caption=title), render_table(table; caption=spec))
    @test same(sortable_table(["Dose", "AUC"], rows; download=true, caption=title),
        sortable_table(["Dose", "AUC"], rows; download=true, caption=spec))
    md_table(caption) = master_detail_table(["Dose"], items; key=r -> r.id,
        master=r -> (h.td(r.dose),), detail=r -> h.p("Detail."), caption)
    @test same(md_table(title), md_table(spec))

    # Any string type, as `CaptionSpec` itself takes.
    @test same(render_table(table; caption=SubString("  $title", 3)), render_table(table; caption=spec))

    # The figure itself, so the comparisons above cannot agree on a missing caption.
    page = html(render_table(table; sortable=true, download=true, caption=title))
    @test contains(page, "<strong>AUC by dose</strong>")
    @test occursin(r"<figure class=\"captioned\">.*caption-actions.*<table"s, page)
    @test contains(markdown(render_table(table; caption=title)), "**AUC by dose**")

    # A string is the one shorthand: other values fail at the call, not rendered as text.
    @test_throws MethodError render_table(table; caption=1)
    @test_throws MethodError with_caption(1, h.p("Plot."))
    @test_throws MethodError render_caption(1)

    @htmx struct StringCaptionApp
        @get auc() = render_table((dose=[10.0, 20.0], auc=[1.5, 3.25]);
            sortable=true, download=true, caption="AUC by dose")
    end
    route!(StringCaptionApp())
    response = dispatch(:GET, "/auc"; headers=["HX-Request" => "true"])
    @test response.status == 200
    @test contains(String(response.body), "<strong>AUC by dose</strong>")
    response = dispatch(:GET, "/auc"; headers=["Accept" => "text/markdown"])
    @test response.status == 200
    @test contains(String(response.body), "**AUC by dose**")
end

@testitem "a captioned table is named by its caption" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    table_tag(x) = match(r"<table[^>]*>", repr("text/html", x)).match
    facts = (; Name=["a"], Score=[1])
    # A <figcaption> names the figure; a screen reader lists the table by the
    # name on the <table> itself.
    @test contains(table_tag(render_table(facts; caption="Facts")), "aria-label=\"Facts\"")
    @test contains(table_tag(render_table(facts; caption=CaptionSpec(; title="Facts", short="Per region"))), "aria-label=\"Facts\"")
    @test contains(table_tag(render_table(facts; caption=CaptionSpec(; title="", short="Per region"))), "aria-label=\"Per region\"")
    @test !contains(table_tag(render_table(facts)), "aria-label")
    # A name the caller gives wins, captioned or not.
    @test contains(table_tag(render_table(facts; caption="Facts", aria_label="Scores")), "aria-label=\"Scores\"")
    @test count("aria-label", table_tag(render_table(facts; caption="Facts", aria_label="Scores"))) == 1
    @test !contains(table_tag(render_table(facts; caption="Facts", aria_labelledby="h1")), "aria-label=")
    leaf(k) = (; key=k, kids=())
    tree(; kw...) = master_detail_table(["Name"], [(; key="g", kids=[leaf("l")])]; key=x -> x.key,
        master=x -> (h.td(x.key),), children=x -> x.kids, detail_url=x -> isempty(x.kids) ? "/d/$(x.key)" : nothing, kw...)
    @test contains(table_tag(tree(caption="Regions")), "aria-label=\"Regions\"")
    @test contains(table_tag(tree(aria_label="Regions")), "aria-label=\"Regions\"")
end

@testitem "caption texts replace the long-text toggle's word" tags=[:unit] begin
    using HTMXObjects

    spec = CaptionSpec(; title="Kapazität", short="Plätze je Kreis", long="Stand: Oktober 2026.")
    html(node) = repr("text/html", node)

    # No texts, or the English set, renders exactly the caption pinned above.
    @test html(render_caption(spec; texts=caption_texts())) == html(render_caption(spec))
    @test html(render_caption(spec; texts=caption_texts(:en))) == html(render_caption(spec))
    @test contains(html(render_caption(spec)), "<summary aria-label=\"More: Kapazität\">More</summary>")

    german = html(render_caption(spec; texts=caption_texts(:de)))
    @test contains(german, "<summary aria-label=\"Mehr: Kapazität\">Mehr</summary>")
    @test !contains(german, "More")

    # `with_caption` passes its texts on, and a keyword replaces one word.
    figure = html(with_caption(spec, h.p("Plot."); id="kapazitaet",
        texts=caption_texts(:de; more="Erläuterung")))
    @test contains(figure, "<summary aria-label=\"Erläuterung: Kapazität\">Erläuterung</summary>")
    @test contains(figure, "id=\"kapazitaet\"")

    # Markdown never shows the toggle, in any language.
    @test HTMXObjects.to_markdown_string(render_caption(spec; texts=caption_texts(:de))) ==
        HTMXObjects.to_markdown_string(render_caption(spec))

    # refused: a mistyped locale or text name must not silently fall back to
    # English, and caption texts fill no placeholder, so `{n}` would show
    # literally; the same rules as `table_texts` (decision 0c8h2ll, option 1).
    @test_throws ArgumentError caption_texts(:fr)
    @test_throws ArgumentError caption_texts(:de; less="Weniger")
    @test_throws ArgumentError caption_texts(:de; more="Mehr {n}")
end

# Every captioned figure's toggle shows the same word, so a screen-reader user
# listing a page's controls heard "More" once per figure with nothing to tell
# them apart (WCAG 2.4.6, 4.1.2; snag caption-more-tog-a96564ad, from
# AlgebraOfVega, which names a figure's other controls "Export: <figure>").
@testitem "a caption's long-text toggle is named after its figure" tags=[:unit] begin
    using HTMXObjects
    html(node) = repr("text/html", node)
    toggle(spec; kw...) = match(r"<summary[^>]*>[^<]*</summary>", html(render_caption(spec; kw...))).match

    # The title names it, the summary when there is no title; the visible word stays.
    @test toggle(CaptionSpec(; title="Weekly cases", short="per province", long="L")) ==
        "<summary aria-label=\"More: Weekly cases\">More</summary>"
    @test toggle(CaptionSpec(; title=" Weekly cases\n", long="L")) ==
        "<summary aria-label=\"More: Weekly cases\">More</summary>"
    @test toggle(CaptionSpec(; title="  ", short="Cases per week", long="L")) ==
        "<summary aria-label=\"More: Cases per week\">More</summary>"
    # With neither, the word is its whole name, as before.
    @test toggle(CaptionSpec(; title="", short=" ", long="L")) == "<summary>More</summary>"

    # Two figures on one page get two names.
    page = html(h.div(with_caption(CaptionSpec(; title="Weekly cases", long="L"), "a"),
                      with_caption(CaptionSpec(; title="Deaths", long="L"), "b")))
    @test [m[1] for m in eachmatch(r"<summary aria-label=\"([^\"]*)\">", page)] ==
        ["More: Weekly cases", "More: Deaths"]

    # The word comes from the caption's texts, in any language or wording.
    spec = CaptionSpec(; title="Kapazität", short="Plätze je Kreis", long="Stand: Oktober 2026.")
    @test toggle(spec; texts=caption_texts(:de)) == "<summary aria-label=\"Mehr: Kapazität\">Mehr</summary>"
    @test toggle(spec; texts=caption_texts(; more="Notes")) == "<summary aria-label=\"Notes: Kapazität\">Notes</summary>"

    # A title's markup characters stay inside the attribute.
    escaped = html(render_caption(CaptionSpec(; title="A & \"B\" <c>", long="L")))
    @test contains(escaped, "aria-label=\"More: A &amp; &quot;B&quot; &lt;c&gt;\">More</summary>")

    # A numbered figure's name is its title; the number stays in the visible caption.
    numbered_page = html(numbered(with_caption(CaptionSpec(; title="Posterior", short="draws", long="L"), "c"; id="fig-post")))
    @test contains(numbered_page, "<summary aria-label=\"More: Posterior\">More</summary>")

    # The name is HTML only: Markdown has no toggle, and a caption with no long text none at all.
    @test HTMXObjects.to_markdown_string(render_caption(spec)) == "**Kapazität** — Plätze je Kreis — Stand: Oktober 2026."
    @test !contains(html(render_caption(CaptionSpec(; title="T", short="S"))), "summary")
end

@testitem "a caption's title can be its figure's heading" tags=[:unit] begin
    # snag caption-title-ca-99bcd6c6 (OutbreakNow:app, UX review b4y4z9 finding
    # 21): a page of captioned figures had no heading a screen reader could
    # jump to per figure. `heading` makes the title that heading in HTML only.
    using HTMXObjects
    html(node) = repr("text/html", node)
    md(node; kw...) = HTMXObjects.to_markdown_string(node; kw...)
    plain(node) = HTMXObjects._plain_string(node)
    spec(; kw...) = CaptionSpec(; title="Weekly cases", short="per province", long="Notes.", kw...)

    @test spec().heading === nothing
    @test html(render_caption(spec(; heading=3))) ==
        "<figcaption class=\"caption\"><div class=\"caption-header\">" *
        "<div><h3 class=\"caption-title\"><strong>Weekly cases</strong></h3> — per province</div></div>" *
        "<details class=\"caption-long\"><summary aria-label=\"More: Weekly cases\">More</summary>" *
        "<div>Notes.</div></details></figcaption>"
    @test contains(html(render_caption(spec(; heading=1))), "<h1 class=\"caption-title\"><strong>Weekly cases</strong></h1>")
    @test contains(html(render_caption(spec(; heading=6))), "<h6 class=\"caption-title\">")
    # Without a heading the markup is today's.
    @test !contains(html(render_caption(spec())), "caption-title")

    # Markdown, a report's Markdown and plain text are those of the caption
    # without a heading: one `**Title** — short` paragraph.
    for node in (heading -> render_caption(spec(; heading)),
                 heading -> with_caption(spec(; heading), h.p("plot"); id="fig-cases"),
                 heading -> render_table((dose=[1, 2],); caption=spec(; heading), download=false))
        @test md(node(2)) == md(node(nothing))
        @test md(node(2); report=true) == md(node(nothing); report=true)
        @test plain(node(2)) == plain(node(nothing))
        @test contains(md(node(2)), "**Weekly cases** — per province")
    end

    # In a numbered document the number is part of the heading, in HTML, and
    # Markdown, plain text and a static export number the figure alike.
    doc(heading) = numbered(with_caption(spec(; heading), h.p("plot"); id="fig-cases"),
                            with_caption(CaptionSpec(; title="Deaths", heading), h.p("plot")))
    @test contains(html(doc(3)), "<h3 class=\"caption-title\"><strong><span><span class=\"htmxo-caption-number\">Figure 1:</span> </span>Weekly cases</strong></h3>")
    @test contains(html(doc(3)), "<span class=\"htmxo-caption-number\">Figure 2:</span> </span>Deaths</strong></h3>")
    @test md(doc(3)) == md(doc(nothing))
    @test plain(doc(3)) == plain(doc(nothing))
    exported = html(static_transform(doc(3)))
    @test contains(exported, "<h3 class=\"caption-title\"><strong><span><span class=\"htmxo-caption-number\">Figure 1:</span>")

    # A caption without a title has nothing to make a heading of.
    untitled = CaptionSpec(; title=" ", short="Cases per week", heading=3)
    @test html(render_caption(untitled)) == html(render_caption(CaptionSpec(; title=" ", short="Cases per week")))

    # A level is 1 to 6; anything else is refused where the spec is made.
    for bad in (0, 7, -1, true, 2.5, "3", :h3)
        @test_throws ArgumentError CaptionSpec(; title="T", heading=bad)
    end
    @test CaptionSpec(; title="T", heading=Int8(2)).heading === 2
end

@testitem "a caption's heading looks like its title and is a heading to a screen reader" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', function() {
                const out = document.body.dataset, css = e => getComputedStyle(e), box = e => e.getBoundingClientRect();
                const q = (id, sel) => document.querySelector('#' + id + ' ' + sel);
                // Positive control: Pico draws a plain h3 larger than the text, with a margin.
                const plain = document.getElementById('plain-h3');
                out.picoSizesHeadings = String(parseFloat(css(plain).fontSize) > parseFloat(css(document.body).fontSize) &&
                    css(plain).marginBottom !== '0px');
                // The heading's title is drawn as the plain caption's is.
                const title = q('heading', '.caption-title'), strong = q('heading', 'strong'), bold = q('bold', 'strong');
                out.sameLook = String(['fontSize', 'fontWeight', 'fontFamily', 'lineHeight', 'color'].every(p =>
                    css(strong)[p] === css(bold)[p]) && css(title).marginTop === '0px' && css(title).marginBottom === '0px' &&
                    css(title).display === 'inline');
                // On the title's line: the summary follows it, and the headers are as tall.
                const header = id => box(q(id, '.caption-header'));
                out.sameLine = String(Math.abs(header('heading').height - header('bold').height) < 1 &&
                    Math.abs((box(strong).top - header('heading').top) - (box(bold).top - header('bold').top)) < 1 &&
                    Math.abs((box(strong).left - header('heading').left) - (box(bold).left - header('bold').left)) < 1);
                // A screen reader reads a heading named by the title.
                out.role = title.computedRole + ':' + title.tagName + ':' + title.computedName;
                out.done = '1';
            });
            """))
        fig(id, spec) = h.div(; id, style="width: 500px")(with_caption(spec, h.div(; style="height: 40px")("plot")))
        content = h.main(; class="container")(
            h.h3("Ordinary heading"; id="plain-h3"),
            h.div(; style="display: flex; gap: 20px; align-items: flex-start")(
                fig("heading", CaptionSpec(; title="Weekly cases", short="per province", long="Notes.", heading=3)),
                fig("bold", CaptionSpec(; title="Weekly cases", short="per province", long="Notes."))),
            driver)
        dom = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing,
                extra_head=(caption_style(),))))
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --enable-blink-features=ComputedAccessibilityInfo --window-size=1400,900 --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        @test contains(dom, "data-pico-sizes-headings=\"true\"")
        @test contains(dom, "data-same-look=\"true\"")
        @test contains(dom, "data-same-line=\"true\"")
        @test contains(dom, "data-role=\"heading:H3:Weekly cases\"")
    end
end

@testitem "a caption's toggle is named after its figure in a real browser" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', function() {
                const out = document.body.dataset;
                const sum = id => document.querySelector('#' + id + ' summary');
                const name = id => sum(id).computedName;
                // Positive control: Chrome computes names on this page at all.
                out.control = String(name('plain') === 'Ordinary');
                out.names = ['cases', 'deaths', 'untitled', 'unnamed', 'german', 'table'].map(name).join('|');
                // The name stays put when the toggle opens; <details> reports the state.
                sum('cases').click();
                out.open = String(sum('cases').parentElement.open && name('cases') === 'More: Weekly cases');
                out.done = '1';
            });
            """))
        fig(id, spec; texts=caption_texts()) = h.div(; id)(with_caption(spec, h.p("plot"); texts))
        content = h.main(; class="container")(
            h.div(; id="plain")(h.details(h.summary("Ordinary"), h.p("x"))),
            fig("cases", CaptionSpec(; title="Weekly cases", short="per province", long="Notes.")),
            fig("deaths", CaptionSpec(; title="Deaths", long="Notes.")),
            fig("untitled", CaptionSpec(; title="", short="Cases per week", long="Notes.")),
            fig("unnamed", CaptionSpec(; title="", long="Notes.")),
            fig("german", CaptionSpec(; title="Kapazität", long="Stand."); texts=caption_texts(:de)),
            h.div(; id="table")(render_table((name=["a"], value=[1]);
                caption=CaptionSpec(; title="Scores", long="Notes."), download=false)),
            driver)
        dom = mktempdir() do directory
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", h.html(h.head(h.meta(; charset="utf-8")), h.body(content))))
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --enable-blink-features=ComputedAccessibilityInfo --window-size=1200,900 --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        @test contains(dom, "data-control=\"true\"")
        @test contains(dom, "data-names=\"More: Weekly cases|More: Deaths|More: Cases per week|More|Mehr: Kapazität|More: Scores\"")
        @test contains(dom, "data-open=\"true\"")
    end
end

@testitem "caption actions stay one compact row under Pico" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', function() {
                const out = document.body.dataset, css = e => getComputedStyle(e), box = e => e.getBoundingClientRect();
                const plain = document.getElementById('plain');
                const buttons = id => [...document.querySelectorAll('#' + id + ' .caption-action')];
                const header = id => document.querySelector('#' + id + ' .caption-header');
                const oneRow = id => new Set(buttons(id).map(b => Math.round(box(b).top))).size === 1;
                const title = id => box(header(id).firstElementChild);
                // Positive control: Pico gives an ordinary button a bottom margin.
                out.picoSizesButtons = String(css(plain).marginBottom !== '0px');
                out.compactButtons = String(['narrow', 'wide', 'csv'].flatMap(buttons).every(b =>
                    css(b).marginBottom === '0px' && box(b).height < box(plain).height));
                // A 500 px column: the actions are one row below the title.
                out.narrowRowBelow = String(oneRow('narrow') && box(buttons('narrow')[0]).top >= title('narrow').bottom);
                // A wide column keeps them beside the title, on its right.
                out.wideRowBeside = String(oneRow('wide') && box(buttons('wide')[0]).top < title('wide').bottom &&
                    Math.abs(box(buttons('wide').at(-1)).right - box(header('wide')).right) < 2);
                // A row wider than its column wraps inside it instead of overflowing.
                const tiny = document.querySelector('#tiny figure');
                out.tinyContained = String(tiny.scrollWidth <= tiny.clientWidth &&
                    document.documentElement.scrollWidth <= innerWidth);
                // An uncaptioned download header keeps its button on the right of one line.
                const csv = buttons('csv')[0];
                out.csvRight = String(Math.abs(box(csv).right - box(header('csv')).right) < 2 &&
                    Math.abs(box(header('csv')).height - box(csv).height) < 2);
                out.done = '1';
            });
            """))
        actions = Tuple(h.button("⬇ $kind"; type="button", class="outline caption-action")
                        for kind in ("CSV", "PNG", "SVG", "HTML"))
        spec = CaptionSpec(; title="Ranking of districts",
            short="Childcare places per 100 children under six, by district and independent city")
        figure(id, width) = h.div(; id, style="width: $width")(
            with_caption(spec, h.div(; style="height: 60px")("plot"); actions))
        content = h.main(; class="container")(
            figure("narrow", "500px"), figure("wide", "1100px"), figure("tiny", "120px"),
            h.div(; id="csv", style="width: 300px")(
                sortable_table(["Name", "Score"], [h.tr(h.td("a"), h.td("1"))]; download=true)),
            h.button("Plain"; type="button", id="plain"), driver)
        dom = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing,
                extra_head=(caption_style(),))))
            profile = joinpath(directory, "profile")
            cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1000 --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`
            dump_dom(cmd)
        end
        @test contains(dom, "data-done=\"1\"")
        for marker in ("pico-sizes-buttons", "compact-buttons", "narrow-row-below", "wide-row-beside",
                       "tiny-contained", "csv-right")
            @test contains(dom, "data-$marker=\"true\"")
        end
    end
end

@testitem "a caption's toggle is a small control beside its header" tags=[:unit] begin
    using HTMXObjects
    # The markup keeps the native disclosure; only the style moves it, so an
    # app's own markup, the Markdown and the static export do not change.
    @test contains(repr("text/html", render_caption(CaptionSpec(; title="T", long="L"))),
        "</div><details class=\"caption-long\"><summary aria-label=\"More: T\">More</summary><div>L</div></details></figcaption>")
    css = repr("text/html", caption_style())
    @test contains(css, "figcaption.caption > details.caption-long { display: contents; }")
    # Unlayered, because Pico's and the Pico bridge's `details` rules are: a
    # layered rule loses to them whatever its specificity.
    @test findfirst("figcaption.caption > details.caption-long", css).start > last(findfirst("@layer htmxo {", css))
    @test findfirst("figcaption.caption > details.caption-long", css).start > findfirst(".caption-actions > .caption-action", css).start
end

@testitem "a caption's toggle takes no row, and its text opens across the figure" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', function() {
                const out = document.body.dataset, css = (e, p) => getComputedStyle(e, p), box = e => e.getBoundingClientRect();
                const near = (a, b, d = 1.5) => Math.abs(a - b) <= d;
                const fig = id => document.querySelector('#' + id + ' figure');
                const det = id => document.querySelector('#' + id + ' details.caption-long');
                const sum = id => det(id).querySelector('summary');
                const body = id => document.querySelector('#' + id + ' .plot, #' + id + ' .table-wrap');
                const offset = id => box(body(id)).top - box(fig(id)).top;
                const button = id => document.querySelector('#' + id + ' .caption-action');
                // Positive control: an ordinary disclosure on this page is the bridge's full-width box.
                const plain = document.querySelector('#plain');
                out.boxControl = String(near(box(plain).width, box(plain.parentElement).width) && css(plain).borderTopStyle === 'solid');
                // No row of its own: beside a button of its height a closed long text moves
                // the figure by nothing, and with no button, by at most what it is taller
                // than a line of text.
                out.noRow = String(near(offset('wide'), offset('without')));
                out.noRowAlone = String(offset('table') - offset('tableWithout') >= 0 && offset('table') - offset('tableWithout') <= 4);
                // It reads as a control: as tall as the button beside it, level with it,
                // outlined, with the chevron before the label, and not the bold bar.
                out.likeButton = String(near(box(sum('wide')).height, box(button('wide')).height) &&
                    near(box(sum('wide')).top, box(button('wide')).top, 3) &&
                    box(sum('wide')).left >= box(button('wide')).right &&
                    css(sum('wide')).borderTopStyle === 'solid' && css(sum('wide')).borderTopWidth !== '0px' &&
                    css(sum('wide'), '::before').backgroundImage.startsWith('url(') &&
                    Number(css(sum('wide')).fontWeight) < 600);
                out.reachable = String((sum('wide').focus(), document.activeElement === sum('wide')));
                // A caption with no actions has the toggle at the end of the title's line.
                out.noActions = String(near(box(sum('bare')).right, box(fig('bare')).right) && near(box(sum('bare')).top, box(fig('bare')).top, 12));
                // The actions keep their one compact row in a 500 px column, below the title,
                // and the toggle stays on the title's line.
                const buttons = [...document.querySelectorAll('#narrow .caption-action')];
                const title = box(document.querySelector('#narrow .caption-header').firstElementChild);
                out.narrowRow = String(new Set(buttons.map(b => Math.round(box(b).top))).size === 1 &&
                    box(buttons[0]).top >= title.bottom && box(sum('narrow')).top < title.bottom);
                // Below 16rem plus the toggle, it moves under the header; nothing overflows.
                out.tiny = String(box(sum('tiny')).top >= box(document.querySelector('#tiny .caption-header')).bottom &&
                    fig('tiny').scrollWidth <= fig('tiny').clientWidth && document.documentElement.scrollWidth <= innerWidth);
                // Opened: the text spans the figure below the header, the figure moves below
                // the text, the toggle stays put and its chevron turns; closed again, all returns.
                const content = det('wide').querySelector('div');
                const before = { top: box(sum('wide')).top - box(fig('wide')).top, left: box(sum('wide')).left, offset: offset('wide'),
                                 chevron: css(sum('wide'), '::before').transform };
                sum('wide').click();
                out.opens = String(det('wide').open && near(box(sum('wide')).top - box(fig('wide')).top, before.top) && near(box(sum('wide')).left, before.left) &&
                    box(content).top >= box(document.querySelector('#wide .caption-header')).bottom &&
                    box(content).left - box(fig('wide')).left < 24 && box(fig('wide')).right - box(content).right < 24 &&
                    box(content).width > 0.9 * box(fig('wide')).width && box(body('wide')).top >= box(content).bottom &&
                    css(sum('wide'), '::before').transform !== before.chevron);
                sum('wide').click();
                out.closes = String(!det('wide').open && near(offset('wide'), before.offset));
                // A table's caption gets the same toggle.
                sum('table').click();
                out.table = String(box(det('table').querySelector('div')).width > 0.9 * box(fig('table')).width);
                sum('table').click();
                // Dark: the outline still shows against the page.
                const lightBorder = css(sum('wide')).borderTopColor;
                document.documentElement.dataset.theme = 'dark';
                out.dark = String(css(sum('wide')).borderTopColor !== lightBorder);
                out.done = '1';
            });
            """))
        actions = (h.button("Export"; type="button", class="outline caption-action"),)
        many = Tuple(h.button("⬇ $kind"; type="button", class="outline caption-action")
                     for kind in ("CSV", "PNG", "SVG", "HTML"))
        long = h.div(h.p("Each point is one station."), h.p("Grey marks a station without a value."))
        spec = CaptionSpec(; title="Measured values", short="Latest value per station. Grey: no value.", long)
        without = CaptionSpec(; title=spec.title, short=spec.short)
        plot = h.div(; class="plot", style="height: 60px")("plot")
        rows = (name=["a", "b"], value=[1, 2])
        tablecell(id, caption) = h.div(; id)(render_table(rows; caption, download=false))
        cell(id, width, s; acts=actions) = h.div(; id, style="width: $width")(with_caption(s, plot; actions=acts))
        content = h.main(; class="container")(
            h.div(h.details(; id="plain")(h.summary("Ordinary"), h.p("x"))),
            cell("wide", "1000px", spec), cell("without", "1000px", without),
            cell("bare", "1000px", spec; acts=()),
            cell("narrow", "500px", spec; acts=many), cell("tiny", "200px", spec),
            tablecell("table", spec), tablecell("tableWithout", without),
            driver)
        dom = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing,
                extra_head=(h.style(Raw("*, *::before, *::after { transition: none !important; }")),))))
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1000 --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        for marker in ("box-control", "no-row", "no-row-alone", "like-button", "reachable", "no-actions", "narrow-row", "tiny", "opens", "closes", "table", "dark")
            @test contains(dom, "data-$marker=\"true\"")
        end
    end
end
