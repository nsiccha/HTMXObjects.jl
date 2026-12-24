# A quick start serves from the image a package already has, with the functions
# that changed since loaded on top. This file decides whether the source the
# image was built from and the present one differ in nothing else, and loads the
# image and the changes. `service_quick_start.jl` runs it, before any package is
# loaded: it uses Base only.
module _HTMXObjectsQuick

# --- Definitions -----------------------------------------------------------------

# One top-level form of a package. `ex` has no line numbers and is compared;
# `raw` is what a quick start evaluates.
struct Form
    mod::Vector{Symbol}
    kind::Symbol
    name::String
    ex::Any
    raw::Any
    file::String
    line::Int
end
where_(f::Form) = string(f.name, " (", f.file, ":", f.line, ")")

struct Refusal <: Exception
    msg::String
end
refuse(msg...) = throw(Refusal(string(msg...)))

strip_lines(x) = x
strip_lines(x::QuoteNode) = QuoteNode(strip_lines(x.value))
function strip_lines(x::Expr)
    x.head === :macrocall &&
        return Expr(:macrocall, x.args[1], nothing, Any[strip_lines(a) for a in x.args[3:end]]...)
    Expr(x.head, Any[strip_lines(a) for a in x.args if !(a isa LineNumberNode)]...)
end

ishead(x, heads...) = x isa Expr && x.head in heads
last_name(x::Symbol) = x
last_name(x::GlobalRef) = x.name
last_name(x::QuoteNode) = last_name(x.value)
last_name(x) = ishead(x, :.) && length(x.args) == 2 ? last_name(x.args[2]) :
    ishead(x, :curly) ? last_name(x.args[1]) : nothing
macro_name(x::Expr) = last_name(x.args[1])

# Macros that only annotate the function they wrap.
const FUNCTION_MACROS = (Symbol("@inline"), Symbol("@noinline"), Symbol("@propagate_inbounds"),
    Symbol("@constprop"), Symbol("@assume_effects"), Symbol("@doc"))
# Macros whose struct holds property bodies that run when a property is read.
const PROPERTY_MACROS = (Symbol("@htmx"), Symbol("@dynamicstruct"), Symbol("@struct"))

function unwrap(x)
    while ishead(x, :macrocall) && macro_name(x) in FUNCTION_MACROS
        x = x.args[end]
    end
    x
end

# The call in a function's head, and its `where` clauses.
function signature(head)
    wheres = Any[]
    while ishead(head, :where, :(::)) && !(head.head === :(::) && length(head.args) == 1)
        head.head === :where && append!(wheres, head.args[2:end])
        head = head.args[1]
    end
    ishead(head, :call) ? (head, wheres) : (nothing, wheres)
end

function definition(x)
    ishead(x, :function) || (ishead(x, :(=)) && signature(x.args[1])[1] !== nothing) || return nothing
    x.args[1] isa Symbol && return (; name=x.args[1], args=nothing, wheres=Any[])
    call, wheres = signature(x.args[1])
    call === nothing ? nothing : (; name=call.args[1], args=call.args[2:end], wheres)
end

# A method of a type's values, `(x::T)(...)`, is named after the type.
callee(name) = ishead(name, :(::)) ? name.args[end] : name

function assigned(x)
    ishead(x, :const, :global) && return assigned(x.args[1])
    ishead(x, :(=)) && return assigned(x.args[1])
    ishead(x, :(::)) && return assigned(x.args[1])
    ishead(x, :tuple) && return join(filter(!isempty, map(assigned, x.args)), ", ")
    name = last_name(x)
    name === nothing ? "" : string(name)
end

typename(x) = ishead(x, :(<:), :curly) ? typename(x.args[1]) : string(x)

function classify(ex)
    x = unwrap(ex)
    x isa Expr || return :expression, string("the expression ", first(repr(x), 60))
    d = definition(x)
    d === nothing || return :function, string(callee(d.name))
    h = x.head
    h === :macro && return :macro, string("@", signature(x.args[1])[1] === nothing ? x.args[1] : signature(x.args[1])[1].args[1])
    h in (:const, :(=), :global) && return :constant, assigned(x)
    h === :struct && return :type, typename(x.args[2])
    h in (:abstract, :primitive) && return :type, typename(x.args[1])
    h in (:using, :import, :export, :public) && return :import, string(strip_lines(x))
    if h === :macrocall
        body = x.args[end]
        macro_name(x) in PROPERTY_MACROS && ishead(body, :struct) && return :properties, typename(body.args[2])
        macro_name(x) === Symbol("@generated") && definition(body) !== nothing &&
            return :generated, string(callee(definition(body).name))
        return :expression, string("the ", macro_name(x), " expression")
    end
    :expression, string("the expression ", first(replace(string(strip_lines(x)), r"\s+" => " "), 60))
