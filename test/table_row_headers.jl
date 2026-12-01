using TestItemRunner

# Row headers (todo `0s4mptb`, from snag `static-tables-ca-e2b5a967`; shape:
# user decision `0gib9kb`). A table's cells that name their rows are
# `<th scope="row">`, so a screen reader says the row's label with each value
# as the reader moves down a column (WCAG 1.3.1, technique H63):
# `master_detail_table`'s first cell by default, `render_table`'s first column
# when it holds text, and the column a call names with `row_header`.

@testitem "row_header marks one column's cells as their rows' headers" tags=[:unit] begin
    using HTMXObjects
    body(x) = match(r"<tbody.*?</tbody>"s, repr("text/html", x)).match
    rows = [h.tr(h.td("Clearance"), h.td("3.2")), h.tr(h.td("Volume"; class="v"), h.td("41")),
            h.tr(h.th("Own"; scope="rowgroup"), h.td("1")), h.tr(h.th("Bare"), h.td("2")),
            h.tr(h.td("spans"; colspan="2")), h.tr(; id="detail-x")(h.td("detail"; colspan="2"))]
    headers = ["Parameter", "Estimate"]
    # Hand-built rows have no row header unless the call names the column:
    # the helper cannot tell what a pre-built cell holds.
    plain = body(sortable_table(headers, rows))
    @test !contains(plain, "scope=\"row\"") && contains(plain, "<td>Clearance</td>")
    @test body(sortable_table(headers, rows; row_header=false)) == plain
    @test body(sortable_table(headers, rows; row_header=nothing)) == plain
    # `true` is the first column. The cell keeps its attributes and content; a
    # `<th>` that states its own scope is the caller's; a row of one cell has
    # no other cell to name; a `detail-<key>` companion is no cell of a column.
    @test body(sortable_table(headers, rows; row_header=true)) == "<tbody>" *
        "<tr><th scope=\"row\">Clearance</th><td>3.2</td></tr>" *
        "<tr><th class=\"v\" scope=\"row\">Volume</th><td>41</td></tr>" *
        "<tr><th scope=\"rowgroup\">Own</th><td>1</td></tr>" *
        "<tr><th scope=\"row\">Bare</th><td>2</td></tr>" *
        "<tr><td colspan=\"2\">spans</td></tr>" *
        "<tr id=\"detail-x\"><td colspan=\"2\">detail</td></tr></tbody>"
    # A position or a label names another column; a row whose cell spans into
    # it has no cell starting there.
    second = "<tbody><tr><td>Clearance</td><th scope=\"row\">3.2</th></tr>" *
        "<tr><td class=\"v\">Volume</td><th scope=\"row\">41</th></tr>" *
        "<tr><th scope=\"rowgroup\">Own</th><th scope=\"row\">1</th></tr>" *
        "<tr><th>Bare</th><th scope=\"row\">2</th></tr>" *
        "<tr><td colspan=\"2\">spans</td></tr>" *
        "<tr id=\"detail-x\"><td colspan=\"2\">detail</td></tr></tbody>"
    @test body(sortable_table(headers, rows; row_header=2)) == second
    @test body(sortable_table(headers, rows; row_header="Estimate")) == second
    @test body(sortable_table(headers, rows; row_header=:Estimate)) == second
    # Under a `header_groups` heading a leaf is named "Group / Leaf", as
    # `hidden_columns` names it.
    grouped = sortable_table(["Model", "Ratio", "Wren", "Ratio", "Wren"],
        [h.tr(h.td("m"), h.td("1"), h.td("2"), h.td("3"), h.td("4"))];
        header_groups=["Primal" => 2:3, "Gradient" => 4:5], row_header="Gradient / Ratio")
    @test body(grouped) == "<tbody><tr><td>m</td><td>1</td><td>2</td><th scope=\"row\">3</th><td>4</td></tr></tbody>"
    # The caller's rows are copied, never changed.
    @test HTMXObjects.HTMX.tag(first(HTMXObjects.HTMX.children(rows[1]))) === :td
    # Refused: a column the table does not have, and anything that names none.
    for bad in ("Nope", :nope, 0, 3, 1.5, ["Parameter"])
        @test_throws ArgumentError sortable_table(headers, rows[1:2]; row_header=bad)
    end
    message = try
        sortable_table(headers, rows[1:2]; row_header="Nope")
    catch err
        sprint(showerror, err)
    end
    @test message == "ArgumentError: row_header: no column is named \"Nope\"; the columns are \"Parameter\", \"Estimate\""
    # Markdown has no row headers: the pipe table is the same.
    md(x) = repr("text/markdown", x)
    @test md(sortable_table(headers, rows[1:2]; row_header=true)) == md(sortable_table(headers, rows[1:2]))
