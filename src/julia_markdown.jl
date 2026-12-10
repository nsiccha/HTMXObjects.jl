"""
    render_markdown(ast::Markdown.MD) -> Node

Render Julia's Markdown dialect through `HTMX.md_to_node`, with sortable table
headers and master/detail row pairing supplied by HTMXObjects. To retain this
dialect for a string, pass `Markdown.parse(text)`; the string and CommonMark AST
overloads keep their own parsing and rendering options.

Empty cells extend the preceding cell, as in HTMX's structural conversion.
Only single-column headers sort, using their logical source column. The first
full-width row after each primary row is its companion and follows it through
sorting. Further full-width rows remain independent, as in the original
converter. All rows remain present in Markdown and HXML exports.

The input is read-only. Policy is applied only to the converter's fresh nodes,
and works with both decorated and structural HTMX tables without duplication.
Load the usual [`htmx`](@ref) shell or [`sortable_table_js`](@ref) for sorting.
"""
function render_markdown(ast::Markdown.MD)
    node = HTMX.md_to_node(ast)
    key = string(hash(repr("text/markdown", ast)); base=16)
    _julia_markdown_tables!(node, key, Ref(0))
end

_julia_markdown_tables!(x, key, index) = x
function _julia_markdown_tables!(node::Node, key, index)
    # These nodes belong exclusively to this conversion; the input AST has
    # never escaped into them. Non-table nodes and inline children stay intact.
    if HTMX.tag(node) === :table
        index[] += 1
        _julia_markdown_table!(node, "$key-$(index[])")
    end
    for child in HTMX.children(node)
        _julia_markdown_tables!(child, key, index)
    end
    node
end

function _julia_markdown_table!(table::Node, key)
    classes = split(get(HTMX.attrs(table), :class, ""))
    "htmxo-sortable-table" in classes || push!(classes, "htmxo-sortable-table")
    HTMX.attrs(table)[:class] = join(classes, " ")
    thead, tbody = HTMX.children(table)
    headers = HTMX.children(only(HTMX.children(thead)))
    column = 1
    for header in headers
        span = _cell_span(header)
        if span == 1
            HTMX.attrs(header)[:onclick] = "if(window.sortTable)sortTable($(column - 1),this)"
            classes = split(get(HTMX.attrs(header), :class, ""))
            "u-pointer" in classes || push!(classes, "u-pointer")
            HTMX.attrs(header)[:class] = join(classes, " ")
        end
        column += span
    end
    ncols = column - 1
    ncols > 1 || return table
    primary = nothing
    pair = 0
    for row in HTMX.children(tbody)
        cells = HTMX.children(row)
        if length(cells) == 1 && _cell_span(only(cells)) == ncols
            if !isnothing(primary)
                pair += 1
                # Retain ids from the decorated converter while it is still
                # in use; the structural converter needs the same pairing.
                id = get!(HTMX.attrs(primary), :id, "row-md-$key-$pair")
                HTMX.attrs(row)[:id] = "detail-" * split(id, '-'; limit=2)[2]
                primary = nothing
            end
        else
            primary = row
        end
    end
    table
end
