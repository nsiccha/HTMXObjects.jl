# Browser results

A `presentation=:tabs` page normally requests a new result whenever an input
it reads changes. To keep it working offline, give the Julia property an equivalent
ES module, such as one emitted by `ReactiveKernels.js_source`. Use `bound` for
each value the view displays. The browser then computes and redraws results
locally, including on pages saved by `export_site`.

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
  does, `16 November 2019` (`:short` `16 Nov 2019`, `:month` `Nov 2019`, `:numeric` `2019-11-16`, in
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
- **Finite inputs** (`Bool`, enums and `@options`) can change the view itself.
  The exporter probes each value once. Changes confined to `bound` values
  need only one view, including when a `@relevant` condition depends on the
  input. Otherwise the page carries up to 64 variants and displays the one
  matching the controls. When variants share a wrapper and child sequence
  and some children vary with fewer inputs, each constant child appears
  once. Each changing child gets `data-htmxo-slot` templates keyed by the
  inputs that affect it. Different structures swap the whole view.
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

For pages with browser results, `export_site` refuses anything that could go
stale. It checks for continuous inputs displayed outside `bound`, results
that read inputs but compute nothing locally, and controls that require the
server. These include dynamic `@help`, defaults or `@options` reading other
inputs, and conditions the browser cannot evaluate. Defaults and options
computed from fixed fields are fine, as are the linked choices below.
Bind changing values, compute them in the module or omit the operation with
`semantic_app(…; select=…)`.

To check a continuous input, the exporter changes it and compares the
rendered views. It quotes the change in its error. It ignores differences
between two renders of identical inputs, such as generated ids or timestamps,
and reports when the amount of markup differs between those renders.

## One day across a plot, a table and a control

Person A has three days but only two estimates. Keep day 2 selectable by
giving `@options(day)` the calendar. The page links the control to table
rows by day, even after sorting.

```@example diary
using HTMXObjects

const DAILY_JS = """
export const INPUTS = [
  {name: "person", type: "Int64"}, {name: "day", type: "Int64"},
  {name: "days_a", type: "Vector{Int64}"}, {name: "days_b", type: "Vector{Int64}"}
];
export function daily(person, day, days_a, days_b) {
  const days = person === 1 ? days_a : days_b;
  const estimates = days.map(d => d === 2 ? NaN : 10 * d + person);
  return {day: days, estimate: estimates, current: estimates[days.indexOf(day)]};
}
"""

@htmx struct Diary
    @param person::Int = 1
    @options(person) = [1 => "A", 2 => "B"]
    days_a = [1, 2, 3]
    days_b = [3, 1]
    @param day::Int = 1
    @options(day) = person == 1 ? days_a : days_b

    dates = person == 1 ? days_a : days_b
    estimates = [d == 2 ? NaN : 10.0 * d + person for d in dates]
    daily = (; day=dates, estimate=estimates, current=estimates[findfirst(==(day), dates)])
    @browser(daily) = browser_module(; source=DAILY_JS, entry=:daily)

    __page__(content) = HTMXObjects.htmx(content; title="Diary",
        assets="diary-vendor", runtime=:linked)
    @get days() = h.div(
        h.p("Day ", bound(day), " — ", bound(daily.current)),
        render_table(bound(daily; columns=(:day, :estimate)); link="diary", link_key=:day))
    @get index() = semantic_app(__self__; presentation=:tabs,
        select=e -> e.name === :days,
        selections=(day=(; group="diary", on_invalid=:first),))
end

HTMXObjects.vendorfiles("diary-vendor");
route!(Diary(); prefix="/diary", operation_policy=:blocking);
site = mktempdir();
export_site(site; pages=["/diary"]);
page = read(joinpath(site, "diary.html"), String) # hide
@assert occursin("data-htmxo-selection=", page) # hide
response = dispatch(:GET, "/diary/days?day=2"; headers=["HX-Request" => "true"]) # hide
@assert response.status == 200 # hide
@assert occursin("–", String(response.body)) # hide
readdir(site)
```

Keep `diary-vendor` beside `diary.html` when copying the export.
Open `joinpath(site, "diary.html")`. Click a row, press Enter or Space
on a focused row, or change the day control. Day 2 shows “–”. Switch to B
and the first enabled day, 3, replaces day 2. A valid day stays selected.
An empty calendar disables the control and hides the result.

To add a plot, load `using AlgebraOfVega` (≥ 0.2.88) and pass
`extra_head=vega_head(; source=:inline)` to `HTMXObjects.htmx`.
In `days()`, place the plot beside the table with
`to_node(data(bound(daily; columns=(:day, :estimate))) * mapping(:day, :estimate) *
visual(Scatter) * config(link=(; group="diary", key=:day, on=:click, address=false)))`.
Clicking a mark selects its day. Hover highlights temporarily. The form owns
the address. Give each independent selection its own group across the page.

Use distinct text or integer keys for a finite single choice. Options can
be fixed or read one independent finite parent directly. The export stores
one control per parent choice. Use `bound` and `@browser` for changing values.
