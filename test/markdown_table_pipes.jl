@testitem "a table cell's escaped pipe is a pipe in its code spans and math" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # GFM unescapes `\|` across a table row before it parses the cells
    # (spec 0.29, example 200): a cell writes a pipe as `\|` even inside a
    # code span, because a bare `|` ends the cell on GitHub. CommonMark.jl
    # keeps a code span's text byte for byte, so it kept the backslash, and
    # brms formulas such as `(1 \| g)` in skill tables read wrong (snag
    # HTMXObjects/gfm-escaped-pipe-28e01f28).
    using CommonMark
    import HTMXObjects: to_markdown_string
    html(x; kw...) = repr("text/html", render_markdown(x; rules=MarkdownRule[], kw...))
    cell(src) = "| a |\n|---|\n| $src |\n"

    # The spec's example and the reported formula, in header and body cells.
    # (A header cell's other attributes are the sort handler's business.)
    spec = "| f\\|oo  |\n| ------ |\n| b `\\|` az |\n| b **\\|** im |\n"
    @test contains(html(spec), ">f|oo</th>")
    @test contains(html(spec), "<td style=\"text-align: left\">b <code>|</code> az</td>")
    @test contains(html(spec), "<td style=\"text-align: left\">b <strong>|</strong> im</td>")
    @test contains(html(cell("`(1 + age \\|p\\| subjID)`"); math=false),
        "<code>(1 + age |p| subjID)</code>")
    @test contains(html("| `h\\|d` |\n|---|\n| x |\n"), "><code>h|d</code></th>")
    @test contains(html(cell("**`p\\|q`**")), "<strong><code>p|q</code></strong>")
    # The parser's tree carries GFM's literal, so any renderer sees it.
    @test contains(CommonMark.html(markdown_parser()(cell("`a\\|b`"))), "<code>a|b</code>")

    # Only a cell's escape: an escaped backslash before the pipe stays as
    # written, and a code span outside a table keeps its backslash.
    @test contains(html(cell("`x\\\\\\|y`")), "<code>x\\\\|y</code>")
    @test contains(html(cell("`x\\\\|y`")), "<code>x\\\\|y</code>")
    @test contains(html("Outside `a\\|b` a table."), "<code>a\\|b</code>")
    # A bare pipe in a code span stays in its cell, as before.
    @test contains(html(cell("`x|y`")), "<code>x|y</code>")

    # Math in a cell reads the same escape; outside a table `\|` stays TeX.
    @test contains(html(cell("\$\\|x\\|\$")), "data-htmxo-math=\"inline\">|x|</span>")
    @test contains(html("Norm \$\\|x\\|\$ here."), "data-htmxo-math=\"inline\">\\|x\\|</span>")
    @test contains(html(cell("\$a \\\\| b\$")), "data-htmxo-math=\"inline\">a \\\\| b</span>")

    # The projection escapes the pipe again, and reading it back renders the
    # same table: code spans, math and the reported row.
    for src in (spec, cell("`(1 + age \\|p\\| subjID)`"), cell("\$|x|\$"), cell("\$\\|x\\|\$"))
        md = to_markdown_string(render_markdown(src; rules=MarkdownRule[]))
        @test html(md) == html(src)
    end
    @test to_markdown_string(render_markdown(cell("`a\\|b`"); rules=MarkdownRule[])) ==
        "| a |\n| --- |\n| `a\\|b` |\n\n"
end
