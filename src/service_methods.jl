# The methods a service's process compiled while it ran, for the next build of
# its package. Julia's `--trace-compile` writes one `precompile(Tuple{...})`
# statement for each method the package image lacks. `precompile_service`
# compiles a stored list of them into the image, so a replacement answers its
# first requests from compiled code.
#
# An image keeps the statements it was built from and where each closure of its
# packages is defined. Its process adds what it compiled since, and answers the
# whole list to the launcher (`_methods_answer`). A process that was not built from
# the list of the one it replaces is given that list, and adds it to its own. A
# list is always written in the names of one build: whoever takes one translates
# it (`_methods_translate`).

const _METHODS_HEADER = "# HTMXObjects service methods, written by replace_service!"
const _METHODS_CLOSURE = "# closure"
# Julia numbers closures, keyword bodies and `gensym` names; the number is the
# part that an edit elsewhere in the module changes.
const _METHODS_NUMBER = r"#\d+"

const _MethodSite = @NamedTuple{mod::String, name::String, file::String, line::Int, shape::String}
const _MethodCounts = @NamedTuple{compiled::Int, renamed::Int, skipped::Int, rejected::Int}

struct _ServiceMethods
    source::String               # SHA-256 of the list this image was built from, "" without one
    compiled::Vector{String}
    skipped::Vector{String}      # did not resolve or compile in this build
    sites::Vector{_MethodSite}
    counts::_MethodCounts
end

_service_methods_path(dir, service) = joinpath(dir, "service_methods", string(service, ".jl"))
_service_methods_binding(service) = Symbol("__service_methods_", service)

# --- Statements ----------------------------------------------------------------

# A number without a literal of its own, which a trace writes as a call.
const _METHODS_NUMBERS = (; Int8, Int16, Int32, Int64, Float16)

# Only forms that build a type. A list is data: nothing in it is evaluated, and
# `_methods_resolve` knows no call besides `typeof`, a number's type, `Char` on
# the character's bytes (`Char(0x79000000)` is 'y') and a type's only instance
# (`Base.Missing()`).
function _methods_type_form(ex)
    ex isa Union{Symbol,QuoteNode,Number,Char,Bool,Nothing} && return true
    ex isa Expr || return false
    if ex.head === :call
        f = ex.args[1]
        length(ex.args) == 1 && return f isa Expr && f.head in (:., :curly) && _methods_type_form(f)
        length(ex.args) == 2 || return false
        x = ex.args[2]
        return f === :typeof ? _methods_type_form(x) : f === :Char ? x isa UInt32 :
            f isa Symbol && haskey(_METHODS_NUMBERS, f) && x isa Union{Integer,AbstractFloat}
    end
    ex.head === :tuple && any(a -> a isa Expr && a.head === :(=), ex.args) &&
        return all(a -> a isa Expr && a.head === :(=) && a.args[1] isa Symbol && _methods_type_form(a.args[2]), ex.args)
    ex.head === :. && return length(ex.args) == 2 && ex.args[2] isa QuoteNode &&
        ex.args[2].value isa Symbol && _methods_type_form(ex.args[1])
    ex.head in (:curly, :where, :tuple, :<:, :>:, :comparison) && all(_methods_type_form, ex.args)
end

# The type expression of a `precompile(<type>)` line, or `nothing`.
function _methods_statement(line)
    isvalid(line) || return nothing
    ex = Meta.parse(line; raise=false)
    ex isa Expr && ex.head === :call && length(ex.args) == 2 && ex.args[1] === :precompile || return nothing
    type = _methods_symbols(ex.args[2])
    _methods_type_form(type) ? type : nothing
end

# A symbol that is no identifier is traced as `:var"a/b"` and printed as
# `Symbol("a/b")`: both are the same literal.
function _methods_symbols(ex)
    ex isa Expr || return ex
    ex.head === :call && length(ex.args) == 2 && ex.args[1] === :Symbol && ex.args[2] isa String &&
        return QuoteNode(Symbol(ex.args[2]))
    Expr(ex.head, Any[_methods_symbols(a) for a in ex.args]...)
end

_methods_text(ex) = string("precompile(", ex, ")")

_methods_path(ex::Symbol) = String(ex)
_methods_path(ex::Expr) = string(_methods_path(ex.args[1]), ".", ex.args[2].value)
_methods_path(_) = ""