end

literal_path(x::String) = x
literal_path(x) = ishead(x, :macrocall) && macro_name(x) === Symbol("@__DIR__") ? "" :
    ishead(x, :call) && x.args[1] === :joinpath && all(a -> literal_path(a) !== nothing, x.args[2:end]) ?
        joinpath(map(literal_path, x.args[2:end])...) : nothing

# Whether `x` names `name`, also as a module's member; `:name` alone does not.
mentions(x, name) = x === name || (x isa QuoteNode && x.value isa Expr && mentions(x.value, name)) ||
    (x isa Expr && (x.head === :. && last_name(x) === name || any(a -> mentions(a, name), x.args)))

# The forms of a package in the order Julia evaluates them. `text(file)` returns
# the source of `file`, a path relative to the entry file's directory. `parsed`
# lets two versions of a package share the forms of a file both have.
function forms(text, entry; parsed=Dict{Any,Vector{Form}}())
    out = Form[]
    # Whether the forms are those of the file alone.
    function visit(file, mod, args, line)
        alone = true
        for x in args
            if x isa LineNumberNode
                line = x.line
                continue
            end
            ishead(x, :error, :incomplete) && refuse(file, " does not parse: ", parse_error(x))
            if ishead(x, :toplevel, :block)
                alone &= visit(file, mod, x.args, line)
                continue
            end
            inner = unwrap(x)
            if ishead(inner, :module)
                name = inner.args[2]::Symbol
                inner === x || push!(out, Form(mod, :expression, "the documentation of module $name",
                    strip_lines(Expr(:block, x.args[1:end-1]...)), nothing, file, line))
                push!(out, Form(mod, :expression, "module $name", Expr(:module, inner.args[1:2]...),
                    nothing, file, line))
                alone &= visit(file, [mod; name], inner.args[3].args, line)
                continue
            end
            if ishead(x, :call) && x.args[1] === :include && length(x.args) == 2
                path = literal_path(x.args[2])
                path === nothing && refuse(file, ":", line, " includes a file by a computed name")
                push!(out, Form(mod, :expression, "include($(repr(path)))", strip_lines(x), nothing, file, line))
                read_file(normpath(joinpath(dirname(file), path)), mod)
                alone = false
                continue
            end
            kind, name = classify(x)
            kind === :function || !mentions(x, :include) ||
                refuse(file, ":", line, " includes files from ", name)
            push!(out, Form(mod, kind, name, strip_lines(x), x, file, line))
        end
        alone
    end
    function read_file(file, mod)
        source = text(file)
        source === nothing && refuse("the source of ", file, " is missing")
        known = get(parsed, (file, mod, source), nothing)
        known === nothing || return append!(out, known)
        start = length(out)
        visit(file, mod, Meta.parseall(source; filename=file).args, 1) &&
            (parsed[(file, mod, source)] = out[start+1:end])
    end
    read_file(entry, Symbol[])
    out
end

function parse_error(x)
    err = isempty(x.args) ? "" : first(x.args)
    replace(first(err isa Exception ? sprint(showerror, err) : string(err), 300), r"\s*\n\s*" => " ")
end

# --- What a definition creates and uses --------------------------------------------

function argument(x)
    optional = false
    while true
        if ishead(x, :kw)
            optional = true
            x = x.args[1]
        elseif ishead(x, :macrocall)
            x = x.args[end]
        else
            break
        end
    end
    ishead(x, :...) && return (; type=string("Vararg{", argument(x.args[1]).type, "}"), optional)
    (; type=ishead(x, :(::)) ? string(strip_lines(x.args[end])) : "Any", optional)
end

