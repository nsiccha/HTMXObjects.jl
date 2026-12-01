# `htmx_tabset` and `nav_sidebar` move their active mark by themselves: one
# click handler on the row (`_LINK_ROW_MARK`) gives the clicked link the
# active class and the others the inactive one. Neither needs hyperscript, so
# a page that leaves it out (`htmx(...; hyperscript_version=nothing)`) moves
# the mark too (todo `1tqdl0v`: such a page loaded the clicked link's content
# and kept the mark on the old link).

@testitem "htmx_tabset and nav_sidebar carry their mark switch on the row, not in hyperscript" setup=[HTMXOTestImports] tags=[:unit] begin
    html(x) = repr("text/html", x)
    tabs = html(htmx_tabset(["A" => "/a", "B" => "/b"]; active="A"))
    nav = html(nav_sidebar(["One" => "/one", "Two" => "/two"]))
    for s in (tabs, nav)
        # No `_` attribute anywhere: each link carried its switch in one.
        @test !contains(s, " _=")
        @test !contains(s, "on click remove")
        # One handler for the whole row, which names the classes it moves.
        @test count("onclick=", s) == 1
        @test contains(s, "data-active-class=\"contrast\"")
        @test contains(s, "data-inactive-class=\"secondary\"")
    end
    @test contains(tabs, r"<div class=\"tab-row\" [^>]*\bonclick=\"")
    @test contains(nav, r"<aside><nav [^>]*\bonclick=\"")
    # The two components run one text.
    attrs = HTMXObjects._link_row_mark_attrs("x", "y")
    @test attrs.onclick === HTMXObjects._LINK_ROW_MARK
    # The classes a caller names are the ones that move; a caller's own
    # `onclick` on a tab stays beside the row's handler.
    custom = html(htmx_tabset(["C" => "/c", "D" => "/d"]; active="C", active_class="primary",
        inactive_class="outline secondary", btn_class="btn-xs", tab_attrs=l -> (; onclick="own()")))
    @test contains(custom, "data-active-class=\"primary\"")
    @test contains(custom, "data-inactive-class=\"outline secondary\"")
    @test count("onclick=\"own()\"", custom) == 2
    @test count("onclick=", custom) == 3
    @test contains(html(nav_sidebar(["X" => "/x"]; active_class="on", inactive_class="off")),
                   "data-active-class=\"on\" data-inactive-class=\"off\"")
end