# Calls `f(module, name)` for each qualified name in `ex`, and rebuilds the
# expression with the names it returns.
function _methods_map_names(f, ex)
    ex isa Expr || return ex
    ex.head === :. || return Expr(ex.head, Any[_methods_map_names(f, a) for a in ex.args]...)
    name = String(ex.args[2].value)
    new = f(_methods_path(ex.args[1]), name)
    new == name ? ex : Expr(:., ex.args[1], QuoteNode(Symbol(new)))
end

function _methods_resolve(ex, roots, vars=())
    ex isa QuoteNode && return ex.value
    if ex isa Symbol
        for var in vars
            var.name === ex && return var
        end
        return haskey(roots, ex) ? roots[ex] : getglobal(Base, ex)
    end
    ex isa Expr || return ex
    if ex.head === :.
        return getglobal(_methods_resolve(ex.args[1], roots, vars)::Module, ex.args[2].value)
    elseif ex.head === :call
        return _methods_call(ex.args[1], ex.args[2:end], roots, vars)
    elseif ex.head === :tuple && any(a -> a isa Expr && a.head === :(=), ex.args)
        return NamedTuple{Tuple(a.args[1] for a in ex.args)}(
            Tuple(_methods_resolve(a.args[2], roots, vars) for a in ex.args))
    elseif ex.head === :where
        bound = TypeVar[]
        for spec in ex.args[2:end]
            push!(bound, _methods_typevar(spec, roots, (reverse(bound)..., vars...)))
        end
        body = _methods_resolve(ex.args[1], roots, (reverse(bound)..., vars...))
        return foldr(UnionAll, bound; init=body)
    end
    args = Any[_methods_resolve(a, roots, vars) for a in ex.args]
    ex.head === :curly ? Core.apply_type(args...) :
        ex.head === :tuple ? tuple(args...) : throw(ArgumentError("not a type: $ex"))
end

function _methods_call(f, args, roots, vars)
    if isempty(args)
        T = _methods_resolve(f, roots, vars)
        Base.issingletontype(T) || throw(ArgumentError("not one value: $f()"))
        return T.instance
    end
    x = only(args)
    f === :typeof && return typeof(_methods_resolve(x, roots, vars))
    f === :Char && return reinterpret(Char, x)
    N = _METHODS_NUMBERS[f]
    x isa Integer && N <: Integer ? x % N : N(x)
end

function _methods_typevar(spec, roots, vars)
    spec isa Symbol && return TypeVar(spec)
    bound(x) = _methods_resolve(x, roots, vars)
    spec isa Expr && spec.head === :<: && return TypeVar(spec.args[1], bound(spec.args[2]))
    spec isa Expr && spec.head === :>: && return TypeVar(spec.args[1], bound(spec.args[2]), Any)
    spec isa Expr && spec.head === :comparison && length(spec.args) == 5 &&
        spec.args[2] === spec.args[4] === :<: &&
        return TypeVar(spec.args[3], bound(spec.args[1]), bound(spec.args[5]))
    throw(ArgumentError("not a type variable: $spec"))
end

# The module each qualified name of a list starts at.
_methods_roots() = Dict{Symbol,Module}(nameof(m) => m for m in Base.loaded_modules_array())

# `:compiled`, `:refused` by Julia, or `:unresolved`: a name this build lacks, or
# a type it cannot form, is an ordinary outcome for a list recorded from other code.
function _methods_compile(ex, roots)
    T = try
        _methods_resolve(ex, roots)
    catch err
        err isa InterruptException && rethrow()
        return :unresolved
    end
    T isa Type && T <: Tuple || return :unresolved
    try
        precompile(T) ? :compiled : :refused
    catch err
        err isa InterruptException && rethrow()
        :refused
    end
end

# --- Closures ------------------------------------------------------------------

# The package being built, if any, and every loaded one that is not part of Julia.
function _methods_packages(pkg::Union{Module,Nothing}=nothing)
    packages = pkg === nothing ? Module[] : Module[pkg]
    for m in Base.loaded_modules_array()
        m === pkg && continue
        dir = pkgdir(m)
        dir === nothing || startswith(dir, Sys.STDLIB) || push!(packages, m)
    end
    packages
end

