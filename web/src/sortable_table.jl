@dynamicstruct struct SortableTableData
    df = DataFrame(
        name = ["Alice", "Bob", "Carol", "Dave", "Eve", "Frank"],
        score = [95, 87, 92, 78, 88, 100],
        time_ms = [12.4, 8.1, missing, 9.9, 11.2, 7.3],
        note = [nothing, "fast", "slow", nothing, "retry", "best"],
        payload = Any[42, "n/a", 3.14, missing, :ok, nothing],
        status = ["pass", "pass", "pass", "fail", "pass", "pass"],
    )
    extra_texts = Dict(
        "Alice" => "Lead analyst; reviewed cohort A pharmacokinetics.",
        "Bob" => "Calibration checks and residual diagnostics.",
        "Carol" => "Sensitivity sweep over prior scales.",
        "Dave" => "Timeout investigation on sparse solver.",
        "Eve" => "Retry backoff verification and log audit.",
        "Frank" => "Release candidate benchmark summary.",
    )
end

@htmx struct SortableTableRoutes
    (; sortable_table) = __appdata__
    (; df, extra_texts) = sortable_table

    @get index() = h.div(
        h.h1("Sortable Table Demo"),
        h.p("Click any column header to sort. Numeric columns sort numerically; string columns use locale compare. Includes ",
            h.code("missing"), ", ", h.code("nothing"),
            ", a single-type string column, and a mixed-type ", h.code("Any"), " column. ",
            "Type in the search box (for example ", h.code("cohort"), " or ", h.code("solver"),
            ") to load extra row text on demand via ", h.code("search_text_url"), "."),
        render_table(df; id="sortable-demo", searchable=true, search_key=:name,
            search_text_url=string(__self__/"search_texts")),
        sortable_table_js(),
    )

    @direct @post search_texts(; keys::Vector{String}=String[])::JSONResponse{Dict{String,String}} =
        Dict(k => get(extra_texts, k, "") for k in keys)
end
