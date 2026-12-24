using TestItemRunner

# `htmx(...; scripts=:after_paint)`: the head keeps its stylesheets and an
# inline loader; every script that held the first paint waits in
# `<template id="htmxo-scripts">` and runs once the page has painted, a script
# of the runtime only when the page shows what uses it.

@testsnippet AfterPaintPages begin
    # A script entry of the template, by its `data-htmxo-block`, as its
    # attributes (an unnamed one under "").
    function script_entries(page)
        template = match(r"<template id=\"htmxo-scripts\">(.*?)</template>"s, page)
        isnothing(template) && return Dict{String,Dict{String,String}}()
        entries = Dict{String,Dict{String,String}}()
        for m in eachmatch(r"<script\b([^>]*)>"s, template[1])
            attrs = Dict(a[1] => replace(a[2], "&quot;" => "\"", "&#34;" => "\"", "&amp;" => "&")
                         for a in eachmatch(r"([a-z-]+)=\"([^\"]*)\"", m[1]))
            entries[get(attrs, "data-htmxo-block", "")] = attrs
        end
        entries
    end
    head_of(page) = match(r"<head>(.*)</head>"s, page)[1]
    # The head without its templates: what the parser runs. (KaTeX's and
    # Prism's templates hold scripts their runtime blocks load on demand.)
    without_templates(text) = replace(text, r"<template\b.*?</template>"s => "")
    outside_template(page) = without_templates(head_of(page))
    script_srcs(text) = [m[1] for m in eachmatch(r"<script\b[^>]*\bsrc=\"([^\"]+)\""s, text)]
    stylesheets(text) = [m[1] for m in eachmatch(r"<link rel=\"stylesheet\" href=\"([^\"]+)\""s, text)]
end

@testitem "scripts=:after_paint moves every paint-holding head script into the loader's template" setup=[HTMXOTestImports, AfterPaintPages] tags=[:unit] begin
    using Treebars
    import HTMXObjects: _SCRIPT_LOADER, _runtime_text
    kw = (; assets=:vendor, runtime=:linked, pico_version=HTMXObjects._PICO_VERSION)
    app_head = (h.script(; src="/app.js"), h.script(Raw("window.appInit = 1;")),
        h.script(Raw("{}"); type="application/json", id="app-data"),
        h.script(; src="/module.js", type="module"), h.script(; src="/late.js", defer=true))
    blocking = repr("text/html", htmx(h.p("x"); kw..., extra_head=app_head))
    page = repr("text/html", htmx(h.p("x"); kw..., scripts=:after_paint, extra_head=app_head))

    # The default stays as it was: every script holds the paint in place.
    @test repr("text/html", htmx(h.p("x"); kw..., extra_head=app_head, scripts=:blocking)) == blocking
    @test !contains(blocking, "htmxo-scripts")

    # Outside the template the head holds the loader and the scripts that
    # never held the paint: a data block, a module, a deferred script.
    outside = outside_template(page)
    tags = [m.match for m in eachmatch(r"<script\b[^>]*>", outside)]
    @test count(==("<script>"), tags) == 1
    @test contains(outside, _SCRIPT_LOADER)
    @test script_srcs(outside) == ["/module.js", "/late.js"]
    @test contains(outside, "type=\"application/json\"")

    # Every stylesheet stays in the head, in its order: they alone hold the paint.
    @test stylesheets(page) == stylesheets(blocking)
    @test !isempty(stylesheets(page))

    # Every script that held the paint is an entry, in the same order. The
    # loader defines `htmxoReady` itself, so the `ready` block stays out.
    template = match(r"<template id=\"htmxo-scripts\">(.*?)</template>"s, page)[1]
    parsed = script_srcs(without_templates(head_of(blocking)))
    @test script_srcs(template) == filter(src -> !contains(src, "/htmxo/ready.js") &&
                                                src ∉ ("/module.js", "/late.js"), parsed)
    @test any(contains("/htmxo/ready.js"), parsed)
    @test contains(template, "window.appInit = 1;")

    # Each entry says when it runs.
    entries = script_entries(page)
    @test entries["htmx"]["data-htmxo-with"] == "htmx"
    @test entries["sse"]["data-htmxo-with"] == "htmx"
    @test entries["request_feedback_script"]["data-htmxo-with"] == "htmx"
    @test entries["tabset_script"]["data-htmxo-uses"] == ".tabset"
    @test entries["hyperscript"]["data-htmxo-uses"] == "[_], [script], [data-script], script[type=\"text/hyperscript\"]"
    @test entries["table_runtime"]["data-htmxo-uses"] == "table"
    @test entries["table_runtime"]["data-htmxo-needs"] == "comparison toast_script"
    @test entries["semantic_browser"]["data-htmxo-uses"] == "[data-htmxo-browser], template[data-htmxo-disclosure]"
    @test entries["semantic_browser"]["data-htmxo-needs"] == "comparison semantic_refresh semantic_follow"
    @test entries["treebars_script"]["data-htmxo-uses"] ==
        ".treebar-node, .treebar-ws-frame, .treebar-board, .treebar-poller"
    @test entries["treebars_script"]["data-htmxo-with"] == "htmx"
    for always in ("comparison", "toast_script")
        @test !any(k -> k in ("data-htmxo-uses", "data-htmxo-with"), keys(entries[always]))
    end
    # A linked block keeps its link; an app's script is always run, unnamed.
    @test entries["tabset_script"]["data-htmxo-runtime"] == "tabset_script"
    @test !haskey(entries, "ready")
    @test contains(template, "<script src=\"/app.js\"></script>")

    # Unknown modes fail loudly.
    @test_throws ArgumentError htmx(h.p("x"); kw..., scripts=:defer)
    # pico_page forwards the mode.
    framed = repr("text/html", HTMXObjects.pico_page(h.p("x"); assets=:vendor, runtime=:linked,
        pico_version=HTMXObjects._PICO_VERSION, scripts=:after_paint))
    @test contains(framed, "<template id=\"htmxo-scripts\">")