end

@testitem "render_table's first column is the row header when it holds text" tags=[:unit] begin
    using HTMXObjects, Dates, JSON
    body(x) = match(r"<tbody.*?</tbody>"s, repr("text/html", x)).match
    first_cell(x) = match(r"<tbody><tr><(t[hd])[ >]", repr("text/html", x))[1]
    table(first; kw...) = render_table((; first, n=fill(1.5, length(first))); download=false, kw...)
    # Text, symbols and days name a row.
    @test body(table(["CL", "V"])) == "<tbody>" *
        "<tr><th scope=\"row\">CL</th><td data-sort-value=\"1.5\" data-htmxo-number=\"1.5\">1.5</td></tr>" *
        "<tr><th scope=\"row\">V</th><td data-sort-value=\"1.5\" data-htmxo-number=\"1.5\">1.5</td></tr></tbody>"
    @test first_cell(table([:a, :b])) == "th"
    @test first_cell(table([Date(2025, 1, 2)])) == "th"
    # Numbers, Booleans and intervals are data: a table of plain numbers has
    # no row header.
    @test first_cell(table([0.5, 1.0])) == "td"
    @test first_cell(table([1, 2])) == "td"
    @test first_cell(table([true, false])) == "td"
    @test first_cell(table([IntervalEstimate(1.0, 0.5, 2.0)])) == "td"
    @test !contains(body(table([0.5, 1.0])), "<th")
    # A column of codes that all stand for words reads as text; one whose
    # labels only name exceptions among formatted numbers is data; a column of
    # days kept as milliseconds is days.
    doses = [1 => "low", 2 => "high"]
    @test body(table([1, 2]; columns=["first" => ColumnSpec("Dose"; labels=doses)])) |>
        contains("<th data-sort-value=\"1\" scope=\"row\">low</th>")
    @test first_cell(table([1, 2]; columns=["first" => ColumnSpec("Dose"; digits=1, labels=[1 => "low"])])) == "td"
    @test first_cell(table([1.5698880e12]; columns=["first" => ColumnSpec("Day"; date=:short)])) == "th"
    # A name that is missing does not change what the column holds; a column
    # with no value at all names nothing.
    @test first_cell(table([missing, "b"])) == "th"
    @test first_cell(table([missing, missing])) == "td"
    # A table of one column has no other cell for a header to name.
    @test body(render_table((; name=["a", "b"]); download=false)) == "<tbody><tr><td>a</td></tr><tr><td>b</td></tr></tbody>"
    @test !contains(repr("text/html", render_table((; name=["a", "b"]); download=false, row_header=true)), "<th scope")
    @test !contains(repr("text/html", table(String[])), "scope=\"row\"")
    # The call decides: no row header, or another column, also a numeric one.
    @test first_cell(table(["CL", "V"]; row_header=false)) == "td"
    @test first_cell(table(["CL", "V"]; row_header=nothing)) == "td"
    @test body(table(["CL"]; row_header="n")) ==
        "<tbody><tr><td>CL</td><th data-sort-value=\"1.5\" data-htmxo-number=\"1.5\" scope=\"row\">1.5</th></tr></tbody>"
    @test first_cell(table([0.5, 1.0]; row_header=true)) == "th"
    @test_throws ArgumentError table(["CL"]; row_header="nope")
    # Search text, hover-link keys and the caption ride along as before.
    linked = repr("text/html", table(["CL", "V"]; link="pk", link_key=r -> r.first, search_text=r -> "x " * r.first))
    @test contains(linked, "<tr data-htmxo-search=\"x CL\" data-htmxo-link-key=\"CL\"><th scope=\"row\">CL</th>")
    # Markdown, which `?plain` and `pdf_report` read, has no row headers.
    @test repr("text/markdown", table(["CL", "V"])) == repr("text/markdown", table(["CL", "V"]; row_header=false))
    # A table the browser writes again says which column names its rows, so
    # the rows it writes are the rows the server wrote (`boundCell`).
    bound_table = HTMXObjects.BoundColumns(Any["x"], (; name=["a", "b"], v=[1.0, 2.0]), [:name, :v])
    html = repr("text/html", render_table(bound_table; download=false))
    spec = JSON.parse(replace(match(r"data-htmxo-bound-table=\"([^\"]*)\"", html)[1], "&quot;" => "\""))
    @test [get(c, "row_header", false) for c in spec["columns"]] == [true, false]
    @test contains(html, "<tbody><tr><th scope=\"row\">a</th>")
    off = repr("text/html", render_table(bound_table; download=false, row_header=false))
    @test !contains(off, "row_header") && !contains(off, "scope=\"row\"")
    lone = repr("text/html", render_table(HTMXObjects.BoundColumns(Any["x"], (; name=["a"],), [:name]); download=false))
    @test !contains(lone, "row_header") && !contains(lone, "scope=\"row\"")
    # The browser runtime writes the header cell from that description.
    js = repr("text/html", HTMXObjects.semantic_browser_script())
    @test contains(js, "document.createElement(c.row_header ? 'th' : 'td')") && contains(js, "td.setAttribute('scope', 'row')")
