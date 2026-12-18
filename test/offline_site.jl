using TestItemRunner

# `offline_site` and `export_site(...; offline)`: a static bundle a browser can
# install as an app and use without a network (snag export-site-offl-df14ae46).

@testmodule OfflineFixture begin
    using HTMXObjects, JSON
    import HTMXObjects: h, Raw
    export hand_bundle, precache_entries, immutable_urls, ICON

    const ICON = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1 1\"><rect width=\"1\" height=\"1\"/></svg>"

    # A bundle a build script writes by hand: a page in the root, the same page
    # in a folder, a fragment, a data file, a hidden file, an icon, and the
    # vendored libraries the page names. `math` puts math on the page, `code`
    # names the languages of its code blocks.
    function hand_bundle(; math=true, code=("cpp",), fragment_code=("js",), mark="v1")
        dir = mktempdir()
        body = h.main(h.h1("Bericht"), h.p(; id="mark")(mark),
            (math ? (h.span(; class="htmxo-math")("x^2"),) : ())...,
            (h.pre(h.code(; class="language-$l")("x = 1")) for l in code)...,
            h.div(; id="part", hx_get="hx/part.html", hx_trigger="load"),
            offline_status(), install_button())
        page = repr("text/html", htmx(body; assets="vendor", runtime=:linked, title="Bericht"))
        write(joinpath(dir, "index.html"), page)
        mkpath(joinpath(dir, "sub"))
        write(joinpath(dir, "sub", "deep.html"), replace(page, "=\"vendor/" => "=\"../vendor/", "hx/part" => "../hx/part"))
        mkpath(joinpath(dir, "hx"))
        write(joinpath(dir, "hx", "part.html"),
              "<p id=\"loaded\">part $mark</p>" * join("<code class=\"language-$l\">1</code>" for l in fragment_code))
        write(joinpath(dir, "data.json"), "{\"v\":1}")
        write(joinpath(dir, ".nojekyll"), "")
        write(joinpath(dir, "icon.svg"), ICON)
        copy_vendorfiles(joinpath(dir, "vendor"); pages=page)
        dir, page
    end

    # The worker's precache list, as `url => revision`.
    function precache_entries(dir)
        sw = read(joinpath(dir, "sw.js"), String)
        list = JSON.parse(match(r"^const PRECACHE = (.*);$"m, sw)[1])
        Dict(String(e["url"]) => String(e["revision"]) for e in list)
    end
    immutable_urls(dir) = String.(JSON.parse(match(r"^const IMMUTABLE = (.*);$"m, read(joinpath(dir, "sw.js"), String))[1]))
end

