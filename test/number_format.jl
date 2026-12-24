@testitem "format_number writes a number in the table's language" tags=[:unit] begin
    using HTMXObjects
    de, en = table_texts(:de), table_texts()
    f(x; kw...) = format_number(x; texts=de, kw...)
    # Every digit Julia prints, in German; a float's trailing `.0` is no digit.
    @test f(0.15623) == "0,15623" && f(2.0) == "2" && f(-0.0) == "0" && f(0.0) == "0"
    @test f(1234567.25) == "1.234.567,25" && f(1234567.0) == "1.234.567" && f(123456.0) == "123.456"
    @test f(100000.0) == "100.000" && f(-1234.5) == "−1.234,5" && f(0.001) == "0,001"
    # A power of ten below 10⁻⁴ and from 10¹⁵ up, with superscript digits.
    @test f(3.81e-5) == "3,81·10⁻⁵" && f(-3.81e-5) == "−3,81·10⁻⁵" && f(1e-5) == "1·10⁻⁵"
    @test f(1e-4) == "0,0001" && f(9.99e-5) == "9,99·10⁻⁵"
    @test f(1e15) == "1·10¹⁵" && f(1.5e15) == "1,5·10¹⁵" && f(999999999999999.0) == "999.999.999.999.999"
    @test f(5e-324) == "5·10⁻³²⁴" && f(floatmax()) == "1,7976931348623157·10³⁰⁸"
    # English writes the same numbers with its own marks.
    @test format_number(0.15623) == "0.15623" && format_number(3.81e-5) == "3.81·10⁻⁵"
    @test format_number(1234567) == "1,234,567" && format_number(1234567.25; texts=en) == "1,234,567.25"
    # Integers keep every digit, grouped, and never switch to a power of ten.
    @test f(1234567) == "1.234.567" && f(-1234) == "−1.234" && f(42) == "42" && f(0) == "0"
    @test f(10^18) == "1.000.000.000.000.000.000" && f(typemin(Int)) == "−9.223.372.036.854.775.808"
    @test f(big(10)^20) == "100.000.000.000.000.000.000"
    # Significant digits round first, halves away from zero like fixed
    # decimals (`round(x; sigdigits=2)` gives 2800 and 0.12), carrying into a
    # new digit; then the rounded number is written as above.
    @test f(0.15623; sigdigits=3) == "0,156" && f(3.81234e-5; sigdigits=3) == "3,81·10⁻⁵"
    @test f(1234567; sigdigits=3) == "1.230.000" && f(1234567.25; sigdigits=2) == "1.200.000"
    @test f(9.9996e-5; sigdigits=3) == "0,0001"
    @test f(2850; sigdigits=2) == "2.900" && f(2850.0; sigdigits=2) == "2.900" && f(-2850.0; sigdigits=2) == "−2.900"
    @test f(0.125; sigdigits=2) == "0,13" && f(2.5; sigdigits=1) == "3" && f(29210.0; sigdigits=2) == "29.000"
    @test f(9.96; sigdigits=2) == "10" && f(99.96; sigdigits=3) == "100" && f(-0.0; sigdigits=2) == "0"
    @test f(1.5e15; sigdigits=1) == "2·10¹⁵" && f(999999999999999.0; sigdigits=15) == "999.999.999.999.999"
    @test f(5e-324; sigdigits=2) == "4,9·10⁻³²⁴" && f(floatmax(); sigdigits=3) == "1,8·10³⁰⁸"
    # An integer rounded to significant digits stays an integer: every digit.
    @test f(10^16 + 5 * 10^14; sigdigits=2) == "11.000.000.000.000.000" && f(10^16; sigdigits=2) == "10.000.000.000.000.000"
    # Fixed decimals are the group sums' own: halves away from zero.
    @test f(0.15623; digits=2) == "0,16" && f(3.81e-5; digits=2) == "0,00" && f(1234.0; digits=2) == "1.234,00"
    @test f(1234; digits=2) == "1.234,00" && f(1234; digits=0) == "1.234" && f(1e15; digits=0) == "1.000.000.000.000.000"
    @test [format_number(x; texts=en, digits=d) for (x, d) in ((1234567.891, 2), (0.125, 2), (-0.004, 2), (999.5, 0), (1e15, 0))] ==
        ["1,234,567.89", "0.13", "0.00", "1,000", "1,000,000,000,000,000"]
    @test format_number(-1234.5; texts=de, digits=1) == "−1.234,5"
    # A negative number takes the sign of `texts`: the minus sign U+2212 in
    # German, the hyphen-minus in English, whichever rule writes it; the
    # hyphen can be kept by keyword.
    @test de.minus == "\u2212" && en.minus == "-"
    @test f(-1234; digits=2) == "−1.234,00" && f(-0.004; digits=2) == "0,00" && f(-1234567; sigdigits=2) == "−1.200.000"
    @test format_number(-1234.5; texts=en) == "-1,234.5" && format_number(-3.81e-5; texts=en) == "-3.81·10⁻⁵"
    @test format_number(-1234.5; texts=table_texts(:de; minus="-")) == "-1.234,5"
    @test format_number(1234.5; texts=table_texts(:de; thousands=" "), digits=1) == "1 234,5"
    # No value, infinities and NaN; other reals as their float.
    @test f(missing) == "–" && f(nothing) == "–" && f(missing; digits=2) == "–"
    @test f(Inf) == "∞" && f(-Inf) == "−∞" && f(NaN) == "NaN" && f(Inf; digits=2) == "∞"
    @test f(1 // 4) == "0,25" && f(Float32(0.1)) == "0,1" && f(Float16(0.5)) == "0,5" && f(π; sigdigits=3) == "3,14"
    # Refused: digits outside the group sums' range, sigdigits outside 1 to
    # 15 (the digits the browser's group sums round exactly), both at once,
    # a Bool and a value that is not a number.
    @test_throws ArgumentError f(1.0; digits=11)
    @test_throws ArgumentError f(1.0; digits=-1)
    @test_throws ArgumentError f(1.0; sigdigits=0)
    @test_throws ArgumentError f(1.0; sigdigits=16)
    @test_throws ArgumentError f(1.0; digits=2, sigdigits=3)
    @test_throws ArgumentError f(true)
    @test_throws ArgumentError f("1.5")
end

@testitem "format_number rounds an estimate at the digits its uncertainty supports" tags=[:unit] begin
    using HTMXObjects
    de = table_texts(:de)
    f(x, u; kw...) = format_number(x; uncertainty=u, kw...)
    # The second significant digit of the uncertainty, every decimal of that
    # place kept (snag format-number-ca-3e563b74, decision `0ucanog`).
    @test f(65.89553420425894, 1.2050013976236442) == "65.9" && f(65.89553420425894, 1.2050013976236442; texts=de) == "65,9"
    @test f(-8773.06227224518, 70.22618776810617) == "-8,773" && f(-8773.06227224518, 70.22618776810617; texts=de) == "−8.773"
    @test f(65.89553420425894, 5.2) == "65.9" && f(3.2, 0.14) == "3.20" && f(3.12345e-5, 2.1e-6) == "3.12·10⁻⁵"
    # Above the units too, for an integer as for a float, halves away from zero.
    @test f(-58_773, 1_235) == f(-58_773.0, 1_235.0) == "-58,800" && f(250, 1_000) == "300" && f(5, 0.12) == "5.00"
    @test f(0.004, 123) == "0" && f(0.0, 0.5) == "0.00"
    # The uncertainty's own column.
    @test [f(u, u) for u in (1.2050013976236442, 70.22618776810617, 1235, 0.5)] == ["1.2", "70", "1,200", "0.50"]
    # The place `format_interval` takes from a width of the same size.
    for (x, u) in ((22.3, 21.1), (3.2, 0.53), (0.523, 0.351), (22_430, 1_810), (-5.2, 5.8))
        @test startswith(format_interval(x, x - u / 2, x + u / 2; compact=false), f(x, u) * " (")
    end
    # With a percent, both are shares; compact moves the decimal point only.
    @test f(0.4517, 0.0123; percent=true) == "45.2%" && f(0.4517, 0.0123; percent=true, texts=de) == "45,2\u00a0%"
    @test f(1_682_946.0, 23_000; compact=true) == "1.683M" && f(4_200.4, 23; compact=true) == "4,200"
    # No usable uncertainty: three significant digits, whole units never cut,
    # integers in full. The last is the standard deviation of a constant.
    for u in (missing, nothing, NaN, 0, 0.0, -0.0, Inf, 1e-14)
        @test f(65.89553420425894, u) == "65.9" && f(4490.304489850998, u) == "4,490" && f(0.0912345678, u) == "0.0912"
    end
    @test f(617.8968493209208, missing) == "618" && f(12.5, missing) == "12.5" && f(2.0, missing) == "2" && f(0.0, missing) == "0"
    @test f(1_234_567, missing) == "1,234,567" && f(1234567.8, missing; texts=de) == "1.234.568"
    # A rounded number keeps its zeros, so it never reads as an exact one
    # (snag format-number-un-35433759); one that three digits state exactly
    # stays short, rounding error in its last digits aside.
    for (y, text) in ((1.0004123, "1.00"), (-1.0004123, "-1.00"), (12.04, "12.0"), (0.2004, "0.200"), (0.99996, "1.00"),
                      (9.996, "10.0"), (999.96, "1,000"), (1.0004e-5, "1.00·10⁻⁵"), (2.0004e16, "2.00·10¹⁶"),
                      (1.0, "1"), (0.075, "0.075"), (0.2, "0.2"), (0.1 + 0.2, "0.3"), (1e-5, "1·10⁻⁵"))
        @test f(y, missing) == text
    end
    @test f(1.0004123, missing; texts=de) == "1,00" && f(0.45001, missing; percent=true) == "45.0%" && f(0.45, missing; percent=true) == "45%"
    @test f(9.9996e-5, missing) == "0.000100" && f(2.23456e16, missing) == "2.23·10¹⁶" && f(big"1.23456e400", missing) == "1.23·10⁴⁰⁰"
    @test f(0.4517123, missing; percent=true) == "45.2%" && f(22_430.123, missing; compact=true) == "22k" && f(65.89553, NaN; compact=true) == "65.9"
    # No value and no finite number are written as without an uncertainty.
    @test f(missing, 1.2) == f(nothing, missing) == "–" && f(Inf, 1.2) == "∞" && f(NaN, 1.2) == "NaN"
    # Without the keyword every digit stays.
    @test format_number(65.89553420425894) == "65.89553420425894"
    # Refused: a negative uncertainty, one that is no number, and two rules
    # for one number's digits, whether or not the uncertainty sets any.
    for u in (-1, -Inf, true, "1")
        @test_throws ArgumentError f(1.0, u)
    end
    for kw in ((; digits=1), (; sigdigits=2)), u in (0.1, missing)
        @test_throws ArgumentError f(1.0, u; kw...)
    end
    @test_throws ArgumentError f(0.4, 0.1; percent=true, compact=true)
    # The cell keeps the exact value for sorting and the CSV.
    cell = repr("text/html", number_cell(65.89553420425894; uncertainty=1.2050013976236442, texts=de, class="num"))
    @test HTMXObjects._html_text_content(cell) == "65,9" && contains(cell, "data-sort-value=\"65.89553420425894\"")
    @test contains(cell, "data-htmxo-number=\"65.89553420425894\"") && contains(cell, "class=\"num\"") && !contains(cell, "uncertainty")
end

@testitem "number_cell keeps the exact value for sorting and the CSV" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    html(x) = repr("text/html", x)
    de = table_texts(:de)
    attr(cell, name) = let m = match(Regex("$name=\"([^\"]*)\""), cell); isnothing(m) ? nothing : m[1] end
    text(cell) = match(r">([^<]*)</td>", cell)[1]
    c = html(number_cell(0.15623; texts=de, sigdigits=3))
    @test startswith(c, "<td ") && text(c) == "0,156"
    @test attr(c, "data-sort-value") == "0.15623" && attr(c, "data-htmxo-number") == "0.15623"
    tiny = html(number_cell(3.81e-5; texts=de))
    @test text(tiny) == "3,81·10⁻⁵" && attr(tiny, "data-sort-value") == "3.81e-5" && attr(tiny, "data-htmxo-number") == "3.81e-5"
    large = html(number_cell(1234567.25; texts=de, digits=1))
    @test text(large) == "1.234.567,3" && attr(large, "data-sort-value") == "1.23456725e6"
    @test attr(html(number_cell(1234567)), "data-sort-value") == "1234567" && text(html(number_cell(1234567))) == "1,234,567"
    # `parseFloat` does not know `Inf`.
    @test attr(html(number_cell(-Inf)), "data-sort-value") == "-Infinity" && text(html(number_cell(-Inf))) == "-∞"
    # A German negative shows the minus sign; its sort key and CSV keep `-`.
    neg = html(number_cell(-0.15623; texts=de, sigdigits=3))
    @test text(neg) == "−0,156" && attr(neg, "data-sort-value") == "-0.15623" && attr(neg, "data-htmxo-number") == "-0.15623"
    # No value: a dash, no sort key, an empty CSV field.
    gap = html(number_cell(missing; texts=de))
    @test text(gap) == "–" && isnothing(attr(gap, "data-sort-value")) && attr(gap, "data-htmxo-number") == ""
    # Further attributes reach the cell, and a given sort key wins.
    styled = html(number_cell(0.5; class="num", data_sort_value="b"))
    @test attr(styled, "class") == "num" && attr(styled, "data-sort-value") == "b" && attr(styled, "data-htmxo-number") == "0.5"
    @test_throws ArgumentError number_cell(1.0; digits=2, sigdigits=2)
end

@testitem "number_cell shows custom children with the formatted cell's numeric attributes" tags=[:unit] begin
    using HTMXObjects
    html(x) = repr("text/html", x)
    content = (h.strong("12,3"), " %")
    @test html(number_cell(0.123, content; class="share")) ==
        html(h.td(content...; data_sort_value="0.123", data_htmxo_number="0.123", class="share"))
    @test html(number_cell(0.3f0, "<30%")) ==
        """<td data-sort-value="0.3" data-htmxo-number="0.3">&lt;30%</td>"""
    @test html(number_cell(Int(true), h.em("Yes"); data_sort_value="first")) ==
        """<td data-sort-value="first" data-htmxo-number="1"><em>Yes</em></td>"""
    for x in (missing, nothing)
        @test html(number_cell(x, "Unknown")) == """<td data-htmxo-number="">Unknown</td>"""
    end
    for (x, key) in ((9007199254740993, "9007199254740993"), (1//3, "0.3333333333333333"),
                     (Inf, "Infinity"), (-Inf, "-Infinity"), (NaN, "NaN"))
        @test html(number_cell(x, "Label")) ==
            html(h.td("Label"; data_sort_value=key, data_htmxo_number=key))
    end
    @test_throws ArgumentError number_cell(true, "Yes")
end

@testitem "render_table writes floats in the table's language" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    html(x) = repr("text/html", x)
    table = (name=["a", "b"], share=[0.15623, 3.81e-5], year=[2024, 10115], ok=[true, false])
    de = html(render_table(table; texts=table_texts(:de)))
    @test contains(de, ">0,15623</td>") && contains(de, ">3,81·10⁻⁵</td>") && contains(de, "data-sort-value=\"3.81e-5\"")
    @test contains(de, "data-htmxo-number=\"0.15623\"")
    # Integers, Bools and text stay as written: a year is not 2.024.
    @test contains(de, "<td>2024</td>") && contains(de, "<td>10115</td>") && contains(de, "<td>true</td>") && contains(de, "<th scope=\"row\">a</th>")
    # English keeps its digits; a custom cell renderer still writes the content.
    en = html(render_table((x=[1234.5, 2.0],)))
    @test contains(en, ">1,234.5</td>") && contains(en, ">2</td>") && contains(en, "data-sort-value=\"1234.5\"")
    custom = html(render_table(table; texts=table_texts(:de), cell=(v, c, i) -> string(v)))
    @test contains(custom, "<td>0.15623</td>") && !contains(custom, "data-sort-value")
    # Markdown carries the shown text.
    md = to_markdown_string(render_table(table; texts=table_texts(:de)))
    @test contains(md, "0,15623") && contains(md, "3,81·10⁻⁵")
    # A SemanticTable's peers: HTML and Markdown show the number as the table
    # writes it; the tab-separated plain text keeps the value, as the CSV does.
    st = SemanticTable((name=["a"], x=[1234.5], tiny=[3.81e-5], n=[2024]))
    @test contains(repr("text/html", st), ">1,234.5</td>") && contains(repr("text/html", st), ">3.81·10⁻⁵</td>")
    @test contains(repr("text/markdown", st), "| a | 1,234.5 | 3.81·10⁻⁵ | 2024 |")
    @test contains(repr("text/plain", st), "a\t1234.5\t3.81e-5\t2024")
end

@testitem "format_number and number_cell write a share as a percent" tags=[:unit] begin
    using HTMXObjects
    de = table_texts(:de)
    p(x; kw...) = format_number(x; percent=true, kw...)
    @test p(0.45) == "45%" && p(0.45; texts=de) == "45\u00a0%" && p(0.4517; digits=1) == "45.2%"
    @test p(0.4517; texts=de, digits=1) == "45,2\u00a0%" && p(0.4517; sigdigits=2) == "45%"
    # The decimal point moves by two places: 0.145 is 14.5, which rounds up,
    # and 0.07 is 7, where `0.07 * 100` is 7.000000000000001.
    @test p(0.145; digits=0) == "15%" && p(0.07) == "7%" && p(0.0012) == "0.12%" && p(1.5) == "150%"
    @test p(-0.07; texts=de) == "−7\u00a0%" && p(1) == "100%" && p(0.0) == "0%" && p(0.45; digits=0) == "45%"
    # No value, and a value that is not a finite number, take no sign.
    @test p(nothing) == "–" && p(missing) == "–" && p(Inf) == "∞" && p(-Inf; texts=de) == "−∞" && p(NaN) == "NaN"
    # A language's own percent text, overridable like any table text.
    @test p(0.45; texts=table_texts(; percent="{number} pct")) == "45 pct"
    @test_throws ArgumentError table_texts(; percent="{amount}%")
    # The cell shows the percent and keeps the share for sorting and the CSV.
    c = repr("text/html", number_cell(0.4517; percent=true, digits=1))
    @test contains(c, ">45.2%</td>") && contains(c, "data-sort-value=\"0.4517\"") && contains(c, "data-htmxo-number=\"0.4517\"")
end

@testitem "a ColumnSpec says how render_table writes its column's numbers" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    html(x) = repr("text/html", x)
    rows = (water=[0.0, 20.0, 41.5], share=[1.0, 0.6712, 0.12], n=[3, 1234, 5], name=["a", "b", "c"])
    t = html(render_table(rows; columns=[:water => ColumnSpec("Water (mm)"; digits=0),
        :share => ColumnSpec("Share"; digits=3), :n => ColumnSpec("Count"; percent=true)]))
    @test contains(t, ">42</td>") && contains(t, "data-htmxo-number=\"41.5\"")
    @test contains(t, ">0.671</td>") && contains(t, ">0.120</td>") && contains(t, ">1.000</td>")
    # An integer is a number cell in such a column, where it is otherwise text.
    @test contains(t, ">123,400%</td>") && contains(t, "data-htmxo-number=\"1234\"")
    @test contains(t, "<td>a</td>")
    plain = html(render_table(rows))
    @test contains(plain, "<td>1234</td>") && contains(plain, ">41.5</td>") && contains(plain, ">0.6712</td>")
    # The German table's words reach the percent; a header keeps its label and help.
    de = html(render_table((s=[0.45],); columns=[:s => ColumnSpec("Anteil"; help="Durchgang", percent=true)],
                          texts=table_texts(:de)))
    @test contains(de, ">45\u00a0%</td>") && contains(de, "Anteil") && contains(de, "Durchgang")
    @test_throws ArgumentError ColumnSpec("x"; digits=1, sigdigits=2)
    @test_throws ArgumentError ColumnSpec("x"; digits=11)
    # The tables whose cells are built already refuse them rather than ignore them.
    e = try; sortable_table([ColumnSpec("x"; digits=1)], [h.tr(h.td("1"))]); nothing; catch err; err; end
    @test e isa ArgumentError && contains(e.msg, "number_cell(x; digits, sigdigits, percent)")
    # A row's hover-link key may be a column, its number as the browser writes it,
    # as AlgebraOfVega keys a plot's marks by the same column.
    linked = html(render_table(rows; link="g", link_key=:water))
    @test contains(linked, "data-htmxo-link-key=\"0\"") && contains(linked, "data-htmxo-link-key=\"20\"") &&
          contains(linked, "data-htmxo-link-key=\"41.5\"")
    @test contains(html(render_table(rows; link="g", link_key=:name)), "data-htmxo-link-key=\"b\"")
    e2 = try; render_table(rows; link="g", link_key=:nope); nothing; catch err; err; end
    @test e2 isa ArgumentError && contains(e2.msg, "names no column")
    @test [HTMXObjects._js_number_text(x) for x in (20.0, -0.0, 0.1 + 0.2, 1e21, 1.5e-7, 1e-6, 123456789012345680000.0, Inf, NaN)] ==
          ["20", "0", "0.30000000000000004", "1e+21", "1.5e-7", "0.000001", "123456789012345680000", "Infinity", "NaN"]
end

@testitem "render_table writes no value as an empty number cell" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    html(x) = repr("text/html", x)
    cells(s) = [m.match for m in eachmatch(r"<td[^>]*>[^<]*</td>", s)]
    attr(cell, name) = let m = match(Regex("$name=\"([^\"]*)\""), cell); isnothing(m) ? nothing : m[1] end
    text(cell) = match(r">([^<]*)</td>", cell)[1]
    # The snag's forecast table: an interval column with no forecast in some
    # rows. Its empty cells show `–` with no sort value and an empty CSV
    # field, and the column keeps its five interval sort keys.
    rows = [(; a="x", e=IntervalEstimate(1.0, 0.5, 1.5)), (; a="y", e=nothing), (; a="z", e=missing)]
    r = html(render_table(rows))
    @test !contains(r, ">nothing<") && !contains(r, ">missing<")
    empties = filter(c -> text(c) == "–", cells(r))
    @test length(empties) == 2 && all(c -> attr(c, "data-htmxo-number") == "" && isnothing(attr(c, "data-sort-value")) &&
        isnothing(attr(c, "data-htmxo-align")), empties)
    @test contains(r, "data-htmxo-sort-keys=\"[&quot;Estimate&quot;") && contains(r, "data-htmxo-interval-csv=")
    @test contains(to_markdown_string(render_table(rows)), "| y | – |")
    # A float column's empty cells sit at the right with its numbers; a column
    # of text or integers puts the dash where its text sits: the left, or its
    # `ColumnSpec(align)`.
    t = (f=[1.5, missing, nothing], s=["a", missing, nothing], i=[3, missing, nothing], c=["a", missing, "b"])
    m = html(render_table(t; columns=["c" => ColumnSpec("c"; align=:center)]))
    row2 = cells(match(r"<tr><td[^>]*>–</td>.*?</tr>"s, m).match)
    @test all(c -> text(c) == "–" && attr(c, "data-htmxo-number") == "", row2)
    @test [attr(c, "data-htmxo-align") for c in row2] == [nothing, "left", "left", "center"]
    @test count(">–</td>", m) == 7 && !contains(m, ">missing<") && !contains(m, ">nothing<")
    # The float column is still a column of number cells: its header is at the right.
    @test occursin(r"<th onclick=\"sortTable\(0, this\)\"[^>]*data-htmxo-align=\"right\"", m)
    @test !occursin(r"<th onclick=\"sortTable\([12], this\)\"[^>]*data-htmxo-align=", m)
    # A custom cell renderer gets no value as it is.
    custom = html(render_table(t; cell=(v, c, i) -> v === missing ? "n/a" : string(v)))
    @test contains(custom, "<td>n/a</td>") && contains(custom, "<td>nothing</td>") && !contains(custom, "–")
    # default_sort orders the empty rows as the browser does: last both ways,
    # in a column of one order as in one of several.
    order(s) = [m[1] for m in eachmatch(r"<tr><th scope=\"row\">(\w)</th>", s)]
    sorted(dir) = html(render_table((n=["a", "b", "c", "d"], x=[2.0, missing, 1.0, nothing]); default_sort=(col="x", dir=dir)))
    @test order(sorted(:asc)) == ["c", "a", "b", "d"] && order(sorted(:desc)) == ["a", "c", "b", "d"]
    # A sort value of the cell's own still places it.
    placed = html(sortable_table(["n", "x"], [h.tr(h.th(n; scope="row"), c) for (n, c) in
        (("a", number_cell(2.0)), ("b", number_cell(missing; data_sort_value="0")), ("c", number_cell(missing)))]; default_sort=2))
    @test order(placed) == ["b", "a", "c"]
    iv = (n=["a", "b", "c"], e=[IntervalEstimate(2.0, 1.0, 3.0), missing, IntervalEstimate(1.0, 0.5, 4.0)])
    ivsorted(key, dir) = html(render_table(iv; default_sort=(col="e", key=key, dir=dir)))
    @test order(ivsorted("Upper bound", :desc)) == ["c", "a", "b"] && order(ivsorted("Estimate", :asc)) == ["c", "a", "b"]
    # A SemanticTable's peers agree: Markdown shows the dash, the
    # tab-separated text writes an empty field (three for an interval column).
    st = SemanticTable((name=["a", "b"], x=[1.5, missing], e=[IntervalEstimate(1.0, 0.5, 1.5), nothing], s=["t", nothing]))
    @test count(">–</td>", html(st)) == 3
    @test contains(repr("text/markdown", st), "| b | – | – | – |")
    @test repr("text/plain", st) == "name\tx\te\te / Lower bound\te / Upper bound\ts\na\t1.5\t1.0\t0.5\t1.5\tt\nb\t\t\t\t\t\n"
end

@testitem "a bare float among master cells is a number cell" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    html(x) = repr("text/html", x)
    de = table_texts(:de)
    items = [(id="a", name="Alpha", x=0.15623), (id="b", name="Beta", x=1234567.25)]
    flat = html(master_detail_table(["Name", "x"], items; key=it -> it.id,
        master=it -> (h.td(it.name), it.x), detail=it -> h.p("d"), texts=de))
    @test contains(flat, ">0,15623</td>") && contains(flat, ">1.234.567,25</td>") && contains(flat, "data-sort-value=\"1.23456725e6\"")
    # The row form, and a float in the first cell, which holds the row's controls.
    row = html(master_detail_table(["x", "Name"], items; key=it -> it.id,
        master=it -> h.tr(it.x, h.td(it.name); data_kind="k"), detail=it -> h.p("d"), texts=de))
    @test contains(row, "data-kind=\"k\"") && contains(row, "data-htmxo-number=\"0.15623\"") &&
        contains(row, "<span data-htmxo-row-label=\"\" id=\"rowlabel-a\">0,15623</span>")
    pair = html(h.tbody(master_detail_pair("a", Any[h.td("Alpha"), 0.15623], h.p("d"), 2; texts=de)...))
    @test contains(pair, ">0,15623</td>")
    # A bare `missing` is an empty number cell, in either form; a bare
    # `nothing` is no cell, as HTMX drops a `nothing` child.
    gaps = [(id="a", name="Alpha", x=0.5), (id="b", name="Beta", x=missing)]
    for master in (it -> (h.td(it.name), it.x), it -> h.tr(h.td(it.name), it.x))
        g = html(master_detail_table(["Name", "x"], gaps; key=it -> it.id, master, detail=it -> h.p("d"), texts=de))
        @test contains(g, "<td data-htmxo-number=\"\">–</td>") && !occursin(r">missing<|</td>missing", g)
    end
    none = html(master_detail_table(["Name", "x"], gaps; key=it -> it.id,
        master=it -> (h.td(it.name), it.id == "b" ? nothing : h.td("x")), detail=it -> h.p("d")))
    @test count("<td", match(r"<tr[^>]*id=\"row-b\".*?</tr>"s, none).match) == 1
    # The text a lazy group's search reaches is the text its rows show.
    tx = [(; id="p$i", party=isodd(i) ? "Acme" : "Bakery", amount=-1000.5 * i) for i in 1:4]
    lazy = html(master_detail_table(["Party", "Amount"], tx; key=t -> t.id,
        master=t -> (h.td(t.party), t.amount), detail=t -> h.p("d"), texts=de,
        groupings=["party" => t -> t.party], group_by=["party"], group_rows_url=(k, ms) -> "/rows?key=$k"))
    @test contains(lazy, "[&quot;p1&quot;,&quot;Acme −1.000,5&quot;]")
end

@testitem "German number cells sort by value and export their number browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        de = table_texts(:de)
        xs = [0.156, 3.81e-5, 1234567.25, missing, 12.0]
        names = ["a", "b", "c", "d", "e"]
        rows = [h.tr(h.td(n), number_cell(x; texts=de)) for (n, x) in zip(names, xs)]
        # The displayed 12,3 % sorts before 0,156 because its value is 0.123.
        push!(rows, h.tr(h.td("f"), number_cell(0.123, (h.strong("12,3"), " %"))))
        cells = sortable_table(["Name", "x"], rows; id="cells", download=false, texts=de)
        # Control: the same German text without the cell's sort key.
        texts_only = sortable_table(["Name", "x"], [h.tr(h.td(n), h.td(format_number(x; texts=de))) for (n, x) in zip(names, xs)];
            id="texts", download=false, texts=de)
        driver = h.script(Raw(raw"""
            window.addEventListener('load', async function() {
                const order = id => {
                    const body = document.getElementById(id);
                    body.closest('table').querySelectorAll('thead th')[1].click();
                    return Array.from(body.rows).map(r => r.cells[0].textContent).filter(n => n !== 'd').join(',');
                };
                document.body.dataset.cells = order('cells');
                document.body.dataset.texts = order('texts');
                const createURL = URL.createObjectURL, anchorClick = HTMLAnchorElement.prototype.click;
                let blob = null;
                URL.createObjectURL = b => { blob = b; return 'blob:test'; };
                HTMLAnchorElement.prototype.click = function() {};
                try { downloadTableCsv(document.getElementById('cells'), 'cells.csv'); } finally {
                    URL.createObjectURL = createURL; HTMLAnchorElement.prototype.click = anchorClick;
                }
                document.body.dataset.csv = blob ? await blob.text() : '';
                document.body.dataset.done = '1';
            });
            """))
        page = string("<!doctype html><html><head><meta charset=\"utf-8\">", repr("text/html", sortable_table_js()),
            repr("text/html", download_table_js()), "</head><body>", repr("text/html", cells),
            repr("text/html", texts_only), repr("text/html", driver), "</body></html>")
        dom = mktempdir() do directory
            fixture = joinpath(directory, "page.html")
            write(fixture, page)
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        attr(name) = let m = match(Regex("data-$name=\"([^\"]*)\""), dom); isnothing(m) ? nothing : m[1] end
        # By value: 3,81·10⁻⁵ < 12,3 % < 0,156 < 12 < 1.234.567,25. The text alone sorts
        # 0,156 as 0, 1.234.567,25 as 1.234 and 3,81·10⁻⁵ as 3.
        @test attr("cells") == "b,f,a,e,c"
        @test attr("texts") == "a,c,b,e"
        unescape(s) = replace(s, "&quot;" => "\"", "&#10;" => "\n", "&amp;" => "&", "&lt;" => "<", "&gt;" => ">")
        # The CSV holds the numbers, in the sorted order, and an empty field for no value.
        lines = split(unescape(something(attr("csv"), "")), '\n')
        @test count(==("d,"), lines) == 1
        @test filter(!=("d,"), lines) ==
            ["Name,x", "b,3.81e-5", "f,0.123", "a,0.156", "e,12.0", "c,1.23456725e6"]
    end
end