end

@testitem "a glossary links the terms in a row's header cell, as in the cells beside it" tags=[:unit] begin
    using HTMXObjects
    g = Glossary(["Prior" => "What a model assumes before it sees the data.", "median" => "The middle value."])
    table = render_table((; quantity=["Prior: individual reports", "Observed median"], value=["13", "9.5"]);
        columns=[:quantity => "median", :value => "Value"], download=false)
    html = repr("text/html", link_terms(h.main(table), g))
    body = match(r"<tbody.*</tbody>"s, html).match
    # The header cell is body text: its first use of each term links to its
    # entry, as a `<td>`'s does.
    @test occursin(r"<th scope=\"row\"><span class=\"htmxo-term\"><a [^>]*>Prior</a>", body)
    @test count("class=\"htmxo-term\"", body) == 2
    # A column header named after a term is still a label, explained by its ⓘ.
    head = match(r"<thead.*?</thead>"s, html).match
    @test !contains(head, "class=\"htmxo-term\"") && contains(head, "htmxo-column-help")
    # Without the header the same cells link the same terms.
    off = repr("text/html", link_terms(h.main(render_table((; quantity=["Prior: individual reports", "Observed median"],
        value=["13", "9.5"]); columns=[:quantity => "median", :value => "Value"], download=false, row_header=false)), g))
    @test count("class=\"htmxo-term\"", match(r"<tbody.*</tbody>"s, off).match) == 2
end

