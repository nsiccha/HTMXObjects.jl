using TestItemRunner

@testmodule JuliaMarkdownFixtures begin
    import HTMX
    import HTMXObjects
    using Test

    const gap = """
    | Name | Rank | Status |
    |:---|---:|:---:|
    | Alpha | 2 | Ready |
    | | | |
    | Alpha detail |||
    | Beta | 1 | Busy |
    | Beta detail |||
    """

    const paired = """
    | Name | Group | | Deadline |
    |---|:---:|---|---:|
    | Beta | x | y | 30.11.2026 |
    | beta detail ||||
    | Alpha | x | y | 2026-01-15 |
    | alpha detail ||||
    | Gamma | x | y | rolling |
    | Delta | x | y | 2026-05 |
    | Epsilon | x | y | 2026-09 |
    | Zeta | x | y | 2026-12 |
    """

    function nodes(node, tag)
        out = HTMX.Node[]
        function visit(x)
            x isa HTMXObjects._LabelledControl && return visit(x.control)
            x isa HTMX.Node || return
            HTMX.tag(x) === tag && push!(out, x)
            foreach(visit, HTMX.children(x))
        end
        visit(node)
        out
    end

    # Validate each position before aligning generated IDs for exact projection
    # comparisons. Leave every other attribute (including caller IDs) intact.
    function check_pairs!(node, masters)
        ids = String[]
        bodies = nodes(node, :tbody)
        @test length(bodies) == length(masters)
        for (t, body) in enumerate(bodies)
            rows = HTMX.children(body)
            for (i, row) in enumerate(rows)
                if i in masters[t]
                    detail = rows[i + 1]
                    id = HTMX.attrs(row)[:id]
                    @test startswith(id, "row-")
                    @test HTMX.attrs(detail)[:id] == "detail-" * id[5:end]
                    push!(ids, id, HTMX.attrs(detail)[:id])
                    HTMX.attrs(row)[:id] = "row-md-fixture-$t-$(i+1)"
                    HTMX.attrs(detail)[:id] = "detail-md-fixture-$t-$(i+1)"
                elseif !(i - 1 in masters[t])
                    @test !haskey(HTMX.attrs(row), :id)
                end
            end
        end
        @test allunique(ids)
        ids
    end

    # Model the structural converter on HTMX versions that decorate tables.
    function structural!(node)
        for table in nodes(node, :table)
            delete!(HTMX.attrs(table), :class)
        end
        for th in nodes(node, :th)
            delete!(HTMX.attrs(th), :class)
            delete!(HTMX.attrs(th), :onclick)
        end
        for tr in nodes(node, :tr)
            delete!(HTMX.attrs(tr), :id)
        end
        node
    end
end

