@testitem "code_editor preserves source and named form fallback" tags=[:unit] begin
    using HTMXObjects, JSON
    import HTMX
    value = "\nα = \"😀\"\r\n\t# e\u0301\n</textarea><script>alert(1)</script>\n"
    node = code_editor(value; name="body", label="Source <one>", source_id="card/α", assets=false)
    html = repr("text/html", node)
    @test occursin("name=\"body\"", html)
    @test occursin("Source &lt;one&gt;", html)
    @test !occursin("<script>alert(1)</script>", html)
    @test occursin("&lt;/textarea&gt;", html)
    editor = first(HTMX.children(node)).content
    config = JSON.parse(HTMX.attrs(editor)[Symbol("data-htmxo-code-editor")])
    @test config["value"] == value
    @test config["source_id"] == "card/α"
    @test config["language"] == "julia"
    @test config["diagnostics"] == []
    @test startswith(config["label_id"], "htmxo-code-")
    md = HTMXObjects.to_markdown_string(node)
    @test occursin("Source <one>", md)
    @test occursin("α =", md)
    @test occursin("```julia", md)
    @test !occursin("data-htmxo-code-editor", md)
    for language in (:julia, :stan, :flatppl, :r, :python, :text)
        @test occursin("readonly", repr("text/html", code_editor(""; name="x", label="Empty", source_id="x", language, readonly=true, assets=false)))
    end
    flatppl = code_editor("mu ~ Normal(0, 1)  % prior\n"; name="m", label="Model", source_id="m", language=:flatppl, assets=false)
    @test JSON.parse(HTMX.attrs(first(HTMX.children(flatppl)).content)[Symbol("data-htmxo-code-editor")])["language"] == "flatppl"
    @test occursin("```flatppl", HTMXObjects.to_markdown_string(flatppl))
    @test_throws ArgumentError code_editor(""; name="", label="Source", source_id="x")
    @test_throws ArgumentError code_editor(""; name="x", label="", source_id="x")
    @test_throws ArgumentError code_editor(""; name="x", label="Source", source_id="")
    @test_throws ArgumentError code_editor(""; name="x", label="Source", source_id="x", language=:unknown)
    @test_throws ArgumentError code_editor(""; name="x", label="Source", source_id="x", rows=0)
end

@testitem "code_editor assets share the linked and offline runtime contract" tags=[:unit] begin
    using HTMXObjects
    editor = code_editor("x = 1\n"; name="x", label="Source", source_id="one", assets=false)
    page = htmx(editor; assets="/vendor", runtime=:linked, extra_head=code_editor_assets())
    html = repr("text/html", page)
    @test count("/vendor/htmxo/code_editor_script.js?v=", html) == 1
    @test count("/vendor/htmxo/code_editor_styles.css?v=", html) == 1
    @test !occursin("node_modules", html)
    @test !occursin("</script", lowercase(HTMXObjects._runtime_text(:code_editor_script)))
    mktempdir() do dir
        files = copy_vendorfiles(dir; packages=(), pages=repr("text/html", page))
        @test joinpath(dir, "htmxo", "code_editor_script.js") in files
        @test read(joinpath(dir, "htmxo", "code_editor_script.js"), String) == HTMXObjects._runtime_text(:code_editor_script)
    end
    inline = repr("text/html", code_editor(""; name="x", label="Source", source_id="inline"))
    @test occursin("htmxoCodeEditor", inline)
    @test occursin(".htmxo-code-editor", inline)
    # The docstring's hand-built head: the tuple splatted into a head node.
    head = repr("text/html", h.head(h.meta(charset="utf-8"), code_editor_assets()...))
    @test occursin("htmxoCodeEditor", head) && occursin(".htmxo-code-editor", head)
end