@testitem "a master_detail_table row's first cell is its row header, named by its label" tags=[:unit] begin
    using HTMXObjects
    html(x) = repr("text/html", x)
    row(page, id) = match(Regex("<tr [^>]*id=\"$id\"[^>]*>.*?</tr>", "s"), page).match
    items = [(; id="a", name="Alpha", v=1.5), (; id="b", name="Beta", v=22.25)]
    master = x -> (h.td(x.name), number_cell(x.v))
    flat = html(master_detail_table(["Name", "Value"], items; key=x -> x.id, master, detail=x -> "detail of " * x.name))
    # The cell holds the ▸ control too, so it names its label alone: a screen
    # reader says "Alpha", not "Details Alpha", with each of the row's values.
    @test contains(row(flat, "row-a"), "<th scope=\"row\" aria-labelledby=\"rowlabel-a\"><button type=\"button\" data-htmxo-detail-toggle=\"\"")
    @test contains(row(flat, "row-a"), "<span data-htmxo-row-label=\"\" id=\"rowlabel-a\">Alpha</span></th><td ")
    @test count("scope=\"row\"", flat) == 2
    # The detail row is no row of the data: it stays one spanning `<td>`.
    @test contains(flat, "<tr id=\"detail-a\" hidden=\"true\"><td colspan=\"2\">")
    # A label that is the control itself is the cell's only content, and
    # names it.
    labelled = html(master_detail_table(["Name", "Value"], items; key=x -> x.id, master, detail=x -> "d",
        detail_toggle=:label))
    @test contains(row(labelled, "row-a"), "<th scope=\"row\"><span data-htmxo-row-label=\"\"><button ")
    @test !contains(labelled, "aria-labelledby")
    # A cell the caller already wrote as a header is kept.
    own = html(master_detail_table(["Name", "Value"], items; key=x -> x.id, detail=x -> "d",
        master=x -> (h.th(x.name; scope="row", class="mine"), number_cell(x.v))))
    @test contains(row(own, "row-a"), "<th scope=\"row\" class=\"mine\"><button ")
    # `row_header=false` leaves every cell a `<td>`, as before.
    off = html(master_detail_table(["Name", "Value"], items; key=x -> x.id, master, detail=x -> "d", row_header=false))
    @test !contains(off, "scope=\"row\"") && !contains(off, "rowlabel-") &&
          contains(row(off, "row-a"), "<td><button type=\"button\" data-htmxo-detail-toggle=\"\"")
    # A tree: branches and leaves alike.
    tree = [(; id="g", name="Group", v=0.0, kids=[(; id="l1", name="Leaf one", v=1.0, kids=[]),
                                                    (; id="l2", name="Leaf two", v=2.0, kids=[])])]
    nested = html(master_detail_table(["Name", "Value"], tree; key=x -> x.id, children=x -> x.kids, master,
        detail=x -> isempty(x.kids) ? "leaf" : nothing, initially_open=true))
    @test all(id -> contains(row(nested, id), "<th scope=\"row\"><span data-htmxo-row-label=\"\"><button "), ("row-g", "row-l1", "row-l2"))
    # The level's indentation reaches the header cell, and the row controls
    # are styled in it.
    @test contains(nested, "> tr[aria-level=\"2\"] > :is(td, th):first-child { padding-inline-start:") ||
          contains(nested, "> tr[data-htmxo-level=\"2\"] > :is(td, th):first-child { padding-inline-start:")
    @test contains(nested, ":is(td, th) > button[data-htmxo-disclosure]")
    # A control's glyph is drawn by the stylesheet and is no part of a name.
    @test contains(nested, "[data-htmxo-tree-label]::before { content: \"▸\\2060\"; content: \"▸\\2060\" / \"\";")
end

@testitem "group rows, row updates and the browser's group template carry the row header" tags=[:unit] begin
    using HTMXObjects
    html(x) = repr("text/html", x)
    row(page, id) = match(Regex("<tr [^>]*id=\"$id\"[^>]*>.*?</tr>", "s"), page).match
    txs = [(; id="t1", party="Acme", amount=10.0), (; id="t2", party="Acme", amount=5.5), (; id="t3", party="Bolt", amount=1.0)]
    call(; kw...) = master_detail_table(["Tx", "Amount"], txs; key=t -> t.id, master=t -> (h.td(t.id), number_cell(t.amount)),
        detail=t -> "memo", groupings=["None" => nothing, "Party" => t -> t.party], group_by=["Party"], id="tx", kw...)
    page = html(call(; group_summary=["Amount" => ColumnSummary(:sum, t -> t.amount; digits=1)]))
    # A group row is named by its key and count, a leaf by its label.
    group = row(page, "row-tx--group--Acme")
    @test contains(group, "<th scope=\"row\"><span data-htmxo-row-label=\"\"><button type=\"button\" data-htmxo-tree-toggle=\"\"")
    leaf = row(page, "row-group--Acme--t1")
    @test contains(leaf, "<th scope=\"row\"><span data-htmxo-row-label=\"\"><button type=\"button\" data-htmxo-detail-toggle=\"\" data-htmxo-label=\"\"")
    # The template the browser builds its groups from, and the leaves it
    # regroups, are the same rows; the runtime keeps a label's id in step with
    # its row's wherever it renames one.
    template = match(r"<template data-htmxo-group-template=\"\">.*?</template>"s, page).match
    @test contains(template, "<th scope=\"row\"><span data-htmxo-row-label=\"\">")
    js = repr("text/html", sortable_table_js())
    @test contains(js, "function htmxoRowLabelId(row)") && count("htmxoRowLabelId(", js) == 4
    # A row update and lazy group rows are rendered by the same call.
    update = html(call(; update_rows="t1"))
    @test contains(row(update, "row-group--Acme--t1"), "<th scope=\"row\"><span data-htmxo-row-label=\"\"><button ") &&
          contains(row(update, "row-tx--group--Acme"), "<th scope=\"row\"><span data-htmxo-row-label=\"\"><button ")
    # A summary in the first column moves the group's key and count to the
    # next: that cell names the group row, not the sum.
    summed = html(call(; group_summary=["Tx" => ColumnSummary(:count)]))
    group = row(summed, "row-tx--group--Acme")
    @test contains(group, "<th scope=\"row\"><strong data-htmxo-group-label=\"\">Acme</strong>")
    @test !contains(match(r"<tr [^>]*>(<t[dh][^>]*>)", group)[1], "scope")
    # `row_header=false` reaches every row the call renders.
    off = html(call(; row_header=false))
    @test !contains(off, "scope=\"row\"") && !contains(off, "rowlabel-")
    @test !contains(html(call(; row_header=false, update_rows="t1")), "scope=\"row\"")