function _methods_submodules!(out, m::Module)
    push!(out, m)
    for n in names(m; all=true)
        isdefined(m, n) && !Base.isdeprecated(m, n) || continue
        v = getglobal(m, n)
        v isa Module && v !== m && parentmodule(v) === m && !(v in out) && _methods_submodules!(out, v)
    end
    out
end

# The file of a method relative to its package's directory `dir`.
function _methods_file(m::Method, dir)
    file, prefix = string(m.file), joinpath(dir, "")
    String(startswith(file, prefix) ? file[nextind(file, lastindex(prefix)):end] :
        something(match(r"[\\/](src[\\/].*)$", file), (; captures=[file])).captures[1])
end

# Calls `f` with each method of every loaded package.
function _methods_visit(f)
    for table in (:methodtable, :GlobalMethods)
        isdefined(Core, table) && return Base.visit(f, getglobal(Core, table))
    end
    tables = Base.IdSet{Any}([DataType.name.mt])
    for pkg in Base.loaded_modules_array(), mod in _methods_submodules!(Module[], pkg), name in names(mod; all=true)
        isdefined(mod, name) && !Base.isdeprecated(mod, name) || continue
        value = getglobal(mod, name)
        T = value isa Type ? Base.unwrap_unionall(value) : typeof(value)
        T isa DataType && isdefined(T.name, :mt) && push!(tables, T.name.mt)
    end
    foreach(mt -> Base.visit(f, mt), tables)
end

# Where the method of a numbered name is defined, with its file relative to the
# package so that two checkouts agree, and a hash of its code without numbers.
# The position orders closures; the code identifies one after an edit.
function _methods_site(mod::Module, name::Symbol, dir)
    value = getglobal(mod, name)
    T = value isa Type ? value : typeof(value)
    base = Base.unwrap_unionall(T)
    base isa DataType || return nothing
    fields = string(fieldnames(base))
    T <: Function ||
        return isconcretetype(base) || value isa Type ? _methods_site(mod, name, fields, "", 0, "") : nothing
    best = nothing
    for match in Base._methods_by_ftype(Tuple{T,Vararg{Any}}, -1, Base.get_world_counter())
        m = match.method
        self = Base.unwrap_unionall(Base.unwrap_unionall(m.sig).parameters[1])
        self isa DataType && self.name === base.name || continue
        best === nothing || (string(m.file), m.line) < (string(best.file), best.line) || continue
        best = m
    end
    best === nothing && return nothing
    code = isdefined(best, :source) ? Base.uncompressed_ast(best) : nothing
    _methods_site(mod, name, fields, _methods_file(best, dir), Int(best.line),
        code === nothing ? "" : string((best.nargs, code.slotnames, code.code)))
end

# Not a closure in the method above: one that captured `base` would have a type
# of its own for every name, and Julia 1.12 would compile it for each.
_methods_site(mod::Module, name::Symbol, fields::String, file::String, line::Int, code::String) =
    (; mod=join(fullname(mod), '.'), name=String(name), file, line,
        shape=bytes2hex(SHA.sha256(replace(string(name, fields, code), _METHODS_NUMBER => "#")))[1:16])

function _methods_sites(packages)
    sites = _MethodSite[]
    for pkg in packages
        dir = something(pkgdir(pkg), "")
        for mod in _methods_submodules!(Module[], pkg), name in names(mod; all=true)
            occursin(_METHODS_NUMBER, String(name)) && isdefined(mod, name) || continue
            site = _methods_site(mod, name, dir)
            site === nothing || push!(sites, site)
        end
    end
    sites
end

_methods_order(site) = (site.line, [parse(Int, m.match[2:end]) for m in eachmatch(_METHODS_NUMBER, site.name)],
    site.name)

# For pure insertions or deletions the shorter list is a subsequence. Match
# it greedily, even if an insertion repeats a shape from later in the file.
function _methods_subsequence!(pairs, old, new, lo, hi_old, hi_new)
    hi_old == hi_new && return false  # the unequal ends preclude a match
    before = length(pairs)
    inserting = hi_old < hi_new
    shorter, longer = inserting ? (old, new) : (new, old)
    j = lo - 1
    for i in lo:min(hi_old, hi_new)
        j = findnext(isequal(shorter[i]), longer, j + 1)
        if j === nothing || j > max(hi_old, hi_new)
            resize!(pairs, before)
            return false
        end
        push!(pairs, inserting ? i => j : j => i)
    end
    true