@testitem "offline_site makes a hand-built bundle installable and usable offline" setup=[HTMXOTestImports, OfflineFixture] tags=[:unit] begin
    using JSON, SHA
    dir, page = hand_bundle()
    r = offline_site(dir; name="Bericht", short_name="B", description="Ein Bericht", icon="icon.svg",
                     theme_color="#123456", background_color="#ffffff")
    modules = ("core", "routing", "strategies", "precaching")
    @test r.files == ["manifest.webmanifest"; ["workbox/workbox-$m.prod.js" for m in modules]; "sw.js"]
    @test r.pages == ["index.html", "sub/deep.html"]

    # The manifest: the app at the bundle's root, its icon.
    m = JSON.parse(read(joinpath(dir, "manifest.webmanifest"), String))
    @test m["name"] == "Bericht" && m["short_name"] == "B" && m["description"] == "Ein Bericht"
    @test m["start_url"] == "./" && m["scope"] == "./" && m["id"] == "./" && m["display"] == "standalone"
    @test m["theme_color"] == "#123456" && m["background_color"] == "#ffffff"
    @test only(m["icons"])["src"] == "icon.svg" && only(m["icons"])["sizes"] == "any" &&
          only(m["icons"])["type"] == "image/svg+xml"

    # The worker loads the pinned Workbox from the bundle, in load order.
    sw = read(joinpath(dir, "sw.js"), String)
    @test startswith(sw, HTMXObjects._OFFLINE_WORKER_MARK)
    @test occursin("importScripts(" * join(("'workbox/workbox-$m.prod.js'" for m in modules), ", ") * ");", sw)
    for m in modules
        @test read(joinpath(dir, "workbox", "workbox-$m.prod.js")) == read(HTMXObjects._workbox_file(Symbol(m)))
    end
    @test occursin("networkTimeoutSeconds: 3", sw)
    # It tells the page when its copy answered (offline_status).
    @test occursin("handlerWillRespond", sw) && occursin("postMessage({ htmxoOffline: 'cached' })", sw)

    # Every file is cached, each with the SHA-256 prefix of its bytes; the
    # worker, its library and hidden files are not.
    entries = precache_entries(dir)
    for f in ("index.html", "sub/deep.html", "hx/part.html", "data.json", "icon.svg", "manifest.webmanifest")
        @test haskey(entries, f)
    end
    @test entries["data.json"] == bytes2hex(sha256(read(joinpath(dir, "data.json"))))[1:16]
    @test !any(u -> u == "sw.js" || startswith(u, "workbox/") || startswith(u, ".") || contains(u, "/."), keys(entries))
    # A file the pages link with a version query is cached under that address,
    # and answered from the cache.
    htmx_url = "vendor/htmx.min.js?v=$(HTMXObjects._HTMX_VERSION)"
    @test haskey(entries, htmx_url) && !haskey(entries, "vendor/htmx.min.js")
    @test htmx_url in immutable_urls(dir)
    @test all(contains("?v="), immutable_urls(dir))
    @test sort(immutable_urls(dir)) == sort(filter(contains("?v="), collect(keys(entries))))
    # KaTeX with math, and only its woff2 fonts.
    @test haskey(entries, "vendor/katex/katex.min.js?v=$(HTMXObjects._KATEX_VERSION)")
    fonts = filter(u -> startswith(u, "vendor/katex/fonts/"), collect(keys(entries)))
    @test !isempty(fonts) && all(endswith(".woff2"), fonts)
    # PrismJS: the core, the autoloader and the grammars of the page's and the
    # fragment's languages, with those they build on (`cpp` on `c` on
    # `clike`; the alias `js` is `javascript`).
    @test haskey(entries, "vendor/prism/components/prism-core.min.js?v=$(HTMXObjects._PRISM_VERSION)")
    @test haskey(entries, "vendor/prism/plugins/autoloader/prism-autoloader.min.js?v=$(HTMXObjects._PRISM_VERSION)")
    grammar(u) = match(r"^vendor/prism/components/prism-([a-z-]+)\.min\.js$", u)
    grammars = sort!([grammar(u)[1] for u in keys(entries) if !isnothing(grammar(u))])
    @test grammars == ["c", "clike", "cpp", "javascript"]

    # Each page registers the worker and links the manifest from its folder;
    # a fragment does not.
    index = read(joinpath(dir, "index.html"), String)
    @test occursin("<link rel=\"manifest\" href=\"manifest.webmanifest\">", index)
    @test occursin("<meta name=\"theme-color\" content=\"#123456\">", index)
    @test occursin("new URL('sw.js', document.baseURI)", index)
    @test occursin("location.protocol === 'file:'", index)
    # It registers once the page has loaded and its scripts have run, so the
    # precache does not compete with the first visit.
    @test occursin("addEventListener('load', loaded)", index)
    @test occursin("window.htmxoReady ? htmxoReady(register) : register()", index)
    deep = read(joinpath(dir, "sub", "deep.html"), String)
    @test occursin("href=\"../manifest.webmanifest\"", deep) && occursin("new URL('../sw.js', document.baseURI)", deep)
    @test !occursin("htmxo-offline", read(joinpath(dir, "hx", "part.html"), String))
    @test occursin("</script><!-- /htmxo-offline --></head>", index)

    # Again: the same files, one registration per page.
    before = read(joinpath(dir, "sw.js"))
    r2 = offline_site(dir; name="Bericht", short_name="B", description="Ein Bericht", icon="icon.svg",
                      theme_color="#123456", background_color="#ffffff")
    @test read(joinpath(dir, "sw.js")) == before && r2.precache == r.precache
    @test count("<!-- htmxo-offline -->", read(joinpath(dir, "index.html"), String)) == 1
    # A changed file changes its revision, and only its own.
    write(joinpath(dir, "data.json"), "{\"v\":2}")
    offline_site(dir; name="Bericht", short_name="B", description="Ein Bericht", icon="icon.svg",
                 theme_color="#123456", background_color="#ffffff")
    changed = precache_entries(dir)
    @test [u for u in keys(changed) if changed[u] != entries[u]] == ["data.json"]
    @test read(joinpath(dir, "sw.js")) != before
