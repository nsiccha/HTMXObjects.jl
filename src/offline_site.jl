# --- An installable static bundle that works offline ---
#
# `offline_site(dir; name, …)` and `export_site(...; offline)` add to a
# finished static bundle a web app manifest, a Workbox service worker with the
# bundle's precache list and the worker's registration in every page, so a
# browser can install the bundle as an app that keeps working without a
# network.

const _WORKBOX_VERSION = "7.4.1"
# The Workbox modules the worker loads, in load order: each `.prod.js` build
# attaches its module to `self.workbox` and reads the ones before it.
const _WORKBOX_MODULES = (:core, :routing, :strategies, :precaching)
_workbox_artifact(::Val{:core}) = artifact"workbox-core"
_workbox_artifact(::Val{:routing}) = artifact"workbox-routing"
_workbox_artifact(::Val{:strategies}) = artifact"workbox-strategies"
_workbox_artifact(::Val{:precaching}) = artifact"workbox-precaching"
_workbox_name(m::Symbol) = "workbox-$(m).prod.js"
_workbox_file(m::Symbol) = joinpath(_workbox_artifact(Val(m)), "package", "build", _workbox_name(m))

const _OFFLINE_WORKER = "sw.js"
const _OFFLINE_MANIFEST = "manifest.webmanifest"
const _OFFLINE_LIBRARY = "workbox"
# The first line of each worker `offline_site` writes: a rerun replaces such a
# worker, and refuses to replace any other.
const _OFFLINE_WORKER_MARK = "// Service worker written by HTMXObjects.offline_site"
# What `offline_site` adds to a page's head, between these two comments, so a
# rerun replaces it.
const _OFFLINE_OPEN = "<!-- htmxo-offline -->"
const _OFFLINE_CLOSE = "<!-- /htmxo-offline -->"
const _OFFLINE_BLOCK = r"<!-- htmxo-offline -->.*?<!-- /htmxo-offline -->"s
# How long a request waits for the network before the cached copy answers.
const _OFFLINE_NETWORK_TIMEOUT = 3
const _OFFLINE_DISPLAYS = ("fullscreen", "standalone", "minimal-ui", "browser")

