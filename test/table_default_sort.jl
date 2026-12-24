@testmodule DefaultSortFixtures begin
    using HTMXObjects
    import HTMXObjects: h
    export row_ids, value_row, pinned_pairs, TREE, tree_table, ITEMS, grouped_table, keyed_rows, keyed_table, regimen_rows

    # The ids of a rendered table's rows, in document order; the group-row
    # `<template>` a regroupable table carries is no row.
    row_ids(html) = [m[1] for m in eachmatch(r"<tr[^>]* id=\"([^\"]+)\"", replace(html, r"<template.*?</template>"s => ""))]
    # A section row as the snag reported it: a label and its estimate.
    value_row(label, v) = h.tr(id="row-$label")(h.td(label), h.td(string(v); data_sort_value=string(v)))

    # Master/detail pairs, "c" pinned, and a full-width row with no cell in
    # the sorted column.
    function pinned_pairs()
        rows = Any[h.tr(h.td("Abschnitte"; colspan="2"))]
        for (k, v, pin) in (("a", 1, false), ("b", 3, false), ("c", 2, true), ("d", 4, false))
            attrs = pin ? (; data_htmxo_pinned="") : k == "d" ? (; data_htmxo_pinned="false") : (;)
            append!(rows, master_detail_pair(k, (h.td(k), h.td(string(v); data_sort_value=string(v))),
                h.p("detail $k"), 2; master_attrs=attrs))
        end
        rows
    end

    # A tree whose siblings come in the wrong order on both levels.
    const TREE = [
        (; key="small", name="Small", n=29.0, children=[(; key="s1", name="S1", n=9.0, children=()),
                                                       (; key="s2", name="S2", n=20.0, children=())]),
        (; key="big", name="Big", n=1234.5, children=[(; key="b1", name="B1", n=34.5, children=()),
                                                     (; key="b2", name="B2", n=1200.0, children=())]),
    ]
    tree_table(; kw...) = master_detail_table(["Gebiet", "Beschäftigte"], TREE;
        key=x -> x.key, master=x -> (h.td(x.name), number_cell(x.n)), children=x -> x.children,
        detail=x -> isempty(x.children) ? h.p("Detail ", x.name) : nothing, kw...)

    # Big (sum 1234.5) is listed first and Small (sum 29) second; the leaves of
    # each in the wrong order.
    const ITEMS = [(; id="b", bez="Big", n=34.5), (; id="a", bez="Small", n=9.0),
                   (; id="d", bez="Big", n=1200.0), (; id="c", bez="Small", n=20.0)]
    grouped_table(; id="g", texts=table_texts(:de), kw...) = master_detail_table(["Gebiet", "Beschäftigte"], ITEMS;
        id, key=t -> id * t.id, master=t -> (h.td(t.id), number_cell(t.n; texts)),
        groupings=["Keine" => nothing, "Bezirk" => t -> t.bez], group_by=["Bezirk"],
        group_summary=["Beschäftigte" => ColumnSummary(:sum, t -> t.n; digits=1)],
        detail=t -> h.p("Detail ", t.id), texts, kw...)

    # Hand-built cells with two sort keys; "z" has no lower bound.
    keyed_rows() = [h.tr(id="row-$k")(h.td(k), h.td("$est ($(lo)–$hi)"; sort_values(est, lo, hi)...))
                    for (k, est, lo, hi) in (("x", 5, 4, 6), ("y", 3, 1, 9), ("z", 4, missing, 5))]
    keyed_table(; kw...) = sortable_table(["Zone", ColumnSpec("Estimate"; sort_keys=["Estimate", "Lower", "Upper"])],
        keyed_rows(); kw...)

    # Dosing regimens as the snag reported them: every text starts with 2.
    regimen_rows() = [h.tr(id="row-$k")(h.td(t)) for (k, t) in
                      (("a", "2 x 10"), ("b", "2 x 15"), ("c", "2 x 25"), ("d", "2 x 35"), ("e", "2 x 45"), ("f", "2 x 5"))]
end

