using TestItemRunner

# `htmx(...; runtime=:linked)`: the shell links its own CSS/JS runtime from the
# vendor mount instead of inlining it, so a browser caches it across page loads.

@testitem "htmx() runtime=:linked links each runtime block from the vendor mount" setup=[HTMXOTestImports] tags=[:unit] begin
    using Treebars  # the poll assets join the runtime while the extension is loaded
    import HTMXObjects: _runtime_text, _runtime_blocks
    kw = (; assets=:vendor, pico_version=HTMXObjects._PICO_VERSION)
    inline = repr("text/html", htmx(h.p("x"); kw...))
    linked = repr("text/html", htmx(h.p("x"); kw..., runtime=:linked))

    # Inline stays the default.
    @test repr("text/html", htmx(h.p("x"); kw..., runtime=:inline)) == inline

    # Nothing of the runtime is left in the page.
    @test !contains(linked, "<style")
    @test all(isempty(m.captures[1]) for m in eachmatch(r"<script\b[^>]*>(.*?)</script>"s, linked))
    @test ncodeunits(linked) < ncodeunits(inline) ÷ 20

    # Every inline block is linked, in the same order, from a URL carrying
    # its content version — and the file holds exactly the inline text.
    names = Symbol.(m.captures[1] for m in eachmatch(r"data-htmxo-runtime=\"([a-z_]+)\"", linked))
    @test :treebars_script in names && :live_region in names && :pico_bridge in names
    inline_blocks = [m.captures[1] for m in eachmatch(r"<(?:style|script)>(.*?)</(?:style|script)>"s, inline)]
    @test inline_blocks == [_runtime_text(name) for name in names]
    for name in names
        ext = first(getfield(_runtime_blocks(), name))
        @test contains(linked, "/vendor/htmxo/$name.$ext?v=$(HTMXObjects._runtime_version(_runtime_text(name)))")
    end
    @test HTMXObjects._runtime_version("a") != HTMXObjects._runtime_version("b")

    # The vendored libraries gain their pins, so the whole head is cacheable.
    @test contains(linked, "src=\"/vendor/htmx.min.js?v=$(HTMXObjects._HTMX_VERSION)\"")
    @test contains(linked, "href=\"/vendor/pico.min.css?v=$(HTMXObjects._PICO_VERSION)\"")
    @test !contains(inline, "?v=")

    # Shell switches still decide which blocks a page carries.
    bare = repr("text/html", htmx(h.p("x"); assets=:vendor, runtime=:linked,
        feedback=false, compose=false, thread=false, treebars_assets=false, preload_version=nothing))
    @test !contains(bare, "request_feedback") && !contains(bare, "treebars") && !contains(bare, "preload")
    @test contains(bare, "data-htmxo-runtime=\"live_region\"")

    # The mount follows `assets`, so a proxied root page passes its prefix once.
    proxied = repr("text/html", htmx(h.p("x"); assets="/p/app/vendor/", runtime=:linked))
    @test contains(proxied, "src=\"/p/app/vendor/htmxo/live_region.js?v=")
    @test contains(proxied, "src=\"/p/app/vendor/htmx.min.js?v=")
    @test contains(repr("text/html", HTMXObjects.pico_page(h.p("x"); assets=:vendor,
        pico_version=HTMXObjects._PICO_VERSION, runtime=:linked)), "/vendor/htmxo/theme.css?v=")

    # Linking needs a same-origin mount; unknown modes fail loudly.
    @test_throws ErrorException htmx(h.p("x"); runtime=:linked)
    @test_throws ErrorException htmx(h.p("x"); assets=:vendor, runtime=:external)
end

