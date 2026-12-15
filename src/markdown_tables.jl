# Markdown pipe tables as `sortable_table`s.
#
# Both Markdown dialects use `sortable_table` itself, so a Markdown
# table sorts, searches and shows its columns as every other table
# of the stack does: each header over one column is a sort button, a table of
# `_MD_TABLE_SEARCH_MIN_ROWS` rows or more has the search field, and a column
# of numbers or dates sorts by value (`_md_sort_keyed_rows`). The cells keep
# what the dialect's renderer wrote: alignment, inline markup, a blank cell
# as a cell of its own. The Markdown projection (`?plain`, `pdf_report`) is
# the plain table it always was; the controls are HTML-only.

# A table with this many body rows (detail rows aside) has the search field:
# a shorter one is read at a glance.
const _MD_TABLE_SEARCH_MIN_ROWS = 6

# A Markdown header cell that a sort button can hold. `label` is its text,
# which names the column (the *Columns* menu, `default_sort`); `content` is
# the rendered inline markup the button shows; `attrs` are the attributes the
# dialect's renderer wrote on its `<th>` (its alignment), which the sortable
# `<th>` keeps.
struct _MarkdownColumn
    column::Int  # Logical position, counting the widths of earlier headers.
    label::String
    content::Vector{Any}
    attrs::AbstractDict{Symbol,Any}
end
_header_label(c::_MarkdownColumn) = c.label
_header_content(c::_MarkdownColumn) = Tuple(c.content)
_header_help_attrs(::_MarkdownColumn) = (;)
_column_help(::_MarkdownColumn) = ()
_plain_th_content(c::_MarkdownColumn) = Tuple(c.content)
# Markdown also renders in fragments without the table runtime. Keep the
# original guarded header action there and use the same guard for the button.
_md_sort_onclick(col, target="this") = "if(window.sortTable)sortTable($col,$target)"
_sort_onclick(::_MarkdownColumn, col, target) = _md_sort_onclick(col, target)
_table_th(c::_MarkdownColumn, i, ds, sortable, texts) =
    _md_th_with(sortable ? _sortable_th(c, c.column, ds, texts) : h.th(c.content...), c.attrs)

# `th` with the renderer's attributes `attrs` under its own: an attribute both
# set is `th`'s, except `class`, whose words join.
function _md_th_with(th::Node, attrs)
    isempty(attrs) && return th
    out = copy(attrs)
    for (k, v) in HTMX.attrs(th)
        out[k] = k === :class && haskey(attrs, :class) ? string(attrs[:class], " ", v) : v
    end
    Node(HTMX.tag(th), out, HTMX.children(th))
end

# The header of a Markdown table's column `col` (1-based) from the `<th>` its
# dialect rendered. A sort button can hold text, code, emphasis and math, but
# no link (interactive content cannot sit in a button) and no empty label (a
# button needs a name): such a header keeps its `<th>` and sorts on a click, as
# Markdown headers did before they had buttons.
function _md_column_header(th, col::Int)
    th isa Node && HTMX.tag(th) === :th || return th
    attrs = copy(HTMX.attrs(th))
    content = Any[HTMX.children(th)...]
    io = IOBuffer()
    _text_content!(io, th)
    label = String(strip(String(take!(io))))
    if isempty(label) || any(_md_holds_link, content)
        classes = split(string(get(attrs, :class, "")))
        "u-pointer" in classes || push!(classes, "u-pointer")
        delete!(attrs, :onclick)
        delete!(attrs, :class)
        attrs[:onclick] = _md_sort_onclick(col - 1)
        attrs[:class] = join(classes, " ")
        return Node(:th, attrs, content)
    end
    _MarkdownColumn(col, label, content, attrs)
end
_md_holds_link(x::Node) = HTMX.tag(x) === :a || any(_md_holds_link, HTMX.children(x))
_md_holds_link(_) = false

# A grouped heading has no single sort key. Its width still counts for
# later sort buttons, value inference and the Columns menu.
function _md_sortable_table(cells, rows)
    headers = Any[]
    ncols = 0
    for cell in cells
        span = _is_cell(cell) ? _cell_span(cell) : 1
        push!(headers, span == 1 ? _md_column_header(cell, ncols + 1) : cell)
        ncols += span
    end
    rows = _md_sort_keyed_rows(rows, ncols)
    sortable_table(headers, rows;
        searchable=count(_is_master_row, rows) >= _MD_TABLE_SEARCH_MIN_ROWS,
        column_menu=_column_menu_on(nothing, ncols, ()), download=false,
        _keep_detail_rows=true)
end