# The methods a function definition creates: one for each optional argument, and
# as many again with keywords. A method that an edit no longer creates would
# stay in the image, so names alone do not tell.
function method_keys(f::Form)
    d = definition(unwrap(f.raw))
    d.args === nothing && return String[]
    keywords = any(a -> ishead(a, :parameters), d.args)
    args = [argument(a) for a in d.args if !ishead(a, :parameters)]
    clause = isempty(d.wheres) ? "" : string(" where {", join(map(w -> string(strip_lines(w)), d.wheres), ", "), "}")
    name = string(join(f.mod, "."), ".", strip_lines(ishead(d.name, :(::)) ? Expr(:(::), d.name.args[end]) : d.name))
    keys = String[]
    for n in count(a -> !a.optional, args):length(args)
        key = string(name, "(", join((a.type for a in args[1:n]), ", "), ")", clause)
        push!(keys, key)
        keywords && push!(keys, key * " with keywords")
    end
    keys
end

# Calls that read a service's routes by reflection: they run nothing of the
# type named in their first argument, unless the package has its own function of
# that name.
const REFLECTING = (:service_manifest, :precompile_service, :reflect, :select_routes)
# With these a definition can reach any other without naming it.
const DYNAMIC = (:eval, Symbol("@eval"), :include_string, :getglobal)

# The names `x` could call. `inner` holds the package's own modules, `reflecting`
# the calls that only reflect.
function uses!(out, x, inner, reflecting)
    if x isa Symbol
        push!(out, x)
    elseif x isa GlobalRef
        push!(out, x.name)
    elseif x isa Expr
        name = x.head === :call ? last_name(x.args[1]) : nothing
        if x.head === :kw
            uses!(out, x.args[2], inner, reflecting)
        elseif x.head === :. && length(x.args) == 2 && x.args[2] isa QuoteNode
            member = last_name(x.args[2])
            (last_name(x.args[1]) in inner || ishead(x.args[1], :macrocall) || member in DYNAMIC) && push!(out, member)
            uses!(out, x.args[1], inner, reflecting)
        elseif name in reflecting
            positional = findfirst(a -> !ishead(a, :parameters), x.args[2:end])
            for (i, a) in enumerate(x.args[2:end])
                i == positional && a isa Symbol || uses!(out, a, inner, reflecting)
            end
        elseif name in (:getfield, :getproperty, :getglobal) && length(x.args) >= 3
            literal = x.args[3] isa QuoteNode && x.args[3].value isa Symbol
            push!(out, literal ? x.args[3].value : :getglobal)
            foreach(a -> uses!(out, a, inner, reflecting), x.args[2:end])
        else
            foreach(a -> uses!(out, a, inner, reflecting), x.args)
        end
    end
    out
end

called(f::Form) = last_name(callee(definition(unwrap(f.raw)).name))

isworkload(f::Form) = f.kind === :expression && mentions(f.ex, :precompile_service)
# A workload that only compiles the service's routes.
function plain_workload(f::Form)
    x = f.ex
    while ishead(x, :macrocall, :block) && !isempty(x.args)
        ishead(x, :block) && length(x.args) != 1 && return false
        x = x.args[end]
    end
    ishead(x, :call) && last_name(x.args[1]) === :precompile_service
end

# What runs after the image recorded what ran (`_service_record_ran`): each name
# that `__init__`, the workload and what follows it can reach, with its start.
function later(all::Vector{Form})
    inner = Set{Symbol}(m for f in all for m in f.mod)
    named = Dict{Symbol,Vector{Form}}()
    for f in all
        f.kind in (:import, :expression) && continue
        # `const A, B = …` is one form.
        for name in (f.kind === :function ? [called(f)] : Symbol.(split(f.name, ", ")))
            name === nothing || push!(get!(Vector{Form}, named, name), f)
        end
    end
    start = something(findfirst(isworkload, all), length(all) + 1)
    roots = Form[f for (i, f) in enumerate(all) if f.kind === :function ? f.name == "__init__" : i >= start]
    origin = Dict{Symbol,Form}()
    todo = Symbol[]
    mark(names, root) = for n in names
        haskey(origin, n) || (origin[n] = root; push!(todo, n))
    end
    reflecting = filter(n -> !haskey(named, n), REFLECTING)
    called_in(f) = uses!(Set{Symbol}(), unwrap(f.ex), inner, reflecting)
    foreach(f -> mark(called_in(f), f), roots)
    while !isempty(todo)
        n = pop!(todo)
        foreach(f -> mark(called_in(f), origin[n]), get(named, n, ()))
    end
    unknown = findfirst(f -> !(isworkload(f) && plain_workload(f)) && f.kind !== :import, roots)
    (; origin, unknown=unknown === nothing ? nothing : roots[unknown])
