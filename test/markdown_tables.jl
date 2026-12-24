using TestItemRunner

@testmodule MarkdownTableFixtures begin
    using HTMXObjects, CommonMark
    import HTMX

    function nodes(node, tag)
        out = HTMX.Node[]
        function visit(x)
            # A sort button is a control whose label belongs to the document.
            x isa HTMXObjects._LabelledControl && return visit(x.control)
            x isa HTMX.Node || return
            HTMX.tag(x) === tag && push!(out, x)
            foreach(visit, HTMX.children(x))
        end
        visit(node)
        out
    end
    attr(node, key) = get(HTMX.attrs(node), key, nothing)
    classes(node) = split(string(something(attr(node, :class), "")))

    # A renderer that keeps its tables plain, as `render_markdown` documents:
    # it overrides the `Table` method (and `TableCell`, alignment kept).
    struct PlainTables <: MarkdownRenderer end
    HTMXObjects.markdown_node(r::PlainTables, ::CommonMark.Table, n, rules, context) =
        h.div(; class="table-wrap")(h.table(markdown_children(r, n, rules, context)...))
    HTMXObjects.markdown_node(r::PlainTables, t::CommonMark.TableCell, n, rules, context) =
        (t.header ? h.th : h.td)(markdown_children(r, n, rules, context)...;
            HTMXObjects._md_cell_align_attrs(t.align)...)

    # A renderer whose cells say how they sort: the table keeps their keys.
    struct KeyedCells <: MarkdownRenderer end
    function HTMXObjects.markdown_node(r::KeyedCells, t::CommonMark.TableCell, n, rules, context)
        kids = markdown_children(r, n, rules, context)
        t.header ? h.th(kids...) : h.td(kids...; data_sort_value="k" * string(t.column))
    end

    # The tender table the KB's own renderer was built for (decision `1cwlyr6`).
    const TENDERS = """
    | Rank | Buyer | Deadline | EUR volume |
    |---:|---|---|---:|
    | 1 | DFG | 30.11.2026 | €1.2M |
    | 2 | AvH | 2026-01-15 | 450k |
    | 10 | x | rolling | 3,000,000 |
    | 5 | y | 15 Jan 2027 | TBD |
    | 3 | BMBF | Dec 1, 2026 | 2,5 Mio |
    | 4 | EU x | 2027-03 | 900 |
    """
end

