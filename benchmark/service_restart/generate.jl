# Generate KB-shaped HTMXObjects service-slice packages of a chosen size.
#
#   julia --startup-file=no generate.jl OUTDIR [--core LINES] [--slice NAME=LINES]...
#
# Writes OUTDIR/SharedCore (a shared-core package) and one package per
# `--slice`, each depending on SharedCore, HTMXObjects, HTTP, JSON and Dates.
# Output is deterministic for the same arguments. The code imitates the
# KnowledgeBase's route code (see README.md for the measured ratios it
# follows): `@htmx` bundles of about 20 routes mounted with `@include`, every
# route delegating to a page function, pages composing sections, sections
# composing table/group/card/form/stats renderers, and those calling small
# leaf helpers (badges, summaries, text-to-HTML, timestamps, JSON metadata,
# validation, grouping, filtering), with KB-like comment density. Every helper
# is reachable from some route, so a full request workload compiles all of it.
#
# The one-line edit the benchmark makes lives in `src/marker.jl`
# (`probe_marker() = "rev-0"`), and `src/workload.jl` holds the precompile
# workload level (`const WORKLOAD = :none | :routes | :requests`).

using UUIDs

const NAMESPACE = UUID("6f0c51a1-1f8e-4c8e-9a3e-2d1b9b0f3a77")

mutable struct Rng
    s::UInt64
end
next!(r::Rng) = (r.s ⊻= r.s << 13; r.s ⊻= r.s >> 7; r.s ⊻= r.s << 17; r.s)
pick(r::Rng, xs) = xs[1 + Int(next!(r) % UInt64(length(xs)))]
roll(r::Rng, n::Integer) = 1 + Int(next!(r) % UInt64(n))

const WORDS = split("""
the row page agent queue lane landing route answer reader table column state
service request response launch build image cache worker owner resource token
compute host fleet decision todo brief primer snag inbox message branch commit
review status score update title summary detail section group filter search
form field value check error warning default label badge link view panel list
when after before since until every each one only never always first last
shows keeps reads writes opens closes starts stops waits answers counts sorts
because so that while unless except also still already again here there
""")
const STATUSES = ["open", "in-progress", "done", "dropped", "blocked", "archived", "parked"]
const KINDS = ["decisions", "todos", "briefs", "primers", "snags", "agents", "hosts",
    "runs", "landings", "messages", "skills", "repos", "jobs", "sessions", "reviews"]

function prose(r::Rng, nwords)
    words = [pick(r, WORDS) for _ in 1:nwords]
    s = join(words, " ")
    uppercasefirst(s) * "."
end

function comment_block(r::Rng, nlines; indent="")
    io = IOBuffer()
    for _ in 1:nlines
        println(io, indent, "# ", prose(r, 9 + roll(r, 5)))
    end
    String(take!(io))
end

fill_template(t, pairs...) = foldl((s, p) -> replace(s, p), pairs; init=t)

# ── leaf helpers ───────────────────────────────────────────────────────────
const LEAF_KINDS = (:badge, :summary, :text, :when, :parse, :check, :group, :filter)