@testitem "vendorfiles() serves the linked runtime, immutable at its version" setup=[HTMXOTestImports] tags=[:unit] begin
    using Treebars
    import HTMXObjects: _runtime_text
    vendorfiles()
    linked = repr("text/html", htmx(h.p("x"); assets=:vendor, runtime=:linked))
    urls = [m.captures[1] for m in eachmatch(r"(?:src|href)=\"(/vendor/htmxo/[^\"]+)\"", linked)]
    @test length(urls) >= 15
    for url in urls
        name = Symbol(match(r"/htmxo/([a-z_]+)\.", url).captures[1])
        r = dispatch(:GET, url)
        @test r.status == 200
        @test HTTP.header(r, "Content-Type") == (contains(url, ".css?") ?
            "text/css; charset=utf-8" : "text/javascript; charset=utf-8")
        @test String(r.body) == _runtime_text(name)
        @test HTTP.header(r, "Cache-Control") == "public, max-age=31536000, immutable"
        etag = HTTP.header(r, "ETag")
        @test etag == "\"" * split(url, "?v=")[2] * "\""
        # Any other version, or none, revalidates against the ETag.
        path = first(split(url, '?'))
        @test HTTP.header(dispatch(:GET, path), "Cache-Control") == "no-cache"
        @test HTTP.header(dispatch(:GET, path * "?v=stale"), "Cache-Control") == "no-cache"
        not_modified = dispatch(:GET, path; headers=["If-None-Match" => etag])
        @test not_modified.status == 304
        @test isempty(not_modified.body)
    end

    # The vendored libraries answer the same way at their pins.
    pinned = dispatch(:GET, "/vendor/htmx.min.js?v=$(HTMXObjects._HTMX_VERSION)")
    @test pinned.status == 200
    @test HTTP.header(pinned, "Cache-Control") == "public, max-age=31536000, immutable"
    @test HTTP.header(pinned, "ETag") == "\"$(HTMXObjects._HTMX_VERSION)\""
    @test HTTP.header(dispatch(:GET, "/vendor/htmx.min.js"), "Cache-Control") == "no-cache"
    @test dispatch(:GET, "/vendor/htmx.min.js";
        headers=["If-None-Match" => "W/\"other\", \"$(HTMXObjects._HTMX_VERSION)\""]).status == 304

    # A caller's own Cache-Control wins.
    vendorfiles("own-cache"; headers=["Cache-Control" => "max-age=5"])
    @test HTTP.header(dispatch(:GET, "/own-cache/htmxo/theme.css?v=x"), "Cache-Control") == "max-age=5"
    @test HTTP.header(dispatch(:GET, "/own-cache/sse.min.js"), "Cache-Control") == "max-age=5"
end

@testitem "static export puts a linked runtime back inline" setup=[HTMXOTestImports] tags=[:unit] begin
    using Treebars
    kw = (; assets=:vendor, pico_version=HTMXObjects._PICO_VERSION)
    inline = htmx(h.p("x"); kw...)
    linked = htmx(h.p("x"); kw..., runtime=:linked)
    for transform in (val -> static_transform(val), val -> static_transform(val, StaticExport()))
        exported = repr("text/html", transform(linked))
        @test !contains(exported, "data-htmxo-runtime") && !contains(exported, "/htmxo/")
        # Exactly the inline export, apart from the pinned library URLs.
        @test replace(exported, r"\?v=[0-9.]+\"" => "\"") == repr("text/html", transform(inline))
    end
end