end

@testitem "offline_site caches no on-demand library a page does not use" setup=[HTMXOTestImports, OfflineFixture] tags=[:unit] begin
    dir, _ = hand_bundle(; math=false, code=(), fragment_code=())
    r = offline_site(dir; name="Plain")
    # The bundle carries KaTeX and every PrismJS grammar; the worker caches none.
    @test isfile(joinpath(dir, "vendor", "katex", "katex.min.js"))
    @test length(readdir(joinpath(dir, "vendor", "prism", "components"))) > 200
    @test !any(u -> contains(u, "katex/") || contains(u, "prism/"), r.precache)
    @test any(startswith("vendor/htmx.min.js"), r.precache)
    # PDF.js likewise: cached once a page or fragment holds a `pdf_panel`.
    for panel in (false, true)
        site, _ = hand_bundle(; math=false, code=(), fragment_code=())
        copy_vendorfiles(joinpath(site, "vendor"); packages=(:pdfjs,), runtime=false)
        panel && write(joinpath(site, "hx", "plan.html"),
                       repr("text/html", pdf_panel("plan.pdf"; id="plan", assets=false)))
        cached = filter(contains("pdfjs/"), offline_site(site; name="Plan").precache)
        files = "vendor/" .* first.(HTMXObjects._vendor_files(:pdfjs))
        @test Set(first.(split.(cached, '?'))) == Set(panel ? files : [])
    end
    # Without an icon or colours, the manifest names none.
    m = read(joinpath(dir, "manifest.webmanifest"), String)
    @test !occursin("icons", m) && !occursin("theme_color", m)
    @test !occursin("theme-color", read(joinpath(dir, "index.html"), String))

    # The autoloader tables are read from the pinned PrismJS, not left out.
    autoloader = joinpath(dir, "vendor", "prism", HTMXObjects._PRISM_AUTOLOADER)
    tables = HTMXObjects._offline_prism_tables(read(autoloader, String))
    @test !isnothing(tables)
    @test tables.dependencies["cpp"] == ["c"] && tables.dependencies["apex"] == ["clike", "sql"]
    @test tables.aliases["js"] == ["javascript"] && tables.aliases["html"] == ["markup"]
    @test HTMXObjects._offline_prism_grammars(autoloader, Set(["html", "julia"])) == Set(["markup", "julia"])
    # Code in a language PrismJS has no table entry for keeps just its own grammar.
    @test HTMXObjects._offline_prism_grammars(autoloader, Set(["none"])) == Set(["none"])
end