@testitem "default_sort writes the rows in the order its header shows" setup=[DefaultSortFixtures] tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    # The reported table: sections in letter order, sorted by their estimate.
    rows = [value_row(l, v) for (l, v) in (("B", 0.0), ("C", 0.0), ("D", 0.047), ("E", 0.0), ("F", 46.5))]
    headers = ["Abschnitt", "Beschäftigte"]
    desc = sortable_table(headers, rows; default_sort=2 => :desc)
    # Equal estimates keep the order the rows came in, in either direction.
    @test row_ids(repr("text/html", desc)) == ["row-F", "row-D", "row-B", "row-C", "row-E"]
    @test row_ids(repr("text/html", sortable_table(headers, rows; default_sort="Beschäftigte"))) ==
        ["row-B", "row-C", "row-E", "row-D", "row-F"]
    # Without default_sort the rows stay as given.
    @test row_ids(repr("text/html", sortable_table(headers, rows))) == ["row-B", "row-C", "row-D", "row-E", "row-F"]
    # ?plain and PDF read the same order.
    md = to_markdown_string(desc)
    at(s) = first(findfirst(s, md))
    @test at("| F |") < at("| D |") < at("| B |") < at("| C |") < at("| E |")
    # render_table forwards it.
    rt = repr("text/html", render_table((name=["a", "b", "c"], score=[2, 3, 1]); default_sort=2 => :desc, download=false))
    @test first(findfirst(">b<", rt)) < first(findfirst(">a<", rt)) < first(findfirst(">c<", rt))
    # The caller's rows are left as they were.
    @test [HTMXObjects._row_id(r) for r in rows] == ["row-B", "row-C", "row-D", "row-E", "row-F"]

    # A cell without a sort value sorts by its text: numbers by the number
    # they start with, other text alphabetically, case and accents aside
    # (lower case first), punctuation before digits before letters.
    texts = [h.tr(id="row-$i")(h.td(t)) for (i, t) in enumerate(["beta", "Alpha", "10 Tsd.", "Äpfel", "–", "alpha", "9 Tsd."])]
    @test row_ids(repr("text/html", sortable_table(["Name"], texts; default_sort=1))) ==
        ["row-5", "row-7", "row-3", "row-6", "row-2", "row-4", "row-1"]
    # A number cell sorts by its exact number, not by its German text.
    de = [h.tr(id="row-$i")(number_cell(x; texts=table_texts(:de))) for (i, x) in enumerate([29.0, 1234.5, 1.5])]
    @test row_ids(repr("text/html", sortable_table(["n"], de; default_sort=1 => :desc))) == ["row-2", "row-1", "row-3"]
    # The JavaScript `parseFloat` the browser applies.
    @test HTMXObjects._js_parse_float("12 Tsd.") == 12 && HTMXObjects._js_parse_float(".5x") == 0.5 &&
        HTMXObjects._js_parse_float("1e400") == Inf && isnan(HTMXObjects._js_parse_float("–3")) &&
        HTMXObjects._js_parse_float("-Infinity") == -Inf
end

