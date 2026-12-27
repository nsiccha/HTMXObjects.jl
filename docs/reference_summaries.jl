# The reference pages show the opening contract and, when present, its signature.
# The full docstring remains available in Julia help. A summary may not match the
# regex `banned`; the documentation build passes the shared lint's (`support.jl`).

reference_blocks(md::Markdown.MD) = reduce(vcat,
    [block isa Markdown.MD ? reference_blocks(block) : Any[block] for block in md.content]; init=Any[])

function reference_summary(binding, original::Markdown.MD, banned::Regex)
    content = reference_blocks(original)
    paragraph = findfirst(block -> block isa Markdown.Paragraph, content)
    isnothing(paragraph) && error("No reference summary for $binding")
    summary = content[paragraph]
    prose = sprint(show, MIME"text/plain"(), Markdown.MD(Any[summary]))
    occursin(banned, prose) && error("Banned prose in reference summary for $binding")
    endswith(strip(prose), ":") && error("Unfinished reference summary for $binding")

    blocks = Any[]
    if first(content) isa Markdown.Code
        push!(blocks, Markdown.Paragraph(Any[Markdown.Code("", first(content).code)]))
    end
    push!(blocks, summary)
    Markdown.MD(blocks, copy(original.meta))
end

# HTMXObjects and the modules it exports, such as `BrowserChecks`.
reference_modules() = Module[HTMXObjects; [value for value in
    (getfield(HTMXObjects, name) for name in names(HTMXObjects) if isdefined(HTMXObjects, name))
    if value isa Module && value !== HTMXObjects && parentmodule(value) === HTMXObjects]]

# The names a part of a summary links to with `@ref`; headings are not checked.
reference_links(x) = Symbol[]
reference_links(xs::AbstractVector) = reduce(vcat, map(reference_links, xs); init=Symbol[])
reference_links(x::Union{Markdown.MD,Markdown.Paragraph,Markdown.Admonition}) = reference_links(x.content)
reference_links(x::Union{Markdown.Bold,Markdown.Italic}) = reference_links(x.text)
function reference_links(link::Markdown.Link)
    m = match(r"^@ref(?:\s+`?([^\"`]+)`?)?$", link.url)
    m === nothing && return Symbol[]
    code = something(m[1], only(link.text) isa Markdown.Code ? only(link.text).code : "")
    target = Meta.parse(code; raise=false)
    while target isa Expr && target.head in (:call, :., :curly, :macrocall)
        target = target.args[target.head === :. ? 2 : 1]
    end
    target isa QuoteNode && (target = target.value)
    target isa Symbol ? [target] : Symbol[]
end

function reference_summaries(banned::Regex)
    summaries = IdDict{Base.Docs.DocStr,Markdown.MD}()
    links = Pair{Base.Docs.Binding,Vector{Symbol}}[]
    documented = Set{Symbol}()
    for mod in reference_modules(), (binding, multidoc) in Base.Docs.meta(mod)
        (binding.var in names(mod) || binding.var === :SchemaInherited) || continue
        push!(documented, binding.var)
        for doc in values(multidoc.docs)
            haskey(summaries, doc) && continue
            # parsedoc caches its result on the DocStr. Keep the shared help entry intact.
            original = Base.Docs.parsedoc(Base.Docs.DocStr(doc.text, doc.object, doc.data))
            original isa Markdown.MD || continue
            summaries[doc] = reference_summary(binding, original, banned)
            push!(links, binding => reference_links(summaries[doc]))
        end
    end
    lost = [string(binding, " links to ", name) for (binding, names) in links for name in names if !(name in documented)]
    isempty(lost) || error("No reference entry: ", join(sort!(unique!(lost)), "; "))
    summaries
end
