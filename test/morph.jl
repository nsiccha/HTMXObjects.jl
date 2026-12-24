@testitem "htmx() loads idiomorph and its rules on request" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    html(page) = repr("text/html", page)
    plain = html(htmx(h.main("x")))
    @test !contains(plain, "idiomorph@") && !contains(plain, "htmxoMorphRules = true") && contains(plain, "<html hx-ext=\"preload\">")
    page = html(htmx(h.main("x"); idiomorph_version="0.8.0"))
    ext = "https://cdn.jsdelivr.net/npm/idiomorph@0.8.0/dist/idiomorph-ext.min.js"
    @test contains(page, "<html hx-ext=\"preload, morph\">")
    # The extension follows htmx, the rules follow the library.
    @test findfirst("htmx.org@", page).start < findfirst(ext, page).start < findfirst("htmxoMorphRules = true", page).start
    @test contains(html(htmx(h.main("x"); idiomorph_version="0.8.0", preload_version=nothing)), "<html hx-ext=\"morph\">")
    @test !contains(html(htmx(h.main("x"); idiomorph_version="0.8.0", htmx_version=nothing)), "idiomorph@")
    stored = html(htmx(h.main("x"); idiomorph_version="0.8.0", assets=:vendor, runtime=:linked))
    @test contains(stored, "/vendor/idiomorph-ext.min.js?v=0.8.0") && contains(stored, "/vendor/htmxo/morph_rules.js?v=")
    @test_throws ErrorException htmx(h.main("x"); idiomorph_version="0.7.3", assets=:vendor)
    # A copy an app adds itself is left out.
    @test count("htmxoMorphRules = true", html(htmx(h.main("x"); idiomorph_version="0.8.0", extra_head=(morph_rules_script(),)))) == 1
end

@testitem "a morph swap keeps what the reader opened and types" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using HTMXObjects, HTMXObjects.BrowserChecks, HTTP, Sockets
        import HTMXObjects: h
        loads = Threads.Atomic{Int}(0)
        table(n; url="/detail", kw...) = master_detail_table(["Row"], ["a", "b"]; id="rows", key=identity,
            master=k -> (h.td("$k$n"),), detail=k -> h.p("detail $k$n"), kw...)
        lazy(n; url) = master_detail_table(["Row"], ["l"]; id="lazy", key=identity, master=k -> (h.td("$k$n"),), detail_url=k -> url)
        content(n; url="/detail?v=1", closes=false) = h.section(; id="content")(
            h.details(; id="one")(h.summary("One"), "one$n"),
            h.details(; id="two", open=true)(h.summary("Two"), "two$n"),
            h.details(; id="three", (closes ? (; data_htmxo_morph="server") : (;))...)(h.summary("Three"), "three$n"),
            h.input(; id="typed", value=""), table(n), lazy(n; url),
            h.span(string(n); id="count"))
        port = let s = Sockets.listenany(Sockets.localhost, 20000); close(s[2]); Int(s[1]) end
        mktempdir() do dir
            copy_vendorfiles(joinpath(dir, "vendor"))
            page = repr("text/html", htmx(content(0); idiomorph_version="0.8.0", assets=:vendor, runtime=:linked))
            server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
                path = String(first(split(req.target, '?')))
                file = joinpath(dir, lstrip(path, '/'))
                startswith(path, "/vendor/") && isfile(file) && return HTTP.Response(200,
                    ["Content-Type" => endswith(path, ".css") ? "text/css" : "text/javascript"], read(file))
                body = path == "/" ? page :
                    path == "/1" ? repr("text/html", content(1)) :
                    path == "/2" ? repr("text/html", content(2; url="/detail?v=2", closes=true)) :
                    path == "/detail" ? (Threads.atomic_add!(loads, 1); "loaded from $(req.target)") : nothing
                isnothing(body) ? HTTP.Response(404) :
                    HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], body)
            end
            try
                with_browser() do b
                    @test open_page(b, "http://127.0.0.1:$port/"; ready="window.htmx && window.Idiomorph && window.htmxoMorphRules")
                    text(id) = evaluate(b, "document.getElementById('$id').textContent")
                    open_details() = evaluate(b, "[...document.querySelectorAll('details')].filter(d => d.open).map(d => d.id).join(' ')")
                    open_rows() = evaluate(b, "[...document.querySelectorAll('tr[id^=detail-]')].filter(d => !d.hidden).map(d => d.id.slice(7)).join(' ')")
                    signs() = evaluate(b, "[...document.querySelectorAll('[data-htmxo-detail-toggle]')].map(t => t.textContent.trim() + t.getAttribute('aria-expanded')).join(' ')")
                    morph(n) = (evaluate(b, "htmx.ajax('GET', '/$n', {target: '#content', swap: 'morph:outerHTML'})");
                                wait_for(b, "document.getElementById('count').textContent === '$n'"))
                    evaluate(b, "document.querySelectorAll('details').forEach(d => { d.open = d.id !== 'two'; })")
                    for k in ("a", "l")
                        evaluate(b, "document.querySelector('#row-$k [data-htmxo-detail-toggle]').click()")
                    end
                    @test wait_for(b, "document.getElementById('detail-slot-l').textContent.includes('v=1')") && loads[] == 1
                    evaluate(b, "document.getElementById('typed').focus()")
                    type_text(b, "half")
                    before = signs()

                    @test morph(1)
                    @test open_details() == "one three" && text("one") == "Oneone1" && text("two") == "Twotwo1"
                    @test open_rows() == "a l" && signs() == before && contains(text("row-a"), "a1") && contains(text("detail-a"), "detail a1")
                    @test evaluate(b, "document.getElementById('typed').value") == "half"
                    # The loaded detail stays: the same address is not asked again.
                    @test text("detail-slot-l") == "loaded from /detail?v=1" && loads[] == 1

                    # A new address loads again, and the answer closes the section it decides for.
                    @test morph(2)
                    @test open_details() == "one" && open_rows() == "a l"
                    @test wait_for(b, "document.getElementById('detail-slot-l').textContent.includes('v=2')") && loads[] == 2
                    # A row still closes and opens as before.
                    evaluate(b, "document.querySelector('#row-a [data-htmxo-detail-toggle]').click()")
                    @test open_rows() == "l"
                end
            finally
                close(server)
            end
        end
    end
end
