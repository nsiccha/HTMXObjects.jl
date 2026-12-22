@testitem "table labels toggle details with fixed expanded branches" tags=[:unit] begin
    using HTMXObjects
    leaf = (; key="leaf", name="A complete model label", children=())
    group = (; key="group", name="Group", children=(leaf,))
    cell = h.td(h.strong(leaf.name); data_sort_value="kept")
    before = repr("text/html", cell)
    html = repr("text/html", master_detail_table(["Name"], [group];
        key=x -> x.key, master=x -> (x.key == "leaf" ? cell : h.td(x.name),),
        children=x -> x.children, branches_collapsible=false,
        detail_toggle=:label, searchable=true,
        detail_url=x -> isempty(x.children) ? "/detail/$(x.key)" : nothing))
    @test repr("text/html", cell) == before
    @test !contains(html, "data-htmxo-tree-toggle=")
    @test !contains(html, "data-htmxo-tree-open=")
    @test !contains(html, ">Details</button>")
    @test !contains(html, "id=\"detail-group\"")
    @test contains(html, "data-sort-value=\"kept\"")
    @test contains(html, "<strong>A complete model label</strong></button>")
    @test contains(html, "aria-controls=\"detail-leaf\"")
    @test contains(html, "aria-expanded=\"false\"")
    @test contains(html, "data-htmxo-detail-open=\"false\"")
    @test !contains(match(r"<tr[^>]*id=\"row-leaf\"[^>]*>", html).match, " hidden")
    @test contains(html, "hx-get=\"/detail/leaf\"")
    @test !contains(html, "htmxo-md-load consume, load")
    flat = repr("text/html", master_detail_table(["Name"], [leaf];
        key=x -> x.key, master=x -> (cell,), detail=x -> h.p("Detail"),
        detail_toggle=:label))
    @test contains(flat, "<strong>A complete model label</strong></button>")
    @test contains(flat, "aria-controls=\"detail-leaf\"")
    branch_detail = repr("text/html", master_detail_table(["Name"], [group];
        key=x -> x.key, master=x -> (h.td(x.name),), children=x -> x.children,
        branches_collapsible=false, detail_toggle=:label, detail=x -> h.p("Detail")))
    @test !contains(branch_detail, "data-htmxo-tree-open=")
    @test count("data-htmxo-detail-toggle=", branch_detail) == 2
end

@testitem "semantic entry mounted URL recipe" tags=[:unit, :semantic] begin
    using HTMXObjects
    @htmx struct TableURLLeaf
        label::String
        @include sources = begin
            @get alpha() = h.p("alpha:$(label)")
            @get beta() = h.p("beta:$(label)")
        end
    end
    @htmx struct TableURLRoot
        @include rows(row::Int) = TableURLLeaf(string(row))
    end
    root = TableURLRoot(; __prefix__="/proxy/demo", __cache_base__=mktempdir())
    entries = Any[]
    semantic_app(root.rows(7); render_operation=entry -> begin
        push!(entries, entry)
        h.div()
    end)
    @test length(entries) == 2
    urls = [entry.object / entry.route.path for entry in entries]
    @test urls == ["/proxy/demo/rows/7/sources/alpha", "/proxy/demo/rows/7/sources/beta"]
    @test [entry.path for entry in entries] == ["/sources/alpha", "/sources/beta"]
    @test all(entry.verb === :GET for entry in entries)
    @test all(contains(repr("text/html", entry.form), "hx-get=\"$(url)\"") for (entry,url) in zip(entries,urls))
    html = repr("text/html", comparison_view((entry.title => url for (entry,url) in zip(entries,urls))...; id="mounted"))
    @test all(contains(html, "hx-get=\"$(url)\"") for url in urls)
end

@testitem "flat master detail rows carry a native disclosure control" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: to_markdown_string
    # The first cell is a link, which a `detail_toggle=:label` button cannot wrap.
    link = h.td(h.a("0001"; href="/invoice/1"), h.small(" (credit)"); data_sort_value="1")
    before = repr("text/html", link)
    items = [(; id="1", cell=link), (; id="2", cell=h.td(h.a("0002"; href="/invoice/2")))]
    table(; kw...) = master_detail_table(["Invoice", "Amount"], items;
        key=x -> "invoice-$(x.id)", master=x -> (x.cell, h.td("10")),
        detail=x -> h.p("Detail $(x.id)"), kw...)
    html = repr("text/html", table(; initially_open=x -> x.id == "1"))
    @test repr("text/html", link) == before
    controls = [m.match for m in eachmatch(r"<button[^>]*data-htmxo-detail-toggle[^>]*>[^<]*</button>", html)]
    @test length(controls) == 2
    for (id, open, glyph) in (("1", "true", "▾"), ("2", "false", "▸"))
        control = only(c for c in controls if contains(c, "aria-controls=\"detail-invoice-$id\""))
        @test contains(control, "type=\"button\"")
        @test contains(control, "data-htmxo-disclosure=\"\"")
        @test contains(control, "aria-label=\"Details\"")
        @test contains(control, "aria-expanded=\"$open\"")
        @test endswith(control, ">$glyph</button>")
    end
    # The control sits beside the cell's own content, never around the link,
    # and the cell keeps its attributes; the row click stays. The cell is the
    # row's header and names its label alone, without the control beside it.
    @test contains(html, "<th data-sort-value=\"1\" scope=\"row\" aria-labelledby=\"rowlabel-invoice-1\"><button")
    @test contains(html, "</button><span data-htmxo-row-label=\"\" id=\"rowlabel-invoice-1\"><a href=\"/invoice/1\">0001</a><small> (credit)</small></span></th>")
    masters = [m.match for m in eachmatch(r"<tr[^>]*id=\"row-[^\"]*\"[^>]*>", html)]
    @test length(masters) == 2 && all(contains(t, "onclick=") for t in masters)
    @test contains(html, "button[data-htmxo-disclosure]")
    # The control stays on its label's line; the browser item "row controls
    # stay on their label's line in a narrow first column" measures it.
    @test contains(html, ":is(td, th):has(> [data-htmxo-row-label]) { text-wrap-mode: nowrap; }")
    # Markdown keeps the cell content and drops the control.
    md = to_markdown_string(table())
    @test contains(md, "0001") && contains(md, "0002")
    @test !contains(md, "▸") && !contains(md, "Details")
    # Lazy rows and searchable tables carry the same control.
    lazy = repr("text/html", table(; detail=nothing, detail_url=x -> "/detail/$(x.id)", searchable=true))
    @test count("data-htmxo-disclosure=\"\"", lazy) == 2
    @test contains(lazy, "hx-get=\"/detail/1\"")
    # In a hierarchy the plain leaf label opens its detail without a filled button.
    leaf = (; key="leaf", name="Leaf", children=())
    tree = repr("text/html", master_detail_table(["Name"], [(; key="g", name="G", children=(leaf,))];
        key=x -> x.key, master=x -> (h.td(x.name),), children=x -> x.children,
        detail=x -> isempty(x.children) ? h.p("d") : nothing))
    @test contains(tree, "data-htmxo-detail-toggle=\"\" data-htmxo-label=\"\"")
    @test contains(tree, ">Leaf</button>")
    @test !contains(tree, "data-htmxo-disclosure=\"\"")
    # Refused: the first cell hosts the row's detail control, so it must be an
    # element; bare text would otherwise surface as a MethodError (dev §1).
    @test_throws "the first master cell must be a <td> node" master_detail_table(["A"], [1];
        key=identity, master=_ -> ("text",), detail=_ -> "d")
end