@testitem "default_sort preserves equal numeric keys without comparing their spelling" setup=[DefaultSortFixtures] tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    order(rows, dir=:asc) = row_ids(repr("text/html", sortable_table(["Value"], rows; default_sort=1 => dir)))
    # Every zero is the same sort value. Keep its sign in the source and CSV.
    zeros = [0.0, -0.0, 0.0, -0.0]
    for cell in (number_cell, x -> h.td("0.000"; data_sort_value=string(x)),
                 x -> h.td("0.000"; data_htmxo_number=string(x)))
        rows = [h.tr(id="row-$i")(cell(x)) for (i, x) in enumerate(zeros)]
        for dir in (:asc, :desc)
            @test order(rows, dir) == ["row-$i" for i in 1:4]
        end
        @test [HTMXObjects._row_id(r) for r in rows] == ["row-$i" for i in 1:4]
    end
    @test isequal(zeros, [0.0, -0.0, 0.0, -0.0])

    # Equal explicit numbers may have different decimal/exponent spellings.
    keys = ["2.50", "2.5", "25e-1", "+2.500", "Infinity", "+Infinity", "-Infinity", " -0.0 ", "0"]
    rows = [h.tr(id="row-$i")(h.td("label $i"; data_sort_value=k)) for (i, k) in enumerate(keys)]
    @test order(rows) == ["row-$i" for i in [7, 8, 9, 1, 2, 3, 4, 5, 6]]
    @test order(rows, :desc) == ["row-$i" for i in [5, 6, 1, 2, 3, 4, 8, 9, 7]]

    # Ordinary text retains the text tie-break. At the same leading number,
    # numeric keys precede text ascending, with stable ties in either direction.
    mixed = [h.tr(id="row-a")(h.td("2.50")),
             h.tr(id="row-b")(h.td("numeric"; data_sort_value="2.50")),
             h.tr(id="row-c")(h.td("2.5")),
             h.tr(id="row-d")(number_cell(2.5)),
             h.tr(id="row-e")(h.td("2.5 x 10")),
             h.tr(id="row-f")(h.td("label"; data_sort_value="2.5 x 5", data_htmxo_number="99"))]
    @test order(mixed) == ["row-b", "row-d", "row-c", "row-f", "row-e", "row-a"]
    @test order(mixed, :desc) == ["row-a", "row-e", "row-f", "row-c", "row-b", "row-d"]
    # Every permutation of equal numeric spellings and one text label has the
    # same category order; equality must not depend on which pair is compared.
    for indices in ((1,2,3), (1,3,2), (2,1,3), (2,3,1), (3,1,2), (3,2,1))
        triple = mixed[[2, 4, 3]][collect(indices)]
        numeric_ids = filter(!=("row-c"), [HTMXObjects._row_id(r) for r in triple])
        @test order(triple) == [numeric_ids; "row-c"]
        @test order(triple, :desc) == ["row-c"; numeric_ids]
    end

    # data-sort-value wins over data-htmxo-number, including a nonnumeric key.
    overridden = [h.tr(id="row-a")(h.td("first"; data_sort_value="z", data_htmxo_number="0")),
                  h.tr(id="row-b")(h.td("second"; data_sort_value="a", data_htmxo_number="1"))]
    @test order(overridden) == ["row-b", "row-a"]
    # A numeric prefix is not a complete explicit number.
    prefix = [h.tr(id="row-$i")(h.td("value"; data_sort_value=k)) for (i,k) in enumerate(["2 x 10", "2 x 5"])]
    @test order(prefix) == ["row-2", "row-1"]
end

@testitem "default_sort orders texts that start with the same number by their texts" setup=[DefaultSortFixtures] tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    order(ds) = row_ids(repr("text/html", sortable_table(["Regimen"], regimen_rows(); default_sort=ds)))
    # All start with 2: the rest decides, its numbers by value.
    @test order(1) == ["row-f", "row-a", "row-b", "row-c", "row-d", "row-e"]
    @test order(1 => :desc) == ["row-e", "row-d", "row-c", "row-b", "row-a", "row-f"]
    # The leading number still comes first.
    mixed = [h.tr(id="row-$k")(h.td(t)) for (k, t) in (("a", "10 x 1"), ("b", "2 x 10"), ("c", "2 x 5"), ("d", "x 5"))]
    @test row_ids(repr("text/html", sortable_table(["Regimen"], mixed; default_sort=1))) == ["row-c", "row-b", "row-a", "row-d"]
    # What the browser's `Intl.Collator(undefined, {numeric: true}).compare`
    # answers (node 24, ICU 78.3): a run of digits compares as its number,
    # leading zeros aside.
    numeric(a, b) = cmp(HTMXObjects._collation_key(a; numeric=true), HTMXObjects._collation_key(b; numeric=true))
    for (a, b, c) in (("2 x 5", "2 x 10", -1), ("2 x 45", "2 x 5", 1), ("01", "1", 0), ("2 x 05", "2 x 5", 0),
                      ("00", "0", 0), ("001 a", "1 b", -1), ("2.5", "2.50", -1), ("2 x 1.5", "2 x 1.25", -1),
                      ("a10", "a9", 1), ("10", "1e1", 1), ("x-5", "x-10", -1), ("1 10a", "1 9b", 1),
                      ("1,000", "1,5", -1), ("1 99999999999999999999", "1 100000000000000000000", -1),
                      ("2 x5", "2 x 5", 1), ("2 mg", "2 Mg", -1), ("1 ab", "1 Ab", -1), ("1 é", "1 e", 1))
        @test numeric(a, b) == c
    end
    # Without `numeric`, digits compare one by one as before.
    @test cmp(HTMXObjects._collation_key("2 x 5"), HTMXObjects._collation_key("2 x 10")) == 1