const LEAF_TEMPLATES = Dict(
:badge => raw"""
function @NAME@(status::AbstractString)
    s = lowercase(strip(status))
    cls = s == "@S1@" ? "kb-badge ok" :
          s == "@S2@" ? "kb-badge warn" :
          s in ("@S3@", "@S4@") ? "kb-badge muted" :
          startswith(s, "in") ? "kb-badge active" : "kb-badge @CLS@"
    label = isempty(s) ? "unknown" : uppercasefirst(replace(s, "-" => " "))
    h.span(class=cls, title="Status: " * label)(label)
end
""",
:summary => raw"""
function @NAME@(rows::Vector{Dict{String,Any}})
    counts = Dict{String,Int}()
    total = 0.0
    newest = ""
    for r in rows
        s = string(get(r, "status", "@S1@"))
        counts[s] = get(counts, s, 0) + 1
        total += Float64(get(r, "score", 0))
        u = string(get(r, "updated", ""))
        u > newest && (newest = u)
    end
    avg = isempty(rows) ? 0.0 : total / length(rows)
    (; counts, total, avg=round(avg; digits=@D@), newest, n=length(rows))
end
""",
:text => raw"""
function @NAME@(body::AbstractString)
    out = Any[]
    for para in split(body, "\n\n"; keepempty=false)
        para = strip(para)
        if startswith(para, "# ")
            push!(out, h.h@H@(String(para[3:end])))
        elseif startswith(para, "- ")
            items = [h.li(String(strip(l[3:end]))) for l in split(para, '\n') if startswith(l, "- ")]
            push!(out, h.ul(items))
        else
            parts = Any[]
            pos = 1
            for m in eachmatch(r"\[([^\]]+)\]\(([^)]+)\)", para)
                m.offset > pos && push!(parts, String(para[pos:prevind(para, m.offset)]))
                push!(parts, h.a(href=String(m.captures[2]), class="@CLS@")(String(m.captures[1])))
                pos = m.offset + ncodeunits(m.match)
            end
            pos <= ncodeunits(para) && push!(parts, String(para[pos:end]))
            push!(out, h.p(parts))
        end
    end
    out
end
""",
:when => raw"""
function @NAME@(stamp::AbstractString; now::DateTime=DateTime(2026, 12, 14, 12))
    t = tryparse(DateTime, first(stamp, 19), dateformat"yyyy-mm-ddTHH:MM:SS")
    t === nothing && return isempty(stamp) ? "@NEVER@" : String(stamp)
    secs = round(Int, Dates.value(now - t) / 1000)
    secs < @A@ ? "just now" :
    secs < 3600 ? string(secs ÷ 60, " min ago") :
    secs < 86400 ? string(secs ÷ 3600, " h ago") :
    Dates.format(t, dateformat"d u yyyy")
end
""",
:parse => raw"""
function @NAME@(raw::AbstractString)
    out = Dict{String,Any}("ok" => false, "source" => "@CLS@")
    isempty(strip(raw)) && return out
    parsed = try
        JSON.parse(raw)
    catch err
        out["error"] = sprint(showerror, err)
        return out
    end
    parsed isa AbstractDict || return out
    out["ok"] = true
    out["owner"] = string(get(parsed, "owner", ""))
    w = tryparse(Float64, string(get(parsed, "weight", "0")))
    out["weight"] = w === nothing ? 0.0 : w * @D@
    tags = get(parsed, "tags", Any[])
    out["tags"] = String[string(t) for t in (tags isa AbstractVector ? tags : Any[])]
    out
end
""",
:check => raw"""
function @NAME@(field::AbstractString, value::AbstractString)
    v = strip(value)
    if field == "title"
        isempty(v) && throw(ArgumentError("a title is required"))
        length(v) > @A@ && throw(ArgumentError("title longer than @A@ characters"))
    elseif field == "status"
        v in ("open", "in-progress", "done", "dropped", "@S1@") ||
            throw(ArgumentError("unknown status " * repr(v)))
    elseif field == "score"
        tryparse(Int, v) === nothing && throw(ArgumentError("score must be an integer"))
    elseif field == "owner"
        occursin(r"^[A-Za-z][A-Za-z0-9:._-]*$", v) || throw(ArgumentError("bad owner id " * repr(v)))
    end
    String(v)
end
""",
:group => raw"""
function @NAME@(rows::Vector{Dict{String,Any}}, key::AbstractString)
    groups = Dict{String,Vector{Dict{String,Any}}}()
    for r in rows
        push!(get!(Vector{Dict{String,Any}}, groups, string(get(r, key, "@NEVER@"))), r)
    end
    order = sort!(collect(keys(groups)); by=k -> (-length(groups[k]), k))
    [(; key=k, rows=groups[k], n=length(groups[k])) for k in order]
end
""",
:filter => raw"""
function @NAME@(rows::Vector{Dict{String,Any}}, q::AbstractString, limit::Integer)
    needle = lowercase(strip(q))
    picked = Dict{String,Any}[]
    for r in rows
        if isempty(needle) || occursin(needle, lowercase(string(get(r, "title", "")))) ||
                any(t -> occursin(needle, lowercase(string(t))), get(r, "tags", String[]))
            push!(picked, r)
        end
    end
    sort!(picked; by=r -> (-Int(get(r, "score", 0)), string(get(r, "id", ""))))
    length(picked) > limit ? picked[1:limit] : picked
end
""")

function leaf_code(r::Rng, kind::Symbol, name)
    fill_template(LEAF_TEMPLATES[kind],
        "@NAME@" => name, "@S1@" => pick(r, STATUSES), "@S2@" => pick(r, STATUSES),
        "@S3@" => pick(r, STATUSES), "@S4@" => pick(r, STATUSES),
        "@CLS@" => "kb-" * pick(r, WORDS), "@D@" => string(roll(r, 3)),
        "@H@" => string(3 + roll(r, 3)), "@NEVER@" => pick(r, ["never", "(none)", "unknown", "-"]),
        "@A@" => string(50 + 10roll(r, 20)))
end

# ── composites: renderers over rows ────────────────────────────────────────
const COMPOSITE_KINDS = (:table, :groups, :card, :form, :stats, :dashboard, :timeline)