@testitem "row controls stay on their label's line in a narrow first column" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        # The reported shape: short first labels (three-digit sample numbers)
        # beside seven wide text columns, which squeeze the first column to its
        # minimum width. Before the fix the ▸ sat above `124`, every row two
        # lines tall. A long label widens its column, so it gets tables of its
        # own, which check that labels still wrap.
        long = "Messstelle 7 am Uferfiltrat Ost"
        wide = h.td("Grundwassermessstelle Pflanzenschutzmittel Untersuchungsbericht Trinkwasseraufbereitung")
        headers = ["Nr.", ("Spalte $j" for j in 1:7)...]
        leaf(key, label) = (; key, label, children=())
        flat(id, items) = master_detail_table(headers, items; key=x -> id * x.key,
            master=x -> (h.td(x.label), ntuple(_ -> wide, 7)...), detail=x -> h.p("d"), id)
        tree(id, items) = master_detail_table(headers, items; key=x -> id * x.key,
            master=x -> (h.td(x.label), ntuple(_ -> wide, 7)...), children=x -> x.children,
            detail=x -> h.p("d"), initially_open=true, id)
        short_flat = [leaf("n$i", string(100 + i)) for i in 1:12]
        short_tree = [
            # A plain branch: its label is the branch button, ⓘ follows it.
            (; key="b1", label="201", children=[leaf("l1", "202"), leaf("l2", h.a("203"; href="#"))]),
            # A linked branch: a separate ▸ button precedes the link.
            (; key="b2", label=h.a("205"; href="#"), children=[leaf("l4", "206")])]
        tables(prefix) = (flat(prefix * "flat", short_flat), tree(prefix * "tree", short_tree))
        # A branch whose label is a button that wraps, with a control beside it:
        # ⓘ after it, or ▸ before it (`detail_toggle=:label`).
        wrapping(id, detail_toggle) = master_detail_table(headers, [(; key="b1", label=long, children=[leaf("l1", "202")])];
            key=x -> id * x.key, master=x -> (h.td(x.label), ntuple(_ -> wide, 7)...), children=x -> x.children,
            detail=x -> h.p("d"), initially_open=true, id, detail_toggle)
        wrapped(prefix) = (wrapping(prefix * "after", :button), wrapping(prefix * "before", :label))
        driver = h.script(Raw(raw"""
            window.addEventListener('load', function() {
                const out = document.body.dataset;
                const char = (node, i) => { const r = document.createRange();
                    r.setStart(node, i); r.setEnd(node, i + 1); return r.getBoundingClientRect(); };
                const sameLine = (a, b) => a.top < b.bottom - 2 && b.top < a.bottom - 2;
                // Per shown master row: does a control before or after the label,
                // or the glyph inside a label button, leave the label's line?
                const measure = id => {
                    let rows = 0, split = 0, multiline = 0;
                    for (const row of document.getElementById(id).querySelectorAll(':scope > tr[id^="row-"]')) {
                        if (row.hidden) continue;
                        rows++;
                        const label = row.cells[0].querySelector(':scope > [data-htmxo-row-label]');
                        const text = document.createTreeWalker(label, NodeFilter.SHOW_TEXT).nextNode();
                        const first = char(text, 0), last = char(text, text.length - 1);
                        if (last.top >= first.bottom - 2) multiline++;
                        const before = label.previousElementSibling, after = label.nextElementSibling;
                        if (before && before.matches('button') && !sameLine(before.getBoundingClientRect(), first)) split++;
                        if (after && after.matches('button') && !sameLine(after.getBoundingClientRect(), last)) split++;
                        const own = label.querySelector(':scope > button');
                        if (own && getComputedStyle(own, '::before').content !== 'none' &&
                            first.top >= own.getBoundingClientRect().top + first.height / 2) split++;
                    }
                    return [rows, split, multiline];
                };
                // How far a branch row's controls reach past its first cell's
                // content box, in hundredths of a pixel, and whether each is
                // what a click on its middle hits.
                const beside = id => {
                    const cell = document.querySelector('#' + id + ' > tr[data-htmxo-level="1"]').cells[0];
                    const style = getComputedStyle(cell), box = cell.getBoundingClientRect();
                    const buttons = Array.from(cell.querySelectorAll('button'));
                    cell.scrollIntoView({block: 'center'});
                    return [buttons.length, Math.round(100 * Math.max(...buttons.map(b => b.getBoundingClientRect().right)) -
                        100 * (box.right - parseFloat(style.paddingRight))), buttons.filter(b => {
                            const r = b.getBoundingClientRect();
                            return b.contains(document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2));
                        }).length];
                };
                for (const id of ['after', 'before']) {
                    [out[id + 'Controls'], out[id + 'Past'], out[id + 'Hit']] = beside(id);
                    [, out[id + 'Split'], out[id + 'Multiline']] = measure(id);
                    // Positive control: without the room kept free, the label
                    // button takes the whole cell and pushes its neighbour out.
                    out[id + 'ControlPast'] = beside('c-' + id)[1];
                }
                [out.flatRows, out.flatSplit] = measure('flat');
                [out.treeRows, out.treeSplit] = measure('tree');
                [, out.flatLongSplit, out.flatLongMultiline] = measure('flatlong');
                [, out.treeLongSplit, out.treeLongMultiline] = measure('treelong');
                // Positive control: the same tables with wrapping restored at every
                // boundary split their controls, so the column is narrow enough.
                out.controlFlatSplit = measure('c-flat')[1];
                out.controlTreeSplit = measure('c-tree')[1];
                out.done = '1';
            });
            """))
        content = h.main(; class="container")(tables("")...,
            flat("flatlong", [leaf("n1", "101"), leaf("n2", long)]),
            tree("treelong", [(; key="b1", label="201", children=[leaf("l1", long)])]),
            # Keep the reported geometry for the unglued positive control;
            # automatic crowding relief otherwise gives its controls room.
            h.style(Raw(".container :is(td, th) { padding-inline: var(--pico-spacing); }")),
            h.style(Raw(".unglued :is(td, th), .unglued :is(td, th) * { text-wrap-mode: wrap !important; }")),
            # Unglued and without the room a label button keeps free.
            h.div(; class="unglued unreserved")(tables("c-")...),
            wrapped("")...,
            h.style(Raw(".unreserved :is(td, th) button { inline-size: auto !important; } " *
                ".unreserved :is(td, th) > button[data-htmxo-detail-toggle] { margin: 0 0 0 .5em !important; } " *
                ".unreserved :is(td, th) > button[data-htmxo-tree-toggle] { margin: 0 .35em 0 0 !important; } " *
                ".unreserved [data-htmxo-label] { margin: 0 !important; }")),
            h.div(; class="unreserved")(wrapped("c-")...), driver)
        dom = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing,
                extra_head=(sortable_table_js(), sortable_table_styles()))))
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1000 --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        attr(name) = parse(Int, match(Regex("data-$name=\"(-?\\d+)\""), dom)[1])
        @test contains(dom, "data-done=\"1\"")
        for id in ("after", "before")
            @test attr("$id-controls") == 2 && attr("$id-hit") == 2
            @test attr("$id-split") == 0 && attr("$id-multiline") == 1
            @test attr("$id-past") <= 5
            @test attr("$id-control-past") > 500
        end
        @test attr("flat-rows") == 12 && attr("tree-rows") == 5
        @test attr("flat-split") == 0
        @test attr("tree-split") == 0
        @test attr("flat-long-split") == 0 && attr("tree-long-split") == 0
        @test attr("flat-long-multiline") == 1 && attr("tree-long-multiline") == 1
        @test attr("control-flat-split") > 0 && attr("control-tree-split") > 0
    end
end

@testitem "sort header controls are plain headings on every page shell" tags=[:unit] begin
    using HTMXObjects
    # The reporting measurement, inverted. The header label is a native
    # `<button>` (keyboard sort), but its reset lived only in the opt-in
    # `sortable_table_styles()`. A page that left that block out — most
    # consuming apps — rendered every column header as a Pico primary button.
    rule = ".htmxo-sortable-table thead th > .htmxo-sort-control {"
    @test contains(repr("text/html", htmxo_utility_styles()), rule)
    @test contains(repr("text/html", htmxo_utility_styles()), "$(rule[1:end-2]):focus-visible {")
    # One source: the opt-in block no longer carries a copy.
    @test !contains(repr("text/html", sortable_table_styles()), "htmxo-sort-control")
    table = sortable_table(["Name"], [h.tr(h.td("a"))])
    @test contains(repr("text/html", htmx(table; pico_version="2")), rule)
    @test contains(repr("text/html", HTMXObjects.pico_page(table)), rule)
end

@testitem "page shells carry the table runtime and leave out extra_head copies" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: _runtime_text
    # The reported page: a stock pico_page defined `htmxoMdToggle` but none of
    # the functions the table controls call, so they were dead.
    functions = ("function sortTable(", "function htmxoTreeToggle(", "function htmxoTreeAll(",
        "function htmxoFilterTable(", "function downloadTableCsv(")
    stock = repr("text/html", HTMXObjects.pico_page(h.p("x")))
    @test all(f -> count(f, stock) == 1, functions)
    @test count("function htmxoMdToggle(", stock) == 1
    @test contains(stock, _runtime_text(:sortable_table_styles)) && contains(stock, _runtime_text(:caption_style))
    @test all(f -> contains(repr("text/html", htmx(h.p("x"))), f), functions)
    # The shell's block is sortable_table_js() without the master/detail half
    # that its comparison block already holds.
    @test _runtime_text(:sortable_table) == _runtime_text(:table_runtime) * _runtime_text(:master_detail)
    @test startswith(_runtime_text(:comparison), _runtime_text(:master_detail))
    # tables=false leaves the table runtime out; the master/detail runtime stays.
    without = repr("text/html", HTMXObjects.pico_page(h.p("x"); tables=false))
    @test !any(f -> contains(without, f), functions)
    @test !contains(without, _runtime_text(:caption_style))
    @test count("function htmxoMdToggle(", without) == 1

    # An app's own copies of what the shell carries are left out rather than
    # shipped twice; its other elements keep their place.
    own = h.style(Raw(".mine{color:red}"))
    helpers = (sortable_table_js(), sortable_table_styles(), caption_style(), download_table_js(), master_detail_js())
    @test repr("text/html", HTMXObjects.pico_page(h.p("x"); extra_head=(h.title("T"), helpers..., own))) ==
        repr("text/html", HTMXObjects.pico_page(h.p("x"); extra_head=(h.title("T"), own)))
    # Without the table runtime the table helpers are the app's own again;
    # only the master/detail copy, which the shell still carries, is left out.
    kept = repr("text/html", HTMXObjects.pico_page(h.p("x"); tables=false, extra_head=helpers))
    @test all(f -> count(f, kept) == 1, functions)
    @test kept == repr("text/html", HTMXObjects.pico_page(h.p("x"); tables=false, extra_head=helpers[1:4]))
    # A changed or attributed copy is not the helper, so it stays.
    tweaked = h.script(Raw(_runtime_text(:sortable_table) * "\n// app tweak"))
    attributed = h.style(Raw(_runtime_text(:caption_style)); media="print")
    changed = repr("text/html", HTMXObjects.pico_page(h.p("x"); extra_head=(tweaked, attributed)))
    @test contains(changed, "// app tweak") && contains(changed, "media=\"print\"")

    # A linked shell links its table blocks once and still leaves the copies out.
    kw = (; assets=:vendor, pico_version=HTMXObjects._PICO_VERSION, runtime=:linked)
    linked = repr("text/html", HTMXObjects.pico_page(h.p("x"); kw..., extra_head=(helpers..., htmxo_gallery_styles())))
    for file in ("table_runtime.js", "sortable_table_styles.css", "caption_style.css", "download_table.js",
                 "gallery_styles.css")
        @test count("/vendor/htmxo/$file?v=", linked) == 1
    end
    @test !contains(linked, "htmxo/sortable_table.js") && !contains(linked, "htmxo/master_detail.js")
    @test !contains(repr("text/html", HTMXObjects.pico_page(h.p("x"); kw..., tables=false)), "table_runtime")