@testitem "offline_site refuses a bundle that would not work offline, and reads its icons" setup=[HTMXOTestImports, OfflineFixture] tags=[:unit] begin
    import HTMXObjects: h
    using JSON
    page(; kw...) = repr("text/html", htmx(h.main("x"); kw...))
    function bundle(html)
        dir = mktempdir()
        write(joinpath(dir, "index.html"), html)
        dir
    end
    refused(f, needle) = try
        f()
        false
    catch e
        e isa ArgumentError && occursin(needle, e.msg)
    end
    # Libraries from another site do not load offline.
    cdn = bundle(page(; assets=:cdn))
    @test refused(() -> offline_site(cdn; name="X"), "from another site")
    @test !isfile(joinpath(cdn, "sw.js")) && !isfile(joinpath(cdn, "manifest.webmanifest"))
    # A worker or manifest of the bundle's own is not replaced.
    own = bundle(page(; assets="vendor"))
    write(joinpath(own, "sw.js"), "self.addEventListener('fetch', () => {});")
    @test refused(() -> offline_site(own; name="X"), "did not write")
    rm(joinpath(own, "sw.js"))
    write(joinpath(own, "manifest.webmanifest"), "{}")
    @test refused(() -> offline_site(own; name="X"), "did not write")
    linked = bundle(page(; assets="vendor", extra_head=(h.link(; rel="manifest", href="app.webmanifest"),)))
    @test refused(() -> offline_site(linked; name="X"), "manifest of its own")
    headless = bundle("<!DOCTYPE html><html><body>x</body></html>")
    @test refused(() -> offline_site(headless; name="X"), "no </head>")
    plain = bundle(page(; assets="vendor"))
    @test refused(() -> offline_site(plain; name=" "), "name")
    @test refused(() -> offline_site(plain; name="X", display="window"), "display")
    @test refused(() -> offline_site(joinpath(plain, "nowhere"); name="X"), "not a directory")
    @test refused(() -> offline_site(plain; name="X", icon="missing.svg"), "not a file of the bundle")
    write(joinpath(plain, "icon.gif"), "GIF89a")
    @test refused(() -> offline_site(plain; name="X", icon="icon.gif"), ".svg or .png")
    write(joinpath(plain, "fake.png"), "not a png")
    @test refused(() -> offline_site(plain; name="X", icon="fake.png"), "not a PNG")

    # A PNG's size comes from its header; an absolute path is copied in.
    png = vcat(UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13],
               codeunits("IHDR"), UInt8[0, 0, 0, 192, 0, 0, 1, 0], zeros(UInt8, 5))
    outside = joinpath(mktempdir(), "app.png")
    write(outside, png)
    r = offline_site(plain; name="X", icon=[outside])
    @test "app.png" in r.files && read(joinpath(plain, "app.png")) == png
    @test occursin("{\"src\":\"app.png\",\"sizes\":\"192x256\",\"type\":\"image/png\"}",
                   read(joinpath(plain, "manifest.webmanifest"), String))
    @test "app.png" in r.precache
    # `path => purpose`: an icon a launcher may crop to its own shape, beside
    # the one drawn as it is.
    offline_site(plain; name="X", icon=[outside, outside => :maskable, "app.png" => (:any, :monochrome)])
    icons = JSON.parse(read(joinpath(plain, "manifest.webmanifest"), String))["icons"]
    @test [get(i, "purpose", nothing) for i in icons] == [nothing, "maskable", "any monochrome"]
    @test all(i -> i["src"] == "app.png" && i["sizes"] == "192x256", icons)
    offline_site(plain; name="X", icon="app.png" => [:maskable])
    @test only(JSON.parse(read(joinpath(plain, "manifest.webmanifest"), String))["icons"])["purpose"] == "maskable"
    for purpose in (:round, "maskable", (), (:any, :any))
        @test refused(() -> offline_site(plain; name="X", icon="app.png" => purpose), "purpose of icon")
    end
end