const COMPOSITE_TEMPLATES = Dict(
:table => raw"""
function @NAME@(ctx, rows::Vector{Dict{String,Any}}; q::AbstractString="", limit::Int=50)
    picked = @FILTER@(rows, q, limit)
    head = h.thead(h.tr(h.th("Title"), h.th("Status"), h.th("Score"), h.th("@COL@")))
    body = h.tbody([h.tr(class=get(r, "status", "") == "archived" ? "dim" : "")(
        h.td(h.a(href="@BASE@/item/" * string(get(r, "id", "")))(string(get(r, "title", "")))),
        h.td(@BADGE@(string(get(r, "status", "")))),
        h.td(class="num")(SharedCore.core_number(get(r, "score", 0))),
        h.td(@WHEN@(string(get(r, "updated", "")))),
    ) for r in picked])
    h.table(class="kb-table @CLS@")(head, body)
end
""",
:groups => raw"""
function @NAME@(ctx, rows::Vector{Dict{String,Any}}; q::AbstractString="", limit::Int=50)
    groups = @GROUP@(rows, "@KEY@")
    stats = @SUMMARY@(rows)
    blocks = map(groups) do g
        h.details(class="kb-group @CLS@")(
            h.summary(@BADGE@(g.key), " ", string(g.n)),
            h.ul([h.li(string(get(r, "title", ""))) for r in Iterators.take(g.rows, limit)]))
    end
    h.div(class="kb-groups")(
        h.p(class="kb-muted")(string(stats.n, " rows, average score ", stats.avg,
                                     ", newest ", stats.newest)),
        h.div(blocks))
end
""",
:card => raw"""
function @NAME@(ctx, rows::Vector{Dict{String,Any}}; q::AbstractString="", limit::Int=50)
    picked = @FILTER@(rows, q, 1)
    isempty(picked) && return h.p(h.em("Nothing matches " * repr(String(q)) * "."))
    r = first(picked)
    meta = @PARSE@(string(get(r, "meta", "")))
    tags = get(meta, "tags", String[])
    h.article(class="kb-card @CLS@")(
        h.header(h.strong(string(get(r, "title", ""))), " ", @BADGE@(string(get(r, "status", "")))),
        h.div(@TEXT@(string(get(r, "body", "")))),
        h.footer("Owner: ", string(get(meta, "owner", "?")), " · weight ",
                 string(get(meta, "weight", 0.0)), " · ", join(tags, ", ")))
end
""",
:form => raw"""
function @NAME@(ctx, rows::Vector{Dict{String,Any}}; q::AbstractString="", limit::Int=50)
    fields = ["title", "status", "score", "owner"]
    defaults = isempty(rows) ? Dict{String,Any}() : first(rows)
    inputs = map(fields) do f
        v = string(get(defaults, f, ""))
        msg = try
            @CHECK@(f, v)
            ""
        catch err
            err isa ArgumentError ? err.msg : rethrow()
        end
        h.label(uppercasefirst(f),
            h.input(type=f == "score" ? "number" : "text", name=f, value=v),
            isempty(msg) ? "" : h.small(class="kb-error")(msg))
    end
    h.form(class="kb-form @CLS@", hx_post="@POST@", hx_swap="outerHTML")(
        h.div(inputs), h.button(type="submit")("@LABEL@"))
end
""",
:dashboard => raw"""
function @NAME@(ctx, rows::Vector{Dict{String,Any}}; q::AbstractString="", limit::Int=50)
    picked = @FILTER@(rows, q, limit)
    by_owner = Dict{String,Vector{Dict{String,Any}}}()
    late = Dict{String,Any}[]
    best = nothing
    for r in picked
        owner = string(get(r, "owner", "unassigned"))
        push!(get!(Vector{Dict{String,Any}}, by_owner, owner), r)
        st = string(get(r, "status", ""))
        if st in ("@S1@", "blocked") && string(get(r, "updated", "")) < "2026-11-@DAY@"
            push!(late, r)
        end
        score = Int(get(r, "score", 0))
        if best === nothing || score > Int(get(best, "score", 0))
            best = r
        end
    end
    owners = sort!(collect(keys(by_owner)); by=o -> (-length(by_owner[o]), o))
    share(o) = isempty(picked) ? 0.0 : round(100 * length(by_owner[o]) / length(picked); digits=1)
    owner_rows = map(owners) do o
        mine = by_owner[o]
        open_n = count(r -> get(r, "status", "") != "done", mine)
        h.tr(h.td(h.a(href="@BASE@/owner/" * o)(o)), h.td(class="num")(string(length(mine))),
             h.td(class="num")(string(open_n)), h.td(class="num")(string(share(o), " %")),
             h.td(@BADGE@(open_n == 0 ? "done" : open_n > @A@ ? "blocked" : "in-progress")))
    end
    alerts = isempty(late) ? h.p(class="kb-muted")("Nothing overdue.") :
        h.ul(class="kb-alerts @CLS@")([h.li(string(get(r, "title", "")), " — ",
            @WHEN@(string(get(r, "updated", ""))), " (", string(get(r, "owner", "?")), ")")
            for r in Iterators.take(late, 10)])
    highlight = best === nothing ? "" : h.p("Highest score: ", h.strong(string(get(best, "title", ""))),
        " with ", SharedCore.core_number(get(best, "score", 0)))
    h.div(class="kb-dashboard")(
        h.h4("@LABEL@ (", string(length(picked)), ")"),
        highlight,
        h.table(class="kb-table")(h.thead(h.tr(h.th("Owner"), h.th("Rows"), h.th("Open"),
                                               h.th("Share"), h.th("State"))),
                                  h.tbody(owner_rows)),
        h.h5("Overdue"), alerts)
end
""",
:timeline => raw"""
function @NAME@(ctx, rows::Vector{Dict{String,Any}}; q::AbstractString="", limit::Int=50)
    days = Dict{Date,Vector{Dict{String,Any}}}()
    undated = 0
    for r in rows
        t = tryparse(DateTime, first(string(get(r, "updated", "")), 19), dateformat"yyyy-mm-ddTHH:MM:SS")
        if t === nothing
            undated += 1
            continue
        end
        push!(get!(Vector{Dict{String,Any}}, days, Date(t)), r)
    end
    order = sort!(collect(keys(days)); rev=true)
    length(order) > limit && resize!(order, limit)
    entries = Any[]
    previous = nothing
    for d in order
        gap = previous === nothing ? 0 : Dates.value(previous - d)
        gap > @GAP@ && push!(entries, h.li(class="kb-gap")(string(gap, " quiet days")))
        items = sort(days[d]; by=r -> string(get(r, "updated", "")), rev=true)
        push!(entries, h.li(
            h.strong(Dates.format(d, dateformat"e d u")), " ",
            h.small(string(length(items), length(items) == 1 ? " change" : " changes")),
            h.ul([h.li(@BADGE@(string(get(r, "status", ""))), " ",
                       h.a(href="@BASE@/item/" * string(get(r, "id", "")))(string(get(r, "title", ""))))
                  for r in items])))
        previous = d
    end
    h.section(class="kb-timeline @CLS@")(
        h.h5("@LABEL@"),
        isempty(entries) ? h.p(class="kb-muted")("No dated changes.") : h.ol(entries),
        undated > 0 ? h.p(class="kb-muted")(string(undated, " undated rows")) : "")
end
""",
:stats => raw"""
function @NAME@(ctx, rows::Vector{Dict{String,Any}}; q::AbstractString="", limit::Int=50)
    s = @SUMMARY@(rows)
    cells = [h.div(class="kb-stat")(h.strong(string(v)), h.small(k))
             for (k, v) in sort!(collect(s.counts); by=last, rev=true)]
    h.section(class="kb-stats @CLS@")(
        h.h5("@LABEL@"), h.div(class="grid")(cells),
        h.p("Total ", SharedCore.core_number(s.total), " over ", string(s.n), " rows"),
        @CORE@(ctx, rows; limit=min(limit, @A@)))
end
""")

