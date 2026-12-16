@testitem "hierarchical search reads text once per row browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        table = sortable_table(["Name"], Any[]; searchable=true, id="search-scaling")
        driver = h.script(Raw(raw"""
        window.addEventListener('error', event => {
            const error = document.createElement('pre'); error.id = 'driver-error';
            error.textContent = event.message; document.body.appendChild(error);
        });
        document.addEventListener('DOMContentLoaded', () => {
            const body = document.getElementById('search-scaling');
            const root = body.closest('.htmxo-searchable-table');
            const checks = [], rows = [];
            let reads = 0, count;
            root.addEventListener('htmxo:table-filtered', e => { count = e.detail; });
            const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
            for (let i = 0; i < 1024; i++) {
                const row = document.createElement('tr');
                row.id = 'chain-' + i;
                row.dataset.htmxoParent = i ? 'chain-' + (i - 1) : '';
                row.dataset.htmxoTreeOpen = 'true';
                const cell = row.insertCell();
                const text = i % 2 ? 'beta' : 'alpha';
                cell.appendChild(document.createTextNode(text));
                Object.defineProperty(cell, 'textContent', {get() { reads++; return text; }});
                rows.push(row);
            }
            // A sort or row swap need not leave parents before children.
            rows.slice().reverse().forEach(row => body.appendChild(row));
            htmxoTableSearch(root, '');
            check('empty-query-no-text-reads', reads === 0 && count.shown === rows.length);
            reads = 0;
            htmxoTableSearch(root, 'ALPHA   beta');
            check('cross-ancestor-phrase', rows.every(row => !row.hidden) && count.shown === rows.length);
            check('one-text-read-per-row', reads === rows.length);
            reads = 0;
            htmxoTableSearch(root, 'absent');
            check('no-match', rows.every(row => row.hidden) && count.shown === 0);
            check('no-match-linear-reads', reads === rows.length);
            htmxoTableSearch(root, 'alpha beta');
            root.dataset.htmxoSearchCollapsed = '';
            htmxoFilterTable(root);
            check('collapse-requires-own-phrase', rows.every(row => row.hidden));
            htmxoTableSearch(root, '');
            rows[0].dataset.htmxoTreeOpen = 'false';
            htmxoFilterTable(root);
            check('collapsed-parent', !rows[0].hidden && rows.slice(1).every(row => row.hidden));
            rows[0].dataset.htmxoTreeOpen = 'true';
            reads = 0;
            htmxoTableFilter(root, 'search', (row, ctx) => ctx.text.includes('alpha beta'));
            check('custom-ancestor-text', rows.every(row => !row.hidden) && count.shown === rows.length);
            check('custom-reuses-row-text', reads === rows.length);
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.join('\n'); document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(table, driver; htmx_version=nothing,
            hyperscript_version=nothing, pico_version=nothing, feedback=false,
            compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            HTTP.URI(req.target).path == "/" ?
                HTTP.Response(200, ["Content-Type" => "text/html"], page) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            error = match(r"<pre id=\"driver-error\">(.*?)</pre>"s, dom)
            isnothing(error) || @info "Browser driver error" error=error[1]
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                @test length(lines) == 9
                for line in lines
                    @test endswith(line, ":true")
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "search_text_url stays linear in row count with one batched POST browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, JSON, Sockets
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        req_count = Threads.Atomic{Int}(0)
        key_count = Threads.Atomic{Int}(0)
        table = sortable_table(["Name"], Any[]; searchable=true, search_param=nothing,
            search_text_url="/batch-texts", id="lazy-scaling")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async () => {
            const body = document.getElementById('lazy-scaling');
            const root = body.closest('.htmxo-searchable-table');
            const wait = async (cond, n = 250) => { for (let i = 0; i < n && !cond(); i++) await new Promise(r => setTimeout(r, 20)); return cond(); };
            const checks = [];
            let reads = 0, count;
            root.addEventListener('htmxo:table-filtered', e => { count = e.detail; });
            const check = (name, ok, seen) => checks.push((ok ? name : name + ' ' + JSON.stringify(seen)) + ':' + Boolean(ok));
            for (let i = 0; i < 1024; i++) {
                const row = document.createElement('tr');
                row.id = 'r-' + i;
                row.dataset.htmxoSearchKey = 'k-' + i;
                const cell = row.insertCell();
                const text = 'row-' + i;
                cell.appendChild(document.createTextNode(text));
                Object.defineProperty(cell, 'textContent', {get() { reads++; return text; }});
                body.appendChild(row);
            }
            htmxoTableSearch(root, '');
            await new Promise(r => setTimeout(r, 30));
            check('empty-zero-reads', reads === 0 && count.shown === 1024, [reads, count]);
            reads = 0;
            htmxoTableSearch(root, 'needle-777');
            check('first-pass-linear', reads === 1024 && count.shown === 0, [reads, count]);
            check('matches-after-single-batch', await wait(() => count.shown === 1), count);
            reads = 0;
            htmxoTableSearch(root, 'needle-999');
            check('cached-pass-linear', reads === 1024 && count.shown === 1, [reads, count]);
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.join('\n'); document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(table, driver; htmx_version=nothing,
            hyperscript_version=nothing, pico_version=nothing, feedback=false,
            compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            if path == "/"
                HTTP.Response(200, ["Content-Type" => "text/html"], page)
            elseif path == "/batch-texts"
                ks = JSON.parse(String(req.body))["keys"]
                Threads.atomic_add!(req_count, 1)
                Threads.atomic_add!(key_count, length(ks))
                resp = Dict(string(k) => (k == "k-777" ? "needle-777" : k == "k-999" ? "needle-999" : "") for k in ks)
                HTTP.Response(200, ["Content-Type" => "application/json"], JSON.json(resp))
            else
                HTTP.Response(404)
            end
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=15000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                @test length(lines) == 4
                for line in lines
                    @test endswith(line, ":true")
                end
            end
            @test req_count[] == 1
            @test key_count[] == 1024
        finally
            close(server)
        end
    end
end