@testitem "export_site(...; offline) writes an installable bundle" setup=[HTMXOTestImports, ExportSiteFixture, OfflineFixture] tags=[:unit] begin
    using Treebars
    route!(ExportSiteApp())
    vendorfiles()
    icon = joinpath(mktempdir(), "logo.svg")
    write(icon, ICON)
    dir = joinpath(mktempdir(), "site")
    r = export_site(dir; pages=["/"], offline=(; name="Export", icon, theme_color="#000000"))
    files = bundle_files(dir)
    @test r.files == length(files) - 1   # every file but .nojekyll
    @test r.bytes == sum(filesize(joinpath(dir, f)) for f in files if f != ".nojekyll")
    for f in ("sw.js", "manifest.webmanifest", "logo.svg", "workbox/workbox-precaching.prod.js")
        @test f in files
    end
    index = read(joinpath(dir, "index.html"), String)
    @test occursin("new URL('sw.js', document.baseURI)", index)
    @test !occursin("htmxo-offline", read(joinpath(dir, "hx/site_teil.html"), String))
    # Every reference still finds its file from a project path.
    @test isempty(subdirectory_misses(dir))
    entries = precache_entries(dir)
    @test haskey(entries, "index.html") && haskey(entries, "hx/site_zelle-vb_nr-1.html") &&
          haskey(entries, "site_raster.geojson") && haskey(entries, "logo.svg")
    # The app shows neither math nor code: KaTeX and PrismJS stay uncached.
    @test !any(u -> contains(u, "katex/") || contains(u, "prism/"), keys(entries))

    # An owned snapshot is replaced with the offline files in its inventory.
    owned = joinpath(mktempdir(), "owned")
    offline = (; name="Export", icon)
    export_site(owned; pages=["/"], owner="offline-test", offline)
    export_site(owned; pages=["/"], owner="offline-test", replace=true, offline)
    @test isfile(joinpath(owned, "sw.js"))
    @test_throws ArgumentError export_site(mktempdir(); pages=["/"], offline=(; short_name="x"))
end

@testitem "install_button is hidden until the browser offers installation, with help where it never does" setup=[HTMXOTestImports] tags=[:unit] begin
    using JSON
    s = repr("text/html", install_button("Installieren"; class="secondary"))
    @test occursin(r"<button [^>]*hidden", s) && occursin("data-htmxo-install=", s) && occursin("class=\"secondary\"", s)
    @test occursin(">Installieren</button>", s)
    @test occursin("beforeinstallprompt", s) && occursin("appinstalled", s)
    @test occursin("document.currentScript.parentNode", s)
    @test occursin(">Install as app</button>", repr("text/html", install_button()))
    # One help line per kind of browser, hidden until the script picks this
    # browser's; none where it offers a prompt.
    lines(s) = JSON.parse(HTMXObjects._site_attribute_text(match(r"data-htmxo-install-help=\"([^\"]*)\"", s)[1]))
    @test occursin(r"<small [^>]*hidden", s)
    @test lines(s) == Dict("ios" => "To install: tap Share, then “Add to Home Screen”.",
        "mac_safari" => "To install: choose File › Add to Dock.",
        "android" => "To install: open the browser's menu and choose “Install” or “Add to Home screen”.",
        "other" => "To install as an app, open this page in Chrome, Edge or Safari.")
    @test occursin("'BeforeInstallPromptEvent' in window", s) && occursin("(display-mode: ' + m + ')", s)
    # The script names the attribute too; the element has it with a value.
    @test !occursin("data-htmxo-install-help=", repr("text/html", install_button(; help=false)))
    # Its words: the page's language, or the caller's.
    de = HTMXObjects._with_page_meta(() -> repr("text/html", install_button()), (; HTMXObjects._NO_PAGE_META..., lang="de-AT"))
    @test occursin(">Als App installieren</button>", de) && lines(de)["ios"] == install_texts(:de).ios
    t = install_texts(; label="Get the app", other="")
    @test t.label == "Get the app" && t.other == "" && t.ios == install_texts().ios
    @test occursin(">Get the app</button>", repr("text/html", install_button(; texts=t)))
    @test lines(repr("text/html", install_button(; texts=t)))["other"] == ""
    @test_throws ArgumentError install_texts(:fr)
    @test_throws ArgumentError install_texts(; help="x")
    @test_throws ArgumentError install_texts(; ios="{browser}")
    @test_throws ArgumentError install_button(; texts=offline_texts())