end

@testitem "a row's header follows its label when the header column folds into a group heading" tags=[:unit] begin
    using HTMXObjects
    html(x) = repr("text/html", x)
    items = [(; id="a", out="Cmax", q="mean", v=1.5), (; id="b", out="Cmax", q="sd", v=0.2), (; id="c", out="AUC", q="mean", v=9.0)]
    call(group_by) = html(master_detail_table(["Output", "Quantity", "Value"], items; key=x -> x.id,
        master=x -> (h.td(x.out), h.td(x.q), number_cell(x.v)), detail=x -> "d " * x.id,
        groupings=["Output", "Quantity", "None" => nothing], group_by, id="cg"))
    leaf(page) = match(r"<tr [^>]*id=\"row-group[^\"]*--a\"[^>]*>.*?</tr>"s, page).match
    # Grouped by the first column, a leaf's first cell is hidden: its label
    # is the group's heading. The first cell shown, which now holds the row's
    # controls, is the row's header in its place. It is a `th` itself: ARIA
    # allows a `td` in a table no `rowheader` role.
    folded = leaf(call(["Output"]))
    @test contains(folded, "<th scope=\"row\" aria-labelledby=\"rowlabel-group--Cmax--a\" data-htmxo-column-hidden=\"\">")
    @test contains(folded, "<th scope=\"row\" data-htmxo-row-header=\"\"><button ")
    @test !contains(call(["Output"]), "role=\"rowheader\"")
    # Grouped by another column, the first cell shows and is the header.
    kept = leaf(call(["Quantity"]))
    @test contains(kept, "<th scope=\"row\" aria-labelledby=") && !contains(kept, "data-htmxo-row-header")
    # The runtime writes the stand-in as each regroup needs it, and leaves a
    # cell htmx or _hyperscript wired as it is.
    js = repr("text/html", sortable_table_js())
    @test contains(js, "function htmxoRetagCell(cell, tag)") && contains(js, "function htmxoRetaggable(cell)")
    @test contains(js, "header.setAttribute('scope', 'row'); header.setAttribute('data-htmxo-row-header', '');")
    @test contains(js, "back.removeAttribute('scope'); back.removeAttribute('data-htmxo-row-header');")
end

