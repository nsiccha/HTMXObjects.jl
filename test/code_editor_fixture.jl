# Generate the same Julia-rendered page for the real-input browser regression.
using HTMXObjects

function code_editor_fixture(dir)
    mkpath(dir)
    value = "α = \"😀\"\n# e\u0301 and <markup>\n\n"
    diagnostics = [(source_id="model", line=1, column=1, end_column=2, message="First scalar"),
                   (source_id="model", line=4, column=1, message="End of source")]
    content = h.main(; class="container")(
        h.h1("Source editors"),
        h.form(; id="source-form", hx_post="/echo", hx_target="#echo", hx_swap="innerHTML")(
            code_editor(value; name="body", label="Model source", source_id="model", diagnostics, rows=8, assets=false),
            code_editor("f(x) = x + 1\n"; name="helper", label="Helper function", source_id="helper", rows=5, assets=false),
            h.button("Submit"; type="submit"), h.button("Reset"; type="reset")),
        code_editor("parameters { real mu; }\nmodel { mu ~ normal(0, 1); }\n";
                    name="output", label="Generated Stan", source_id="output", language=:stan, readonly=true, rows=5, assets=false),
        h.div(; id="echo")(),
        h.div(; id="swap-slot")(code_editor("old\n"; name="card", label="Source card", source_id="card", rows=3, assets=false)),
        h.button("Replace source card"; id="swap", hx_get="/fragment", hx_target="#swap-slot", hx_swap="innerHTML"))
    page = htmx(content; assets="/vendor", runtime=:linked, extra_head=code_editor_assets(),
                pico_version=HTMXObjects._PICO_VERSION, tables=false, feedback=false, compose=false, overlay=false,
                hyperscript_version=nothing, sse_version=nothing, ws_version=nothing, preload_version=nothing)
    write(joinpath(dir, "index.html"), repr("text/html", page))
    write(joinpath(dir, "fragment.html"), repr("text/html", code_editor("new card\n"; name="card", label="Source card", source_id="card", rows=3)))
    write(joinpath(dir, "inline.html"), repr("text/html", htmx(code_editor(value; name="body", label="Offline source", source_id="offline");
          assets="/vendor", pico_version=HTMXObjects._PICO_VERSION, tables=false, feedback=false, compose=false, overlay=false,
          hyperscript_version=nothing, sse_version=nothing, ws_version=nothing, preload_version=nothing)))
    copy_vendorfiles(joinpath(dir, "vendor"); packages=(:htmx, :pico), pages=repr("text/html", page))
    println("CODE_EDITOR_FIXTURE=", dir)
end

if abspath(PROGRAM_FILE) == @__FILE__
    length(ARGS) == 1 || error("Pass the output fixture directory")
    code_editor_fixture(only(ARGS))
end