end

@testitem "default_sort keeps detail rows, pins and rows without the cell" setup=[DefaultSortFixtures] tags=[:unit] begin
    using HTMXObjects
    html = repr("text/html", sortable_table(["Name", "Value"], pinned_pairs(); default_sort=2 => :desc))
    # The full-width row has no cell in the column and stays first, where the
    # browser's sort leaves it; the pinned row leads the sorted ones; every
    # detail row stays under its master; `data-htmxo-pinned="false"` pins nothing.
    @test row_ids(html) == ["row-c", "detail-c", "row-d", "detail-d", "row-b", "detail-b", "row-a", "detail-a"]
    @test first(findfirst("Abschnitte", html)) < first(findfirst("id=\"row-c\"", html))
    # Pinned first in either direction.
    asc = row_ids(repr("text/html", sortable_table(["Name", "Value"], pinned_pairs(); default_sort=2)))
    @test asc == ["row-c", "detail-c", "row-a", "detail-a", "row-b", "detail-b", "row-d", "detail-d"]
end

@testitem "default_sort sorts by a named sort key, missing values last" setup=[DefaultSortFixtures] tags=[:unit] begin
    using HTMXObjects
    order(ds) = row_ids(repr("text/html", keyed_table(; default_sort=ds)))
    @test order("Estimate") == ["row-y", "row-z", "row-x"]
    @test order((col="Estimate", key="Lower", dir=:asc)) == ["row-y", "row-x", "row-z"]
    @test order((col="Estimate", key="Lower", dir=:desc)) == ["row-x", "row-y", "row-z"]
    @test order((col=2, key="Upper", dir=:desc)) == ["row-y", "row-x", "row-z"]
    @test HTMXObjects._sort_values_parse("[1, \"a\\\"b\\u00e9\", null, -2.5e3]") == Any[1.0, "a\"bé", nothing, -2500.0]
    # refused: a cell whose sort values are not a flat JSON array cannot be ordered.
    @test_throws ArgumentError HTMXObjects._sort_values_parse("[1, [2]]")
end

@testitem "default_sort orders a tree's siblings and a grouped table's groups" setup=[DefaultSortFixtures] tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: to_markdown_string
    tree = tree_table(; default_sort=2 => :desc)
    # Each set of siblings sorted, each subtree written whole.
    @test row_ids(repr("text/html", tree)) == ["row-big", "row-b2", "detail-b2", "row-b1", "detail-b1",
                                              "row-small", "row-s2", "detail-s2", "row-s1", "detail-s1"]
    # The details written after the table follow the rows.
    md = to_markdown_string(tree)
    at(s) = first(findfirst(s, md))
    @test at("**B2**") < at("**B1**") < at("**S2**") < at("**S1**")
    # Unsorted, the details keep the items' order.
    plain = to_markdown_string(tree_table())
    @test first(findfirst("**S1**", plain)) < first(findfirst("**B1**", plain))

    # Grouped: the groups by their sums (German text, exact number), the leaves by theirs.
    html = repr("text/html", grouped_table(; default_sort=2 => :desc))
    @test filter(id -> startswith(id, "row-"), row_ids(html)) ==
        ["row-g--group--Big", "row-group--Big--gd", "row-group--Big--gb", "row-g--group--Small", "row-group--Small--gc", "row-group--Small--ga"]
    @test first(findfirst("1.234,5", html)) < first(findfirst("29,0", html))
    # Without default_sort, groups and leaves come as listed.
    @test filter(id -> startswith(id, "row-"), row_ids(repr("text/html", grouped_table()))) ==
        ["row-g--group--Big", "row-group--Big--gb", "row-group--Big--gd", "row-g--group--Small", "row-group--Small--ga", "row-group--Small--gc"]
end