end

@testitem "sort header controls render as heading text under Pico" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', function() {
                const out = document.body.dataset, css = e => getComputedStyle(e);
                const control = document.querySelector('thead th > .htmxo-sort-control');
                const th = control.closest('th'), plain = document.getElementById('plain');
                // Positive control: Pico is loaded and styles an ordinary button: a
                // solid border in the page's font, where the browser alone draws an
                // outset border in a smaller system font. Its colours prove nothing:
                // the browser fills the button grey, and the shell gives a button
                // without a colour class Pico's transparent slate outline.
                out.picoStylesButtons = String(css(plain).borderTopStyle === 'solid' &&
                    css(plain).fontFamily === css(document.body).fontFamily &&
                    css(plain).fontSize === css(document.body).fontSize);
                out.transparent = String(css(control).backgroundColor === 'rgba(0, 0, 0, 0)');
                out.headingColor = String(css(control).color === css(th).color);
                out.headingFont = String(css(control).fontWeight === css(th).fontWeight &&
                    css(control).fontSize === css(th).fontSize);
                out.noPadding = String(css(control).paddingLeft === '0px' && css(control).paddingTop === '0px');
                out.noBorder = String(css(control).borderTopWidth === '0px');
                out.done = '1';
            });
            """))
        content = h.main(; class="container")(
            sortable_table(["Name", "Score"], [h.tr(h.td("a"), h.td("1"))]),
            h.button("Plain"; type="button", id="plain"), driver)
        render(; pico) = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            pico || rm(joinpath(directory, "vendor", "pico.min.css"))
            fixture = joinpath(directory, "page.html")
            # The page shell exactly as an app builds it: Pico from the vendor
            # copy, and no `sortable_table_styles()` in `extra_head`.
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing,
                extra_head=(sortable_table_js(),))))
            profile = joinpath(directory, "profile")
            cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`
            dump_dom(cmd)
        end
        dom = render(; pico=true)
        @test contains(dom, "data-done=\"1\"")
        for marker in ("pico-styles-buttons", "transparent", "heading-color", "heading-font",
                       "no-padding", "no-border")
            @test contains(dom, "data-$marker=\"true\"")
        end
        # The control fails on the same page without Pico, so the markers above
        # were measured under Pico (without it they all hold trivially).
        bare = render(; pico=false)
        @test contains(bare, "data-done=\"1\"")
        @test contains(bare, "data-pico-styles-buttons=\"false\"")
    end
end

@testitem "explained column headers stay sortable" tags=[:unit] begin
    using HTMXObjects
    rows = [h.tr(h.td("2"), h.td("b")), h.tr(h.td("1"), h.td("a"))]
    help = "RK / Stan log-density time; below 1× RK is faster."
    # The reported shape: a pre-built header node is the caller's own header,
    # used as-is, so it carries no sort wiring.
    node = repr("text/html", sortable_table([h.th(h.span("Primal")), "Name"], rows))
    @test count("htmxo-sort-control", node) == 1
    table = sortable_table([ColumnSpec("Primal"; help), "Name"], rows; id="t", default_sort="Primal")
    html = repr("text/html", table)
    @test count("htmxo-sort-control", html) == 2
    th = match(r"<th[^>]*>.*?</th>"s, html).match
    @test contains(th, "onclick=\"sortTable(0, this)\"")
    @test contains(th, "data-sort-dir=\"asc\"") && contains(th, "aria-sort=\"ascending\"")
    @test contains(th, "title=\"$help\"")
    # The ⓘ is a tap target of its own beside the button: its box shows the
    # help, and a click on it stops before the <th>'s sort. The glyph has a
    # span of its own, which a line break after the space cannot split.
    @test contains(th, ">Primal</button><span class=\"htmxo-term htmxo-column-help\" aria-hidden=\"true\" " *
        "onclick=\"event.stopPropagation()\"><span class=\"htmxo-column-help-mark\"> " *
        "<span class=\"htmxo-column-help-glyph\">ⓘ</span></span>" *
        "<span class=\"htmxo-term-def\">$help</span></span>")
    # Markdown keeps the column name only.
    md = HTMXObjects.to_markdown_string(table)
    @test contains(md, "Primal") && contains(md, "Name")
    @test !contains(md, "ⓘ") && !contains(md, "log-density")
    # Without an explanation it is the String header, byte for byte.
    for spec in (ColumnSpec("Primal"), ColumnSpec("Primal"; help=" "))
        @test repr("text/html", sortable_table([spec, "Name"], rows)) ==
              repr("text/html", sortable_table(["Primal", "Name"], rows))
    end
    plain = repr("text/html", sortable_table([ColumnSpec("Primal"; help), "Name"], rows; sortable=false))
    @test contains(plain, "<th><span title=\"$help\">Primal</span><span class=\"htmxo-term htmxo-column-help\"")
    @test contains(plain, "<span class=\"htmxo-term-def\">$help</span></span></th>")
    @test !contains(plain, "htmxo-sort-control")
    # master_detail_table forwards its headers.
    tree = repr("text/html", master_detail_table([ColumnSpec("Model"; help="Pick one."), "Score"], [(; id="a")];
        key=x -> x.id, master=x -> (h.td("A"), h.td("1")), detail=x -> h.p("Detail")))
    @test contains(tree, "title=\"Pick one.\"") && count("htmxo-sort-control", tree) == 2
    @test_throws ErrorException sortable_table([h.th("Primal"), "Name"], rows; default_sort="Primal")
end

@testitem "table labels survive a consumer's own Markdown show" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: to_markdown_string
    # The reported shape: an app wraps the table in its own type whose Markdown
    # `show` delegates to the table node. That reaches HTMX.jl's serializer, not
    # `to_markdown_string`, and HTMX.jl drops a `<button>` whole, so every
    # sortable header (and every label button) came out empty: `|  |  |`.
    struct ConsumerTable
        inner
    end
    Base.show(io::IO, ::MIME"text/html", t::ConsumerTable) = show(io, MIME"text/html"(), t.inner)
    Base.show(io::IO, m::MIME"text/markdown", t::ConsumerTable) = show(io, m, t.inner)

    data = (Vessel=["Syringe-50", "Bottle-50"], Diet=["1.0", "0.81"])
    caption = CaptionSpec(; title="Bioavailability", short="Posterior median")
    items = [(id="a", name="Alpha", kind="K1"), (id="b", name="Beta", kind="K2")]
    tree = [(id="g", name="Group", kids=[(id="c", name="Child", kids=[])])]
    cells(x) = (h.td(h.strong(x.name)), h.td(x.kind))
    tables = (
        render_table(data; caption),
        sortable_table([ColumnSpec("Vessel"; help="The vessel."), "Diet"], [h.tr(h.td("a"), h.td("b"))]),
        master_detail_table(["Name", "Kind"], items; key=x -> x.id, master=cells,
            detail=x -> h.p("About ", x.name), detail_toggle=:label),
        master_detail_table(["Name"], tree; key=x -> x.id, master=x -> (h.td(x.name),),
            children=x -> x.kids, detail=x -> isempty(x.kids) ? h.p("Leaf") : nothing),
        master_detail_table(["Name", "Kind"], items; key=x -> x.id, master=cells,
            detail=x -> h.p("About"), groupings=["None" => nothing, "Kind" => x -> x.kind],
            group_by="Kind"))
    for table in tables
        @test repr("text/markdown", table) == to_markdown_string(table)
        @test repr("text/markdown", ConsumerTable(table)) == to_markdown_string(table)
        # The HTML is the same control, label inside.
        @test repr("text/html", ConsumerTable(table)) == repr("text/html", table)
    end
    @test contains(repr("text/markdown", ConsumerTable(first(tables))), "| Vessel | Diet |")
    @test contains(repr("text/markdown", ConsumerTable(tables[3])), "| **Alpha** | K1 |")
    @test contains(repr("text/markdown", ConsumerTable(tables[4])), "| Group |")
    @test contains(repr("text/markdown", ConsumerTable(tables[5])), "| **K1** (1) |")
    # A route returning the wrapper answers `Accept: text/markdown` with the labels.
    @htmx struct ConsumerTableApp
        @get table() = ConsumerTable(render_table(data; caption))
    end
    route!(ConsumerTableApp())
    response = dispatch(:GET, "/table"; headers=["Accept" => "text/markdown"])
    @test response.status == 200
    @test contains(String(response.body), "| Vessel | Diet |\n| --- | --- |\n| Syringe-50 | 1.0 |")
end

@testitem "master/detail rows read as one table, eager details after it" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: to_markdown_string, filter_errors
    struct ConsumerTable
        inner
    end
    Base.show(io::IO, m::MIME"text/markdown", t::ConsumerTable) = show(io, m, t.inner)
    items = [(id="lb-3-2", lb="LB § 3.2", ap="AP 2", grp=["A", "B"]),
             (id="lb-5-1", lb="LB § 5.1", ap="", grp=["A"])]
    master = r -> (h.td(r.lb), h.td(r.ap))
    md_table(; kw...) = master_detail_table(["LB", "Abschnitt"], items; key=r -> r.id, master, kw...)
    rows = "| LB | Abschnitt |\n| --- | --- |\n| LB § 3.2 | AP 2 |\n| LB § 5.1 |  |\n"
    # One Markdown whichever serializer writes it.
    function markdown(t)
        md = to_markdown_string(t)
        @test repr("text/markdown", t) == md
        @test repr("text/markdown", ConsumerTable(t)) == md
        md
    end

    # Details with nothing to read write nothing: html_only, nothing, a form,
    # and lazy ones, which are not on the page.
    for kw in ((; detail=r -> html_only(SemanticProse("hidden $(r.id)"))),
               (; detail=r -> nothing),
               (; detail=r -> h.form(h.input(; name="x", value="v"), h.button("Save"))),
               (; detail_url=r -> "/sec/$(r.id)"))
        @test markdown(md_table(; kw...)) == rows * "\n"
    end
    # Eager details follow the table, each under its row's label, as a
    # `SemanticDisclosure` writes its summary and body.
    eager = md_table(; detail=r -> SemanticProse("detail for $(r.id)"))
    @test markdown(eager) == rows *
        "\n::: {.htmxo-label}\n**LB § 3.2**\n:::\n\ndetail for lb-3-2\n\n::: {.htmxo-label}\n**LB § 5.1**\n:::\n\ndetail for lb-5-1"
    section = markdown(md_table(; detail=r -> SemanticSection("AP 2: Modell",
        Any[SemanticProse("**LB § 3.2**"), SemanticProse("> quote")])))
    @test startswith(section, rows * "\n::: {.htmxo-label}\n**LB § 3.2**\n:::\n\n## AP 2: Modell\n\n**LB § 3.2**\n\n> quote\n\n::: {.htmxo-label}\n**LB § 5.1**\n:::\n\n")
    # The HTML keeps every companion row; the details are not repeated.
    html = repr("text/html", eager)
    @test count("<tr id=\"detail-", html) == 2
    @test count("detail for lb-3-2", html) == 1
    @test !contains(html, "**")
    # What follows the table starts its own paragraph.
    @test markdown(h.div(eager, h.p("after"))) ==
        rows * "\n::: {.htmxo-label}\n**LB § 3.2**\n:::\n\ndetail for lb-3-2\n\n::: {.htmxo-label}\n**LB § 5.1**\n:::\n\ndetail for lb-5-1\n\nafter\n\n"
    # A label is its words: no link target or emphasis, html_only left out.
    linked = md_table(; master=r -> (h.td(h.a(h.strong(r.lb); href="/x/$(r.id)"), h.small(" (1)"),
                                          html_only(h.span(" badge"))), h.td(r.ap)),
                      detail=r -> h.p("linked $(r.id)"))
    @test contains(markdown(linked), "\n\n::: {.htmxo-label}\n**LB § 3.2 (1)**\n:::\n\nlinked lb-3-2\n\n::: {.htmxo-label}\n**LB § 5.1 (1)**\n:::\n\nlinked lb-5-1")
    # A captioned table's details follow its figure.
    captioned = markdown(md_table(; detail=r -> h.p("cap $(r.id)"), caption=CaptionSpec(; title="Completeness"), id="req"))
    @test endswith(captioned, "**Completeness**\n:::\n\n::: {.htmxo-label}\n**LB § 3.2**\n:::\n\ncap lb-3-2\n\n::: {.htmxo-label}\n**LB § 5.1**\n:::\n\ncap lb-5-1")
    @test !contains(captioned, "| cap ")
    # Grouped header columns, the label button, search and selection.
    for kw in ((; header_groups=["Both" => 1:2]), (; detail_toggle=:label),
               (; searchable=true, selectable="sel", id="ss"))
        md = markdown(md_table(; detail=r -> h.p("d $(r.id)"), kw...))
        @test endswith(md, "\n\n::: {.htmxo-label}\n**LB § 3.2**\n:::\n\nd lb-3-2\n\n::: {.htmxo-label}\n**LB § 5.1**\n:::\n\nd lb-5-1")
        @test count("\n|", md) == 3
    end
    # A hierarchy: every row's detail, branches included, in row order.
    tree = [(id="root", lb="Root", ap="", kids=[(id="leaf1", lb="Leaf 1", ap="x", kids=[]),
                                                 (id="leaf2", lb="Leaf 2", ap="y", kids=[])])]
    @test markdown(master_detail_table(["Name", "Val"], tree; key=r -> r.id, master,
            children=r -> r.kids, detail=r -> h.p("tree $(r.id)"))) ==
        "| Name | Val |\n| --- | --- |\n| Root |  |\n| Leaf 1 | x |\n| Leaf 2 | y |\n\n" *
        "::: {.htmxo-label}\n**Root**\n:::\n\ntree root\n\n::: {.htmxo-label}\n**Leaf 1**\n:::\n\ntree leaf1\n\n::: {.htmxo-label}\n**Leaf 2**\n:::\n\ntree leaf2"
    @test markdown(master_detail_table(["Name", "Val"], tree; key=r -> r.id, master,
            children=r -> r.kids, detail_url=r -> isempty(r.kids) ? "/t/$(r.id)" : nothing)) ==
        "| Name | Val |\n| --- | --- |\n| Root |  |\n| Leaf 1 | x |\n| Leaf 2 | y |\n\n"
    # A leaf listed under two groups is one item: its detail is written once.
    @test markdown(md_table(; detail=r -> h.p("grp $(r.id)"),
            groupings=["Group" => r -> r.grp, "None" => nothing])) ==
        "| LB | Abschnitt |\n| --- | --- |\n| **A** (2) |  |\n| LB § 3.2 | AP 2 |\n| LB § 5.1 |  |\n" *
        "| **B** (1) |  |\n| LB § 3.2 | AP 2 |\n\n::: {.htmxo-label}\n**LB § 3.2**\n:::\n\ngrp lb-3-2\n\n::: {.htmxo-label}\n**LB § 5.1**\n:::\n\ngrp lb-5-1"
    # Hand-built pairs in a `sortable_table`: no one-cell rows either.
    pairs = Any[]
    for r in items
        append!(pairs, master_detail_pair(r.id, master(r), h.p("pair $(r.id)"), 2))
    end
    @test markdown(sortable_table(["LB", "Abschnitt"], pairs; id="hb")) == rows * "\n"
    @test count("<tr id=\"detail-", repr("text/html", sortable_table(["LB", "Abschnitt"], pairs))) == 2
    # `?error` still reaches an error inside a detail row.
    errors = filter_errors(md_table(; detail=r -> h.div(h.p("ok"), h.span("boom $(r.id)"; data_error="true"))))
    @test count("boom lb-", repr("text/html", errors)) == 2
    @test contains(repr("text/html", errors), "<tr id=\"detail-lb-3-2\"")
end

@testitem "explained column headers sort and export their label" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', async function() {
                const out = document.body.dataset;
                const body = document.getElementById('explained'), table = body.closest('table');
                const control = table.tHead.rows[0].cells[0].querySelector('.htmxo-sort-control');
                const order = () => Array.from(body.rows).map(r => r.cells[1].textContent).join(',');
                out.title = String(control.title === 'Log-density time.');
                out.initial = String(order() === 'b,a,c');
                control.click();
                out.ascending = String(order() === 'a,b,c');
                control.click();
                out.descending = String(order() === 'c,b,a' &&
                    table.tHead.rows[0].cells[0].getAttribute('aria-sort') === 'descending');
                const createURL = URL.createObjectURL, anchorClick = HTMLAnchorElement.prototype.click;
                let blob = null;
                URL.createObjectURL = b => { blob = b; return 'blob:test'; };
                HTMLAnchorElement.prototype.click = function() {};
                try { downloadTableCsv(body, 'explained.csv'); } finally {
                    URL.createObjectURL = createURL; HTMLAnchorElement.prototype.click = anchorClick;
                }
                const csv = blob ? await blob.text() : '';
                out.csvHeader = String(csv.split('\n')[0] === 'Primal,Name');
                out.done = '1';
            });
            """))
        table = sortable_table([ColumnSpec("Primal"; help="Log-density time."), "Name"],
            [h.tr(h.td("2"), h.td("b")), h.tr(h.td("1"), h.td("a")), h.tr(h.td("3"), h.td("c"))];
            id="explained")
        page = string("<!doctype html><html><head>", repr("text/html", sortable_table_js()),
            repr("text/html", download_table_js()), "</head><body>", repr("text/html", table),
            repr("text/html", driver), "</body></html>")
        dom = mktempdir() do directory
            fixture = joinpath(directory, "page.html")
            write(fixture, page)
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        for marker in ("title", "initial", "ascending", "descending", "csv-header")
            @test contains(dom, "data-$marker=\"true\"")
        end
    end