end

@testitem "offline_status says nothing until the bundle is saved" setup=[HTMXOTestImports] tags=[:unit] begin
    using JSON
    s = repr("text/html", offline_status(; id="st", class="muted"))
    status = match(r"<span [^>]*role=\"status\"[^>]*>", s).match
    @test occursin("class=\"htmxo-offline-status muted\"", status) && occursin("id=\"st\"", status)
    # Empty until the script knows: nothing is claimed before.
    @test occursin(r"role=\"status\"[^>]*></span>", s)
    texts(s) = JSON.parse(HTMXObjects._site_attribute_text(match(r"data-htmxo-offline-status=\"([^\"]*)\"", s)[1]))
    @test texts(s) == Dict("saved" => "Saved for offline use", "offline" => "Offline: showing the saved copy")
    @test occursin("navigator.serviceWorker", s) && occursin(".ready.then(", s) && occursin("startMessages()", s)
    @test occursin("e.data.htmxoOffline === 'cached'", s) && occursin("navigator.onLine", s)
    @test occursin("location.protocol === 'file:'", s)
    de = HTMXObjects._with_page_meta(() -> repr("text/html", offline_status()), (; HTMXObjects._NO_PAGE_META..., lang="de"))
    @test texts(de)["saved"] == "Für die Offline-Nutzung gespeichert"
    @test texts(repr("text/html", offline_status(; texts=offline_texts(:de; saved="Offline verfügbar"))))["saved"] ==
          "Offline verfügbar"
    @test_throws ArgumentError offline_texts(:fr)
    @test_throws ArgumentError offline_texts(; online="x")
    @test_throws ArgumentError offline_status(; texts=install_texts())
end

