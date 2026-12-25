using Documenter, DocumenterVitepress, HTMXObjects

include("lint.jl")  # also defines `pages`
include("support.jl")
DocSupport.check_exports()
DocSupport.reference_summaries!()

makedocs(
    sitename = "HTMXObjects.jl",
    modules = [HTMXObjects],
    format = DocumenterVitepress.MarkdownVitepress(
        repo = "github.com/nsiccha/HTMXObjects.jl",
        devurl = "dev",
        devbranch = "devibe",
    ),
    pages = pages,
    checkdocs = :exports,
    warnonly = false,
)

write(joinpath(@__DIR__, "build", "index.html"), """
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta http-equiv="refresh" content="0; url=dev/"><title>HTMXObjects.jl</title>
</head><body><a href="dev/">HTMXObjects documentation</a></body></html>
""")

DocumenterVitepress.deploydocs(
    repo = "github.com/nsiccha/HTMXObjects.jl",
    devbranch = "devibe",
    push_preview = true,
)