# ── sections and pages ─────────────────────────────────────────────────────
const SECTION_TEMPLATE = raw"""
function @NAME@(ctx, kind::AbstractString; q::AbstractString="", limit::Int=50)
    rows = SharedCore.core_rows(kind, @N@)
    parts = Any[h.header(h.h3("@TITLE@"), h.small(SharedCore.core_when(string(get(first(rows), "updated", "")))))]
    try
@CALLS@    catch err
        push!(parts, h.p(class="kb-error")("This section failed: ", sprint(showerror, err)))
    end
    h.section(id="@ID@", class="kb-section")(parts)
end
"""

const PAGE_TEMPLATE = raw"""
function @NAME@(ctx; q::AbstractString="", limit::Int=50, view::AbstractString="table")
    limit = clamp(limit, 1, 500)
    q = strip(q)
    view in ("table", "full", "compact", "summary") ||
        throw(ArgumentError("unknown view " * repr(view) * "; use table, full, compact or summary"))
    main = Any[SharedCore.core_nav("@TITLE@", "@BASE@")]
    if !isempty(q)
        push!(main, h.p(class="kb-muted")("Showing rows matching ", h.code(q), " · ",
            h.a(href="@BASE@")("clear")))
    end
    if view == "summary"
        push!(main, @SEC1@(ctx, "@K1@"; q, limit=min(limit, 10)))
    elseif view == "compact"
        push!(main, @SEC3@(ctx, "@K3@"; q, limit=min(limit, 20)))
    else
        push!(main, @SEC1@(ctx, "@K1@"; q, limit))
        view == "full" && push!(main, @SEC2@(ctx, "@K2@"; q, limit))
        push!(main, @SEC3@(ctx, "@K3@"; q, limit))
    end
    tabs = [h.a(href="@BASE@?view=" * v, class=v == view ? "kb-tab active" : "kb-tab")(uppercasefirst(v))
            for v in ("table", "full", "compact", "summary")]
    h.div(class="kb-page", id="@ID@")(h.nav(class="kb-tabs")(tabs), main)
end
"""

struct Unit
    name::String
    kind::Symbol
    code::String
    lines::Int
end

mutable struct Pkg
    prefix::String
    rng::Rng
    leaves::Dict{Symbol,Vector{String}}
    composites::Vector{String}
    sections::Vector{String}
    units::Vector{Unit}
    count::Int
    core_composites::Vector{String}
    base::String
end
Pkg(prefix, seed, core_composites=String[]) = Pkg(prefix, Rng(seed),
    Dict(k => String[] for k in LEAF_KINDS), String[], String[], Unit[], 0, core_composites, "")

nlines(s) = count(==('\n'), s)
fresh_name!(p::Pkg, tag) = (p.count += 1; string(p.prefix, tag, lpad(p.count, 5, '0')))
total_lines(p::Pkg) = sum(u.lines for u in p.units; init=0)

