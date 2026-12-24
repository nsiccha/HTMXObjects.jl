@testitem "an ordered list keeps the number it starts at" setup=[HTMXOTestImports] tags=[:unit, :markdown] begin
    # Every ordered list rendered from 1, so a note whose items 33 to 40 stood
    # under two headings read 1 to 7 and 1, and references to "item 34" named the
    # wrong item (snag HTMXObjects/markdown-ordered-160d0510).
    using CommonMark
    import HTMXObjects: to_markdown_string
    render(x) = render_markdown(x; rules=MarkdownRule[])
    html(x) = repr("text/html", render(x))
    markdown(x) = to_markdown_string(render(x))
    plain(x) = repr("text/plain", SemanticGroup(render(x)))
    numbers(text) = [parse(Int, m[1]) for m in eachmatch(r"^ *(\d+)\. "m, text)]

    # The reported shape: a heading between two lists, tight and loose.
    tight = "## One\n\n33. a\n34. b\n\n## Two\n\n40. c\n"
    loose = "## One\n\n33. a\n\n34. b\n\n## Two\n\n40. c\n"
    @test contains(html(tight), "<ol start=\"33\"><li>a</li><li>b</li></ol>")
    @test contains(html(tight), "<ol start=\"40\"><li>c</li></ol>")
    @test contains(html(loose), "<ol start=\"33\"><li><p>a</p></li><li><p>b</p></li></ol>")
    for source in (tight, loose)
        @test numbers(markdown(source)) == [33, 34, 40]
        @test numbers(plain(source)) == [33, 34, 40]
        # Reading the Markdown back renders the same numbers.
        @test numbers(markdown(markdown(source))) == [33, 34, 40]
    end

    # 0 is a start of its own; the later items' own numbers do not count.
    @test contains(html("0. a\n1. b\n"), "<ol start=\"0\">")
    @test numbers(markdown("0. a\n1. b\n")) == numbers(plain("0. a\n1. b\n")) == [0, 1]
    @test numbers(markdown("5. a\n5. b\n9. c\n")) == [5, 6, 7]
    # A list that a paragraph interrupts goes on where it was.
    @test numbers(markdown("1. a\n\ntext\n\n2. b\n")) == [1, 2]
    # A nested list keeps its own start, under a numbered and a bullet item.
    nested = "3. a\n\n   7. b\n"
    @test contains(html(nested), "<ol start=\"3\"><li><p>a</p><ol start=\"7\"><li>b</li></ol></li></ol>")
    @test numbers(plain(nested)) == [3, 7]
    @test contains(html("- a\n\n  7. b\n"), "<ol start=\"7\">")
    # Only a list from 1 may interrupt a paragraph, so the Markdown must keep a
    # blank line before any other one for it to read back as a list.
    for source in (nested, "text\n\n33. a\n34. b\n")
        @test html(markdown(source)) == html(source)
    end

    # A list from 1 and a bullet list get no attribute.
    @test contains(html("1. a\n2. b\n"), "<ol><li>a</li><li>b</li></ol>")
    @test contains(html("- a\n- b\n"), "<ul><li>a</li><li>b</li></ul>")

    # The stock CommonMark writer names the same starts, and a parsed tree
    # renders as its text does.
    starts(text) = [m[1] for m in eachmatch(r"<ol( start=\"\d+\")?>", text)]
    for source in (tight, loose, "0. a\n", "1. a\n", nested)
        ast = markdown_parser()(source)
        @test starts(repr("text/html", render_markdown(ast))) == starts(html(source)) ==
            starts(CommonMark.html(ast))
    end
end
