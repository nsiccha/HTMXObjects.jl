# Tables and captions

Render tabular values with captions, numeric formatting, sorting and linked detail views.

For compact plain rows with left-aligned headers and right-aligned numbers,
use `render_table(data; density=:compact, header_align=:left, class="")`.

These options are independent and also work with `sortable_table`,
`master_detail_table`, and browser-computed `bound` tables. Compact density
reduces cell and CSV/caption spacing; it does not set the scrolling frame's
height. Use `semantic_app(...; result_height)` for that. Existing defaults
remain `density=:normal`, `header_align=nothing`, and `class="striped"`.

A table of four or more columns has a *Columns* menu with which readers hide
and show columns; the first column always shows. Open a table with some
columns hidden with `hidden_columns=["Kaltmiete", 7]` (labels, `"Group /
Leaf"` names or 1-based positions), and turn the menu off with
`column_menu=false`. The reader's choice is kept in their browser per table
and page. The CSV download writes the shown columns; Markdown and PDF write
the columns the table opens with. The options work with `render_table`,
`sortable_table` and `master_detail_table`.

A table names its rows for screen readers. The cell that names a row is a row
header (`<th scope="row">`), so a reader who moves down a column of numbers
hears the row's label with each value. `master_detail_table` marks each row's
first cell, and `render_table` its first column when that holds text (names,
labels, days) rather than numbers. `row_header="Parameter"` (a column's label
or 1-based position) names another column and `row_header=false` none.
`sortable_table`, whose rows are built already, marks a column only when
`row_header` names it. A row header looks and behaves as any other cell.

A regroupable table can use its own columns as levels. For example,
`groupings=["Output", "Quantity", "None" => nothing]` with
`group_by=["Output", "Quantity"]` opens a `master_detail_table` grouped by
output and then quantity. Each active level moves its repeated label into the
group heading. Turning a level off brings its column back. Both `?plain` and
CSV write one row per item with its grouping labels. In `?plain`, an interval
occupies one cell with the same rounded text as on the page. The CSV download
writes the exact estimate, lower bound and upper bound in three fields.
A column explicitly hidden through the Columns menu follows the usual export rules.

Group labels such as `A/B` and `A B` can appear in the same table. Pass the
JSON path you receive in a group callback directly to `update_groups`. Use
`HTMXObjects.group_path(key)` to read its original labels.

When two headings translate to the same text, choose each summary by its
one-based position in the original headers. For example, this counts steps
by status in column 5 and divides total completed work by total planned
work in column 6, even if both headings read “Progress”.

```@example summary_columns
using HTMXObjects
group_summary = [
    ColumnIndex(5) => ColumnSummary(:tally, step -> step.status),
    ColumnIndex(6) => ColumnSummary(:ratio, step -> 100 * step.done, step -> step.planned),
]
nothing # hide
```

You can mix positions with labels. A label selects the first matching
heading, so `5` still means the heading `"5"`. Leave one column free for
the group label and count, and give each column at most one summary.

To let readers compare columns against one of their choice, pass
`relative_to=RelativeTo(["Wren", "RKPPL", "Soss"])`. The toolbar then offers
*Relative to*: picking a label divides each compared number cell by the same
row's cell of that label under the same heading, so times `2, 4, 8` read
`0.5×, 1×, 2×` against `4`. Sorting uses the exact ratios, the CSV download
writes them, and open details, search, selection and hidden columns stay as
they are. `comparable(item, column)` keys which pairs may be divided; other
pairs read `–` and sort last. `default="Wren"` opens the table relative to
that column, also in Markdown and PDF.

A table's search and the row a reader opens live in the page address, as a
tabset's open tab does, so a shared link, a reload or Back shows them again,
also in a static export. Typing into a searchable table writes its query as
`?q.<id>=…` (`q` for a table without an `id`); `search_param="name"` renames
the parameter and `search_param=nothing` leaves the table out. A plain `?q=…`
fills every table of the page that has no parameter of its own. Opening a
`master_detail_table` row's detail writes `#<key>`, the item's `key`, and
closing it removes it. A link to `#<key>` or `#row-<key>`, from another page or
followed on the same one, opens that row in whatever grouping the table shows,
with its groups and its detail, and scrolls it in just below the sticky toolbar
and header.

Tables whose rows carry large hidden bodies can load extra searchable text on
demand with `search_text_url` (with `searchable=true`) on `sortable_table`,
`master_detail_table` and `render_table` instead of embedding every row's full
body in the initial HTML. Rows opt in with `data-htmxo-search-key`
(`master_detail_table` stamps it from `search_key`, defaulting to `key` and
skipping generated group rows; `render_table` takes `search_key` as a column
`Symbol` or `row -> key`; hand-built `sortable_table` rows set
`data_htmxo_search_key`, and optionally `data_htmxo_search_rev` for in-place
morph invalidation). An empty query makes no requests; the first non-empty
query sends one coalesced `POST` JSON request (`{"keys": [...]}`) and caches
the `{key: text}` response per table `id` and page path, augmenting visible
cell text and `data-htmxo-search`. Later edits, sorts and browser regroups make
no further requests; replaced, updated, lazy-loaded or rev-changed rows fetch
only their missing or stale keys in one batch. Errors and missing keys show a
localized toolbar status (`TableTexts` `search_loading`, `search_failed`,
`search_partial`, `search_retry`) with a Retry button without per-keystroke
retries. Static exports strip `data-htmxo-search-text-url` and the status node
so static search continues over visible cells.

Entries show the signature and opening contract. The source link on each entry
opens the full docstring; the guides contain executed usage examples.

```@eval
Main.DocSupport.export_index(:tables)
```

```@autodocs
Modules = [HTMXObjects]
Private = false
Filter = value -> Main.DocSupport.belongs(value, :tables)
```