@testitem "Julia Markdown adapter preserves the dialect and both table converter forms" setup=[JuliaMarkdownFixtures] tags=[:unit, :markdown] begin
    using HTMXObjects, Markdown
    import HTMX
    sources = [
        "# Heading\n\n**bold** and *emphasis*, `code`, [link](/target) and ![alt](/image).\n\n> quote\n\n3. third\n4. fourth\n\n---\n\n```julia\nx = 1\n```\n\nInline ``x_i`` and\n\n```math\nx_i=1\n```",
        "| A | B |\n|---|---:|\n| x | 2 |",
        "| A | Group | | D |\n|:---|:---:|---:|---|\n| 1 | **rich** [cell](/c) | | 4 |",
        "| | B | C |\n|---|---|---|\n| | 2 | 3 |\n| x | | 4 |",
        "| Name | Value | Status |\n|---|---:|:---:|\n| orphan |||\n| Beta | 2 | Ready |\n| beta detail |||\n| extra full row |||\n| Alpha | 1 | Ready |\n| alpha detail |||",
        "| Only |\n|---|\n| One |\n| Two |",
        "| A | B |\n|---|---|\n| a | 1 |\n| detail ||\n\n| C | D |\n|---|---|\n| c | 2 |\n| more detail ||",
        "> | A | B |\n> |---|---|\n> | a | 1 |\n> | quoted detail ||",
    ]
    # Primary body row numbers, by table. No other rows may carry IDs.
    masters = [[], [Int[]], [Int[]], [Int[]], [[2, 5]], [Int[]], [[1], [1]], [[1]]]
    for j in eachindex(sources, masters)
        source, positions = sources[j], masters[j]
        ast = Markdown.parse(source)
        before = repr(ast)
        original = HTMX.md_to_node(ast)
        rendered = render_markdown(ast)
        @test repr("text/markdown", rendered) == repr("text/markdown", original)
        JuliaMarkdownFixtures.check_pairs!(rendered, positions)
        @test HTMXObjects.to_markdown_string(rendered; report=true) ==
              HTMXObjects.to_markdown_string(original; report=true)
        @test repr(ast) == before
        @test render_markdown(ast) !== rendered

        structural = JuliaMarkdownFixtures.structural!(HTMX.md_to_node(ast))
        # Also exercise a converter which supplies the old click decoration.
        decorated = HTMX.md_to_node(ast)
        for th in JuliaMarkdownFixtures.nodes(decorated, :th)
            HTMX.attrs(th)[:onclick] = "legacy()"
            HTMX.attrs(th)[:class] = "u-pointer"
        end
        for converted in (structural, decorated)
            result = HTMXObjects._julia_markdown_tables!(converted)
            JuliaMarkdownFixtures.check_pairs!(result, positions)
            for mime in ("text/html", "text/markdown", "application/vnd.hyperview+xml")
                @test repr(mime, result) == repr(mime, rendered)
            end
        end
        @test count("htmxo-sortable-table", repr("text/html", rendered)) == length(positions)
        for header in JuliaMarkdownFixtures.nodes(rendered, :th)
            if HTMXObjects._cell_span(header) == 1
                @test count(==("u-pointer"), split(HTMX.attrs(header)[:class])) == 1
                @test length(JuliaMarkdownFixtures.nodes(header, :button)) == Int(!isempty(HTMX.children(header)))
            else
                @test !haskey(HTMX.attrs(header), :onclick)
                @test isempty(JuliaMarkdownFixtures.nodes(header, :button))
            end
        end
    end

    ast = Markdown.parse(JuliaMarkdownFixtures.gap)
    before = repr(ast)
    original = HTMX.md_to_node(ast)
    cards = h.div(h.article(render_markdown(ast)), h.article(render_markdown(ast)))
    @test repr(ast) == before
    @test length(JuliaMarkdownFixtures.check_pairs!(cards, [[4], [4]])) == 4
    for card in HTMX.children(cards)
        @test repr("text/markdown", only(HTMX.children(card))) == repr("text/markdown", original)
    end

    grouped = render_markdown(Markdown.parse(sources[3]))
    headers = JuliaMarkdownFixtures.nodes(grouped, :th)
    @test length(headers) == 3
    @test HTMX.attrs(headers[2])[:colspan] == "2"
    @test !haskey(HTMX.attrs(headers[2]), :onclick)
    @test HTMX.attrs(headers[3])[:onclick] == "if(window.sortTable)sortTable(3,this)"
    @test contains(repr("text/html", grouped), "htmxo-column-menu-toggle")
    @test HTMX.attrs(headers[2])[:align] == "center"

    body = only(JuliaMarkdownFixtures.nodes(render_markdown(Markdown.parse(sources[5])), :tbody))
    orphan, beta, bd, extra, alpha, ad = HTMX.children(body)
    @test !haskey(HTMX.attrs(orphan), :id)
    @test !haskey(HTMX.attrs(extra), :id)
    for (master, detail) in ((beta, bd), (alpha, ad))
        @test HTMX.attrs(detail)[:id] == replace(HTMX.attrs(master)[:id], "row-" => "detail-"; count=1)
        @test HTMX.attrs(only(HTMX.children(detail)))[:colspan] == "3"
    end
    @test contains(HTMXObjects.to_markdown_string(grouped; report=true), "rich")
    @test contains(HTMXObjects.to_markdown_string(h.div(body); report=true), "extra full row")
    @test repr("text/html", render_markdown("~~strike~~")) == "<div><p><del>strike</del></p></div>"
    description = HTMXObjects._test_description((description=sources[3],))
    @test length(JuliaMarkdownFixtures.nodes(description, :table)) == 1
    @test occursin("sortTable(3,this)", repr("text/html", description))
end

@testitem "Julia Markdown counts primary rows and keys logical columns after spans" setup=[JuliaMarkdownFixtures] tags=[:unit, :markdown] begin
    using HTMXObjects, Markdown
    import HTMX
    F = JuliaMarkdownFixtures
    ast = Markdown.parse(F.paired)
    rendered = render_markdown(ast)
    html = repr("text/html", rendered)
    @test contains(html, "6 of 6 rows match")
    @test count("htmxo-sort-control", html) == 2
    five = render_markdown(Markdown.parse(join(split(F.paired, '\n')[1:end-2], "\n")))
    @test !contains(repr("text/html", five), "type=\"search\"")
    rows = HTMX.children(only(F.nodes(rendered, :tbody)))
    @test length(rows) == 8
    @test HTMX.attrs(last(HTMX.children(rows[1])))[Symbol("data-sort-value")] == "20261130000000"
    @test haskey(HTMX.attrs(last(HTMX.children(rows[5]))), Symbol("data-htmxo-missing"))
    @test !haskey(HTMX.attrs(only(HTMX.children(rows[2]))), Symbol("data-sort-value"))
    original = HTMX.md_to_node(ast)
    @test repr("text/markdown", rendered) == repr("text/markdown", original)
    @test HTMXObjects.to_markdown_string(rendered; report=true) ==
          HTMXObjects.to_markdown_string(original; report=true)
    hxml = repr("application/vnd.hyperview+xml", rendered)
    @test contains(hxml, "beta detail") && contains(hxml, "alpha detail")
    @test contains(hxml, "button htmxo-sort-control") && !contains(hxml, "HtmlOnly(")
end