end

@testitem "CSV download keeps the lines a cell shows" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', async function() {
                const createURL = URL.createObjectURL, anchorClick = HTMLAnchorElement.prototype.click;
                let blob = null;
                URL.createObjectURL = b => { blob = b; return 'blob:test'; };
                HTMLAnchorElement.prototype.click = function() {};
                try { downloadTableCsv(document.getElementById('lines'), 'lines.csv'); } finally {
                    URL.createObjectURL = createURL; HTMLAnchorElement.prototype.click = anchorClick;
                }
                document.body.dataset.csv = blob ? await blob.text() : '';
                document.body.dataset.done = '1';
            });
            """))
        rows = [h.tr(h.td("gut"), h.td(h.strong("6,28"), h.br(), h.small("6,01–6,55")),
                     h.td(h.div("a"), h.div("b, \"c\"")), h.td("\n   x\n   y  "), h.td("6,28 €/m²"))]
        table = sortable_table(["Wohnlage", h.th("Baujahr", h.br(), "bis 1918"), "Liste", "Text", "Miete"], rows;
            id="lines", download=false)
        page = string("<!doctype html><html><head><meta charset=\"utf-8\">", repr("text/html", sortable_table_js()),
            repr("text/html", download_table_js()), "</head><body>", repr("text/html", table),
            repr("text/html", driver), "</body></html>")
        dom = mktempdir() do directory
            fixture = joinpath(directory, "page.html")
            write(fixture, page)
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        csv = match(r"data-csv=\"([^\"]*)\"", dom)
        @test !isnothing(csv)
        expected = "Wohnlage,Baujahr bis 1918,Liste,Text,Miete\ngut,\"6,28\n6,01–6,55\",\"a\nb, \"\"c\"\"\",x y,\"6,28 €/m²\""
        unescape(s) = replace(s, "&quot;" => "\"", "&#10;" => "\n", "&amp;" => "&", "&lt;" => "<", "&gt;" => ">")
        @test unescape(csv.captures[1]) == expected
    end
end

@testitem "a table's controls share one toolbar line that sticks with its header" tags=[:unit] begin
    using HTMXObjects
    toolbars(html) = [m.match for m in eachmatch(r"<div class=\"htmxo-table-toolbar\"[^>]*>", html)]
    items = [(; id="r$i", name="Item $i", kind=isodd(i) ? "odd" : "even") for i in 1:4]
    grouped(; kw...) = repr("text/html", master_detail_table(["Name", "Kind"], items;
        key=x -> x.id, master=x -> (h.td(x.name), h.td(x.kind)), detail=x -> h.p(x.id),
        groupings=["None" => nothing, "Kind" => x -> x.kind], group_by="None",
        searchable=true, selectable="sel", id="grouped", kw...))
    html = grouped()
    # One line holds the search field, Group by and the selection bar, in that order.
    @test toolbars(html) == ["<div class=\"htmxo-table-toolbar\" data-htmxo-sticky=\"\">"]
    line = html[findfirst("class=\"htmxo-table-toolbar\"", html).start:findfirst("<table", html).start]
    search, controls, bar = (findfirst(s, line) for s in ("type=\"search\"", "class=\"htmxo-tree-controls\"",
        "class=\"htmxo-selection-bar\""))
    @test !isnothing(search) && !isnothing(controls) && !isnothing(bar)
    @test search.start < controls.start < bar.start
    @test count("class=\"htmxo-selection-bar\"", html) == 1
    @test contains(html, r"<table[^>]*data-htmxo-sticky=\"\"")
    # `sticky=false`: the same line, nothing marked to stick.
    off = grouped(sticky=false)
    @test toolbars(off) == ["<div class=\"htmxo-table-toolbar\">"]
    @test !contains(off, "data-htmxo-sticky")
    # A table without a search field: the selection bar is its toolbar.
    rows = [h.tr(h.td("a"); data_htmxo_select_key="a")]
    selecting = repr("text/html", sortable_table(["Name"], rows; selectable="rows"))
    @test toolbars(selecting) == ["<div class=\"htmxo-table-toolbar\" data-htmxo-sticky=\"\">"]
    @test contains(selecting, "class=\"htmxo-selection-bar\"") && !contains(selecting, "type=\"search\"")
    # A table without controls has no toolbar; its header still sticks.
    plain = repr("text/html", render_table((; name=["a", "b"])))
    @test isempty(toolbars(plain)) && contains(plain, r"<table[^>]*data-htmxo-sticky=\"\"")
    # A hierarchy without a search field or controls keeps the hidden scaffold.
    tree = repr("text/html", master_detail_table(["Name"], [(; key="g", children=[(; key="l", children=())])];
        key=x -> x.key, master=x -> (h.td(x.key),), children=x -> x.children))
    @test only(toolbars(tree)) == "<div class=\"htmxo-table-toolbar\" data-htmxo-sticky=\"\" hidden=\"true\">"
    # The toolbar is HTML only: Markdown keeps the table without it.
    md = repr("text/markdown", master_detail_table(["Name", "Kind"], items;
        key=x -> x.id, master=x -> (h.td(x.name), h.td(x.kind)), detail=x -> h.p(x.id),
        searchable=true, selectable="sel"))
    @test contains(md, "| Item 1") && !contains(md, "Search") && !contains(md, "selected")
    styles = repr("text/html", htmxo_utility_styles())
    @test contains(styles, ".htmxo-table-toolbar[data-htmxo-sticky] { position: sticky;")
    @test contains(styles, "table[data-htmxo-sticky] > thead { position: sticky;")
    # Borders that stick with the header's cells (snag rendered-a-maste-8560643d).
    @test contains(styles, "table[data-htmxo-sticky] { border-collapse: separate; border-spacing: 0; }")
    @test contains(styles, ".table-wrap[data-htmxo-width=\"wide\"]")
    @test contains(styles, ":is(td, th) .table-wrap[data-htmxo-width=\"wide\"] { max-height:")
end

@testitem "refreshing a wide table keeps the following section in place before settle" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        function sections(cols)
            table = render_table((; (Symbol("Dose_$j") => collect(1:64) for j in 1:cols)...);
                download=false, searchable=true)
            (SemanticSection("Summary", table), SemanticSection("Percentiles", table))
        end
        # Five columns fit, nine overflow. Only a wide table should take the
        # height of its frame, including room for its search toolbar.
        style = h.style(Raw("#result { width: 700px; } #result :is(td, th) { min-width: 90px; }"))
        driver = h.script(Raw(raw"""
            window.addEventListener('load', async () => {
                const result = document.getElementById('result'), out = document.body.dataset;
                const wrap = () => result.querySelector('.table-wrap');
                const top = () => result.querySelectorAll('.htmxo-semantic-section')[1].offsetTop;
                for (const mode of ['wide', 'fits']) {
                    const markup = document.getElementById(mode).innerHTML;
                    htmx.swap(result, markup, {swapStyle: 'innerHTML', settleDelay: 0});
                    await new Promise(resolve => setTimeout(resolve, 50));
                    const before = top(), old = wrap();
                    out[mode + 'Control'] = String(old.dataset.htmxoWidth === mode &&
                        (old.scrollHeight > old.clientHeight) === (mode === 'wide'));
                    htmx.swap(result, markup, {swapStyle: 'innerHTML', settleDelay: 100});
                    // At this microtask checkpoint no later task (htmx settle
                    // or a resize timer) could have corrected the first frame.
                    await Promise.resolve();
                    out[mode + 'Stable'] = String(wrap() !== old && wrap().dataset.htmxoWidth === mode &&
                        Math.abs(top() - before) <= 1);
                    await new Promise(resolve => setTimeout(resolve, 120));
                }
            });
            """))
        content = h.main(style, h.div(; id="result")(),
            h.template(; id="wide")(sections(9)...), h.template(; id="fits")(sections(5)...), driver)
        dom = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:htmx, :pico))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, hyperscript_version=nothing, preload_version=nothing)))
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1000 --virtual-time-budget=3000 --dump-dom --user-data-dir=$(joinpath(directory, "profile")) file://$fixture`)
        end
        for mode in ("wide", "fits"), check in ("control", "stable")
            @test contains(dom, "data-$mode-$check=\"true\"")
        end
    end
end

@testitem "a table that fits its column stays in the page when something in a row pokes out" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', () => setTimeout(() => {
                const out = document.body.dataset;
                const box = e => e.getBoundingClientRect();
                const wrapOf = id => document.querySelector('#' + id + ' .table-wrap');
                const master = key => document.getElementById('detail-' + key).previousElementSibling;
                // Open one row 40 rows down the way a reader does, with the row in the
                // window, and report what that did to the page.
                const openRow = (name, key, then) => {
                    const wrap = wrapOf('s-' + name), row = master(key);
                    window.scrollTo(0, box(row).top + scrollY - 400);
                    const before = {top: box(row).top, height: document.documentElement.scrollHeight};
                    out[name + 'FitsBefore'] = String(wrap.dataset.htmxoWidth === 'fits');
                    row.querySelector('td').click();
                    // A one-shot `--dump-dom` run renders no frames, so the ResizeObserver
                    // that measures after a row opens never fires: queue what it queues.
                    htmxoStickyQueue(wrap);
                    htmxoStickyQueue(wrap.querySelector(':scope > table'));
                    setTimeout(() => {
                        out[name + 'Fits'] = String(wrap.dataset.htmxoWidth === 'fits' && getComputedStyle(wrap).overflowY === 'visible');
                        // The clicked row does not move and the page only grows.
                        out[name + 'RowStays'] = String(Math.abs(box(row).top - before.top) <= 1);
                        out[name + 'PageGrows'] = String(document.documentElement.scrollHeight >= before.height);
                        // Control: the content really does stick out of the wrapper.
                        out[name + 'PokesOut'] = String(wrap.scrollWidth > wrap.clientWidth + 1);
                        then();
                    }, 50);
                };
                openRow('poke', 'p40', () => {
                    openRow('block', 'b40', () => {
                        // Control: a table wider than its column is still that box.
                        const w = wrapOf('s-wide');
                        out.wideBoxed = String(w.dataset.htmxoWidth === 'wide' && getComputedStyle(w).overflowY === 'auto' &&
                            w.querySelector(':scope > table').offsetWidth > w.clientWidth + 1);
                        out.done = '1';
                    });
                });
            }, 100));
            """))
        items = [(; id=i, name="Item $i") for i in 1:60]
        rows(prefix, detail) = master_detail_table(["Name"], items; key=x -> "$prefix$(x.id)",
            master=x -> (h.td(x.name),), detail=detail, searchable=true)
        # A few pixels past the column's edge, and a block far wider than it.
        poke = rows("p", x -> h.div(; style="margin-right:-12px")("Detail $(x.id)"))
        block = rows("b", x -> h.div(; style="width:3000px")("Detail $(x.id)"))
        wide = render_table((; (Symbol("column_$j") => ["value $i/$j" for i in 1:60] for j in 1:30)...);
            download=false, searchable=true)
        content = h.main(; class="container")(h.section(; id="s-poke")(poke),
            h.section(; id="s-block")(block), h.section(; id="s-wide")(wide), driver)
        dom = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing)))
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,900 --virtual-time-budget=3000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        for section in ("poke", "block"), marker in ("fits-before", "fits", "row-stays", "page-grows", "pokes-out")
            @test contains(dom, "data-$section-$marker=\"true\"")
        end
        @test contains(dom, "data-wide-boxed=\"true\"")
    end