function add_unit!(p::Pkg, name, kind, code)
    r = p.rng
    nc = max(2, round(Int, 0.42 * nlines(code)) + roll(r, 3) - 2)
    full = comment_block(r, nc) * code * "\n"
    push!(p.units, Unit(name, kind, full, nlines(full)))
    name
end

# Helpers are created on demand by their first caller (or reused from the pool
# with the given probability), so every generated function is reachable from
# some route and a full request workload compiles all of them.
const NEW_LEAF = 85
const NEW_COMPOSITE = 70
const NEW_SECTION = 70

function use_leaf!(p::Pkg, kind)
    xs = p.leaves[kind]
    (isempty(xs) || roll(p.rng, 100) <= NEW_LEAF) || return pick(p.rng, xs)
    name = fresh_name!(p, "_" * string(kind))
    push!(xs, name)
    add_unit!(p, name, :leaf, leaf_code(p.rng, kind, name))
end

function use_composite!(p::Pkg)
    (isempty(p.composites) || roll(p.rng, 100) <= NEW_COMPOSITE) || return pick(p.rng, p.composites)
    r = p.rng
    kind = pick(r, COMPOSITE_KINDS)
    name = fresh_name!(p, "_" * string(kind))
    base = p.base
    code = fill_template(COMPOSITE_TEMPLATES[kind],
        "@NAME@" => name, "@FILTER@" => kind in (:table, :card, :dashboard) ? use_leaf!(p, :filter) : "",
        "@BADGE@" => kind in (:table, :groups, :card, :dashboard, :timeline) ? use_leaf!(p, :badge) : "",
        "@S1@" => pick(r, STATUSES), "@DAY@" => lpad(roll(r, 28), 2, '0'), "@GAP@" => string(roll(r, 5)),
        "@WHEN@" => kind in (:table, :dashboard) ? use_leaf!(p, :when) : "",
        "@GROUP@" => kind === :groups ? use_leaf!(p, :group) : "",
        "@SUMMARY@" => kind in (:groups, :stats) ? use_leaf!(p, :summary) : "",
        "@PARSE@" => kind === :card ? use_leaf!(p, :parse) : "",
        "@TEXT@" => kind === :card ? use_leaf!(p, :text) : "",
        "@CHECK@" => kind === :form ? use_leaf!(p, :check) : "",
        "@CORE@" => isempty(p.core_composites) ? "SharedCore.core_empty" : pick(r, p.core_composites),
        "@COL@" => uppercasefirst(pick(r, WORDS)), "@KEY@" => pick(r, ["status", "owner", "kind"]),
        "@BASE@" => base, "@POST@" => base * "/save", "@LABEL@" => uppercasefirst(pick(r, WORDS)),
        "@CLS@" => "kb-" * pick(r, WORDS), "@A@" => string(5 + roll(r, 20)))
    push!(p.composites, name)
    add_unit!(p, name, :composite, code)
end

function use_section!(p::Pkg)
    (isempty(p.sections) || roll(p.rng, 100) <= NEW_SECTION) || return pick(p.rng, p.sections)
    r = p.rng
    name = fresh_name!(p, "_section")
    ncalls = 2 + roll(r, 4)
    calls = join(["        push!(parts, $(use_composite!(p))(ctx, rows; q, limit))\n" for _ in 1:ncalls])
    code = fill_template(SECTION_TEMPLATE, "@NAME@" => name, "@N@" => string(20 + 5roll(r, 8)),
        "@TITLE@" => prose(r, 3), "@CALLS@" => calls, "@ID@" => "sec-" * name[2:end])
    push!(p.sections, name)
    add_unit!(p, name, :section, code)
end

function new_page!(p::Pkg, base)
    r = p.rng
    p.base = base
    name = fresh_name!(p, "_page")
    code = fill_template(PAGE_TEMPLATE, "@NAME@" => name, "@TITLE@" => prose(r, 4), "@BASE@" => base,
        "@SEC1@" => use_section!(p), "@SEC2@" => use_section!(p), "@SEC3@" => use_section!(p),
        "@K1@" => pick(r, KINDS), "@K2@" => pick(r, KINDS), "@K3@" => pick(r, KINDS),
        "@ID@" => "page-" * name[2:end])
    add_unit!(p, name, :page, code)
end

# ── files ──────────────────────────────────────────────────────────────────
function write_units(dir, p::Pkg; per_file=1700)
    files = String[]
    io = IOBuffer()
    n = 0
    k = 0
    flush!() = if n > 0
        k += 1
        fname = "helpers_$(lpad(k, 3, '0')).jl"
        write(joinpath(dir, fname), take!(io))
        push!(files, fname)
        n = 0
    end
    for u in p.units
        print(io, u.code)
        n += u.lines
        n >= per_file && flush!()
    end
    flush!()
    files
end