@testitem "A CommonMark pipe table is a sortable_table with a sort button per header" setup=[MarkdownTableFixtures] tags=[:unit, :markdown] begin
    using HTMXObjects
    import HTMX
    F = MarkdownTableFixtures
    # Blank cells after content, as the KB's skill tables have them.
    source = "| Name | Value | Notes |\n|---|---:|:---:|\n| Gamma | 2 | y |\n| Alpha | 10 | |\n| Beta | | x |\n"
    rendered = render_markdown(source; math=false)
    html = repr("text/html", rendered)
    # Three columns and three rows: no toolbar, no search field.
    @test contains(html, "<div class=\"table-wrap\"><table class=\"striped htmxo-sortable-table\"")
    @test !contains(html, "htmxo-table-toolbar") && !contains(html, "type=\"search\"")
    headers = F.nodes(rendered, :th)
    for (i, th) in enumerate(headers)
        @test F.attr(th, :onclick) == "if(window.sortTable)sortTable($(i - 1),this)"
        @test "u-pointer" in F.classes(th)
        button = only(F.nodes(th, :button))
        @test "htmxo-sort-control" in F.classes(button)
        @test F.attr(button, :type) == "button"
        @test F.attr(button, :onclick) == "event.stopPropagation(); if(window.sortTable)sortTable($(i - 1),this.closest('th'))"
        @test only(HTMX.children(button)) == ("Name", "Value", "Notes")[i]
    end
    # CommonMark.jl reads a plain `---` as left-aligned; header and cells keep
    # the alignment as an inline style, which holds without the stylesheet.
    @test [F.attr(th, :style) for th in headers] == ["text-align: left", "text-align: right", "text-align: center"]
    # A blank cell stays a cell of its own. The number column sorts by value,
    # and a blank cell, in any column, sorts last.
    rows = F.nodes(only(F.nodes(rendered, :tbody)), :tr)
    @test all(r -> length(HTMX.children(r)) == 3, rows)
    @test all(td -> isnothing(F.attr(td, :onclick)) && isnothing(F.attr(td, :colspan)), F.nodes(rendered, :td))
    @test contains(html, "<td style=\"text-align: left\">Beta</td><td style=\"text-align: right\" data-htmxo-missing=\"\"></td><td style=\"text-align: center\">x</td>")
    @test [F.attr(HTMX.children(r)[2], Symbol("data-sort-value")) for r in rows] == ["2", "10", nothing]
    @test [haskey(HTMX.attrs(HTMX.children(r)[3]), Symbol("data-htmxo-missing")) for r in rows] == [false, true, false]
    @test all(r -> isnothing(F.attr(HTMX.children(r)[1], Symbol("data-sort-value"))), rows)

    # A header keeps its inline markup inside its button. A link cannot sit in
    # a button, and an empty header names no button: they sort on a click.
    rich = render_markdown("| `id` | [Doc](/d) | **B** | |\n|---|---|---|---|\n| 1 | 2 | 3 | 4 |\n"; math=false)
    rich_html = repr("text/html", rich)
    @test contains(rich_html, "this.closest(&#39;th&#39;))\"><code>id</code></button></th>")
    @test contains(rich_html, "<th style=\"text-align: left\" onclick=\"if(window.sortTable)sortTable(1,this)\" class=\"u-pointer\"><a href=\"/d\">Doc</a></th>")
    @test contains(rich_html, "this.closest(&#39;th&#39;))\"><strong>B</strong></button></th>")
    @test contains(rich_html, "<th style=\"text-align: left\" onclick=\"if(window.sortTable)sortTable(3,this)\" class=\"u-pointer\"></th>")
    rich_md = repr("text/markdown", rich)
    @test startswith(rich_md, "| `id` | [Doc](/d) | **B** |  |\n")
    # Four columns: the *Columns* menu, as on every `sortable_table` that wide.
    @test contains(rich_html, "htmxo-column-menu-toggle")

    # Prose renders through the same path.
    @test count("htmxo-sort-control", repr("text/html", SemanticProse(source))) == 3

    # The documented override keeps a table plain. The Markdown and a report's
    # Markdown are the plain table's, and HXML shows the table without a
    # wrapper's Julia value.
    quoted = "> | q | r |\n> |---|---|\n> | 1 | 2 |\n"
    for src in (source, quoted, F.TENDERS)
        stock = render_markdown(src)
        bare = render_markdown(src; renderer=F.PlainTables())
        bare_html = repr("text/html", bare)
        @test !contains(bare_html, "sortTable") && !contains(bare_html, "htmxo-sortable-table")
        @test repr("text/markdown", stock) == repr("text/markdown", bare)
        @test HTMXObjects.to_markdown_string(stock; report=true) ==
              HTMXObjects.to_markdown_string(bare; report=true)
        hxml = repr("application/vnd.hyperview+xml", stock)
        @test contains(hxml, "<view style=\"table striped htmxo-sortable-table\">")
        @test contains(hxml, "<text style=\"button htmxo-sort-control\">")
        @test !contains(hxml, "HtmlOnly(") && !contains(hxml, "Node(")
    end

    # A cell renderer's own sort key is kept, and its column infers none.
    keyed = render_markdown("| a | n |\n|---|---|\n| x | 1 |\n| y | 2 |\n"; renderer=F.KeyedCells())
    @test [F.attr(td, Symbol("data-sort-value")) for td in F.nodes(keyed, :td)] == ["k1", "k2", "k1", "k2"]
    @test !contains(repr("text/html", keyed), "data-htmxo-missing")
end

