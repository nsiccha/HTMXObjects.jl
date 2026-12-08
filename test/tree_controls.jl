@testitem "expand_controls render Expand all / Collapse all for a hierarchy" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: to_markdown_string
    leaf(k) = (; key=k, kids=())
    roots = [(; key="g", kids=[(; key="s", kids=[leaf("l1")]), leaf("l2")])]
    tree(; kw...) = master_detail_table(["Name"], roots; key=x -> x.key, master=x -> (h.td(x.key),),
        children=x -> x.kids, detail_url=x -> isempty(x.kids) ? "/d/$(x.key)" : nothing, kw...)
    html = repr("text/html", tree(expand_controls=true, id="t"))
    @test contains(html, "<button type=\"button\" class=\"secondary outline\" aria-controls=\"t\" onclick=\"htmxoTreeAll(this, true)\">Expand all</button>")
    @test contains(html, "aria-controls=\"t\" onclick=\"htmxoTreeAll(this, false)\">Collapse all</button>")
    @test contains(html, "<tbody id=\"t\">")
    # Without a caller id the body gets a stable id the buttons name.
    derived = repr("text/html", tree(expand_controls=true))
    body_id = match(r"<tbody id=\"(htmxo-tree-[0-9a-z]+)\">", derived)
    @test !isnothing(body_id) && contains(derived, "aria-controls=\"$(body_id[1])\"")
    @test derived == repr("text/html", tree(expand_controls=true))
    @test !contains(repr("text/html", tree()), "Expand all")
    @test contains(html, "data-htmxo-tree-label=\"\"")
    @test contains(html, "onclick=\"htmxoTreeRow(this,event)\"")
    md = to_markdown_string(tree(expand_controls=true, searchable=true))
    @test !contains(md, "Expand all") && !contains(md, "Collapse all")
    # Refused: no collapsible branches means nothing for the buttons to drive.
    @test_throws ArgumentError master_detail_table(["Name"], ["a"]; key=identity,
        master=x -> (h.td(x),), detail=x -> "", expand_controls=true)
    @test_throws ArgumentError tree(expand_controls=true, branches_collapsible=false)
end

