using TestItemRunner

@testitem "Trusted inline scripts and styles render verbatim while ordinary text escapes once" tags=[:unit] begin
    using HTMXObjects
    import HTMX

    render(node) = auto(node; wrap=identity)
    # Browsers leave character references inside script and style bodies untouched.
    assets = (request_feedback_script, overlay_bar_script, show_when_script,
              compose_box_script, loading_indicator_script, htmxo_utility_styles,
              request_feedback_style, overlay_bar_style, compose_box_styles)
    @testset "$asset" for asset in assets
        node = asset()
        body = join(String.(HTMX.children(node)))
        html = render(node)
        @test !isempty(body) && contains(html, body)
        @test !occursin(r"&#39;|&gt;|&lt;|&amp;|&quot;", html)
        if asset in (request_feedback_script, overlay_bar_script)
            @test contains(html, "addEventListener('DOMContentLoaded'")
        elseif asset === htmxo_utility_styles
            @test contains(html, ".htmxo-app-layout > aside")
            @test contains(html, "content: ' / '")
        end
    end

    text = "a>b&c'd<e\""
    escaped = "a&gt;b&amp;c&#39;d&lt;e&quot;"
    @test render(h.p(text; title=text)) == "<p title=\"$escaped\">$escaped</p>"
    @test render(h.script(text)) == "<script>$escaped</script>"
    @test render(h.style(text)) == "<style>$escaped</style>"
end

@testitem "Inline JavaScript survives rendering and runs in Chrome" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects

    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        js = "document.body.dispatchEvent(new CustomEvent('htmx:beforeRequest', {detail: {elt: document.body}}));"
        page = auto(h.body(loading_indicator_script(), h.script(Raw(js))); wrap=identity)
        @test contains(page, "<script>$js</script>")
        dom = mktempdir() do dir
            path = joinpath(dir, "index.html")
            write(path, page)
            profile = joinpath(dir, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --dump-dom --user-data-dir=$profile file://$path`)
        end
        @test contains(dom, "<body aria-busy=\"true\">")
    end
end