@testitem "StaticExport(; runtime=:linked) keeps the links a copied runtime answers" setup=[HTMXOTestImports] tags=[:unit] begin
    using Treebars
    import HTMXObjects: _runtime_text
    # A many-page bundle: pages one level down address the copies relatively.
    page = htmx(h.p("x"); assets="../assets/vendor", runtime=:linked,
        pico_version=HTMXObjects._PICO_VERSION, extra_head=(htmxo_gallery_styles(),))
    live = repr("text/html", page)
    exported = repr("text/html", static_transform(page, StaticExport(; controls=:remove, runtime=:linked)))

    # Nothing goes back inline: the exported page is the linked page, without
    # the scripts that drive a live server's pollers (an export holds none).
    server_blocks = r"<script src=\"[^\"]*/htmxo/(?:live_refresh|auto_terminal|mutation_poll|operation_stream|sent_ahead)\.js\?v=[^\"]*\" data-htmxo-runtime=\"[a-z_]+\"></script>"
    @test length(collect(eachmatch(server_blocks, live))) == 5
    @test exported == replace(live, server_blocks => "")
    @test contains(exported, "/htmxo/treebars_script.js?v=") && contains(exported, "/htmxo/treebars_styles.css?v=")
    @test !contains(exported, "<style")
    @test all(isempty(m.captures[1]) for m in eachmatch(r"<script\b[^>]*>(.*?)</script>"s, exported))
    @test contains(exported, "src=\"../assets/vendor/htmxo/table_runtime.js?v=")
    @test contains(exported, "href=\"../assets/vendor/htmxo/gallery_styles.css?v=")

    # Every head link resolves to a file copy_vendorfiles writes, holding the
    # linked text.
    mktempdir() do bundle
        written = Set(normpath.(copy_vendorfiles(joinpath(bundle, "assets", "vendor"))))
        urls = [m.captures[1] for m in eachmatch(r"(?:src|href)=\"([^\"]+)\"", exported)]
        @test length(urls) >= 20
        for url in urls
            file = normpath(joinpath(bundle, "person", first(split(url, '?'))))
            @test file in written
        end
        for m in eachmatch(r"data-htmxo-runtime=\"([a-z_]+)\"", exported)
            name = Symbol(m.captures[1])
            ext = first(getfield(HTMXObjects._runtime_blocks(), name))
            @test read(joinpath(bundle, "assets", "vendor", "htmxo", "$name.$ext"), String) == _runtime_text(name)
        end
        # The libraries alone, on request.
        libraries = copy_vendorfiles(joinpath(bundle, "libs"); packages=(:htmx,), runtime=false)
        @test libraries == [joinpath(bundle, "libs", "htmx.min.js")]
        @test !isdir(joinpath(bundle, "libs", "htmxo"))
    end

    # The links' addresses take url_map and record_base like any src/href.
    to_root(url) = contains(url, "/htmxo/") ? replace(url, "../assets/" => "assets/") : nothing
    mapped = repr("text/html", static_transform(page, StaticExport(; runtime=:linked, url_map=to_root)))
    @test contains(mapped, "src=\"assets/vendor/htmxo/live_region.js?v=")
    @test contains(mapped, "src=\"../assets/vendor/htmx.min.js?v=")
    rooted = htmx(h.p("x"); assets=:vendor, runtime=:linked)
    based = repr("text/html", static_transform(rooted, StaticExport(; runtime=:linked, record_base="/site")))
    @test contains(based, "src=\"/site/vendor/htmxo/live_region.js?v=")

    # Through dispatch, the request-scoped form.
    @htmx struct LinkedExportApp
        __page__(content) = htmx(content; assets="../assets/vendor", runtime=:linked)
        @get linked_export_page() = h.p("exported")
    end
    route!(LinkedExportApp())
    kept = String(dispatch(:GET, "/linked_export_page"; static=StaticExport(; runtime=:linked)).body)
    @test contains(kept, "src=\"../assets/vendor/htmxo/live_region.js?v=") && contains(kept, "exported")
    standalone = String(dispatch(:GET, "/linked_export_page"; static=StaticExport()).body)
    @test !contains(standalone, "/htmxo/") && contains(standalone, _runtime_text(:live_region))

    @test_throws ArgumentError StaticExport(; runtime=:external)
    @test StaticExport().runtime === :inline
end