"""
    offline_site(dir; name, short_name=name, description=nothing, icon=nothing,
                 theme_color=nothing, background_color=nothing, display="standalone")
        -> (; files, pages, precache)

Make the static bundle in `dir` installable as an app that keeps working
offline. `dir` is a finished bundle: the folder [`export_site`](@ref) writes
(its `offline` keyword calls this for you), or one a build script wrote with
[`htmx`](@ref)`(...; assets="<relative prefix>")` and
[`copy_vendorfiles`](@ref). Call it after every file of the bundle is
written; calling it again on the same bundle replaces what it added.

It writes, at the bundle's root:

- `manifest.webmanifest`, the web app manifest: `name`, `short_name`,
  `description`, `icon`, `theme_color`, `background_color` and `display`
  (`"standalone"`, `"fullscreen"`, `"minimal-ui"` or `"browser"`), with
  `start_url` and `scope` the bundle's root.
- `sw.js`, a service worker built on Workbox $(_WORKBOX_VERSION) (vendored and
  pinned like htmx, written to `workbox/`), whose precache list names the
  bundle's files, each with a revision (a SHA-256 prefix of its bytes). The
  list is part of `sw.js`, so a rebuild that changes any file changes the
  worker: the browser installs it in the background, fetching only the
  changed files, and it takes over at once.
- In the `<head>` of every page (an HTML file with an `<html>` element; a
  fragment has none), a link to the manifest, a `theme-color` meta tag when
  `theme_color` is given and the page has none, and a one-line script that
  registers the worker. Both are relative to the page's folder, so the bundle
  works from any address, such as a GitHub Pages project site
  (`https://<user>.github.io/<repo>/`). Opened as a `file:` URL the page
  registers nothing (browsers run no service worker there).

**What an installed app shows.** While the network answers, every page,
fragment and data file comes from it, so an online visit shows the current
build. When it fails, or has not answered within
$(_OFFLINE_NETWORK_TIMEOUT) s, the copy cached for this build answers. A file
the pages link with a version query (`htmx.min.js?v=2.0.8`,
`htmxo/theme.css?v=…`: every vendored library and every file of the linked
runtime) never changes under that address, so it comes from the cache
straight away.

**What is cached on install.** Every file of the bundle, but for the
libraries a page loads only on demand and no page of this bundle uses:
KaTeX only when a page or fragment shows math (an element with class
`htmxo-math`), and then only its `woff2` fonts (every browser that runs a
service worker reads them); and of PrismJS's grammars only those of the
languages the pages' and fragments' code elements name (`language-julia`),
with the grammars each builds on and under PrismJS's own name for an alias,
both read from the bundle's copy of the PrismJS autoloader; and PDF.js only
when a page or fragment holds a [`pdf_panel`](@ref). A file a script
loads that no page names (math or code a browser-side computation shows)
is cached the first time it loads online. Files and folders whose name
starts with `.` (`.nojekyll`) are left out.

`icon` is one image or a collection of them, each an `.svg` (any size) or a
`.png` (its size read from the file): a path relative to `dir` names a file
of the bundle, an absolute path a file copied into the bundle's root. An icon
given as `path => :maskable` is one a launcher may crop to its own shape
(Android draws it full-bleed): its manifest entry says `"purpose":
"maskable"`. `:any`, the default, is an icon drawn as it is, and
`:monochrome` one the system tints; a tuple such as `(:any, :maskable)` names
several. Browsers offer to install only an app whose manifest names
an icon (Chrome: one of purpose `:any`);
[`install_button`](@ref) adds a button for that, with a line of help where
the browser installs from its own menu, and [`offline_status`](@ref) a line
that says once the bundle is saved for offline use, and when the page shows
the saved copy.

Refused, with an `ArgumentError`: a page that loads a script or a stylesheet
from another site (a page of `htmx(...; assets=:cdn)`; it would not work
offline), a page that links a manifest of its own, a `sw.js` or a
`manifest.webmanifest` in `dir` that `offline_site` did not write, and a
page without a `</head>`.

Returns the bundle-relative paths of the files it wrote (`files`), of the
pages it registered the worker in (`pages`) and the addresses the worker
caches on install (`precache`).

```julia
page = repr("text/html", htmx(body; assets="vendor", runtime=:linked))
write(joinpath(site, "index.html"), page)
copy_vendorfiles(joinpath(site, "vendor"); pages=page)
offline_site(site; name="Lagebericht", icon="icon.svg", theme_color="#1b1b1b")
```
"""
function offline_site(dir::AbstractString; name::AbstractString, short_name::AbstractString=name,
                      description::Union{Nothing,AbstractString}=nothing, icon=nothing,
                      theme_color::Union{Nothing,AbstractString}=nothing,
                      background_color::Union{Nothing,AbstractString}=nothing,
                      display::AbstractString="standalone")
    isdir(dir) || throw(ArgumentError("offline_site: $(repr(dir)) is not a directory"))
    isempty(strip(name)) && throw(ArgumentError("offline_site: name must not be empty"))
    display in _OFFLINE_DISPLAYS || throw(ArgumentError(
        "offline_site: display is one of $(join(repr.(_OFFLINE_DISPLAYS), ", ")), not $(repr(display))"))
    root = normpath(abspath(dir))
    _offline_check_own(root)
    files = _offline_bundle_files(root)
    htmls = filter(f -> endswith(lowercase(f), ".html") || endswith(lowercase(f), ".htm"), files)
    # What an earlier run added is not the page's own.
    read_html = Dict(f => _offline_read_html(replace(read(joinpath(root, f), String), _OFFLINE_BLOCK => ""))
                     for f in htmls)
    pages = sort!([f for f in htmls if read_html[f].page])
    problems = String[]
    for f in htmls, address in read_html[f].external
        push!(problems, "$f loads $address from another site")
    end
    for f in pages
        isnothing(read_html[f].head_end) && push!(problems, "$f has no </head> to register the worker in")
        read_html[f].manifest && push!(problems, "$f links a web app manifest of its own")
    end
    isempty(problems) || throw(ArgumentError(
        "offline_site cannot make $(repr(dir)) work offline: " * join(first(problems, 5), "; ") *
        (length(problems) > 5 ? " (and $(length(problems) - 5) more)" : "")))

    written = String[]
    icons = _offline_icons!(written, root, icon)
    # The pages first: the precache list holds their bytes with the registration.
    for f in pages
        _offline_register!(joinpath(root, f), _offline_up(f), theme_color)
    end
    files = _offline_bundle_files(root)
    math = any(r -> r.math, values(read_html))
    languages = reduce(union!, (r.languages for r in values(read_html)); init=Set{String}())
    panel = any(r -> r.panel, values(read_html))
    cached = _offline_selected(root, files, math, languages, panel)
    versioned = _offline_versioned(root, pages)
    entries, immutable = _offline_entries(root, cached, versioned)
    manifest = _offline_manifest(; name, short_name, description, icons, theme_color, background_color, display)
    write(joinpath(root, _OFFLINE_MANIFEST), manifest)
    push!(written, _OFFLINE_MANIFEST)
    # The manifest itself is cached too, so an installed app reads it offline.
    push!(entries, (; url=_OFFLINE_MANIFEST, revision=_offline_revision(codeunits(manifest))))
    mkpath(joinpath(root, _OFFLINE_LIBRARY))
    for m in _WORKBOX_MODULES
        dest = joinpath(root, _OFFLINE_LIBRARY, _workbox_name(m))
        write(dest, read(_workbox_file(m)))
        push!(written, _OFFLINE_LIBRARY * "/" * _workbox_name(m))
    end
    write(joinpath(root, _OFFLINE_WORKER), _offline_worker(entries, immutable))
    push!(written, _OFFLINE_WORKER)
    (; files=written, pages, precache=[e.url for e in entries])
end

