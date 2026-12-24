using TestItemRunner

# Copying text: `copy_button` and `window.htmxoCopy` work without the
# clipboard interface, which a browser offers only on https and localhost, and
# never report a copy that did not happen.

@testitem "copy_button carries its text and its words in the page's language" tags=[:unit] begin
    using HTMXObjects
    html(x) = repr("text/html", x)
    b = html(copy_button("a <b> \"c\""; class="outline"))
    @test startswith(b, "<button ") && contains(b, "type=\"button\"") && contains(b, "class=\"outline\"")
    @test contains(b, "data-htmxo-copy=\"a &lt;b&gt; &quot;c&quot;\"") || contains(b, "data-htmxo-copy=\"a <b> &quot;c&quot;\"")
    @test contains(b, "data-htmxo-copied=\"Copied\"") && contains(b, "data-htmxo-copy-refused=\"Not copied\"")
    @test endswith(b, ">Copy</button>")
    german = HTMXObjects._with_page_meta(() -> html(copy_button("x")), (; HTMXObjects._NO_PAGE_META..., lang="de-CH"))
    @test contains(german, "data-htmxo-copied=\"Kopiert\"") && endswith(german, ">Kopieren</button>")
    own = html(copy_button("x"; label="Copy link", copied="Done", refused="No"))
    @test contains(own, "\"Done\"") && contains(own, "\"No\"") && endswith(own, ">Copy link</button>")
    # Every page carries the runtime once.
    @test count("window.htmxoCopy = function", html(htmx(b))) == 1
end

@testitem "a copy button copies on https, on plain http and in a dialog, and says when it could not" setup=[HTMXOTestImports, TabsetBrowser] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using Sockets
        page = "<!DOCTYPE html>" * repr("text/html", h.html(h.head(h.title("Copy")), h.body(
            copy_button("first line\nsecond line"; id="copy"),
            copy_button("other text"; id="other"),
            h.textarea(; id="paste"),
            h.dialog(copy_button("from the dialog"; id="inside"), h.textarea(; id="paste-inside"); id="dialog"),
            copy_script())))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            HTTP.Response(200, ["Content-Type" => "text/html"], page)
        end
        # A real click and a real paste: the paste reads what the clipboard holds.
        function click(b, id)
            box = evaluate(b, "(r => (r.left + r.width / 2) + ',' + (r.top + r.height / 2))(document.getElementById('$id').getBoundingClientRect())")
            x, y = parse.(Float64, split(box, ','))
            mouse_click(b, x, y)
        end
        function pasted(b, id)
            evaluate(b, "(f => { f.value = ''; f.focus(); return ''; })(document.getElementById('$id'))")
            TabsetBrowser.call(b, "Input.dispatchKeyEvent",
                "{\"type\":\"keyDown\",\"key\":\"v\",\"code\":\"KeyV\",\"windowsVirtualKeyCode\":86,\"modifiers\":2,\"commands\":[\"paste\"]}")
            TabsetBrowser.call(b, "Input.dispatchKeyEvent",
                "{\"type\":\"keyUp\",\"key\":\"v\",\"code\":\"KeyV\",\"windowsVirtualKeyCode\":86,\"modifiers\":2}")
            evaluate(b, "document.getElementById('$id').value.split(String.fromCharCode(10)).join('/')")
        end
        says(b, id, text) = wait_for(b, "document.getElementById('$id').textContent === '$text'")
        try
            # `app.example` stands for another device's address: plain http
            # from there has no clipboard interface.
            with_browser(; options=`'--host-resolver-rules=MAP app.example 127.0.0.1'`) do b
                for (host, secure) in (("127.0.0.1", true), ("app.example", false))
                    @test open_page(b, "http://$host:$port/"; ready="window.htmxoCopy")
                    @test (evaluate(b, "String(window.isSecureContext)") == "true") == secure
                    click(b, "other")
                    @test says(b, "other", "Copied")
                    @test pasted(b, "paste") == "other text"
                    click(b, "copy")
                    @test says(b, "copy", "Copied")
                    @test pasted(b, "paste") == "first line/second line"
                    # The label comes back, and nothing of the copy stays.
                    @test says(b, "copy", "Copy")
                    @test evaluate(b, "String(document.querySelectorAll('textarea').length)") == "2"
                    evaluate(b, "(d => { d.showModal(); return ''; })(document.getElementById('dialog'))")
                    click(b, "inside")
                    @test says(b, "inside", "Copied")
                    @test pasted(b, "paste-inside") == "from the dialog"
                end
                # The browser refuses: the button says so, a script's promise rejects.
                @test open_page(b, "http://app.example:$port/"; ready="window.htmxoCopy")
                evaluate(b, "(() => { document.execCommand = () => false; return ''; })()")
                click(b, "copy")
                @test says(b, "copy", "Not copied")
                @test evaluate(b, "htmxoCopy('x').then(() => 'resolved', () => 'rejected')") == "rejected"
            end
        finally
            close(server)
        end
    end
end
