using TestItemRunner

@testmodule JuliaMarkdownFixtures begin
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

    # Model the approved upstream removal of policy, retaining every
    # structural node, alignment, span and rich inline child.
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
    for source in sources
        ast = Markdown.parse(source)
        before = repr(ast)
        original = HTMX.md_to_node(ast)
        rendered = render_markdown(ast)
        # Current decorated HTMX output retains its exact HTML and ids.
        # After upstream drops policy, compare structure separately below.
        tables = JuliaMarkdownFixtures.nodes(original, :table)
        if all(t -> "htmxo-sortable-table" in split(get(HTMX.attrs(t), :class, "")), tables)
            @test repr("text/html", rendered) == repr("text/html", original)
            @test repr("application/vnd.hyperview+xml", rendered) == repr("application/vnd.hyperview+xml", original)
        end
        @test repr("text/markdown", rendered) == repr("text/markdown", original)
        @test repr(ast) == before
        @test render_markdown(ast) !== rendered

        structural = JuliaMarkdownFixtures.structural!(HTMX.md_to_node(ast))
        rendered_structure = JuliaMarkdownFixtures.structural!(render_markdown(ast))
        for mime in ("text/html", "text/markdown", "application/vnd.hyperview+xml")
            @test repr(mime, rendered_structure) == repr(mime, structural)
        end
        plain_md = repr("text/markdown", structural)
        decorated = HTMXObjects._julia_markdown_tables!(structural, "fixture", Ref(0))
        first_html = repr("text/html", decorated)
        @test HTMXObjects._julia_markdown_tables!(decorated, "fixture", Ref(0)) === decorated
        @test repr("text/html", decorated) == first_html
        @test repr("text/markdown", decorated) == plain_md
        without_ids(s) = replace(s, r"\bid=\"[^\"]*\"" => "id=\"pair\"")
        @test without_ids(repr("application/vnd.hyperview+xml", decorated)) ==
              without_ids(repr("application/vnd.hyperview+xml", rendered))
        @test without_ids(repr("text/html", decorated)) == without_ids(repr("text/html", rendered))
        @test repr("text/markdown", decorated) == repr("text/markdown", rendered)
        for table in JuliaMarkdownFixtures.nodes(decorated, :table)
            @test count(==("htmxo-sortable-table"), split(HTMX.attrs(table)[:class])) == 1
        end
        for header in JuliaMarkdownFixtures.nodes(decorated, :th)
            if HTMXObjects._cell_span(header) == 1
                @test count(==("u-pointer"), split(HTMX.attrs(header)[:class])) == 1
            else
                @test !haskey(HTMX.attrs(header), :onclick)
            end
        end
    end

    grouped = render_markdown(Markdown.parse(sources[3]))
    headers = JuliaMarkdownFixtures.nodes(grouped, :th)
    @test length(headers) == 3
    @test HTMX.attrs(headers[2])[:colspan] == "2"
    @test !haskey(HTMX.attrs(headers[2]), :onclick)
    @test occursin("sortTable(3,this)", HTMX.attrs(headers[3])[:onclick])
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
        structural = HTMXObjects._julia_markdown_tables!(
            JuliaMarkdownFixtures.structural!(HTMX.md_to_node(ast)), "future", Ref(0))
        spans = render_markdown(Markdown.parse("| Name | Group | | Last |\n|---|---|---|---:|\n| Beta | x | y | 2 |\n| Alpha | x | y | 1 |"))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', () => {
          const out = {};
          for (const id of ['decorated', 'structural', 'spans']) {
            const table = document.querySelector('#' + id + ' table');
            const headers = table.tHead.rows[0].cells;
            const header = headers[id === 'spans' ? 2 : 1];
            const order = () => Array.from(table.tBodies[0].rows).map(r => r.cells[0].textContent).join('|');
            header.click(); out[id + 'Asc'] = order();
            header.click(); out[id + 'Desc'] = order();
            out[id + 'Aria'] = header.getAttribute('aria-sort');
          }
          const result = document.createElement('pre');
          result.id = 'result'; result.textContent = JSON.stringify(out);
          document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(h.div(decorated; id="decorated"),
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
            for id in ("decorated", "structural")
                @test data[id * "Asc"] == "Alpha|alpha detail|Beta|beta detail"
                @test data[id * "Desc"] == "Beta|beta detail|Alpha|alpha detail"
                @test data[id * "Aria"] == "descending"
            end
            @test data["spansAsc"] == "Alpha|Beta"
            @test data["spansDesc"] == "Beta|Alpha"
        end
    end
end
