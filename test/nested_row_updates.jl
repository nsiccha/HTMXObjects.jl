using TestItemRunner

@testitem "nested row updates leave the surrounding response to htmx" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h, Raw
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        table(id, keys; changed=false, kw...) = master_detail_table(["Item", "Value"], keys;
            id, key=identity, master=k -> (h.td(k), h.td(h.span(changed ? "new-$k" : "old-$k"; id="cell-$k"))),
            detail=k -> h.input(; id="edit-$k", hx_preserve=true, value="server"), kw...)
        update(k) = table(k == "c" ? "other" : "rows", k == "c" ? ["c"] : ["a", "b"]; changed=true, update_rows=k)
        status(content...) = h.div(content...; id="status", hx_get="/nested", hx_trigger="every 30s", hx_swap="outerHTML")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async () => {
          const checks = [], errors = [];
          const check = (name, value) => checks.push(name + ':' + !!value);
          window.addEventListener('error', e => errors.push(e.message));
          const text = id => document.getElementById(id).textContent;
          const request = (path, target) => htmx.ajax('GET', path, {source:target, target, swap:'outerHTML'});
          try {
            const bare = document.getElementById('bare');
            await request('/bare', '#bare');
            check('bare-target', document.getElementById('bare') === bare && text('bare') === 'unchanged');
            check('bare-row', text('cell-a') === 'new-a');
            document.querySelector('#row-b [data-htmxo-detail-toggle]').click();
            const input = document.getElementById('edit-b');
            input.value = 'unsaved'; input.focus();
            const before = document.getElementById('status');
            // The request promise resolves before htmx initializes the new
            // controls in its settle phase. Observe that phase before clicking.
            const settled = new Promise(resolve => {
              const listener = e => {
                if (e.target.id !== 'status') return;
                document.removeEventListener('htmx:afterSettle', listener);
                resolve();
              };
              document.addEventListener('htmx:afterSettle', listener);
            });
            await request('/nested', '#status');
            await settled;
            check('nested-rows', text('cell-b') === 'new-b' && text('cell-c') === 'new-c');
            check('status-replaced', document.getElementById('status') !== before && text('status') === 'readyContinue');
            check('status-polls', document.getElementById('status').getAttribute('hx-trigger') === 'every 30s');
            check('preserved-input', document.getElementById('edit-b') === input && input.value === 'unsaved');
            check('detail-open', !document.getElementById('detail-b').hidden);
            check('focus', document.activeElement === input);
            document.getElementById('continue').click();
            for (let n = 0; n < 100 && text('answer') !== 'live'; n++) await new Promise(r => setTimeout(r, 10));
            check('new-control-live', text('answer') === 'live');
            await request('/empty', '#status');
            check('empty-status', text('status') === '' && !document.getElementById('row-a'));
            await request('/legacy', '#bare');
            check('legacy-bare', text('cell-b') === 'legacy-b' && document.getElementById('bare') === bare);
            htmxoUpdateRows(await (await fetch('/direct')).text());
            check('direct-call', text('cell-b') === 'new-b');
            check('no-carriers', !document.querySelector('template[data-htmxo-row-updates], tbody[data-htmxo-row-update]'));
            check('no-errors', errors.length === 0);
          } catch (e) { checks.push('driver-error:' + e.stack); }
          const result = document.createElement('pre'); result.id = 'checks';
          result.textContent = checks.join('\n'); document.body.append(result);
        });
        """))
        mktempdir() do directory
            htmxjs = only(copy_vendorfiles(directory; packages=(:htmx,), runtime=false))
            page = repr("text/html", h.html(h.head(h.script(Raw(read(htmxjs, String))),
                    sortable_table_js(), sortable_table_styles()),
                h.body(table("rows", ["a", "b"]), table("other", ["c"]),
                    h.div("unchanged"; id="bare"), status("waiting"), h.div(; id="answer"), driver)))
            socket = listen(Sockets.localhost, 0)
            port = Int(getsockname(socket)[2]); close(socket)
            server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
                response = if req.target == "/"
                    page
                elseif req.target == "/bare"
                    repr("text/html", update("a"))
                elseif req.target == "/nested"
                    repr("text/html", status(h.span("ready"), update("b"), h.section(update("c")),
                        h.button("Continue"; id="continue", hx_get="/control", hx_target="#answer", hx_swap="innerHTML")))
                elseif req.target == "/empty"
                    repr("text/html", status(table("rows", ["b"]; update_rows="a")))
                elseif req.target == "/legacy"
                    """<tbody data-htmxo-row-update="rows" data-htmxo-update-ids='["row-b"]'><tr id="row-b"><td>b</td><td id="cell-b">legacy-b</td></tr></tbody>"""
                elseif req.target == "/direct"
                    repr("text/html", update("b"))
                elseif req.target == "/control"
                    "live"
                else
                    return HTTP.Response(404)
                end
                HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], response)
            end
            try
                dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=10000 --dump-dom --user-data-dir=$(joinpath(directory, "profile")) http://127.0.0.1:$port/`)
                checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
                @test !isnothing(checks)
                if !isnothing(checks)
                    lines = split(checks[1], '\n')
                    @test length(lines) == 14
                    for line in lines
                        @test endswith(line, ":true")
                    end
                end
            finally
                close(server)
            end
        end
    end
end

@testitem "a row update keeps the open rows, the caret and the running load of what is inside a detail" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using HTMXObjects, HTMXObjects.BrowserChecks, HTTP, Sockets
        import HTMXObjects: h
        asked = Threads.Atomic{Int}(0)
        inner(name, changed) = master_detail_table(["Invoice"], ["$name-x", "$name-y"]; id="inner-$name", key=identity,
            master=k -> (h.td(k),),
            detail=k -> h.p(h.input(; id="kept-$k", hx_preserve=true, value=""), h.input(; id="plain-$k", value="$k text"),
                h.span(changed ? "new" : "old"; id="seen-$k")))
        part(k) = k == "a" ? h.div("Loading"; id="part", hx_preserve=true, hx_get="/part", hx_trigger="load, show") : ""
        rows(changed; kw...) = master_detail_table(["Booking"], ["a", "b"]; id="outer", key=identity,
            master=k -> (h.td(k),), detail=k -> h.div(part(k), inner(k, changed)), kw...)
        lazy(; kw...) = master_detail_table(["Booking"], ["l"]; id="lazy", key=identity,
            master=k -> (h.td(k),), detail_url=k -> "/detail?k=$k", kw...)
        # A refresh that says which rows changed: only `q`, and `p` now stands last.
        stamped(keys, changed; kw...) = master_detail_table(["Row"], keys; id="stamped", key=identity,
            master=k -> (h.td(changed ? "$k new" : "$k old"),), detail=k -> h.input(; id="note-$k"),
            master_attrs=k -> (; data_htmxo_digest=content_digest(k, changed && k == "q")), kw...)
        port = let s = Sockets.listenany(Sockets.localhost, 20000); close(s[2]); Int(s[1]) end
        mktempdir() do dir
            htmxjs = read(only(copy_vendorfiles(dir; packages=(:htmx,), runtime=false)), String)
            page = repr("text/html", h.html(h.head(h.script(HTMXObjects.Raw(htmxjs)), sortable_table_js(), sortable_table_styles()),
                h.body(rows(false), lazy(), stamped(["p", "q", "r"], false))))
            loads = Threads.Atomic{Int}(0)
            server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
                body = if req.target == "/"
                    page
                elseif req.target == "/part"
                    Threads.atomic_add!(asked, 1)
                    sleep(1.5)
                    "Loaded"
                elseif startswith(req.target, "/detail")
                    repr("text/html", inner("l", Threads.atomic_add!(loads, 1) > 0))
                elseif req.target == "/update-a"
                    repr("text/html", rows(true; update_rows="a"))
                elseif req.target == "/update-stamped"
                    repr("text/html", stamped(["q", "r", "p"], true; update_rows=["p", "q", "r"]))
                elseif req.target == "/update-l"
                    repr("text/html", lazy(; update_rows="l"))
                else
                    return HTTP.Response(404)
                end
                HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], body)
            end
            try
                with_browser() do b
                    @test open_page(b, "http://127.0.0.1:$port/"; ready="window.htmx && window.htmxoUpdateRows")
                    toggle(k) = evaluate(b, "document.querySelector('#row-$k [data-htmxo-detail-toggle]').click()")
                    open_rows() = evaluate(b, "[...document.querySelectorAll('tr[id^=detail-]')].filter(d => !d.hidden).map(d => d.id.slice(7)).join(' ')")
                    update(k) = evaluate(b, "fetch('/update-$k').then(r => r.text()).then(t => htmxoUpdateRows(t))")

                    # The part asks while the page loads; two updates arrive before its answer.
                    @test wait_for(b, "document.getElementById('part').classList.contains('htmx-request')")
                    toggle("a"); toggle("a-x")
                    @test open_rows() == "a a-x"
                    evaluate(b, "(f => { f.focus(); f.setSelectionRange(2, 4); })(document.getElementById('plain-a-x'))")
                    update("a")
                    evaluate(b, "htmx.trigger('#part', 'show')")
                    @test open_rows() == "a a-x" && evaluate(b, "document.getElementById('seen-a-x').textContent") == "new"
                    caret(id) = evaluate(b, "document.activeElement.id === '$id' && [document.activeElement.selectionStart, document.activeElement.selectionEnd]")
                    @test caret("plain-a-x") == [2, 4]

                    # What is typed into a kept field stays, and typing goes on where it was.
                    evaluate(b, "document.getElementById('kept-a-x').focus()")
                    type_text(b, "half typed")
                    evaluate(b, "document.activeElement.setSelectionRange(4, 4)")
                    update("a")
                    @test caret("kept-a-x") == [4, 4]
                    type_text(b, "!")
                    @test evaluate(b, "document.getElementById('kept-a-x').value") == "half! typed"
                    @test wait_for(b, "document.getElementById('part').textContent === 'Loaded'") && asked[] == 1
                    # With its answer there, it may ask again.
                    evaluate(b, "htmx.trigger('#part', 'show')")
                    @test timedwait(() -> asked[] == 2, 10) === :ok

                    # A row the reader closed stays closed, another one opens.
                    toggle("a-x"); toggle("a-y")
                    update("a")
                    @test open_rows() == "a a-y"

                    # Rows with the digest on the page stay as they are, in their new place.
                    toggle("p")
                    evaluate(b, "(window.rowP = document.getElementById('row-p'), document.getElementById('note-p').value = 'mine')")
                    update("stamped")
                    @test evaluate(b, "[...document.getElementById('stamped').rows].filter(r => r.id.startsWith('row-')).map(r => r.cells[r.cells.length - 1].textContent.trim()).join(', ')") |> contains("q new")
                    @test evaluate(b, "[...document.getElementById('stamped').rows].map(r => r.id).join(' ')") == "row-q detail-q row-r detail-r row-p detail-p"
                    @test evaluate(b, "rowP === document.getElementById('row-p') && rowP.textContent.includes('p old') && !document.getElementById('detail-p').hidden && document.getElementById('note-p').value === 'mine'")
                    toggle("p")

                    # A detail that loads again opens the row in its table then.
                    toggle("l")
                    @test wait_for(b, "document.getElementById('row-l-y')")
                    toggle("l-y")
                    update("l")
                    @test wait_for(b, "document.getElementById('seen-l-y')?.textContent === 'new'") && open_rows() == "a a-y l l-y"
                end
            finally
                close(server)
            end
        end
    end
end

@testitem "content_digest is equal for equal content only" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    @test content_digest("a", 1) == content_digest("a", 1) != content_digest("a", 2)
    @test content_digest("ab", "c") != content_digest("a", "bc") && content_digest() != content_digest(nothing)
    @test content_digest(h.td("x")) == content_digest("<td>x</td>") != content_digest(h.td("y"))
    # The same in every process: pages rendered by two workers agree.
    @test content_digest("a") == string(0xaf63dc4c8601ec8c; base=36)
end
