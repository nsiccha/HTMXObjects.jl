@testitem "format_interval writes the digits its interval supports" tags=[:unit] begin
    using HTMXObjects
    de = table_texts(:de)
    f(args...; kw...) = format_interval(args...; kw...)
    # Every number rounded at the second significant digit of the width, with
    # every decimal of that place (`3.20`), halves away from zero (450 at
    # hundreds is 500).
    @test f(22.3, 13.1, 34.2) == "22 (13–34)" && f(52, 31, 78) == "52 (31–78)"
    @test f(3.214, 2.951, 3.482) == "3.21 (2.95–3.48)" && f(3.2, 2.95, 3.48) == "3.20 (2.95–3.48)"
    @test f(0.523, 0.361, 0.712) == "0.52 (0.36–0.71)" && f(450, 120, 1800) == "500 (100–1,800)"
    @test f(22_430, 21_510, 23_320; compact=false) == "22,400 (21,500–23,300)"
    # An estimate outside its interval is rounded at the same place.
    @test f(9.96, 9.1, 9.6) == "9.96 (9.10–9.60)"
    # In the table's language.
    @test f(22_430, 21_510, 23_320; texts=de, compact=false) == "22.400 (21.500–23.300)" && f(3.2, 2.95, 3.48; texts=de) == "3,20 (2,95–3,48)"
    # A power of ten where format_number writes one, its digits kept.
    @test f(1.23e-5, 1.05e-5, 1.41e-5) == "1.23·10⁻⁵ (1.05·10⁻⁵–1.41·10⁻⁵)"
    @test f(2.2e16, 1.0e16, 3.0e16; texts=de) == "2,2·10¹⁶ (1,0·10¹⁶–3,0·10¹⁶)"
    # A negative bound: a word, since the dash would read as a minus.
    @test f(-5.2, -8.1, -2.3) == "-5.2 (-8.1 to -2.3)" && f(-5.2, -8.1, -2.3; texts=de) == "−5,2 (−8,1 bis −2,3)"
    @test f(0.004, -0.01, 0.02) == "0.004 (-0.010 to 0.020)" && f(0.004, -0.01, 0.02; texts=de) == "0,004 (−0,010 bis 0,020)"
    # German writes the minus sign U+2212, as German typography does, on
    # either sign of the interval; the word follows it.
    @test f(-0.42, -0.61, -0.25; texts=de) == "−0,42 (−0,61 bis −0,25)"
    @test f(-0.12, -0.30, 0.05; texts=de) == "−0,12 (−0,30 bis 0,05)"
    @test f(-0.12, 0.01, 0.05; texts=de) == "−0,120 (0,010–0,050)" && f(-1.5, -Inf, 2.0; texts=de) == "−1,5 (−∞ bis 2)"
    @test f(-5.2, -8.1, -2.3; texts=table_texts(:de; minus="-")) == "-5,2 (-8,1 bis -2,3)"
    @test f(-1.2e-5, -1.41e-5, -1.05e-5; texts=de) == "−1,20·10⁻⁵ (−1,41·10⁻⁵ bis −1,05·10⁻⁵)"
    # The other rules.
    @test f(52, 31, 78; width_digits=1) == "50 (30–80)"
    @test f(0.5, 0.02, 3.1) == "0.5 (0.0–3.1)" && f(0.5, 0.02, 3.1; log=true) == "0.5 (0.02–3)"
    @test f(22.3, 13.1, 34.2; log=true) == "22 (13–34)"
    @test f(52, 31, 78; digits=1) == "52.0 (31.0–78.0)" && f(0.523, 0.361, 0.712; sigdigits=1) == "0.5 (0.4–0.7)"
    # No width, no digits from it; no bounds, the estimate alone.
    @test f(5, 5, 5) == "5 (5–5)" && f(22.3, missing, 34.2) == "22.3" && f(22.3, nothing, nothing) == "22.3"
    @test f(missing, 13.1, 34.2) == "– (13–34)" && f(missing, missing, missing) == "–"
    @test f(1.5, 1.0, Inf) == "1.5 (1–∞)"
    # The value and its fields; the texts can be replaced.
    x = IntervalEstimate(22.3, 13.1, 34.2)
    @test format_interval(x) == "22 (13–34)" && (x.estimate, x.lower, x.upper) == (22.3, 13.1, 34.2)
    @test IntervalEstimate(1 // 2, missing, 1).lower === missing
    @test format_interval(x; texts=table_texts(; interval="{estimate} [{lower}, {upper}]")) == "22 [13, 34]"
    # refused: an interval ending before it starts sets no digits; two rules
    # for one interval's digits; log digits of a quantity that is not
    # positive; values that are no numbers (dev §1).
    @test_throws ArgumentError IntervalEstimate(1, 3, 2)
    @test_throws ArgumentError IntervalEstimate(true, 1, 2)
    @test_throws ArgumentError IntervalEstimate("1", 1, 2)
    @test_throws ArgumentError f(1, 0, 2; log=true)
    @test_throws ArgumentError f(1, 0.5, 2; log=true, digits=1)
    @test_throws ArgumentError f(1, 0, 2; digits=1, sigdigits=1)
    @test_throws ArgumentError f(1, 0, 2; width_digits=0)
    @test_throws ArgumentError f(1, 0, 2; width_digits=16)
    @test_throws ArgumentError table_texts(; interval="{estimate} ({low}–{upper})")
end

@testitem "log intervals keep their precision when the ratio overflows" tags=[:unit] begin
    using HTMXObjects
    opts = (; log=true, max_sigdigits=4, compact=false)
    for (est, lo, hi, expected) in (
        (2.5, 1e-310, 5.0, "3 (1·10⁻³¹⁰–5)"),
        (5e-11, nextfloat(0.0), 1e-10, "5·10⁻¹¹ (5·10⁻³²⁴–1·10⁻¹⁰)"),
        (5e199, 1e-200, 1e200, "5·10¹⁹⁹ (1·10⁻²⁰⁰–1·10²⁰⁰)"),
    )
        @test format_interval(est, lo, hi; opts...) == expected
        cell = interval_cell(IntervalEstimate(est, lo, hi; opts...))
        @test HTMXObjects._html_text_content(repr("text/html", cell)) == expected
    end
    # Either side of overflow, a width of a few hundred decades has the same precision.
    @test format_interval(2.5, 1e-307, 5.0; log=true, width_digits=5) == "2.5 (1·10⁻³⁰⁷–5)"
    @test format_interval(2.5, 1e-310, 5.0; log=true, width_digits=5) == "2.5 (1·10⁻³¹⁰–5)"
    @test format_interval(12.345, 4.0, 40.0; log=true, width_digits=3) == "12 (4–40)"
end

@testitem "an interval that sets no digits leaves three, never every digit" tags=[:unit] begin
    using HTMXObjects
    de = table_texts(:de)
    f(args...; kw...) = format_interval(args...; kw...)
    x = 65.89553420425894
    # No bounds, width zero, a width of rounding error, an open end (decision `0ucanog`).
    @test f(x, missing, missing) == f(x, NaN, NaN) == f(x, 61.2345, missing) == "65.9" && f(x, missing, missing; texts=de) == "65,9"
    @test f(x, x, x) == "65.9 (65.9–65.9)" && f(2.5, 2.5, nextfloat(2.5)) == "2.5 (2.5–2.5)"
    @test f(x, 61.2345, Inf) == "65.9 (61.2–∞)" && f(120.123456789, 80.987654321, Inf; texts=de) == "120 (81,0–∞)"
    @test f(x, x, x; log=true) == "65.9 (65.9–65.9)" && f(missing, x, Inf) == "– (65.9–∞)"
    # A rounded number keeps its zeros; one that three digits state exactly
    # stays short (snag format-number-un-35433759).
    @test f(1.0004, 1.0004, 1.0004) == "1.00 (1.00–1.00)" && f(1.0004, missing, missing) == "1.00" && f(1.5, 1.0, Inf) == "1.5 (1–∞)"
    @test f(76_034.567, 76_034.567, 76_034.567) == "76.0k (76.0–76.0k)" && f(999_960.0, 999_960.0, Inf) == "1.00M (1.00M–∞)"
    @test f(0.3, 0.3, 0.1 + 0.2) == "0.3 (0.3–0.3)"
    # Whole units are never cut, and an integer in full keeps every digit.
    @test f(4490.304489850998, missing, missing) == "4,490" && f(22_430.123, nothing, nothing; compact=false) == "22,430"
    @test f(123_456, 123_456, Inf; compact=false) == "123,456 (123,456–∞)"
    # Compact: the estimate alone as `format_number` writes it, the others in
    # their unit, whose whole units are kept.
    @test f(22_430.123, missing, missing) == "22k" && f(76_234.567, 76_234.567, 76_234.567) == "76.2k (76.2–76.2k)"
    @test f(263_456, 263_456, Inf) == "263k (263k–∞)" && f(1_682_946, 1_682_946, 1_682_946) == "1.68M (1.68–1.68M)"
    # As `format_number` writes an estimate whose uncertainty sets no digits.
    for y in (x, 1.0004123, 0.0912345678, 4490.304489850998, 3.12345e-5, 2.23456e16, 22_430.123, 12.5, 7)
        @test f(y, missing, missing) == format_number(y; uncertainty=missing, compact=true)
        @test f(y, missing, missing; compact=false) == format_number(y; uncertainty=missing)
    end
    # A rule the caller names decides instead, with more digits or fewer.
    @test f(x, x, x; max_sigdigits=5) == "65.896 (65.896–65.896)" && f(x, missing, missing; digits=3) == "65.896"
    @test f(x, missing, missing; sigdigits=2) == "66" && f(x, missing, missing; max_sigdigits=15) == "65.8955342042589"
    # A width beyond the largest Float64 sets none either.
    @test f(0.0, -1e308, 1e308) == "0 (-1·10³⁰⁸ to 1·10³⁰⁸)"
    # The exact numbers stay in the cell.
    cell = repr("text/html", interval_cell(x, missing, missing))
    @test HTMXObjects._html_text_content(cell) == "65.9" && contains(cell, "data-sort-value=\"65.89553420425894\"")
end

@testitem "a NaN in an interval is no value; an infinite bound is one" tags=[:unit] begin
    using HTMXObjects
    de = table_texts(:de)
    f(args...; kw...) = format_interval(args...; kw...)
    # NaN is how a computation that returns numbers only says "none": written
    # as missing is, never as the word NaN (snag format-interval-cf73cb77).
    @test f(5.0, NaN, NaN; texts=de) == f(5.0, missing, missing; texts=de) == "5"
    @test f(5.0, NaN, NaN) == "5" && f(5.0, 3.0, NaN; texts=de) == "5" && f(5.0, NaN, 9.0; log=true) == "5"
    @test f(NaN, 13.1, 34.2; texts=de) == f(missing, 13.1, 34.2; texts=de) == "– (13–34)"
    @test f(NaN, NaN, NaN; texts=de) == "–"
    # An infinite bound is a bound: an interval open at that end.
    @test f(120.0, 80.0, Inf; texts=de) == "120 (80–∞)" && f(-1.5, -Inf, 2.0; texts=de) == "−1,5 (−∞ bis 2)"
    # The value keeps what it was given; its cell writes no NaN sort value or
    # CSV field, the cell of a missing value.
    x = IntervalEstimate(5.0, NaN, NaN)
    @test isnan(x.lower) && isnan(x.upper) && format_interval(x; texts=de) == "5"
    cell(args...) = repr("text/html", interval_cell(args...; texts=de))
    @test cell(5.0, NaN, NaN) == cell(5.0, missing, missing) && !occursin("NaN", cell(5.0, NaN, NaN))
    @test cell(NaN, 3.0, 7.0) == cell(missing, 3.0, 7.0)
    table(e) = repr("text/html", render_table([(; q="a", e)]; texts=de, id="t"))
    @test table(IntervalEstimate(5.0, NaN, NaN)) == table(IntervalEstimate(5.0, missing, missing))
end

@testitem "max_sigdigits caps the precision supported by the interval" tags=[:unit] begin
    using HTMXObjects
    x = IntervalEstimate(1.0, 1.0, 1.0000011; max_sigdigits=4)
    @test format_interval(x) == "1.000 (1.000–1.000)"
    @test format_interval(x; texts=table_texts(:de)) == "1,000 (1,000–1,000)"
    @test format_interval(x; max_sigdigits=3) == "1.00 (1.00–1.00)"
    @test format_interval(x; max_sigdigits=nothing) == "1.0000000 (1.0000000–1.0000011)"
    @test repr(x) == "IntervalEstimate(1.0, 1.0, 1.0000011; max_sigdigits = 4)"
    f(args...; kw...) = format_interval(args...; max_sigdigits=4, kw...)
    @test f(1.73126, 1.34286, 2.71234) == "1.7 (1.3–2.7)"
    @test f(1000.004, 1000.0039, 1000.0041) == "1,000 (1,000–1,000)"
    @test f(1.23456e-6, 1.23455e-6, 1.23458e-6) == "1.235·10⁻⁶ (1.235·10⁻⁶–1.235·10⁻⁶)"
    # A carry across a power of ten, and an estimate outside its bounds.
    @test f(-9.99999, -9.999999, -9.99998) == "-10.00 (-10.00 to -10.00)"
    @test f(12.34567, 1.234501, 1.234509) == "12.35 (1.23–1.23)"
    @test f(12890, 0.4, 5.0; compact=false) == "12,890 (0–10)"
    @test f(1.234499, 1.234498, 1.234501) == "1.234 (1.234–1.235)"
    @test format_interval(x; digits=7) == format_interval(x)
    @test format_interval(x; digits=1) == "1.0 (1.0–1.0)"
    @test f(1.23456, 1.23455, 1.23457; log=true) == "1.235 (1.235–1.235)"
    @test f(0.5, 0.02, 3.1; log=true) == "0.5 (0.02–3)"
    @test f(1.23456, 1.23455, 1.23457; sigdigits=3) == "1.23 (1.23–1.23)"
    @test f(1.23456, 1.23455, 1.23457; sigdigits=7) == "1.235 (1.235–1.235)"
    # Without a finite width there is no place to pad to. A missing bound
    # hides the other bound, including when choosing a place for fixed digits.
    @test f(1.23456, 1.23456, 1.23456) == "1.235 (1.235–1.235)"
    @test f(0, 0, 0) == "0 (0–0)"
    @test f(0.1f0, nothing, nothing; max_sigdigits=15) == "0.1"
    @test f(1.23456, missing, 1e6; digits=5) == "1.235"
    @test f(1.23456, 1.0, Inf) == "1.235 (1–∞)" && f(1.23456, NaN, Inf) == "1.235"
    @test f(missing, 123456, Inf; compact=false) == "– (123,500–∞)"
    @test f(99995, nothing, nothing; compact=false) == "100,000"
    @test f(1.23456e-5, nothing, nothing; digits=10) == "0.00001235"
    huge = big(12345) * big(10)^396
    @test f(huge, nothing, nothing; digits=3) == format_number(big(1235) * big(10)^397)
    @test_throws ArgumentError IntervalEstimate(1, 1, 1; max_sigdigits=0)
    @test_throws ArgumentError format_interval(x; max_sigdigits=16)
    @test_throws ArgumentError interval_cell(x; max_sigdigits=-1)

    raw = IntervalEstimate(x.estimate, x.lower, x.upper)
    cell = repr("text/html", interval_cell(x))
    @test cell == repr("text/html", interval_cell(raw; max_sigdigits=4))
    @test HTMXObjects._html_text_content(cell) == format_interval(x)
    @test first(split(cell, '>')) == first(split(repr("text/html", interval_cell(raw)), '>'))
    table = SemanticTable((ratio=[x],))
    @test contains(repr("text/markdown", table), "| 1.000 (1.000–1.000) |")
    @test contains(repr("text/plain", table), "1.0\t1.0\t1.0000011")
end

@testitem "interval_cell keeps the exact numbers for sorting and the CSV" tags=[:unit] begin
    using HTMXObjects
    html(x) = repr("text/html", x)
    attr(cell, name) = let m = match(Regex("$name=\"([^\"]*)\""), cell); isnothing(m) ? nothing : replace(m[1], "&quot;" => "\"") end
    text(cell) = HTMXObjects._html_text_content(cell)
    c = html(interval_cell(22.3, 13.1, 34.2; texts=table_texts(:de)))
    @test text(c) == "22 (13–34)" && attr(c, "data-sort-value") == "22.3" && attr(c, "data-htmxo-number") == "22.3"
    @test attr(c, "data-htmxo-sort-keys") == "[22.3,13.1,34.2,21.1,0.946188340807175]"
    @test attr(c, "data-htmxo-interval") == "[\"22.3\",\"13.1\",\"34.2\"]"
    @test html(interval_cell(IntervalEstimate(22.3, 13.1, 34.2); texts=table_texts(:de))) == c
    gap = html(interval_cell(missing, 13.1, 34.2))
    @test text(gap) == "– (13–34)" && isnothing(attr(gap, "data-sort-value")) && attr(gap, "data-htmxo-number") == ""
    @test attr(gap, "data-htmxo-interval") == "[\"\",\"13.1\",\"34.2\"]"
    # A German negative shows the minus sign; the sort keys and CSV keep `-`.
    neg = html(interval_cell(-0.42, -0.61, -0.25; texts=table_texts(:de)))
    @test text(neg) == "−0,42 (−0,61 bis −0,25)" && attr(neg, "data-sort-value") == "-0.42"
    @test attr(neg, "data-htmxo-interval") == "[\"-0.42\",\"-0.61\",\"-0.25\"]"
    # Further attributes reach the cell; the digits keywords are format_interval's.
    styled = html(interval_cell(52, 31, 78; width_digits=1, class="num"))
    @test text(styled) == "50 (30–80)" && attr(styled, "class") == "num" && attr(styled, "data-htmxo-interval") == "[\"52\",\"31\",\"78\"]"
    @test occursin(">22 <span class=\"htmxo-interval-bounds\">(13–34)</span></td>", c)
    @test occursin("<span class=\"htmxo-interval-bounds\">(−0,61 bis −0,25)</span>", neg)
    @test !occursin("<span", html(interval_cell(1, missing, 2)))
    for template in ("〔{upper} à {lower}〕 < {estimate}", "{lower} < {estimate} < {upper}", "{estimate}")
        texts = table_texts(; interval=template)
        cell = interval_cell(2, 1, 3; texts, digits=0)
        @test text(html(cell)) == format_interval(2, 1, 3; texts, digits=0) == HTMXObjects._md_text(cell)
        @test occursin("<span class=\"htmxo-interval-bounds\">〔3 à 1〕</span>", html(cell)) == startswith(template, "〔")
    end
end

@testsnippet ExpectedIntervalMarkup begin
    interval_markup(estimate, bounds) = ">$estimate <span class=\"htmxo-interval-bounds\">$bounds</span></td>"
end

@testitem "tables write an IntervalEstimate as one cell sorted by its five keys" setup=[ExpectedIntervalMarkup] tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    html(x) = repr("text/html", x)
    de = table_texts(:de)
    keys_de = "data-htmxo-sort-keys=\"[&quot;Schätzwert&quot;,&quot;Untergrenze&quot;,&quot;Obergrenze&quot;,&quot;Intervallbreite&quot;,&quot;Relative Breite&quot;]\""
    csv_de = "data-htmxo-interval-csv=\"[&quot;Untergrenze&quot;,&quot;Obergrenze&quot;]\""
    est = [IntervalEstimate(3.214, 2.951, 3.482), IntervalEstimate(52.0, 31.0, 78.0)]
    table = (quantity=["CL", "V"], median=est)
    # render_table: the cell in the table's language, the header with the five
    # keys and the CSV's bound names; a SemanticTable renders through it.
    r = html(render_table(table; texts=de))
    @test contains(r, interval_markup("3,21", "(2,95–3,48)")) && contains(r, interval_markup("52", "(31–78)")) && contains(r, keys_de) && contains(r, csv_de)
    @test count("data-htmxo-interval-csv", r) == 1 && count("data-htmxo-sort-keys=\"[&quot;", r) == 1
    @test contains(to_markdown_string(render_table(table; texts=de)), "| CL | 3,21 (2,95–3,48) |")
    st = SemanticTable(table)
    @test contains(html(st), interval_markup("3.21", "(2.95–3.48)"))
    @test contains(repr("text/markdown", st), "| CL | 3.21 (2.95–3.48) |")
    # The tab-separated text keeps the exact numbers, as the CSV does.
    @test repr("text/plain", st) == "quantity\tmedian\tmedian / Lower bound\tmedian / Upper bound\nCL\t3.214\t2.951\t3.482\nV\t52.0\t31.0\t78.0\n"
    # master_detail_table: a bare IntervalEstimate among the master cells, a
    # String header, and default_sort on one of the five keys.
    items = [(id="a", name="Alpha", e=IntervalEstimate(22.3, 13.1, 34.2)), (id="b", name="Beta", e=IntervalEstimate(3.2, 2.95, 3.48)),
             (id="c", name="Gamma", e=IntervalEstimate(40.0, 39.0, 41.0))]
    md(; kw...) = html(master_detail_table(["Name", "Schätzung"], items; key=it -> it.id,
        master=it -> (h.td(it.name), it.e), detail=it -> h.p("d"), texts=de, kw...))
    m = md()
    @test contains(m, interval_markup("22", "(13–34)")) && contains(m, interval_markup("3,20", "(2,95–3,48)")) && contains(m, keys_de) && contains(m, csv_de)
    order(s) = [x[1] for x in eachmatch(r"id=\"row-(\w)\"", s)]
    @test order(md(default_sort=(col="Schätzung", key="Obergrenze", dir=:desc))) == ["c", "a", "b"]
    @test order(md(default_sort=(col="Schätzung", key="Intervallbreite", dir=:asc))) == ["b", "c", "a"]
    # A header that names its keys keeps them; the cells carry the values.
    named = html(master_detail_table([ColumnSpec("Name"), ColumnSpec("E"; help="95 %", sort_keys=interval_sort_keys(; texts=de))],
        items; key=it -> it.id, master=it -> (h.td(it.name), it.e), detail=it -> h.p("d"), texts=de))
    @test contains(named, keys_de) && contains(named, "title=\"95 %\"")
    # sortable_table: hand-built interval cells give a String header the keys.
    rows = [h.tr(h.td(it.name), interval_cell(it.e; texts=de)) for it in items]
    s = html(sortable_table(["Name", "Schätzung"], rows; texts=de))
    @test contains(s, keys_de) && contains(s, csv_de)
    # A pre-built <th> stays as it is, but still names the CSV's bounds.
    pre = html(sortable_table(["Name", h.th("Schätzung")], rows; texts=de))
    @test !contains(pre, keys_de) && contains(pre, "<th $csv_de>Schätzung</th>")
    # A regroupable table: the leaves' column gets the keys, group rows no values.
    g = html(master_detail_table(["Name", "Schätzung"], items; key=it -> it.id, master=it -> (h.td(it.name), it.e),
        detail=it -> h.p("d"), texts=de, groupings=["Keine" => nothing, "Gruppe" => it -> it.id == "b" ? "B" : "A"], group_by=["Gruppe"]))
    @test contains(g, keys_de) && count("data-htmxo-interval=", g) >= 3
    # refused: a column whose sort keys the table computes, and a cell that
    # carries its own (dev §1: never overwrite silently).
    err = try
        master_detail_table([ColumnSpec("Name"), ColumnSpec("E"; sort_keys=interval_sort_keys(it -> 1, it -> 0, it -> 2))], items;
            key=it -> it.id, master=it -> (h.td(it.name), it.e), detail=it -> h.p("d"))
        nothing
    catch e
        sprint(showerror, e)
    end
    @test !isnothing(err) && contains(err, "drop `sort_keys`")
end

@testitem "an IntervalEstimate keeps its rounding options wherever a table writes it" setup=[ExpectedIntervalMarkup] tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    html(x) = repr("text/html", x)
    de = table_texts(:de)
    # The value keeps format_interval's options and is written with them.
    conc = IntervalEstimate(0.5, 0.02, 3.1; log=true)
    @test format_interval(conc) == "0.5 (0.02–3)" && format_interval(conc; texts=de) == "0,5 (0,02–3)"
    @test (conc.estimate, conc.lower, conc.upper, conc.log, conc.width_digits) == (0.5, 0.02, 3.1, true, 2)
    @test format_interval(IntervalEstimate(52, 31, 78; width_digits=1)) == "50 (30–80)"
    @test format_interval(IntervalEstimate(52, 31, 78; digits=1)) == "52.0 (31.0–78.0)"
    @test format_interval(IntervalEstimate(0.523, 0.361, 0.712; sigdigits=1)) == "0.5 (0.4–0.7)"
    # Without options it is written as before; options are the same as given in the call.
    @test format_interval(IntervalEstimate(0.5, 0.02, 3.1)) == "0.5 (0.0–3.1)"
    @test format_interval(conc) == format_interval(0.5, 0.02, 3.1; log=true)
    # A keyword in the call replaces the value's: width_digits alone, and log,
    # digits and sigdigits as one rule.
    @test format_interval(conc; digits=1) == "0.5 (0.0–3.1)" && format_interval(conc; log=false) == "0.5 (0.0–3.1)"
    @test format_interval(IntervalEstimate(52, 31, 78; digits=1); width_digits=1) == "52.0 (31.0–78.0)"
    @test format_interval(IntervalEstimate(52, 31, 78; width_digits=1); digits=0) == "52 (31–78)"
    @test format_interval(IntervalEstimate(0.5, 0.02, 3.1; width_digits=3)) == "0.50 (0.02–3.10)"
    @test format_interval(IntervalEstimate(0.5, 0.02, 3.1; width_digits=3); log=true) == "0.5 (0.02–3.1)"
    # Its cell is the cell the same options give for the three numbers, the
    # exact numbers for sorting and the CSV included.
    @test html(interval_cell(conc; texts=de)) == html(interval_cell(0.5, 0.02, 3.1; texts=de, log=true))
    @test html(interval_cell(conc; texts=de, digits=1)) == html(interval_cell(0.5, 0.02, 3.1; texts=de, digits=1))
    # Every table writes it with its options (log: 10 (3–40), where the default
    # writes 12 (3–40)): render_table, a SemanticTable
    # (HTML, Markdown and the tab-separated exact text) and bare master cells.
    table = (Probe=["A", "B"], Konzentration=[conc, IntervalEstimate(12.0, 3.0, 40.0; log=true)])
    r = html(render_table(table; texts=de))
    @test contains(r, interval_markup("0,5", "(0,02–3)")) && contains(r, interval_markup("10", "(3–40)"))
    @test contains(r, "data-htmxo-interval=\"[&quot;0.5&quot;,&quot;0.02&quot;,&quot;3.1&quot;]\"")
    @test contains(to_markdown_string(render_table(table; texts=de)), "| A | 0,5 (0,02–3) |")
    st = SemanticTable(table)
    @test contains(html(st), interval_markup("0.5", "(0.02–3)")) && contains(repr("text/markdown", st), "| A | 0.5 (0.02–3) |")
    @test contains(repr("text/plain", st), "A\t0.5\t0.02\t3.1\n")
    items = [(id="a", e=conc), (id="b", e=IntervalEstimate(12.0, 3.0, 40.0; log=true))]
    m = html(master_detail_table(["Probe", "Konzentration"], items; key=it -> it.id,
        master=it -> (h.td(it.id), it.e), detail=it -> h.p("d"), texts=de))
    @test contains(m, interval_markup("0,5", "(0,02–3)")) && contains(m, interval_markup("10", "(3–40)"))
    pair = html(h.tbody(master_detail_pair("a", Any[h.td("a"), conc], h.p("d"), 2; texts=de)...))
    @test contains(pair, interval_markup("0,5", "(0,02–3)"))
    # It is written as the call that makes it.
    @test repr(IntervalEstimate(22.3, 13.1, 34.2)) == "IntervalEstimate(22.3, 13.1, 34.2)"
    @test repr(conc) == "IntervalEstimate(0.5, 0.02, 3.1; log = true)"
    @test repr(IntervalEstimate(1 // 2, missing, nothing; digits=1, width_digits=1)) ==
          "IntervalEstimate(1//2, missing, nothing; width_digits = 1, digits = 1)"
    # refused when the value is made: options format_interval would refuse for
    # this interval (dev §1: at the source, not when a table renders it).
    @test_throws ArgumentError IntervalEstimate(1, 0, 2; log=true)
    @test_throws ArgumentError IntervalEstimate(1, 0.5, 2; log=true, digits=1)
    @test_throws ArgumentError IntervalEstimate(1, 0, 2; digits=1, sigdigits=1)
    @test_throws ArgumentError IntervalEstimate(1, 0, 2; width_digits=0)
    @test_throws ArgumentError IntervalEstimate(1, 0, 2; digits=11)
    @test contains(sprint(showerror, try IntervalEstimate(1, 0, 2; log=true) catch e; e end), "IntervalEstimate: log=true")
    # A log value without both bounds has no ratio to refuse.
    @test format_interval(IntervalEstimate(0.5, missing, 3.1; log=true)) == "0.5"
end

@testitem "an interval column sorts by its bounds and exports three CSV columns browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        de = table_texts(:de)
        # `e` and `f` have no value (a forecast before its issue time): they
        # sort last in both directions and export empty fields.
        table = (Name=["a", "b", "c", "d", "e", "f"],
                 Median=[IntervalEstimate(22.3, 13.1, 34.2; max_sigdigits=1), IntervalEstimate(3.2, 2.95, 3.48),
                         IntervalEstimate(40.0, 39.0, 41.0), IntervalEstimate(missing, 1.0, 2.0), missing, nothing])
        t = render_table(table; texts=de, id="iv", download=false)
        # Long text on purpose: written in full, not in thousands.
        cells = [interval_cell(9_800, 7_400, 12_800; digits=0, compact=false) for _ in 1:3]
        layout = h.div(sortable_table(["A", "B", "C"], [h.tr(cells...)]; sortable=false, column_menu=false);
                       id="layout")
        # One unusually wide range competes with fourteen ordinary ranges
        # and a multi-word label. Count actual text lines in the held table.
        ordinary = first(cells)
        wide = interval_cell(9_800_000, 7_400_000, 12_800_000; digits=0, compact=false)
        rows = [h.tr(h.td("Minimum over the last measurement of this quantity"),
                     ordinary, ordinary, i == 1 ? wide : ordinary) for i in 1:5]
        crowded = h.div(sortable_table(["Quantity", "A", "B", "C"], rows; sortable=false, column_menu=false);
                        id="crowded")
        driver = h.script(Raw(raw"""
            window.addEventListener('load', async function() {
                const layout = document.getElementById('layout'), table = layout.querySelector('table');
                const cell = table.tBodies[0].rows[0].cells[0];
                const lines = node => {
                    const range = document.createRange();
                    range.selectNodeContents(node);
                    return Array.from(range.getClientRects(), rect => rect.top);
                };
                // Resize the same table both ways. At the middle width the
                // estimate moves above the intact bounds. At the smallest
                // width the bounds can wrap without widening the table.
                document.body.dataset.layout = [750, 480, 300, 750].map(width => {
                    layout.style.width = width + 'px';
                    htmxoColumnsMeasure(table, true);
                    const bounds = lines(cell.querySelector('.htmxo-interval-bounds').firstChild);
                    const estimate = lines(cell.firstChild)[0];
                    const mostLines = Math.max(...Array.from(table.querySelectorAll('.htmxo-interval-bounds'),
                        span => lines(span.firstChild).length));
                    return [Math.round(estimate) === Math.round(bounds[0]), mostLines, table.offsetWidth <= width + 1].join('/');
                }).join(' ');
                const frame = document.getElementById('crowded'), mixed = frame.querySelector('table');
                const spans = mixed.querySelectorAll('.htmxo-interval-bounds');
                const padding = () => parseFloat(getComputedStyle(spans[0].parentElement).paddingLeft);
                let normal;
                document.body.dataset.crowded = [125, 66, 125].map(width => {
                    frame.style.width = width + 'ch';
                    htmxoColumnsMeasure(mixed, true);
                    if (normal === undefined) normal = padding();
                    const split = Array.from(spans).filter(span => lines(span.firstChild).length > 1);
                    return [Math.round(100 * padding() / normal), split.length,
                            split.every(span => span === spans[2]), mixed.offsetWidth <= frame.clientWidth + 1].join('/');
                }).join(' ');
                const body = document.getElementById('iv');
                const th = body.closest('table').querySelectorAll('thead th')[1];
                const names = () => Array.from(body.rows).map(r => r.cells[0].textContent).join(',');
                th.querySelector('[data-htmxo-sort-pick="2:desc"]').click();     // upper bound, descending
                document.body.dataset.upper = names();
                th.querySelector('[data-htmxo-sort-pick="3:asc"]').click();      // width, ascending
                document.body.dataset.width = names();
                const createURL = URL.createObjectURL, anchorClick = HTMLAnchorElement.prototype.click;
                let blob = null;
                URL.createObjectURL = b => { blob = b; return 'blob:test'; };
                HTMLAnchorElement.prototype.click = function() {};
                try { downloadTableCsv(body, 'iv.csv'); } finally {
                    URL.createObjectURL = createURL; HTMLAnchorElement.prototype.click = anchorClick;
                }
                document.body.dataset.csv = blob ? await blob.text() : '';
                document.body.dataset.done = '1';
            });
            """))
        page = string("<!doctype html><html><head><meta charset=\"utf-8\">", repr("text/html", sortable_table_js()),
            repr("text/html", download_table_js()), "<style>td,th{padding:8px var(--pico-spacing)}</style>",
            repr("text/html", htmxo_utility_styles()), "<style>#crowded{font:16px/20px monospace;--pico-spacing:2ch} ",
            "#crowded :is(td,th){font:inherit} #crowded table,#layout table{width:100%;border-collapse:collapse} ",
            "#layout :is(td,th){font:16px/20px monospace;padding:0}</style>",
            "</head><body>", repr("text/html", t), repr("text/html", layout), repr("text/html", crowded),
            repr("text/html", driver), "</body></html>")
        dom = mktempdir() do directory
            fixture = joinpath(directory, "page.html")
            write(fixture, page)
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        attr(name) = let m = match(Regex("data-$name=\"([^\"]*)\""), dom); isnothing(m) ? nothing : m[1] end
        @test attr("layout") == "true/1/true false/1/true false/2/true true/1/true"
        @test attr("crowded") == "100/0/true/true 50/1/true/true 100/0/true/true"
        # By the upper bound: 41 > 34,2 > 3,48 > 2; by the width: 0,53 < 1 < 2 < 21,1.
        @test attr("upper") == "c,a,b,d,e,f"
        @test attr("width") == "b,d,c,a,e,f"
        unescape(s) = replace(s, "&quot;" => "\"", "&#10;" => "\n", "&amp;" => "&", "&lt;" => "<", "&gt;" => ">")
        csv = split(unescape(something(attr("csv"), "")), '\n')
        @test csv[1] == "Name,Median,Median / Untergrenze,Median / Obergrenze"
        @test csv[2:end] == ["b,3.2,2.95,3.48", "d,,1.0,2.0", "c,40.0,39.0,41.0", "a,22.3,13.1,34.2", "e,,,", "f,,,"]
    end
end

@testitem "page shell and table runtime expose htmxoFormatInterval, htmxoFormatNumber and htmxoTableTexts" tags=[:unit] begin
    using HTMXObjects, JSON
    import HTMXObjects: h
    for runtime in (repr("text/html", master_detail_js()),
                    repr("text/html", comparison_js()),
                    repr("text/html", sortable_table_js()),
                    repr("text/html", htmx(h.p("x"); tables=false, htmx_version=nothing,
                        hyperscript_version=nothing, katex_version=nothing, prism_version=nothing)))
        @test contains(runtime, "function htmxoFormatInterval(")
        @test contains(runtime, "function htmxoFormatNumber(")
        @test contains(runtime, "function htmxoTableTexts(")
        @test contains(runtime, "var htmxoFormatLocales = ")
    end
    # Including `master_detail_js()` beside `sortable_table_js()` runs
    # `_md_runtime_js()` twice in one global scope: keep top-level bindings `var`/`function`.
    @test !occursin(r"^(?:const|let)\s"m, HTMXObjects._md_runtime_js())
    locales = JSON.parse(HTMXObjects._format_locales_json())
    @test Set(keys(locales)) == Set(["en", "de"])
    @test locales["de"]["decimal"] == "," && locales["de"]["minus"] == "\u2212"
    @test locales["de"]["interval_signed"] == "{estimate} ({lower} bis {upper})"
    @test locales["de"]["compact_thousand"] == "{number}\u00a0Tsd."
    @test locales["en"]["compact_thousand"] == "{number}k" && locales["en"]["compact_from"] == 10_000
end

@testitem "htmxoFormatInterval and htmxoFormatNumber match Julia in a browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, JSON, Random
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        de = table_texts(:de)
        en = table_texts(:en)
        jsv(::Nothing) = "null"
        jsv(::Missing) = "undefined"
        jsv(x::BigInt) = string(x, "n")
        jsv(x::Integer) = string(x)
        jsv(x::AbstractFloat) = isnan(x) ? "NaN" : isinf(x) ? (x > 0 ? "Infinity" : "-Infinity") : HTMXObjects._js_number_text(Float64(x))

        # Curated interval cases covering every format_interval rule in both :en and :de.
        interval_cases = String[]
        function add_iv(est, lo, hi, locale_name, texts; kw...)
            opts = Dict{String,Any}("texts" => locale_name)
            for (k, v) in pairs(kw)
                opts[string(k)] = v
            end
            want = format_interval(est, lo, hi; texts, kw...)
            push!(interval_cases, string("[", jsv(est), ",", jsv(lo), ",", jsv(hi), ",", JSON.json(opts), ",", JSON.json(want), "]"))
        end
        curated = [
            (22.3, 13.1, 34.2, (;)),
            (52.0, 31.0, 78.0, (;)),
            (3.214, 2.951, 3.482, (;)),
            (3.2, 2.95, 3.48, (;)),
            (0.523, 0.361, 0.712, (;)),
            (450.0, 120.0, 1800.0, (;)),
            (9.96, 9.1, 9.6, (;)),
            (22_300, 13_100, 34_200, (;)),
            (22_430, 21_510, 23_320, (;)),
            (22_430, 21_510, 23_320, (; compact=false)),
            (2_237_982, 1_961_148, 2_547_167, (;)),
            (9_870, 8_100, 11_900, (;)),
            (4_200, 3_100, 5_600, (;)),
            (1_397_680, 1_366_534, 1_428_887, (;)),
            (1_397_680, 1_397_600, 1_397_760, (;)),
            (450_000, 8_000, 1_800_000, (;)),
            (999_000, 998_500, 999_700, (;)),
            (1.23e9, 1.05e9, 1.41e9, (;)),
            (1.23e12, 1.05e12, 1.41e12, (;)),
            (1.23e-5, 1.05e-5, 1.41e-5, (;)),
            (2.2e16, 1.0e16, 3.0e16, (;)),
            (-5.2, -8.1, -2.3, (;)),
            (0.004, -0.01, 0.02, (;)),
            (-0.42, -0.61, -0.25, (;)),
            (-0.12, -0.30, 0.05, (;)),
            (-0.12, 0.01, 0.05, (;)),
            (-1.2e-5, -1.41e-5, -1.05e-5, (;)),
            (-22_300, -34_200, -13_100, (;)),
            (3, -20_000, 400, (;)),
            (-15_000, -30_000, 200, (;)),
            (300, 0, 20_000, (;)),
            (0, -20_000, 20_000, (;)),
            (-0.0, -1.0, 1.0, (;)),
            (52, 31, 78, (; width_digits=1)),
            (52_000, 31_000, 78_000, (; width_digits=1)),
            (0.5, 0.02, 3.1, (;)),
            (0.5, 0.02, 3.1, (; log=true)),
            (0.5, 0.02, 3.1, (; width_digits=3, log=true)),
            (22.3, 13.1, 34.2, (; log=true)),
            (2.5, 1e-310, 5.0, (; log=true, max_sigdigits=4, compact=false)),
            (5e-11, nextfloat(0.0), 1e-10, (; log=true, compact=false)),
            (5e199, 1e-200, 1e200, (; log=true, compact=false)),
            (2.5, 1e-310, 5.0, (; log=true, width_digits=5)),
            (500_000, 20_000, 3_100_000, (; log=true)),
            (52, 31, 78, (; digits=1)),
            (22_430, 21_510, 23_320, (; digits=0)),
            (9_800, 7_400, 12_800, (; digits=0)),
            (0.523, 0.361, 0.712, (; sigdigits=1)),
            (22_430, 21_510, 23_320, (; sigdigits=3)),
            (1.0, 1.0, 1.0000011, (; max_sigdigits=4)),
            (1.0, 1.0, 1.0000011, (; max_sigdigits=3)),
            (1.73126, 1.34286, 2.71234, (; max_sigdigits=4)),
            (1000.004, 1000.0039, 1000.0041, (; max_sigdigits=4)),
            (1.23456e-6, 1.23455e-6, 1.23458e-6, (; max_sigdigits=4)),
            (-9.99999, -9.999999, -9.99998, (; max_sigdigits=4)),
            (12.34567, 1.234501, 1.234509, (; max_sigdigits=4)),
            (12890, 0.4, 5.0, (; compact=false, max_sigdigits=4)),
            (1.234499, 1.234498, 1.234501, (; max_sigdigits=4)),
            (123_456, 123_455, 123_457, (; max_sigdigits=4)),
            (1.23456, 1.23455, 1.23457, (; log=true, max_sigdigits=4)),
            (0.5, 0.02, 3.1, (; log=true, max_sigdigits=4)),
            (1.23456, 1.23455, 1.23457, (; sigdigits=3, max_sigdigits=4)),
            (1.23456, 1.23455, 1.23457, (; sigdigits=7, max_sigdigits=4)),
            (1.23456, 1.23456, 1.23456, (; max_sigdigits=4)),
            (0.0, 0.0, 0.0, (; max_sigdigits=4)),
            (1.23456, missing, 1e6, (; digits=5, max_sigdigits=4)),
            (1.23456, 1.0, Inf, (; max_sigdigits=4)),
            (1.23456, NaN, Inf, (; max_sigdigits=4)),
            (missing, 123_456, Inf, (; compact=false, max_sigdigits=4)),
            (missing, 123_456, Inf, (; max_sigdigits=4)),
            (99_995, nothing, nothing, (; compact=false, max_sigdigits=4)),
            (99_995, nothing, nothing, (; max_sigdigits=4)),
            (1.23456e-5, nothing, nothing, (; digits=10, max_sigdigits=4)),
            (5.0, 5.0, 5.0, (;)),
            (76_200.0, 76_200.0, 76_200.0, (;)),
            (22.3, missing, 34.2, (;)),
            (22.3, nothing, nothing, (;)),
            (76_200.0, missing, missing, (;)),
            (1_682_946.0, nothing, nothing, (;)),
            (missing, 13.1, 34.2, (;)),
            (missing, 13_100, 34_200, (;)),
            (missing, missing, missing, (;)),
            (5.0, NaN, NaN, (;)),
            (5.0, 3.0, NaN, (;)),
            (5.0, NaN, 9.0, (; log=true)),
            (NaN, 13.1, 34.2, (;)),
            (NaN, NaN, NaN, (;)),
            (1.5, 1.0, Inf, (;)),
            (120_000.0, 80_000.0, Inf, (;)),
            (-1.5, -Inf, 2.0, (;)),
            (120_000.0, -Inf, 150_000.0, (;)),
            (120_000.0, -Inf, Inf, (;)),
            (Inf, 1.0, 2.0, (;)),
            (65.89553420425894, missing, missing, (;)),
            (65.89553420425894, 65.89553420425894, 65.89553420425894, (;)),
            (65.89553420425894, 61.2345, Inf, (;)),
            (65.89553420425894, 65.89553420425894, 65.89553420425894, (; log=true)),
            (65.89553420425894, 65.89553420425894, 65.89553420425894, (; max_sigdigits=5)),
            (2.5, 2.5, nextfloat(2.5), (;)),
            (1.0004, 1.0004, 1.0004, (;)),
            (120.123456789, 80.987654321, Inf, (;)),
            (76_034.567, 76_034.567, 76_034.567, (;)),
            (999_960.0, 999_960.0, Inf, (;)),
            (1.0004e-5, missing, missing, (;)),
            (4490.304489850998, missing, missing, (;)),
            (22_430.123, missing, missing, (; compact=false)),
            (76_234.567, 76_234.567, 76_234.567, (;)),
            (263_456, 263_456, Inf, (;)),
            (big(123_456), big(123_456), Inf, (; compact=false)),
            (0.0912345678, 0.0012345678, Inf, (;)),
            (3.12345e-5, missing, missing, (;)),
            (2.23456e16, missing, missing, (;)),
            (0.0, -1e308, 1e308, (;)),
            (big(12345) * big(10)^396, nothing, nothing, (; digits=3, max_sigdigits=4)),
        ]
        for (est, lo, hi, kw) in curated, (name, texts) in (("en", en), ("de", de))
            add_iv(est, lo, hi, name, texts; kw...)
        end
        # Randomized stress sweep across orders of magnitude, signs and caps.
        rng = Xoshiro(77)
        for _ in 1:80
            scale = 10.0^rand(rng, -6:16)
            center = (rand(rng) - 0.35) * scale
            half = abs(rand(rng)) * scale * 10.0^rand(rng, -4:0)
            lo, hi = center - half, center + half
            est = center + (rand(rng) - 0.5) * half
            for (name, texts) in (("en", en), ("de", de)), kw in ((;), (; compact=false), (; max_sigdigits=4))
                add_iv(est, lo, hi, name, texts; kw...)
            end
        end

        # Curated format_number cases.
        number_cases = String[]
        function add_num(x, locale_name, texts; kw...)
            opts = Dict{String,Any}("texts" => locale_name)
            for (k, v) in pairs(kw)
                opts[string(k)] = v
            end
            want = format_number(x; texts, kw...)
            push!(number_cases, string("[", jsv(x), ",", JSON.json(opts), ",", JSON.json(want), "]"))
        end
        num_xs = Any[0.0, -0.0, 0.15623, 2.0, -1234.5, 1234567.0, 3.81e-5, 2.2e16, 76_200.0, 263_412.0,
                     1_682_946.0, 999_700.0, 9_996.0, 4_200.0, 0.45, 0.145, NaN, Inf, -Inf, nothing, missing,
                     big(10)^16, big(76_200)]
        num_opts = [(;), (; digits=0), (; digits=2), (; sigdigits=2), (; sigdigits=3),
                    (; percent=true), (; percent=true, digits=0), (; percent=true, digits=1),
                    (; compact=true), (; compact=true, digits=0), (; compact=true, sigdigits=3)]
        for x in num_xs, kw in num_opts, (name, texts) in (("en", en), ("de", de))
            x isa BigInt && haskey(kw, :percent) && continue
            add_num(x, name, texts; kw...)
        end

        # An estimate with its uncertainty: every rule and every kind of
        # unusable uncertainty, then a sweep across sizes.
        estimates = Any[(x, u) for x in num_xs for u in (1.2050013976236442, 0.0123, 70.2, 1235, 4.4e-16, 0, NaN, Inf, missing)]
        append!(estimates, [(65.89553420425894, 5.2), (-8773.06227224518, 70.22618776810617), (-58_773, 1_235), (3.2, 0.14),
                            (3.12345e-5, 2.1e-6), (0.4517, big(1)), (4490.304489850998, missing), (0.0912345678, 1e-14)])
        append!(estimates, [(x, missing) for x in (1.0004123, -1.0004123, 12.04, 0.2004, 0.99996, 9.9996e-5, 1.0004e-5, 2.0004e16, 0.1 + 0.2)])
        for _ in 1:150
            x = (rand(rng) - 0.5) * 10.0^rand(rng, -7:17)
            push!(estimates, (x, rand(rng, Bool) ? abs(x) * 10.0^(-6 * rand(rng)) : missing))
        end
        for (x, u) in estimates, kw in ((;), (; percent=true), (; compact=true)), (name, texts) in (("en", en), ("de", de))
            x isa BigInt && haskey(kw, :percent) && continue
            # JSON has no NaN or infinity; those uncertainties are checked below.
            u isa AbstractFloat && !isfinite(u) && (u = missing)
            add_num(x, name, texts; uncertainty=u isa BigInt ? Int(u) : u, kw...)
        end

        # A table with custom German texts to verify DOM-element `texts` lookup.
        custom_de = table_texts(:de; compact_thousand="{number} T€", interval="{estimate} [{lower}, {upper}]")
        tbl = render_table([(; a="x", v=76_200.0)]; texts=custom_de, id="custom-tbl", download=false)

        driver = h.script(Raw(string(
            "const INTERVALS = [", join(interval_cases, ","), "];\n",
            "const NUMBERS = [", join(number_cases, ","), "];\n",
            "const WANT_CUSTOM = ", JSON.json(format_interval(22_430, 21_510, 23_320; texts=custom_de)), ";\n",
            raw"""
            window.addEventListener('error', e => { document.body.dataset.error = String(e.error && e.error.stack || e.message); });
            window.addEventListener('load', function() {
                const wrong = [];
                for (const [est, lo, hi, opts, want] of INTERVALS) {
                    const got = htmxoFormatInterval(est, lo, hi, opts);
                    if (got !== want) wrong.push(['iv', String(est), String(lo), String(hi), opts, got, want]);
                }
                for (const [x, opts, want] of NUMBERS) {
                    const got = htmxoFormatNumber(x, opts);
                    if (got !== want) wrong.push(['num', String(x), opts, got, want]);
                }
                // Default locale follows <html lang> (`de` / `de-*` → German, else English).
                const checks = [];
                document.documentElement.lang = 'de';
                checks.push(htmxoFormatInterval(0.523, 0.361, 0.712) === '0,52 (0,36–0,71)');
                checks.push(htmxoFormatInterval(22300, 13100, 34200) === '22\u00a0Tsd. (13–34\u00a0Tsd.)');
                checks.push(htmxoFormatNumber(0.45, {percent: true}) === '45\u00a0%');
                checks.push(htmxoFormatInterval(0.523, 0.361, 0.712, {texts: 'en'}) === '0.52 (0.36–0.71)');
                document.documentElement.lang = 'de-AT';
                checks.push(htmxoFormatInterval(-5.2, -8.1, -2.3) === '−5,2 (−8,1 bis −2,3)');
                document.documentElement.lang = 'en-GB';
                checks.push(htmxoFormatInterval(22300, 13100, 34200) === '22k (13–34k)');
                document.documentElement.lang = '';
                checks.push(htmxoFormatInterval(0.523, 0.361, 0.712) === '0.52 (0.36–0.71)');
                document.documentElement.lang = 'fr';
                checks.push(htmxoFormatInterval(0.523, 0.361, 0.712) === '0.52 (0.36–0.71)');
                // DOM element lookup picks up the table's custom data-htmxo-texts.
                const cell = document.querySelector('#custom-tbl td');
                checks.push(htmxoFormatInterval(22430, 21510, 23320, {texts: cell}) === WANT_CUSTOM);
                // Partial overrides merge onto the base locale and never mutate shared presets.
                document.documentElement.lang = 'de';
                checks.push(htmxoFormatInterval(4200, 3100, 5600, {texts: {compact_from: 1000}}) === '4,2\u00a0Tsd. (3,1–5,6\u00a0Tsd.)');
                const copy = htmxoTableTexts('de', {minus: '-'});
                checks.push(htmxoFormatInterval(-5.2, -8.1, -2.3, {texts: copy}) === '-5,2 (-8,1 bis -2,3)');
                copy.decimal = '?';
                checks.push(htmxoFormatInterval(0.523, 0.361, 0.712, {texts: 'de'}) === '0,52 (0,36–0,71)');
                checks.push(htmxoFormatInterval(22.3, 13.1, 34.2, {texts: htmxoTableTexts('en', {interval: '{estimate} [{lower}, {upper}]'})}) === '22 [13, 34]');
                // Loud refusals for invalid bounds, types, options and locales.
                const throws = fn => { try { fn(); return false; } catch (e) { return true; } };
                checks.push(throws(() => htmxoFormatInterval(1, 3, 2)));
                checks.push(throws(() => htmxoFormatInterval(true, 1, 2)));
                checks.push(throws(() => htmxoFormatInterval('1', 1, 2)));
                checks.push(throws(() => htmxoFormatInterval(1, 0, 2, {log: true})));
                checks.push(throws(() => htmxoFormatInterval(1, 0.5, 2, {log: true, digits: 1})));
                checks.push(throws(() => htmxoFormatInterval(1, 0, 2, {digits: 1, sigdigits: 1})));
                checks.push(throws(() => htmxoFormatInterval(1, 0, 2, {width_digits: 0})));
                checks.push(throws(() => htmxoFormatInterval(1, 0, 2, {width_digits: 16})));
                checks.push(throws(() => htmxoFormatInterval(1, 0, 2, {max_sigdigits: 0})));
                checks.push(throws(() => htmxoFormatInterval(1, 0, 2, {max_sigdigits: 16})));
                checks.push(throws(() => htmxoFormatInterval(1, 0, 2, {digits: 11})));
                checks.push(throws(() => htmxoFormatInterval(1, 0, 2, {maxSigdigits: 4})));
                checks.push(throws(() => htmxoFormatNumber(0.45, {percent: true, compact: true})));
                checks.push(throws(() => htmxoFormatNumber(1, {digits: 1, sigdigits: 2})));
                checks.push(throws(() => htmxoFormatNumber(1, {bogus: 1})));
                // An uncertainty named without a value sets no digits; it is never read as left out.
                const est = u => htmxoFormatNumber(65.89553420425894, {uncertainty: u, texts: 'en'});
                checks.push([undefined, null, NaN, Infinity, 0, -0, 1e-14].every(u => est(u) === '65.9') && est(1.2) === '65.9' && est(12n) === '66');
                checks.push(htmxoFormatNumber(65.89553420425894, {texts: 'en'}) === '65.89553420425894');
                checks.push([-1, -Infinity, -1n, true, '1'].every(u => throws(() => est(u))));
                checks.push(throws(() => htmxoFormatNumber(1, {uncertainty: 0.1, digits: 1})));
                checks.push(throws(() => htmxoFormatNumber(1, {uncertainty: undefined, sigdigits: 2})));
                checks.push(throws(() => htmxoFormatNumber(0.4, {uncertainty: 0.1, percent: true, compact: true})));
                checks.push(throws(() => htmxoFormatNumber(true)));
                checks.push(throws(() => htmxoFormatNumber('1')));
                checks.push(throws(() => htmxoTableTexts('fr')));
                checks.push(throws(() => htmxoTableTexts('de', {compact_from: 999})));
                checks.push(throws(() => htmxoTableTexts('de', {interval: '{estimate} ({low}–{upper})'})));
                checks.push(throws(() => htmxoTableTexts('de', {compact_million: '{num} Mio.'})));
                document.body.dataset.checks = checks.map((ok, i) => ok ? '' : String(i)).filter(Boolean).join(',');
                const out = document.createElement('pre'); out.id = 'wrong';
                out.textContent = JSON.stringify(wrong.slice(0, 20)) + '|' + wrong.length + '|' + INTERVALS.length + '|' + NUMBERS.length;
                document.body.appendChild(out);
                document.body.dataset.done = '1';
            });
            """)))
        esm = h.script(Raw("""
            document.body.dataset.esm = htmxoFormatInterval(22430, 21510, 23320, {texts: 'en'}) + '|' +
                htmxoFormatNumber(76200, {compact: true, texts: 'de'});
        """); type="module")
        page = repr("text/html", htmx(tbl, driver, esm; tables=false, lang="de",
            htmx_version=nothing, hyperscript_version=nothing, katex_version=nothing, prism_version=nothing))
        dom = mktempdir() do directory
            fixture = joinpath(directory, "page.html")
            write(fixture, page)
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        e = match(r"data-error=\"([^\"]*)\"", dom)
        isnothing(e) || @info "the page threw" e[1]
        @test isnothing(e)
        m = match(r"<pre id=\"wrong\">(.*?)</pre>"s, dom)
        @test !isnothing(m)
        if !isnothing(m)
            parts = split(m[1], '|')
            @test parts[2] == "0"
            parts[2] == "0" || @info "browser and server differ" m[1]
        end
        c = match(r"data-checks=\"([^\"]*)\"", dom)
        @test !isnothing(c) && isempty(c[1])
        @test contains(dom, "data-esm=\"22.4k (21.5–23.3k)|76&nbsp;Tsd.\"") ||
              contains(dom, "data-esm=\"22.4k (21.5–23.3k)|76\u00a0Tsd.\"")
    end
end