@testitem "the table stylesheets and runtime treat a row header as the cell it replaces" tags=[:unit] begin
    using HTMXObjects
    css = repr("text/html", sortable_table_styles())
    # A row header looks as the cells beside it on a page without Pico too.
    @test contains(css, "table[data-htmxo-columns] > tbody > tr > th[scope=\"row\"] { font-weight: inherit; text-align: inherit; }")
    # In the layer, so an app's own rule for its row headers wins.
    layer = findfirst("@layer htmxo {", css)
    @test first(findfirst("th[scope=\"row\"] { font-weight: inherit", css)) > first(layer)
    for rule in ("tbody tr[id^=\"row-\"][onclick] > :is(td, th) { cursor: pointer; }",
                 ":is(td, th)[data-htmxo-number] { text-align: right; }",
                 "tr[data-htmxo-linked=\"\"] > :is(td, th) { background-color:",
                 "> tr > :is(td, th)[data-htmxo-linked-note]::after")
        @test contains(css, rule)
    end
    # The page shell's rules: held column widths, the choice table's picked row.
    page = repr("text/html", htmx(h.main("x"); htmx_version=nothing, hyperscript_version=nothing, preload_version=nothing))
    for rule in ("table[data-htmxo-columns=\"held\"] > tbody > tr:not([id^=\"detail-\"]) > :is(td, th) { overflow-wrap: anywhere; }",
                 ".htmxo-choice-table [data-htmxo-choice-row]:has(input[type=\"radio\"]:checked) > :is(td, th) {")
        @test contains(page, rule)
    end
    # A selectable table's own: the tint of a selected row and the active row's bar.
    selectable = repr("text/html", sortable_table(["A"], [h.tr(h.td("x"); data_htmxo_select_key="x")]; selectable="pick"))
    for rule in (".htmxo-selectable-table tbody > tr[aria-selected=\"true\"] > :is(td, th) {",
                 ".htmxo-selectable-table tbody > tr[data-htmxo-active] > :is(td, th):first-child {")
        @test contains(selectable, rule)
    end
    # No body-cell rule or lookup of the table runtime names `td` alone,
    # except the detail row's one spanning cell: a new rule that leaves `th`
    # out would style or find every cell of a row but its header.
    js = repr("text/html", sortable_table_js())
    @test contains(js, "b.querySelector(':scope > :is(td, th) [data-htmxo-tree-toggle]')")
    @test contains(js, "const cell = v.closest('td, th');")
    alone = [m.match for m in eachmatch(r"[^\n]*> td\b[^\n]*", css * js)]
    @test !isempty(alone) && all(line -> contains(line, "detail"), alone)
end

