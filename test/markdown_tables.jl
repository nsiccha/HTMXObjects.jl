using TestItemRunner

@testmodule MarkdownTableFixtures begin
    using HTMXObjects, CommonMark
    import HTMX

    function nodes(node, tag)
        out = HTMX.Node[]
        function visit(x)
            x isa HTMX.Node || return
            HTMX.tag(x) === tag && push!(out, x)
            foreach(visit, HTMX.children(x))
        end
        visit(node)
        out
    end
    attr(node, key) = get(HTMX.attrs(node), key, nothing)

    # A renderer that keeps its tables plain, as `render_markdown` documents:
    # it overrides the `Table` and `TableCell` methods (alignment kept).
    struct PlainTables <: MarkdownRenderer end
    HTMXObjects.markdown_node(r::PlainTables, ::CommonMark.Table, n, rules, context) =
        h.div(; class="table-wrap")(h.table(markdown_children(r, n, rules, context)...))
    HTMXObjects.markdown_node(r::PlainTables, t::CommonMark.TableCell, n, rules, context) =
        (t.header ? h.th : h.td)(markdown_children(r, n, rules, context)...;
            HTMXObjects._md_cell_align_attrs(t.align)...)
end

@testitem "A CommonMark pipe table sorts by its header cells, as a Julia-dialect table does" setup=[MarkdownTableFixtures] tags=[:unit, :markdown] begin
    using HTMXObjects, Markdown
    import HTMX
    F = MarkdownTableFixtures
    # Blank cells after content, as the KB's skill tables have them.
    source = "| Name | Value | Notes |\n|---|---:|:---:|\n| Gamma | 2 | y |\n| Alpha | 10 | |\n| Beta | | x |\n"
    rendered = render_markdown(source; math=false)
    html = repr("text/html", rendered)
    @test contains(html, "<div class=\"table-wrap\"><table class=\"htmxo-sortable-table\"><thead>")
    headers = F.nodes(rendered, :th)
    @test [F.attr(th, :onclick) for th in headers] == ["if(window.sortTable)sortTable($i,this)" for i in 0:2]
    @test all(th -> F.attr(th, :class) == "u-pointer", headers)
    # CommonMark.jl reads a plain `---` as left-aligned.
    @test F.attr(headers[1], :style) == "text-align: left"
    @test F.attr(headers[2], :style) == "text-align: right"
    @test F.attr(headers[3], :style) == "text-align: center"
    # Body cells carry no handler, and a blank cell stays a cell of its own.
    @test all(r -> length(HTMX.children(r)) == 3, F.nodes(only(F.nodes(rendered, :tbody)), :tr))
    @test all(td -> isnothing(F.attr(td, :onclick)) && isnothing(F.attr(td, :colspan)), F.nodes(rendered, :td))
    @test contains(html, "<td style=\"text-align: left\">Beta</td><td style=\"text-align: right\"></td><td style=\"text-align: center\">x</td>")
    # A header keeps its inline markup.
    rich = repr("text/html", render_markdown("| `id` | [Doc](/d) |\n|---|---|\n| 1 | 2 |\n"))
    @test contains(rich, "sortTable(0,this)\" class=\"u-pointer\"><code>id</code></th>")
    @test contains(rich, "sortTable(1,this)\" class=\"u-pointer\"><a href=\"/d\">Doc</a></th>")

    # The handler and marker are the Julia dialect's, for a table both read alike.
    plain = "| A | B |\n|---|---:|\n| x | 2 |\n"
    commonmark, julia = render_markdown(plain), render_markdown(Markdown.parse(plain))
    @test [F.attr(th, :onclick) for th in F.nodes(commonmark, :th)] ==
          [F.attr(th, :onclick) for th in F.nodes(julia, :th)]
    for t in (commonmark, julia)
        @test "htmxo-sortable-table" in split(F.attr(only(F.nodes(t, :table)), :class))
        @test all(th -> "u-pointer" in split(F.attr(th, :class)), F.nodes(t, :th))
    end

    # Prose renders through the same path.
    @test count("if(window.sortTable)sortTable(", repr("text/html", SemanticProse(source))) == 3

    # The documented override keeps a table plain. Sorting leaves the Markdown
    # as it was; HXML names the two classes as view styles, as it does for a
    # Julia-dialect table.
    @test contains(repr("application/vnd.hyperview+xml", julia), "htmxo-sortable-table")
    quoted = "> | q | r |\n> |---|---|\n> | 1 | 2 |\n"
    for src in (source, plain, quoted)
        stock = render_markdown(src)
        bare = render_markdown(src; renderer=F.PlainTables())
        bare_html = repr("text/html", bare)
        @test !contains(bare_html, "sortTable") && !contains(bare_html, "htmxo-sortable-table")
        @test repr("text/markdown", stock) == repr("text/markdown", bare)
        hxml = repr("application/vnd.hyperview+xml", stock)
        @test contains(hxml, "<view style=\"table htmxo-sortable-table\">")
        @test replace(hxml, " htmxo-sortable-table\"" => "\"", " u-pointer\"" => "\"") ==
              repr("application/vnd.hyperview+xml", bare)
        @test HTMXObjects.to_markdown_string(stock; report=true) ==
              HTMXObjects.to_markdown_string(bare; report=true)
    end
end

@testitem "A CommonMark table sorts in the browser, blank cells included" setup=[ChromeDump] tags=[:browser, :markdown] begin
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
          const [name, value] = table.tHead.rows[0].cells;
          const out = {};
          name.click(); out.nameAsc = order();
          name.click(); out.nameDesc = order();
          value.click(); out.valueAsc = order(); out.valueAria = value.getAttribute('aria-sort');
          value.click(); out.valueDesc = order();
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
            # Numbers by value (2 before 10), the blank cell first ascending.
            @test data["valueAsc"] == "Beta|Gamma|Alpha"
            @test data["valueDesc"] == "Alpha|Gamma|Beta"
            @test data["valueAria"] == "ascending"
            @test isnothing(data["nameAria"])
            @test data["cells"] == "3,3,3"
        end
    end
end
