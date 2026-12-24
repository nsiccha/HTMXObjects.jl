using TestItemRunner

# The shared dialog: a link's page in a box over the current one, and a box for
# content the page already has.

@testitem "hx_link(dialog) and dialog_box write a box that works without the script" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    html(x) = repr("text/html", x)
    german(f) = HTMXObjects._with_page_lang(f, "de-AT")
    plain = html(hx_link("/edit"; class="x")("Edit"))
    @test plain == "<a href=\"/edit\" hx-get=\"/edit\" class=\"x\">Edit</a>"
    @test html(hx_link("/edit"; dialog=false, class="x")("Edit")) == plain
    own = html(hx_link("/edit"; dialog=true)("Edit"))
    # Without the script it is a link to the page.
    @test contains(own, "href=\"/edit\"") && contains(own, "hx-get=\"/edit\"") && contains(own, "hx-target=\"#htmxo-dialog-body\"")
    @test contains(own, r"data-htmxo-dialog(=\"\")?[ >]") && contains(html(hx_link("/edit"; dialog="Edit <7>")("Edit")), "data-htmxo-dialog=\"Edit &lt;7&gt;\"")

    box = html(dialog_box("Settings", h.p("a"), h.p("b"); id="settings", class="wide"))
    @test startswith(box, "<dialog ") && contains(box, "class=\"htmxo-dialog wide\"") && contains(box, "aria-labelledby=\"settings-title\"")
    @test contains(box, "<h2 id=\"settings-title\">Settings</h2>") && contains(box, "aria-label=\"Close\"") && contains(box, "<p>a</p><p>b</p>")
    @test contains(german(() -> html(dialog_box("Optionen"; id="o"))), "aria-label=\"Schließen\"")
    # Every page carries one runtime, the same in every language.
    page = html(htmx(h.p("x")))
    @test count("window.htmxoDialogs = true", page) == 1 && count(".htmxo-dialog-body {", page) == 1
    @test german(() -> html(dialog_script())) == html(dialog_script())
end

@testitem "a link's page opens in a box that keeps the keyboard, closes and gives the focus back" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using HTMXObjects, HTMXObjects.BrowserChecks, HTTP, Sockets
        import HTMXObjects: h
        @htmx struct DialogPages
            __page__(body) = htmx(h.main(body); assets=:vendor, pico_version=HTMXObjects._PICO_VERSION)
            @get index() = h.div(
                h.p(hx_link("/edit?id=7"; dialog=true, id="open")("Edit ", h.b("invoice"))),
                h.p(hx_link("/broken"; dialog="Broken page", id="broken")("Broken")),
                h.p(h.button("Settings"; type="button", id="settings-open", data_htmxo_dialog_open="settings")),
                dialog_box("Settings", h.input(; id="name"),
                    h.button("Cancel"; type="button", id="cancel", data_htmxo_dialog_close=""); id="settings"))
            @get edit(; id::Int) = h.form(; hx_post="/save", hx_swap="none")(
                h.input(; id="amount", name="amount", value=string(id)), h.button("Save"; id="save"),
                h.p(hx_link("/edit?id=8"; dialog="Invoice 8", id="next")("Next")))
            @post save(; amount::String) = hx_response(h.p(); trigger="htmxo:dialog-close", toast="Saved $amount")
            @get broken() = error("broken on purpose")
        end
        route!(DialogPages())
        vendorfiles()
        port = let s = Sockets.listenany(Sockets.localhost, 20000); close(s[2]); Int(s[1]) end
        server = serve(; port, async=true, access_log=nothing)
        try
            with_browser() do b
                @test open_page(b, "http://127.0.0.1:$port/"; ready="window.htmxoDialogs && document.getElementById('open') && !document.querySelector('.htmx-settling')")
                click(id) = mouse_click(b, evaluate(b, "(r => [r.x + r.width / 2, r.y + r.height / 2])(document.getElementById('$id').getBoundingClientRect())")...)
                # Until htmx has taken over the links and forms of new content, a click is the browser's own.
                shows(value) = wait_for(b, "document.querySelector('#htmxo-dialog:modal #htmxo-dialog-body:not(.htmx-settling) #amount')?.value === '$value'")
                closed() = wait_for(b, "!document.querySelector('dialog[open]')")
                focused() = evaluate(b, "document.activeElement.id")
                title() = evaluate(b, "document.getElementById('htmxo-dialog-title').textContent")

                click("open")
                @test shows(7) && title() == "Edit invoice" && evaluate(b, "location.pathname") == "/"
                # Tab goes round inside, and nothing behind the box gets the focus.
                @test all(1:9) do _
                    press(b, "Tab")
                    evaluate(b, "document.activeElement === document.body || !!document.activeElement.closest('#htmxo-dialog')")
                end
                press(b, "Escape")
                @test closed() && wait_for(b, "document.activeElement.id === 'open'")
                @test wait_for(b, "document.getElementById('htmxo-dialog-body').childNodes.length === 0")

                # From the keyboard; a link in the box loads into the same box.
                press(b, "Enter")
                @test shows(7)
                click("next")
                @test shows(8) && title() == "Invoice 8"
                @test evaluate(b, "document.querySelectorAll('dialog[open]').length") == 1
                # The answer to the form closes it, and its toast shows on the page.
                click("save")
                @test closed() && wait_for(b, "[...document.querySelectorAll('.htmxo-toast')].some(t => t.textContent.includes('Saved 8') && !t.closest('dialog'))")
                @test wait_for(b, "document.activeElement.id === 'open'")

                # A page that fails says so in the box; a request without an answer
                # leaves no empty box behind.
                click("broken")
                @test wait_for(b, "document.querySelector('#htmxo-dialog:modal #htmxo-dialog-body article[aria-invalid]')") && title() == "Broken page"
                press(b, "Escape")
                @test closed()
                devtools(b, "Network.enable")
                network(offline) = devtools(b, "Network.emulateNetworkConditions"; offline, latency=0, downloadThroughput=-1, uploadThroughput=-1)
                network(true)
                evaluate(b, "document.querySelectorAll('.htmxo-toast').forEach(t => t.remove())")
                click("open")
                @test wait_for(b, "document.querySelector('.htmxo-toast[role=alert]')") && closed()
                network(false)

                # A box of the page's own keeps its content.
                click("settings-open")
                @test wait_for(b, "document.querySelector('#settings:modal')")
                evaluate(b, "document.getElementById('name').focus()")
                type_text(b, "kept")
                click("cancel")
                @test closed() && wait_for(b, "document.activeElement.id === 'settings-open'")
                click("settings-open")
                @test wait_for(b, "document.querySelector('#settings:modal')") && evaluate(b, "document.getElementById('name').value") == "kept"
            end
        finally
            close(server)
            HTMXObjects._SERVER[] = nothing
        end
    end
end