# A worker or manifest already in the bundle is replaced only when this
# function wrote it.
function _offline_check_own(root)
    worker = joinpath(root, _OFFLINE_WORKER)
    own = isfile(worker) && startswith(read(worker, String), _OFFLINE_WORKER_MARK)
    ispath(worker) && !own && throw(ArgumentError(
        "offline_site: $(repr(worker)) is a service worker offline_site did not write; " *
        "remove it, offline_site writes its own"))
    manifest = joinpath(root, _OFFLINE_MANIFEST)
    ispath(manifest) && !own && throw(ArgumentError(
        "offline_site: $(repr(manifest)) is a web app manifest offline_site did not write; " *
        "remove it, offline_site writes its own"))
    nothing
end

# Every regular file of the bundle as a `/`-separated path below its root,
# sorted, but for files and folders whose name starts with `.` and the files
# `offline_site` writes itself (the worker and its library are not cached by
# the worker).
function _offline_bundle_files(root)
    files = String[]
    for (dir, _, names) in walkdir(root)
        for name in names
            path = joinpath(dir, name)
            isfile(path) || continue
            rel = _slash_relpath(path, root)
            any(startswith('.'), split(rel, '/')) && continue
            rel == _OFFLINE_WORKER && continue
            rel in (_OFFLINE_LIBRARY * "/" * _workbox_name(m) for m in _WORKBOX_MODULES) && continue
            rel == _OFFLINE_MANIFEST && continue
            push!(files, rel)
        end
    end
    sort!(files)
end

# The `../` that leads from a page's folder to the bundle's root.
_offline_up(rel::AbstractString) = repeat("../", count('/', rel))

const _OFFLINE_CLASS = r"\bclass=\"([^\"]*)\""i
const _OFFLINE_LINK = r"<link\b((?:[^>\"']++|\"[^\"]*+\"|'[^']*+')*+)>"i

# One attribute's value in a tag's attribute text, decoded, or `nothing`.
function _offline_attribute(attributes::AbstractString, name::AbstractString)
    m = match(Regex("(?:^|\\s)" * name * "=\"([^\"]*)\"", "i"), attributes)
    isnothing(m) ? nothing : _site_attribute_text(m[1])
end

# An address on another site (`https://…`, `//host/…`), which a bundle used
# offline cannot load.
_offline_external(address::AbstractString) = occursin(r"^(?:https?:)?//"i, strip(address))

# What one HTML file uses and is: whether it shows math, whether it holds a
# `pdf_panel`, the languages its code elements name, the scripts and
# stylesheets it loads from other sites, whether it is a page (has an `<html>`
# element), whether it links a manifest, and where its `</head>` starts. Only
# markup counts: not the text of a `<script>` or `<style>`, nor a comment
# (`_site_raw_texts`).
function _offline_read_html(html::AbstractString)
    math = false
    panel = false
    page = false
    manifest = false
    head_end = nothing
    languages = Set{String}()
    external = String[]
    function markup(text::SubString)
        for m in eachmatch(_OFFLINE_CLASS, text), token in split(m[1])
            token == "htmxo-math" && (math = true)
            startswith(token, "language-") && ncodeunits(token) > 9 &&
                push!(languages, lowercase(token[10:end]))
        end
        for m in eachmatch(_OFFLINE_LINK, text)
            rel = split(lowercase(something(_offline_attribute(m[1], "rel"), "")))
            href = _offline_attribute(m[1], "href")
            "manifest" in rel && (manifest = true)
            "stylesheet" in rel && !isnothing(href) && _offline_external(href) && push!(external, href)
        end
        panel |= occursin(_PDF_PANEL_MARK, text)
        page |= occursin(r"<html[\s>]"i, text)
        if isnothing(head_end)
            r = findfirst(r"</head\s*>"i, text)
            isnothing(r) || (head_end = text.offset + first(r))
        end
    end
    rest = _site_raw_texts(html) do before, raw
        markup(before)
        if !isnothing(raw.name) && lowercase(raw.name) == "script"
            src = _offline_attribute(raw.attributes, "src")
            isnothing(src) || !_offline_external(src) || push!(external, src)
        end
    end
    markup(rest)
    (; math, panel, languages, external, page, manifest, head_end)
end

# The page's registration of the worker (and its manifest), inserted before
# its `</head>` or replacing the one an earlier run inserted. The worker
# registers once the page has loaded and its scripts have run (`htmxoReady`,
# which a page that runs them after its first paint needs): its precache then
# does not share the link with what the first visit still has to load.
function _offline_register!(path, up, theme_color)
    html = replace(read(path, String), _OFFLINE_BLOCK => "")
    at = _offline_read_html(html).head_end
    has_theme = occursin(r"<meta\b[^>]*\bname=\"theme-color\""i, SubString(html, 1, prevind(html, at)))
    block = _OFFLINE_OPEN *
        "<link rel=\"manifest\" href=\"$(up)$(_OFFLINE_MANIFEST)\">" *
        (isnothing(theme_color) || has_theme ? "" : "<meta name=\"theme-color\" content=\"$(escape_html(theme_color))\">") *
        "<script>(function () { if (!('serviceWorker' in navigator) || location.protocol === 'file:') return; " *
        "var register = function () { navigator.serviceWorker.register(new URL('$(up)$(_OFFLINE_WORKER)', document.baseURI)).catch(function (e) { " *
        "console.warn('offline: the service worker did not register: ' + e.message); }); }; " *
        "var loaded = function () { window.htmxoReady ? htmxoReady(register) : register(); }; " *
        "document.readyState === 'complete' ? loaded() : addEventListener('load', loaded); })();</script>" *
        _OFFLINE_CLOSE
    write(path, SubString(html, 1, prevind(html, at)) * block * SubString(html, at))
    nothing