@testitem "htmx_tabset and nav_sidebar move their mark without hyperscript, in a real browser" setup=[HTMXOTestImports, TabsetBrowser] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using Sockets
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        # Each link of the rows `sel` names, as its label and `+` (it has the
        # active classes and none of the inactive ones), `-` (the reverse) or
        # `?` (anything else).
        MARKS = raw"""
        ((sel, on, off) => Array.from(document.querySelectorAll(sel)).map(a => {
            const all = c => c.split(' ').every(t => a.classList.contains(t));
            const any = c => c.split(' ').some(t => a.classList.contains(t));
            return a.textContent + (all(on) && !any(off) ? '+' : all(off) && !any(on) ? '-' : '?');
        }).join(''))
        """
        marks(b, sel, on="contrast", off="secondary") = evaluate(b, "$MARKS(\"$sel\", \"$on\", \"$off\")")
        loaded(b) = evaluate(b, "document.getElementById(\"content\").textContent")
        # A real click in the middle of the element, as a reader's.
        function click(b, sel)
            box = evaluate(b, "(r => (r.left + r.width / 2) + ',' + (r.top + r.height / 2))(document.querySelector(\"$sel\").getBoundingClientRect())")
            x, y = split(box, ',')
            mouse_click(b, x, y)
        end

        probe = h.script(Raw("""
        window.errors = [];
        window.addEventListener('error', e => window.errors.push(e.message));
        """))
        body = (
            nav_sidebar(["One" => "/frag/one", "Two" => "/frag/two"]),
            htmx_tabset(["A" => "/frag/a", "B" => "/frag/b"]; active="A"),
            # Classes of the caller's, and a caller's own click handler on each tab.
            h.div(; id="custom")(htmx_tabset(["C" => "/frag/c", "D" => "/frag/d", "E" => "/frag/e"];
                active="C", active_class="primary", inactive_class="outline secondary", btn_class="btn-xs",
                tab_attrs=l -> (; onclick="window.ownClicks = (window.ownClicks || 0) + 1"))),
            # A sidebar that htmx swaps in after the page has loaded.
            h.div(; id="later", hx_get="/frag/nav", hx_trigger="load"),
            h.div(; id="content"),
        )
        shell(; kw...) = htmx(h.main(body...); assets=:vendor, extra_head=(probe,), feedback=false,
            compose=false, thread=false, treebars_assets=false, preload_version=nothing, kw...)
        nohs = repr("text/html", shell(; hyperscript_version=nothing))
        withhs = repr("text/html", shell())
        @test !contains(nohs, "_hyperscript.min.js") && contains(nohs, "htmx.min.js")
        @test contains(withhs, "_hyperscript.min.js")
        later = repr("text/html", nav_sidebar(["Three" => "/frag/three", "Four" => "/frag/four"]))
        vendorfiles()
        pages = Dict("/" => nohs, "/hyperscript" => withhs)
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            html(s) = HTTP.Response(200, ["Content-Type" => "text/html"], s)
            haskey(pages, path) && return html(pages[path])
            path == "/favicon.ico" && return HTTP.Response(204)
            path == "/frag/nav" && return html(later)
            m = match(r"^/frag/(\w+)$", path)
            if !isnothing(m)
                # A sidebar link swaps into `#content`, a tab swaps `#content` itself.
                text = "loaded " * m[1]
                return html(length(m[1]) == 1 ? "<div id=\"content\">$text</div>" : text)
            end
            startswith(path, "/vendor/") && return dispatch(:GET, req.target; headers=collect(req.headers))
            HTTP.Response(404)
        end
        base = "http://127.0.0.1:$port"
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --hide-scrollbars --window-size=1200,900 --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    active = joinpath(profile, "DevToolsActivePort")
                    @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                    debug_port = strip(first(readlines(active)))
                    targets = String(HTTP.get("http://127.0.0.1:$debug_port/json/list").body)
                    target = match(r"\"webSocketDebuggerUrl\"\s*:\s*\"(ws://[^\"]*/page/[^\"]*)\"", targets)[1]
                    HTTP.WebSockets.open(target; suppress_close_error=true) do ws
                        b = Browser(ws, Ref(0))
                        for (path, hyperscript) in (("/", false), ("/hyperscript", true))
                            @test open_page(b, base * path; ready=hyperscript ? "window._hyperscript && window.htmx" : "window.htmx")
                            @test (evaluate(b, "typeof window._hyperscript") != "undefined") == hyperscript
                            @test wait_for(b, "document.querySelector(\"#later aside a\")")
                            @test marks(b, "main > aside a") == "One-Two-"
                            @test marks(b, "main > .tab-row a") == "A+B-"
                            @test marks(b, "#custom a", "primary", "outline secondary") == "C+D-E-"

                            # A tab: its content loads and the mark moves to it.
                            click(b, "main > .tab-row a:nth-child(2)")
                            @test wait_for(b, "document.getElementById(\"content\").textContent === \"loaded b\"")
                            @test marks(b, "main > .tab-row a") == "A-B+"
                            # The other rows keep their marks.
                            @test marks(b, "main > aside a") == "One-Two-"
                            @test marks(b, "#custom a", "primary", "outline secondary") == "C+D-E-"
                            # The button classes stay on every tab.
                            @test evaluate(b, "String(Array.from(document.querySelectorAll(\"main > .tab-row a\")).every(a => a.classList.contains(\"outline\") && a.classList.contains(\"btn-xs\")))") == "true"

                            # A sidebar link.
                            click(b, "main > aside li:nth-child(2) a")
                            @test wait_for(b, "document.getElementById(\"content\").textContent === \"loaded two\"")
                            @test marks(b, "main > aside a") == "One-Two+"
                            click(b, "main > aside li:nth-child(1) a")
                            @test wait_for(b, "document.getElementById(\"content\").textContent === \"loaded one\"")
                            @test marks(b, "main > aside a") == "One+Two-"
                            @test marks(b, "main > .tab-row a") == "A-B+"

                            # The caller's classes move, and the caller's own
                            # handler on the tab still runs.
                            click(b, "#custom a:nth-child(3)")
                            @test wait_for(b, "document.getElementById(\"content\").textContent === \"loaded e\"")
                            @test marks(b, "#custom a", "primary", "outline secondary") == "C-D-E+"
                            @test evaluate(b, "String(window.ownClicks)") == "1"
                            @test evaluate(b, "String(Array.from(document.querySelectorAll(\"#custom a\")).every(a => a.classList.contains(\"btn-xs\")))") == "true"

                            # A sidebar swapped in after the page loaded.
                            @test marks(b, "#later a") == "Three-Four-"
                            click(b, "#later li:nth-child(2) a")
                            @test wait_for(b, "document.getElementById(\"content\").textContent === \"loaded four\"")
                            @test marks(b, "#later a") == "Three-Four+"
                            @test marks(b, "main > aside a") == "One+Two-"

                            # A Ctrl-click opens the link elsewhere: the page,
                            # and its mark, stay as they are.
                            evaluate(b, "document.querySelector(\"main > aside li:nth-child(2) a\").dispatchEvent(new MouseEvent(\"click\", {bubbles: true, cancelable: true, ctrlKey: true})); \"\"")
                            sleep(0.3)
                            @test marks(b, "main > aside a") == "One+Two-"
                            @test loaded(b) == "loaded four"

                            @test evaluate(b, "window.errors.join(\";\")") == ""
                        end
                    end
                finally
                    kill(process)
                    timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
                end
            end
        finally
            close(server)
        end
    end
end
