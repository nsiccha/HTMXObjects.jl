# A table keeps its state in the page address, as a tabset keeps its open tab:
# the reader's search (`search_param`, `q.<id>`, a page-wide `q`) and the row a
# link names by its item's key (`#<key>`, `#row-<key>`, `url_anchor_script`),
# which the address follows as the reader opens rows. Live and in a static
# export (snag `table-search-and-0ded5122`).

@testitem "search_param names a table's address parameter, and a wrong one is refused" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    html(x) = repr("text/html", x)
    rows = [h.tr(h.td("a"); id="row-a")]
    attr = "data-htmxo-search-param"
    # The default name (`q.<id>`, `q`) is the runtime's, from the table's id.
    @test !contains(html(sortable_table(["N"], rows; searchable=true, id="t")), attr)
    @test contains(html(sortable_table(["N"], rows; searchable=true, id="t", search_param="issues")), "$attr=\"issues\"")
    @test contains(html(sortable_table(["N"], rows; searchable=true, search_param=nothing)), "$attr=\"\"")
    @test_throws ArgumentError sortable_table(["N"], rows; searchable=true, search_param="")
    @test_throws ArgumentError sortable_table(["N"], rows; searchable=true, search_param=:q)
    # Without a search field there is no query to keep.
    @test_throws ArgumentError sortable_table(["N"], rows; search_param="q")
    md(; kw...) = html(master_detail_table(["N"], ["a", "b"]; key=identity, master=x -> (h.td(x),),
        detail=x -> h.p(x), kw...))
    @test contains(md(searchable=true, search_param="items"), "$attr=\"items\"")
    @test_throws ArgumentError md(search_param="items")
    # A regroupable table writes it once, on its search wrapper.
    grouped = md(searchable=true, search_param="items", id="g",
        groupings=["None" => nothing, "First" => x -> x[1:1]], group_by=["First"])
    @test count(attr, grouped) == 1
    @test contains(html(render_table((name=["x"],); searchable=true, search_param=nothing, download=false)), "$attr=\"\"")
    # The runtimes carry the address halves.
    @test contains(html(sortable_table_js()), "function htmxoSearchToAddress(")
    @test contains(html(master_detail_js()), "function htmxoMdRowOf(")
    @test contains(html(master_detail_js()), "htmxoMdAddress(row, show);")
    @test contains(html(url_anchor_script()), "htmxoMdRowOf(id, root)")
end

@testmodule AddressPages begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    export ISSUES, issue_table, serve_dir, checks_of

    const ISSUES = [(; id="i$n", party) for (n, party) in
                    enumerate(["Acme", "Bakery", "Acme", "Bakery", "Corner", "Acme"])]
    issue_table(; kw...) = master_detail_table(["Party", "Issue"], ISSUES;
        key=x -> x.id, master=x -> (h.td(x.party), h.td(x.id)), detail=x -> h.p("memo " * x.id),
        groupings=["None" => nothing, "Party" => x -> x.party], group_by=["Party"],
        searchable=true, expand_controls=false, id="issues", kw...)

    # A static export served as plain files, as a site host serves one.
    function serve_dir(f, dir)
        types = Dict(".html" => "text/html", ".js" => "text/javascript", ".css" => "text/css",
            ".woff2" => "font/woff2", ".svg" => "image/svg+xml")
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = joinpath(dir, lstrip(HTTP.unescapeuri(HTTP.URI(req.target).path), '/'))
            isfile(path) || return HTTP.Response(404)
            HTTP.Response(200, ["Content-Type" => get(types, splitext(path)[2], "application/octet-stream")], read(path))
        end
        try f(port) finally close(server) end
    end
    checks_of(dom) = let m = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
        isnothing(m) ? nothing : split(m[1], '\n')
    end
end