end

# The files the worker caches on install: every file of the bundle, but for
# the files of a KaTeX, PrismJS or PDF.js copy no page uses. PDF.js is the
# folder `pdfjs` of a `build/pdf.min.js`, KaTeX the folder of a
# `katex.min.js` named `katex`; PrismJS the folder of a
# `plugins/autoloader/prism-autoloader.min.js`, as `copy_vendorfiles` and the
# vendor mount lay them out.
function _offline_selected(root, files, math::Bool, languages, panel::Bool)
    katex = unique!([dirname(f) * "/" for f in files
                     if basename(f) == "katex.min.js" && basename(dirname(f)) == "katex"])
    prism = Set(f[1:end-ncodeunits(_PRISM_AUTOLOADER)] for f in files
                if f == _PRISM_AUTOLOADER || endswith(f, "/" * _PRISM_AUTOLOADER))
    grammars = Dict(p => _offline_prism_grammars(joinpath(root, p * _PRISM_AUTOLOADER), languages)
                    for p in prism)
    module_path = _VENDOR_ASSETS[:pdfjs].file * "/" * _PDFJS_SERVED
    pdfjs = [chopsuffix(f, _PDFJS_SERVED) for f in files if f == module_path || endswith(f, "/" * module_path)]
    filter(files) do f
        any(r -> startswith(f, r), pdfjs) && return panel
        k = findfirst(r -> startswith(f, r), katex)
        if !isnothing(k)
            rest = f[ncodeunits(katex[k])+1:end]
            return math && (rest in ("katex.min.css", "katex.min.js") ||
                            (startswith(rest, "fonts/") && endswith(rest, ".woff2")))
        end
        for p in prism
            startswith(f, p * "components/") || startswith(f, p * "plugins/") || continue
            isempty(languages) && return false
            rest = f[ncodeunits(p)+1:end]
            rest in (_PRISM_CORE, _PRISM_AUTOLOADER) && return true
            m = match(r"^components/prism-(.+)\.min\.js$", rest)
            return !isnothing(m) && m[1] in grammars[p]
        end
        true
    end
end

# The grammars PrismJS's autoloader loads for code in `languages`: each
# language under the name its alias stands for, with every grammar it builds
# on. Both tables are object literals in the autoloader's own source; a
# missing table (another PrismJS) leaves no grammar out.
const _PRISM_ENTRY = raw"(?:\"[^\"]+\"|[A-Za-z_$][\w$]*):(?:\"[^\"]*\"|\[(?:\"[^\"]*\"(?:,\"[^\"]*\")*)?\])"
const _PRISM_OBJECT = Regex("\\{" * _PRISM_ENTRY * "(?:," * _PRISM_ENTRY * ")*\\}")
function _offline_prism_tables(source::AbstractString)
    tables = Dict{String,Vector{String}}[]
    for m in eachmatch(_PRISM_OBJECT, source)
        table = Dict{String,Vector{String}}()
        for e in eachmatch(Regex(_PRISM_ENTRY), m.match)
            key, value = _split_once(e.match, ':')
            table[strip(key, '"')] = [v[1] for v in eachmatch(r"\"([^\"]*)\"", value)]
        end
        push!(tables, table)
    end
    dependencies = findfirst(t -> get(t, "javascript", nothing) == ["clike"], tables)
    aliases = findfirst(t -> get(t, "js", nothing) == ["javascript"], tables)
    (isnothing(dependencies) || isnothing(aliases)) && return nothing
    (; dependencies=tables[dependencies], aliases=tables[aliases])
end
function _offline_prism_grammars(autoloader, languages)
    tables = _offline_prism_tables(read(autoloader, String))
    # Without the tables every grammar stays: none is left out wrongly.
    isnothing(tables) && return _PrismAll()
    needed = Set{String}()
    pending = [only(get(tables.aliases, l, [l])) for l in languages]
    while !isempty(pending)
        l = pop!(pending)
        l in needed && continue
        push!(needed, l)
        append!(pending, get(tables.dependencies, l, String[]))
    end
    needed
end
struct _PrismAll end
Base.in(::AbstractString, ::_PrismAll) = true

# For each file, the addresses with a version query (`?v=…`) the pages link
# it by: such an address names one version of the file for good, so the
# worker answers it from the cache. Resolved from each page's folder.
function _offline_versioned(root, pages)
    versioned = Dict{String,Set{String}}()
    for f in pages, address in _site_references(read(joinpath(root, f), String))
        _site_internal(address) && !startswith(address, '/') || continue
        resolved = lstrip(_site_resolve("/" * f, first(_split_once(address, '#'))), '/')
        path, query = _split_once(resolved, '?')
        !isnothing(query) && occursin(r"^v=[^&=]+$", query) || continue
        push!(get!(Set{String}, versioned, _percent_decode_lenient(path)), path * "?" * query)
    end
    versioned
