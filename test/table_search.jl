@testitem "sortable_table searchable renders the shared search scaffold" tags=[:unit] begin
    using HTMXObjects, Tables
    import HTMXObjects: to_markdown_string
    rows = [h.tr(h.td("Alpha"), h.td("1"); id="row-a"), h.tr(h.td("detail"); id="detail-a"),
            h.tr(h.td("Beta"), h.td("2"); id="row-b", data_htmxo_search="beta extra"),
            h.tr(h.td("Gamma"), h.td("3"); hidden=true)]
    html = repr("text/html", sortable_table(["Name", "N"], rows; searchable=true, id="t"))
    @test contains(html, "class=\"htmxo-searchable-table\"")
    @test contains(html, "type=\"search\"")
    @test contains(html, "aria-label=\"Search\"")
    # Detail companions are not counted; a row rendered hidden is not shown.
    @test contains(html, "<small data-htmxo-table-count=\"\" role=\"status\" aria-live=\"polite\">2 of 3 rows match</small>")
    @test contains(html, "No matching rows")
    @test contains(html, "data-htmxo-search=\"beta extra\"")
    # The count is the live region; the empty state is not a second one.
    @test count("role=\"status\"", html) == 1
    md = to_markdown_string(sortable_table(["Name", "N"], rows[[1, 3]]; searchable=true))
    @test startswith(md, "| Name | N |\n| --- | --- |\n")
    @test !contains(md, "Search") && !contains(md, "rows match") && !contains(md, "No matching rows")
    # Off by default: no scaffold.
    @test !contains(repr("text/html", sortable_table(["Name"], rows[1:1])), "htmxo-searchable-table")
    # The search wraps the captioned/downloadable frame, not the bare table.
    framed = repr("text/html", sortable_table(["Name"], rows[1:1]; searchable=true, download=true))
    @test findfirst("type=\"search\"", framed)[1] < findfirst("<figure", framed)[1]
    # render_table forwards `searchable` and stamps `search_text(row)`.
    rt = repr("text/html", render_table((name=["x", "y"], n=[1, 2]); download=false,
        searchable=true, search_text=row -> "item $(row.name)"))
    @test contains(rt, "data-htmxo-search=\"item x\"") && contains(rt, "2 of 2 rows match")
end

@testitem "master_detail_table search shares the count" tags=[:unit] begin
    using HTMXObjects
    leaf(k) = (; key=k, children=())
    roots = [(; key="g", children=(leaf("l1"), leaf("l2"))), leaf("solo")]
    tree(; kw...) = repr("text/html", master_detail_table(["Name"], roots;
        key=x -> x.key, master=x -> (h.td(x.key),), children=x -> x.children,
        detail_url=x -> "/d/$(x.key)", kw...))
    # The count is of items: collapsed children are hidden, but still counted,
    # and the line says how many of them sit in collapsed groups.
    @test contains(tree(searchable=true), ">4 of 4 rows match · 2 in collapsed groups<")
    @test contains(tree(searchable=true, initially_open=true), ">4 of 4 rows match<")
    @test contains(tree(searchable=true, texts=table_texts(:de)), ">4 von 4 Zeilen gefunden · 2 in eingeklappten Gruppen<")
    # Without `searchable`, a hierarchy keeps a hidden scaffold for its toggles.
    @test contains(tree(), "<label hidden")
    flat = repr("text/html", master_detail_table(["Name"], ["a", "b", "c"];
        key=identity, master=x -> (h.td(x),), detail=x -> h.p(x), searchable=true))
    @test contains(flat, "3 of 3 rows match")
end

