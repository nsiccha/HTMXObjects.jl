# Large numbers in the unit of their size (decision 028wwxo, todo 0d6os6z):
# "76k", "22 Tsd. (13–34 Tsd.)", "2,24 Mio. (1,96–2,55 Mio.)".

@testitem "format_number(x; compact = true) writes a large number in its unit" tags=[:unit] begin
    using HTMXObjects
    de = table_texts(:de)
    f(x; kw...) = format_number(x; compact=true, kw...)
    # Two significant digits that never cut a whole unit, in the table's language.
    @test f(76_200) == "76k" && f(76_200; texts=de) == "76\u00a0Tsd."
    @test f(263_412) == "263k" && f(263_412; texts=de) == "263\u00a0Tsd."
    @test f(1_682_946) == "1.7M" && f(1_682_946; texts=de) == "1,7\u00a0Mio."
    @test f(2.3e9) == "2.3B" && f(2.3e9; texts=de) == "2,3\u00a0Mrd."
    @test f(1.24e12) == "1.2T" && f(1.24e12; texts=de) == "1,2\u00a0Bio."
    @test f(-76_200; texts=de) == "−76\u00a0Tsd." && f(-1_682_946.0) == "-1.7M"
    # The unit is picked again after rounding: 999,700 is 1.0M, not 1,000k.
    @test f(999_700) == "1.0M" && f(9_996) == "10k" && f(99_970) == "100k"
    # `digits` and `sigdigits` keep the digits they keep in full; the unit moves the point.
    # (`76,200` keeps its ones: `76.200k`, as the width rule keeps `3.20`.)
    @test f(76_200; digits=0) == "76.200k" && f(76_200; digits=1) == "76.2000k" && f(1_682_946; digits=0) == "1.682946M"
    @test f(1_682_946; sigdigits=3) == "1.68M" && f(22_430.0; digits=0, texts=de) == "22,430\u00a0Tsd."
    @test f(263_412; sigdigits=2) == "260k" && f(1_682_946; sigdigits=3, texts=de) == "1,68\u00a0Mio."
    # Below 10,000 and from 10¹⁵ up (a power of ten), as without compact.
    for x in (0, 7, -42, 0.5, 4_200, 9_870, 1234.5, -9_949.0, 2.2e16, NaN, Inf, -Inf), texts in (table_texts(), de)
        @test f(x; texts) == format_number(x; texts)
    end
    @test f(9_870; sigdigits=2) == format_number(9_870; sigdigits=2) && f(1234.5; digits=1) == "1,234.5"
    @test f(missing) == format_number(missing) && f(nothing) == format_number(nothing)
    # The threshold and the unit words are texts.
    @test f(4_200; texts=table_texts(; compact_from=1000)) == "4.2k"
    @test f(76_200; texts=table_texts(:de; compact_thousand="{number} T€")) == "76 T€"
    @test_throws ArgumentError table_texts(; compact_from=999)
    @test_throws ArgumentError table_texts(; compact_from=1e4)
    @test_throws ArgumentError table_texts(; compact_million="{num} Mio.")
    # refused: a share is not written in thousands (dev §1).
    @test_throws ArgumentError format_number(0.45; percent=true, compact=true)
    @test_throws ArgumentError format_number(76_200; digits=1, sigdigits=2, compact=true)
end

@testitem "number_cell and ColumnSpec keep the exact number beside the compact text" tags=[:unit] begin
    using HTMXObjects
    de = table_texts(:de)
    cell = repr("text/html", number_cell(1_682_946.25; compact=true, texts=de))
    @test HTMXObjects._html_text_content(cell) == "1,7\u00a0Mio."
    @test contains(cell, "data-htmxo-number=\"1.68294625e6\"") || contains(cell, "data-htmxo-number=\"1682946.25\"")
    rows = [(; zone="a", n=76_200), (; zone="b", n=1_682_946), (; zone="c", n=4_200)]
    table = repr("text/html", render_table(rows; texts=de, id="t", columns=["n" => ColumnSpec("Einwohner"; compact=true)]))
    text = HTMXObjects._html_text_content(table)
    @test contains(text, "76\u00a0Tsd.") && contains(text, "1,7\u00a0Mio.") && contains(text, "4.200")
    @test contains(table, "data-htmxo-number=\"1682946\"")
    # A column of intervals writes them in full with `compact = false`.
    iv = [(; q="a", e=IntervalEstimate(22_430, 21_510, 23_320))]
    full = HTMXObjects._html_text_content(repr("text/html",
        render_table(iv; texts=de, id="i", columns=["e" => ColumnSpec("Wert"; compact=false)])))
    short = HTMXObjects._html_text_content(repr("text/html", render_table(iv; texts=de, id="i")))
    @test contains(full, "22.400 (21.500–23.300)") && contains(short, "22,4\u00a0Tsd. (21,5–23,3\u00a0Tsd.)")
    # refused: a day is not written in thousands; a share neither (dev §1).
    @test_throws ArgumentError ColumnSpec("Tag"; date=:day, compact=true)
    @test_throws ArgumentError ColumnSpec("Anteil"; percent=true, compact=true)