end

# --- The comparison -----------------------------------------------------------------

const KINDS = Dict(:constant => "constant", :type => "type", :macro => "macro", :import => "import or export",
    :properties => "routes or properties of", :generated => "generated function", :expression => "",
    :function => "function")
describe(verb, f::Form) = join(filter(!isempty, [verb, KINDS[f.kind], where_(f)]), " ")

function imported(all::Vector{Form})
    out = Set{Tuple{Vector{Symbol},Symbol}}()
    for f in all
        f.kind === :import && f.ex.head in (:import, :using) || continue
        for spec in f.ex.args
            entries = ishead(spec, :(:)) ? spec.args[2:end] : f.ex.head === :import ? [spec] : []
            for e in entries
                name = ishead(e, :as) ? e.args[2] : ishead(e, :.) ? e.args[end] : nothing
                name isa Symbol && push!(out, (f.mod, name))
            end
        end
    end
    out
end

# The definitions that turn a process built from `old` into one built from
# `new`, in order, or the reasons why only a full build does. `ran(form)` says
# whether a method of an old definition ran while the package was built.
function compare(old::Vector{Form}, new::Vector{Form})
    shared = intersect(Set(objectid(f.ex) for f in old), Set(objectid(f.ex) for f in new))
    key(f) = (f.mod, f.kind, f.ex)
    # What `all` has more often than `other`.
    function extra(all, other)
        left = Dict{Any,Int}()
        foreach(f -> objectid(f.ex) in shared || (left[key(f)] = get(left, key(f), 0) + 1), other)
        filter(all) do f
            objectid(f.ex) in shared && return false
            n = get(left, key(f), 0)
            n == 0 && return true
            left[key(f)] = n - 1
            false
        end
    end
    removed, added = extra(old, new), extra(new, old)
    refused = String[]
    before = Set((f.mod, f.name) for f in old)
    after = Set((f.mod, f.name) for f in new)
    for f in removed
        f.kind === :function || push!(refused, describe((f.mod, f.name) in after ? "changed" : "removed", f))
    end
    for f in added
        f.kind === :function && continue
        (f.mod, f.name) in before && any(r -> (r.mod, r.name) == (f.mod, f.name), removed) && continue
        f.kind in (:constant, :type) && !((f.mod, f.name) in before) &&
            ishead(unwrap(f.raw), :const, :struct, :abstract, :primitive) || push!(refused, describe("added", f))
    end
    rest(all, gone) = [f for f in all if f.kind !== :function && !(f in gone)]
    same(a, b) = a.ex === b.ex || key(a) == key(b)
    kept, now = rest(old, removed), rest(new, added)
    isempty(refused) && !(length(kept) == length(now) && all(map(same, kept, now))) &&
        push!(refused, "the definitions that are not functions changed their order")

    functions = filter(f -> f.kind === :function, added)
    gone = filter(f -> f.kind === :function, removed)
    created = Set(k for f in functions for k in method_keys(f))
    for f in gone
        missing_ = setdiff(method_keys(f), created)
        isempty(missing_) || push!(refused, string("removed method ",
            replace(first(missing_), r"^[^(]*?\.(?=[^.(]+\()" => ""), " (", f.file, ":", f.line, ")"))
    end
    names = Set(f.name for f in functions)
    others = Set(k for f in old if f.kind === :function && f.name in names && !(f in gone) for k in method_keys(f))
    for f in functions
        isempty(intersect(method_keys(f), others)) || push!(refused, describe("repeated", f))
    end

    (; origin, unknown) = later(old)
    outside = imported(old)
    dynamic = findfirst(n -> haskey(origin, n), DYNAMIC)
    changed = [functions; gone]
    dynamic === nothing || isempty(changed) || push!(refused, string(where_(origin[DYNAMIC[dynamic]]),
        " can run any function when the package is built or loaded, through ", DYNAMIC[dynamic]))
    for f in changed
        name = callee(definition(unwrap(f.raw)).name)
        bare = last_name(name)
        if f.name == "__init__"
            push!(refused, string("changed ", where_(f), ", which runs when the package is loaded"))
        elseif bare === nothing || !(name isa Symbol || ishead(name, :curly)) || (f.mod, bare) in outside
            # Such a method is called without its name appearing here, and a new
            # one could have been called where the build used another.
            f in gone || issubset(method_keys(f), Set(k for g in gone for k in method_keys(g))) ||
                push!(refused, string("added method ", where_(f), " to another module's function"))
            unknown === nothing || push!(refused, string("changed method ", where_(f),
                " of another module's function, which ", where_(unknown), " may call when the package is built or loaded"))
        elseif haskey(origin, bare)
            push!(refused, string("changed function ", where_(f), ", which ", where_(origin[bare]),
                " can run when the package is built or loaded"))
        end
    end
    changes = [string((f.mod, f.name) in before ? "changed " : "added ", where_(f)) for f in added]
    (; changes, refused=unique(refused), load=added, gone)