end

@testitem "table controls and headers stay in view while the rows scroll" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', () => setTimeout(() => {
                const out = document.body.dataset;
                const box = e => e.getBoundingClientRect();
                const near = (a, b) => Math.abs(a - b) <= 1;
                const parts = id => { const s = document.getElementById(id), t = s.querySelector('table');
                    return {t, tb: s.querySelector('.htmxo-table-toolbar'), wrap: t.parentElement}; };
                const into = t => window.scrollTo(0, box(t).top + scrollY + 600);
                // The grouped table: one control line; scrolled, it sits at the
                // window top with the header just below it.
                const g = parts('s-grouped');
                const tops = Array.from(g.tb.children).filter(c => !c.hidden).map(c => box(c).top);
                out.oneLine = String(tops.length === 3 && Math.max(...tops) - Math.min(...tops) < 8);
                out.fits = String(g.wrap.dataset.htmxoWidth === 'fits');
                into(g.t);
                out.toolbarTop = String(near(box(g.tb).top, 0));
                out.headBelow = String(near(box(g.t.tHead).top, box(g.tb).bottom));
                // Keyboard moves keep the active row below the header.
                const rows = Array.from(g.t.tBodies[0].querySelectorAll(':scope > tr[aria-selected]'));
                rows[30].click();
                window.scrollTo(0, box(rows[30]).top + scrollY - box(g.t.tHead).bottom - 2);
                for (let i = 0; i < 3; i++) document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {key: 'k', bubbles: true}));
                out.keyRow = String(document.activeElement === rows[27] && box(rows[27]).top >= box(g.t.tHead).bottom - 1);
                // No controls: the header alone sticks.
                const p = parts('s-plain'); into(p.t);
                out.plainHead = String(near(box(p.t.tHead).top, 0));
                // Positive control: `sticky=false` scrolls away like before.
                const o = parts('s-off'); into(o.t);
                out.offScrolls = String(box(o.t.tHead).bottom < 0 && box(o.tb).bottom < 0);
                // Wider than its column: a window-tall box with the header at its top.
                const w = parts('s-wide');
                out.wide = String(w.wrap.dataset.htmxoWidth === 'wide' && getComputedStyle(w.wrap).overflowY === 'auto' &&
                    w.wrap.clientHeight <= innerHeight - w.tb.offsetHeight + 1);
                window.scrollTo(0, box(w.wrap).top + scrollY - w.tb.offsetHeight);
                w.wrap.scrollTop = 400;
                out.wideHead = String(near(box(w.t.tHead).top, box(w.wrap).top));
                // A table in another table's detail row does not stick.
                const inner = document.querySelector('#detail-o2 table');
                window.scrollTo(0, box(inner).top + scrollY + 120);
                out.innerScrolls = String(box(inner.tHead).bottom < 0 &&
                    near(box(document.querySelector('#s-nested table').tHead).top, box(document.querySelector('#s-nested .htmxo-table-toolbar')).bottom));
                // Wider than the cell it sits in: the same box, fitting below the
                // outer line and header, so its sideways scrollbar is on screen.
                const ow = parts('s-nested-wide'), nw = document.querySelector('#detail-w1 .table-wrap');
                window.scrollTo(0, box(nw).top + scrollY - ow.tb.offsetHeight - ow.t.tHead.offsetHeight);
                out.nestedWide = String(nw.dataset.htmxoWidth === 'wide' && getComputedStyle(nw).overflowY === 'auto' &&
                    near(box(nw).top, box(ow.t.tHead).bottom) && box(nw).bottom <= innerHeight + 1);
                // Its header stays at the box top, opaque, and slides under the outer one.
                const nh = nw.querySelector(':scope > table').tHead;
                nw.scrollTop = 300;
                out.nestedWideHead = String(near(box(nh).top, box(nw).top) &&
                    getComputedStyle(nh.querySelector('th')).backgroundColor === getComputedStyle(document.documentElement).backgroundColor);
                window.scrollBy(0, 200);
                const oh = box(ow.t.tHead), hit = document.elementFromPoint(oh.left + 20, oh.top + oh.height / 2);
                out.nestedWideUnder = String(box(nh).top < oh.bottom && !!hit && ow.t.tHead.contains(hit));
                out.done = '1';
            }, 100));
            """))
        items = [(; id="r$i", name="Item $i " * repeat("x", i % 9), kind=["a", "b", "c"][1 + i % 3]) for i in 1:80]
        grouped = master_detail_table(["Name", "Kind"], items;
            key=x -> x.id, master=x -> (h.td(x.name), h.td(x.kind)), detail=x -> h.p(x.id),
            groupings=["None" => nothing, "Kind" => x -> x.kind], group_by="None",
            searchable=true, selectable="sel")
        long(n; kw...) = render_table((; name=["Row $i" for i in 1:n], value=collect(1:n)); download=false, kw...)
        widecols(n) = render_table((; (Symbol("column_$j") => ["value $i/$j" for i in 1:n] for j in 1:30)...);
            download=false, searchable=true)
        wide = widecols(60)
        inner(i) = sortable_table(["Inner"], [h.tr(h.td("inner $i.$k")) for k in 1:12]; searchable=true)
        nested = master_detail_table(["Outer"], 1:12; key=i -> "o$i", master=i -> (h.td("Outer $i"),),
            detail=inner, initially_open=i -> i == 2, searchable=true)
        nested_wide = master_detail_table(["Outer"], 1:4; key=i -> "w$i", master=i -> (h.td("Outer $i"),),
            detail=i -> widecols(40), initially_open=i -> i == 1, searchable=true)
        fixed = h.style(Raw("#s-nested-wide table:not(td table) { table-layout: fixed; width: 100%; }"))
        filler = h.p(repeat("Filler text. ", 200))
        content = h.main(; class="container")(filler,
            h.section(; id="s-grouped")(grouped), filler, h.section(; id="s-plain")(long(60)), filler,
            h.section(; id="s-off")(long(40; searchable=true, sticky=false)), filler,
            h.section(; id="s-wide")(wide), filler, h.section(; id="s-nested")(nested), filler,
            h.section(; id="s-nested-wide")(fixed, nested_wide), filler, filler, driver)
        dom = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing)))
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,900 --virtual-time-budget=3000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        for marker in ("one-line", "fits", "toolbar-top", "head-below", "key-row", "plain-head",
                       "off-scrolls", "wide", "wide-head", "inner-scrolls", "nested-wide", "nested-wide-head",
                       "nested-wide-under")
            @test contains(dom, "data-$marker=\"true\"")
        end
    end
end

@testitem "a stuck two-row header lets no row show through it" setup=[TabsetBrowser] tags=[:browser] begin
    # Snag rendered-a-maste-8560643d: under a `header_groups` heading, the rows
    # scrolled beneath the stuck header showed through the 3 px strip between the
    # heading and its leaves, and the header's bottom rule scrolled away with
    # them: the browser paints Pico's collapsed borders with the table, not with
    # the stuck header. What the screen shows is read from a real capture.
    using HTMXObjects, HTTP
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        arms = [(; id="a$i", name="Arm $i") for i in 1:60]
        timing = h.td(h.strong("1.4 ms"), h.br(), h.small("first 100 steps 2.3 ms · last 17 ms"))
        table(id) = master_detail_table([ColumnSpec("Arm"), "T = 100", "T = 1,000", "T = 10,000", "Correctness"], arms;
            key=a -> "$id-$(a.id)", master=a -> (h.td(a.name), timing, timing, timing, h.td("passed")),
            detail=a -> h.p(a.name), header_groups=["Mean step time" => 2:4], id)
        # The body cells are red, so red inside the stuck header is a row showing
        # through it. Control: the same table with Pico's collapsed borders back
        # and without the background its header cells lay beneath them (snag
        # recipes-consumer-73045290), which covers that strip too.
        style = h.style(Raw("""
            table > tbody > tr > :is(td, th) { background-color: rgb(255, 0, 0) !important; }
            table:has(> #control) { border-collapse: collapse; }
            table:has(> #control) > thead > tr > th::after { content: none; }"""))
        filler = h.p(repeat("Filler text. ", 200))
        content = h.main(; class="container")(style, h.section(table("fixed")), filler,
            h.section(table("control")), filler, filler)
        mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            page = joinpath(directory, "page.html")
            write(page, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing)))
            profile = joinpath(directory, "profile")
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
                    find(id) = "document.getElementById('$id').closest('table')"   # `id` names the <tbody>
                    # Scroll the table's rows under its stuck header and capture the
                    # header (whole pixels inside its box only), as a PNG.
                    function capture(id)
                        box = evaluate(b, "(t => { window.scrollTo(0, t.getBoundingClientRect().top + scrollY + 500); " *
                            "const r = t.tHead.getBoundingClientRect(), x = Math.ceil(r.left), y = Math.ceil(r.top); " *
                            "return [x + scrollX, y + scrollY, Math.floor(r.right) - x, Math.floor(r.bottom) - y].join(' '); })($(find(id)))")
                        x, y, w, hgt = parse.(Int, split(box))
                        reply = TabsetBrowser.call(b, "Page.captureScreenshot",
                            "{\"format\":\"png\",\"clip\":{\"x\":$x,\"y\":$y,\"width\":$w,\"height\":$hgt,\"scale\":1}}")
                        String(match(r"\"data\":\"([^\"]+)\"", reply)[1])
                    end
                    # Read a capture back through a canvas: its red pixels, and how many
                    # pixels of the row 2 px above its bottom (the bottom rule) have
                    # the rule's colour, of how many.
                    function painted(png, id)
                        answer = evaluate(b, "new Promise(done => { const img = new Image(); img.onload = () => { " *
                            "const c = document.createElement('canvas'); c.width = img.width; c.height = img.height; " *
                            "const g = c.getContext('2d'); g.drawImage(img, 0, 0); " *
                            "const px = g.getImageData(0, 0, c.width, c.height).data; " *
                            "const rule = getComputedStyle($(find(id)).tHead.rows[1].cells[0]).borderBottomColor.match(/\\d+/g).map(Number); " *
                            "let red = 0, on = 0; for (let i = 0; i < px.length; i += 4) if (px[i] > 200 && px[i + 1] < 80 && px[i + 2] < 80) red++; " *
                            "for (let x = 0, y = c.height - 2; x < c.width; x++) { const i = 4 * (y * c.width + x); " *
                            "if (Math.abs(px[i] - rule[0]) + Math.abs(px[i + 1] - rule[1]) + Math.abs(px[i + 2] - rule[2]) <= 6) on++; } " *
                            "done([red, on, c.width].join(' ')); }; img.src = 'data:image/png;base64,$png'; })")
                        parse.(Int, split(answer))
                    end
                    for scheme in ("light", "dark")
                        @testset "$scheme" begin
                            TabsetBrowser.call(b, "Emulation.setEmulatedMedia",
                                "{\"features\":[{\"name\":\"prefers-color-scheme\",\"value\":\"$scheme\"}]}")
                            TabsetBrowser.call(b, "Page.navigate", "{\"url\":\"file://$page\"}")
                            sleep(0.1)
                            @test wait_for(b, "document.readyState === 'complete' && " *
                                "document.querySelectorAll('.table-wrap[data-htmxo-width=fits]').length === 2")
                            @test evaluate(b, "String(matchMedia('(prefers-color-scheme: dark)').matches)") == string(scheme == "dark")
                            # Opaque from top to bottom, its bottom rule drawn across its width.
                            red, on, width = painted(capture("fixed"), "fixed")
                            @test red == 0
                            @test on >= 0.98 * width
                            # Control: collapsed borders let the red rows through, and
                            # the bottom rule is gone.
                            red, on, width = painted(capture("control"), "control")
                            @test red > 0
                            @test on < 0.5 * width
                        end
                    end
                end
            finally
                kill(process)
                timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
            end
        end
    end
