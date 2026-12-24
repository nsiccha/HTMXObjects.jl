@testitem "alternate_button writes both labels, its values and a tooltip" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    html(x) = repr("text/html", x)
    button = html(alternate_button("Restart", "Restart empty"; vals=(; cold=1), hx_post="/restart"))
    @test contains(button, "type=\"button\"") && contains(button, "hx-post=\"/restart\"")
    @test contains(button, "data-htmxo-alternate=\"{&quot;cold&quot;:&quot;1&quot;}\"")
    @test contains(button, "title=\"Restart empty: Ctrl/Cmd-click or press and hold\"")
    @test contains(button, "<span class=\"htmxo-alternate-off\">Restart</span><span class=\"htmxo-alternate-on\">Restart empty</span>")
    plain = html(alternate_button("A", h.strong("B"); type="submit", title="mine"))
    @test contains(plain, "type=\"submit\"") && contains(plain, "title=\"mine\"") && contains(plain, "data-htmxo-alternate=\"{}\"")
    page = html(htmx(h.main("x")))
    @test contains(page, "window.htmxoAlternate = true") && contains(page, ".htmxo-alternate-on")
end

@testitem "a second action is sent by Ctrl-click, long press and Ctrl+Enter only" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using HTMXObjects, HTMXObjects.BrowserChecks, HTTP, Sockets
        import HTMXObjects: h
        sent = Channel{String}(32)
        page() = htmx(h.main(
            h.p(alternate_button("Go", "Go the long way round"; id="own", vals=(; mode="all"),
                hx_post="/own", hx_vals="{\"mode\":\"one\"}", hx_swap="none")),
            h.form(; hx_post="/form", hx_swap="none")(
                h.input(; name="text", id="text", value="hi"), h.input(; type="hidden", name="keep", value="0"),
                alternate_button("Send", "Keep open"; id="form", type="submit", vals=(; keep=1))),
            h.p(alternate_button("Copy", "Copy all"; id="script", onclick="document.title = event.ctrlKey ? 'all' : 'one'")),
            h.p("elsewhere"; id="elsewhere"));
            assets=:vendor, title="none")
        port = let s = Sockets.listenany(Sockets.localhost, 20000); close(s[2]); Int(s[1]) end
        mktempdir() do dir
            copy_vendorfiles(joinpath(dir, "vendor"); packages=(:htmx, :sse, :ws, :preload, :hyperscript), runtime=false)
            html = repr("text/html", page())
            server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
                file = joinpath(dir, lstrip(String(first(split(req.target, '?'))), '/'))
                req.method == "POST" && (put!(sent, req.target * "?" * String(req.body)); return HTTP.Response(204))
                req.target == "/" && return HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], html)
                startswith(req.target, "/vendor/") && isfile(file) ?
                    HTTP.Response(200, ["Content-Type" => "text/javascript"], read(file)) : HTTP.Response(404)
            end
            try
                with_browser() do b
                    @test open_page(b, "http://127.0.0.1:$port/"; ready="window.htmx && window.htmxoAlternate")
                    box(id) = evaluate(b, "(r => [r.x + r.width / 2, r.y + r.height / 2, r.width])(document.getElementById('$id').getBoundingClientRect())")
                    click(id; kw...) = ((x, y, _) = box(id); mouse_click(b, x, y; kw...))
                    # What the server got from one action, and nothing after it.
                    function got()
                        timedwait(() -> isready(sent), 10) === :ok || return "nothing"
                        request = take!(sent)
                        sleep(0.2)
                        isready(sent) ? "twice" : request
                    end
                    shown(id) = evaluate(b, "[...document.querySelectorAll('#$id > span')].filter(s => getComputedStyle(s).visibility === 'visible').map(s => s.textContent).join()")

                    click("own")
                    @test got() == "/own?mode=one"
                    click("own"; modifiers=2)
                    @test got() == "/own?mode=all"
                    click("own"; hold=0.7)
                    @test got() == "/own?mode=all"
                    click("own"; hold=0.1)
                    @test got() == "/own?mode=one"

                    # In a form the field goes with the second action, and stays as it was.
                    click("form"; modifiers=2)
                    @test got() == "/form?text=hi&keep=1"
                    click("form")
                    @test got() == "/form?text=hi&keep=0"
                    click("form"; hold=0.7)
                    @test got() == "/form?text=hi&keep=1"
                    evaluate(b, "document.getElementById('text').focus()")
                    press(b, "Enter")
                    @test got() == "/form?text=hi&keep=0"
                    evaluate(b, "document.getElementById('form').focus()")
                    press(b, "Enter"; modifiers=2)
                    @test got() == "/form?text=hi&keep=1"

                    # A script of the button's own sees the same click.
                    click("script")
                    @test evaluate(b, "document.title") == "one"
                    click("script"; hold=0.7)
                    @test evaluate(b, "document.title") == "all"

                    # The labels: the key changes them all, a press its own, and nothing moves.
                    width = box("own")[3]
                    evaluate(b, "document.dispatchEvent(new KeyboardEvent('keydown', {key: 'Control', ctrlKey: true, bubbles: true}))")
                    @test shown("own") == "Go the long way round" && shown("form") == "Keep open" && box("own")[3] == width
                    evaluate(b, "document.dispatchEvent(new KeyboardEvent('keyup', {key: 'Control', bubbles: true}))")
                    @test shown("own") == "Go"
                    x, y, _ = box("own")
                    mouse(type, x, y) = devtools(b, "Input.dispatchMouseEvent"; type, x, y, button="left", buttons=1, clickCount=1)
                    mouse("mousePressed", x, y)
                    @test wait_for(b, "document.getElementById('own').hasAttribute('data-htmxo-alternate-held')")
                    @test shown("own") == "Go the long way round" && shown("form") == "Send"
                    # Moving away cancels it.
                    ex, ey, _ = box("elsewhere")
                    mouse("mouseMoved", ex, ey)
                    @test shown("own") == "Go"
                    mouse("mouseReleased", ex, ey)
                    sleep(0.3)
                    @test !isready(sent)
                end
            finally
                close(server)
            end
        end
    end
end