@testitem "A Markdown table sorts numbers and dates by value and searches from six rows" setup=[MarkdownTableFixtures] tags=[:unit, :markdown] begin
    using HTMXObjects
    import HTMX
    F = MarkdownTableFixtures
    N(text) = only(HTMXObjects._md_sort_numbers([text]))
    D = HTMXObjects._md_sort_date
    @test N("€1.2M") == 1.2e6 && N("450k") == 450e3 && N("3,000,000") == 3e6 && N("2,5 Mio") == 2.5e6
    @test N("1.234,5") == 1234.5 && N("1,234.5") == 1234.5 && N("1.234.567") == 1234567 && N("12 %") == 12
    @test N("-3") == -3 && N("−3") == -3 && N("~ 7") == 7 && N("1'234") == 1234
    @test all(isnothing, N.(["TBD", "", "v2", "039c6d7", "1.10.2", "#1"]))
    @test D("30.11.2026") == D("2026-11-30") == D("30 Nov 2026") == D("Nov 30, 2026") == D("30. November 2026")
    @test D("2026-11") == D("2026-11-01") && D("2026-11-30T12:30") > D("2026-11-30")
    @test D("1. Mär 2026") == D("2026-03-01") && D("Dez 5, 2026") == D("2026-12-05")
    @test all(isnothing, D.(["rolling", "", "2026-13-01", "2026-01-00", "31.02.2026", "Monday"]))

    t = render_markdown(F.TENDERS)
    rows = F.nodes(only(F.nodes(t, :tbody)), :tr)
    cell(r, j) = HTMX.children(r)[j]
    key(r, j) = F.attr(cell(r, j), Symbol("data-sort-value"))
    gone(r, j) = haskey(HTMX.attrs(cell(r, j)), Symbol("data-htmxo-missing"))
    # Rank is a number column; Buyer is text.
    @test [key(r, 1) for r in rows] == ["1", "2", "10", "5", "3", "4"]
    @test all(r -> isnothing(key(r, 2)) && !gone(r, 2), rows)
    # Deadline is a date column; `rolling` has no value and sorts last.
    @test [key(r, 3) for r in rows] == ["20261130000000", "20260115000000", nothing,
                                         "20270115000000", "20261201000000", "20270301000000"]
    @test [gone(r, 3) for r in rows] == [false, false, true, false, false, false]
    # EUR volume is a number column; `TBD` has no value.
    @test [key(r, 4) for r in rows] == ["1200000", "450000", "3000000", nothing, "2500000", "900"]
    @test [gone(r, 4) for r in rows] == [false, false, false, true, false, false]

    # Six rows: the search field, its live count and the empty-state note.
    html = repr("text/html", t)
    @test contains(html, "<div class=\"htmxo-searchable-table\"><div class=\"htmxo-table-toolbar\" data-htmxo-sticky=\"\"><label>Search<input type=\"search\"")
    @test contains(html, "6 of 6 rows match")
    @test contains(html, "data-htmxo-table-empty=\"\">No matching rows</p>")
    # No CSV button, and the controls stay out of the Markdown.
    @test !contains(html, "downloadTableCsv")
    md = repr("text/markdown", t)
    @test !contains(md, "Search") && !contains(md, "rows match") && !contains(md, "Columns")
    @test startswith(md, "| Rank | Buyer | Deadline | EUR volume |\n| --: | :-- | :-- | --: |\n| 1 | DFG | 30.11.2026 | €1.2M |\n")
    # Five rows: none.
    five = repr("text/html", render_markdown(join(split(F.TENDERS, "\n")[1:7], "\n")))
    @test !contains(five, "type=\"search\"")

    # A column with one value is no value column: two values make one.
    one = render_markdown("| a |\n|---|\n| 3 |\n| x |\n| y |\n")
    @test isnothing(F.attr(F.nodes(one, :td)[1], Symbol("data-sort-value")))
    # Half the filled cells parse: a value column. Fewer: a text column.
    half = render_markdown("| a |\n|---|\n| 3 |\n| 4 |\n| x |\n| y |\n")
    @test F.attr(F.nodes(half, :td)[1], Symbol("data-sort-value")) == "3"
    less = render_markdown("| a |\n|---|\n| 3 |\n| 4 |\n| x |\n| y |\n| z |\n")
    @test isnothing(F.attr(F.nodes(less, :td)[1], Symbol("data-sort-value")))

    # The server sorts as the browser does: `sortable_table`'s `default_sort`
    # reads the same keys, so a Markdown table's rows can open sorted.
    headers = Any[HTMXObjects._md_column_header(h.th("Deadline"), 1)]
    rows3 = HTMXObjects._md_sort_keyed_rows(Any[h.tr(h.td(x)) for x in ("rolling", "1.2.2027", "", "2026-05")], 1)
    asc = sortable_table(headers, rows3; default_sort=1 => :asc)
    desc = sortable_table(headers, rows3; default_sort=1 => :desc)
    text(x) = (io = IOBuffer(); HTMXObjects._text_content!(io, x); String(take!(io)))
    order(t) = [text(r) for r in F.nodes(only(F.nodes(t, :tbody)), :tr)]
    @test order(asc) == ["2026-05", "1.2.2027", "rolling", ""]
    @test order(desc) == ["1.2.2027", "2026-05", "rolling", ""]
end