@testitem "a linked shell links the page helpers an app puts into extra_head" setup=[HTMXOTestImports] tags=[:unit] begin
    using Treebars
    import HTMXObjects: _runtime_text, _runtime_version
    # Without the shell's table runtime, the table helpers are the app's own.
    # (A copy of what the shell carries is left out: test/table_controls.jl.)
    helpers = (sortable_table_js(), sortable_table_styles(), caption_style(), download_table_js(),
        htmxo_gallery_styles())
    names = (:sortable_table, :sortable_table_styles, :caption_style, :download_table, :gallery_styles)
    own = h.style(Raw(".mine{color:red}"))
    kw = (; assets=:vendor, pico_version=HTMXObjects._PICO_VERSION, tables=false)

    # Inline: every helper stays exactly as given.
    inline = repr("text/html", htmx(h.p("x"); kw..., extra_head=(helpers..., own)))
    @test all(name -> contains(inline, _runtime_text(name)), names)
    @test !contains(inline, "data-htmxo-runtime")

    # Linked: each helper becomes its versioned link, in place and in order,
    # after the shell's own blocks; other elements stay as given.
    linked = repr("text/html", htmx(h.p("x"); kw..., runtime=:linked,
        extra_head=(h.title("T"), helpers..., own)))
    linked_names = Symbol.(m.captures[1] for m in eachmatch(r"data-htmxo-runtime=\"([a-z_]+)\"", linked))
    @test linked_names[end-length(names)+1:end] == collect(names)
    for name in names
        ext = first(getfield(HTMXObjects._runtime_blocks(), name))
        @test contains(linked, "/vendor/htmxo/$name.$ext?v=$(_runtime_version(_runtime_text(name)))")
        @test !contains(linked, _runtime_text(name))
    end
    @test contains(linked, "<title>T</title>") && contains(linked, ".mine{color:red}")
    @test findfirst("<title>", linked).start < findfirst("htmxo/sortable_table.js", linked).start <
        findfirst(".mine{color:red}", linked).start

    # A changed or attributed block is not the helper, so it stays inline.
    tweaked = h.script(Raw(_runtime_text(:sortable_table) * "\n// app tweak"))
    attributed = h.style(Raw(_runtime_text(:caption_style)); media="print")
    kept = repr("text/html", htmx(h.p("x"); kw..., runtime=:linked, extra_head=(tweaked, attributed)))
    @test contains(kept, "// app tweak") && contains(kept, "media=\"print\"")
    @test !contains(kept, "htmxo/sortable_table.js") && !contains(kept, "htmxo/caption_style.css")

    # vendorfiles serves them, and a default export puts them back inline.
    vendorfiles()
    for name in names
        ext = first(getfield(HTMXObjects._runtime_blocks(), name))
        r = dispatch(:GET, "/vendor/htmxo/$name.$ext")
        @test r.status == 200 && String(r.body) == _runtime_text(name)
    end
    exported = repr("text/html", static_transform(htmx(h.p("x"); kw..., runtime=:linked, extra_head=helpers)))
    @test all(name -> contains(exported, _runtime_text(name)), names)
    @test !contains(exported, "data-htmxo-runtime")
end