end

@testitem "scripts=:after_paint with an inline runtime names each inline block" setup=[HTMXOTestImports, AfterPaintPages] tags=[:unit] begin
    using Treebars
    import HTMXObjects: _runtime_text
    page = repr("text/html", htmx(h.p("x"); scripts=:after_paint))
    outside = outside_template(page)
    # The CDN libraries and the inline runtime are entries; styles stay.
    @test count("<script", outside) == 1
    @test contains(outside, "<style>")
    entries = script_entries(page)
    @test startswith(entries["htmx"]["src"], "https://cdn.jsdelivr.net/npm/htmx.org@")
    @test entries["tabset_script"]["data-htmxo-uses"] == ".tabset"
    @test !haskey(entries["tabset_script"], "data-htmxo-runtime")
    @test contains(page, "<script data-htmxo-block=\"tabset_script\" data-htmxo-uses=\".tabset\">" *
        _runtime_text(:tabset_script) * "</script>")
end

@testitem "a static export of an after-paint page keeps when each script runs" setup=[HTMXOTestImports, AfterPaintPages] tags=[:unit] begin
    using Treebars
    kw = (; assets=:vendor, pico_version=HTMXObjects._PICO_VERSION, scripts=:after_paint)
    inline = htmx(h.p("x"); kw...)
    linked = htmx(h.p("x"); kw..., runtime=:linked)
    for transform in (val -> static_transform(val), val -> static_transform(val, StaticExport()))
        exported = repr("text/html", transform(linked))
        # The runtime is back inline, its entries still named and marked …
        @test !contains(exported, "data-htmxo-runtime") && !contains(exported, "/htmxo/")
        @test script_entries(exported)["tabset_script"]["data-htmxo-uses"] == ".tabset"
        # … exactly as an inline page exports, apart from the pinned libraries.
        @test replace(exported, r"\?v=[0-9.]+\"" => "\"") == repr("text/html", transform(inline))
    end
    # A bundle that carries the runtime files keeps the links.
    kept = repr("text/html", static_transform(linked, StaticExport(; runtime=:linked)))
    @test script_entries(kept)["tabset_script"]["data-htmxo-runtime"] == "tabset_script"

    # An export answers every operation blocking, so it holds no poller: the
    # scripts that drive one stay out, and Treebars' own script stays, still
    # run when the page shows a tree.
    server_blocks = ("live_refresh", "auto_terminal", "mutation_poll", "operation_stream", "sent_ahead")
    for page in (inline, linked)
        live = script_entries(repr("text/html", page))
        @test all(name -> haskey(live, name), server_blocks)
        for spec in (StaticExport(), StaticExport(; runtime=:linked))
            exported = repr("text/html", static_transform(page, spec))
            entries = script_entries(exported)
            @test !any(name -> haskey(entries, name), server_blocks)
            @test !any(name -> contains(exported, "/htmxo/$name.js"), server_blocks)
            @test sort(collect(keys(entries))) == sort(filter(!in(server_blocks), collect(keys(live))))
            @test entries["treebars_script"]["data-htmxo-uses"] == live["treebars_script"]["data-htmxo-uses"]
        end
    end
