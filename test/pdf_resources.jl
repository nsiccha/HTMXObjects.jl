# pdf_resources.pdf is a synthetic three-page document: a solid pink JPX image
# (OpenJPEG 2.5.4), unembedded Symbol text, and unembedded Japanese text using
# UniJIS-UCS2-H. Each page exercises a different PDF.js resource directory.
@testitem "pdf_panel browser: distribution resources and document cache" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        # Custom builds use a complete, local resource set; also cover the
        # built-in distribution and its default CDN resource root.
        root = "https://cdn.jsdelivr.net/npm/pdfjs-dist@6.5.438/"
        paths = ["build/pdf.min.mjs", "build/pdf.worker.min.mjs", "wasm/openjpeg.wasm",
                 "standard_fonts/FoxitSymbol.pfb", "cmaps/UniJIS-UCS2-H.bcmap", "cmaps/Adobe-Japan1-UCS2.bcmap"]
        assets = Dict(path => HTTP.get(root * path; readtimeout=60).body for path in paths)
        pdf = read(joinpath(@__DIR__, "fixtures", "pdf_resources.pdf"))
        panel(id; kw...) = pdf_overlay(pdf_panel("/fixture.pdf"; id, assets=false, kw...))
        panels = [
            panel("default"),
            panel("auto"; pdfjs="pdfjs/build/"),
            panel("same"; pdfjs="./pdfjs/build/", pdfjs_resources="pdfjs"),
            panel("other"; pdfjs="pdfjs/build/", pdfjs_resources="alternate/"),
            panel("legacy"; pdfjs="pdfjs/legacy/build/"),
            panel("flat"; pdfjs="flat/", pdfjs_resources="./pdfjs/"),
            panel("unknown"; pdfjs="flat/"),
            panel("disabled"; pdfjs="pdfjs/build/", pdfjs_resources=nothing),
            panel("notlegacy"; pdfjs="notlegacy/build/"),
            panel("literal"; pdfjs="flat/", pdfjs_resources="auto")]
        driver = h.script(Raw(raw"""
        window.addEventListener('DOMContentLoaded', async function () {
          const checks = [], pages = {};
          const check = (name, value) => checks.push(name + ':' + Boolean(value));
          const tick = async () => { await fetch('/tick'); await new Promise(r => setTimeout(r, 20)); };
          const wait = async condition => {
            for (let i = 0; i < 400 && !condition(); i++) await tick();
            if (!condition()) throw new Error('render timed out');
          };
          // A worker promise alone does not hold Chrome's virtual clock.
          // Keep asking the server until text extraction has really finished.
          const settle = async promise => {
            let done = false, value, error;
            promise.then(v => { value = v; done = true; }, e => { error = e; done = true; });
            await wait(() => done);
            if (error) throw error;
            return value;
          };
          try {
            for (const id of ['default','auto','same','other','legacy','flat','unknown','disabled','notlegacy','literal']) {
              const aside = document.getElementById(id), configured = !['unknown','disabled'].includes(id);
              window.htmxoPdf.show(aside, {url:'/fixture.pdf', page:1});
              await wait(() => aside.htmxoPdfFile && aside.htmxoPdfFile.boxes.length === 3);
              pages[id] = aside.htmxoPdfFile.boxes[0].page;
              for (let n = 1; n <= 3; n++) {
                window.htmxoPdf.show(aside, {url:'/fixture.pdf', page:n});
                // Opening a different panel can resize its page boxes. Wait
                // for the current box, not one a resize has already replaced.
                await wait(() => aside.htmxoPdfFile.boxes[n - 1].box.hasAttribute('data-htmxo-pdf-drawn'));
                const entry = aside.htmxoPdfFile.boxes[n - 1];
                const canvas = entry.box.querySelector('canvas'), ctx = canvas.getContext('2d');
                const pixels = ctx.getImageData(0, 0, canvas.width, canvas.height).data;
                let ink = 0;
                for (let i = 0; i < pixels.length; i += 4)
                  if (pixels[i] < 240 || pixels[i + 1] < 240 || pixels[i + 2] < 240) ink++;
                const words = (await settle(entry.page.getTextContent())).items.map(x => x.str).join(' ');
                if (n === 1) {
                  const center = ctx.getImageData(Math.floor(canvas.width / 3), Math.floor(canvas.height / 2), 1, 1).data;
                  check(id + '-image', configured ? ink > 1000 && center[0] > 200 && center[1] < 60 : ink === 0);
                }
                if (n === 2) check(id + '-symbol', ink > 100 && words === 'αβχΑΒΧ');
                if (n === 3) check(id + '-japanese', configured ? ink > 100 && words === '日本語' : ink === 0 && words === '');
              }
              window.htmxoPdf.toggle(aside, false);
            }
            check('cache-equivalent-roots', pages.auto === pages.same);
            check('cache-distinct-roots', pages.auto !== pages.other);
            check('cache-disabled', pages.auto !== pages.disabled);
            check('cache-flat-auto', pages.flat !== pages.unknown);
            check('cache-builds', pages.auto !== pages.legacy);
          } catch (e) { check('error ' + e.message, false); }
          const result = document.createElement('pre'); result.id = 'checks';
          result.textContent = checks.join('\n'); document.body.append(result);
          await fetch('/checks-done');
        });
        """))
        # Keep the page's load event pending until the checks finish, so
        # --dump-dom observes their result using the browser's real clock.
        # Virtual time can exhaust a worker wait before PDF.js replies.
        page = repr("text/html", h.html(h.head(pdf_panel_assets()...,
            h.script(src="/await-checks.js", async=true)), h.body(panels..., driver)))
        done = Base.Event()
        requests = Channel{String}(1000)
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/await-checks.js" && return (wait(done); HTTP.Response(200, ["Content-Type" => "text/javascript"], ""))
            path == "/checks-done" && return (notify(done); HTTP.Response(200, "ok"))
            path == "/tick" && return (sleep(0.05); HTTP.Response(200, "ok"))
            put!(requests, path)
            path == "/docs/index.html" && return HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page)
            path == "/fixture.pdf" && return HTTP.Response(200, ["Content-Type" => "application/pdf", "Cache-Control" => "no-store"], pdf)
            relative = replace(path, r"^/docs/(?:pdfjs/|notlegacy/|alternate/|auto/)" => "")
            relative = replace(relative, r"^legacy/" => "")
            startswith(path, "/docs/flat/") && (relative = "build/" * path[length("/docs/flat/") + 1:end])
            if haskey(assets, relative)
                mime = endswith(relative, ".mjs") ? "text/javascript" : endswith(relative, ".wasm") ? "application/wasm" : "application/octet-stream"
                return HTTP.Response(200, ["Content-Type" => mime], assets[relative])
            end
            HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,980 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/docs/index.html`; timeout=180)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                @test length(lines) == 35
                for line in lines
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel resources: ", line)
                end
            end
        finally
            notify(done)
            close(server)
            close(requests)
        end
        seen = collect(requests)
        for prefix in ("pdfjs", "alternate", "notlegacy", "auto"), resource in paths[3:end]
            @test "/docs/$prefix/$resource" in seen
        end
        @test !any(path -> startswith(path, "/docs/flat/wasm/") || startswith(path, "/docs/flat/cmaps/"), seen)
    end
end

# Snag vendor-pdfjs-for-bd3f7bb3: a static folder that must work with no CDN.
# Its page and `copy_vendorfiles` are all there is: Chrome resolves no other
# host, and the server's types are nginx's own, which has none for `.mjs`.
@testitem "pdf_panel browser: a static folder draws its PDFs without the internet" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        driver = h.script(Raw(raw"""
        window.addEventListener('DOMContentLoaded', async function () {
          const checks = [];
          const check = (name, value) => checks.push(name + ':' + Boolean(value));
          const wait = async condition => {
            for (let i = 0; i < 400 && !condition(); i++) { await fetch('/tick'); await new Promise(r => setTimeout(r, 20)); }
            if (!condition()) throw new Error('render timed out: ' + document.querySelector('[data-htmxo-pdf-note]').textContent);
          };
          try {
            const online = await fetch('https://cdn.jsdelivr.net/npm/pdfjs-dist@4.10.38/package.json', {mode: 'no-cors'}).then(() => true, () => false);
            check('cdn-unreachable', !online);
            const aside = document.getElementById('plan');
            for (let n = 1; n <= 3; n++) {
              window.htmxoPdf.show(aside, {url: 'plan.pdf', page: n});
              await wait(() => aside.htmxoPdfFile && aside.htmxoPdfFile.boxes.length === 3 &&
                aside.htmxoPdfFile.boxes[n - 1].box.hasAttribute('data-htmxo-pdf-drawn'));
              const canvas = aside.htmxoPdfFile.boxes[n - 1].box.querySelector('canvas'), ctx = canvas.getContext('2d');
              const pixels = ctx.getImageData(0, 0, canvas.width, canvas.height).data;
              let ink = 0;
              for (let i = 0; i < pixels.length; i += 4)
                if (pixels[i] < 240 || pixels[i + 1] < 240 || pixels[i + 2] < 240) ink++;
              const center = ctx.getImageData(Math.floor(canvas.width / 3), Math.floor(canvas.height / 2), 1, 1).data;
              if (n === 1) check('jpx-image', ink > 1000 && center[0] > 200 && center[1] < 60);
              if (n === 2) check('symbol-font', ink > 100);
              if (n === 3) check('japanese-map', ink > 100);
            }
          } catch (e) { check('error ' + e.message, false); }
          const result = document.createElement('pre'); result.id = 'checks';
          result.textContent = checks.join('\n'); document.body.append(result);
          await fetch('/checks-done');
        });
        """))
        # As the snag's bundle: a page in a folder, the libraries beside it. The
        # async script holds the load event until the checks finish, as above.
        dir = mktempdir()
        page = repr("text/html", static_transform(HTMXObjects.pico_page((pdf_overlay(pdf_panel("plan.pdf"; id="plan")), driver);
            extra_head=(h.script(src="/await-checks.js", async=true),),
            assets="../assets/vendor", runtime=:linked), StaticExport(; runtime=:linked)))
        mkpath(joinpath(dir, "pages"))
        write(joinpath(dir, "pages", "index.html"), page)
        cp(joinpath(@__DIR__, "fixtures", "pdf_resources.pdf"), joinpath(dir, "pages", "plan.pdf"))
        copy_vendorfiles(joinpath(dir, "assets", "vendor"); pages=page)
        types = Dict(".html" => "text/html; charset=utf-8", ".js" => "application/javascript", ".css" => "text/css",
                     ".pdf" => "application/pdf", ".woff2" => "font/woff2")
        done = Base.Event()
        seen = Dict{String,Int}()
        lk = ReentrantLock()
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.unescapeuri(HTTP.URI(req.target).path)
            path == "/await-checks.js" && return (wait(done); HTTP.Response(200, ["Content-Type" => "text/javascript"], ""))
            path == "/checks-done" && return (notify(done); HTTP.Response(200, "ok"))
            path == "/tick" && return (sleep(0.05); HTTP.Response(200, "ok"))
            file = joinpath(dir, split(path, '/'; keepempty=false)...)
            status = isfile(file) ? 200 : 404
            lock(() -> seen[path] = status, lk)
            status == 404 && return HTTP.Response(404)
            HTTP.Response(200, ["Content-Type" => get(types, last(splitext(file)), "application/octet-stream")], read(file))
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,980 $("--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1") --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/pages/index.html`; timeout=180)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                @test length(lines) == 4
                for line in lines
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel static folder: ", line)
                end
            end
        finally
            notify(done)
            close(server)
        end
        for f in ("build/pdf.min.js", "build/pdf.worker.min.js", "standard_fonts/FoxitSymbol.pfb", "cmaps/UniJIS-UCS2-H.bcmap")
            @test get(seen, "/assets/vendor/pdfjs/$f", 0) == 200
        end
        missing_files = sort!([p for (p, status) in seen if status == 404 && p != "/favicon.ico"])
        @test isempty(missing_files)
        isempty(missing_files) || println("pdf_panel static folder: not in the folder: ", missing_files)
    end
end