@testitem "sortable_table search browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        items = [("zeta", "Zeta Corp", "Unassigned", 30), ("alpha", "Alpha GmbH", "Rent", 10),
                 ("beta", "Beta Ltd", "Unassigned", 20), ("gamma", "Gamma AG", "Travel", 5)]
        rows = Any[]
        for (k, name, tac, n) in items
            push!(rows, h.tr(h.td(name), h.td(tac), h.td(string(n)); id="row-$k", data_tac=tac,
                onclick="this.nextElementSibling.hidden = !this.nextElementSibling.hidden"))
            push!(rows, h.tr(h.td(h.p("detail $k"); colspan=3); id="detail-$k", hidden=true))
        end
        push!(rows, h.tr(h.td("Delta"), h.td("Rent"), h.td("1"); data_htmxo_search="hidden-keyword"))
        flat = sortable_table(["Name", "TAC", "N"], rows; searchable=true, id="flat")
        md = master_detail_table(["Name"], ["Red", "Green", "Blue"];
            key=x -> "md-$x", master=x -> (h.td(x),), detail=x -> h.p(x), searchable=true, id="md")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', function() {
            const checks = [];
            const check = (name, ok) => checks.push([name, Boolean(ok)]);
            const tbody = document.getElementById('flat');
            const root = tbody.closest('.htmxo-searchable-table');
            const input = root.querySelector('input[type="search"]');
            const count = () => root.querySelector('[data-htmxo-table-count]').textContent;
            const row = k => document.getElementById('row-' + k);
            const filter = v => { input.value = v; input.dispatchEvent(new Event('input', {bubbles: true})); };
            const shown = () => Array.from(tbody.rows).filter(r => !r.hidden && !r.id.startsWith('detail-'));
            const events = [];
            document.addEventListener('htmxo:table-filtered', e => events.push(e.detail));
            check('initial-count', count() === '5 of 5 rows match');
            row('beta').click();
            check('detail-open', !document.getElementById('detail-beta').hidden);
            filter('  ALPHA   gmbh ');
            check('phrase-match', shown().length === 1 && !row('alpha').hidden && row('zeta').hidden);
            check('count-updates', count() === '1 of 5 rows match');
            check('detail-hides-with-master', document.getElementById('detail-beta').hidden);
            check('empty-hidden', root.querySelector('[data-htmxo-table-empty]').hidden);
            filter('hidden-keyword');
            check('search-attribute', shown().length === 1 && shown()[0].cells[0].textContent === 'Delta');
            filter('nothing-matches');
            check('empty-state', !root.querySelector('[data-htmxo-table-empty]').hidden && count() === '0 of 5 rows match');
            filter('unassigned');
            const header = tbody.closest('table').tHead.rows[0].cells[2];
            header.querySelector('.htmxo-sort-control').click();
            const order = Array.from(tbody.rows).map(r => r.id).filter(Boolean).join(',');
            check('sort-keeps-pairs', order === 'row-gamma,detail-gamma,row-alpha,detail-alpha,row-beta,detail-beta,row-zeta,detail-zeta');
            check('sort-keeps-filter', count() === '2 of 5 rows match' && shown().length === 2 && row('alpha').hidden);
            filter('');
            check('clear-restores-detail', !document.getElementById('detail-beta').hidden);
            // App predicates compose with the phrase search.
            htmxoTableFilter(tbody, 'unassigned', r => r.dataset.tac === 'Unassigned');
            check('predicate', shown().length === 2 && !row('zeta').hidden && !row('beta').hidden);
            filter('beta');
            check('predicate-and-phrase', shown().length === 1 && !row('beta').hidden);
            filter('');
            const last = events[events.length - 1];
            check('event-detail', last.shown === 2 && last.total === 5 && last.query === '' && last.hiddenBy.unassigned === 3);
            // A listener's notes ride the count line.
            const note = e => { const n = e.detail.hiddenBy.unassigned; if (n) e.detail.notes.push(n + ' categorized hidden'); };
            document.addEventListener('htmxo:table-filtered', note);
            htmxoFilterTable(input);
            check('notes', count() === '2 of 5 rows match · 3 categorized hidden');
            document.removeEventListener('htmxo:table-filtered', note);
            htmxoTableFilter('#flat', 'unassigned', null);
            check('predicate-removed', shown().length === 5 && count() === '5 of 5 rows match');
            // Every caller-chosen name counts rejected items, including names
            // inherited by an ordinary JavaScript object.
            for (const name of ['constructor', 'toString', 'hasOwnProperty', '__proto__']) {
                const namedNote = e => {
                    const n = e.detail.hiddenBy[name];
                    if (n) e.detail.notes.push(n + ' hidden by ' + name);
                };
                document.addEventListener('htmxo:table-filtered', namedNote);
                htmxoTableFilter(root, name, r => r.dataset.tac === 'Unassigned');
                const detail = events[events.length - 1];
                check(name + '-count', detail.shown === 2 && detail.total === 5 &&
                    JSON.stringify(Object.entries(detail.hiddenBy)) === JSON.stringify([[name, 3]]));
                check(name + '-note', count() === '2 of 5 rows match · 3 hidden by ' + name);
                htmxoTableFilter(root, name, null);
                check(name + '-removed', shown().length === 5 && count() === '5 of 5 rows match' &&
                    events[events.length - 1].hiddenBy[name] === undefined);
                document.removeEventListener('htmxo:table-filtered', namedNote);
            }
            // Registering 'search' replaces the phrase match, e.g. a regex mode.
            htmxoTableFilter(root, 'search', (r, ctx) => !ctx.input || new RegExp(ctx.input, 'i').test(ctx.text));
            filter('^(zeta|gamma)\\b');
            check('replace-search', shown().length === 2 && !row('zeta').hidden && !row('gamma').hidden);
            check('replace-hidden-by', events[events.length - 1].hiddenBy.search === 3);
            htmxoTableFilter(root, 'search', null);
            filter('zeta');
            check('restored-phrase', shown().length === 1);
            filter('');
            // master_detail_table shares the same scaffold and count.
            const mdRoot = document.getElementById('md').closest('.htmxo-searchable-table');
            const mdInput = mdRoot.querySelector('input[type="search"]');
            mdInput.value = 're'; mdInput.dispatchEvent(new Event('input'));
            check('md-count', mdRoot.querySelector('[data-htmxo-table-count]').textContent === '2 of 3 rows match');
            check('md-label-name', mdInput.labels[0].textContent.startsWith('Search') && mdInput.getAttribute('aria-label') === 'Search');
            let threw = false;
            try { htmxoTableFilter('#no-such-table', 'x', () => true); } catch (_) { threw = true; }
            check('missing-target-throws', threw);
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(flat, md, driver;
            extra_head=(sortable_table_js(), sortable_table_styles()), pico_version=nothing,
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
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
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                end
                @test count(==('\n'), checks[1]) + 1 == 34
            end
        finally
            close(server)
        end
    end
end

@testitem "a German table's search finds a minus sign from a typed hyphen browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        de = table_texts(:de)
        # German writes a negative number with the minus sign U+2212; a reader
        # types the hyphen-minus, and either finds the other.
        german = sortable_table(["Name", "Wert"], [
            h.tr(h.td("Neg"), number_cell(-0.42; texts=de); id="row-neg"),
            h.tr(h.td("Pos"), number_cell(0.42; texts=de); id="row-pos"),
            h.tr(h.td("Band"), interval_cell(-0.12, -0.30, 0.05; texts=de); id="row-band")]; searchable=true, id="de", texts=de)
        english = sortable_table(["Name", "Value"], [
            h.tr(h.td("Neg"), number_cell(-1.5); id="row-en-neg"),
            h.tr(h.td("Pos"), number_cell(1.5); id="row-en-pos")]; searchable=true, id="en")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', function() {
            const checks = [];
            const check = (name, ok) => checks.push([name, Boolean(ok)]);
            const table = id => document.getElementById(id);
            const input = id => table(id).closest('.htmxo-searchable-table').querySelector('input[type="search"]');
            const filter = (id, v) => { const i = input(id); i.value = v; i.dispatchEvent(new Event('input', {bubbles: true})); };
            const shown = id => Array.from(table(id).rows).filter(r => !r.hidden).map(r => r.id).join(',');
            check('german-text', document.getElementById('row-neg').cells[1].textContent === '−0,42' &&
                document.getElementById('row-band').cells[1].textContent === '−0,12 (−0,30 bis 0,05)');
            filter('de', '-0,42');
            check('hyphen-finds-minus', shown('de') === 'row-neg');
            filter('de', '−0,42');
            check('minus-finds-minus', shown('de') === 'row-neg');
            filter('de', '-0,30 bis');
            check('hyphen-finds-interval', shown('de') === 'row-band');
            filter('de', '0,42');
            check('unsigned-finds-both', shown('de') === 'row-neg,row-pos');
            filter('en', '−1.5');
            check('minus-finds-hyphen', shown('en') === 'row-en-neg');
            filter('en', '-1.5');
            check('hyphen-finds-hyphen', shown('en') === 'row-en-neg');
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(german, english, driver;
            extra_head=(sortable_table_js(), sortable_table_styles()), pico_version=nothing,
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            HTTP.URI(req.target).path == "/" ?
                HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                end
                @test count(==('\n'), checks[1]) + 1 == 7
            end
        finally
            close(server)
        end
    end
end

@testitem "table search survives a re-render browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        recs = [("rewe", "REWE Markt", "Groceries"), ("aldi", "ALDI Süd", "Groceries"),
                ("db", "Deutsche Bahn", "Travel"), ("ikea", "IKEA", "Home")]
        row(k, name, cat) = h.tr(h.td(name), h.td(cat); id="row-$k", data_htmxo_select_key=k, data_cat=cat)
        rules(; script=nothing) = h.div(; id="rules-panel")(
            sortable_table(["Name", "Category"], [row(r...) for r in recs];
                id="rules", searchable=true, selectable="selected_rules"),
            (isnothing(script) ? () : (h.script(Raw(script)),))...)
        anon() = h.div(; id="anon-panel")(sortable_table(["Name", "Category"], [row("a" * r[1], r[2], r[3]) for r in recs]; searchable=true))
        tree() = master_detail_table(["Name"], ["Groceries", "Travel"]; key=x -> "g-$x",
            master=x -> (h.td(x),), children=x -> x == "Groceries" ? ["REWE", "ALDI"] : x == "Travel" ? ["DB"] : String[],
            searchable=true, id="tree")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
            const checks = [];
            const check = (name, ok) => checks.push([name, Boolean(ok)]);
            const wait = async cond => { for (let n = 0; n < 200 && !cond(); n++) await new Promise(r => setTimeout(r, 20)); return cond(); };
            const root = id => document.getElementById(id).closest('.htmxo-searchable-table');
            const input = id => root(id).querySelector('input[type="search"]');
            const count = id => root(id).querySelector('[data-htmxo-table-count]').textContent;
            const shown = id => Array.from(document.getElementById(id).rows).filter(r => !r.hidden).map(r => r.id).join(',');
            const type = (id, v) => { input(id).value = v; input(id).dispatchEvent(new Event('input', {bubbles: true})); };
            const rerender = async (url, target, id) => {
                const old = document.getElementById(id);
                htmx.ajax('GET', url, {target, swap: 'outerHTML'});
                await wait(() => document.getElementById(id) && document.getElementById(id) !== old);
                await new Promise(r => setTimeout(r, 50));
            };
            // The user's query survives the re-render, as the selection does.
            type('rules', 'rewe');
            htmxoSelectRows('#rules', ['rewe', 'db']);
            check('typed', shown('rules') === 'row-rewe' && count('rules') === '1 of 4 rows match');
            await rerender('/rules', '#rules-panel', 'rules');
            check('query-restored', input('rules').value === 'rewe');
            check('filter-reapplied', shown('rules') === 'row-rewe' && count('rules') === '1 of 4 rows match');
            check('selection-with-filter', htmxoSelectedKeys('#rules').join(',') === 'rewe,db' &&
                root('rules').closest('[data-htmxo-select]').querySelector('[data-htmxo-selection-count]').textContent === '2 selected (1 hidden by the filter)');
            // An app predicate registered outside the swapped region survives too.
            type('rules', '');
            htmxoTableFilter('#rules', 'cat', r => r.dataset.cat === 'Groceries');
            check('predicate', shown('rules') === 'row-rewe,row-aldi');
            await rerender('/rules', '#rules-panel', 'rules');
            check('predicate-restored', input('rules').value === '' && shown('rules') === 'row-rewe,row-aldi' && count('rules') === '2 of 4 rows match');
            // Content that registers the same name when swapped in replaces it.
            await rerender('/rules?script=1', '#rules-panel', 'rules');
            check('reregister-replaces', shown('rules') === 'row-db');
            htmxoTableFilter('#rules', 'cat', null);
            check('predicate-removed', shown('rules') === 'row-rewe,row-aldi,row-db,row-ikea');
            // A value the re-rendered field already holds wins over the stored query.
            type('rules', 'ikea');
            await rerender('/rules?value=aldi', '#rules-panel', 'rules');
            check('rendered-value-wins', input('rules').value === 'aldi' && shown('rules') === 'row-aldi');
            await rerender('/rules', '#rules-panel', 'rules');
            check('rendered-value-stored', input('rules').value === 'aldi');
            // Clearing the field clears what a re-render restores.
            type('rules', '');
            await rerender('/rules', '#rules-panel', 'rules');
            check('cleared-stays-clear', input('rules').value === '' && count('rules') === '4 of 4 rows match');
            // htmxoTableSearch sets the query; swapped-in content can use it to start over.
            htmxoTableSearch('#rules', 'deutsche');
            check('set-query', input('rules').value === 'deutsche' && shown('rules') === 'row-db');
            await rerender('/rules?clear=1', '#rules-panel', 'rules');
            check('swapped-in-clear', input('rules').value === '' && count('rules') === '4 of 4 rows match');
            await rerender('/rules', '#rules-panel', 'rules');
            check('clear-stored', input('rules').value === '');
            // A table without an id keeps no state of its own: what brings its
            // query back is the page address (`q`), written before the swap.
            const anonInput = () => document.querySelector('#anon-panel input[type="search"]');
            anonInput().value = 'rewe'; anonInput().dispatchEvent(new Event('input', {bubbles: true}));
            const oldAnon = document.querySelector('#anon-panel table');
            htmx.ajax('GET', '/anon', {target: '#anon-panel', swap: 'outerHTML'});
            await wait(() => document.querySelector('#anon-panel table') !== oldAnon);
            await new Promise(r => setTimeout(r, 50));
            check('no-id-kept-by-address', anonInput().value === 'rewe' &&
                new URLSearchParams(location.search).get('q') === 'rewe');
            // A hierarchy keeps its query and matching path.
            type('tree', 'aldi');
            check('tree-typed', shown('tree') === 'row-g-Groceries,row-g-ALDI');
            await rerender('/tree', root('tree'), 'tree');
            check('tree-restored', input('tree').value === 'aldi' && shown('tree') === 'row-g-Groceries,row-g-ALDI');
            // The state is per page path.
            type('rules', 'rewe');
            history.replaceState(null, '', '/elsewhere');
            await rerender('/rules', '#rules-panel', 'rules');
            check('other-path-fresh', input('rules').value === '' && count('rules') === '4 of 4 rows match');
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(rules(), anon(), tree(), driver;
            extra_head=(sortable_table_js(), sortable_table_styles()),
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            q = HTTP.queryparams(uri)
            html(x) = HTTP.Response(200, ["Content-Type" => "text/html"], x isa String ? x : repr("text/html", x))
            if uri.path == "/"
                HTTP.Response(200, ["Content-Type" => "text/html"], page)
            elseif uri.path == "/rules"
                body = repr("text/html", rules(; script=haskey(q, "script") ?
                    "htmxoTableFilter('#rules', 'cat', r => r.dataset.cat === 'Travel');" :
                    haskey(q, "clear") ? "htmxoTableSearch('#rules', '');" : nothing))
                html(haskey(q, "value") ? replace(body, "<input type=\"search\"" => "<input type=\"search\" value=\"$(q["value"])\"") : body)
            elseif uri.path == "/anon"
                html(anon())
            elseif uri.path == "/tree"
                html(tree())
            else
                HTTP.Response(404)
            end
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=10000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                end
                @test count(==('\n'), checks[1]) + 1 == 18
            end
        finally
            close(server)
        end
    end
end

@testitem "a table's search finds a name however its accents and joins are typed browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        # Provinces and health zones of DR Congo, written as the data writes
        # them: accents, hyphens, a typographic and a plain apostrophe.
        place(k, name, kids=()) = (; key=k, name, kids)
        roots = [place("drc", "RD Congo", [
            place("bu", "Bas-Uélé", [place("buta", "Buta"), place("aketi", "Aketi")]),
            place("hu", "Haut-Uélé", [place("isiro", "Isiro")]),
            place("nk", "Nord-Kivu", [place("beni", "Beni"), place("goma", "Goma")]),
            place("ki", "Kinshasa", [place("ndjili", "N’Djili"), place("nsele", "N'Sele")]),
            place("eq", "Équateur", [place("mbandaka", "Mbandaka")]),
            place("ka", "Kasaï-Central", [place("kananga", "Kananga")]),
            place("mn", "Maï-Ndombe", [place("inongo", "Inongo")])])]
        tree = master_detail_table(["Name"], roots; key=x -> x.key, master=x -> (h.td(x.name),),
            children=x -> x.kids, searchable=true, id="places")
        people = sortable_table(["Name"], [h.tr(h.td("Müller GmbH"); id="row-mueller"),
            h.tr(h.td("Mueller AG"); id="row-mueller-ag"), h.tr(h.td("Hauptstraße 5"); id="row-street")];
            searchable=true, id="people")
        deck = card_deck([("nk", "Provinces", h.p("Nord-Kivu")), ("dj", "Zones", h.p("N’Djili")),
            ("it", "Provinces", h.p("Ituri"))]; id="deck")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', function() {
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            const table = id => document.getElementById(id);
            const root = id => table(id).closest('.htmxo-searchable-table');
            const filter = (id, v) => { const i = root(id).querySelector('input[type="search"]'); i.value = v; i.dispatchEvent(new Event('input', {bubbles: true})); };
            const shown = id => Array.from(table(id).rows).filter(r => r.id.startsWith('row-') && !r.hidden).map(r => r.id.slice(4)).join(',');
            const count = id => root(id).querySelector('[data-htmxo-table-count]').textContent;
            const finds = (id, v, rows) => { filter(id, v); check(id + ' ' + JSON.stringify(v), shown(id) === rows, shown(id)); };
            // Accents and case: every spelling finds both Uélé provinces and their zones.
            for (const v of ['uele', 'Uele', 'UÉLÉ', 'uélé']) finds('places', v, 'drc,bu,buta,aketi,hu,isiro');
            // The count's numbers, whatever its wording (`table_texts` count).
            check('count-of-items', count('places').startsWith('6 of 18 '), count('places'));
            // A hyphen inside a name: spaced, kept, left out, or the words in another order.
            for (const v of ['nord kivu', 'nord-kivu', 'nordkivu', 'Kivu Nord', 'NORD   KIVU']) finds('places', v, 'drc,nk,beni,goma');
            // A word may stand in an ancestor's text: Beni under Nord-Kivu, not Goma.
            finds('places', 'kivu beni', 'drc,nk,beni');
            // Words of two sibling rows match neither.
            finds('places', 'beni goma', '');
            // Apostrophes, typographic or plain, typed or left out.
            for (const v of ['ndjili', "n'djili", 'n’djili', 'n djili']) finds('places', v, 'drc,ki,ndjili');
            finds('places', 'nsele', 'drc,ki,nsele');
            finds('places', 'equateur', 'drc,eq,mbandaka');
            finds('places', 'kasai central', 'drc,ka,kananga');
            finds('places', 'mai ndombe', 'drc,mn,inongo');
            filter('places', '');
            // ß is ss; ü is u, so `muller` finds Müller but not Mueller.
            finds('people', 'strasse', 'street');
            finds('people', 'muller', 'mueller');
            finds('people', 'gmbh MÜLLER', 'mueller');
            // A predicate sees the query and the row's text as before, and their folded forms beside them.
            let seen = null;
            htmxoTableFilter('#people', 'probe', (row, ctx) => {
                if (row.id === 'row-mueller') seen = {query: ctx.query, input: ctx.input, text: ctx.text,
                    words: ctx.words.join('|'), folded: ctx.folded, frozen: Object.isFrozen(ctx.words)};
                return true;
            });
            filter('people', ' Müller  GmbH ');
            check('ctx', seen && seen.query === 'müller gmbh' && seen.input === ' Müller  GmbH ' && seen.text === 'müller gmbh' &&
                seen.words === 'muller|gmbh' && seen.folded === 'muller gmbh' && seen.frozen, seen);
            htmxoTableFilter('#people', 'probe', null);
            // A regular-expression mode on ctx.text (as Invoices' transaction review has) keeps matching accented text.
            htmxoTableFilter('#people', 'search', (row, ctx) => !ctx.input.trim() || new RegExp(ctx.input.trim(), 'i').test(ctx.text));
            finds('people', 'Müller', 'mueller');
            finds('people', 'm.e?ller', 'mueller,mueller-ag');
            htmxoTableFilter('#people', 'search', null);
            filter('people', '');
            // The card deck's search follows the same rule (its cards stand in their groups' order).
            const deck = document.getElementById('deck');
            const search = deck.querySelector('.htmxo-deck-search');
            const cards = () => Array.from(deck.querySelectorAll('.htmxo-deck-card')).filter(c => !c.hasAttribute('data-htmxo-deck-out')).map(c => c.id).join(',');
            for (const [v, ids] of [['nordkivu', 'nk'], ['kivu nord', 'nk'], ['ndjili', 'dj'], ["n'djili", 'dj'], ['', 'nk,it,dj']]) {
                search.value = v; search.dispatchEvent(new Event('input', {bubbles: true}));
                check('deck ' + JSON.stringify(v), cards() === ids, cards());
            }
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(tree, people, deck, driver;
            extra_head=(sortable_table_js(), sortable_table_styles()), pico_version=nothing,
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            HTTP.URI(req.target).path == "/" ?
                HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                for line in lines
                    @test endswith(line, ":true")
                end
                @test length(lines) == 31
            end
        finally
            close(server)
        end
    end
end

@testitem "search_text_url builder contract, row keys and refusals" tags=[:unit] begin
    using HTMXObjects, Tables
    import HTMXObjects: h, to_markdown_string

    rows = [
        h.tr(h.td("Alpha"), h.td("1"); id="row-a", data_htmxo_search_key="a", data_htmxo_search_rev="1"),
        h.tr(h.td("Header"), h.td(""); id="row-hdr"),
        h.tr(h.td("Beta"), h.td("2"); id="row-b", data_htmxo_search_key="b"),
    ]
    plain = repr("text/html", sortable_table(["Name", "N"], rows; searchable=true, id="t"))
    @test !contains(plain, "data-htmxo-search-text-url")
    @test !contains(plain, "data-htmxo-search-status")
    @test count("role=\"status\"", plain) == 1

    lazy = repr("text/html", sortable_table(["Name", "N"], rows; searchable=true, id="t", search_text_url="/search-texts"))
    @test contains(lazy, "data-htmxo-search-text-url=\"/search-texts\"")
    @test contains(lazy, "data-htmxo-search-key=\"a\"")
    @test contains(lazy, "data-htmxo-search-rev=\"1\"")
    @test contains(lazy, "data-htmxo-search-status=\"\"")
    # The status element must be a toolbar sibling AFTER </label>, never inside <label>.
    label_end = findfirst("</label>", lazy)
    status_pos = findfirst("data-htmxo-search-status", lazy)
    @test !isnothing(label_end) && !isnothing(status_pos) && first(status_pos) > last(label_end)
    # Markdown drops toolbar status and attributes.
    md = to_markdown_string(sortable_table(["Name", "N"], rows; searchable=true, id="t", search_text_url="/search-texts"))
    @test !contains(md, "search-texts") && !contains(md, "search-status")

    # Refusals on sortable_table.
    @test_throws ArgumentError sortable_table(["Name", "N"], rows; search_text_url="/s")
    @test_throws ArgumentError sortable_table(["Name", "N"], rows; searchable=true, search_text_url="")
    @test_throws ArgumentError sortable_table(["Name", "N"], rows; searchable=true, search_text_url="   ")
    @test_throws ArgumentError sortable_table(["Name", "N"], rows; searchable=true, search_text_url=123)

    # render_table: requires search_key with search_text_url, refuses either alone or unknown column.
    tbl = (id=["k1", "k2", nothing], name=["One", "Two", "Three"])
    rt_sym = repr("text/html", render_table(tbl; download=false, searchable=true,
        search_text_url="/rt-search", search_key=:id))
    @test contains(rt_sym, "data-htmxo-search-text-url=\"/rt-search\"")
    @test contains(rt_sym, "data-htmxo-search-key=\"k1\"")
    @test contains(rt_sym, "data-htmxo-search-key=\"k2\"")
    @test count("data-htmxo-search-key=", rt_sym) == 2
    rt_fn = repr("text/html", render_table((id=["x", "y"], name=["X", "Y"]); download=false, searchable=true,
        search_text_url="/rt-search", search_key=r -> r.id == "x" ? "row-x" : nothing))
    @test contains(rt_fn, "data-htmxo-search-key=\"row-x\"")
    @test count("data-htmxo-search-key=", rt_fn) == 1
    @test_throws ArgumentError render_table(tbl; download=false, search_text_url="/s", search_key=:id)
    @test_throws ArgumentError render_table(tbl; download=false, searchable=true, search_text_url="/s")
    @test_throws ArgumentError render_table(tbl; download=false, searchable=true, search_key=:id)
    @test_throws ArgumentError render_table(tbl; download=false, search_key=:id)
    @test_throws ArgumentError render_table(tbl; download=false, searchable=true, search_text_url="/s", search_key=:nope)
    @test_throws ArgumentError render_table(tbl; download=false, searchable=true, search_text_url="", search_key=:id)

    # master_detail_table: default key, custom search_key, nothing skip, refusals, grouped/lazy/update threading.
    items = [(id="i1", name="Item 1", grp="G1", rev="r1", optin=true),
             (id="i2", name="Item 2", grp="G1", rev="r1", optin=false),
             (id="i3", name="Item 3", grp="G2", rev="r2", optin=true)]
    md_flat = repr("text/html", master_detail_table(["Name", "Grp"], items;
        key=x -> x.id, master=x -> (h.td(x.name), h.td(x.grp)), detail=x -> h.p(x.name),
        searchable=true, search_text_url="/md-search",
        master_attrs=x -> (; data_htmxo_search_rev=x.rev)))
    @test contains(md_flat, "data-htmxo-search-text-url=\"/md-search\"")
    @test contains(md_flat, "data-htmxo-search-key=\"i1\"")
    @test contains(md_flat, "data-htmxo-search-key=\"i2\"")
    @test contains(md_flat, "data-htmxo-search-key=\"i3\"")
    @test contains(md_flat, "data-htmxo-search-rev=\"r1\"")
    # `master` returning a <tr> with `data_htmxo_search_rev` is allowed; `data_htmxo_search_key` is reserved.
    md_tr_rev = repr("text/html", master_detail_table(["Name"], items[1:1];
        key=x -> x.id, master=x -> h.tr(h.td(x.name); data_htmxo_search_rev=x.rev),
        detail=x -> h.p(x.name), searchable=true, search_text_url="/md-search"))
    @test contains(md_tr_rev, "data-htmxo-search-rev=\"r1\"") && contains(md_tr_rev, "data-htmxo-search-key=\"i1\"")
    @test_throws ArgumentError master_detail_table(["Name"], items[1:1];
        key=x -> x.id, master=x -> h.tr(h.td(x.name); data_htmxo_search_key="bad"),
        detail=x -> h.p(x.name), searchable=true, search_text_url="/md-search")
    # Custom search_key skips rows returning nothing.
    md_custom = repr("text/html", master_detail_table(["Name"], items;
        key=x -> x.id, master=x -> (h.td(x.name),), detail=x -> h.p(x.name),
        searchable=true, search_text_url="/md-search",
        search_key=x -> x.optin ? "sk:" * x.id : nothing))
    @test contains(md_custom, "data-htmxo-search-key=\"sk:i1\"")
    @test !contains(md_custom, "data-htmxo-search-key=\"sk:i2\"")
    @test contains(md_custom, "data-htmxo-search-key=\"sk:i3\"")
    @test count("data-htmxo-search-key=", md_custom) == 2

    # Refusals on master_detail_table.
    @test_throws ArgumentError master_detail_table(["Name"], items;
        key=x -> x.id, master=x -> (h.td(x.name),), detail=x -> h.p(x.name), search_text_url="/s")
    @test_throws ArgumentError master_detail_table(["Name"], items;
        key=x -> x.id, master=x -> (h.td(x.name),), detail=x -> h.p(x.name), searchable=true, search_text_url="")
    @test_throws ArgumentError master_detail_table(["Name"], items;
        key=x -> x.id, master=x -> (h.td(x.name),), detail=x -> h.p(x.name), searchable=true, search_key=x -> x.id)
    @test_throws ArgumentError master_detail_table(["Name"], items;
        key=x -> x.id, master=x -> (h.td(x.name),), detail=x -> h.p(x.name),
        searchable=true, search_text_url="/s", master_attrs=x -> (; data_htmxo_search_key="clash"))

    # Grouped master_detail_table: stamps leaves, skips generated _MDGroup rows, threads through group_rows & update_rows.
    grouped_call(; kw...) = repr("text/html", master_detail_table(["Name", "Grp"], items;
        key=x -> x.id, master=x -> (h.td(x.name), h.td(x.grp)), detail=x -> h.p(x.name),
        groupings=["None" => nothing, "Grp" => x -> x.grp], group_by=["Grp"],
        searchable=true, search_text_url="/grp-search",
        search_key=x -> x.optin ? "k:" * x.id : nothing, id="g", kw...))
    g_html = grouped_call()
    @test count("data-htmxo-search-text-url=", g_html) == 1
    @test contains(g_html, "data-htmxo-search-key=\"k:i1\"")
    @test contains(g_html, "data-htmxo-search-key=\"k:i3\"")
    @test !contains(g_html, "data-htmxo-search-key=\"k:i2\"")
    # No generated group row carries data-htmxo-search-key.
    for m in eachmatch(r"<tr[^>]*data-htmxo-group=\"\"[^>]*>", g_html)
        @test !contains(m.match, "data-htmxo-search-key")
    end
    # Lazy group_rows response carries search keys on loaded leaf rows.
    lazy_resp = grouped_call(; group_rows_url=(k, ms) -> "/rows?k=$k", group_rows="[\"G1\"]")
    @test contains(lazy_resp, "data-htmxo-search-key=\"k:i1\"")
    @test !contains(lazy_resp, "data-htmxo-search-key=\"k:i2\"")
    # Row update response carries search keys on updated leaf rows and not on group rows.
    upd_resp = grouped_call(; update_rows="i3", update_groups="[\"G2\"]")
    @test contains(upd_resp, "data-htmxo-search-key=\"k:i3\"")
    for m in eachmatch(r"<tr[^>]*data-htmxo-group=\"\"[^>]*>", upd_resp)
        @test !contains(m.match, "data-htmxo-search-key")
    end
    # Flat update_rows response carries search keys too.
    flat_upd = repr("text/html", master_detail_table(["Name"], items;
        key=x -> x.id, master=x -> (h.td(x.name),), detail=x -> h.p(x.name),
        searchable=true, search_text_url="/md-search", update_rows="i1"))
    @test contains(flat_upd, "data-htmxo-search-key=\"i1\"")

    # Tree grouping ("Tree" => :children) threads search_text_url and search_key cleanly.
    tree_roots = [(id="b1", name="Branch 1", grp="G1", kids=[(id="l1", name="Leaf 1", grp="G1", kids=())])]
    t_html = repr("text/html", master_detail_table(["Name", "Grp"], tree_roots;
        key=x -> x.id, master=x -> (h.td(x.name), h.td(x.grp)), children=x -> x.kids,
        detail=x -> h.p(x.name), groupings=["Tree" => :children, "Grp" => x -> x.grp],
        group_by=["Tree"], searchable=true, search_text_url="/tree-search", id="tg"))
    @test contains(t_html, "data-htmxo-search-text-url=\"/tree-search\"")
    @test contains(t_html, "data-htmxo-search-key=\"l1\"")
end

@testitem "search_text_url on-demand loading, caching, deltas, morph and regroup browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, JSON, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        req_lock = ReentrantLock()
        requests = Dict{String,Vector{Vector{String}}}()
        record_req!(endpoint, keys_vec) = lock(req_lock) do
            push!(get!(requests, endpoint, Vector{Vector{String}}()), keys_vec)
        end

        # Table 1: sortable_table with keyed rows, unkeyed band header, pre-existing data-htmxo-search,
        # rev attribute, and an empty-string extra text row.
        flat_rows(; r1_rev="v1", r2_rev="v1", r1_title="Alpha", extra_row=false) = Any[
            h.tr(h.td("Today"), h.td(""); id="row-band", data_cat="band"),
            h.tr(h.td(r1_title), h.td("Open"); id="row-k1", data_htmxo_search_key="k1", data_htmxo_search_rev=r1_rev, data_cat="work"),
            h.tr(h.td("Beta"), h.td("Done"); id="row-k2", data_htmxo_search="beta tag-pre", data_htmxo_search_key="k2", data_htmxo_search_rev=r2_rev, data_cat="work"),
            h.tr(h.td("Gamma"), h.td("Open"); id="row-k3", data_htmxo_search_key="k3", data_cat="other"),
            (extra_row ? (h.tr(h.td("Delta"), h.td("Open"); id="row-k4", data_htmxo_search_key="k4", data_cat="work"),) : ())...
        ]
        flat_panel(; kw...) = h.div(; id="flat-panel")(
            sortable_table(["Title", "State"], flat_rows(; kw...);
                id="flat", searchable=true, search_param=nothing, search_text_url="/api/flat-texts"))

        # Table 2: regroupable master_detail_table with multi-group leaf (clones on regroup) + update_rows.
        md_items = [
            (id="m1", name="Node One", tags=["G1", "G2"]),
            (id="m2", name="Node Two", tags=["G1"]),
            (id="m3", name="Node Three", tags=["G2"]),
        ]
        md_table(; group_by=["None"], kw...) = master_detail_table(["Name", "Tags"], md_items;
            key=x -> x.id, master=x -> (h.td(x.name), h.td(join(x.tags, ", "))), detail=x -> h.p("detail " * x.id),
            groupings=["None" => nothing, "Tag" => x -> x.tags], group_by,
            searchable=true, search_param=nothing, search_text_url="/api/md-texts", id="md", kw...)

        # Table 3: lazy group_rows_url master_detail_table.
        lazy_items = [
            (id="z1", name="Zebra One", grp="A"),
            (id="z2", name="Zebra Two", grp="B"),
        ]
        lazy_table(; kw...) = master_detail_table(["Name", "Grp"], lazy_items;
            key=x -> x.id, master=x -> (h.td(x.name), h.td(x.grp)), detail=x -> h.p("detail " * x.id),
            groupings=["Grp" => x -> x.grp], group_by=["Grp"],
            group_rows_url=(k, ms) -> "/api/lazy-rows?k=$(HTTP.escapeuri(k))",
            searchable=true, search_param=nothing, search_text_url="/api/lazy-texts", id="lazy", kw...)

        # Table 4: server-rendered search_query on first load.
        prefilled = sortable_table(["Title"], [
            h.tr(h.td("Prefill Row"); id="row-p1", data_htmxo_search_key="p1"),
            h.tr(h.td("Other Row"); id="row-p2", data_htmxo_search_key="p2"),
        ]; id="prefilled", searchable=true, search_param=nothing, search_query="prefill-secret", search_text_url="/api/prefill-texts")

        # Table 5: URL ?q.urltbl=... restore on first load.
        urltbl = sortable_table(["Title"], [
            h.tr(h.td("Url Row"); id="row-u1", data_htmxo_search_key="u1"),
            h.tr(h.td("Plain Row"); id="row-u2", data_htmxo_search_key="u2"),
        ]; id="urltbl", searchable=true, search_text_url="/api/url-texts")

        # Table 6: render_table with search_key=:id + search_text_url.
        rt_tbl = render_table((id=["rk1", "rk2"], label=["RT One", "RT Two"]);
            id="rt", download=false, searchable=true, search_param=nothing,
            search_key=:id, search_text_url="/api/rt-texts")

        # Mutable server-side bodies to verify splice/update/morph refetches get fresh text.
        flat_bodies = Dict("k1" => "alpha-body-v1", "k2" => "beta-body-extra", "k3" => "", "k4" => "delta-added-secret")
        md_bodies = Dict("m1" => "md-secret-one", "m2" => "md-secret-two", "m3" => "md-secret-three")
        lazy_bodies = Dict("z1" => "lazy-secret-a", "z2" => "lazy-secret-b")
        prefill_bodies = Dict("p1" => "prefill-secret", "p2" => "nope")
        url_bodies = Dict("u1" => "url-secret", "u2" => "nope")
        rt_bodies = Dict("rk1" => "rt-fetched-one", "rk2" => "rt-fetched-two")
        delay_flat = Ref(true)

        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            const wait = async (cond, n = 250) => { for (let i = 0; i < n && !(await cond()); i++) await new Promise(r => setTimeout(r, 20)); return Boolean(await cond()); };
            const root = id => document.getElementById(id).closest('.htmxo-searchable-table');
            const input = id => root(id).querySelector('input[type="search"]');
            const status = id => root(id).querySelector(':scope > .htmxo-table-toolbar > [data-htmxo-search-status]');
            const count = id => root(id).querySelector('[data-htmxo-table-count]').textContent;
            const shown = id => Array.from(document.getElementById(id).rows).filter(r => !r.id.startsWith('detail-') && !r.hidden).map(r => r.id).join(',');
            const logOf = async ep => (await (await fetch('/api/log')).json())[ep] || [];

            // Wait for prefilled search_query and URL ?q.urltbl= restores to finish their initial fetches.
            check('prefilled-loaded', await wait(() => shown('prefilled') === 'row-p1'), shown('prefilled'));
            check('url-query-loaded', await wait(() => shown('urltbl') === 'row-u1'), shown('urltbl'));
            const initLog = await (await fetch('/api/log')).json();
            check('prefilled-one-post', (initLog['/api/prefill-texts'] || []).length === 1, initLog['/api/prefill-texts']);
            check('url-query-one-post', (initLog['/api/url-texts'] || []).length === 1, initLog['/api/url-texts']);

            // 1. Empty query + htmxoTableFilter predicate toggle triggers ZERO requests.
            check('flat-zero-initial', (await logOf('/api/flat-texts')).length === 0);
            check('flat-status-hidden-idle', status('flat').hidden === true);
            htmxoTableFilter('#flat', 'only-work', r => r.dataset.cat === 'work');
            await new Promise(r => setTimeout(r, 50));
            check('flat-zero-on-empty-predicate', (await logOf('/api/flat-texts')).length === 0);
            htmxoTableFilter('#flat', 'only-work', null);

            // 2. First non-empty query: back-to-back htmxoTableSearch + htmxoTableFilter coalesce into ONE POST.
            // Pre-existing data-htmxo-search and visible cells match immediately BEFORE the delayed response arrives!
            let predicateSaw = '';
            htmxoTableSearch('#flat', 'tag-pre');
            htmxoTableFilter('#flat', 'probe', (r, ctx) => { if (r.id === 'row-k2') predicateSaw = ctx.text; return true; });
            check('immediate-visible-and-attr-match', shown('flat') === 'row-k2', shown('flat'));
            check('loading-shown-immediately', !status('flat').hidden && status('flat').dataset.status === 'muted' &&
                status('flat').textContent === 'Loading search details…', [status('flat').hidden, status('flat').dataset.status, status('flat').textContent]);

            // Wait for the delayed first batch to arrive.
            check('loading-clears-after-fetch', await wait(() => status('flat').hidden === true), status('flat').textContent);
            const flatLog1 = await logOf('/api/flat-texts');
            check('single-coalesced-post', flatLog1.length === 1 && JSON.stringify(flatLog1[0]) === JSON.stringify(['k1', 'k2', 'k3']), flatLog1);
            // Fetched text augments data-htmxo-search (never wipes it), and predicate sees both.
            check('predicate-sees-combined-text', predicateSaw.includes('tag-pre') && predicateSaw.includes('beta-body-extra'), predicateSaw);
            htmxoTableFilter('#flat', 'probe', null);

            // Match via fetched text on k1, k2, and visible text on empty-string k3 & unkeyed band row.
            htmxoTableSearch('#flat', 'alpha-body-v1');
            check('fetched-match-k1', shown('flat') === 'row-k1' && count('flat') === '1 of 4 rows match', [shown('flat'), count('flat')]);
            htmxoTableSearch('#flat', 'beta-body-extra tag-pre');
            check('combined-attr-plus-fetched', shown('flat') === 'row-k2', shown('flat'));
            htmxoTableSearch('#flat', 'Gamma');
            check('empty-string-row-still-matches-visible', shown('flat') === 'row-k3' && status('flat').hidden === true, shown('flat'));
            htmxoTableSearch('#flat', 'Today');
            check('unkeyed-row-matches-visible', shown('flat') === 'row-band', shown('flat'));

            // Sorting and subsequent edits trigger ZERO additional fetches.
            document.querySelector('#flat').closest('table').tHead.rows[0].cells[0].querySelector('.htmxo-sort-control').click();
            htmxoTableSearch('#flat', 'alpha-body-v1');
            await new Promise(r => setTimeout(r, 40));
            check('zero-refetch-on-edit-and-sort', (await logOf('/api/flat-texts')).length === 1, await logOf('/api/flat-texts'));

            // 3. Hand-spliced row replacement (replaceWith) fetches ONLY the replaced key in one batch.
            await fetch('/api/set-flat?key=k1&text=alpha-spliced-v2');
            const oldK1 = document.getElementById('row-k1');
            const newK1 = oldK1.cloneNode(true);
            oldK1.replaceWith(newK1);
            htmxoTableSearch('#flat', 'alpha-spliced-v2');
            check('splice-matches-new-text', await wait(() => shown('flat') === 'row-k1'), shown('flat'));
            const flatLog2 = await logOf('/api/flat-texts');
            check('splice-delta-only-k1', flatLog2.length === 2 && JSON.stringify(flatLog2[1]) === JSON.stringify(['k1']), flatLog2);

            // 4. In-place DOM morph updating data-htmxo-search-rev fetches ONLY the rev-changed key.
            await fetch('/api/set-flat?key=k2&text=beta-morphed-v2');
            document.getElementById('row-k2').dataset.htmxoSearchRev = 'v2';
            htmxoTableSearch('#flat', 'beta-morphed-v2');
            check('morph-rev-matches-new-text', await wait(() => shown('flat') === 'row-k2'), shown('flat'));
            const flatLog3 = await logOf('/api/flat-texts');
            check('morph-rev-delta-only-k2', flatLog3.length === 3 && JSON.stringify(flatLog3[2]) === JSON.stringify(['k2']), flatLog3);

            // 5. Whole-table outerHTML re-render reuses unchanged keys and fetches ONLY new/stale keys.
            await fetch('/api/set-flat?key=k1&text=alpha-rerender-v3');
            const oldBody = document.getElementById('flat');
            htmx.ajax('GET', '/api/flat-rerender', {target: '#flat-panel', swap: 'outerHTML'});
            await wait(() => document.getElementById('flat') && document.getElementById('flat') !== oldBody);
            htmxoTableSearch('#flat', 'delta-added-secret');
            check('rerender-new-row-matches', await wait(() => shown('flat') === 'row-k4'), shown('flat'));
            const flatLog4 = await logOf('/api/flat-texts');
            check('rerender-delta-only-stale-and-new', flatLog4.length === 4 &&
                JSON.stringify(flatLog4[3]) === JSON.stringify(['k1', 'k4']), flatLog4);

            // 6. Browser regrouping (with multi-group cloned leaves) never refetches already-loaded leaves.
            htmxoTableSearch('#md', 'md-secret-one');
            check('md-initial-fetch', await wait(() => shown('md') === 'row-m1'), shown('md'));
            const mdLog1 = await logOf('/api/md-texts');
            check('md-one-batch', mdLog1.length === 1 && JSON.stringify(mdLog1[0]) === JSON.stringify(['m1', 'm2', 'm3']), mdLog1);
            // Click Tag grouping pill to regroup in the browser (m1 appears under BOTH G1 and G2 -> cloned!).
            const tagBtn = [...root('md').querySelectorAll('.htmxo-group-pills button')].find(b => b.textContent.includes('Tag'));
            tagBtn.click();
            await new Promise(r => setTimeout(r, 80));
            check('md-regroup-still-matches', count('md').startsWith('1 of 3'), count('md'));
            check('md-regroup-zero-refetch', (await logOf('/api/md-texts')).length === 1, await logOf('/api/md-texts'));

            // 7. htmxoUpdateRows replaces one item and fetches ONLY that item's key.
            await fetch('/api/set-md?key=m2&text=md-updated-two');
            const updHtml = await (await fetch('/api/md-update')).text();
            htmxoUpdateRows(updHtml);
            htmxoTableSearch('#md', 'md-updated-two');
            check('md-update-matches', await wait(() => count('md').startsWith('1 of 3') && shown('md').includes('m2')), [count('md'), shown('md')]);
            const mdLog2 = await logOf('/api/md-texts');
            check('md-update-delta-only-m2', mdLog2.length === 2 && JSON.stringify(mdLog2[1]) === JSON.stringify(['m2']), mdLog2);

            // 8. htmxoLoadRows (lazy group expansion) fetches ONLY the newly loaded group's leaf keys.
            htmxoTableSearch('#lazy', 'lazy-secret-a');
            await new Promise(r => setTimeout(r, 50));
            check('lazy-zero-before-expand', (await logOf('/api/lazy-texts')).length === 0, await logOf('/api/lazy-texts'));
            document.querySelector('#row-lazy--group--A [data-htmxo-tree-toggle]').click();
            check('lazy-group-a-matches', await wait(() => shown('lazy').includes('z1')), shown('lazy'));
            const lazyLog1 = await logOf('/api/lazy-texts');
            check('lazy-only-z1-fetched', lazyLog1.length === 1 && JSON.stringify(lazyLog1[0]) === JSON.stringify(['z1']), lazyLog1);
            document.querySelector('#row-lazy--group--B [data-htmxo-tree-toggle]').click();
            await wait(() => document.querySelector('#lazy tr[data-htmxo-search-key="z2"]'));
            htmxoTableSearch('#lazy', 'lazy-secret-b');
            check('lazy-group-b-matches', await wait(() => shown('lazy').includes('z2')), shown('lazy'));
            const lazyLog2 = await logOf('/api/lazy-texts');
            check('lazy-only-z2-fetched', lazyLog2.length === 2 && JSON.stringify(lazyLog2[1]) === JSON.stringify(['z2']), lazyLog2);

            // 9. render_table with search_key=:id fetches once and matches extra text.
            htmxoTableSearch('#rt', 'rt-fetched-two');
            check('rt-matches-fetched', await wait(() => count('rt') === '1 of 2 rows match'), count('rt'));
            const rtLog = await logOf('/api/rt-texts');
            check('rt-one-batch', rtLog.length === 1 && JSON.stringify(rtLog[0]) === JSON.stringify(['rk1', 'rk2']), rtLog);

            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))

        page = repr("text/html", htmx(flat_panel(), md_table(), lazy_table(), prefilled, urltbl, rt_tbl, driver;
            pico_version=nothing, hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            q = HTTP.queryparams(uri)
            if uri.path == "/"
                HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page)
            elseif uri.path == "/api/log"
                body = lock(req_lock) do; JSON.json(requests); end
                HTTP.Response(200, ["Content-Type" => "application/json"], body)
            elseif uri.path == "/api/set-flat"
                flat_bodies[q["key"]] = q["text"]
                HTTP.Response(200, "ok")
            elseif uri.path == "/api/set-md"
                md_bodies[q["key"]] = q["text"]
                HTTP.Response(200, "ok")
            elseif uri.path == "/api/flat-rerender"
                # k1 gets a new rev ("v2"), k2 keeps "v2" from step 4 (reused!), k3 stays unrevved (reused!), k4 is new!
                HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"],
                    repr("text/html", flat_panel(; r1_rev="v2", r2_rev="v2", extra_row=true)))
            elseif uri.path == "/api/md-update"
                HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"],
                    repr("text/html", md_table(; group_by=["Tag"], update_rows="m2")))
            elseif uri.path == "/api/lazy-rows"
                HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"],
                    repr("text/html", lazy_table(; group_rows=q["k"])))
            elseif uri.path in ("/api/flat-texts", "/api/md-texts", "/api/lazy-texts", "/api/prefill-texts", "/api/url-texts", "/api/rt-texts")
                # Verify POST JSON headers & body.
                ct = lowercase(HTTP.header(req, "Content-Type", ""))
                ac = lowercase(HTTP.header(req, "Accept", ""))
                (req.method == "POST" && contains(ct, "application/json") && contains(ac, "application/json")) ||
                    return HTTP.Response(400, "bad headers")
                payload = JSON.parse(String(req.body))
                ks = String[string(k) for k in payload["keys"]]
                record_req!(uri.path, ks)
                if uri.path == "/api/flat-texts" && delay_flat[]
                    delay_flat[] = false
                    sleep(0.15)
                end
                store = uri.path == "/api/flat-texts" ? flat_bodies :
                        uri.path == "/api/md-texts" ? md_bodies :
                        uri.path == "/api/lazy-texts" ? lazy_bodies :
                        uri.path == "/api/prefill-texts" ? prefill_bodies :
                        uri.path == "/api/url-texts" ? url_bodies : rt_bodies
                resp = Dict(k => store[k] for k in ks if haskey(store, k))
                HTTP.Response(200, ["Content-Type" => "application/json"], JSON.json(resp))
            else
                HTTP.Response(404)
            end
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=25000 --dump-dom --user-data-dir=$profile "http://127.0.0.1:$port/?q.urltbl=url-secret"`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                for line in lines
                    @test endswith(line, ":true")
                end
                @test length(lines) == 36
            end
        finally
            close(server)
        end
    end
end

@testitem "search_text_url failure modes, partial responses, retry and localization browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, JSON, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        req_lock = ReentrantLock()
        mode = Ref("http500")
        calls = Vector{Vector{String}}()

        mk_table(id, url; texts=table_texts()) = sortable_table(["Name"], [
            h.tr(h.td("Alpha"); id="row-$(id)-1", data_htmxo_search_key="a"),
            h.tr(h.td("Beta"); id="row-$(id)-2", data_htmxo_search_key="b"),
            h.tr(h.td("Gamma"); id="row-$(id)-3", data_htmxo_search_key="c"),
        ]; id, searchable=true, search_param=nothing, search_text_url=url, texts)

        t_en = mk_table("en", "/api/en")
        t_de = mk_table("de", "/api/de"; texts=table_texts(:de))
        # Static-transformed version of a search_text_url table must search visible cells with zero requests and no error.
        t_static = static_transform(mk_table("st", "/api/never"), StaticExport())

        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            const wait = async (cond, n = 250) => { for (let i = 0; i < n && !(await cond()); i++) await new Promise(r => setTimeout(r, 20)); return Boolean(await cond()); };
            const errors = [];
            const origErr = console.error;
            console.error = (...args) => { errors.push(args.map(a => a instanceof Error ? a.message : (typeof a === 'object' ? JSON.stringify(a) : String(a))).join(' ')); origErr.apply(console, args); };

            const root = id => document.getElementById(id).closest('.htmxo-searchable-table');
            const status = id => root(id).querySelector(':scope > .htmxo-table-toolbar > [data-htmxo-search-status]');
            const retryBtn = id => status(id).querySelector('button[data-htmxo-search-retry]');
            const shown = id => Array.from(document.getElementById(id).rows).filter(r => !r.hidden).map(r => r.id).join(',');
            const setMode = m => fetch('/api/mode?m=' + encodeURIComponent(m));
            const getCalls = async () => await (await fetch('/api/calls')).json();

            // 1. HTTP 500 error -> visible error text + Retry button + console.error + no per-keystroke loop.
            await setMode('http500');
            htmxoTableSearch('#en', 'Alpha');
            check('http500-status', await wait(() => !status('en').hidden && status('en').dataset.status === 'error' &&
                status('en').textContent.includes('Details unavailable — visible cells only') && Boolean(retryBtn('en'))),
                status('en').textContent);
            check('http500-visible-still-matches', shown('en') === 'row-en-1', shown('en'));
            check('http500-logged', errors.some(e => e.includes('/api/en') && e.includes('500')), errors);
            const c1 = (await getCalls()).length;
            // Further typing must NOT re-trigger failed requests.
            htmxoTableSearch('#en', 'Alph');
            htmxoTableSearch('#en', 'Alpha');
            await new Promise(r => setTimeout(r, 60));
            check('http500-no-keystroke-spam', (await getCalls()).length === c1, await getCalls());

            // 2. Bad JSON -> visible error + console.error.
            await setMode('badjson');
            retryBtn('en').click();
            check('badjson-status', await wait(async () => (await getCalls()).length > c1 && !status('en').hidden &&
                status('en').dataset.status === 'error' && Boolean(retryBtn('en'))), status('en').textContent);
            const c2 = (await getCalls()).length;
            htmxoTableSearch('#en', 'Beta');
            await new Promise(r => setTimeout(r, 50));
            check('badjson-no-keystroke-spam', (await getCalls()).length === c2);

            // 3. Non-object JSON ([1, 2]) -> visible error + console.error.
            await setMode('arrayjson');
            retryBtn('en').click();
            check('arrayjson-status', await wait(async () => (await getCalls()).length > c2 && !status('en').hidden &&
                status('en').dataset.status === 'error' && Boolean(retryBtn('en'))), status('en').textContent);
            const c3 = (await getCalls()).length;

            // 4. Network error (simulated fetch rejection) -> visible error + console.error + Retry recovers.
            const realFetch = window.fetch.bind(window);
            let failNet = true;
            window.fetch = (u, opts) => {
                if (failNet && String(u) === '/api/en') return Promise.reject(new TypeError('network down'));
                return realFetch(u, opts);
            };
            const errBeforeNet = errors.length;
            retryBtn('en').click();
            check('neterr-logged-and-shown', await wait(() => errors.length > errBeforeNet &&
                errors[errors.length - 1].includes('network down') && !status('en').hidden &&
                status('en').dataset.status === 'error' && Boolean(retryBtn('en'))), errors[errors.length - 1]);
            failNet = false;
            window.fetch = realFetch;

            // 5. Partial response: 'a' is valid string, 'b' is missing, 'c' is non-string (123).
            await setMode('partial');
            const errBeforePartial = errors.length;
            retryBtn('en').click();
            check('partial-status', await wait(() => !status('en').hidden && status('en').dataset.status === 'error' &&
                status('en').textContent.includes('Some details unavailable — visible cells only') &&
                retryBtn('en') && retryBtn('en').textContent === 'Retry'), status('en').textContent);
            check('partial-logged-missing', errors.slice(errBeforePartial).some(e => e.includes('/api/en') && e.includes('b') && e.includes('c')), errors.slice(errBeforePartial));
            // Valid entry 'a' was applied and works immediately!
            htmxoTableSearch('#en', 'secret-alpha');
            check('partial-valid-entry-works', shown('en') === 'row-en-1', shown('en'));
            const c4 = (await getCalls()).length;
            // Typing does NOT spam retries for b/c.
            htmxoTableSearch('#en', 'secret-beta');
            await new Promise(r => setTimeout(r, 50));
            check('partial-no-keystroke-spam', (await getCalls()).length === c4);

            // 6. Retry after partial response sends ONLY ['b', 'c'] (not 'a') and recovers cleanly!
            await setMode('ok');
            retryBtn('en').click();
            check('retry-recovers-and-hides-status', await wait(() => status('en').hidden === true && shown('en') === 'row-en-2'),
                [status('en').hidden, shown('en')]);
            const allCalls = await getCalls();
            check('retry-sent-only-missing-keys', JSON.stringify(allCalls[allCalls.length - 1]) === JSON.stringify(['b', 'c']), allCalls);
            htmxoTableSearch('#en', 'secret-gamma');
            check('retry-loaded-nonstring-key-c', shown('en') === 'row-en-3', shown('en'));

            // 7. German localization (:de) shows German loading, failure, partial and retry texts.
            await setMode('http500');
            htmxoTableSearch('#de', 'Alpha');
            check('de-loading-text', !status('de').hidden && status('de').textContent === 'Suchdetails werden geladen…', status('de').textContent);
            check('de-failed-text', await wait(() => !status('de').hidden && status('de').dataset.status === 'error' &&
                status('de').textContent.includes('Details nicht verfügbar — nur sichtbare Zellen') &&
                retryBtn('de') && retryBtn('de').textContent === 'Erneut versuchen'), status('de').textContent);
            await setMode('partial');
            retryBtn('de').click();
            check('de-partial-text', await wait(() => !status('de').hidden &&
                status('de').textContent.includes('Einige Details nicht verfügbar — nur sichtbare Zellen')), status('de').textContent);
            await setMode('ok');
            retryBtn('de').click();
            check('de-retry-recovers', await wait(() => status('de').hidden === true), status('de').textContent);

            // 8. Static-exported table has no search_text_url, no status node, and searches visible cells without error.
            check('static-stripped', !root('st').hasAttribute('data-htmxo-search-text-url') && status('st') === null);
            htmxoTableSearch('#st', 'Beta');
            check('static-visible-search', shown('st') === 'row-st-2', shown('st'));

            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))

        page = repr("text/html", htmx(t_en, t_de, t_static, driver;
            pico_version=nothing, hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            uri = HTTP.URI(req.target)
            q = HTTP.queryparams(uri)
            if uri.path == "/"
                HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page)
            elseif uri.path == "/api/mode"
                lock(req_lock) do; mode[] = q["m"]; end
                HTTP.Response(200, "ok")
            elseif uri.path == "/api/calls"
                body = lock(req_lock) do; JSON.json(calls); end
                HTTP.Response(200, ["Content-Type" => "application/json"], body)
            elseif uri.path in ("/api/en", "/api/de")
                payload = JSON.parse(String(req.body))
                ks = String[string(k) for k in payload["keys"]]
                m = lock(req_lock) do
                    uri.path == "/api/en" && push!(calls, ks)
                    mode[]
                end
                if m == "http500"
                    HTTP.Response(500, "server error")
                elseif m == "badjson"
                    HTTP.Response(200, ["Content-Type" => "application/json"], "{not valid json")
                elseif m == "arrayjson"
                    HTTP.Response(200, ["Content-Type" => "application/json"], "[1, 2]")
                elseif m == "partial"
                    HTTP.Response(200, ["Content-Type" => "application/json"],
                        JSON.json(Dict{String,Any}("a" => "secret-alpha", "c" => 123)))
                else
                    all_ok = Dict("a" => "secret-alpha", "b" => "secret-beta", "c" => "secret-gamma")
                    HTTP.Response(200, ["Content-Type" => "application/json"],
                        JSON.json(Dict(k => all_ok[k] for k in ks if haskey(all_ok, k))))
                end
            else
                HTTP.Response(404)
            end
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=25000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                for line in lines
                    @test endswith(line, ":true")
                end
                @test length(lines) == 21
            end
        finally
            close(server)
        end
    end
end
