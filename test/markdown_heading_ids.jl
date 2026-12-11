@testitem "Markdown headings provide section targets by default" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    using CommonMark
    html(x; kwargs...) = repr("text/html", render_markdown(x; kwargs...))
    source = "### CPU gate telemetry and starvation\n\n## Gate-free runs (rule v129)"
    expected = "<div><h3 id=\"cpu-gate-telemetry-and-starvation\">CPU gate telemetry and starvation</h3>" *
        "<h2 id=\"gate-free-runs-rule-v129\">Gate-free runs (rule v129)</h2></div>"
    @test html(source) == expected
    @test html(source; parser_rules=[CommonMark.AutoIdentifierRule()]) == expected
    @test html(markdown_parser()(source)) == expected

    # CommonMark owns spelling, Unicode and duplicate suffixes. Counts reset
    # per parsed document, including when a caller reuses a parser rule.
    repeated = "# Same\n\n## Same\n\nSame\n====\n\n# Maître d'hôtel\n\n# 33"
    ids(text) = [m[1] for m in eachmatch(r"<h[1-6] id=\"([^\"]+)\"", text)]
    @test ids(html(repeated)) == ["same", "same-1", "same-2", "maître-dhôtel", "section"]
    rule = CommonMark.AutoIdentifierRule()
    @test html(repeated; parser_rules=[rule]) == html(repeated; parser_rules=[rule])
    @test ids(html("# Same")) == ["same"]
    @test ids(html("> # Quoted\n\n- ## Listed\n\n```\n# Code\n```")) == ["quoted", "listed"]

    # Existing compatibility anchors and their links survive beside headings.
    compat = "<a id=\"compat-anchor\"></a>\n\n# New heading\n\n[old](#compat-anchor) [new](#new-heading)"
    out = html(compat)
    @test contains(out, "<a id=\"compat-anchor\"></a>")
    @test contains(out, "<h1 id=\"new-heading\">New heading</h1>")
    @test contains(out, "<a href=\"#compat-anchor\">old</a>")
    @test contains(out, "<a href=\"#new-heading\">new</a>")

    # SemanticProse's heading placement and static export retain the IDs.
    prose = SemanticProse("# My heading\n\n[section](#my-heading)")
    placed = SemanticSection("Outer", prose)
    @test contains(repr("text/html", placed), "<h3 id=\"my-heading\">My heading</h3>")
    @test contains(repr("text/html", static_transform(placed)), "id=\"my-heading\"")
    @test HTMXObjects.to_markdown_string(prose) == "## My heading\n\n[section](#my-heading)"
end

@testitem "Markdown rendering preserves parser heading IDs without changing the AST" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    using CommonMark
    html(x; kwargs...) = repr("text/html", render_markdown(x; kwargs...))
    # The AST entry point renders the parser's choice, including no identifiers.
    plain = CommonMark.Parser()("# Plain")
    @test html(plain) == "<div><h1>Plain</h1></div>"
    @test !CommonMark.hasmeta(plain.first_child, "id")
    ast = markdown_parser()("# Chosen")
    heading = ast.first_child
    CommonMark.setmeta!(heading, "id", "author\"<&")
    before = CommonMark.html(ast)
    out = html(ast)
    @test contains(out, "id=\"author&quot;&lt;&amp;\"")
    @test !contains(out, "<a ") # identifiers add no extra link or nested anchor
    @test CommonMark.html(ast) == before
    @test CommonMark.getmeta(heading, "id", nothing) == "author\"<&"

    # AttributeRule supplies authored heading metadata through the same hook.
    @test contains(html("{#custom}\n# Heading"; parser_rules=[CommonMark.AttributeRule()]),
        "<h1 id=\"custom\">Heading</h1>")
    @test contains(html("# [Link](https://example.test)"),
        "<a href=\"https://example.test\">Link</a>")
end