end

@testitem "every runtime script says when an after-paint page runs it" setup=[HTMXOTestImports] tags=[:unit] begin
    using Treebars
    import HTMXObjects: _SCRIPT_USES, _runtime_blocks, _VENDOR_ASSETS
    blocks = _runtime_blocks()
    # A new script block, or a new vendored library, must be classified here:
    # left out, it would always run, and a block meant to run always says so.
    for (name, (ext, _)) in pairs(blocks)
        ext === :js && @test haskey(_SCRIPT_USES, name)
    end
    # Pico is a stylesheet. KaTeX, PrismJS and PDF.js are never classic head
    # scripts: the head names them in an inert template, from which their block
    # (`math_script`, `syntax_script`, `pdf_panel_script`) loads them.
    for pkg in keys(_VENDOR_ASSETS)
        pkg in (:pico, :katex, :prism, :pdfjs) || @test haskey(_SCRIPT_USES, pkg)
    end
    for (name, use) in pairs(_SCRIPT_USES)
        @test haskey(blocks, name) || haskey(_VENDOR_ASSETS, name)
        @test all(need -> haskey(blocks, need), use.needs)
        @test isnothing(use.with) || haskey(_SCRIPT_USES, Symbol(use.with))
    end

    # Each marker names markup its component renders.
    html(x) = repr("text/html", x)
    @test contains(html(tabset("A" => h.p("a"), "B" => h.p("b"))), "class=\"tabset")
    @test contains(html(choice_list("fruit", ["a", "b"])), "htmxo-choice-list")
    @test contains(html(compose_box("message")), "htmxo-compose-textarea")
    @test contains(html(card_deck([("a", h.p("A"))]; id="d")), "data-htmxo-deck")
    @test contains(html(pdf_panel(Any[]; id="p")), "data-htmxo-pdf-viewer")
    @test contains(html(render_markdown("An \$x^2\$ here.")), "htmxo-math")
    @test contains(html(SemanticCode(:julia, "x = 1")), "class=\"language-julia")
    @test contains(html(link_terms(h.p("Ein Modell."), Glossary(["Modell" => "Die Deklaration."]))), "htmxo-term")
    @test contains(html(h.div(; url_params(k = 1; values = (k = [1, 2],))...)), "data-htmxo-url-params")
    @test contains(html(sortable_table(["A"], [h.tr(h.td("1"))])), "<table")
    root = Treebars.initialize_progress!(:state; description="markers")
    tree = Treebars.with_progress(node -> html(Treebars.htmx_render(root)), root, 2; description="step")
    # Every node of a tree, the server's or the one `treebarRender` draws, is a
    # `.treebar-node`; the frame `treebarRender` draws into is a `.treebar-ws-frame`.
    @test occursin(r"class=\"[^\"]*\btreebar-node\b", tree)
    @test occursin(r"class=\"[^\"]*\btreebar-ws-frame\b", Treebars.htmx_ws_render(root; id="frame"))
