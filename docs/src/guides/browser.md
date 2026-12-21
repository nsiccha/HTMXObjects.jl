# Browser results

Compute a `presentation=:tabs` page's results in the browser from an emitted module, so the
page follows its inputs with no server, also as a static export.

A `presentation=:tabs` page asks the server again for a result when an input it
reads changes. A property can instead have a browser twin: an ES module that
computes the same value from the inputs, such as the one
`ReactiveKernels.js_source` emits from the kernel the property calls. A result
that shows that property only through `bound(...)` is then computed and redrawn
in the browser, with no request, so the page keeps following its inputs as a
static export (`export_site`) and offline:

```@example browser
using HTMXObjects
const LINE_JS = """
export function line(grid, a, b) {
  return { x: grid, y: grid.map(x => a * x + b), total: a + b };
}
export const INPUTS = [{ name: "grid", type: "Vector{Float64}" },
  { name: "a", type: "Float64" }, { name: "b", type: "Float64" }];
"""
@htmx struct Line
    "Slope"
    @param a::Float64 = 2.0
    "Intercept"
    @param b::Float64 = 1.0
    grid = [0.0, 1.0, 2.0]
    fit = (; x = grid, y = a .* grid .+ b, total = a + b)
    @browser(fit) = browser_module(; source = LINE_JS, entry = :line)
    "Line"
    @get result() = h.p("total ", bound(fit.total; digits = 1), " at slope ", bound(a))
    "Points"
    @get points() = render_table(bound(fit; columns = (:x, :y));
        columns = [:y => ColumnSpec("y"; digits = 2)], link = "line", link_key = :x)
    @get index() = semantic_app(__self__; presentation=:tabs,
        select=entry -> entry.name !== :index)
end
route!(Line(); prefix="/line", operation_policy=:blocking);
response = dispatch(:GET, "/line/result?a=3"; headers=["HX-Request" => "true"]);
@assert response.status == 200 # hide
println(String(response.body))
```

