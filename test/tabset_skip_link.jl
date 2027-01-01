# A tabset with a sidebar lets a keyboard reader skip the sidebar's controls: a
# link after the tabs, out of sight until the keyboard reaches it, that moves
# the focus to the open panel (snag websim-five-help-1b52d93b, decision 0clfcse).

@testitem "a tabset with a sidebar has a link past it, in the page's language" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    html(x) = repr("text/html", x)
    two(; kw...) = tabset("Picture" => h.p("chart"), "Table" => h.p("rows"); id="ts", kw...)
    side = h.aside("controls")
    link(text, panel=1) = "</ul><a href=\"#ts-tab-$panel\" class=\"htmxo-skip-link\">$text</a></nav>"
    @test contains(html(two(; sidebar=side)), link("Skip to the view"))
    @test contains(html(two(; sidebar=side, active=2)), link("Skip to the view", 2))
    @test contains(html(two(; sidebar=side, skip_link="Zum Diagramm")), link("Zum Diagramm"))
    # None without a sidebar to pass, or where the app leaves it out.
    for ts in (two(), two(; skip_link="Past"), two(; sidebar=side, skip_link=false))
        @test !contains(html(ts), "class=\"htmxo-skip-link\"")
    end
    # A control of the page, not its content: not in the page's Markdown, and
    # the tabset's default id does not depend on it.
    @test !contains(HTMXObjects.to_markdown_string(two(; sidebar=side)), "Skip")
    id(; kw...) = match(r"^<div id=\"([^\"]+)\"", html(tabset("A" => h.p("a"); sidebar=side, kw...)))[1]
    @test id() == id(; skip_link=false) == id(; skip_link="Past")

    @htmx struct SkipLinkApp
        @param rate::Float64 = 1.0
        "One"
        @get one() = h.p(rate)
        "Two"
        @get two() = h.p(2rate)
        @get index() = semantic_app(__self__; presentation=:tabs, select=e -> e.name in (:one, :two))
        @get german() = htmx(semantic_app(__self__; presentation=:tabs, select=e -> e.name in (:one, :two)); lang="de")
        @get own() = semantic_app(__self__; presentation=:tabs, skip_link="To the numbers", select=e -> e.name in (:one, :two))
        @get without() = semantic_app(__self__; presentation=:tabs, skip_link=false, select=e -> e.name in (:one, :two))
    end
    route!(SkipLinkApp(); operation_policy=:blocking)
    page(url) = String(dispatch(:GET, url).body)
    past(url) = [m[1] for m in eachmatch(r"</ul><a href=\"#[^\"]*-tab-1\" class=\"htmxo-skip-link\">([^<]*)</a></nav>", page(url))]
    @test past("/") == ["Skip to the view"]
    @test past("/own") == ["To the numbers"]
    @test isempty(past("/without"))
    # refused: only the tabs page has a sidebar to pass.
    @test_throws "semantic_app skip_link=" semantic_app(SkipLinkApp(); skip_link=false)
    # The page's language chooses the words.
    @test HTMXObjects._lang_entry(HTMXObjects._TABSET_SKIP_LINK_TEXTS, "de-AT") == "Zur Ansicht springen"
end

@testitem "the link past a tabset's sidebar takes the keyboard to the open panel, in a real browser" setup=[HTMXOTestImports, TabsetBrowser] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        body = h.main(h.button("before"; id="before"),
            tabset("Eins" => h.p("eins"), "Zwei" => h.button("in zwei"; id="in-zwei"); id="ts",
                sidebar=h.aside(h.input(; id="first"), h.input(; id="second"))))
        shell = htmx(body; assets=:vendor, feedback=false, compose=false, thread=false,
            treebars_assets=false, preload_version=nothing, pico_version=HTMXObjects._PICO_VERSION)
        page = repr("text/html", shell)
        # A page with its own head, which has not added `tabset_script`.
        scriptless = replace(page, repr("text/html", tabset_script()) => ""; count=1)
        @test scriptless != page
        vendorfiles()
        server = HTTP.serve!("127.0.0.1", 0; listenany=true, verbose=false) do req
            path = HTTP.URI(req.target).path
            path in ("/", "/scriptless") && return HTTP.Response(200, ["Content-Type" => "text/html"],
                path == "/" ? page : scriptless)
            startswith(path, "/vendor/") && return dispatch(:GET, req.target; headers=collect(req.headers))
            HTTP.Response(404)
        end
        shows = "(r => String(r.width > 20 && r.height > 10))(document.querySelector('.htmxo-skip-link').getBoundingClientRect())"
        top = "String(Math.round(document.getElementById('first').getBoundingClientRect().top))"
        try
            with_browser(; options=`--hide-scrollbars`) do b
                for path in ("/", "/scriptless"), tab in (1, 2)
                    @test open_page(b, "http://127.0.0.1:$(HTTP.port(server))$path"; ready="document.readyState === 'complete'")
                    evaluate(b, "document.getElementById('ts-tablink-$tab').click(); document.getElementById('ts-tablink-2').focus(); ''")
                    path == "/" && evaluate(b, "document.getElementById('ts-tablink-$tab').focus(); ''")
                    @test evaluate(b, shows) == "false"
                    before = evaluate(b, top)
                    # The next stop after the tabs: in sight, and nothing moved.
                    press(b, "Tab")
                    @test evaluate(b, "document.activeElement.className") == "htmxo-skip-link"
                    @test evaluate(b, shows) == "true"
                    @test evaluate(b, top) == before
                    # Nothing shows through it, and nothing of the page covers it.
                    @test !occursin(r"^rgba|transparent", evaluate(b, "getComputedStyle(document.activeElement).backgroundColor"))
                    @test evaluate(b, "(r => String(document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2) === document.activeElement))(document.activeElement.getBoundingClientRect())") == "true"
                    address = evaluate(b, "location.href")
                    press(b, "Enter")
                    # The panel open now, not the one open at first.
                    @test focused(b) == "ts-tab-$tab"
                    @test evaluate(b, "location.href") == address
                    @test evaluate(b, shows) == "false"
                    # From the tabs without it, the sidebar comes next.
                    evaluate(b, "document.querySelector('.htmxo-skip-link').focus(); ''")
                    press(b, "Tab")
                    @test focused(b) == "first"
                end
            end
        finally
            close(server)
        end
    end
end