end

# The changed definitions that ran while the image was built. `ran` lists the
# methods that did, by file and line in the source of `old`.
function check_ran(old::Vector{Form}, result, ran)
    byfile = Dict{String,Vector{Form}}()
    foreach(f -> push!(get!(Vector{Form}, byfile, f.file), f), old)
    foreach(v -> sort!(v; by=f -> f.line), values(byfile))
    hit = Set{Tuple{String,Int}}()
    names = Set{Tuple{Vector{Symbol},String}}()
    for (file, line) in ran
        all = get(byfile, file, Form[])
        # Every form on the last line where one starts, up to the method's own.
        last_ = findlast(f -> f.line <= line, all)
        last_ === nothing && continue
        for f in Iterators.filter(f -> f.line == all[last_].line, all)
            push!(hit, (f.file, f.line))
            push!(names, (f.mod, f.name))
        end
    end
    had = Set(k for f in result.gone for k in method_keys(f))
    refused = [f for f in result.gone if (f.file, f.line) in hit]
    # A new method could have been called where the build used another.
    for f in result.load
        f.kind === :function && (f.mod, f.name) in names && !issubset(method_keys(f), had) && push!(refused, f)
    end
    unique(string("changed function ", where_(f), ", which ran while the package was built") for f in refused)
end

# --- The image ----------------------------------------------------------------------

flags_match(flags::UInt8) = isdefined(Base, :_cacheflag_to_uint8) ?
    ccall(:jl_match_cache_flags, UInt8, (UInt8, UInt8), Base._cacheflag_to_uint8(Base.CacheFlags()), flags) != 0 :
    ccall(:jl_match_cache_flags, UInt8, (UInt8,), flags) != 0
# Julia 1.14 reads them as `Base.CacheFlags`, with the coverage an image counts.
flags_match(flags) = flags_match(Base._cacheflag_to_uint8(flags)) &&
    (!isdefined(Base, :match_cache_coverage) || Base.match_cache_coverage(Base.CacheFlags(), flags))

# What the header of the image `cache` of `id` says. Up to Julia 1.12 it holds
# the names of the preferences the build read and a hash of their values, from
# 1.13 on their values as TOML text.
function read_header(id, cache)
    fields = Base.parse_cache_header(cache)
    modules, (includes,), _, _, preferences = fields
    text = preferences isa String
    flags = fields[text ? 7 : 8]
    other_preferences = text ? Base.stale_prefs(preferences) :
        Base.get_preferences_hash(id.uuid, preferences) != fields[6]
    (; modules, includes, flags, other_preferences)
end

# Whether a file the build read, other than source, still is what it read.
function unchanged(include)
    isfile(include.filename) || return false
    hasproperty(include, :hash) &&
        return filesize(include.filename) == include.fsize && open(Base._crc32c, include.filename) == include.hash
    abs(mtime(include.filename) - include.mtime) < 1e-3 || mtime(include.filename) == floor(include.mtime)
end

same_place(a, b) = normpath(a) == normpath(b) || ispath(a) && ispath(b) && samefile(a, b)