end

# For mixed edits match occurrences of each shape in source order. Among those pairs
# keep a longest increasing sequence of new positions, so no matches cross.
# Even a file full of identical closures gives only one candidate per site.
# This takes linear space and at most O(n log n) time for the two lists.
function _methods_anchors!(pairs, old, new, lo, hi_old, hi_new)
    positions = Dict{eltype(new),Vector{Int}}()
    for j in hi_new:-1:lo
        push!(get!(Vector{Int}, positions, new[j]), j)
    end
    # tails[k] ends a chain of k matches as early in the new file as possible.
    # Remember its predecessor before a later candidate can replace that tail.
    tails = Pair{Int,Int}[]
    previous = Vector{Pair{Int,Int}}(undef, hi_old - lo + 1)
    for i in lo:hi_old
        js = get(positions, old[i], nothing)
        (js === nothing || isempty(js)) && continue
        candidate = i => pop!(js)
        k = searchsortedfirst(tails, candidate; by=last)
        k > 1 && (previous[i - lo + 1] = tails[k - 1])
        k > length(tails) ? push!(tails, candidate) : (tails[k] = candidate)
    end
    isempty(tails) && return
    offset = length(pairs)
    resize!(pairs, offset + length(tails))
    pair = last(tails)
    for k in length(tails):-1:1
        pairs[offset + k] = pair
        k > 1 && (pair = previous[first(pair) - lo + 1])
    end
end

# Strip unchanged ends before numbering repeated shapes. In a gap with as
# many entries on both sides, pair closures edited in place in source order.
function _methods_align(old, new)
    pairs = Pair{Int,Int}[]
    lo, hi_old, hi_new = 1, length(old), length(new)
    while lo <= min(hi_old, hi_new) && old[lo] == new[lo]
        push!(pairs, lo => lo)
        lo += 1
    end
    while hi_old >= lo && hi_new >= lo && old[hi_old] == new[hi_new]
        hi_old -= 1
        hi_new -= 1
    end
    if lo <= min(hi_old, hi_new) && !_methods_subsequence!(pairs, old, new, lo, hi_old, hi_new)
        _methods_anchors!(pairs, old, new, lo, hi_old, hi_new)
    end
    for k in 1:(length(old) - hi_old)
        push!(pairs, hi_old + k => hi_new + k)
    end
    length(pairs) == min(length(old), length(new)) && return pairs
    # Fill equal-sized gaps after the anchors without copying the whole list.
    n = length(pairs)
    a = b = 0
    for p in 1:n+1
        i, j = p <= n ? pairs[p] : length(old) + 1 => length(new) + 1
        i - a == j - b && append!(pairs, (a + k => b + k for k in 1:i-a-1))
        a, b = i, j
    end
    pairs
end

function _methods_by_file(sites)
    files = Dict{Tuple{String,String},Vector{_MethodSite}}()
    for s in sites
        push!(get!(() -> _MethodSite[], files, (s.mod, s.file)), s)
    end
    foreach(v -> sort!(v; by=_methods_order), values(files))
    files
end

# (module, old name) => this build's name of the same closure, or `nothing` when
# it is gone: its old name may belong to other code now.
function _methods_names(old, new)
    names = Dict{Tuple{String,String},Union{Nothing,String}}((s.mod, s.name) => nothing for s in old)
    current = _methods_by_file(new)
    for (key, before) in _methods_by_file(old)
        after = get(current, key, nothing)
        after === nothing && continue
        for (i, j) in _methods_align([s.shape for s in before], [s.shape for s in after])
            names[(before[i].mod, before[i].name)] = after[j].name
        end
    end
    names
end

# --- The stored list -------------------------------------------------------------

_methods_site_line(s) = join((_METHODS_CLOSURE, s.mod, s.name, s.file, s.line, s.shape), '\t')

# Closures come first, so a list that was cut off loses statements and never the
# positions that say what a remaining statement means.
function _methods_write(statements, sites)
    io = IOBuffer()
    println(io, _METHODS_HEADER)
    named = Set{Tuple{String,String}}()
    for s in statements
        _methods_map_names((mod, name) -> (push!(named, (mod, name)); name), _methods_statement(s))
    end
    # A closure is found again by its place among its file's closures.
    files = Set((s.mod, s.file) for s in sites if (s.mod, s.name) in named)
    for s in sites
        (s.mod, s.file) in files && println(io, _methods_site_line(s))
    end
    foreach(s -> println(io, s), statements)
    String(take!(io))
