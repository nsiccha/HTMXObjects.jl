using TestItemRunner

# A route's value may hold out-of-band pairs `content => id` (snag
# route-value-pair-be672f22). An htmx answer swaps them into the elements they
# name; a page and a Markdown read have nothing to swap and show the content.

@testitem "a route's out-of-band pair reads as its content on a page and in Markdown" tags=[:unit, :server] begin
    using HTMXObjects, HTTP
    import HTMXObjects: h, to_markdown_string
    @htmx struct PairSub
        __page__(content) = h.article(content)
        @get answer() = [h.p("saved"), h.section("rows") => "results"]
        @get only() = h.section("rows") => "results"
        @get data() = ["rows" => 3]
    end
    @htmx struct PairTop
        __page__(content) = h.main(content)
        __error__(err) = [h.p("failed"), "error" => "status"]
        @include sub = PairSub(; __parent__=__self__)
        @get single() = h.section("rows") => "results"
        @get text() = [h.p("saved"), "3 rows" => "count"]
        @get data() = ["rows" => 3, :rows => 4]
        @get nested() = Any[h.p("a"), Any[h.p("b"), "3 < 4" => :count], [h.b("x"), " y"] => "many"]
        @get kept() = (send_ahead(h.b("part") => "part"; keep=true); [h.p("rest"), "end" => "end"])
        @get broken() = error("on purpose")
    end
    route!(PairTop())
    body(target, headers...) = String(dispatch(:GET, target; headers=collect(Pair{String,String}, headers)).body)
    from(path, target) = body(target, "HX-Request" => "true", "HX-Current-URL" => "http://x$path")
    oob = "<section id=\"results\" hx-swap-oob=\"true\">rows</section>"

    @test body("/single") == "<main><section id=\"results\">rows</section></main>"
    @test body("/text") == "<main><p>saved</p><div id=\"count\">3 rows</div></main>"
    @test body("/nested") == "<main><p>a</p><p>b</p><div id=\"count\">3 &lt; 4</div><div id=\"many\"><b>x</b> y</div></main>"
    @test body("/kept") == "<main><b id=\"part\">part</b><p>rest</p><div id=\"end\">end</div></main>"
    @test body("/broken") == "<main><p>failed</p><div id=\"status\">error</div></main>"
    @test body("/sub/answer") == "<main><article><p>saved</p><section id=\"results\">rows</section></article></main>"

    # Markdown reads the content as if the route had returned it alone.
    @test body("/single?plain") == to_markdown_string(h.section("rows"))
    @test strip(body("/text?plain")) == "saved\n\n3 rows"
    @test body("/sub/answer?plain") == to_markdown_string([h.p("saved"), h.section("rows")])
    @test split(body("/kept?plain")) == ["**part**", "rest", "end"]
    @test split(body("/broken?plain")) == ["failed", "error"]
    @test to_markdown_string(h.form(h.input(; name="q")) => "search") == ""
    @test to_markdown_string(SemanticSection("Results", Any[h.p("rows") => "results", "a" => 1])) ==
        to_markdown_string(SemanticSection("Results", Any[h.p("rows"), "\"a\" => 1"]))

    # Both halves of a pair that names no element are data.
    @test body("/data") == "<main>&quot;rows&quot; =&gt; 3:rows =&gt; 4</main>"
    @test body("/data?plain") == "\"rows\" => 3:rows => 4"

    # An htmx answer swaps the pair out of band, wherever it is asked from: the
    # chrome it still owes goes around the rest, and there is none around nothing.
    @test from("/", "/text") == "<p>saved</p>\n<div id=\"count\" hx-swap-oob=\"true\">3 rows</div>"
    @test from("/sub", "/sub/answer") == "<p>saved</p>\n" * oob
    @test from("/other", "/sub/answer") == "<article><p>saved</p></article>\n" * oob
    @test from("/other", "/sub/only") == from("/sub", "/sub/only") == oob
    @test from("/other", "/sub/data") == "<article>&quot;rows&quot; =&gt; 3</article>"

    # These htmx answers replace the whole body, so they are pages.
    @test from("/other", "/sub/answer?__chrome__=full") == body("/sub/answer")
    @test body("/sub/answer", "HX-Request" => "true", "HX-History-Restore-Request" => "true",
               "HX-Current-URL" => "http://x/sub/answer") == body("/sub/answer")
end