end

# The precache list: one entry per cached file, under each versioned address
# the pages link it by or else its own path, with its revision; and the
# versioned addresses.
function _offline_entries(root, cached, versioned)
    entries = @NamedTuple{url::String, revision::String}[]
    immutable = String[]
    for f in cached
        revision = open(io -> _offline_revision(SHA.sha256(io)), joinpath(root, f))
        addresses = sort!(collect(get(versioned, f, Set{String}())))
        if isempty(addresses)
            push!(entries, (; url=_offline_url(f), revision))
        else
            append!(entries, ((; url=a, revision) for a in addresses))
            append!(immutable, addresses)
        end
    end
    entries, immutable
end
_offline_revision(digest::AbstractVector{UInt8}) = bytes2hex(digest)[1:16]
_offline_revision(bytes::Base.CodeUnits) = _offline_revision(SHA.sha256(bytes))

# A file's path as an address relative to the bundle's root: percent-encoded
# where a browser's URL parser encodes a path (and `%` itself), so the
# worker's addresses are the ones a browser requests.
function _offline_url(path::AbstractString)
    io = IOBuffer()
    for b in codeunits(path)
        if 0x21 <= b <= 0x7e && !(Char(b) in "\"#<>?`{}%")
            write(io, b)
        else
            print(io, '%', uppercase(string(b; base=16, pad=2)))
        end
    end
    String(take!(io))
end

# The manifest's `icons`: each an `.svg` (any size) or `.png` (its size read
# from its header), a file of the bundle or one copied into its root, with the
# `purpose` a `path => purpose` pair names.
function _offline_icons!(written, root, icon)
    isnothing(icon) && return @NamedTuple{src::String, sizes::String, type::String}[]
    items = icon isa Union{AbstractString,Pair} ? [icon] : collect(icon)
    map(items) do item
        p, purpose = item isa Pair ? (first(item), _offline_icon_purpose(item)) : (item, nothing)
        p isa AbstractString || throw(ArgumentError("offline_site: an icon is a path, not $(repr(p))"))
        if isabspath(p)
            isfile(p) || throw(ArgumentError("offline_site: icon $(repr(p)) is not a file"))
            rel = basename(p)
            dest = joinpath(root, rel)
            if !(isfile(dest) && read(dest) == read(p))
                ispath(dest) && throw(ArgumentError(
                    "offline_site: copying icon $(repr(p)) would replace the bundle's own $(repr(rel))"))
                cp(p, dest)
                push!(written, rel)
            end
        else
            rel = join(splitpath(p), '/')
            isfile(joinpath(root, p)) || throw(ArgumentError(
                "offline_site: icon $(repr(p)) is not a file of the bundle $(repr(root))"))
        end
        ext = lowercase(splitext(rel)[2])
        entry = if ext == ".svg"
            (; src=_offline_url(rel), sizes="any", type="image/svg+xml")
        elseif ext == ".png"
            (; src=_offline_url(rel), sizes=_offline_png_size(joinpath(root, rel)), type="image/png")
        else
            throw(ArgumentError("offline_site: icon $(repr(p)) is not an .svg or .png file"))
        end
        isnothing(purpose) ? entry : (; entry..., purpose)
    end
end

# The manifest's words for what an icon is for: `:any` (drawn as it is),
# `:maskable` (the launcher may crop it to its own shape), `:monochrome`.
const _OFFLINE_ICON_PURPOSES = (:any, :maskable, :monochrome)

function _offline_icon_purpose((p, purpose)::Pair)
    names = purpose isa Symbol ? (purpose,) : purpose isa Union{Tuple,AbstractVector} ? Tuple(purpose) : ()
    !isempty(names) && all(in(_OFFLINE_ICON_PURPOSES), names) && allunique(names) || throw(ArgumentError(
        "offline_site: the purpose of icon $(repr(p)) is :any, :maskable or :monochrome, or a tuple of them, " *
        "not $(repr(purpose))"))
    join(names, ' ')
end

# A PNG's `<width>x<height>`, from its IHDR chunk.
function _offline_png_size(path)
    header = open(io -> read(io, 24), path)
    length(header) == 24 && header[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] &&
        header[13:16] == codeunits("IHDR") || throw(ArgumentError("offline_site: $(repr(path)) is not a PNG image"))
    be(b) = foldl((a, x) -> (a << 8) | x, UInt32.(b))
    string(be(header[17:20]), 'x', be(header[21:24]))
end

function _offline_manifest(; name, short_name, description, icons, theme_color, background_color, display)
    manifest = Pair{String,Any}["name" => name, "short_name" => short_name]
    isnothing(description) || push!(manifest, "description" => description)
    append!(manifest, ["id" => "./", "start_url" => "./", "scope" => "./", "display" => display])
    isnothing(background_color) || push!(manifest, "background_color" => background_color)
    isnothing(theme_color) || push!(manifest, "theme_color" => theme_color)
    isempty(icons) || push!(manifest, "icons" => icons)
    JSON.json(JSON.Object(manifest...)) * "\n"
end

