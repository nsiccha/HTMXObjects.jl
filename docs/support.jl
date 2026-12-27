module DocSupport

using HTMXObjects, Markdown, TOML, Documenter
include("reference_summaries.jl")

const GROUPS = TOML.parsefile(joinpath(@__DIR__, "reference_groups.toml"))
const EXPORTS = Dict(Symbol(group) => Symbol.(data["names"]) for (group, data) in GROUPS)

function check_exports()
    listed = reduce(vcat, values(EXPORTS))
    length(listed) == length(unique(listed)) || error("An export has two reference homes")
    actual = Set(filter(name -> isdefined(HTMXObjects, name), names(HTMXObjects)))
    documented = Set(listed)
    actual == documented || error("Reference coverage changed: missing=$(setdiff(actual, documented)); retired=$(setdiff(documented, actual))")
end

belongs(value, group) = any(EXPORTS[group]) do name
    isdefined(HTMXObjects, name) && getfield(HTMXObjects, name) === value
end

# The modules a group exports, whose own functions stand on its page too.
submodules(group) = filter(mod -> nameof(mod) in EXPORTS[group], reference_modules())

function export_index(group)
    rows = ["| Export | Definition |", "| --- | --- |"]
    docs = Base.Docs.meta(HTMXObjects)
    for name in EXPORTS[group]
        binding = Base.Docs.Binding(HTMXObjects, name)
        label = "`$name`"
        if haskey(docs, binding) && group !== :objects
            signature = first(docs[binding].order)
            object = Documenter.Object(binding, signature)
            anchor = replace(string(object), r"[\[\]\(\)*]" => "")
            label = "[`$name`](#$(HTTP.escapeuri(anchor)))"
            definition = "HTMXObjects"
        else
            definition = "`$(binding.mod)`"
        end
        push!(rows, "| $label | $definition |")
    end
    Markdown.parse(join(rows, '\n'))
end

function reference_summaries!()
    for (doc, summary) in reference_summaries(Main.Lint.BANNED)
        doc.object = summary
    end
end

function receipt()
    revision = readchomp(`git -C $(@__DIR__) rev-parse HEAD`)
    dirty = !isempty(readchomp(`git -C $(@__DIR__) status --porcelain --untracked-files=no`))
    Markdown.parse("""
    | Build input | Value |
    | --- | --- |
    | Source revision | `$revision` |
    | Tracked working-tree changes | `$dirty` |
    | Julia | `$VERSION` |
    | HTMXObjects | `$(Base.pkgversion(HTMXObjects))` |
    | DynamicObjects | `$(Base.pkgversion(DynamicObjects))` |
    """)
end

end