@testitem "a slow route's out-of-band pair swaps as a quick one's does" tags=[:unit, :server] begin
    using HTMXObjects, HTTP
    using Treebars
    import HTMXObjects: h
    const gate = Base.Event()
    @htmx struct SlowPairs
        __page__(content) = h.main(content)
        @fresh @get answer() = (wait(gate); [h.tr(h.td("1")), h.tr(h.td("2")) => "row", "2 rows" => "count"])
        @fresh @get kept() = (send_ahead(h.b("part") => "part"; keep=true); wait(gate); h.p("rest"))
    end
    row, count = "<tr id=\"row\"><td>2</td></tr>", "<div id=\"count\">2 rows</div>"
    marked(html) = "<template>" * replace(html, "\">" => "\" hx-swap-oob=\"true\">"; count=1) * "</template>"
    hx = ["HX-Request" => "true", "HX-Current-URL" => "http://x/"]
    # The route ends once its first answer, a poller or a loading page, is out.
    function settled(target, headers; policy...)
        route!(SlowPairs(); operation_policy=OperationPolicy(; policy...))
        reset(gate)
        shown = final_answer(target; headers, wall_seconds=60, pause=0.02) do url, sent
            answer = dispatch(:GET, url; headers=sent)
            notify(gate)
            answer
        end
        @test shown.requests > 1
        shown
    end
    for policy in ((;), (; keep_progress=false), (; keep_terminal_tree=true))
        # The swap a poll ends with: the row stays a table's, and both pairs leave it.
        swapped = settled("/answer", hx; policy...).answer
        @test contains(swapped, "<tr><td>1</td></tr>" * marked(row) * marked(count))
        # A page has neither element yet.
        page = settled("/answer", ["Accept" => "text/html"]; policy...).answer
        @test contains(page, "<tr><td>1</td></tr>" * row * count)
        @test !contains(page, "<template>")
    end
    @test contains(settled("/kept", hx).answer, marked("<b id=\"part\">part</b>") * "<p>rest</p>")
    @test contains(settled("/kept", ["Accept" => "text/html"]).answer, "<b id=\"part\">part</b><p>rest</p>")
end

@testitem "out-of-band pairs reach their elements in a browser" setup=[ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets
        using Treebars
        import HTMXObjects: h, Raw
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        htmx_js = read(HTMXObjects._vendor_file(:htmx), String)
        # Chrome's clock runs ahead of the server's, so a slow route ends at its
        # poller's first request, not after a time.
        gate = Base.Event()
        # On `/`: one click after another, each once the last has settled.
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
          if (location.pathname !== '/') return;
          const text = id => (document.getElementById(id) || {}).textContent;
          const wait = async cond => { for (let n = 0; n < 400 && !cond(); n++) await new Promise(r => setTimeout(r, 20)); return cond(); };
          const lines = [];
          for (const [id, slot, count] of [['quick', 'slot', '1'], ['slow', 'slot', '2'], ['rows', 'body', '3']]) {
            document.getElementById(id).click();
            const ok = await wait(() => text('count') === count && text(slot).includes('saved ' + count));
            lines.push([id, ok, text('count'), text('row'), document.querySelectorAll('#count').length,
              document.querySelectorAll('#row').length, document.querySelectorAll('#row > td').length,
              document.querySelectorAll('#main template, #main .treebar-poller').length].join(' '));
          }
          const result = document.createElement('pre'); result.id = 'checks';
          result.textContent = lines.join('\n');
          document.body.appendChild(result);
        });
        """))
        slowly(value) = (wait(gate); value)
        pairs(n) = (h.tr(h.td("row $n")) => "row", "$n" => "count")
        @htmx struct BrowserPairSub
            __page__(content) = h.article(content)
            @fresh @get quick() = [h.p("saved 1"), pairs(1)...]
            @fresh @get slow() = slowly([h.p("saved 2"), pairs(2)...])
            @fresh @get rows() = slowly([h.tr(h.td("saved 3")), pairs(3)...])
        end
        @htmx struct BrowserPairs
            __page__(content) = htmx(h.main(content; id="main"); extra_head=(driver,), assets="/test-assets",
                sse_version=nothing, ws_version=nothing, preload_version=nothing, hyperscript_version=nothing,
                pico_version=nothing, feedback=false, compose=false, overlay=false)
            @include sub = BrowserPairSub(; __parent__=__self__)
            @get index() = h.div(h.p("0"; id="count"), h.div("empty"; id="slot"),
                h.table(h.tbody(h.tr(h.td("row 0"); id="row")), h.tbody(h.tr(h.td("empty")); id="body")),
                h.button("quick"; id="quick", hx_get="/sub/quick", hx_target="#slot"),
                h.button("slow"; id="slow", hx_get="/sub/slow", hx_target="#slot"),
                h.button("rows"; id="rows", hx_get="/sub/rows?__chrome__=none", hx_target="#body"))
        end
        route!(BrowserPairs())
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/test-assets/htmx.min.js" &&
                return HTTP.Response(200, ["Content-Type" => "application/javascript"], htmx_js)
            path == "/favicon.ico" && return HTTP.Response(204)
            contains(req.target, "__htmxo_operation") ? notify(gate) : reset(gate)
            first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
        end
        shown(path) = mktempdir() do profile
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=20000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port$path`)
        end
        try
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, shown("/"))
            @test !isnothing(checks) && split(checks[1], '\n') ==
                ["quick true 1 row 1 1 1 1 0", "slow true 2 row 2 1 1 1 0", "rows true 3 row 3 1 1 1 0"]
            isnothing(checks) || @info "out-of-band pairs in the browser" checks=checks[1]
            # A page that loads slowly has no such element to replace: it shows them.
            page = shown("/sub/slow")
            @test contains(page, r"<main id=\"main\"><article>.*saved 2.*<div id=\"count\">2</div>"s)
            @test !contains(page, "hx-swap-oob=\"true\"")
        finally
            close(server)
        end
    end
end