# The worker: Workbox precaches `entries` and answers every request of the
# bundle's scope from the network first (its copy for this build when the
# network fails or is slow), but an address in `immutable` from the precache.
function _offline_worker(entries, immutable)
    precache = JSON.json(entries)
    version = _offline_revision(codeunits(precache))
    imports = join(("'$(_OFFLINE_LIBRARY)/$(_workbox_name(m))'" for m in _WORKBOX_MODULES), ", ")
    """
    $(_OFFLINE_WORKER_MARK) (Workbox $(_WORKBOX_VERSION)).
    // On install it caches the files of the bundle listed below; afterwards it
    // answers each request of the bundle from the network, and from its copy
    // when the network fails or takes over $(_OFFLINE_NETWORK_TIMEOUT) s, and then tells
    // the page so. An address with a version query never changes, so it is
    // answered from the cache.
    importScripts($imports);
    const PRECACHE = $precache;
    const IMMUTABLE = $(JSON.json(immutable));
    const scope = self.registration.scope;
    // Fresh copies of this build's files, kept for when the network fails.
    const RUNTIME = 'htmxo-offline-$(version)-' + scope;
    const here = (u) => new URL(u, self.location.href);
    const immutable = new Set(IMMUTABLE.map((u) => here(u).href));
    // A file by its path: the address the precache holds it under.
    const byPath = new Map();
    for (const e of PRECACHE) {
      const u = here(e.url);
      if (!byPath.has(u.origin + u.pathname)) byPath.set(u.origin + u.pathname, u.href);
    }
    async function precached(request) {
      const u = new URL(request.url);
      const hit = await workbox.precaching.matchPrecache(u.href);
      if (hit) return hit;
      let path = u.origin + u.pathname;
      if (path.endsWith('/')) path += 'index.html';
      return byPath.has(path) ? workbox.precaching.matchPrecache(byPath.get(path)) : undefined;
    }
    // The answers that came from the copy: the page that asked is told, so it
    // can say it shows the saved copy (offline_status).
    const fromCopy = new WeakSet();
    function tell(event) {
      const id = event.resultingClientId || event.clientId;
      if (!id) return;
      const told = self.clients.get(id).then((client) => client && client.postMessage({ htmxoOffline: 'cached' }));
      try { event.waitUntil(told); } catch (e) { /* the event has settled; the message still goes */ }
    }

    self.addEventListener('install', () => self.skipWaiting());
    workbox.core.clientsClaim();
    workbox.precaching.precache(PRECACHE);
    workbox.precaching.cleanupOutdatedCaches();
    self.addEventListener('activate', (event) => {
      event.waitUntil(caches.keys().then((keys) => Promise.all(keys
        .filter((k) => k.startsWith('htmxo-offline-') && k.endsWith('-' + scope) && k !== RUNTIME)
        .map((k) => caches.delete(k)))));
    });
    workbox.routing.registerRoute(
      ({ request, url }) => request.method === 'GET' && url.href.startsWith(scope) && !immutable.has(url.href),
      new workbox.strategies.NetworkFirst({
        cacheName: RUNTIME,
        networkTimeoutSeconds: $(_OFFLINE_NETWORK_TIMEOUT),
        plugins: [{
          cachedResponseWillBeUsed: async ({ request, cachedResponse }) => {
            const response = cachedResponse || (await precached(request)) || null;
            if (response) fromCopy.add(response);
            return response;
          },
          handlerWillRespond: async ({ event, response }) => {
            if (fromCopy.has(response)) tell(event);
            return response;
          },
        }],
      }));
    workbox.precaching.addRoute();
    """
end

# --- What the page says about installing and the saved copy ---

"""
    InstallTexts

The words of an [`install_button`](@ref): `label` is the button's, and the
other four are the one line of help it shows where the browser installs apps
from its own menu instead of offering a prompt. `ios` is for an iPhone or iPad
(any browser there, also in desktop view), `mac_safari` for Safari 17 or later
on a Mac, `android` for an Android browser without a prompt (Firefox), and
`other` for any other browser that cannot install apps (Firefox on a desktop).
An empty text shows no line there. Build one with [`install_texts`](@ref).
"""
struct InstallTexts
    label::String       # the button
    ios::String         # iPhone, iPad: Share, then "Add to Home Screen"
    mac_safari::String  # Safari 17+ on a Mac: File › Add to Dock
    android::String     # Android without a prompt: the browser's menu
    other::String       # a browser that cannot install apps
end

const _INSTALL_TEXT_LOCALES = (
    en = (
        label = "Install as app",
        ios = "To install: tap Share, then “Add to Home Screen”.",
        mac_safari = "To install: choose File › Add to Dock.",
        android = "To install: open the browser's menu and choose “Install” or “Add to Home screen”.",
        other = "To install as an app, open this page in Chrome, Edge or Safari.",
    ),
    de = (
        label = "Als App installieren",
        ios = "Zum Installieren: „Teilen“ antippen, dann „Zum Home-Bildschirm“.",
        mac_safari = "Zum Installieren: „Ablage“ › „Zum Dock hinzufügen“ wählen.",
        android = "Zum Installieren: im Menü des Browsers „Installieren“ oder „Zum Startbildschirm hinzufügen“ wählen.",
        other = "Als App installieren lässt sich diese Seite in Chrome, Edge oder Safari.",
    ),
)

