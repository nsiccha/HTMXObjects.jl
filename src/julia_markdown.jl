"""
    render_markdown(ast::Markdown.MD) -> Node

Render Julia's Markdown dialect through `HTMX.md_to_node`, with sortable table
headers and master/detail row pairing supplied by HTMXObjects. To retain this
dialect for a string, pass `Markdown.parse(text)`; the string and CommonMark AST
overloads keep their own parsing and rendering options.

HTMX supplies cell spans. Only single-column headers sort, using their logical
source column. A nonempty full-width row immediately after a primary follows
it through sorting. Blank rows break adjacency and further full-width rows
remain independent. Pair IDs are local to each rendered table. Markdown and
HXML keep all rows.

The input is read-only. Policy is applied only to the converter's fresh nodes,
and works with both decorated and structural HTMX tables without duplication.
Load the usual [`htmx`](@ref) shell or [`sortable_table_js`](@ref) for sorting.
"""
function render_markdown(ast::Markdown.MD)
    _julia_markdown_tables!(HTMX.md_to_node(ast))
end

_julia_markdown_tables!(x) = x
function _julia_markdown_tables!(node::Node)
    # These nodes belong exclusively to this conversion; the input AST has
    # never escaped into them. Non-table nodes and inline children stay intact.
    HTMX.tag(node) === :table && _julia_markdown_table!(node)
    for child in HTMX.children(node)
        _julia_markdown_tables!(child)
    end
    node
end

function _julia_markdown_table!(table::Node, key=nothing)
    classes = split(get(HTMX.attrs(table), :class, ""))
    _MD_SORTABLE_TABLE in classes || push!(classes, _MD_SORTABLE_TABLE)
    HTMX.attrs(table)[:class] = join(classes, " ")
    thead, tbody = HTMX.children(table)
    headers = HTMX.children(only(HTMX.children(thead)))
    column = 1
    for header in headers
        span = _cell_span(header)
        if span == 1
            HTMX.attrs(header)[:onclick] = _md_sort_onclick(column - 1)
            classes = split(get(HTMX.attrs(header), :class, ""))
            "u-pointer" in classes || push!(classes, "u-pointer")
            HTMX.attrs(header)[:class] = join(classes, " ")
        end
        column += span
    end
    ncols = column - 1
    ncols > 1 || return table
    primary = nothing
    for (i, row) in enumerate(HTMX.children(tbody))
        # HTMX through 1.4.7 assigns content-based IDs even to some blank
        # rows. Only the converter's own fresh rows reach this pass.
        delete!(HTMX.attrs(row), :id)
        cells = HTMX.children(row)
        if all(cell -> isempty(HTMX.children(cell)), cells)
            primary = nothing
        elseif length(cells) == 1 && _cell_span(only(cells)) == ncols
            if !isnothing(primary)
                # Only a paired table needs a key. Independently rendered
                # copies must stay distinct even across worker processes.
                isnothing(key) && (key = Random.randstring(Random.RandomDevice(), 16))
                HTMX.attrs(primary)[:id] = "row-md-$key-$i"
                HTMX.attrs(row)[:id] = "detail-md-$key-$i"
                primary = nothing
            end
        else
            primary = row
        end
    end
    table
end