@testitem "A Markdown column of measurements sorts by size, whatever unit each cell uses" setup=[MarkdownTableFixtures] tags=[:unit, :markdown] begin
    using HTMXObjects
    F = MarkdownTableFixtures
    # The cells of a one-column table in the order its sort keys give, smallest
    # first. Every cell must have a key.
    function ascending(cells...)
        table = render_markdown("| a |\n|---|\n" * join("| $c |\n" for c in cells); math=false)
        keys = [F.attr(td, Symbol("data-sort-value")) for td in F.nodes(table, :td)]
        any(isnothing, keys) && return keys
        collect(cells)[sortperm(parse.(Float64, keys))]
    end
    sorted(cells...) = ascending(reverse(cells)...) == collect(cells)

    # A unit right behind the digits: the whole number counts, not its part
    # before the decimal mark.
    @test sorted("0.2s", "0.4s", "0.9s")
    @test sorted("1.2s", "1.8s", "12s")
    @test sorted("1.1x", "1.5x", "2.3x")
    @test sorted("10.2mg", "10.5mg")
    @test sorted("1.2e-5", "3.4e-3", "0.5")

    # Different units of one kind compare by size.
    @test sorted("450 ms", "1.2 s", "2 min")
    @test sorted("12 µs", "0.9ms", "45s", "2m 14s", "3m50s", "1h16m", "2 h")
    @test sorted("512 B", "3 MB", "1.5 GB")
    @test sorted("900 KiB", "1 MiB", "2 GiB")
    @test sorted("300 µg/L", "1.2 mg/L")
    @test sorted("30 cm", "2 m", "1 km") && sorted("30 s", "2 m", "1 h")

    # Money and counts keep their scale words, `B` alone a billion.
    @test sorted("450k", "1.2M", "2 Mio", "1 B")
    # Units of different kinds, or per different things, have no common size:
    # the numbers compare.
    @test sorted("3 kg", "5 s") && sorted("2 mg/L", "300 µg/kg")
    # Words are no units: `12 patients` is 12.
    @test sorted("5 of 10", "12 patients")
    # Commits, versions, ordinals and labels are still no numbers.
    for cells in (("039c6d7", "17d3a74", "20d7318"), ("1.10.2", "1.9.3"), ("v2", "v10"), ("1st", "2nd"), ("12a", "3b"))
        @test all(isnothing, ascending(cells...))
    end
end

@testitem "A CommonMark table sorts in the browser, blank cells last" setup=[ChromeDump] tags=[:browser, :markdown] begin
    using HTMXObjects
    import JSON
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires Chrome")
        table = render_markdown(
            "| Name | Value | Notes |\n|---|---:|---|\n| Gamma | 2 | y |\n| Alpha | 10 | |\n| Beta | | x |\n"; math=false)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', () => {
          const table = document.querySelector('#md table');
          const order = () => Array.from(table.tBodies[0].rows).map(r => r.cells[0].textContent).join('|');
          const [name, value, notes] = table.tHead.rows[0].cells;
          const out = {};
          name.click(); out.nameAsc = order();
          name.click(); out.nameDesc = order();
          value.click(); out.valueAsc = order(); out.valueAria = value.getAttribute('aria-sort');
          value.click(); out.valueDesc = order();
          notes.click(); out.notesAsc = order();
          notes.click(); out.notesDesc = order();
          out.nameAria = name.getAttribute('aria-sort');
          out.cells = Array.from(table.tBodies[0].rows).map(r => r.cells.length).join(',');
          const result = document.createElement('pre');
          result.id = 'result'; result.textContent = JSON.stringify(out);
          document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(h.div(table; id="md"), driver);
            feedback=false, compose=false, thread=false, treebars_assets=false, preload_version=nothing))
        result = mktempdir() do dir
            file = joinpath(dir, "table.html")
            write(file, page)
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$(joinpath(dir, "profile")) file://$file`; timeout=60)
            match(r"<pre id=\"result\">([^<]*)</pre>", dom)
        end
        @test !isnothing(result)
        if !isnothing(result)
            data = JSON.parse(replace(result[1], "&quot;" => "\"", "&amp;" => "&"))
            @test data["nameAsc"] == "Alpha|Beta|Gamma"
            @test data["nameDesc"] == "Gamma|Beta|Alpha"
            # Numbers by value (2 before 10), the blank cell last both ways.
            @test data["valueAsc"] == "Gamma|Alpha|Beta"
            @test data["valueDesc"] == "Alpha|Gamma|Beta"
            @test data["notesAsc"] == "Beta|Gamma|Alpha"
            @test data["notesDesc"] == "Gamma|Beta|Alpha"
            @test data["valueAria"] == "ascending"
            @test isnothing(data["nameAria"])
            @test data["cells"] == "3,3,3"
        end
    end