"""
    install_texts(locale::Symbol=:en; texts...)

The [`InstallTexts`](@ref) for `locale` (`:en` or `:de`), with any of its texts
replaced by keyword.

```julia
install_button(; texts=install_texts(:de; label="Installieren"))
install_button(; texts=install_texts(; other=""))   # no line where no browser menu installs
```

Without `texts=`, [`install_button`](@ref) writes in the page's language
(`HTMXObjects.page_lang`: German under `__lang__ = "de"`, English for any
other and outside a route). An unknown locale or text name, or a placeholder
in a text (install texts take none), throws an `ArgumentError`.
"""
install_texts(locale::Symbol=:en; texts...) =
    _locale_texts(InstallTexts, :install_texts, _INSTALL_TEXT_LOCALES, (;), locale; texts...)

_install_texts(::Nothing) = install_texts(_lang_locale(_INSTALL_TEXT_LOCALES, page_lang()))
_install_texts(texts::InstallTexts) = texts
_install_texts(texts) =
    throw(ArgumentError("install_button: `texts` takes an InstallTexts (install_texts(…)), got $(repr(texts))"))

"""
    install_button(label=nothing; help=true, texts=nothing, attrs...)

A button that installs the page as an app, and one line of help where the
browser installs apps from its own menu instead.

- **The button** is hidden until the browser offers to install the page
  (Chrome and Edge fire `beforeinstallprompt` for a page whose manifest and
  service worker [`offline_site`](@ref) wrote). A click opens the browser's
  install prompt, and the button hides again once the app is installed or the
  prompt was answered.
- **The help line** (with `help=true`) shows where no such prompt ever comes,
  told by the browser lacking `BeforeInstallPromptEvent` rather than by a
  wait: on an iPhone or iPad "To install: tap Share, then “Add to Home
  Screen”." (also in desktop view, where the phone names itself a Mac with
  touch), in Safari 17 or later on a Mac "To install: choose File › Add to
  Dock." (that menu item needs macOS 14, a version Safari does not name, so
  Safari 17 or 18 on macOS 13 shows the line too), in an Android browser such as Firefox the browser's menu, and in
  any other browser that cannot install apps (Firefox on a desktop) "To
  install as an app, open this page in Chrome, Edge or Safari." It shows
  nothing where the page already runs as an installed app (its display mode
  is `standalone`, `fullscreen` or `minimal-ui`), has no web app manifest, or
  is opened as a `file:` URL.

`label` replaces the button's text; `texts` ([`install_texts`](@ref)) all of
its words, by default in the page's language. `attrs` go to the `<button>`
(`class`, `id`). Any number of buttons on a page show and hide together.
"""
function install_button(label=nothing; help::Bool=true, texts=nothing, attrs...)
    t = _install_texts(texts)
    lines = (; ios=t.ios, mac_safari=t.mac_safari, android=t.android, other=t.other)
    h.span(; class="htmxo-install")(
        h.button(; type="button", hidden="", data_htmxo_install="", attrs...)(something(label, t.label)),
        (help ? (h.small(; class="htmxo-install-help", hidden="", data_htmxo_install_help=JSON.json(lines)),) : ())...,
        h.script(Raw(_INSTALL_SCRIPT)))
end

const _INSTALL_SCRIPT = raw"""
(function (root) {
  'use strict';
  var install = window.htmxoInstall;
  if (!install) {
    install = window.htmxoInstall = { prompt: null, buttons: [] };
    var show = function (on) { install.buttons.forEach(function (b) { b.hidden = !on; }); };
    window.addEventListener('beforeinstallprompt', function (e) {
      e.preventDefault();
      install.prompt = e;
      show(true);
    });
    window.addEventListener('appinstalled', function () { install.prompt = null; show(false); });
    install.add = function (b) {
      install.buttons.push(b);
      b.hidden = !install.prompt;
      b.addEventListener('click', function () {
        var prompt = install.prompt;
        if (!prompt) return;
        install.prompt = null;
        show(false);
        prompt.prompt();
      });
    };
    // Which help line this browser takes: none where it offers a prompt
    // (Chrome, Edge: the button), where the page runs as an installed app, or
    // where it has no manifest to install.
    install.kind = (function () {
      if ('BeforeInstallPromptEvent' in window || location.protocol === 'file:' ||
          !document.querySelector('link[rel~="manifest"]')) return null;
      if (navigator.standalone === true || ['standalone', 'fullscreen', 'minimal-ui'].some(function (m) {
        return window.matchMedia('(display-mode: ' + m + ')').matches; })) return null;
      var ua = navigator.userAgent, mac = /Macintosh/.test(ua);
      // An iPad, and an iPhone in desktop view, name themselves a Mac with touch.
      if (/iPhone|iPad|iPod/.test(ua) || (mac && navigator.maxTouchPoints > 1)) return 'ios';
      var safari = mac && !/Chrome|Chromium|Edg|Firefox|OPR/.test(ua) && /Version\/(\d+)[\d.]* Safari\//.exec(ua);
      if (safari) return +safari[1] >= 17 ? 'mac_safari' : null;
      return /Android/.test(ua) ? 'android' : 'other';
    })();
  }
  install.add(root.querySelector('[data-htmxo-install]'));
  var help = root.querySelector('[data-htmxo-install-help]');
  var line = help && install.kind && JSON.parse(help.getAttribute('data-htmxo-install-help'))[install.kind];
  if (line) {
    help.textContent = line;
    help.hidden = false;
  }
})(document.currentScript.parentNode);
"""