end

@testitem "a table's controls stay inside a column narrower than their line" setup=[ChromeDump] tags=[:browser] begin
    # Snag table-toolbar-se-6067c202: RegionExplorer's view pane (274 px at a
    # 80 % map share) held a searchable table whose search label kept its text,
    # field and count on one line, 486 px wide, and widened the page.
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', () => setTimeout(() => {
                const out = document.body.dataset;
                const box = e => e.getBoundingClientRect();
                // A section's toolbar parts whose right edge passes the section's.
                const past = s => Array.from(s.querySelectorAll('.htmxo-table-toolbar *'))
                    .filter(e => box(e).width > 0 && box(e).right > box(s).right + 0.5).length;
                const label = s => s.querySelector('.htmxo-table-toolbar > label');
                const field = s => label(s).querySelector(':scope > input[type="search"]');
                for (const s of document.querySelectorAll('section[data-narrow]')) out[s.id] = String(past(s) === 0);
                out.page = String(document.documentElement.scrollWidth <= document.documentElement.clientWidth);
                // The label wraps rather than squeezing its field.
                out.fieldUsable = String(box(field(document.getElementById('n1'))).width >= 127);
                // A column wide enough keeps the label on one line.
                const w = document.getElementById('w1'), l = label(w), f = field(w);
                out.wideOneLine = String(l.offsetHeight <= f.offsetHeight + 2 &&
                    Math.abs(box(f).top - box(l.querySelector(':scope > small')).top) < 8);
                // Control: the old rules (one unwrapped line, an 8rem field, an
                // unbreakable count) poke out of the same column and widen the page.
                const c = document.getElementById('ctrl');
                c.hidden = false;
                out.controlPokesOut = String(past(c) > 0 &&
                    document.documentElement.scrollWidth > document.documentElement.clientWidth);
                out.done = '1';
            }, 100));
            """))
        items = [(; id="r$i", name="Messstelle $i", land=["Niedersachsen", "Hessen", "Thüringen"][1 + i % 3]) for i in 1:24]
        long = table_texts(:de; search="Messstellen suchen (Name oder Kennung)", count="{shown} von {total} Messstellen")
        md(id, texts; kw...) = master_detail_table(["Messstelle", "Land"], items; key=x -> "$id-$(x.id)",
            master=x -> (h.td(x.name), h.td(x.land)), detail=x -> h.p(x.id), searchable=true, texts, kw...)
        full(id) = md(id, table_texts(:de); groupings=["Keine" => nothing, "Land" => x -> x.land],
            group_by="Keine", selectable="sel-$id")
        sortable(id) = sortable_table(["Name"], [h.tr(h.td(x.name)) for x in items]; searchable=true, id)
        column(id, width, table; narrow=true, hidden=false) = h.section(; id, hidden,
            style="margin: 0 0 2rem auto; width: $(width)px", (narrow ? (; data_narrow="") : (;))...)(table)
        old = h.style(Raw("""
            #ctrl .htmxo-table-toolbar > label { flex-wrap: nowrap; min-width: auto; }
            #ctrl .htmxo-table-toolbar > label > input[type="search"] { min-width: 8rem; }
            #ctrl .htmxo-table-toolbar > label > small { white-space: nowrap; }"""))
        content = h.main(; class="container")(old,
            column("n1", 274, md("n1", long)), column("n2", 274, full("n2")), column("n3", 274, sortable("n3-body")),
            column("n4", 140, md("n4", long)), column("n5", 140, full("n5")),
            column("w1", 1100, md("w1", table_texts(:de)); narrow=false),
            column("ctrl", 274, md("ctrl", long); narrow=false, hidden=true), driver)
        dom = mktempdir() do directory
            copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; assets="vendor",
                pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                hyperscript_version=nothing, preload_version=nothing)))
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,900 --virtual-time-budget=3000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        for marker in ("n1", "n2", "n3", "n4", "n5", "page", "field-usable", "wide-one-line", "control-pokes-out")
            @test contains(dom, "data-$marker=\"true\"")
        end
    end