end

@testitem "A Markdown table sorts from the keyboard and filters by search, in a real browser" setup=[TabsetBrowser, HTMXOTestPorts, MarkdownTableFixtures] tags=[:browser, :markdown] begin
    using HTMXObjects
    import HTTP
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires Chrome")
        page = repr("text/html", htmx(h.main(h.button("before"; id="before"),
                h.div(render_markdown(MarkdownTableFixtures.TENDERS); id="md"));
            feedback=false, compose=false, thread=false, treebars_assets=false, preload_version=nothing))
        order(b) = evaluate(b, "Array.from(document.querySelector('#md tbody').rows).filter(r => !r.hidden).map(r => r.cells[1].textContent).join('|')")
        focused_text(b) = evaluate(b, "document.activeElement.className + ':' + document.activeElement.textContent")
        aria(b, j) = evaluate(b, "document.querySelector('#md thead').rows[0].cells[$j].getAttribute('aria-sort') || ''")
        # Over HTTP, as an app serves it: the search writes the page address.
        port = free_port()
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            HTTP.URI(req.target).path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html"], page) : HTTP.Response(404)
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
                    @test open_page(b, "http://127.0.0.1:$port/"; ready="window.sortTable && window.htmxoFilterTable")
                    written = order(b)
                    @test written == "DFG|AvH|x|y|BMBF|EU x"

                    # Tab goes from the button before the table to its search
                    # field, the *Columns* button, then the first header's button.
                    evaluate(b, "document.getElementById('before').focus(); ''")
                    press(b, "Tab")
                    @test evaluate(b, "document.activeElement.type") == "search"
                    press(b, "Tab")
                    @test startswith(focused_text(b), "secondary outline htmxo-column-menu-toggle")
                    press(b, "Tab")
                    @test focused_text(b) == "htmxo-sort-control:Rank"

                    # Enter sorts by rank, as numbers (10 after 5); again, the other way.
                    press(b, "Enter")
                    @test order(b) == "DFG|AvH|BMBF|EU x|y|x"
                    @test aria(b, 0) == "ascending"
                    press(b, "Enter")
                    @test order(b) == "x|y|EU x|BMBF|AvH|DFG"
                    @test aria(b, 0) == "descending"
                    @test focused_text(b) == "htmxo-sort-control:Rank"

                    # Space sorts the deadline column by date; `rolling` has no
                    # date and stays last in both directions.
                    press(b, "Tab"); press(b, "Tab")
                    @test focused_text(b) == "htmxo-sort-control:Deadline"
                    press(b, " ")
                    @test order(b) == "AvH|DFG|BMBF|y|EU x|x"
                    @test aria(b, 2) == "ascending" && aria(b, 0) == ""
                    press(b, " ")
                    @test order(b) == "EU x|y|BMBF|DFG|AvH|x"
                    @test evaluate(b, "String(scrollY)") == "0"

                    # Amounts by value, `TBD` last both ways.
                    press(b, "Tab")
                    @test focused_text(b) == "htmxo-sort-control:EUR volume"
                    press(b, "Enter")
                    @test order(b) == "EU x|AvH|DFG|BMBF|x|y"
                    press(b, "Enter")
                    @test order(b) == "x|BMBF|DFG|AvH|EU x|y"

                    # The search field filters the rows and says how many match.
                    evaluate(b, "document.querySelector('#md input[type=search]').focus(); ''")
                    TabsetBrowser.call(b, "Input.insertText", "{\"text\":\"bmbf\"}")
                    @test wait_for(b, "document.querySelector('#md [data-htmxo-table-count]').textContent === '1 of 6 rows match'")
                    @test order(b) == "BMBF"
                    # Once the typing pauses, the query is in the page address.
                    @test wait_for(b, "location.search === '?q=bmbf'")
                    TabsetBrowser.call(b, "Input.insertText", "{\"text\":\"zz\"}")
                    @test wait_for(b, "!document.querySelector('#md [data-htmxo-table-empty]').hidden")
                    @test order(b) == ""
                    evaluate(b, "htmxoTableSearch(document.querySelector('#md table'), ''); ''")
                    @test order(b) == "x|BMBF|DFG|AvH|EU x|y"
                end
            finally
                kill(process)
                wait(process)
            end
        end
        close(server)
    end
end