# --- Sort keys by value ---
# A column of numbers or of dates sorts by value. A column is a date column
# when at least two of its cells, and at least half of its non-blank ones,
# start with a date; else a number column under the same rule. Each of its
# cells that holds a value gets it as `data-sort-value`: a date as the number
# `yyyymmddHHMMSS`, a number as JavaScript writes it, so `sortTable` and
# `default_sort` compare them as numbers. A cell with no value (blank, or text
# such as `TBD` in a value column) and a blank cell of any column is marked
# `data-htmxo-missing`, which sorts it after the values in both directions.
# Other cells keep the sorter's text order. A cell that already says how it
# sorts (`data-sort-value`, `data-htmxo-number`, `data-htmxo-missing`, as a
# renderer override may write) is left as it is and counts in no column.

const _MD_SORT_MARKS = ("data-sort-value", "data-htmxo-number", "data-htmxo-missing")

# `rows` with their cells' sort keys: rows that gain one are copies, the
# others are returned as they are. A cell spanning columns and a `detail-<key>`
# companion row take no key.
function _md_sort_keyed_rows(rows::AbstractVector, ncols::Int)
    # For each column, the (row, child index) of every master-row cell that
    # starts in it and spans one column.
    at = [Tuple{Int,Int}[] for _ in 1:ncols]
    for (i, row) in enumerate(rows)
        row isa Node && HTMX.tag(row) === :tr && _is_master_row(row) || continue
        col = 1
        for (k, cell) in enumerate(HTMX.children(row))
            _is_cell(cell) || continue
            span = _cell_span(cell)
            if span == 1 && col <= ncols && all(m -> isnothing(_node_attr(cell, m)), _MD_SORT_MARKS)
                push!(at[col], (i, k))
            end
            col += span
        end
    end
    marks = Dict{Tuple{Int,Int},Pair{Symbol,String}}()
    for places in at
        texts = String[_cell_sort_text(HTMX.children(rows[i])[k]) for (i, k) in places]
        for ((i, k), mark) in zip(places, _md_column_sort_marks(texts))
            isnothing(mark) || (marks[(i, k)] = mark)
        end
    end
    isempty(marks) && return rows
    map(enumerate(rows)) do (i, row)
        row isa Node || return row
        any(k -> haskey(marks, (i, k)), eachindex(HTMX.children(row))) || return row
        kids = Any[haskey(marks, (i, k)) ? _md_with_attr(cell, marks[(i, k)]) : cell
                   for (k, cell) in enumerate(HTMX.children(row))]
        Node(HTMX.tag(row), copy(HTMX.attrs(row)), kids)
    end
end
_md_with_attr(cell::Node, (k, v)::Pair) =
    Node(HTMX.tag(cell), merge(copy(HTMX.attrs(cell)), Dict{Symbol,Any}(k => v)), HTMX.children(cell))

# One column's marks, one per cell text: `Symbol("data-sort-value") => key`,
# `Symbol("data-htmxo-missing") => ""`, or `nothing` for none.
function _md_column_sort_marks(texts::AbstractVector{String})
    missing_mark = Symbol("data-htmxo-missing") => ""
    filled = count(!isempty, texts)
    dates = map(_md_sort_date, texts)
    _md_is_value_column(dates, filled) && return [isnothing(d) ? missing_mark :
        Symbol("data-sort-value") => Dates.format(d, "yyyymmddHHMMSS") for d in dates]
    numbers = map(_md_sort_number, texts)
    _md_is_value_column(numbers, filled) && return [isnothing(x) ? missing_mark :
        Symbol("data-sort-value") => _js_number_text(x) for x in numbers]
    Union{Nothing,Pair{Symbol,String}}[isempty(t) ? missing_mark : nothing for t in texts]
end

_md_is_value_column(values, filled::Int) =
    (n = count(!isnothing, values); n >= 2 && 2n >= filled)

# Digit-group separators besides `.` and `,`: apostrophe, right single quote,
# no-break, narrow no-break and thin space (`1'234`, `1 234`).
const _MD_DIGIT_SEPS = "'’   "
const _MD_NUMBER_RX = Regex("^(?:[~≈<>≤≥]|ca\\.)?\\s*(?:€|\\\$|£|EUR|USD|CHF|GBP)?\\s*([+\\-−]?)\\s*" *
    "(\\d(?:[\\d.,$(_MD_DIGIT_SEPS)]*\\d)?)\\s*" *
    "(k|K|Tsd\\.?|thousand|M|Mio\\.?|mn|million|Million|bn|B|Mrd\\.?|billion|Billion)?(?![\\p{L}\\d])")