@testitem "a linked shell links pdf_panel_assets() and card_deck_assets() from extra_head" setup=[HTMXOTestImports] tags=[:unit] begin
    # A page that mounts one panel on every page (`pdf_overlay`, htmxo-use §8w)
    # carries the component's assets once in the head; linked, the browser
    # keeps them instead of every navigation re-sending ~79 KB
    # (snag pdf-panel-assets-69b95c16).
    using Treebars
    import HTMXObjects: _runtime_text, _runtime_version
    names = (:pdf_panel_styles, :pdf_panel_script, :card_deck_styles, :card_deck_script)
    assets = (pdf_panel_assets()..., card_deck_assets()...)
    page(; kw...) = htmx(pdf_overlay(pdf_panel(Any[]; id="page-pdf", assets=false)),
        card_deck([("a", h.p("A")), ("b", h.p("B"))]; id="deck", assets=false);
        assets=:vendor, pico_version=HTMXObjects._PICO_VERSION, kw...)

    # Inline (the default): the head carries them as given.
    inline = repr("text/html", page(extra_head=assets))
    @test all(name -> contains(inline, _runtime_text(name)), names)

    # Linked: each becomes its versioned file, in place and in order, and the
    # page grows by four tags, not by the assets.
    linked = repr("text/html", page(runtime=:linked, extra_head=assets))
    without = repr("text/html", page(runtime=:linked))
    linked_names = Symbol.(m.captures[1] for m in eachmatch(r"data-htmxo-runtime=\"([a-z_]+)\"", linked))
    @test linked_names[end-length(names)+1:end] == collect(names)
    for name in names
        ext = first(getfield(HTMXObjects._runtime_blocks(), name))
        @test contains(linked, "/vendor/htmxo/$name.$ext?v=$(_runtime_version(_runtime_text(name)))")
        @test !contains(linked, _runtime_text(name))
    end
    @test sum(ncodeunits ∘ _runtime_text, names) > 90_000                # positive control: what moved out
    @test ncodeunits(linked) - ncodeunits(without) < 1_000

    # vendorfiles serves each one, cacheable for good at its version.
    vendorfiles()
    urls = [m.captures[1] for m in eachmatch(r"(?:src|href)=\"(/vendor/htmxo/(?:pdf_panel|card_deck)_[a-z]+\.(?:css|js)\?v=[^\"]+)\"", linked)]
    @test length(urls) == length(names)
    for url in urls
        name = Symbol(match(r"/htmxo/([a-z_]+)\.", url).captures[1])
        r = dispatch(:GET, url)
        @test r.status == 200 && String(r.body) == _runtime_text(name)
        @test HTTP.header(r, "Cache-Control") == "public, max-age=31536000, immutable"
    end

    # A default export puts them back inline; a linked bundle carries the files.
    exported = repr("text/html", static_transform(page(runtime=:linked, extra_head=assets)))
    @test all(name -> contains(exported, _runtime_text(name)), names)
    @test !contains(exported, "data-htmxo-runtime")
    mktempdir() do dir
        copy_vendorfiles(dir)
        for name in names
            ext = first(getfield(HTMXObjects._runtime_blocks(), name))
            @test read(joinpath(dir, "htmxo", "$name.$ext"), String) == _runtime_text(name)
        end
    end
end