function project_toml(name, deps)
    io = IOBuffer()
    println(io, "name = \"$name\"")
    println(io, "uuid = \"$(uuid5(NAMESPACE, name))\"")
    println(io, "version = \"0.1.0\"\n\n[deps]")
    for (d, u) in sort(collect(deps))
        println(io, "$d = \"$u\"")
    end
    String(take!(io))
end

const DEP_UUIDS = Dict(
    "HTMXObjects" => "b12ef442-5798-4353-80f3-9562b03a0cb6",
    "HTTP" => "cd3eb016-35fb-5094-929b-558a96fad6f3",
    "JSON" => "682c06a0-de6a-54ab-a142-c8b1cf79cde6",
    "Dates" => "ade2ca70-3891-5945-98fb-dc099432e06a",
    "PrecompileTools" => "aea7be01-6a6a-4083-8856-8a6e6704d82a")

route_doc(r) = "    \"$(prose(r, 8))\"\n"

function bundle_code(p::Pkg, bname, base, pages; posts_every=3, json_every=5, detail_every=7)
    r = p.rng
    io = IOBuffer()
    gets = String[]
    posts = String[]
    print(io, comment_block(r, 4))
    println(io, "@htmx struct $bname")
    for (i, page) in enumerate(pages)
        rn = "r" * lpad(i, 3, '0')
        print(io, comment_block(r, 1 + roll(r, 3); indent="    "))
        print(io, route_doc(r))
        if i % posts_every == 0
            println(io, "    @post $(rn)(; title::String=\"\", status::String=\"open\", score::Int=0) = begin")
            println(io, "        $(use_leaf!(p, :check))(\"title\", title)")
            println(io, "        $(use_leaf!(p, :check))(\"status\", status)")
            println(io, "        SharedCore.core_note!(\"$base/$rn\", title, status, score)")
            println(io, "        $(page)(__self__; q=title)")
            println(io, "    end")
            push!(posts, "$base/$rn")
        elseif i % json_every == 0
            println(io, "    @get $(rn)(; kind::String=\"$(pick(r, KINDS))\", limit::Int=20) = begin")
            println(io, "        rows = SharedCore.core_rows(kind, limit)")
            println(io, "        JSONResponse((; kind, summary=$(use_leaf!(p, :summary))(rows),")
            println(io, "            groups=[(; g.key, g.n) for g in $(use_leaf!(p, :group))(rows, \"status\")]))")
            println(io, "    end")
            push!(gets, "$base/$rn")
        elseif i % detail_every == 0
            println(io, "    @get $(rn)(id::String; view::String=\"table\") = $(page)(__self__; q=id, view)")
            push!(gets, "$base/$rn/item-1")
        else
            println(io, "    @get $(rn)(; q::String=\"\", limit::Int=50, view::String=\"table\") = $(page)(__self__; q, limit, view)")
            push!(gets, "$base/$rn")
        end
    end
    println(io, "end\n")
    (; code=String(take!(io)), gets, posts)
end