end

@testitem "format_interval writes a large interval in one unit by default" tags=[:unit] begin
    using HTMXObjects
    de = table_texts(:de)
    f(args...; kw...) = format_interval(args...; kw...)
    # The rows of decision 028wwxo: the digits the width supports, one unit,
    # written on the estimate and on the interval.
    @test f(22_300, 13_100, 34_200) == "22k (13–34k)" && f(22_300, 13_100, 34_200; texts=de) == "22\u00a0Tsd. (13–34\u00a0Tsd.)"
    @test f(22_430, 21_510, 23_320) == "22.4k (21.5–23.3k)" && f(22_430, 21_510, 23_320; texts=de) == "22,4\u00a0Tsd. (21,5–23,3\u00a0Tsd.)"
    @test f(2_237_982, 1_961_148, 2_547_167) == "2.24M (1.96–2.55M)"
    @test f(2_237_982, 1_961_148, 2_547_167; texts=de) == "2,24\u00a0Mio. (1,96–2,55\u00a0Mio.)"
    @test f(9_870, 8_100, 11_900; texts=de) == "9,9\u00a0Tsd. (8,1–11,9\u00a0Tsd.)"
    @test f(4_200, 3_100, 5_600; texts=de) == "4.200 (3.100–5.600)"
    @test f(1_397_680, 1_366_534, 1_428_887; texts=de) == "1,398\u00a0Mio. (1,367–1,429\u00a0Mio.)"
    @test f(1_397_680, 1_397_600, 1_397_760; texts=de) == "1,39768\u00a0Mio. (1,39760–1,39776\u00a0Mio.)"
    # The unit of the largest number, so a small lower bound reads in it too.
    @test f(450_000, 8_000, 1_800_000) == "0.5M (0.0–1.8M)"
    # A negative interval takes the word; an open end puts the unit on the other bound.
    @test f(-22_300, -34_200, -13_100; texts=de) == "−22\u00a0Tsd. (−34 bis −13\u00a0Tsd.)"
    @test f(120_000.0, 80_000.0, Inf; texts=de) == "120\u00a0Tsd. (80\u00a0Tsd.–∞)"
    @test f(missing, 13_100, 34_200; texts=de) == "– (13–34\u00a0Tsd.)"
    # A zero takes no unit: a zero estimate none, and a zero upper end leaves the
    # unit to the lower one (snag websim-five-help-1b52d93b, decision 0clfcse).
    @test f(3, -20_000, 400) == "0 (-20k to 0)" && f(3, -20_000, 400; texts=de) == "0 (−20\u00a0Tsd. bis 0)"
    @test f(-15_000, -30_000, 200) == "-15k (-30k to 0)" && f(300, 0, 20_000) == "0 (0–20k)"
    @test f(0, -20_000, 20_000) == "0 (-20 to 20k)" && f(15_000, 0, 30_000) == "15k (0–30k)"
    # An estimate alone: as format_number(x; compact = true) without digits.
    @test f(76_200, missing, missing; texts=de) == "76\u00a0Tsd." && f(1_682_946.0, nothing, nothing) == "1.7M"
    # The other rounding rules keep their digits; only the decimal point moves.
    @test f(52_000, 31_000, 78_000; width_digits=1) == "50k (30–80k)"
    @test f(22_430, 21_510, 23_320; digits=0) == "22.430k (21.510–23.320k)"
    @test f(9_800, 7_400, 12_800; digits=0, texts=de) == "9,800\u00a0Tsd. (7,400–12,800\u00a0Tsd.)"
    @test f(22_430, 21_510, 23_320; sigdigits=3) == "22.4k (21.5–23.3k)"
    @test f(500_000, 20_000, 3_100_000; log=true) == "0.5M (0.02–3M)"
    # Full: `compact = false` on the call or on the value.
    @test f(22_430, 21_510, 23_320; compact=false) == "22,400 (21,500–23,300)"
    @test f(22_430, 21_510, 23_320; texts=de, compact=false) == "22.400 (21.500–23.300)"
    x = IntervalEstimate(22_430, 21_510, 23_320; compact=false)
    @test format_interval(x) == "22,400 (21,500–23,300)" && format_interval(x; compact=true) == "22.4k (21.5–23.3k)"
    @test repr(x) == "IntervalEstimate(22430, 21510, 23320; compact = false)"
    @test repr(IntervalEstimate(1, 0, 2)) == "IntervalEstimate(1, 0, 2)"
    # A cap on the digits holds in the unit too.
    @test f(missing, 123_456, Inf; max_sigdigits=4) == "– (123.5k–∞)" && f(99_995, nothing, nothing; max_sigdigits=4) == "100k"
    # Small numbers and powers of ten are as before.
    @test f(22.3, 13.1, 34.2) == "22 (13–34)" && f(2.2e16, 1.0e16, 3.0e16; texts=de) == "2,2·10¹⁶ (1,0·10¹⁶–3,0·10¹⁶)"
    # The cell keeps the exact numbers for sorting and the CSV.
    cell = repr("text/html", interval_cell(22_430, 21_510, 23_320; texts=de))
    @test HTMXObjects._html_text_content(cell) == "22,4\u00a0Tsd. (21,5–23,3\u00a0Tsd.)" && contains(cell, "22430")
    @test HTMXObjects._html_text_content(repr("text/html", interval_cell(22_430, 21_510, 23_320; texts=de, compact=false))) ==
        "22.400 (21.500–23.300)"