@testitem "a table's search lives in the page address, in a static export browser" setup=[AddressPages, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        flat(id; kw...) = sortable_table(["Name"], [h.tr(h.td(n); id="row-$id-$n") for n in ("Alpha", "Beta", "Gamma")];
            searchable=true, id, kw...)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', () => setTimeout(async () => {
            const checks = [];
            const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
            const sleep = ms => new Promise(r => setTimeout(r, ms));
            const root = id => document.getElementById(id).closest('.htmxo-searchable-table');
            const field = id => root(id).querySelector('input[type="search"]');
            const count = id => root(id).querySelector('[data-htmxo-table-count]').textContent;
            const type = (id, v) => { const i = field(id); i.value = v; i.dispatchEvent(new Event('input', {bubbles: true})); };
            const commit = id => field(id).dispatchEvent(new Event('change', {bubbles: true}));
            const params = () => new URLSearchParams(location.search);
            const entries = history.length;
            try {
                if (params().get('case') === 'open') {
                    // The table's own parameter, the page-wide `q` for a table
                    // without one, and nothing for a table kept out.
                    check('own ' + field('issues').value, field('issues').value === 'bakery' && count('issues') === '2 of 6 rows match');
                    check('page-wide ' + field('other').value, field('other').value === 'gamma' && count('other') === '1 of 3 rows match');
                    check('kept-out', field('off').value === '' && count('off') === '3 of 3 rows match');
                    // The address follows once the typing pauses.
                    type('other', 'al');
                    type('other', 'alpha');
                    const early = location.search;
                    await sleep(500);
                    check('typed ' + location.search, early === location.search.replace(/&?q\.other=alpha/, '') &&
                        params().get('q.other') === 'alpha' && params().get('q.issues') === 'bakery' && params().get('q') === 'gamma');
                    // Cleared under a page-wide `q`, a table keeps its empty value;
                    // committing the field writes at once.
                    type('issues', '');
                    commit('issues');
                    await sleep(0);
                    check('cleared ' + location.search, params().has('q.issues') && params().get('q.issues') === '');
                    const before = location.search;
                    type('off', 'beta');
                    commit('off');
                    htmxoTableSearch('#other', 'beta');
                    await sleep(500);
                    check('kept-out-and-script-write-nothing', location.search === before && field('other').value === 'beta');
                } else {
                    check('empty', field('issues').value === '' && field('other').value === '');
                    type('issues', 'acme corp');
                    commit('issues');
                    await sleep(0);
                    check('typed ' + location.search, params().get('q.issues') === 'acme corp' && !params().has('q'));
                    type('issues', '   ');
                    await sleep(500);
                    check('cleared ' + location.search, !params().has('q.issues') && params().get('case') === 'plain');
                }
                check('no-history-entry', history.length === entries);
            } catch (e) { check('threw ' + e, false); }
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.join('\n');
            document.body.appendChild(result);
        }, 200));
        """))
        page = htmx(h.main(issue_table(), flat("other"), flat("off"; search_param=nothing), driver); assets="vendor")
        mktempdir() do dir
            copy_vendorfiles(joinpath(dir, "vendor"))
            write(joinpath(dir, "page.html"), repr("text/html", static_transform(page, StaticExport())))
            serve_dir(dir) do port
                for (query, n) in [("?case=open&q.issues=bakery&q=gamma", 7), ("?case=plain", 4)]
                    dom = mktempdir() do profile
                        dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/page.html$query`)
                    end
                    lines = checks_of(dom)
                    @test !isnothing(lines)
                    if !isnothing(lines)
                        for line in lines
                            @test endswith(line, ":true")
                        end
                        @test length(lines) == n
                    end
                end
            end
        end
    end
end

@testitem "a link reaches a table row by its key in any grouping, and the address follows the open row browser" setup=[AddressPages, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        flat = master_detail_table(["Name"], ["f1", "f2"]; key=identity, master=x -> (h.td(x),),
            detail=x -> h.p("flat " * x), searchable=true, id="flat")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', () => setTimeout(() => {
            const checks = [];
            const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
            const leaf = key => document.querySelector('tr[data-htmxo-leaf="' + key + '"]');
            const detailOf = row => document.getElementById('detail-' + row.id.slice(4));
            const open = row => row && !row.hidden && row.getBoundingClientRect().height > 0 && !detailOf(row).hidden;
            // Just below the table's sticky line and header.
            const landed = row => {
                const head = row.closest('table').tHead.getBoundingClientRect();
                return scrollY > 0 && Math.abs(row.getBoundingClientRect().top - head.bottom) < 3;
            };
            const params = new URLSearchParams(location.search);
            const entries = history.length;
            const finish = () => {
                const result = document.createElement('pre'); result.id = 'checks';
                result.textContent = checks.join('\n');
                document.body.appendChild(result);
            };
            try {
                const c = params.get('case');
                if (c === 'grouped') {
                    const row = leaf('i4'), grouped = row.id;
                    check('row-open', open(row) && document.getElementById(row.dataset.htmxoParent).dataset.htmxoTreeOpen === 'true');
                    check('landed ' + Math.round(row.getBoundingClientRect().top), landed(row));
                    check('others-closed', detailOf(leaf('i2')).hidden && leaf('i1').hidden);
                    // In another grouping the same link names the item's new row.
                    htmxoGroupRequest(document.querySelector('.htmxo-group-pills'), [], null);
                    const moved = htmxoMdRowOf(location.hash.slice(1));
                    // A leaf keeps one element in every grouping; its id changes.
                    check('regrouped ' + (moved && moved.id), moved && moved.id !== grouped &&
                        (moved.dataset.htmxoLeaf || moved.id.slice(4)) === 'i4');
                } else if (c === 'flat') {
                    const row = document.getElementById('row-f2');
                    check('row-open', open(row));
                    check('landed', landed(row));
                    check('other-closed', detailOf(document.getElementById('row-f1')).hidden);
                } else if (c === 'follow') {
                    const groupOf = key => document.getElementById(leaf(key).dataset.htmxoParent);
                    groupOf('i2').querySelector('[data-htmxo-tree-toggle]').click();
                    const control = key => leaf(key).querySelector('[data-htmxo-detail-toggle]');
                    control('i2').click();
                    check('opened ' + location.hash, location.hash === '#i2' && params.get('case') === 'follow');
                    control('i4').click();
                    check('next ' + location.hash, location.hash === '#i4');
                    // Closing a row the address does not name leaves it.
                    control('i2').click();
                    check('other-closed ' + location.hash, location.hash === '#i4');
                    control('i4').click();
                    check('closed ' + location.hash, location.hash === '' && location.search === '?case=follow');
                    // A key that is another element's id is written as `#row-<key>`.
                    groupOf('i5').querySelector('[data-htmxo-tree-toggle]').click();
                    control('i5').click();
                    check('row-prefix ' + location.hash, location.hash === '#row-i5');
                    document.getElementById('row-f1').querySelector('[data-htmxo-detail-toggle]').click();
                    check('flat ' + location.hash, location.hash === '#f1');
                    check('no-history-entry', history.length === entries);
                } else if (c === 'reload') {
                    if (sessionStorage.getItem('reloaded') !== '1') {
                        sessionStorage.setItem('reloaded', '1');
                        location.reload();
                        return;
                    }
                    const nav = performance.getEntriesByType('navigation')[0];
                    check('reloaded', nav.type === 'reload');
                    check('row-open', open(leaf('i4')));
                } else {
                    // The section headed `i5`: an element of that id wins.
                    check('element-wins', Math.abs(document.getElementById('i5').getBoundingClientRect().top) < 2 &&
                        detailOf(leaf('i5')).hidden);
                }
            } catch (e) { check('threw ' + e, false); }
            finish();
        }, 300));
        """))
        page = htmx(h.main(h.div(style="height: 1500px"), h.h2("Corner"; id="i5"), issue_table(),
            h.div(style="height: 1500px"), flat, h.div(style="height: 3000px"), driver); assets="vendor")
        mktempdir() do dir
            copy_vendorfiles(joinpath(dir, "vendor"))
            write(joinpath(dir, "page.html"), repr("text/html", static_transform(page, StaticExport())))
            serve_dir(dir) do port
                for (address, n) in [("?case=grouped#i4", 4), ("?case=grouped#row-i4", 4), ("?case=flat#f2", 3),
                                     ("?case=follow", 7), ("?case=reload#i4", 2), ("?case=element#i5", 1)]
                    dom = mktempdir() do profile
                        dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=8000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/page.html$address`)
                    end
                    lines = checks_of(dom)
                    @test !isnothing(lines)
                    if !isnothing(lines)
                        for line in lines
                            @test endswith(line, ":true")
                        end
                        @test length(lines) == n
                    end
                end
            end
        end
    end
end

# A link followed on a page that is already open changes only the `#`: the
# page does not load again, so the row it names must be reached on the change
# (snag `row-links-and-an-605cf05b`).
@testitem "a link followed on the open page reaches a row as a fresh navigation does browser" setup=[AddressPages, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        # Closed details holding an element with an id of its own.
        flat = master_detail_table(["Name"], ["f1", "f2"]; key=identity, master=x -> (h.td(x),),
            detail=x -> h.p("flat " * x; id="memo-" * x), id="flat")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', () => setTimeout(async () => {
            const checks = [];
            const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
            const sleep = ms => new Promise(r => setTimeout(r, ms));
            const leaf = key => document.querySelector('tr[data-htmxo-leaf="' + key + '"]');
            const detailOf = row => document.getElementById('detail-' + row.id.slice(4));
            const open = row => row && !row.hidden && row.getBoundingClientRect().height > 0 && !detailOf(row).hidden;
            // Just below the table's sticky line and header.
            const landed = row => {
                const head = row.closest('table').tHead.getBoundingClientRect();
                return scrollY > 0 && Math.abs(row.getBoundingClientRect().top - head.bottom) < 3;
            };
            const top = el => Math.round(el.getBoundingClientRect().top);
            try {
                const entries = history.length;
                // A link on the page, to a leaf of a closed group.
                document.getElementById('to-i4').click();
                await sleep(300);
                check('link ' + location.hash + ' ' + top(leaf('i4')), open(leaf('i4')) && landed(leaf('i4')));
                check('new-entry', history.length === entries + 1);
                // A script that sets the address.
                location.hash = 'i2';
                await sleep(300);
                check('hash ' + top(leaf('i2')), open(leaf('i2')) && landed(leaf('i2')));
                // A link to the address the page already has fires no hashchange.
                scrollTo(0, 0);
                await sleep(100);
                document.getElementById('to-i2').click();
                await sleep(300);
                check('same-address ' + top(leaf('i2')), location.hash === '#i2' && landed(leaf('i2')));
                // Back keeps the position the browser restores; what holds the
                // row opens again.
                document.getElementById(leaf('i2').dataset.htmxoParent).querySelector('[data-htmxo-tree-toggle]').click();
                check('collapsed', leaf('i2').hidden && location.hash === '#i2');
                scrollTo(0, 0);
                await sleep(100);
                // An element inside a closed detail.
                location.hash = 'memo-f1';
                await sleep(300);
                // At the top of the window, as after a fresh navigation.
                const memo = document.getElementById('memo-f1'), r = memo.getBoundingClientRect();
                check('element top=' + r.top.toFixed(1) + ' height=' + r.height.toFixed(1),
                    r.height > 0 && Math.abs(r.top) < 2 && scrollY > 0);
                history.back();
                for (let n = 0; n < 50 && location.hash !== '#i2'; n++) await sleep(20);
                await sleep(300);
                check('back ' + location.hash + ' ' + Math.round(scrollY), location.hash === '#i2' &&
                    open(leaf('i2')) && !landed(leaf('i2')));
            } catch (e) { check('threw ' + e, false); }
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.join('\n');
            document.body.appendChild(result);
        }, 300));
        """))
        page = htmx(h.main(h.p(h.a("Issue 4"; href="#i4", id="to-i4"), " ", h.a("Issue 2"; href="#i2", id="to-i2")),
            h.div(style="height: 1500px"), issue_table(), h.div(style="height: 1500px"), flat,
            h.div(style="height: 3000px"), driver); assets="vendor")
        mktempdir() do dir
            copy_vendorfiles(joinpath(dir, "vendor"))
            write(joinpath(dir, "page.html"), repr("text/html", static_transform(page, StaticExport())))
            serve_dir(dir) do port
                dom = mktempdir() do profile
                    dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=10000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/page.html`)
                end
                lines = checks_of(dom)
                @test !isnothing(lines)
                if !isnothing(lines)
                    for line in lines
                        @test endswith(line, ":true")
                    end
                    @test length(lines) == 7
                end
            end
        end
    end
end

@testitem "a link to a row of a group that loads its rows on demand loads them and lands browser" setup=[AddressPages, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        # Acme's three issues load on the group's first expand.
        table(rows=nothing) = issue_table(group_rows=rows,
            group_rows_url=(k, ms) -> length(ms) > 2 ? "/rows?key=$(HTTP.escapeuri(k))" : nothing)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async () => {
            const checks = [];
            const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
            const wait = async cond => { for (let n = 0; n < 200 && !cond(); n++) await new Promise(r => setTimeout(r, 20)); return cond(); };
            const leaf = key => document.querySelector('tr[data-htmxo-leaf="' + key + '"]');
            try {
                // A page opened without the `#` that a script then sets.
                if (!location.hash) location.hash = 'i3';
                check('loaded', await wait(() => leaf('i3') && !document.getElementById('detail-' + leaf('i3').id.slice(4)).hidden));
                await new Promise(r => setTimeout(r, 300));
                const row = leaf('i3'), head = row.closest('table').tHead.getBoundingClientRect();
                check('landed ' + Math.round(row.getBoundingClientRect().top), scrollY > 0 &&
                    Math.abs(row.getBoundingClientRect().top - head.bottom) < 3);
            } catch (e) { check('threw ' + e, false); }
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(h.div(style="height: 1500px"), table(), h.div(style="height: 3000px"), driver);
            assets=:vendor, hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        vendorfiles()
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            uri.path == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], page)
            uri.path == "/rows" && return HTTP.Response(200, ["Content-Type" => "text/html"],
                repr("text/html", table(HTTP.queryparams(uri)["key"])))
            startswith(uri.path, "/vendor/") && return dispatch(:GET, req.target; headers=collect(req.headers))
            HTTP.Response(404)
        end
        try
            for url in ["http://127.0.0.1:$port/#i3", "http://127.0.0.1:$port/?later"]
                dom = mktempdir() do profile
                    dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=8000 --dump-dom --user-data-dir=$profile $url`)
                end
                lines = checks_of(dom)
                @test !isnothing(lines)
                if !isnothing(lines)
                    for line in lines
                        @test endswith(line, ":true")
                    end
                    @test length(lines) == 2
                end
            end
        finally
            close(server)
        end
    end
end

# Groups whose rows load on demand, one inside another: the row is reached once
# every group around it has loaded, by a link and by `htmxoReveal`, which can
# also name the table (snag `htmxoreveal-cann-7bdf6a41`).
@testitem "a link and htmxoReveal load the groups around a row, one inside another browser" setup=[AddressPages, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        items = [(; id="n1", stage="Todo", kind="Invoice"), (; id="n2", stage="Todo", kind="Receipt"),
                 (; id="n3", stage="Done", kind="Invoice"), (; id="n4", stage="Done", kind="Receipt"),
                 (; id="n5", stage="Held", kind="Invoice"), (; id="n6", stage="Late", kind="Invoice")]
        table(id, route, items, group_by; kw...) = master_detail_table(["Document"], items; key=x -> x.id,
            master=x -> (h.td(x.id),), detail=x -> h.p("$id $(x.id)"),
            groupings=["Stage" => x -> x.stage, "Kind" => x -> x.kind], group_by,
            group_rows_url=(k, ms) -> "/$route?key=$(HTTP.escapeuri(k))", id, kw...)
        # `other` comes first on the page and holds `n3` too.
        other(; kw...) = table("other", "other", [(; id="n3", stage="Done", kind="Invoice"),
            (; id="o1", stage="Todo", kind="Invoice")], ["Stage"]; kw...)
        nest(; kw...) = table("nest", "nest", items, ["Stage", "Kind"]; kw...)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async () => {
            const checks = [];
            const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
            const sleep = ms => new Promise(r => setTimeout(r, ms));
            const wait = async cond => { for (let n = 0; n < 200 && !cond(); n++) await sleep(20); return cond(); };
            const leaf = (key, table) => document.querySelector('#' + (table || 'nest') + ' tr[data-htmxo-leaf="' + key + '"]');
            const shown = row => row && !row.hidden && row.getBoundingClientRect().height > 0;
            const open = row => shown(row) && !row.nextElementSibling.hidden;
            const landed = row => {
                const head = row.closest('table').tHead.getBoundingClientRect();
                return scrollY > 0 && Math.abs(row.getBoundingClientRect().top - head.bottom) < 3;
            };
            const group = path => document.getElementById('row-nest--group--' + path);
            const unloaded = path => group(path) && 'htmxoLazyRows' in group(path).dataset && !group(path).hasAttribute('aria-busy');
            const untouched = () => !document.querySelector('#other tr[data-htmxo-leaf]');
            try {
                if (location.hash === '#n4') {
                    check('row-open', await wait(() => open(leaf('n4'))));
                    await sleep(300);
                    check('landed ' + Math.round(leaf('n4').getBoundingClientRect().top), landed(leaf('n4')));
                    check('only-its-groups', unloaded('Todo') && unloaded('Done--Invoice'));
                } else if (location.hash === '#n6') {
                    check('outer-loads', await wait(() => group('Late--Invoice')));
                    await sleep(500);
                    check('inner-stays-unloaded', unloaded('Late--Invoice') && !leaf('n6'));
                } else {
                    const nest = { within: '#nest' };
                    check('nowhere', htmxoReveal('nowhere', nest) === null);
                    check('other-table-only', htmxoReveal('o1', nest) === null && untouched());
                    // Two groups load on the way to the row of the table named.
                    const waiting = htmxoReveal('n3', { within: '#nest', address: true });
                    check('promise', waiting instanceof Promise && !leaf('n3'));
                    const row = await waiting;
                    check('row', row && row === leaf('n3') && open(row));
                    check('landed ' + Math.round(row.getBoundingClientRect().top), landed(row));
                    check('address ' + location.hash, location.hash === '#n3');
                    check('only-its-groups', unloaded('Todo') && unloaded('Done--Receipt') && untouched());
                    // On the page now, so it is returned at once.
                    check('at-once', htmxoReveal('n3', nest) === row);
                    // Without `within`, a row on the page comes before one to load.
                    check('whole-page', htmxoReveal('n3', { open: false }) === row && untouched());
                    // A failed load, of the outer and of the inner group.
                    check('outer-fails', await htmxoReveal('n5', nest) === null && unloaded('Held'));
                    check('inner-fails', await htmxoReveal('n6', nest) === null && unloaded('Late--Invoice'));
                    // The reader scrolls while the rows load.
                    scrollTo(0, 0);
                    const read = htmxoReveal('n4', { within: '#nest', open: false });
                    window.dispatchEvent(new WheelEvent('wheel'));
                    const quiet = await read;
                    check('reader-keeps-place', quiet === leaf('n4') && shown(quiet) && !open(quiet) && scrollY === 0);
                    // A later call takes the address and the scroll.
                    history.replaceState(null, '', location.pathname + location.search);
                    const early = htmxoReveal('n1', { within: '#nest', address: true });
                    htmxoReveal('n4', { within: '#nest', address: true });
                    check('early-opens', open(await early));
                    check('later-wins ' + location.hash, location.hash === '#n4' && !landed(leaf('n1')));
                    // An address that changed meanwhile stays.
                    const slow = htmxoReveal('n2', { within: '#nest', address: true, scroll: false });
                    history.replaceState(null, '', '#elsewhere');
                    check('address-stays', open(await slow) && location.hash === '#elsewhere');
                    // The other table, whose group has not loaded.
                    check('other-table', open(await htmxoReveal('n3', { within: '#other' })) && open(leaf('n3', 'other')));
                }
            } catch (e) { check('threw ' + e, false); }
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(h.div(style="height: 1500px"), other(), nest(), h.div(style="height: 3000px"), driver);
            assets=:vendor, hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        vendorfiles()
        failed = Channel{String}(100)
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            html(x) = HTTP.Response(200, ["Content-Type" => "text/html"], x)
            uri.path == "/" && return html(page)
            if uri.path in ("/nest", "/other")
                key = HTTP.queryparams(uri)["key"]
                if contains(key, "Held") || contains(key, "Late") && contains(key, "Invoice")
                    put!(failed, key)
                    return HTTP.Response(500)
                end
                return html(repr("text/html", (uri.path == "/nest" ? nest : other)(; group_rows=key)))
            end
            startswith(uri.path, "/vendor/") && return dispatch(:GET, req.target; headers=collect(req.headers))
            HTTP.Response(404)
        end
        try
            # A group whose load fails is asked for once.
            for (url, n, fails) in [("/#n4", 3, 0), ("/#n6", 2, 1), ("/?script", 16, 2)]
                dom = mktempdir() do profile
                    dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=8000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port$url`)
                end
                lines = checks_of(dom)
                @test !isnothing(lines)
                if !isnothing(lines)
                    @test filter(!endswith(":true"), lines) == []
                    @test length(lines) == n
                end
                @test Base.n_avail(failed) == fails
                while isready(failed); take!(failed); end
            end
        finally
            close(server)
        end
    end
end
