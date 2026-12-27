using TestItemRunner

@testitem "Exported docstrings have a complete reference summary" tags=[:unit] begin
    using HTMXObjects, Markdown
    include(joinpath(@__DIR__, "..", "docs", "reference_summaries.jl"))

    binding = Base.Docs.Binding(HTMXObjects, :RelativeTo)
    docs = values(Base.Docs.meta(HTMXObjects)[binding].docs)
    originals = [(doc, doc.object) for doc in docs]
    # The documentation build passes the regex of the shared lint, which it fetches.
    banned = r"\bplaceholder word\b"i
    summaries = reference_summaries(banned)
    @test !isempty(originals)
    @test all(haskey(summaries, doc) && doc.object === original for (doc, original) in originals)

    # The routes reference links to the public functions, even when helpers precede them.
    @test haskey(Base.Docs.meta(HTMXObjects), Base.Docs.Binding(HTMXObjects, :application_descriptor))
    sp_binding = Base.Docs.Binding(HTMXObjects, :service_plan)
    @test haskey(Base.Docs.meta(HTMXObjects), sp_binding)
    @test !haskey(Base.Docs.meta(HTMXObjects), Base.Docs.Binding(HTMXObjects, :_service_resolve_lazy!))
    @test all(haskey(summaries, doc) for doc in values(Base.Docs.meta(HTMXObjects)[sp_binding].docs))
    @test occursin("service_plan(root, slices; resources=[]) -> ServicePlan",
                   string(@doc(HTMXObjects.service_plan)))
    @test !haskey(Base.Docs.meta(HTMXObjects), Base.Docs.Binding(HTMXObjects, :_service_observe_origin))
    for sym in (:service_observations, :service_peer, :switch_service_peer!, :drain_service_peer!,
                :publish_event!, :subscribe_events, :event_feed, :take_events!, :EventFeed, :EventSubscription)
        b = Base.Docs.Binding(HTMXObjects, sym)
        @test haskey(Base.Docs.meta(HTMXObjects), b)
        @test all(haskey(summaries, doc) for doc in values(Base.Docs.meta(HTMXObjects)[b].docs))
    end

    # The modules HTMXObjects exports have entries as well.
    @test HTMXObjects.BrowserChecks in reference_modules()
    click = Base.Docs.Binding(HTMXObjects.BrowserChecks, :mouse_click)
    @test all(haskey(summaries, doc) for doc in values(Base.Docs.meta(HTMXObjects.BrowserChecks)[click].docs))
    # `reference_summaries` refuses a link to a name without an entry.
    linked(text) = reference_links(Markdown.parse(text))
    @test linked("[`a`](@ref) and **[`b(x)`](@ref)**, [c](@ref M.d), [e](@ref \"A heading\"), [f](/f)") == [:a, :b, :d]

    # The signature is optional. A prose paragraph is required even when a signature exists.
    signature = "    RelativeTo(columns)"
    summarize(text) = reference_summary(binding, Markdown.parse(text), banned)
    @test_throws ErrorException("No reference summary for $binding") summarize(signature)
    @test_throws ErrorException("Unfinished reference summary for $binding") summarize("Pick a column:\n\n`columns`")
    @test_throws ErrorException("Banned prose in reference summary for $binding") summarize("Pick a placeholder word.")
end