end

@testitem "a compact ColumnSummary writes its sums and ranges in one unit" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    de = table_texts(:de)
    s = ColumnSummary(:sum, r -> r.n; compact=true)
    text(x) = HTMXObjects._format_finite(x, de, s.rounding)
    key(x) = HTMXObjects._summary_key(x, s.rounding, de)
    @test text(29_210.0) == "29\u00a0Tsd." && key(29_210.0) == "29000"
    @test text(1_682_946.0) == "1,7\u00a0Mio." && key(1_682_946.0) == "1700000"
    # Below 10,000, whole as without compact.
    @test text(4_212.4) == "4.212" && key(4_212.4) == "4212"
    @test text(-29_210.0) == "−29\u00a0Tsd." && key(-29_210.0) == "-29000"
    # `sigdigits` and `digits` keep their digits; the unit moves the point.
    three = ColumnSummary(:sum, r -> r.n; compact=true, sigdigits=3)
    @test HTMXObjects._format_finite(29_210.0, de, three.rounding) == "29,2\u00a0Tsd." &&
        HTMXObjects._summary_key(29_210.0, three.rounding, de) == "29200"
    @test HTMXObjects._format_finite(4_212.44, de, three.rounding) == "4.210"
    one = ColumnSummary(:sum, r -> r.n; compact=true, digits=1)
    @test HTMXObjects._format_finite(29_210.04, de, one.rounding) == "29,2100\u00a0Tsd." &&
        HTMXObjects._summary_key(29_210.04, one.rounding, de) == "29210"
    @test HTMXObjects._format_finite(4_212.44, de, one.rounding) == "4.212,4"
    # A range in the unit of its larger end, written once.
    (texts, keys) = HTMXObjects._summary_range_texts(60_400.0, 103_200.0, s.rounding, de)
    @test HTMXObjects._range_text(de, texts...) == "60–103\u00a0Tsd." && keys == ("60000", "103000")
    (texts, keys) = HTMXObjects._summary_range_texts(4_000.0, 6_000.0, s.rounding, de)
    @test texts == ("4.000", "6.000") && keys == ("4000", "6000")
    (texts, keys) = HTMXObjects._summary_range_texts(-20_000.0, 0.0, s.rounding, de)
    @test HTMXObjects._range_text(de, texts...) == "−20\u00a0Tsd. bis 0" && keys == ("-20000", "0")
    # The browser's rounding fields.
    @test HTMXObjects._summary_rounding_fields(s.rounding) == (; compact=true, below=0)
    @test HTMXObjects._summary_rounding_fields(one.rounding) == (; compact=true, digits=1)
    @test HTMXObjects._summary_rounding_fields(three.rounding) == (; compact=true, sigdigits=3)
    # A grouped table writes the group's sum compactly and exports it in full.
    rows = [(; zone="Nord", n=18_400), (; zone="Nord", n=10_810), (; zone="Süd", n=3_100)]
    html = repr("text/html", master_detail_table(["Zone", "Einwohner"], rows;
        key=r -> string(r.zone, r.n), master=r -> (h.td(r.zone), number_cell(r.n; compact=true, texts=de)),
        detail=r -> h.p(r.zone), groupings=["zone" => r -> r.zone], group_by="zone",
        group_summary=["Einwohner" => s], texts=de, id="z"))
    @test contains(HTMXObjects._html_text_content(html), "29\u00a0Tsd.") && contains(html, "data-htmxo-number=\"29000\"")