@testitem "copy_vendorfiles(...; pages) writes only the files the pages name" setup=[HTMXOTestImports] tags=[:unit] begin
    # Every Pico build and every runtime block made Portfolio's one-page site
    # carry 1.8 MB its page never loads (snag static-export-ve-d88dbadd).
    import HTMXObjects: _runtime_text, _vendor_files, _available_runtime_names, _PICO_COLORS
    files_below(dir, written) = Set(replace(relpath(f, dir), '\\' => '/') for f in written)
    # A linked page one folder down, with a Pico colour and a page helper.
    page = repr("text/html", static_transform(
        htmx(h.p("x"); assets="../assets/vendor", runtime=:linked, pico_version=HTMXObjects._PICO_VERSION,
             pico_color=:jade, extra_head=(htmxo_gallery_styles(),)),
        StaticExport(; runtime=:linked)))
    named = Set(m.captures[1] for m in eachmatch(r"(?:src|href)=\"\.\./assets/vendor/([^\"?]+)", page))
    # Positive controls: the page names these, and libraries `packages` leaves
    # out below (the htmx extensions, the KaTeX template).
    @test "pico.jade.min.css" in named && "htmxo/gallery_styles.css" in named && "htmx.min.js" in named
    @test "sse.min.js" in named && "katex/katex.min.css" in named && !("pico.min.css" in named)
    @test length(named) > 20

    mktempdir() do bundle
        vendor = joinpath(bundle, "assets", "vendor")
        written = copy_vendorfiles(vendor; packages=(:htmx, :pico), pages=page)
        # Exactly what the page links of htmx, Pico and the runtime; what it
        # names outside `packages` stays unwritten.
        @test files_below(vendor, written) ==
            Set(filter(p -> p in ("htmx.min.js", "pico.jade.min.css") || startswith(p, "htmxo/"), named))
        @test !isfile(joinpath(vendor, "sse.min.js"))
        @test !isfile(joinpath(vendor, "pico.min.css")) && !isdir(joinpath(vendor, "katex"))
        @test !isfile(joinpath(vendor, "htmxo", "pdf_panel_script.js"))
        @test read(joinpath(vendor, "htmxo", "gallery_styles.css"), String) == _runtime_text(:gallery_styles)
        @test first(written) == joinpath(vendor, "htmx.min.js")  # libraries first, as without pages

        # Without pages: everything, as before.
        full = copy_vendorfiles(joinpath(bundle, "all"); packages=(:htmx, :pico))
        @test length(full) == 1 + length(_PICO_COLORS) + length(_available_runtime_names())
        @test length(full) > length(written) + length(_PICO_COLORS)

        # Bytes (left as they were), a collection, a generator: the union of the pages.
        body = Vector{UInt8}(page)
        @test files_below(joinpath(bundle, "b"), copy_vendorfiles(joinpath(bundle, "b");
            packages=(:htmx, :pico), pages=body)) == files_below(vendor, written)
        @test length(body) == ncodeunits(page)
        other = """<link rel="stylesheet" href="/vendor/pico.min.css?v=2.1.1">"""
        for pages in ([page, other], (p for p in (page, other)))
            dir = mktempdir()
            got = files_below(dir, copy_vendorfiles(dir; packages=(:htmx, :pico), pages))
            @test got == files_below(vendor, written) ∪ Set(["pico.min.css"])
        end
    end

    mktempdir() do dir
        # A named stylesheet brings the files it loads (KaTeX's fonts), and the
        # PrismJS autoloader every grammar it can fetch.
        written = files_below(dir, copy_vendorfiles(dir; packages=(:katex, :prism), runtime=false, pages=page))
        @test written == Set(first.(_vendor_files(:katex))) ∪ Set(first.(_vendor_files(:prism)))
        @test count(startswith("katex/fonts/"), written) > 10
        core = """<template><script src="v/prism/components/prism-core.min.js"></script></template>"""
        @test files_below(dir, copy_vendorfiles(dir; packages=(:prism,), runtime=false, pages=core)) ==
            Set(["prism/components/prism-core.min.js"])
    end

    # Every page names PDF.js, and only a page or fragment with a `pdf_panel`
    # brings it, whole (snag vendor-pdfjs-for-bd3f7bb3).
    @test contains(page, "data-htmxo-pdfjs-module=\"../assets/vendor/pdfjs/build/pdf.min.js")
    panel = repr("text/html", pdf_panel("/plan.pdf"; id="plan", assets=false))
    for (pages, files) in ((page, []), ((p for p in (page, panel)), _vendor_files(:pdfjs)),
                           (replace(page, "<p>x</p>" => panel), _vendor_files(:pdfjs)))
        mktempdir() do dir
            written = files_below(dir, copy_vendorfiles(dir; packages=(:pdfjs,), runtime=false, pages))
            @test written == Set(first.(files))
        end
    end

    # Not a reference: another site's address, an `#id`, the text of a script,
    # a style or a comment.
    elsewhere = """<script src="https://cdn.example/npm/htmx.min.js"></script>
        <link rel="stylesheet" href="//cdn.example/pico.min.css"><a href="#htmx.min.js">top</a>
        <script>var s = "assets/vendor/pico.min.css";</script><style>/* href="pico.min.css" */</style>
        <!-- <script src="htmx.min.js"></script> --><p>no vendor file</p>"""
    mktempdir() do dir
        @test isempty(copy_vendorfiles(dir; packages=(:htmx, :pico), pages=elsewhere))
        @test !isdir(joinpath(dir, "htmxo"))
        # A file name in place of the page's HTML would name nothing and leave
        # every file out, so it is refused (and so is anything but text).
        @test_throws ArgumentError copy_vendorfiles(dir; pages="site/index.html")
        @test_throws ArgumentError copy_vendorfiles(dir; pages=[1])
    end
end