@testitem "Julia documentation references are explicit, shared projections without mutation" tags=[:unit] begin
    using HTMXObjects, Markdown

    doc = Markdown.parse(raw"""
    # Documentation

    See [`reduce`](@ref), [**named label**](@ref target),
    [a heading](@ref "A heading"), [a binding](@ref `Base.sum`),
    and [ordinary](https://example.com/manual).

    > Nested [*unknown*](@ref).

    - A [known item](@ref target).

    | Column |
    | ------ |
    | [`missing`](@ref) |

    !!! note "References"
        See [`reduce`](@ref).

    Literal `[literal](@ref)` and code:

    ```jldoctest named; output = false
    julia> sum([1, 2])
    3
    # [literal](@ref)
    ```
    """)
    before = string(doc)
    references = Dict("reduce" => "/reduce", "target" => "/target",
                      "A heading" => "https://example.com/heading", "Base.sum" => "/sum")
    prose = SemanticProse(doc; references)
    html = repr("text/html", prose)
    source = repr("text/markdown", prose)
    @test string(doc) == before
    # The plain peer is the source; the Markdown peer places its heading at the
    # top of a page, `##`, and is otherwise the same text.
    @test startswith(repr("text/plain", prose), "# Documentation\n")
    @test source == "#" * repr("text/plain", prose)
    @test occursin("[`reduce`](/reduce)", source)
    @test occursin("[**named label**](/target)", source)
    @test occursin("[a heading](https://example.com/heading)", source)
    @test occursin("[a binding](/sum)", source)
    @test occursin("[ordinary](https://example.com/manual)", source)
    @test occursin("<em>unknown</em>", html)
    @test occursin("<code>missing</code>", html)
    @test !occursin("href=\"@ref", html)
    @test occursin("<code>[literal](@ref)</code>", html)
    @test occursin("# [literal](@ref)", html)
    @test occursin("```julia\n", source)
    @test occursin("julia&gt; sum([1, 2])\n3\n# [literal](@ref)", html)
    @test occursin("class=\"language-julia\"", html)
    @test !occursin("language-jldoctest", html)
    @test !SemanticProse(doc; math=false).math

    # Real Base docs have multiple merged Markdown.MD blocks and doctests.
    sumdoc = @doc(sum)
    original = string(sumdoc)
    sumprose = SemanticProse(sumdoc)
    @test string(sumdoc) == original
    @test !occursin("href=\"@ref", repr("text/html", sumprose))
    @test !occursin("language-jldoctest", repr("text/html", sumprose))
    @test occursin("`reduce`", repr("text/markdown", sumprose))

    # Authored strings retain their source contract, including literal @ref.
    authored = SemanticProse(before)
    @test repr("text/markdown", authored) == "#" * before   # its heading placed at `##`
    @test repr("text/plain", authored) == before
    @test occursin("href=\"@ref\"", repr("text/html", authored))
    @test repr("text/markdown", SemanticProse("[x](@reference)")) == "[x](@reference)"
    @test occursin("href=\"@reference\"", repr("text/html", SemanticProse(Markdown.parse("[x](@reference)"))))

    for bad in ("", "@ref", "@ref other", 42)
        @test_throws ArgumentError SemanticProse(Markdown.parse("[x](@ref)"); references=Dict("x" => bad))
    end
end

@testitem "Docstring heading scopes apply after resolving references" tags=[:unit, :semantic] begin
    using HTMXObjects, Markdown
    text = "[Forward](@ref Usage) [Elsewhere](#other)\n\n# Usage\n\n[Back](#usage)"
    doc = Markdown.parse(text)
    original = string(doc)
    stored = Base.Docs.docstr(text, Dict{Symbol,Any}(:module => @__MODULE__, :path => "doc.jl", :linenumber => 1))
    references = Dict("Usage" => "#usage")
    block(x, scope) = SemanticProse(x; references, heading_scope=scope)
    page = HTMXObjects.h.div(block(doc, "first"), block(doc, "second"), block(stored, "third"))
    for html in (repr("text/html", page), repr("text/html", static_transform(page)))
        for key in ("first", "second", "third")
            @test count("<h2 id=\"$(key)_usage\">Usage</h2>", html) == 1
            @test count("href=\"#$(key)_usage\"", html) == 2
        end
        @test count("href=\"#other\"", html) == 3
    end
    @test repr("text/markdown", block(doc, "first")) == repr("text/markdown", SemanticProse(doc; references))
    @test string(doc) == original
    @test isnothing(stored.object)
end

@testitem "@doc gives a binding's whole documentation in a process without a REPL session" tags=[:unit] begin
    # On Julia 1.11 or later, `@doc` needs REPL loaded for this. A fresh process,
    # since anything that ran in this one (`using Pkg`) may have loaded it already.
    code = """
    using HTMXObjects, Markdown
    print(typeof(@doc(sum)), " ", occursin("`reduce`", repr("text/markdown", SemanticProse(@doc(sum)))))
    """
    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(Base.active_project()) -e $code`
    @test read(cmd, String) == "Markdown.MD true"
end

@testitem "A stored Julia docstring renders alone, and is not written to" tags=[:unit] begin
    using HTMXObjects, Markdown
    references = Dict("reduce" => "/reduce")
    data() = Dict{Symbol,Any}(:module => @__MODULE__, :path => "doc.jl", :linenumber => 1)

    unparsed = Base.Docs.docstr("""
        Uses [`reduce`](@ref) and [`unknown`](@ref).

        ```jldoctest named
        julia> 1 + 1
        2
        ```
        """, data())
    prose = SemanticProse(unparsed; references, math=false)
    source = repr("text/markdown", prose)
    html = repr("text/html", prose)
    @test unparsed.object === nothing
    @test !prose.math
    @test occursin("[`reduce`](/reduce)", source)
    @test !occursin("@ref", source)
    @test occursin("<code>unknown</code>", html)
    @test occursin("```julia\njulia> 1 + 1\n2\n```", source)
    @test occursin("class=\"language-julia\"", html)

    parsed = Base.Docs.docstr(md"Parsed already, with [`reduce`](@ref).", data())
    @test occursin("[`reduce`](/reduce)", repr("text/markdown", SemanticProse(parsed; references)))
    @test parsed.object isa Markdown.MD

    # A real binding: each stored docstring is its own prose, and `@doc` holds them all.
    stored = Base.Docs.meta(Base)[Base.Docs.Binding(Base, :sum)]
    each = [repr("text/markdown", SemanticProse(stored.docs[sig])) for sig in stored.order]
    @test length(each) > 1
    @test allunique(each)
    whole = repr("text/markdown", SemanticProse(@doc(sum)))
    @test all(text -> occursin(first(split(text, '\n')), whole), each)
end

@testitem "doctests use Julia highlighting without changing authored source or code" tags=[:unit] begin
    using HTMXObjects
    for info in ("jldoctest", "jldoctest named", "jldoctest; output = false", "JLDOCtest named; filter = f")
        text = "```$info\njulia> 1 + 1\n2\n```"
        prose = SemanticProse(text)
        @test repr("text/markdown", prose) == text
        @test occursin("class=\"language-julia\"", repr("text/html", prose))
    end
    code = SemanticCode(:jldoctest, "julia> 1 + 1\n2")
    @test occursin("class=\"language-julia\"", repr("text/html", code))
    @test occursin("```jldoctest", repr("text/markdown", code))
    @test occursin("language-jldoctest-extra", repr("text/html", SemanticProse("```jldoctest-extra\nx\n```")))