function generate_core(outdir, lines; seed=0x9e3779b97f4a7c15)
    dir = joinpath(outdir, "SharedCore")
    src = joinpath(dir, "src")
    mkpath(src)
    p = Pkg("core", seed)
    base_lines = 260 # the fixed part below
    bundles = String[]
    gets = String[]
    posts = String[]
    pages = String[]
    while total_lines(p) + base_lines + 9 * length(pages) < lines
        push!(pages, new_page!(p, "/core/c" * lpad(length(pages) ÷ 20 + 1, 2, '0')))
    end
    composites = copy(p.composites)
    nb = cld(length(pages), 20)
    for b in 1:nb
        chunk = pages[(b - 1) * 20 + 1:min(b * 20, length(pages))]
        bname = "CoreRoutes" * lpad(b, 2, '0')
        bc = bundle_code(p, bname, "/core/c$(lpad(b, 2, '0'))", chunk)
        push!(bundles, bc.code)
        append!(gets, bc.gets)
        append!(posts, bc.posts)
    end
    files = write_units(src, p)
    write(joinpath(src, "routes.jl"), join(bundles) *
        "@htmx struct CoreRoutes\n" *
        join(["    @include c$(lpad(b, 2, '0')) = CoreRoutes$(lpad(b, 2, '0'))()\n" for b in 1:nb]) * "end\n")
    write(joinpath(src, "SharedCore.jl"), """
    # Generated by benchmark/service_restart/generate.jl: a KB-shaped shared core.
    module SharedCore

    using HTMXObjects
    using Dates
    import JSON
    import HTTP
    using PrecompileTools: @setup_workload, @compile_workload

    export core_rows, core_number, core_when, core_nav, core_note!, CoreRoutes

    const _ROWS = Dict{Tuple{String,Int},Vector{Dict{String,Any}}}()
    const _ROWS_LOCK = ReentrantLock()
    const _NOTES = Dict{String,Vector{NamedTuple}}()
    const _NOTES_LOCK = ReentrantLock()

    \"\"\"
        core_rows(kind, n=40) -> Vector{Dict{String,Any}}

    Deterministic synthetic rows standing in for the KB's row files.
    \"\"\"
    function core_rows(kind::AbstractString, n::Integer=40)
        key = (String(kind), Int(n))
        lock(_ROWS_LOCK) do
            get!(_ROWS, key) do
                s = UInt64(hash(key))
                out = Dict{String,Any}[]
                for i in 1:n
                    s ⊻= s << 13; s ⊻= s >> 7; s ⊻= s << 17
                    st = $(repr(STATUSES))[1 + Int(s % $(length(STATUSES)))]
                    day = 1 + Int((s >> 8) % 28)
                    hour = Int((s >> 16) % 24)
                    push!(out, Dict{String,Any}(
                        "id" => string(kind, "-", i), "title" => string("Item ", i, " of ", kind),
                        "status" => st, "score" => Int((s >> 24) % 100), "owner" => string("agent", (s >> 32) % 7),
                        "kind" => String(kind),
                        "updated" => string("2026-11-", lpad(day, 2, '0'), "T", lpad(hour, 2, '0'), ":00:00"),
                        "body" => string("# Item ", i, "\\n\\nSee [the queue](/q/", i, ") and [notes](/n/", i,
                                         ") for context.\\n\\n- first point\\n- second point\\n\\nPlain closing text."),
                        "meta" => string("{\\"owner\\":\\"agent", i % 5, "\\",\\"weight\\":\\"", i / 10,
                                         "\\",\\"tags\\":[\\"a\\",\\"", st, "\\"]}"),
                        "tags" => String["t" * string(i % 3), st]))
                end
                out
            end
        end
    end

    "A number as the tables show it."
    core_number(x::Real) = x isa Integer ? string(x) : string(round(Float64(x); digits=2))
    core_number(x) = string(x)

    function core_when(stamp::AbstractString)
        t = tryparse(DateTime, first(stamp, 19), dateformat"yyyy-mm-ddTHH:MM:SS")
        t === nothing ? String(stamp) : Dates.format(t, dateformat"d u yyyy HH:MM")
    end

    core_nav(title::AbstractString, base::AbstractString) = h.nav(class="kb-nav")(
        h.ul(h.li(h.strong(title))),
        h.ul(h.li(h.a(href=base)("Home")), h.li(h.a(href=base * "/help")("Help"))))

    core_empty(ctx, rows; limit=10) = h.p(h.em("nothing"))

    function core_note!(route::AbstractString, title::AbstractString, status::AbstractString, score::Integer)
        lock(_NOTES_LOCK) do
            push!(get!(Vector{NamedTuple}, _NOTES, String(route)), (; title=String(title), status=String(status), score=Int(score)))
            length(_NOTES[route])
        end
    end

    $(join(["include(\"$f\")\n" for f in files]))
    include("routes.jl")

    const CORE_COMPOSITES = $(repr(composites[1:min(end, 400)]))

    @setup_workload begin
        @compile_workload begin
            core_rows("warm", 10)
            core_number(3); core_number(2.5); core_when("2026-11-01T10:00:00")
            precompile_routes!(CoreRoutes)
            empty!(_ROWS)
        end
    end

    end
    """)
    write(joinpath(dir, "Project.toml"), project_toml("SharedCore",
        Dict(k => DEP_UUIDS[k] for k in ("HTMXObjects", "HTTP", "JSON", "Dates", "PrecompileTools"))))
    total = sum(countlines(joinpath(src, f)) for f in readdir(src))
    (; dir, lines=total, composites, gets, posts, routes=length(pages), units=length(p.units))
end