const _MD_NUMBER_SCALE = Dict(
    "" => 1.0, "k" => 1e3, "K" => 1e3, "Tsd" => 1e3, "thousand" => 1e3,
    "M" => 1e6, "Mio" => 1e6, "mn" => 1e6, "million" => 1e6, "Million" => 1e6,
    "bn" => 1e9, "B" => 1e9, "Mrd" => 1e9, "billion" => 1e9, "Billion" => 1e9)

# The number a cell's text starts with, or `nothing`: an optional `~`/`≈`/`<`
# or `ca.`, a currency, a sign, digits with group separators and a decimal
# mark, and a scale word (`€1.2M`, `450k`, `2,5 Mio`, `1.234,5`, `12 %`).
function _md_sort_number(s::AbstractString)
    m = match(_MD_NUMBER_RX, s)
    m === nothing && return nothing
    v = _md_decimal(filter(c -> !(c in _MD_DIGIT_SEPS), m.captures[2]))
    v === nothing && return nothing
    scale = _MD_NUMBER_SCALE[rstrip(something(m.captures[3], ""), '.')]
    (m.captures[1] in ("-", "−") ? -v : v) * scale
end

# The decimal mark of a digit run with separators: with both `.` and `,` the
# later one (`1,234.5`, `1.234,5`); commas alone are thousands only in
# `1,234,567` groups, otherwise a decimal comma (`2,5`); dots alone are
# thousands only in two or more `.ddd` groups (`1.234.567`).
function _md_decimal(d::AbstractString)
    dot, comma = occursin('.', d), occursin(',', d)
    s = dot && comma ?
            (findlast('.', d) > findlast(',', d) ? replace(d, "," => "") :
                                                   replace(replace(d, "." => ""), "," => ".")) :
        comma ? (occursin(r"^\d{1,3}(,\d{3})+$", d) ? replace(d, "," => "") : replace(d, "," => ".")) :
        dot   ? (occursin(r"^\d{1,3}(\.\d{3}){2,}$", d) ? replace(d, "." => "") : d) :
                d
    tryparse(Float64, s)
end

const _MD_ISO_DATE_RX = r"^(\d{4})-(\d{1,2})(?:-(\d{1,2}))?(?:[T ](\d{1,2})[:-](\d{2})(?:[:-](\d{2}))?)?(?!\d)"
const _MD_DMY_DATE_RX = r"^(\d{1,2})\.\s*(\d{1,2})\.\s*(\d{4})(?!\d)"
const _MD_D_MON_Y_RX = r"^(\d{1,2})\.?\s+(\p{L}{3,})\.?,?\s+(\d{4})(?!\d)"
const _MD_MON_D_Y_RX = r"^(\p{L}{3,})\.?\s+(\d{1,2}),?\s+(\d{4})(?!\d)"
const _MD_MONTHS = Dict(
    "jan" => 1, "feb" => 2, "mar" => 3, "mär" => 3, "apr" => 4, "may" => 5,
    "mai" => 5, "jun" => 6, "jul" => 7, "aug" => 8, "sep" => 9, "oct" => 10,
    "okt" => 10, "nov" => 11, "dec" => 12, "dez" => 12)

# The date a cell's text starts with, or `nothing`: ISO `2026-11-30`
# (optionally with a time, or just `2026-11`), `30.11.2026`, `30 Nov 2026` /
# `30. November 2026`, `Nov 30, 2026`; English and German month names.
function _md_sort_date(s::AbstractString)
    s = replace(s, r"^[~≈<>≤≥]\s*" => "")
    num(x) = x === nothing ? 0 : parse(Int, x)
    month(w) = get(_MD_MONTHS, first(lowercase(w), 3), 0)
    m = match(_MD_ISO_DATE_RX, s)
    m !== nothing && return _md_datetime(num(m[1]), num(m[2]), isnothing(m[3]) ? 1 : num(m[3]),
                                         num(m[4]), num(m[5]), num(m[6]))
    m = match(_MD_DMY_DATE_RX, s)
    m !== nothing && return _md_datetime(num(m[3]), num(m[2]), num(m[1]))
    m = match(_MD_D_MON_Y_RX, s)
    m !== nothing && return _md_datetime(num(m[3]), month(m[2]), num(m[1]))
    m = match(_MD_MON_D_Y_RX, s)
    m !== nothing && return _md_datetime(num(m[3]), month(m[1]), num(m[2]))
    nothing
end

_md_datetime(y, mo, d, hh=0, mi=0, ss=0) =
    Dates.validargs(Dates.DateTime, y, mo, d, hh, mi, ss, 0) === nothing ?
        Dates.DateTime(y, mo, d, hh, mi, ss) : nothing