@testitem "default_sort writes the order the browser's sort gives browser" setup=[DefaultSortFixtures, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        texts = [h.tr(id="t-$i")(h.td(t)) for (i, t) in enumerate(["beta", "Alpha", "10 Tsd.", "Äpfel", "–", "alpha", "9 Tsd."])]
        zero_rows = [h.tr(id="zero-$i")(h.td(string(i)), number_cell(x)) for (i,x) in enumerate([0.0, -0.0, 0.0, -0.0])]
        spellings = ["2.50", "2.5", "25e-1", "+2.500", "Infinity", "+Infinity", "-Infinity", " -0.0 ", "0"]
        spelling_rows = [h.tr(id="spelling-$i")(h.td("label $i"; data_sort_value=k)) for (i,k) in enumerate(spellings)]
        mixed_rows = [h.tr(id="mixed-a")(h.td("2.50")),
                      h.tr(id="mixed-b")(h.td("numeric"; data_sort_value="2.50")),
                      h.tr(id="mixed-c")(h.td("2.5")),
                      h.tr(id="mixed-d")(number_cell(2.5)),
                      h.tr(id="mixed-e")(h.td("2.5 x 10")),
                      h.tr(id="mixed-f")(h.td("label"; data_sort_value="2.5 x 5", data_htmxo_number="99"))]
        tables = h.div(
            sortable_table(["Row", "Value"], zero_rows; id="zeros", default_sort=2),
            sortable_table(["Value"], spelling_rows; id="spellings", default_sort=1),
            sortable_table(["Value"], mixed_rows; id="mixed", default_sort=1),
            sortable_table(["Abschnitt", "Beschäftigte"],
                [value_row(l, v) for (l, v) in (("B", 0.0), ("C", 0.0), ("D", 0.047), ("E", 0.0), ("F", 46.5))];
                id="flat", default_sort=2 => :desc),
            sortable_table(["Name"], texts; id="text", default_sort=1),
            sortable_table(["Regimen"], regimen_rows(); id="regimen", default_sort=1),
            sortable_table(["Regimen"], regimen_rows(); id="regimen-desc", default_sort=1 => :desc),
            sortable_table(["Name", "Value"], pinned_pairs(); id="pins", default_sort=2 => :desc),
            keyed_table(; id="keyed", default_sort=(col="Estimate", key="Lower", dir=:asc)),
            tree_table(; id="tree", default_sort=2 => :desc),
            grouped_table(; id="g", default_sort=2 => :desc),
            grouped_table(; id="e", texts=table_texts(:en), default_sort=2 => :desc))
        # The browser applies each table's stamped sort itself (`htmxoResort`,
        # what a regroup or a row update runs): the rows must not move. Then
        # the grouped tables regroup to the flat view and back.
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
            const checks = [];
            const rows = id => Array.from(document.getElementById(id).rows).map(r => r.id || r.textContent.trim()).join(',');
            for (const id of ['zeros', 'spellings', 'mixed', 'flat', 'text', 'regimen', 'regimen-desc', 'pins', 'keyed', 'tree', 'g', 'e']) {
                const before = rows(id);
                htmxoResort(document.getElementById(id).closest('table'));
                const after = rows(id);
                checks.push(id + ':' + (before === after ? 'true' : 'false ' + before + ' VS ' + after));
            }
            // Real header clicks retain equal-key order in both directions.
            const orders = [
                ['zeros', 'zero-1,zero-2,zero-3,zero-4', 'zero-1,zero-2,zero-3,zero-4'],
                ['spellings', 'spelling-7,spelling-8,spelling-9,spelling-1,spelling-2,spelling-3,spelling-4,spelling-5,spelling-6',
                    'spelling-5,spelling-6,spelling-1,spelling-2,spelling-3,spelling-4,spelling-8,spelling-9,spelling-7'],
                ['mixed', 'mixed-b,mixed-d,mixed-c,mixed-f,mixed-e,mixed-a', 'mixed-a,mixed-e,mixed-f,mixed-c,mixed-b,mixed-d']
            ];
            for (const [id, ascending, descending] of orders) {
                const table = document.getElementById(id).closest('table');
                const header = table.querySelector('th[aria-sort]');
                checks.push(id + '-initial:' + (rows(id) === ascending));
                const click = () => (header.querySelector('button') || header).click();
                click();
                checks.push(id + '-descending:' + (rows(id) === descending && header.getAttribute('aria-sort') === 'descending'));
                click();
                checks.push(id + '-ascending:' + (rows(id) === ascending && header.getAttribute('aria-sort') === 'ascending'));
            }
            // CSV follows the DOM order and keeps the exact signed values.
            const createURL = URL.createObjectURL, anchorClick = HTMLAnchorElement.prototype.click;
            let blob = null;
            URL.createObjectURL = b => { blob = b; return 'blob:test'; };
            HTMLAnchorElement.prototype.click = function() {};
            try { downloadTableCsv(document.getElementById('zeros'), 'zeros.csv'); }
            finally { URL.createObjectURL = createURL; HTMLAnchorElement.prototype.click = anchorClick; }
            const csv = blob ? await blob.text() : '';
            const data = csv.trim().split(/\r?\n/).slice(1).map(line => line.split(','));
            checks.push('zeros-csv:' + (JSON.stringify(data) === JSON.stringify([['1','0.0'],['2','-0.0'],['3','0.0'],['4','-0.0']])));
            for (const id of ['g', 'e']) {
                const before = rows(id);
                const pills = () => document.getElementById(id).closest('[data-htmxo-grouped]').querySelector('.htmxo-group-pills');
                htmxoGroupRequest(pills(), [], null);
                htmxoGroupRequest(pills(), ['Bezirk'], null);
                const after = rows(id);
                checks.push(id + '-regroup:' + (before === after ? 'true' : 'false ' + before + ' VS ' + after));
            }
            const pre = document.createElement('pre'); pre.id = 'checks'; pre.textContent = checks.join('\n');
            document.body.appendChild(pre);
        });
        """))
        page = repr("text/html", htmx(tables, driver; hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            HTTP.Response(200, ["Content-Type" => "text/html"], page)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=15000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                lines = split(checks[1], '\n')
                for line in lines
                    @test endswith(line, ":true")
                end
                @test length(lines) == 24
            end
        finally
            close(server)
        end
    end
end

@testitem "an empty number cell sorts last in the browser both ways, and has no ratio" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using HTMXObjects, HTMXObjects.BrowserChecks
        import HTMXObjects: h
        values = ["a" => 2.0, "b" => missing, "c" => 1.0, "d" => -3.0]
        rows(cell) = [h.tr(id=string(n))(h.td(n), cell(n, x), number_cell(4.0)) for (n, x) in values]
        sorted = sortable_table(["Name", "Value", "Four"], rows((n, x) -> number_cell(x)); id="sorted", default_sort=2,
            relative_to=RelativeTo(2:3))
        mktempdir() do dir
            page = joinpath(dir, "page.html")
            copy_vendorfiles(joinpath(dir, "vendor"); packages=(:pico,))
            write(page, repr("text/html", htmx(h.main(sorted); assets="vendor", pico_version=HTMXObjects._PICO_VERSION,
                htmx_version=nothing, hyperscript_version=nothing, preload_version=nothing)))
            with_browser() do b
                @test open_page(b, "file://$page"; ready="window.htmxoResort")
                names() = evaluate(b, "Array.from(document.getElementById('sorted').rows).map(r => r.id).join('')")
                click() = evaluate(b, "(th => (th.querySelector('button') || th).click())(document.getElementById('sorted').closest('table').querySelector('th[aria-sort]'))")
                @test names() == "dcab"
                evaluate(b, "htmxoResort(document.getElementById('sorted').closest('table'))")
                @test names() == "dcab"
                click()
                @test names() == "acdb"
                click()
                @test names() == "dcab"
                # Relative to the other column, no value has no ratio.
                evaluate(b, "(s => { s.value = 'Four'; s.dispatchEvent(new Event('change', { bubbles: true })); })(document.querySelector('select[data-htmxo-relative-select]'))")
                cell(n) = evaluate(b, "document.getElementById('$n').cells[1].textContent.trim()")
                @test wait_for(b, "document.getElementById('a').cells[1].textContent.includes('0.5')")
                @test cell("b") == "–" && names() == "dcab"
            end
        end
    end
end