end

function _methods_read(text)
    statements = String[]
    sites = _MethodSite[]
    for line in eachsplit(text, '\n')
        line = strip(line)
        if startswith(line, '#')
            cells = split(line, '\t')
            number = length(cells) == 6 && cells[1] == _METHODS_CLOSURE ? tryparse(Int, cells[5]) : nothing
            number === nothing || push!(sites, (; mod=String(cells[2]), name=String(cells[3]),
                file=String(cells[4]), line=number, shape=String(cells[6])))
        elseif !isempty(line)
            push!(statements, line)
        end
    end
    (; statements, sites)
end

# The statements of the list `text` in the names of the build whose closures are
# `now`, each once, with the number it has among the list's statements. `gone`
# counts those of a closure it lacks, `rejected` the lines that are no statement.
function _methods_translate(text, now)
    (; statements, sites) = _methods_read(text)
    names = _methods_names(sites, now)
    listed = Set(s.mod for s in sites)
    translated = @NamedTuple{ex::Any, text::String, renamed::Bool, index::Int}[]
    seen = Set{String}()
    gone = rejected = 0
    for (index, line) in enumerate(statements)
        ex = _methods_statement(line)
        if ex === nothing
            rejected += 1
            continue
        end
        moved = lost = false
        ex = _methods_map_names(ex) do mod, name
            mod in listed && occursin(_METHODS_NUMBER, name) || return name
            new = get(names, (mod, name), nothing)
            new === nothing && (lost = true; return name)
            moved |= new != name
            new
        end
        if lost
            gone += 1
            continue
        end
        s = _methods_text(ex)
        s in seen && continue
        push!(seen, s)
        push!(translated, (; ex, text=s, renamed=moved, index))
    end
    (; statements=translated, gone, rejected)
end

# Compile the list `text` in the process that builds `pkg`.
function _methods_build(pkg::Module, text; packages=_methods_packages(pkg))
    now = _methods_sites(packages)
    (; statements, gone, rejected) = _methods_translate(text, now)
    roots = _methods_roots()
    roots[nameof(pkg)] = pkg
    compiled = String[]
    skipped = String[]
    renamed = 0
    for s in statements
        if _methods_compile(s.ex, roots) === :compiled
            push!(compiled, s.text)
            renamed += s.renamed
        else
            push!(skipped, s.text)
        end
    end
    _ServiceMethods(isempty(text) ? "" : bytes2hex(SHA.sha256(text)), compiled, skipped, now,
        (; compiled=length(compiled), renamed, skipped=length(skipped) + gone, rejected))
end

# The list a replacement should be built from: what this process's image
# compiled, what the process `inherited` from the one it replaced (in the names of
# its own image), and what it compiled since according to its `trace`.
# `changed` is false when the image was already built from all of it. The first
# `start` bytes of the trace are not the service's.
function _methods_answer(methods::_ServiceMethods, trace; start=0, inherited=String[])
    known = Set(methods.compiled)
    failed = Set(methods.skipped)
    numbered = Set((s.mod, s.name) for s in methods.sites)
    packages = Set(s.mod for s in methods.sites)
    recorded = filter(!in(known), inherited)
    union!(known, recorded)
    changed = any(!in(failed), recorded)
    for line in (isfile(trace) ? open(io -> readlines(seek(io, start)), trace) : ())
        ex = _methods_statement(line)
        ex === nothing && continue
        # The entry script's own functions, and names made while the process
        # ran, do not exist in a build.
        buildable = true
        _methods_map_names(ex) do mod, name
            first(eachsplit(mod, '.')) == "Main" && (buildable = false)
            mod in packages && occursin(_METHODS_NUMBER, name) && !((mod, name) in numbered) &&
                (buildable = false)
            name
        end
        buildable || continue
        s = _methods_text(ex)
        s in known && continue
        push!(known, s)
        push!(recorded, s)
        changed |= !(s in failed)
    end
    (; changed, source=methods.source, statements=length(methods.compiled) + length(recorded),
        list=_methods_write([methods.compiled; recorded], methods.sites))
end
