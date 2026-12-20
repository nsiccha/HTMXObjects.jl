@testmodule MarkdownHeadingCases begin
    using CommonMark

    const sources = ("# Row\n\n# Row\n\n# Row 1", "# Row\n\n# Row 1\n\n# Row")

    # Take the link spelling from CommonMark independently of HTMXObjects.
    function targets(source)
        parser = CommonMark.enable!(CommonMark.Parser(), CommonMark.AutoIdentifierRule())
        [CommonMark.getmeta(n, "id", nothing) for (n, entering) in parser(source)
            if entering && n.t isa CommonMark.Heading]
    end

    # Through 1.0.4 the rule counts input slugs without reserving emitted
    # suffixes. Only this precise upstream result has a known broken target.
    collision(ids) = pkgversion(CommonMark) <= v"1.0.4" && ids == ["row", "row-1", "row-1"]
end

@testitem "Markdown headings provide section targets by default" setup=[HTMXOTestImports, MarkdownHeadingCases] tags=[:unit, :semantic] begin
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

    # Reuse the parser itself. Each document starts with a fresh namespace,
    # even when its first heading previously occurred as a generated suffix.
    parser = markdown_parser(; extra_rules=[rule])
    for text in MarkdownHeadingCases.sources
        targets = MarkdownHeadingCases.targets(text)
        @test length(targets) == 3
        @test allunique(targets) broken=MarkdownHeadingCases.collision(targets)
        @test ids(html(text)) == targets
        parsed = parser(text)
        @test ids(html(parser("# Row 1\n\n# Row"))) == ["row-1", "row"]
        @test ids(html(parsed)) == targets
    end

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

@testitem "SemanticProse scopes generated HTML headings and only their local links" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    html(x) = repr("text/html", x)
    text = """
    [First](#usage "Go") [Next](#usage-1) [Elsewhere](#other)

    # Usage

    <span id="compat"></span>[Old](#compat) [Page](/manual#usage)
    [External](https://example.test/#usage) [Malformed](#usage%) ![Image](#usage)

    > # Usage

    | Section |
    | --- |
    | [Jump](#usage) |
    """
    scoped = SemanticProse(text; heading_scope="doc_a")
    plain = SemanticProse(text)
    expected = replace(html(plain), "id=\"usage" => "id=\"doc_a_usage",
        "href=\"#usage\"" => "href=\"#doc_a_usage\"", "href=\"#usage-1\"" => "href=\"#doc_a_usage-1\"")
    @test html(scoped) == expected
    @test contains(expected, "<h2 id=\"doc_a_usage-1\">Usage</h2>")
    @test contains(expected, "href=\"#doc_a_usage-1\"")
    @test contains(expected, "<a href=\"#doc_a_usage\">Jump</a>")
    @test contains(expected, "<span id=\"compat\"></span>")
    @test html(SemanticProse("[Away](#usage)"; heading_scope="a")) == html(SemanticProse("[Away](#usage)"))
    for mime in ("text/markdown", "text/plain", "application/vnd.hyperview+xml")
        @test repr(mime, scoped) == repr(mime, plain)
    end

    # A Unicode slug may be written literally or percent-encoded. Encode the
    # fragment once, independently of HTML attribute escaping.
    unicode = SemanticProse("# Café\n\n[one](#café) [two](#caf%C3%A9)"; heading_scope="λ\"<&%#")
    out = html(unicode)
    @test contains(out, "id=\"λ&quot;&lt;&amp;%#_café\"")
    @test count("href=\"#%CE%BB%22%3C%26%25%23_caf%C3%A9\"", out) == 2
    # A scope must give a nonempty prefix that survives HTML ID parsing.
    for scope in ("", "two words", "a\tb", "a\0b", 123)
        @test_throws ArgumentError SemanticProse(text; heading_scope=scope)
    end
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

    # A caller's choice wins even for text that would generate a collision.
    chosen = CommonMark.Parser()("# Row\n\n# Row 1\n\n# Row")
    supplied = ["row-1", "row", "third"]
    for (node, id) in zip((chosen.first_child, chosen.first_child.nxt, chosen.last_child), supplied)
        CommonMark.setmeta!(node, "id", id)
    end
    before = CommonMark.html(chosen)
    @test html(chosen) == "<div><h1 id=\"row-1\">Row</h1><h1 id=\"row\">Row 1</h1><h1 id=\"third\">Row</h1></div>"
    @test CommonMark.html(chosen) == before

    # AttributeRule supplies authored heading metadata through the same hook.
    @test contains(html("{#custom}\n# Heading"; parser_rules=[CommonMark.AttributeRule()]),
        "<h1 id=\"custom\">Heading</h1>")
    @test contains(html("# [Link](https://example.test)"),
        "<a href=\"https://example.test\">Link</a>")
end

@testitem "Markdown section links navigate to each heading in Chrome" setup=[ChromeDump, MarkdownHeadingCases] tags=[:browser, :markdown] begin
    using HTMXObjects, Markdown
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires Chrome")
        # Two headings have identical text. Check the actual target's position
        # after each native fragment navigation, not just the location hash.
        driver = raw"""
        <script>
        window.addEventListener('load', async () => {
          const headings = [...document.querySelectorAll('h1,h2')];
          const reached = [];
          for (const link of document.querySelectorAll('a')) {
            link.click();
            await new Promise(resolve => setTimeout(resolve, 0));
            reached.push(headings.indexOf(document.querySelector(':target')) + 1);
          }
          document.body.dataset.reached = reached.join(',');
        });
        </script>
        """
        function navigate(body)
            dom = mktempdir() do dir
                file = joinpath(dir, "headings.html")
                write(file, "<!doctype html><meta charset=utf-8>", body, driver)
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=3000 --dump-dom --user-data-dir=$(joinpath(dir, "profile")) file://$file`)
            end
            only(eachmatch(r"data-reached=\"([0-9,]+)\"", dom))[1]
        end
        # Three ordinary repeats are the positive control on every version.
        for source in (MarkdownHeadingCases.sources..., "# Row\n\n# Row\n\n# Row")
            targets = MarkdownHeadingCases.targets(source)
            links = join(("[$i](#$id)" for (i, id) in enumerate(targets)), " ")
            reached = navigate(repr("text/html", render_markdown(links * "\n\n" * source)))
            known = source in MarkdownHeadingCases.sources && MarkdownHeadingCases.collision(targets)
            known && @test reached == "1,2,2"
            @test reached == "1,2,3" broken=known
        end

        doc = Markdown.parse("# Usage\n\n[Jump](#usage) [Elsewhere](#other)")
        page = HTMXObjects.h.div(SemanticProse(doc; heading_scope="first"),
            SemanticProse(doc; heading_scope="second_λ%#"), HTMXObjects.h.h2("Other"; id="other"))
        for value in (page, static_transform(page))
            @test navigate(repr("text/html", value)) == "1,3,2,3"
        end
    end
end