end

@testitem "bound(x; compact = true) sends the browser its units" tags=[:unit, :semantic] begin
    using HTMXObjects, JSON
    de = table_texts(:de)
    # What the page's `htmxoNumberText` gets: the rounding and, compact, the unit texts.
    format(b) = JSON.parse(HTMXObjects._bound_format(b).data_htmxo_format)
    f = format(HTMXObjects._bound(("n",), 76_200; compact=true, texts=de))
    @test f["compact"] == true
    @test f["texts"]["compact_thousand"] == "{number}\u00a0Tsd." && f["texts"]["compact_from"] == 10_000
    @test !haskey(format(HTMXObjects._bound(("n",), 1.5; digits=1, texts=de))["texts"], "compact_thousand")
    @test_throws ArgumentError HTMXObjects._bound(("n",), 0.45; percent=true, compact=true)
    @test_throws ArgumentError HTMXObjects._bound(("t",), [(; a=1)]; columns=["a" => ColumnSpec("A")], compact=true)
end

@testitem "the browser writes every compact number as the server does browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, JSON, Random
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        de = table_texts(:de)
        js(x::Integer) = string(x)
        js(x::AbstractFloat) = HTMXObjects._js_number_text(Float64(x))
        rng = Xoshiro(28)
        xs = Any[76_200, 263_412, 1_682_946, 999_700, 9_996, 99_970, 9_870, 4_200, 0, -76_200, 2.3e9, 1.24e12,
                 999.96e12, 1.5e15, 22_430.0, 1234.5, -9_949.0, 0.5, 10_000, 9_999.5, 99_949.99]
        append!(xs, [(rand(rng) - 0.5) * 10.0^rand(rng, 2:15) for _ in 1:200])
        append!(xs, [rand(rng, -10^9:10^9) for _ in 1:50])
        formats = ((;), (; digits=0), (; digits=1), (; digits=3), (; sigdigits=2), (; sigdigits=4))
        # format_number → htmxoNumberText.
        numbers = String[]
        for x in xs, f in formats, texts in (table_texts(), de)
            t = Dict(string(n) => getfield(texts, n) for n in
                (:decimal, :thousands, :minus, :percent, HTMXObjects._COMPACT_TEXTS...))
            fjs = JSON.json(merge(Dict{String,Any}(string(k) => v for (k, v) in pairs(f)),
                                  Dict{String,Any}("texts" => t, "compact" => true)))
            push!(numbers, string("[", js(x), ",", fjs, ",", x isa Integer, ",",
                JSON.json(format_number(x; texts, compact=true, f...)), "]"))
        end
        # ColumnSummary → htmxoSummaryText (text and ⬇ CSV key) and range ends.
        summaries = String[]
        tjs = HTMXObjects._table_texts_json(de)
        for f in ((;), (; digits=1), (; sigdigits=2)), x in xs
            s = ColumnSummary(:sum, identity; compact=true, f...)
            v = Float64(x)
            push!(summaries, string("[", js(v), ",", JSON.json(HTMXObjects._summary_rounding_fields(s.rounding)), ",",
                JSON.json(HTMXObjects._format_finite(v, de, s.rounding)), ",", JSON.json(HTMXObjects._summary_key(v, s.rounding, de)), "]"))
        end
        # A group sum's range: the cell's text and ⬇ CSV number, as `_md_number_cell` writes them
        # (ends that read alike: the low end alone).
        ranges = String[]
        for f in ((;), (; digits=1)), (lo, hi) in ((60_400.0, 103_200.0), (4_000.0, 6_000.0), (9_000.0, 12_000.0),
                (-34_200.0, -13_100.0), (-4_000.0, 22_000.0), (1_200_000.0, 1_240_000.0), (29_210.0, 29_240.0),
                (999_000.0, 1_001_000.0), (999_400.0, 1_000_400.0), (7_000.0, 7_000.4),
                (-20_000.0, 0.0), (0.0, 20_000.0), (-20_000.0, 3.0))
            s = ColumnSummary(:sum, identity; compact=true, f...)
            ((lower, upper), (low, high)) = HTMXObjects._summary_range_texts(lo, hi, s.rounding, de)
            text, number = lower == upper ? (HTMXObjects._format_finite(lo, de, s.rounding), HTMXObjects._summary_key(lo, s.rounding, de)) :
                (HTMXObjects._range_text(de, lower, upper), string(low, "–", high))
            push!(ranges, string("[", js(lo), ",", js(hi), ",", JSON.json(HTMXObjects._summary_rounding_fields(s.rounding)), ",",
                JSON.json(text), ",", JSON.json(number), "]"))
        end
        driver = h.script(Raw(string("const NUMBERS = [", join(numbers, ","), "];\nconst SUMMARIES = [", join(summaries, ","),
            "];\nconst RANGES = [", join(ranges, ","), "];\nconst T = ", tjs, ";\n", raw"""
            window.addEventListener('error', e => { document.body.dataset.error = String(e.error && e.error.stack || e.message); });
            window.addEventListener('load', function() {
                const wrong = [];
                for (const [x, f, integer, want] of NUMBERS) {
                    const got = htmxoNumberText(x, f, integer);
                    if (got !== want) wrong.push(['number', x, f.digits, f.sigdigits, f.texts.decimal, got, want]);
                }
                for (const [x, s, text, key] of SUMMARIES) {
                    const got = htmxoSummaryText(x, s, T.decimal, T.thousands, false, T.minus, T);
                    const csv = htmxoSummaryText(x, s, '.', '', true, '-', T);
                    if (got !== text || csv !== key) wrong.push(['summary', x, s, got, csv, text, key]);
                }
                // The runtime's own cell writer, in a German table.
                const table = document.createElement('table');
                table.dataset.htmxoTexts = JSON.stringify(T);
                const cell = table.insertRow().insertCell(), target = document.createElement('span');
                cell.appendChild(target);
                document.body.appendChild(table);
                for (const [lo, hi, s, text, number] of RANGES) {
                    htmxoSummaryFill(cell, target, {lo, hi}, s, table);
                    if (target.textContent !== text || cell.dataset.htmxoNumber !== number)
                        wrong.push(['range', lo, hi, s, target.textContent, cell.dataset.htmxoNumber, text, number]);
                }
                const out = document.createElement('pre'); out.id = 'wrong';
                out.textContent = JSON.stringify(wrong.slice(0, 20)) + '|' + wrong.length;
                document.body.appendChild(out);
                document.body.dataset.done = '1';
            });
            """)))
        page = string("<!doctype html><html><head><meta charset=\"utf-8\">", repr("text/html", master_detail_js()),
            repr("text/html", sortable_table_js()), "</head><body>", repr("text/html", driver), "</body></html>")
        dom = mktempdir() do directory
            fixture = joinpath(directory, "page.html")
            write(fixture, page)
            profile = joinpath(directory, "profile")
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile file://$fixture`)
        end
        @test contains(dom, "data-done=\"1\"")
        m = match(r"<pre id=\"wrong\">(.*?)</pre>"s, dom)
        @test !isnothing(m) && endswith(m[1], "|0")
        isnothing(m) || endswith(m[1], "|0") || @info "browser and server differ" m[1]
        e = match(r"data-error=\"([^\"]*)\"", dom)
        isnothing(e) || @info "the page threw" e[1]
    end
end