@testitem "a linked runtime runs and stays cached across page loads in a browser" setup=[HTMXOTestImports] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Treebars, Sockets
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        # Each load reports what the linked runtime set up, then the first one
        # navigates to a second page that links the same files.
        driver = h.script(Raw(raw"""
        var htmxoErrors = [];
        window.addEventListener('error', function(e) { htmxoErrors.push(e.message || 'resource'); }, true);
        window.addEventListener('load', function() {
          var n = new URLSearchParams(location.search).get('n') || '1';
          var checks = [
            typeof htmx === 'object',
            typeof window.htmxoStreamProbe === 'object',
            typeof htmxoMdToggle === 'function',
            typeof htmxoTreeToggle === 'function',
            typeof window.htmxoThread === 'object',
            window.__htmxoMutationPolls === true,
            getComputedStyle(document.documentElement).getPropertyValue('--htmxo-accent').trim() !== '',
            // The components' linked assets (extra_head). The deck's script set
            // it up as it parsed, and its stylesheet hides the carousel's other
            // card (the server already marks the first card current, so that
            // mark proves nothing). The panel's script opens it, and its
            // stylesheet floats it.
            document.getElementById('linked-deck').htmxoDeckObserved === true &&
              getComputedStyle(document.getElementById('b')).display === 'none',
            typeof window.htmxoPdf === 'object' && (window.htmxoPdf.toggle('linked-pdf', true),
              !document.getElementById('linked-pdf').hidden &&
              getComputedStyle(document.getElementById('linked-pdf')).position === 'fixed'),
          ].map(function(ok) { return ok ? '1' : '0'; }).join('');
          fetch('/report?n=' + n + '&checks=' + checks + '&errors=' + encodeURIComponent(htmxoErrors.join('|')))
            .then(function() { if (n === '1') location.href = '/?n=2'; });
        });
        """))
        page = repr("text/html", htmx(h.main(h.p("linked"),
                card_deck([("a", h.p("A")), ("b", h.p("B"))]; id="linked-deck", view=:carousel, assets=false)),
            pdf_overlay(pdf_panel(Any[]; id="linked-pdf", assets=false)), driver; assets=:vendor,
            runtime=:linked, pico_version=HTMXObjects._PICO_VERSION,
            extra_head=(pdf_panel_assets()..., card_deck_assets()...)))
        # The components' code reaches the browser only through the links.
        @test !any(name -> contains(page, HTMXObjects._runtime_text(name)),
                   (:pdf_panel_styles, :pdf_panel_script, :card_deck_styles, :card_deck_script))
        @test count(r"data-htmxo-runtime=\"(?:pdf_panel|card_deck)_", page) == 4
        vendorfiles()
        runtime_requests = Threads.Atomic{Int}(0)
        vendor_requests = Threads.Atomic{Int}(0)
        reports = Channel{Tuple{String,Int,Int}}(2)
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            path = uri.path
            path == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], page)
            path == "/favicon.ico" && return HTTP.Response(204)
            if path == "/report"
                q = HTTP.queryparams(uri)
                put!(reports, (q["n"] * ":" * q["checks"] * ":" * q["errors"],
                               runtime_requests[], vendor_requests[]))
                return HTTP.Response(204)
            end
            if startswith(path, "/vendor/")
                if startswith(path, "/vendor/htmxo/")
                    Threads.atomic_add!(runtime_requests, 1)
                else
                    Threads.atomic_add!(vendor_requests, 1)
                end
                return dispatch(:GET, req.target; headers=collect(req.headers))
            end
            HTTP.Response(404)
        end
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> Base.n_avail(reports) == 2 || process_exited(process), 90; pollint=0.05) === :ok
                    first_load = take!(reports)
                    @test first_load[1] == "1:111111111:"
                    linked_files = count("data-htmxo-runtime", page)
                    @test first_load[2] == linked_files
                    second_load = take!(reports)
                    @test second_load[1] == "2:111111111:"
                    # Nothing linked is fetched again: neither the runtime nor
                    # the pinned libraries.
                    @test second_load[2] == first_load[2]
                    @test second_load[3] == first_load[3]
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