end

@testitem "an after-paint page runs each script once the page shows what uses it, in a browser" setup=[HTMXOTestImports, AfterPaintPages] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Treebars, Sockets
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        html(x) = repr("text/html", x)
        kw = (; assets=:vendor, runtime=:linked, pico_version=HTMXObjects._PICO_VERSION, scripts=:after_paint)
        table() = sortable_table(["A", "B"], [h.tr(h.td("1"), h.td("x")), h.tr(h.td("2"), h.td("y"))]; id="late-table")
        tabs() = tabset("One" => h.p("1"), "Two" => h.p("2"); names=["one", "two"], url_param="tab")
        # A Treebars tree whose step still runs: the server wrote its clock,
        # which Treebars' script ticks on.
        root = Treebars.initialize_progress!(:state; description="Fit")
        tree = Treebars.with_progress(root, 10; description="Sampling") do node
            Treebars.update_progress!(node, Treebars.IncrementBy(3))
            sleep(0.2)
            html(Treebars.htmx_render(root))
        end
        clock = strip(match(r"<span class=\"treebar-duration\"[^>]*data-treebar-status=\"running\"[^>]*>([^<]*)<", tree)[1])

        # Each page: what it shows, the scripts it should run (besides the ones
        # every page runs) and the check that they set up what it shows. `htmx`
        # stands for every script that runs with htmx.
        pages = [
            (name="plain", body=(h.p("plain"),), head=(), query="", blocks=String[],
             check="typeof htmxoFormatNumber === 'function' && typeof htmxoToast === 'function' && !window.htmx"),
            (name="htmx", body=(h.div(; id="target", hx_get="/frag/plain", hx_trigger="load"),), head=(), query="",
             blocks=["htmx"], check="!!document.getElementById('frag-plain')"),
            (name="hyperscript", body=(Raw("<div id=\"hs\" _=\"init add .hs-ok to me\">hs</div>"),), head=(), query="",
             blocks=["hyperscript"], check="document.getElementById('hs').classList.contains('hs-ok')"),
            (name="tabset", body=(tabs(),), head=(), query="?tab=two", blocks=["tabset_script", "url_anchor"],
             check="(a => a && a.dataset.tabName === 'two' && a.getAttribute('tabindex') === '0' && " *
                   "!document.querySelector('.tabset > nav [role=tab]:not([tabindex])'))" *
                   "(document.querySelector('.tabset > nav [aria-selected=\"true\"]'))"),
            (name="table", body=(table(),), head=(), query="", blocks=["table_runtime", "download_table", "url_anchor"],
             check="window.htmxoStickyBound === true && typeof downloadTableCsv === 'function'"),
            (name="deck", body=(card_deck([("a", h.p("A")), ("b", h.p("B"))]; id="deck", view=:carousel, assets=false),),
             head=card_deck_assets(), query="", blocks=["card_deck_script"],
             check="document.getElementById('deck').htmxoDeckObserved === true"),
            (name="math", body=(render_markdown("Some \$x^2\$ here."),), head=(), query="", blocks=["math_script"],
             check="!!document.querySelector('.katex')"),
            (name="code", body=(SemanticCode(:julia, "x = 1"),), head=(), query="", blocks=["syntax_script"],
             check="!!document.querySelector('code.language-julia .token')"),
            (name="choice", body=(choice_list("fruit", ["a", "b"]),), head=(), query="", blocks=["choice_list"],
             check="typeof htmxoChoiceFilter === 'function'"),
            (name="compose", body=(compose_box("message"),), head=(), query="", blocks=["compose_box_script"],
             check="typeof htmxoComposeRebind === 'function'"),
            (name="thread", body=(live_thread([]; id="thread"),), head=(), query="", blocks=["live_thread_script"],
             check="typeof window.htmxoThread === 'object'"),
            (name="pdf", body=(pdf_overlay(pdf_panel(Any[]; id="pdf", assets=false)),), head=pdf_panel_assets(),
             query="", blocks=["pdf_panel_script"], check="typeof window.htmxoPdf === 'object'"),
            (name="glossary", body=(link_terms(h.p("Ein Modell."), Glossary(["Modell" => "Die Deklaration."])),),
             head=(), query="", blocks=["glossary"], check="typeof window.htmxoGlossary !== 'undefined'"),
            # Shown later: a script inserts a table after the page has loaded,
            # then asks for the runtime.
            (name="later", body=(h.p("later"), h.script(Raw("addEventListener('load', () => setTimeout(() => {" *
                "document.body.insertAdjacentHTML('beforeend', " * repr(html(table())) * ");" *
                "htmxoReady(() => { window.laterReady = window.htmxoStickyBound === true; }); }, 100));"))),
             head=(), query="", blocks=["table_runtime", "download_table", "url_anchor"], check="window.laterReady === true"),
            # Shown while a batch still runs: a head script inserts math, and
            # asks for the runtime while a later script of that batch loads.
            (name="nested", body=(h.p("nested"),), query="", blocks=["math_script"],
             head=(h.script(Raw("document.body.insertAdjacentHTML('beforeend', " *
                       repr(html(render_markdown("Late \$z^2\$."))) * ");" *
                       "setTimeout(() => htmxoReady(() => { window.nestedRan = " *
                       "!!document.querySelector('head > script[data-htmxo-block=\"math_script\"]'); }), 100);")),
                   h.script(; src="/slow.js")),
             check="window.nestedRan === true && window.slowRan === true"),
            # An app's own scripts, each marked with what uses it: the one the
            # page shows runs, the other does not.
            (name="marked", body=(h.p("marked"; class="app-widget"),), query="", blocks=["app_widget"],
             head=(h.script(; src="/app/widget.js", data_htmxo_block="app_widget", data_htmxo_uses=".app-widget"),
                   h.script(; src="/app/absent.js", data_htmxo_block="app_absent", data_htmxo_uses=".app-absent")),
             check="window.widgetRan === true && window.absentRan === undefined"),
            # A Treebars tree on a page without htmx: its running clock ticks.
            (name="tree", body=(Raw(tree),), head=(), query="", blocks=["treebars_script"],
             check="(d => !!d && d.textContent.trim() !== " * repr(clock) * ")" *
                   "(document.querySelector('.treebar-duration[data-treebar-status=\"running\"]'))"),
            # A frame a page script draws a browser-side tree into
            # (`treebarRender`), inserted after load: Treebars' script runs
            # before `htmxoReady` calls back.
            (name="frame", body=(h.p("frame"), h.script(Raw("addEventListener('load', () => setTimeout(() => {" *
                "document.body.insertAdjacentHTML('beforeend', '<div id=\"fit\" class=\"treebar-ws-frame\"></div>');" *
                "htmxoReady(() => { window.frameReady = typeof window.treebarUpdatePoller === 'function'; }); }, 100));"))),
             head=(), query="", blocks=["treebars_script"], check="window.frameReady === true"),
            # Brought by a swap: the fragment shows math.
            (name="swap", body=(h.div(; hx_get="/frag/math", hx_trigger="load"),), head=(), query="",
             blocks=["htmx", "math_script"], check="!!document.querySelector('#frag-math .katex')"),
        ]
        fragments = Dict("/frag/plain" => html(h.p("swapped"; id="frag-plain")),
                         "/frag/math" => html(h.div(render_markdown("More \$y^2\$."); id="frag-math")))

        driver(name, next, check) = h.script(Raw("""
        (function () {
          var errors = [];
          ['warn', 'error'].forEach(function (k) {
            var o = console[k];
            console[k] = function () { errors.push(k + ': ' + Array.prototype.join.call(arguments, ' ')); return o.apply(console, arguments); };
          });
          window.addEventListener('error', function (e) {
            errors.push('error: ' + (e.message || (e.target && (e.target.src || e.target.href))));
          }, true);
          window.addEventListener('load', function () {
            htmxoReady(function () {
              var t0 = Date.now();
              (function poll() {
                var ok = false;
                try { ok = !!($(check)); } catch (e) { errors.push('check: ' + e.message); }
                if (!ok && Date.now() - t0 < 10000) return setTimeout(poll, 50);
                var loaded = Array.prototype.map.call(document.querySelectorAll('head > script[data-htmxo-block]'),
                  function (s) { return s.dataset.htmxoBlock; }).join(' ');
                fetch('/report?page=$(name)&ok=' + (ok ? 1 : 0) + '&loaded=' + encodeURIComponent(loaded) +
                      '&errors=' + encodeURIComponent(errors.join(' | ')))
                  .then(function () { $(isnothing(next) ? "" : "location.href = '$(next)';") });
              })();
            });
          });
        })();
        """))
        served = Dict{String,String}()
        entries = Dict{String,Dict{String,String}}()
        for (i, p) in enumerate(pages)
            next = i < length(pages) ? "/page/" * pages[i + 1].name * pages[i + 1].query : nothing
            page = html(htmx(p.body..., driver(p.name, next, p.check); kw..., extra_head=p.head))
            served["/page/" * p.name] = page
            merge!(entries, script_entries(page))
        end
        always = sort([name for (name, attrs) in entries if !isempty(name) &&
            !haskey(attrs, "data-htmxo-uses") && !haskey(attrs, "data-htmxo-with")])
        @test always == ["comparison", "copy", "toast_script"]
        with_htmx = [name for (name, attrs) in entries if get(attrs, "data-htmxo-with", "") == "htmx"]
        expected(blocks) = sort(unique([always; (b == "htmx" ? with_htmx : [b] for b in blocks)...]))

        vendorfiles()
        reports = Channel{Dict{String,String}}(length(pages))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            path = uri.path
            haskey(served, path) && return HTTP.Response(200, ["Content-Type" => "text/html"], served[path])
            haskey(fragments, path) && return HTTP.Response(200, ["Content-Type" => "text/html"], fragments[path])
            path == "/favicon.ico" && return HTTP.Response(204)
            path == "/app/widget.js" && return HTTP.Response(200, ["Content-Type" => "text/javascript"], "window.widgetRan = true;")
            path == "/app/absent.js" && return HTTP.Response(200, ["Content-Type" => "text/javascript"], "window.absentRan = true;")
            if path == "/slow.js"
                sleep(1)
                return HTTP.Response(200, ["Content-Type" => "text/javascript"], "window.slowRan = true;")
            end
            if path == "/report"
                put!(reports, HTTP.queryparams(uri))
                return HTTP.Response(204)
            end
            startswith(path, "/vendor/") && return dispatch(:GET, req.target; headers=collect(req.headers))
            HTTP.Response(404)
        end
        try
            mktempdir() do profile
                first_page = "http://127.0.0.1:$port/page/" * pages[1].name * pages[1].query
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile $first_page`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> Base.n_avail(reports) == length(pages) || process_exited(process),
                                    240; pollint=0.1) === :ok
                    got = Dict(r["page"] => r for r in (take!(reports) for _ in 1:Base.n_avail(reports)))
                    for p in pages
                        r = get(got, p.name, nothing)
                        @test !isnothing(r)
                        isnothing(r) && continue
                        @test (p.name, r["ok"]) == (p.name, "1")
                        @test (p.name, sort(split(r["loaded"]))) == (p.name, expected(p.blocks))
                        @test (p.name, r["errors"]) == (p.name, "")
                    end
                finally
                    process_exited(process) || kill(process)
                    wait(process)
                end
            end
        finally
            close(server)
        end
    end
end