"""
    OfflineTexts

The words of an [`offline_status`](@ref): `saved` once every file of the
bundle is cached, `offline` while the page shows the saved copy. Build one
with [`offline_texts`](@ref).
"""
struct OfflineTexts
    saved::String    # every file is cached
    offline::String  # the saved copy is in use
end

const _OFFLINE_TEXT_LOCALES = (
    en = (saved = "Saved for offline use", offline = "Offline: showing the saved copy"),
    de = (saved = "Für die Offline-Nutzung gespeichert", offline = "Offline: gespeicherte Fassung"),
)

"""
    offline_texts(locale::Symbol=:en; texts...)

The [`OfflineTexts`](@ref) for `locale` (`:en` or `:de`), with any of its texts
replaced by keyword.

```julia
offline_status(; texts=offline_texts(; saved="Works offline"))
```

Without `texts=`, [`offline_status`](@ref) writes in the page's language
(`HTMXObjects.page_lang`: German under `__lang__ = "de"`, English for any
other and outside a route). An unknown locale or text name, or a placeholder
in a text (offline texts take none), throws an `ArgumentError`.
"""
offline_texts(locale::Symbol=:en; texts...) =
    _locale_texts(OfflineTexts, :offline_texts, _OFFLINE_TEXT_LOCALES, (;), locale; texts...)

_offline_texts(::Nothing) = offline_texts(_lang_locale(_OFFLINE_TEXT_LOCALES, page_lang()))
_offline_texts(texts::OfflineTexts) = texts
_offline_texts(texts) =
    throw(ArgumentError("offline_status: `texts` takes an OfflineTexts (offline_texts(…)), got $(repr(texts))"))

"""
    offline_status(; texts=nothing, attrs...)

A short line that says whether the page works offline, for a bundle
[`offline_site`](@ref) made installable.

Its text is:

- empty while nothing is saved: on the first visit until the service worker
  has cached every file of the bundle, and on a page without that worker
  (a live page, a `file:` URL);
- "Saved for offline use" once it has (the worker is active, which it
  becomes only after caching every file), so the page opens without a
  network;
- "Offline: showing the saved copy" while the browser is offline, or once
  anything on the page (the page itself, a fragment, a data file) was
  answered from the saved copy because the network failed or was slow. The
  worker tells the page when it answers from its copy.

It is a `<span role="status">`, so a screen reader announces the change.
`texts` ([`offline_texts`](@ref)) replaces its words, by default in the
page's language; `attrs` go to the `<span>` (a `class` is added to its own
`htmxo-offline-status`). Any number of them on a page read the same.

```julia
h.header(h.h1("Lagebericht"), offline_status(), install_button())
```
"""
function offline_status(; texts=nothing, attrs...)
    t = _offline_texts(texts)
    class = strip(string("htmxo-offline-status ", get(attrs, :class, "")))
    rest = (k => v for (k, v) in pairs(attrs) if k !== :class)
    h.span(; class="htmxo-offline")(
        h.span(; rest..., class, role="status",
               data_htmxo_offline_status=JSON.json((; saved=t.saved, offline=t.offline))),
        h.script(Raw(_OFFLINE_STATUS_SCRIPT)))
end

const _OFFLINE_STATUS_SCRIPT = raw"""
(function (el) {
  'use strict';
  var worker = navigator.serviceWorker;
  if (!worker || location.protocol === 'file:') return;
  el.htmxoTexts = JSON.parse(el.getAttribute('data-htmxo-offline-status'));
  var state = window.htmxoOffline;
  if (!state) {
    // `saved`: the worker is active, so every file is cached; `cached`:
    // something on this page came from the saved copy.
    state = window.htmxoOffline = { saved: false, cached: false, shown: [] };
    state.show = function () {
      var offline = state.cached || !navigator.onLine;
      state.shown = state.shown.filter(function (e) { return e.isConnected; });
      state.shown.forEach(function (e) {
        var text = offline ? (state.saved || state.cached ? e.htmxoTexts.offline : '') :
          state.saved ? e.htmxoTexts.saved : '';
        if (e.textContent !== text) e.textContent = text;
      });
    };
    worker.addEventListener('message', function (e) {
      if (e.data && e.data.htmxoOffline === 'cached') {
        state.cached = true;
        state.show();
      }
    });
    worker.startMessages();
    worker.ready.then(function () {
      state.saved = true;
      state.show();
    });
    window.addEventListener('online', state.show);
    window.addEventListener('offline', state.show);
  }
  state.shown.push(el);
  state.show();
})(document.currentScript.previousElementSibling);
"""