- **The module** is read from a file with `browser_module(path, entry)` or
  given as text with `browser_module(; source, entry)`. It exports the function
  `entry`, which takes positional arguments, and `INPUTS`, naming them and their
  Julia types in order. The page passes each by name: a `@param` from its
  control (numbers, `Bool`, text and vectors of them), any other from the
  property of that name, which must not read an input (`grid` above); its value
  goes into the page, non-finite numbers and `-0.0` included. Such data is a
  number, a `Bool`, text, or a vector or matrix of them. A matrix arrives as
  the array of its rows (`m[i][j]` is Julia's `m[i+1, j+1]`), as
  `ReactiveKernels.js_source` modules take it; one without rows is an empty
  array whose `cols` is its column count. A named tuple comes back as an object of named outputs.
- **`bound`** marks where a view shows a browser value: the property, one of its
  outputs (`bound(fit.total)`), an element of one (`bound(fit.y[2])`, the index
  an integer literal) or a `@param` (`bound(a)`). The server writes a number as
  `format_number` does, and so does the browser after each change: `digits=1`
  writes exactly one decimal (`4.0`), `digits=0` a whole number, `sigdigits=k`
  significant digits, `percent=true` the share 0.45 as `45%`, and
  `texts=table_texts(:de)` German marks (`0,120`, `45 %`). Without them a
  number keeps its digits (`4`, `3.81·10⁻⁵`). The value itself is not rounded.
- **Days and missing values.** A module returns numbers, so it gives a day as
  milliseconds since 1970 (UTC), the unit of JavaScript dates and of a plot's
  temporal axis. `bound(fit.peak; date = :long)` writes it as `format_date`
  does, `16 November 2019` (`:short` `16 Nov 2019`, `:month` `Nov 2019`, in
  the language of `texts`), and `ColumnSpec("Day"; date = :short)` a table
  column of them, sorted by the number and exported to CSV as `2019-11-16`.
  A `NaN` is no value: `–`, an empty cell in a table.
- **Values that name a category**, such as a recommended level:
  `bound(fit.level; labels = [0 => "No dose", 3 => "200 mg (level 3)"])`
  writes the text its table names for the value (a number key also names the
  module's `3.0`, a `Bool` key a `Bool`), and `ColumnSpec("Dose"; labels)` a
  table column of them, each cell sorted by its value and exported to CSV as
  its label. A value the table does not name shows as an `ArgumentError` in
  the result, and no value as `–`.
- **Exceptions among numbers:** `bound(fit.half; digits = 1, unit = "years",
  labels = [Inf => "No finite halving time"])` writes `12.3 years` or
  `No finite halving time`. With `digits`, `sigdigits` or `percent`, labels
  name exceptions; other numbers use the number format. `Inf` and `-Inf`
  are distinct keys, and `NaN` still writes `–`. `unit` follows a number
  with a no-break space, never words or `–`. A `ColumnSpec` takes the same
  labels and number format. Labels alone remain exhaustive.
- **A table of outputs:** `bound(fit; columns=(:x, :y))`. Given to
  `render_table` (`points` above), it is written again after each change, each
  column as its `ColumnSpec(label; digits, sigdigits, percent, date, labels)` says, sorted
  and exported to CSV by the unrounded values, with the reader's sort kept and
  rows hover-linked by `link_key = :x`. For a plot's `data(...)`, give the
  element that draws it `bound_columns_attrs(...)`, and the browser hands it the
  new rows through AlgebraOfVega's `AoV.updateData` and an
  `htmxo:bound-columns` event. The table is its own `Tables.columns`, so a
  plot's `data(...)` layer (AlgebraOfGraphics keeps `Tables.columns` of its
  data) still holds it, and a plotting package can mark the element itself.
  Single-value outputs (a number, a `Bool`, text) make a table of one row,
  `bound(fit; columns=(:half,))` with `half::Float64`, for a mark at that
  value such as a rule. One table holds vectors of one length or single
  values, not both, so a plot of both takes two: one per kind.
- **Finite inputs** (a `Bool`, an enum, `@options`) that a result's view reads
  outside `bound` are views of their own: the page carries the result rendered
  for each value (at most 64) and shows the one the inputs select. A finite
  input the view reads only through `bound(...)` (whether a `@browser` property
  or a `@param`, together with any `@relevant` input behind it) is computed in
  the browser like a continuous one, however many such pills a page has: the
  page renders the view at each of its values once and keeps one view when they
  differ only in bound values. Where the view changes with it otherwise, for
  instance by reading the value outside `bound`, it is a view of its own too.
  When several variants share a common wrapper and child sequence and at least
  one child depends on fewer inputs than the whole region, each invariant child
  is emitted once (with no templates and never swapped), and each varying child
  gets its own `data-htmxo-slot` templates keyed only by the finite inputs that
  change it; structurally different variants swap the whole view.
- **Bound tables and page weight:** `render_table(bound(…))` keeps its
  server-rendered rows in the initially open tab (and full Markdown/PDF output),
  but omits `<tbody>` rows inside inert variant `<template>` elements and inside
  initially inactive tab panels, hydrating them from the module when a variant
  swaps in or the reader opens the tab (including `?tab=…`). The browser
  runtime (`semantic_browser_script()`) is installed once by `htmx()` (linked
  under `runtime=:linked`, lazy under `scripts=:after_paint`), and identical
  `browser_module` sources are shared across `semantic_app` mounts on the same
  page. So is a fixed argument of 1 KB or more that several of them pass with
  equal values: five pictures of one hourly series carry it once. A hand-built
  `<head>` without `htmx()` includes `semantic_browser_script()` once alongside
  `semantic_follow_script()`.
- **While an input moves** (a slider held down, a number being typed), the
  result follows each of its `input` events, redrawn once an animation frame at
  most. A result asked of the server and the page address wait for the release
  (`change`).
- **An error** the module throws is shown in the result under its name
  (`DomainError: …`), which keeps its last answer faded until the next one.
- **The page address**: a page applies the inputs its address names to its
  controls when it loads, so a static page's shared link reopens them. On a
  page that shows several apps, each app's inputs and open tab are under its
  own name (`?melt.rate=5&rain.rate=9`; Forms guide, *Several apps on one
  page*).
- **`@relevant`** conditions with arithmetic of inputs (`a * b > 10`) are
  evaluated in the browser, like comparisons with literals.

`export_site` refuses a page with a browser result that would show something
stale, naming each part: a view that shows an input outside `bound` (the export
renders it with each continuous input changed and compares everything else), a
result that reads inputs but computes nothing in the browser, and a control the
server draws again (`@options` or `@help` that read other inputs, a default
computed from other inputs, or a condition the browser cannot evaluate; the
refusal names the inputs `@options` and a default read). A default that reads
no input, such as a fixed field's value, is none of these, whatever
`@relevant` condition or `@options` its input has, and neither are `@options`
that read only fixed fields with a default and what is computed from them,
such as ranges an application hands its view. A linked choice can also read
one finite parent as described below. Otherwise bind it, compute it in the
module, or leave that operation out of the page with `semantic_app(…;
select=…)`.

The refusal of a view quotes what changed with the input. What two renders of
the same inputs differ in is not an input's doing and is left out of the
comparison: the link of a glossary term (its definition's id is new in every
answer), or an id or a time the view writes itself. A view that holds more or
less markup each time it is rendered cannot be compared, and the export says
so.

## One day across a plot, a table and a control

A chart may have estimates for days 1 and 3 while the calendar also includes
day 2. Declare the days on the model. In this example the first person has
three days and the second has two, in the order shown.

```julia
# Inside the @htmx struct
@param person::Int = 1
@options(person) = [1 => "A", 2 => "B"]
calendars::Any = [[1, 2, 3], [3, 1]]
@param day::Int = 1
@options(day) = calendars[person]

@get index() = semantic_app(__self__; presentation=:tabs,
    select=e -> e.name === :days,
    selections=(day=(; group="diary", on_invalid=:first),))
```

Suppose an `@browser` property `daily` computes the selected estimate and the
calendar rows from `person` and `day`. Use the same group on a bound table and
an AlgebraOfVega plot (AlgebraOfVega ≥ 0.2.88). Include `vega_head` in the
page shell. The plot can use a separate pair of columns for the available
estimates. Each plotted key identifies a day in this person's calendar.

```julia
@get days() = h.div(
    h.p("Day ", bound(day), " — ", bound(daily.estimate)),
    render_table(bound(daily; columns=(:day, :count)); link="diary", link_key=:day),
    to_node(data(bound(daily; columns=(:mark, :height))) *
        mapping(:mark, :height) * visual(Scatter) *
        config(link=(; group="diary", key=:mark, on=:click, address=false))))
```

Click a mark or a row, press Enter or Space on a focused row, or use the
generated day control. Each action sets the same parameter. Day 2 remains
available when there is no mark. Return a missing estimate to display “–”.
Hovering still highlights rows temporarily. The form keeps the page address,
so use `address=false` on the plot. Give each independent selection its own
group across the whole page, including other mounted apps.

Use distinct text or integer keys and a finite single choice. Its options
can be fixed or read one independent finite parameter directly. The export
writes the ordinary controls for each parent choice into the page. Display
changing values through `bound` and compute them in `@browser`. A person
change keeps an enabled day. If it disappears, `on_invalid=:first` takes the
first enabled day in declared order, day 3 for B in this example. An empty
calendar disables the control and hides the result until a day is available.