end

@testmodule DocumentationSiteFixture begin
    using HTMXObjects, Markdown
    export DocumentationSiteApp
    const usage = Markdown.parse("# Usage\n\n[Jump](#usage)")
    @htmx struct DocumentationSiteApp
        __page__(content) = htmx(h.main(content); assets=:vendor, runtime=:linked)
        @get documentation() = SemanticSection("Julia documentation",
            SemanticProse(@doc(sum); references=Dict("reduce" => "/documentation_target")),
            SemanticProse(usage; heading_scope="first"),
            SemanticProse(usage; heading_scope="second"))
        @get documentation_target() = h.p("Reference destination")
    end
end

@testitem "Julia documentation exports without unresolved routes" setup=[DocumentationSiteFixture] tags=[:unit] begin
    using HTMXObjects
    route!(DocumentationSiteApp())
    vendorfiles()
    mktempdir() do dir
        export_site(dir; pages=["/documentation"], parallel=false)
        html = read(joinpath(dir, "documentation.html"), String)
        @test !occursin("href=\"@ref", html)
        @test occursin("href=\"documentation_target.html\"", html)
        for key in ("first", "second")
            @test occursin("<h3 id=\"$(key)_usage\">Usage</h3>", html)
            @test occursin("href=\"#$(key)_usage\">Jump</a>", html)
        end
        @test isfile(joinpath(dir, "documentation_target.html"))
        @test occursin("language-julia", html)
        @test !occursin("language-jldoctest", html)
        @test isfile(joinpath(dir, "vendor/prism/components/prism-julia.min.js"))
    end
end

# A comment or helper between a docstring and its function detaches it: Julia
# documents the next definition, or nothing at all when a comment follows. Most
# of `route!`'s documentation was missing from its help that way.
@testitem "every docstring documents the definition it names" tags=[:unit] begin
    name_of(x::Symbol) = x
    name_of(x::QuoteNode) = name_of(x.value)
    name_of(x::Expr) = isempty(x.args) ? nothing :
        name_of(x.head in (:struct, :abstract, :primitive) ? x.args[x.head === :struct ? 2 : 1] :
                x.head in (:., :macrocall) ? x.args[end] : x.args[1])
    name_of(_) = nothing
    is_text(x) = x isa String || Meta.isexpr(x, :string)
    text(x) = x isa String ? x : join(part isa String ? part : "\$" for part in x.args)

    problems = String[]
    function check(ex, file, line)
        ex isa Expr || return
        if ex.head === :macrocall && ex.args[1] == GlobalRef(Core, Symbol("@doc"))
            signature = match(r"^    (@?[\w!]+)", text(ex.args[3]))
            defined = name_of(ex.args[4])
            signature === nothing || defined === nothing || !startswith(string(defined), "_") ||
                signature[1] == string(defined) ||
                push!(problems, "$file:$line documents $defined, not $(signature[1])")
        elseif ex.head in (:toplevel, :module, :block)
            for (i, arg) in enumerate(ex.args)
                arg isa LineNumberNode && (line = arg.line; continue)
                is_text(arg) && i < length(ex.args) &&
                    push!(problems, "$file:$line documents nothing: $(first(strip(text(arg)), 60))")
                check(arg, file, line)
            end
        end
    end
    root = joinpath(@__DIR__, "..")
    for source in ("src", "ext"), (dir, _, files) in walkdir(joinpath(root, source)), file in files
        endswith(file, ".jl") || continue
        path = joinpath(dir, file)
        check(Meta.parseall(read(path, String); filename=file), relpath(path, root), 0)
    end
    @test problems == String[]
end
