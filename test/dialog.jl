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

# A route slower than the grace period answers through a poller at the swap
# target, outside the box. The events of its answer's `HX-Trigger` belong to the
# form that was sent all the same (snag dialog-close-los-8bd3c5e9).
@testitem "a slow answer's events start at the form, so its dialog closes" setup=[HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using HTMXObjects, HTMXObjects.BrowserChecks, Treebars
        import HTMXObjects: h
        # The route waits here until the test has seen the poller.
        const GATES = Dict(id => Base.Event(true) for id in ("slow", "beside", "edited"))
        @htmx struct SlowDialogs
            __page__(content) = htmx(h.main(content, h.section(h.p("live"); id="live", data_htmxo_live=""),
                    (dialog_box(id, save_form(id); id="$id-box") for id in ("fast", "slow", "beside"))...,
                    (h.button(id; type="button", id="open-$id", data_htmxo_dialog_open="$id-box") for id in ("fast", "slow", "beside"))...,
                    hx_link("/edit"; dialog="Edit", id="edit")("Edit"), hx_link("/other"; dialog="Other", id="other")("Other"));
                assets=:vendor, pico_version=HTMXObjects._PICO_VERSION)
            save_form(id) = h.form(; id, hx_post="/save/$id", hx_target=id == "beside" ? "#live" : "#view",
                hx_swap=id == "beside" ? "innerHTML" : "outerHTML")(h.button("Send"; id="send-$id"))
            answer(id) = id == "beside" ? h.p("saved $id") : h.section(h.p("saved $id"); id="view")
            events(id) = id == "beside" ? "{\"htmxo:dialog-close\": \"\", \"rowSaved\": {\"row\": 7}}" : "htmxo:dialog-close, rowSaved"
            @get index() = h.section(h.p("start"); id="view")
            @get edit() = save_form("edited")
            @get other() = h.p("another page"; id="another")
            @post save(id::String) = (haskey(GATES, id) && wait(GATES[id]); hx_response(answer(id); trigger=events(id)))
        end
        route!(SlowDialogs())
        vendorfiles()
        # The page asks for the answer by its own polls, or once its stream announces it.
        for operation_stream in (false, true)
            # The pass before left the gates open, so that no route stays behind.
            foreach(Base.reset, values(GATES))
            port = free_port()
            serve(; port, async=true, access_log=nothing, operation_stream)
            try
                with_browser() do b
                    @test open_page(b, "http://127.0.0.1:$port/"; ready="window.htmxoDialogs && document.getElementById('view') && !document.querySelector('.htmx-settling')")
                    evaluate(b, """
                        window.heard = [];
                        ['rowSaved', 'row-saved', 'htmxo:dialog-close'].forEach(name =>
                            document.addEventListener(name, e => heard.push([name, e.target.id, e.detail.row].join(' ').trim())));""")
                    click(id) = mouse_click(b, evaluate(b, "(r => [r.x + r.width / 2, r.y + r.height / 2])(document.getElementById('$id').getBoundingClientRect())")...)
                    opened(box) = wait_for(b, "document.querySelector('#$box:modal')")
                    page(id, shows) = (click(id); wait_for(b, "document.querySelector('#htmxo-dialog:modal #htmxo-dialog-body:not(.htmx-settling) #$shows')"))
                    closed() = wait_for(b, "!document.querySelector('dialog[open]')"; seconds=5)
                    polls() = wait_for(b, "document.querySelector('.treebar-poller')")
                    saved(id) = wait_for(b, "[...document.querySelectorAll('#view > p, #live > p')].some(p => p.textContent === 'saved $id')")
                    # Each event once, at the form, with htmx's kebab-case twin of the second.
                    raised(id, row="") = evaluate(b, "heard.splice(0)") == ["htmxo:dialog-close $id", "rowSaved $id$row", "row-saved $id$row"]

                    click("open-fast")
                    @test opened("fast-box")
                    click("send-fast")
                    @test saved("fast") && closed() && raised("fast")

                    click("open-slow")
                    @test opened("slow-box")
                    click("send-slow")
                    @test polls()
                    notify(GATES["slow"])
                    @test saved("slow") && closed() && raised("slow")

                    # A live refresh keeps the poller beside what it refreshes.
                    click("open-beside")
                    @test opened("beside-box")
                    click("send-beside")
                    @test polls() && evaluate(b, "!!document.querySelector('.htmxo-live-reporter .treebar-poller')")
                    notify(GATES["beside"])
                    @test saved("beside") && closed() && raised("beside", " 7")

                    # A form in the box that a link's page opened.
                    @test page("edit", "edited")
                    click("send-edited")
                    @test polls()
                    notify(GATES["edited"])
                    @test saved("edited") && closed() && raised("edited")

                    # The reader closed that box before the answer came, and opened another
                    # page in it: the form is gone, and the box stays open.
                    evaluate(b, "document.querySelector('#view > p').textContent = ''")
                    @test page("edit", "edited")
                    click("send-edited")
                    @test polls()
                    press(b, "Escape")
                    @test closed() && page("other", "another")
                    notify(GATES["edited"])
                    @test saved("edited")
                    @test evaluate(b, "heard.splice(0)") == ["htmxo:dialog-close", "rowSaved", "row-saved"]
                    @test evaluate(b, "!!document.querySelector('#htmxo-dialog:modal #another')")
                end
            finally
                foreach(notify, values(GATES))
                terminate()
            end
        end
    end
end