function generate_slice(outdir, name, lines, core; seed=hash(name))
    dir = joinpath(outdir, name)
    src = joinpath(dir, "src")
    mkpath(src)
    p = Pkg("s", UInt64(seed) | 1, ["SharedCore." * c for c in core.composites])
    base_lines = 140
    route_pages = Vector{Vector{String}}()
    current = String[]
    while total_lines(p) + base_lines + 9 * (20 * length(route_pages) + length(current)) < lines
        base = "/b" * lpad(length(route_pages) + 1, 2, '0')
        push!(current, new_page!(p, base))
        if length(current) == 20
            push!(route_pages, current)
            current = String[]
        end
    end
    isempty(current) || push!(route_pages, current)
    bundles = String[]
    gets = String[]
    posts = String[]
    for (bi, pages) in enumerate(route_pages)
        bc = bundle_code(p, "Bundle" * lpad(bi, 2, '0'), "/b" * lpad(bi, 2, '0'), pages)
        push!(bundles, bc.code)
        append!(gets, bc.gets)
        append!(posts, bc.posts)
    end
    files = write_units(src, p)
    nb = length(route_pages)
    write(joinpath(src, "routes.jl"), join(bundles) * """
    # The slice's root: a probe route for the benchmark, its bundles, and the
    # shared core's routes.
    @htmx struct App
        "The benchmark's probe: the marker the one-line edit changes, and this process."
        @get probe() = JSONResponse((; marker=probe_marker(), pid=getpid()))
    $(join(["    @include b$(lpad(i, 2, '0')) = Bundle$(lpad(i, 2, '0'))()\n" for i in 1:nb]))    @include core = SharedCore.CoreRoutes()
    end
    """)
    write(joinpath(src, "marker.jl"), "probe_marker() = \"rev-0\"\n")
    write(joinpath(src, "workload.jl"), "const WORKLOAD = :none\n")  # run.jl may add a @compiler_options line
    # Representative routes: the first page, a JSON route, a detail route and a form post.
    pick_first(pred, xs) = (i = findfirst(pred, xs); i === nothing ? first(xs) : xs[i])
    rep = unique([first(gets), pick_first(g -> endswith(g, "/r005"), gets),
        pick_first(g -> occursin("/item-", g), gets)])
    control = ["/probe"; rep]
    write(joinpath(src, "$name.jl"), """
    # Generated by benchmark/service_restart/generate.jl: a KB-shaped service slice.
    module $name

    using HTMXObjects
    using Dates
    import JSON
    import HTTP
    import SharedCore
    using PrecompileTools: @setup_workload, @compile_workload

    include("marker.jl")
    include("workload.jl")
    $(join(["include(\"$f\")\n" for f in files]))
    include("routes.jl")

    "GET paths covering every route of the slice (one request each)."
    const BENCH_GETS = $(repr(gets))
    "POST paths of the slice (form posts that write the shared notes)."
    const BENCH_POSTS = $(repr(posts))
    "Representative GET paths for first-request latency."
    const BENCH_REPRESENTATIVE = $(repr(rep))
    const CONTROL_ROUTES = $(repr(control))

    plan() = service_plan(App, [
            ServiceSlice(:front; routes=nothing, owns=[:notes]),
            ServiceSlice(:control; routes=CONTROL_ROUTES, forwards=[CONTROL_ROUTES => :front]),
        ]; resources=[:notes => BENCH_POSTS])

    runtime(role::Symbol; token::AbstractString, endpoints=Dict{Symbol,String}(), plan=plan()) =
        ServiceRuntime(plan, role, App(); endpoints, token, contract="bench-slice/1",
                       request_timeout=600)

    # Run every GET route once through an in-process runtime (no listener).
    function request_workload(service=runtime(:front; token="workload"))
        statuses = Int[]
        for path in BENCH_GETS
            push!(statuses, service(HTTP.Request("GET", path)).status)
            push!(statuses, service(HTTP.Request("GET", path, ["HX-Request" => "true"])).status)
        end
        statuses
    end

    @setup_workload begin
        if WORKLOAD !== :none
            @compile_workload begin
                selected = plan()
                precompile_routes!(selected, :front)
                WORKLOAD === :requests && request_workload(runtime(:front; token="workload", plan=selected))
            end
        end
    end

    end
    """)
    write(joinpath(dir, "Project.toml"), project_toml(name,
        merge(Dict(k => DEP_UUIDS[k] for k in ("HTMXObjects", "HTTP", "JSON", "Dates", "PrecompileTools")),
              Dict("SharedCore" => string(uuid5(NAMESPACE, "SharedCore"))))))
    total = sum(countlines(joinpath(src, f)) for f in readdir(src))
    code = 0; comments = 0; blank = 0; functions = 0
    for f in readdir(src), l in eachline(joinpath(src, f))
        s = strip(l)
        isempty(s) ? (blank += 1) : startswith(s, "#") ? (comments += 1) : (code += 1)
        startswith(l, "function ") && (functions += 1)
    end
    (; name, dir, lines=total, code, comments, blank, functions,
       routes=length(gets) + length(posts) + 1, gets=length(gets), posts=length(posts),
       bundles=nb, files=length(files) + 4)
end

function main(args)
    isempty(args) && error("usage: generate.jl OUTDIR [--core LINES] [--slice NAME=LINES]...")
    outdir = abspath(args[1])
    core_lines = 27000
    slices = Pair{String,Int}[]
    i = 2
    while i <= length(args)
        if args[i] == "--core"
            core_lines = parse(Int, args[i + 1]); i += 2
        elseif args[i] == "--slice"
            n, l = split(args[i + 1], "="); push!(slices, String(n) => parse(Int, l)); i += 2
        else
            error("unknown argument $(args[i])")
        end
    end
    mkpath(outdir)
    core = generate_core(outdir, core_lines)
    println("SharedCore lines=", core.lines, " routes=", core.routes, " helpers=", core.units)
    for (name, lines) in slices
        s = generate_slice(outdir, name, lines, core)
        println(name, " lines=", s.lines, " code=", s.code, " comments=", s.comments,
            " blank=", s.blank, " functions=", s.functions, " routes=", s.routes,
            " (get=", s.gets, " post=", s.posts, ") bundles=", s.bundles, " files=", s.files,
            " routes_per_kline=", round(1000 * s.routes / s.lines; digits=2),
            " functions_per_kline=", round(1000 * s.functions / s.lines; digits=1),
            " comment_frac=", round(s.comments / s.lines; digits=2))
    end
end

abspath(PROGRAM_FILE) == abspath(@__FILE__()) && main(ARGS)