@testitem "expand_controls browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        leaf(k, name) = (; key=k, name, kids=())
        group(k, name, kids) = (; key=k, name, kids)
        roots = [group("all", "All models", [
                    group("fam-a", "Alpha family", [group("grp-a", "Alpha group", [leaf("m1", "Model one"), leaf("m2", "Model two")])]),
                    group("fam-b", "Beta family", [leaf("m3", "Model three")])])]
        tree = master_detail_table(["Name"], roots; key=x -> x.key, master=x -> (h.td(x.name),),
            children=x -> x.kids, detail_url=x -> isempty(x.kids) ? "/detail/$(x.key)" : nothing,
            initially_open=x -> x.key == "all", searchable=true, expand_controls=true, id="tree")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
            const checks = [];
            const check = (name, ok) => checks.push([name, Boolean(ok)]);
            const row = k => document.getElementById('row-' + k);
            const root = document.getElementById('tree').closest('.htmxo-searchable-table');
            const button = label => Array.from(root.querySelectorAll('.htmxo-tree-controls > button')).find(b => b.textContent === label);
            const shown = () => Array.from(document.getElementById('tree').rows).filter(r => r.id.startsWith('row-') && !r.hidden).map(r => r.id.slice(4)).join(',');
            const input = root.querySelector('input[type="search"]');
            const filter = v => { input.value = v; input.dispatchEvent(new Event('input', {bubbles: true})); };
            const count = () => root.querySelector('[data-htmxo-table-count]').textContent;
            check('initial', shown() === 'all,fam-a,fam-b');
            check('initial-count', count() === '7 of 7 rows match · 4 in collapsed groups');
            button('Expand all').click();
            check('expand-all', shown() === 'all,fam-a,grp-a,m1,m2,fam-b,m3');
            check('expand-glyphs', row('grp-a').querySelector('[data-htmxo-tree-toggle]').getAttribute('aria-expanded') === 'true');
            check('details-stay-closed', document.getElementById('detail-m1').hidden);
            await new Promise(r => setTimeout(r, 200));
            check('lazy-stays-lazy', !document.querySelector('[data-loaded="1"]'));
            button('Collapse all').click();
            check('collapse-all', shown() === 'all');
            check('collapse-all-count', count() === '7 of 7 rows match · 6 in collapsed groups');
            // A user's own branch choice before searching...
            row('all').querySelector('[data-htmxo-tree-toggle]').click();
            row('fam-b').querySelector('[data-htmxo-tree-toggle]').click();
            check('user-state', shown() === 'all,fam-a,fam-b,m3');
            // ...while a search reveals every match below a matching group.
            filter('alpha');
            check('search-reveals', shown() === 'all,fam-a,grp-a,m1,m2');
            button('Collapse all').click();
            check('search-collapse-keeps-matches', shown() === 'all,fam-a,grp-a');
            check('search-collapse-state', row('grp-a').querySelector('[data-htmxo-tree-toggle]').getAttribute('aria-expanded') === 'false' &&
                row('fam-a').querySelector('[data-htmxo-tree-toggle]').getAttribute('aria-expanded') === 'true');
            // Collapsing does not change the count: the five matching rows (the
            // groups on their path included) still match, folded or not; the
            // note says the two below the folded group are in it.
            check('count-ignores-collapse', count() === '5 of 7 rows match · 2 in collapsed groups');
            button('Expand all').click();
            check('search-expand', shown() === 'all,fam-a,grp-a,m1,m2');
            button('Collapse all').click();
            filter('');
            check('clear-restores-user-state', shown() === 'all,fam-a,fam-b,m3');
            filter('alpha');
            check('collapse-ends-with-search', shown() === 'all,fam-a,grp-a,m1,m2');
            filter('');
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(tree, driver;
            extra_head=(sortable_table_js(), sortable_table_styles()),
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        requests = Ref(0)
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            if path == "/"
                HTTP.Response(200, ["Content-Type" => "text/html"], page)
            elseif startswith(path, "/detail/")
                requests[] += 1
                HTTP.Response(200, ["Content-Type" => "text/html"], "<p>loaded</p>")
            else
                HTTP.Response(404)
            end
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
                @test count(==('\n'), checks[1]) + 1 == 16
            end
            @test requests[] == 0
        finally
            close(server)
        end
    end
end

@testitem "a stock pico_page runs the table controls with nothing in extra_head" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        # The reported shape: a hierarchical, searchable table with Expand all /
        # Collapse all on a page shell the app did not add any table script to.
        leaf(k, name) = (; key=k, name, kids=())
        group(k, name, kids) = (; key=k, name, kids)
        roots = [group("all", "All models", [
                    group("fam-a", "Alpha family", [leaf("m1", "Model one"), leaf("m2", "Model two")]),
                    group("fam-b", "Beta family", [leaf("m3", "Model three")])])]
        tree = master_detail_table(["Name"], roots; key=x -> x.key, master=x -> (h.td(x.name),),
            children=x -> x.kids, detail=x -> isempty(x.kids) ? h.p("About $(x.name)") : nothing,
            initially_open=x -> x.key == "all", searchable=true, expand_controls=true, id="tree")
        scores = render_table((; name=["b", "a", "c"], score=[2, 1, 3]); id="scores")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
            const checks = [];
            const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
            const row = k => document.getElementById('row-' + k);
            const shown = () => Array.from(document.getElementById('tree').rows).filter(r => r.id.startsWith('row-') && !r.hidden).map(r => r.id.slice(4)).join(',');
            const root = document.getElementById('tree').closest('.htmxo-searchable-table');
            check('runtime', ['sortTable', 'htmxoTreeToggle', 'htmxoTreeAll', 'htmxoFilterTable', 'downloadTableCsv',
                'htmxoMdToggle'].every(f => typeof window[f] === 'function'));
            check('initial', shown() === 'all,fam-a,fam-b');
            row('fam-b').querySelector('[data-htmxo-tree-toggle]').click();
            check('toggle', shown() === 'all,fam-a,fam-b,m3');
            root.querySelector('button[onclick="htmxoTreeAll(this, true)"]').click();
            check('expand-all', shown() === 'all,fam-a,m1,m2,fam-b,m3');
            root.querySelector('button[onclick="htmxoTreeAll(this, false)"]').click();
            check('collapse-all', shown() === 'all');
            const input = root.querySelector('input[type="search"]');
            input.value = 'three'; input.dispatchEvent(new Event('input', {bubbles: true}));
            check('search', shown() === 'all,fam-b,m3' &&
                root.querySelector('[data-htmxo-table-count]').textContent === '3 of 6 rows match');
            // The detail-cell reset (sortable_table_styles) and the caption
            // layout (caption_style) apply.
            check('detail-cell-reset', getComputedStyle(document.querySelector('#detail-m1 > td')).paddingTop === '0px');
            check('caption-layout', getComputedStyle(document.querySelector('.caption-header')).display === 'flex');
            const body = document.getElementById('scores');
            const order = () => Array.from(body.rows).map(r => r.cells[0].textContent).join(',');
            body.closest('table').tHead.rows[0].cells[0].querySelector('.htmxo-sort-control').click();
            check('sort', order() === 'a,b,c');
            const createURL = URL.createObjectURL, anchorClick = HTMLAnchorElement.prototype.click;
            let blob = null;
            URL.createObjectURL = b => { blob = b; return 'blob:test'; };
            HTMLAnchorElement.prototype.click = function() {};
            try { body.closest('figure').querySelector('.caption-action').click(); } finally {
                URL.createObjectURL = createURL; HTMLAnchorElement.prototype.click = anchorClick;
            }
            const csv = blob ? await blob.text() : '';
            check('csv', csv.split(/\r?\n/)[0] === 'name,score' && csv.split(/\r?\n/)[1] === 'a,1');
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.join('\n');
            document.body.appendChild(result);
        });
        """))
        content = h.div(tree, scores, driver)
        for runtime in (:inline, :linked)
            dom = mktempdir() do directory
                copy_vendorfiles(joinpath(directory, "vendor"))
                fixture = joinpath(directory, "page.html")
                # The stock shell, with Pico and htmx from the vendor copies.
                write(fixture, repr("text/html", HTMXObjects.pico_page(content; assets="vendor",
                    pico_version=HTMXObjects._PICO_VERSION, runtime)))
                profile = joinpath(directory, "profile")
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile file://$fixture`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                for line in lines
                    @test endswith(line, ":true")
                end
                @test length(lines) == 10
            end
        end
    end
end

@testitem "a branch's own ▸/▾ names its row, also on group rows the browser builds" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        leaf(k, name) = (; key=k, name, kids=())
        roots = [(; key="ituri", name="Ituri", kids=[leaf("bunia", "Bunia"), leaf("mambasa", "Mambasa")]),
                 (; key="nk", name="Nord-Kivu", kids=[leaf("beni", "Beni")])]
        # Labels that are links: each branch gets a ▸/▾ of its own.
        tree = master_detail_table(["Region"], roots; key=x -> x.key,
            master=x -> (h.td(h.a(x.name; href="#$(x.key)")),), children=x -> x.kids,
            detail_url=x -> isempty(x.kids) ? "/detail/$(x.key)" : nothing,
            initially_open=true, searchable=true, expand_controls=true, id="tree")
        # A sum in the first column: a group row's ▸/▾ sits beside it, and its
        # name is in the next column. The browser builds the rows of a regroup.
        items = [(; id="p$i", name="Place $i", prov=i <= 2 ? "North" : "South", cases=10i) for i in 1:4]
        grouped = master_detail_table(["Cases", "Name", "Province"], items; key=it -> it.id,
            master=it -> (h.td(string(it.cases)), h.td(it.name), h.td(it.prov)), detail=it -> h.p("about $(it.id)"),
            groupings=["Keine" => nothing, "Province" => it -> it.prov], group_by="Province",
            group_summary=["Cases" => ColumnSummary(:sum, it -> it.cases)], searchable=true, id="grouped",
            texts=table_texts(:de))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
            const checks = [];
            const check = (name, ok) => checks.push([name, Boolean(ok)]);
            const settle = () => new Promise(r => setTimeout(r, 100));
            const toggles = id => Array.from(document.getElementById(id).querySelectorAll('[data-htmxo-tree-toggle]'));
            const names = id => toggles(id).map(b => b.getAttribute('aria-label')).join('|');
            const count = id => document.getElementById(id).closest('.htmxo-searchable-table').querySelector('[data-htmxo-table-count]').textContent;
            check('tree-names', names('tree') === 'Toggle child rows of Ituri|Toggle child rows of Nord-Kivu');
            check('tree-count', count('tree') === '5 of 5 rows match');
            document.querySelector('button[onclick="htmxoTreeAll(this, false)"]').click();
            await settle();
            check('tree-collapsed-count', count('tree') === '5 of 5 rows match · 3 in collapsed groups');
            // The name stays; the state is aria-expanded.
            check('tree-names-kept', names('tree') === 'Toggle child rows of Ituri|Toggle child rows of Nord-Kivu' &&
                toggles('tree').every(b => b.getAttribute('aria-expanded') === 'false'));
            const german = 'Unterzeilen von North ein- oder ausblenden|Unterzeilen von South ein- oder ausblenden';
            check('server-group-names', names('grouped') === german);
            check('server-group-count', count('grouped') === '4 von 4 Zeilen gefunden · 4 in eingeklappten Gruppen');
            const wrapper = document.getElementById('grouped').closest('[data-htmxo-grouped]');
            htmxoRegroup(wrapper, []);
            await settle();
            check('flat-count', count('grouped') === '4 von 4 Zeilen gefunden' && toggles('grouped').length === 0);
            htmxoRegroup(wrapper, ['Province']);
            await settle();
            check('browser-group-names', names('grouped') === german);
            check('browser-group-count', count('grouped') === '4 von 4 Zeilen gefunden · 4 in eingeklappten Gruppen');
            toggles('grouped')[0].click();
            await settle();
            check('opened-group-count', count('grouped') === '4 von 4 Zeilen gefunden · 2 in eingeklappten Gruppen' &&
                names('grouped') === german);
            const result = document.createElement('pre'); result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(tree, grouped, driver;
            extra_head=(sortable_table_js(), sortable_table_styles()),
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            HTTP.URI(req.target).path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html"], page) : HTTP.Response(404)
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
                @test count(==('\n'), checks[1]) + 1 == 10
            end
        finally
            close(server)
        end
    end
end
