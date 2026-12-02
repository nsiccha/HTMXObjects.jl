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