@testitem "Julia Markdown pairing does not pad columns to their widest cell" tags=[:unit, :markdown] begin
    using HTMXObjects, Markdown
    function allocated(width, detail)
        text = "| Key | Value |\n|---|---|\n| a | " * repeat("x", width) * " |\n" *
            repeat("| b | c |\n", 999) * detail
        ast = Markdown.parse(text)
        render_markdown(ast)
        @allocated render_markdown(ast)
    end
    # One longer value must not allocate a 1 MB padded copy, even when
    # the last two rows need a key. Allow ample room for string copies.
    for detail in ("", "| detail ||\n")
        @test allocated(1000, detail) < allocated(1, detail) + 500_000
    end
end

@testitem "Julia Markdown tables keep companion rows through both browser sort directions" setup=[JuliaMarkdownFixtures, ChromeDump] tags=[:browser, :markdown] begin
    using HTMXObjects, Markdown
    import HTMX, JSON
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires Chrome")
        ast = Markdown.parse("| Name | Value | Status |\n|---|---:|---|\n| Beta | 2 | B |\n| beta detail |||\n| Alpha | 1 | A |\n| alpha detail |||")
        decorated = render_markdown(ast)
        repeat_card = render_markdown(ast)
        gap = render_markdown(Markdown.parse(JuliaMarkdownFixtures.gap))
        structural = HTMXObjects._julia_markdown_tables!(
            JuliaMarkdownFixtures.structural!(HTMX.md_to_node(ast)))
        spans = render_markdown(Markdown.parse(JuliaMarkdownFixtures.paired))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', () => {
          const out = {};
          const ids = Array.from(document.querySelectorAll('tbody tr[id]'), r => r.id);
          out.unique = ids.length === 18 && new Set(ids).size === ids.length;
          for (const id of ['decorated', 'repeat', 'structural', 'spans', 'gap']) {
            const table = document.querySelector('#' + id + ' table');
            const headers = table.tHead.rows[0].cells;
            const header = headers[id === 'spans' ? 2 : 1];
            const order = () => Array.from(table.tBodies[0].rows).map(r => r.cells[0].textContent).join('|');
            if (id === 'repeat') out.untouched = order();
            if (id === 'gap') {
              const [alpha, blank, orphan, beta, detail] = table.tBodies[0].rows;
              out.gapIds = !alpha.id && !blank.id && !orphan.id && beta.id.startsWith('row-') &&
                detail.id === 'detail-' + beta.id.slice(4);
            }
            const button = header.querySelector('button.htmxo-sort-control');
            button.click(); out[id + 'Asc'] = order();
            if (id === 'decorated') out.independent =
              document.querySelector('#repeat tbody tr').cells[0].textContent === 'Beta';
            button.click(); out[id + 'Desc'] = order();
            out[id + 'Aria'] = header.getAttribute('aria-sort');
            if (id === 'spans') {
              const visible = () => Array.from(table.tBodies[0].rows).filter(r => !r.hidden)
                .map(r => r.cells[0].textContent).join('|');
              htmxoTableSearch(table, 'alpha');
              out.filtered = visible();
              htmxoTableSearch(table, '');
              out.restored = visible();
            }
          }
          const result = document.createElement('pre');
          result.id = 'result'; result.textContent = JSON.stringify(out);
          document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(h.article(decorated; id="decorated"),
            h.article(repeat_card; id="repeat"), h.div(gap; id="gap"),
            h.div(structural; id="structural"), h.div(spans; id="spans"), driver);
            feedback=false, compose=false, thread=false, treebars_assets=false, preload_version=nothing))
        result = mktempdir() do dir
            file = joinpath(dir, "tables.html")
            write(file, page)
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$(joinpath(dir, "profile")) file://$file`; timeout=60)
            match(r"<pre id=\"result\">([^<]*)</pre>", dom)
        end
        @test !isnothing(result)
        if !isnothing(result)
            data = JSON.parse(replace(result[1], "&quot;" => "\"", "&amp;" => "&"))
            @test data["unique"]
            @test data["independent"]
            @test data["untouched"] == "Beta|beta detail|Alpha|alpha detail"
            @test data["gapIds"]
            for id in ("decorated", "repeat", "structural")
                @test data[id * "Asc"] == "Alpha|alpha detail|Beta|beta detail"
                @test data[id * "Desc"] == "Beta|beta detail|Alpha|alpha detail"
                @test data[id * "Aria"] == "descending"
            end
            @test occursin("Beta|Beta detail|Alpha", data["gapAsc"])
            @test occursin("Alpha|Beta|Beta detail", data["gapDesc"])
            for order in ("gapAsc", "gapDesc")
                @test sort(split(data[order], '|')) == ["", "Alpha", "Alpha detail", "Beta", "Beta detail"]
            end
            @test data["spansAsc"] == "Alpha|alpha detail|Delta|Epsilon|Beta|beta detail|Zeta|Gamma"
            @test data["spansDesc"] == "Zeta|Beta|beta detail|Epsilon|Delta|Alpha|alpha detail|Gamma"
            @test data["filtered"] == "Alpha|alpha detail"
            @test data["restored"] == data["spansDesc"]
        end
    end
end