@testitem "row headers in a real browser: role, name, look and the table's controls" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        items = [(; id="a", name="Alpha", v=1.5), (; id="b", name="Beta", v=22.25)]
        tree = [(; id="g1", name="Group one", v=0.0, kids=[(; id="l1", name="Leaf one", v=1.0, kids=[]),
                                                             (; id="l2", name="Leaf two", v=2.0, kids=[])])]
        tag(on) = on ? "h" : "p"
        # Each table twice: with its row header, and with `row_header=false`
        # as the cell it replaces.
        flat(on) = master_detail_table(["Name", "Value"], items; key=x -> x.id * tag(on),
            master=x -> (h.td(x.name), number_cell(x.v)), detail=x -> "detail of " * x.name, row_header=on, id="flat-" * tag(on))
        nested(on) = master_detail_table(["Name", "Value"], tree; key=x -> x.id * tag(on), children=x -> x.kids,
            master=x -> (h.td(x.name), number_cell(x.v)), detail=x -> isempty(x.kids) ? "leaf " * x.name : nothing,
            initially_open=true, row_header=on, id="tree-" * tag(on))
        pick(on) = sortable_table(["Parameter", "Estimate"],
            [h.tr(h.td(name), number_cell(value); id="row-" * name * tag(on), data_htmxo_select_key=name)
             for (name, value) in (("CL", 3.2), ("V", 41.0), ("ka", 0.9))];
            row_header=on, selectable="pick" * tag(on), searchable=true, download=true, id="sel-" * tag(on))
        txs = [(; id="t1", out="Cmax", q="mean", v=1.5), (; id="t2", out="Cmax", q="sd", v=0.2), (; id="t3", out="AUC", q="mean", v=9.0)]
        regroup = master_detail_table(["Output", "Quantity", "Value"], txs; key=x -> x.id,
            master=x -> (h.td(x.out), h.td(x.q), number_cell(x.v)), detail=x -> "d " * x.id,
            groupings=["Output", "Quantity", "None" => nothing], group_by=["Quantity"], id="cg")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', async function() {
                const out = {};
                try {
                const css = el => { const s = getComputedStyle(el); return [s.fontWeight, s.textAlign, s.color, s.backgroundColor,
                    s.paddingLeft, s.paddingTop, s.borderBottomWidth, s.verticalAlign, s.cursor, s.boxShadow, s.overflowWrap].join('|'); };
                const masters = id => Array.from(document.getElementById(id).rows).filter(r => !r.id.startsWith('detail-'));
                const cell = (id, i) => masters(id)[i].cells[0];
                const settle = () => new Promise(done => setTimeout(done, 60));
                for (const id of ['flat', 'tree', 'sel']) {
                    const on = cell(id + '-h', 0), off = cell(id + '-p', 0);
                    out[id] = {tag: on.tagName, plain: off.tagName, role: on.computedRole, name: on.computedName,
                               look: css(on), plainLook: css(off)};
                }
                out.weight = getComputedStyle(cell('sel-h', 0)).fontWeight;
                out.headWeight = getComputedStyle(document.querySelector('#sel-h').closest('table').tHead.rows[0].cells[0]).fontWeight;
                // A tree: the leaf's indentation and name.
                out.indent = [getComputedStyle(cell('tree-h', 1)).paddingInlineStart, getComputedStyle(cell('tree-p', 1)).paddingInlineStart];
                out.leaf = [cell('tree-h', 1).computedRole, cell('tree-h', 1).computedName];
                // Sort by the header column, both ways.
                const table = document.querySelector('#sel-h').closest('table');
                const names = () => masters('sel-h').filter(r => !r.hidden).map(r => r.cells[0].textContent.trim()).join(',');
                table.tHead.rows[0].cells[0].querySelector('.htmxo-sort-control').click();
                out.asc = names();
                table.tHead.rows[0].cells[0].querySelector('.htmxo-sort-control').click();
                out.desc = names();
                // Search reads the header cell's text.
                htmxoTableSearch('#sel-h', 'ka'); await settle();
                out.found = names();
                htmxoTableSearch('#sel-h', ''); await settle();
                // A selected row tints its header cell as its other cells.
                const picked = masters('sel-h')[0];
                htmxoSelectRows('#sel-h', [picked.dataset.htmxoSelectKey]); await settle();
                out.selected = [picked.getAttribute('aria-selected'), getComputedStyle(picked.cells[0]).boxShadow !== 'none',
                    getComputedStyle(picked.cells[0]).boxShadow === getComputedStyle(picked.cells[1]).boxShadow];
                // The ⬇ CSV writes the header column as any other.
                let csv = null;
                const make = URL.createObjectURL;
                URL.createObjectURL = blob => { csv = blob; return make.call(URL, blob); };
                table.closest('figure').querySelector('button.caption-action').click();
                out.csv = csv ? (await csv.text()).trim().split(/\r?\n/).slice(0, 2).join(' / ') : 'no csv';
                // Regrouping in the browser: the header follows the first cell
                // shown, and no label id repeats.
                const ids = () => { const all = Array.from(document.querySelectorAll('[id]')).map(e => e.id); return all.length - new Set(all).size; };
                const leafOf = key => Array.from(document.getElementById('cg').rows).find(r => r.dataset.htmxoLeaf === key);
                // The cells shown as the row's header (a folded column's cell is not rendered).
                const header = row => Array.from(row.cells).filter(c => c.getClientRects().length && c.computedRole === 'rowheader')
                    .map(c => c.tagName + ':' + c.computedName);
                const wrapper = document.getElementById('cg').closest('[data-htmxo-grouped]');
                const open = async () => { document.querySelectorAll('#cg [data-htmxo-tree-toggle][aria-expanded="false"]').forEach(b => b.click()); await settle(); };
                await open();
                out.byQuantity = header(leafOf('t1'));
                htmxoRegroup(wrapper, ['Output']); await settle(); await open();
                out.byOutput = header(leafOf('t1'));
                out.standins = document.querySelectorAll('#cg th[data-htmxo-row-header]').length;
                out.roles = document.querySelectorAll('#cg [role="rowheader"]').length;
                out.groupRow = header(Array.from(document.getElementById('cg').rows).find(r => 'htmxoGroup' in r.dataset));
                out.labelled = Array.from(document.querySelectorAll('#cg th[aria-labelledby]')).every(c =>
                    c.querySelector(':scope > [data-htmxo-row-label]').id === c.getAttribute('aria-labelledby') &&
                    c.getAttribute('aria-labelledby') === 'rowlabel-' + c.parentElement.id.slice(4));
                out.duplicates = ids();
                htmxoRegroup(wrapper, []); await settle();
                out.ungrouped = header(leafOf('t1'));
                out.standinsLeft = document.querySelectorAll('#cg th[data-htmxo-row-header]').length;
                out.ungroupedLabelled = Array.from(document.querySelectorAll('#cg th[aria-labelledby]')).every(c =>
                    c.getAttribute('aria-labelledby') === 'rowlabel-' + c.parentElement.id.slice(4)) && ids() === 0;
                } catch (error) { out.error = String(error && error.stack || error); }
                const pre = document.createElement('pre'); pre.id = 'out';
                pre.textContent = JSON.stringify(out); document.body.appendChild(pre);
            });
            """))
        content = h.main(; class="container")(flat(true), flat(false), nested(true), nested(false), pick(true), pick(false), regroup, driver)
        run_page(; pico) = mktempdir() do directory
            pico && copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", pico ?
                htmx(content; assets="vendor", pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                     hyperscript_version=nothing, preload_version=nothing) :
                htmx(content; pico_version=nothing, htmx_version=nothing, hyperscript_version=nothing, preload_version=nothing)))
            profile = joinpath(directory, "profile")
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --enable-blink-features=ComputedAccessibilityInfo --window-size=1400,1000 --virtual-time-budget=4000 --dump-dom --user-data-dir=$profile file://$fixture`)
            m = match(r"<pre id=\"out\">([^<]*)</pre>", dom)
            isnothing(m) && error("the page wrote no result; its DOM ends: " * last(dom, 600))
            HTMXObjects.JSON.parse(replace(m[1], "&quot;" => "\"", "&amp;" => "&", "&lt;" => "<", "&gt;" => ">"))
        end
        for pico in (true, false)
            out = run_page(; pico)
            @test get(out, "error", nothing) === nothing
            # Each is a header cell to assistive technology, named by the row's
            # label alone, and looks exactly as the plain cell it replaces.
            for (id, name) in ("flat" => "Alpha", "tree" => "Group one", "sel" => "CL")
                @test out[id]["tag"] == "TH" && out[id]["plain"] == "TD"
                @test out[id]["role"] == "rowheader"
                @test out[id]["name"] == name
                @test out[id]["look"] == out[id]["plainLook"]
            end
            @test out["leaf"] == ["rowheader", "Leaf one"]
            @test out["indent"][1] == out["indent"][2] && out["indent"][1] != "0px"
            # Positive control for the page's stylesheet: Pico makes a column
            # header semi-bold and leaves the row header at the body weight;
            # without Pico a browser's own `th` is bold, which the table undoes.
            @test out["weight"] == "400"
            @test out["headWeight"] == (pico ? "600" : "700")
            # Sort, search, selection and the CSV read the header cell as a cell.
            @test out["asc"] == "CL,ka,V" && out["desc"] == "V,ka,CL"
            @test out["found"] == "ka"
            @test out["selected"] == ["true", true, true]
            @test out["csv"] == "Parameter,Estimate / V,41.0"
            # Regrouping keeps one header per row: the first cell shown.
            @test out["byQuantity"] == ["TH:Cmax"]
            # Grouped by the header's own column, each leaf's first cell shown
            # is a header cell in its place, and a cell again afterwards.
            @test out["byOutput"] == ["TH:Details mean"]
            @test out["standins"] == 3 && out["roles"] == 0 && out["standinsLeft"] == 0
            # A group heading that spans the table names no other cell.
            @test out["groupRow"] == []
            @test out["labelled"] === true && out["duplicates"] == 0
            @test out["ungrouped"] == ["TH:Cmax"] && out["ungroupedLabelled"] === true
        end
    end
end