@testitem "an offline_site bundle works installed and offline, in a real browser" setup=[HTMXOTestImports, HTMXOTestPorts, TabsetBrowser, OfflineFixture] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        dir, _ = hand_bundle(; code=("julia",), fragment_code=())
        r = offline_site(dir; name="Bericht", icon="icon.svg")

        # A static server of the bundle at a project path, as GitHub Pages
        # serves one; `delay` holds an answer back.
        TYPES = Dict(".html" => "text/html; charset=utf-8", ".js" => "text/javascript", ".css" => "text/css",
            ".json" => "application/json", ".webmanifest" => "application/manifest+json",
            ".svg" => "image/svg+xml", ".woff2" => "font/woff2")
        delay = Dict{String,Float64}()
        port = free_port()
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URIs.unescapeuri(HTTP.URI(req.target).path)
            startswith(path, "/repo/") || return HTTP.Response(404)
            rel = path[7:end]
            (isempty(rel) || endswith(rel, "/")) && (rel *= "index.html")
            file = joinpath(dir, rel)
            isfile(file) || return HTTP.Response(404)
            sleep(get(delay, rel, 0.0))
            HTTP.Response(200, ["Content-Type" => get(TYPES, splitext(file)[2], "application/octet-stream")], read(file))
        end
        base = "http://127.0.0.1:$port/repo/"
        stopped = false
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1200,900 --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    active = joinpath(profile, "DevToolsActivePort")
                    @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                    debug_port = strip(first(readlines(active)))
                    targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                    target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                    HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                        b = Browser(ws, Ref(0))
                        long(js) = timedwait(() -> evaluate(b, "String(Boolean($js))") == "true", 90; pollint=0.1) === :ok
                        status = "document.querySelector('[data-htmxo-offline-status]').textContent"
                        # While the worker still caches (the icon takes 5 s), the
                        # status claims nothing.
                        delay["icon.svg"] = 5.0
                        @test open_page(b, base; ready="window.htmx")
                        @test evaluate(b, "String(navigator.serviceWorker.controller === null && $status === '')") == "true"
                        delete!(delay, "icon.svg")
                        # Installed: the worker controls the page once every file is cached.
                        @test long("navigator.serviceWorker.controller")
                        @test long("$status === 'Saved for offline use'")
                        # Chrome offers a prompt: no help line.
                        @test evaluate(b, "String(document.querySelector('[data-htmxo-install-help]').hidden)") == "true"
                        cached = evaluate(b, """(async () => {
                            const k = (await caches.keys()).find(k => k.startsWith('workbox-precache-v2-'));
                            return String((await (await caches.open(k)).keys()).length); })()""")
                        @test cached == string(length(r.precache))
                        @test evaluate(b, "String(document.querySelector('[data-htmxo-install]').hidden)") == "true"

                        # Online, a page shows the current build.
                        write(joinpath(dir, "index.html"), replace(read(joinpath(dir, "index.html"), String),
                                                                   "<p id=\"mark\">v1</p>" => "<p id=\"mark\">v2</p>"))
                        @test open_page(b, base; ready="window.htmx")
                        @test long("document.getElementById('mark').textContent === 'v2'")
                        @test long("$status === 'Saved for offline use'")
                        # A slow answer: the cached copy answers after the timeout.
                        write(joinpath(dir, "data.json"), "{\"v\":2}")
                        delay["data.json"] = 12.0
                        answer = evaluate(b, """(async () => { const t = performance.now();
                            const j = await (await fetch('data.json')).json();
                            return j.v + ',' + Math.round(performance.now() - t); })()""")
                        v, ms = split(answer, ',')
                        @test v == "1"
                        @test 2500 <= parse(Int, ms) < 10000
                        # and the page says it shows the saved copy.
                        @test long("$status === 'Offline: showing the saved copy'")

                        # Offline: the page, its libraries, its fragment, its
                        # highlighted code and typeset math, all from the cache.
                        HTTP.forceclose(server)
                        stopped = true
                        @test open_page(b, base; ready="window.htmx")
                        @test long("document.getElementById('mark').textContent === 'v2'")
                        @test long("$status === 'Offline: showing the saved copy'")
                        @test long("document.getElementById('loaded') && document.getElementById('loaded').textContent === 'part v1'")
                        @test long("document.querySelector('code.language-julia .token')")
                        @test long("document.querySelector('.htmxo-math[data-htmxo-math-done]')")
                        @test open_page(b, base * "sub/deep.html"; ready="window.htmx")
                        @test long("document.getElementById('mark').textContent === 'v1'")

                        # Where no prompt ever comes, one line says how to
                        # install: an iPhone in desktop view names itself a
                        # Mac with touch, a Mac without touch is Safari's File
                        # menu, and a desktop Firefox cannot install. (A script
                        # for each new document runs only with the Page domain on.)
                        TabsetBrowser.call(b, "Page.enable")
                        TabsetBrowser.call(b, "Page.addScriptToEvaluateOnNewDocument",
                            "{\"source\":\"delete window.BeforeInstallPromptEvent;\"}")
                        safari = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"
                        firefox = "Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0"
                        help = "document.querySelector('[data-htmxo-install-help]')"
                        for (ua, touch, line) in ((safari, true, install_texts().ios), (safari, false, install_texts().mac_safari),
                                                  (firefox, false, install_texts().other))
                            TabsetBrowser.call(b, "Emulation.setUserAgentOverride", "{\"userAgent\":\"$ua\"}")
                            TabsetBrowser.call(b, "Emulation.setTouchEmulationEnabled",
                                "{\"enabled\":$touch,\"maxTouchPoints\":$(touch ? 5 : 1)}")
                            @test open_page(b, base; ready="window.htmx")
                            @test evaluate(b, "String(!$help.hidden && $help.textContent === $(repr(line)))") == "true"
                        end
                    end
                finally
                    kill(process)
                    wait(process)
                end
            end
        finally
            stopped || close(server)
        end
    end
end
