using TestItemRunner

@testitem "changing one colgroup does not restyle unrelated rows and fields" tags=[:browser] begin
    using HTMXObjects, HTMXObjects.BrowserChecks
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        # A page's own :has() can trigger Chromium's invalidation sets for
        # *other* rules with :has() on an ancestor. Only the status should
        # change here, even with many candidates for each of those rules.
        rows = master_detail_table(["Item", "Option"], collect(1:128);
            key=string, master=i -> (h.td(string(i)), h.td(h.input(; type="radio"))),
            detail=i -> "More", detail_toggle=:label)
        other = h.div(h.figure(h.figcaption("Title"; class="caption"); class="captioned"),
                      h.div(; class="htmxo-input-section-fields"), h.span(; class="htmxo-record-summary"))
        page = h.html(h.head(htmxo_utility_styles(), sortable_table_styles(),
                             h.style(Raw("html { font-size: 16px; } p { font-size: 14px; max-width: 42em; }")),
                             h.style(Raw(HTMXObjects._runtime_text(:nsiccha))),
                             h.style(Raw("body:has(#probe colgroup) .status { opacity: .5; }"))),
            h.body(h.span("Status"; class="status"), h.table(h.tr(h.td("A")); id="probe"),
                   h.main(h.header(h.h1("Title"), h.p("Intro")), h.header(h.p("Text")),
                          rows, fill(other, 128))))
        counts = Int[]
        done = Ref(false)
        function collect_trace(method, params)
            if method == "Tracing.dataCollected"
                for e in params["value"]
                    e["name"] == "UpdateLayoutTree" && e["ph"] == "X" || continue
                    push!(counts, e["args"]["elementCount"])
                end
            elseif method == "Tracing.tracingComplete"
                done[] = true
            end
        end
        mktempdir() do dir
            path = joinpath(dir, "restyle.html")
            write(path, "<!doctype html>", repr("text/html", page))
            with_browser(; on_event=collect_trace) do b
                @test open_page(b, "file://$path")
                # The optional theme uses the original header selector on
                # older browsers. Exercise its optimized path where available.
                widths = evaluate(b, raw"""(() => {
                    const [intro, plain] = document.querySelectorAll('main header > p');
                    if (CSS.supports('font-size', 'revert-rule')) {
                        for (let i = 0; i < 128; i++) plain.after(plain.cloneNode(true));
                    }
                    return [intro, plain].map(p => getComputedStyle(p).maxWidth);
                })()""")
                @test widths == ["992px", "588px"]  # 62rem and the page's 42em
                evaluate(b, "document.body.offsetWidth")
                devtools(b, "Tracing.start"; categories="devtools.timeline")
                states = evaluate(b, raw"""(() => {
                    const group = document.createElement('colgroup');
                    group.append(document.createElement('col'));
                    const status = document.querySelector('.status');
                    const table = document.querySelector('#probe');
                    table.prepend(group);
                    void table.offsetWidth;
                    const inserted = getComputedStyle(status).opacity;
                    group.remove();
                    void table.offsetWidth;
                    return [inserted, getComputedStyle(status).opacity];
                })()""")
                devtools(b, "Tracing.end")
                # BrowserChecks dispatches events while waiting for a reply.
                @test timedwait(() -> (evaluate(b, "true"); done[]), 10) == :ok
                @test states == ["0.5", "1"]
                @test length(counts) >= 2
                @test 0 < sum(counts) < 100
            end
        end
    end
end