end

@testitem "a flat table's detail state sits on its control, a treegrid row's on the row too" tags=[:unit] begin
    using HTMXObjects
    row_tag(html, id) = match(Regex("<tr[^>]*id=\"$id\"[^>]*>"), html).match
    table_tag(html) = match(r"<table[^>]*>", html).match
    items = [(; id="a", children=()), (; id="b", children=())]
    cells(x) = (h.td(x.id),)
    for kw in ((;), (; detail_toggle=:label), (; selectable="x"))
        html = repr("text/html", master_detail_table(["Name"], items; key=x -> x.id, master=cells,
            detail=x -> "body", initially_open=x -> x.id == "b", kw...))
        # Only a selectable table's rows move with the arrow keys a grid promises.
        @test contains(table_tag(html), "role=\"grid\"") == haskey(kw, :selectable)
        for (id, open) in (("a", "false"), ("b", "true"))
            @test !contains(row_tag(html, "row-$id"), "aria-expanded")
            @test contains(row_tag(html, "row-$id"), "data-htmxo-detail-open=\"$open\"")
            @test !isnothing(match(Regex("<button[^>]*aria-controls=\"detail-$id\"[^>]*aria-expanded=\"$open\""), html))
        end
    end
    # A tree or grouped table is a plain table, whose rows state their depth
    # and open state in data attributes; a selectable one is a treegrid,
    # which allows the ARIA attributes on its rows.
    for kw in ((;), (; selectable="x"))
        tree = repr("text/html", master_detail_table(["Name"], items; key=x -> x.id, master=cells,
            children=x -> x.children, detail=x -> "body", kw...))
        grouped = repr("text/html", master_detail_table(["Name"], items; key=x -> x.id, master=cells, detail=x -> "body",
            groupings=["None" => nothing, "Id" => x -> x.id], group_by=["None"], kw...))
        for html in (tree, grouped)
            treegrid = haskey(kw, :selectable)
            @test contains(table_tag(html), "role=\"treegrid\"") == treegrid
            @test !contains(table_tag(html), "role=\"grid\"")
            @test contains(row_tag(html, "row-a"), "data-htmxo-level=\"1\"")
            @test contains(row_tag(html, "row-a"), "aria-level=\"1\"") == treegrid
            @test contains(row_tag(html, "row-a"), "aria-expanded=\"false\"") == treegrid
            @test contains(row_tag(html, "row-a"), "data-htmxo-detail-open=\"false\"")
        end
    end
    # A hand-built pair has no control of its own, so its row keeps the state.
    master, _ = master_detail_pair("a", (h.td("a"),), "body", 1)
    @test contains(repr("text/html", master), "aria-expanded=\"false\"")