# The newest image of `id` for this Julia and its options that was built from
# the package in `built`, with the source it was built from. `now` is where the
# package is now.
function image(id, built, now)
    problem = "has no image yet"
    for cache in sort!(Base.find_all_in_cache_path(id); by=mtime, rev=true)
        header = try
            read_header(id, cache)
        catch err
            err isa Union{ArgumentError,SystemError,Base.IOError,EOFError} || rethrow()
            continue
        end
        includes = header.includes
        (isempty(header.modules) || isempty(includes)) && continue
        flags_match(header.flags) || continue
        root = dirname(first(includes).filename)
        same_place(dirname(root), built) || continue
        if header.other_preferences
            problem = "has an image built with other preferences"
            continue
        end
        source = Dict{String,String}()
        for include in includes
            text = try
                Base.read_dependency_src(cache, include.filename)
            catch err
                err isa ErrorException || rethrow()
                nothing
            end
            if text !== nothing
                source[relpath(include.filename, root)] = text
                continue
            end
            # The stored list of methods changes no answer.
            basename(dirname(include.filename)) == "service_methods" && continue
            ok = unchanged(include)
            file = relpath(include.filename, dirname(root))
            if ok && !startswith(file, "..") && !same_place(built, now)
                copy = joinpath(now, file)
                ok = isfile(copy) && read(copy) == read(include.filename)
            end
            ok || refuse("the package reads ", include.filename, " when it is built, and that file changed")
        end
        return (; cache, source)
    end
    refuse("the package ", problem, " that was built from ", built)
end

const PLACES = (Symbol("@__DIR__"), Symbol("@__FILE__"))

function decide(package, built)
    id = Base.identify_package(package)
    entry = id === nothing ? nothing : Base.locate_package(id)
    entry === nothing && refuse("the project has no package ", package)
    source, now = dirname(entry), dirname(dirname(entry))
    built = isempty(built) ? now : built
    found = image(id, built, now)
    parsed = Dict{Any,Vector{Form}}()
    old = forms(f -> get(found.source, f, nothing), basename(entry); parsed)
    new = forms(basename(entry); parsed) do file
        path = joinpath(source, file)
        isfile(path) ? read(path, String) : nothing
    end
    if !same_place(built, now)
        # The image holds the old directory's name.
        for (i, f) in enumerate(new)
            any(place -> mentions(f.ex, place), PLACES) || continue
            f.kind === :function || refuse(where_(f), " names its own directory, and the image was built in ", built)
            new[i] = Form(f.mod, f.kind, f.name, Expr(:moved, f.ex), f.raw, f.file, f.line)
        end
    end
    (; id, entry, found.cache, old, compare(old, new)...)
end

# --- The process --------------------------------------------------------------------

function load(id, entry, cache)
    object = Base.ocachefile_from_cachefile(cache)
    args = (id, cache, isfile(object) && Base.JLOptions().use_pkgimages == 1 ? object : nothing)
    pkg = try
        hasmethod(Base._require_from_serialized, Tuple{Base.PkgId,String,Nothing,String}) ?
            Base._require_from_serialized(args..., entry) : Base._require_from_serialized(args...)
    catch err
        err isa ErrorException && startswith(err.msg, "Required dependency") || rethrow()
        refuse("a package it depends on changed since its image was built: ", err.msg)
    end
    lock(() -> Base.set_pkgorigin_version_path(id, entry), Base.require_lock)
    pkg
end

relocate(x, file) = x
relocate(x::LineNumberNode, file) = LineNumberNode(x.line, file)
relocate(x::Expr, file) = Expr(x.head, Any[relocate(a, file) for a in x.args]...)

module_of(pkg, f::Form) = foldl(getglobal, f.mod[2:end]; init=pkg)

function check_names(pkg, result)
    known = Set((f.mod, f.name) for f in result.old)
    [string("added ", where_(f), ", a name that already means something in ", join(f.mod, ".")) for f in result.load
        if !((f.mod, f.name) in known) && Base.isidentifier(f.name) && isdefined(module_of(pkg, f), Symbol(f.name))]
end

function evaluate(pkg, result)
    for f in result.load
        file = Symbol(joinpath(dirname(result.entry), f.file))
        Core.eval(module_of(pkg, f), Expr(:toplevel, LineNumberNode(f.line, file), relocate(f.raw, file)))
    end
end

function answer(announce, changes, refused)
    path = announce * ".quick"
    open(path * ".tmp", "w") do io
        foreach(c -> println(io, "change ", escape_string(c)), changes)
        foreach(r -> println(io, "refused ", escape_string(r)), refused)
    end
    # Not Treebars' `replace_file`: this runs before any package is loaded.
    Base.Filesystem.rename(path * ".tmp", path)
end

function refusing(f, announce)
    result = try
        f()
    catch err
        err isa Refusal || rethrow()
        (; refused=[err.msg])
    end
    hasproperty(result, :refused) && !isempty(result.refused) || return result
    answer(announce, String[], result.refused)
    exit(0)
end
end