end

@testitem "a table claims a grid role only where its rows have arrow keys" tags=[:unit] begin
    using HTMXObjects
    table_tag(node) = match(r"<table[^>]*>", repr("text/html", node)).match
    rows = [h.tr(h.td("a"); data_htmxo_select_key="a"), h.tr(h.td("b"); data_htmxo_select_key="b")]
    # A static table is a plain <table>, read with a screen reader's own
    # table commands; a selectable one moves its rows with ↑/↓.
    @test !contains(table_tag(sortable_table(["Name"], rows)), "role=")
    @test !contains(table_tag(render_table((; Name=["a", "b"]))), "role=")
    @test contains(table_tag(sortable_table(["Name"], rows; selectable="ids")), "role=\"grid\"")
    # A caller's role is written as given.
    @test contains(table_tag(sortable_table(["Name"], rows; role="grid")), "role=\"grid\"")
    @test !contains(table_tag(sortable_table(["Name"], rows; selectable="ids", role=nothing)), "role=")
    items = [(; id="g", kids=[(; id="l", kids=[])])]
    tree(; kw...) = master_detail_table(["Name"], items; key=x -> x.id, master=x -> (h.td(x.id),),
        children=x -> x.kids, detail=x -> "body", initially_open=x -> true, kw...)
    @test contains(table_tag(tree(; role="treegrid")), "role=\"treegrid\"")
    @test contains(repr("text/html", tree(; role="treegrid")), "aria-level=\"2\"")
    @test !contains(repr("text/html", tree(; selectable="ids", role=nothing)), "aria-level")
end

@testitem "a browser keeps a flat row free of aria-expanded while its detail opens and closes" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        items = [(; id="a"), (; id="b")]
        driver = h.script(Raw(raw"""
        window.addEventListener('load', function() {
            const checks = [];
            const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
            const row = document.getElementById('row-a'), detail = document.getElementById('detail-a');
            const control = row.querySelector('[data-htmxo-detail-toggle]');
            const state = (open) => detail.hidden === !open && row.dataset.htmxoDetailOpen === String(open) &&
                control.getAttribute('aria-expanded') === String(open) && !row.hasAttribute('aria-expanded');
            // Positive control: a treegrid's row (a selectable tree) does take
            // the attribute; a plain tree's row leaves it to its control.
            const treeRow = document.getElementById('row-t');
            const treeControl = treeRow.querySelector('[data-htmxo-detail-toggle]');
            const plainRow = document.getElementById('row-p');
            const plainControl = plainRow.querySelector('[data-htmxo-detail-toggle]');
            check('starts-closed', state(false));
            control.click();
            check('control-opens', state(true));
            control.click();
            check('control-closes', state(false));
            row.click();
            check('row-click-opens', state(true));
            row.click();
            check('row-click-closes', state(false));
            treeControl.click();
            check('tree-row-mirrors', treeRow.getAttribute('aria-expanded') === 'true');
            plainControl.click();
            check('plain-tree-row-free', !plainRow.hasAttribute('aria-expanded') && plainRow.dataset.htmxoDetailOpen === 'true' &&
                plainControl.getAttribute('aria-expanded') === 'true');
            const out = document.createElement('pre');
            out.id = 'checks';
            out.textContent = checks.join('\n');
            document.body.appendChild(out);
        });
        """))
        page = repr("text/html", h.html(h.head(sortable_table_js()), h.body(
            master_detail_table(["Name"], items; key=x -> x.id, master=x -> (h.td(x.id),), detail=x -> "body", id="flat"),
            master_detail_table(["Name"], [(; id="t", children=())]; key=x -> x.id, master=x -> (h.td(x.id),),
                children=x -> x.children, detail=x -> "body", id="tree", selectable="t"),
            master_detail_table(["Name"], [(; id="p", children=())]; key=x -> x.id, master=x -> (h.td(x.id),),
                children=x -> x.children, detail=x -> "body", id="plain-tree"),
            driver)))
        mktempdir() do dir
            file = joinpath(dir, "page.html")
            write(file, page)
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$(joinpath(dir, "profile")) file://$file`)
            checks = match(r"<pre id=\"checks\">([^<]*)</pre>", dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                @test length(lines) == 7
                for line in lines
                    @test endswith(line, ":true")
                end
            end
        end
    end
end
