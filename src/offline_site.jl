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
both read from the bundle's copy of the PrismJS autoloader. A file a script
loads that no page names (math or code a browser-side computation shows)
is cached the first time it loads online. Files and folders whose name
starts with `.` (`.nojekyll`) are left out.

`icon` is one image or a collection of them, each an `.svg` (any size) or a
`.png` (its size read from the file): a path relative to `dir` names a file
of the bundle, an absolute path a file copied into the bundle's root.
Browsers offer to install only an app whose manifest names an icon;
[`install_button`](@ref) adds a button for that.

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
    cached = _offline_selected(root, files, math, languages)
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

# What one HTML file uses and is: whether it shows math, the languages its
# code elements name, the scripts and stylesheets it loads from other sites,
# whether it is a page (has an `<html>` element), whether it links a manifest,
# and where its `</head>` starts. Only markup counts: not the text of a
# `<script>` or `<style>`, nor a comment (`_site_raw_texts`).
function _offline_read_html(html::AbstractString)
    math = false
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
    (; math, languages, external, page, manifest, head_end)
end

# The page's registration of the worker (and its manifest), inserted before
# its `</head>` or replacing the one an earlier run inserted.
function _offline_register!(path, up, theme_color)
    html = replace(read(path, String), _OFFLINE_BLOCK => "")
    at = _offline_read_html(html).head_end
    has_theme = occursin(r"<meta\b[^>]*\bname=\"theme-color\""i, SubString(html, 1, prevind(html, at)))
    block = _OFFLINE_OPEN *
        "<link rel=\"manifest\" href=\"$(up)$(_OFFLINE_MANIFEST)\">" *
        (isnothing(theme_color) || has_theme ? "" : "<meta name=\"theme-color\" content=\"$(escape_html(theme_color))\">") *
        "<script>(function () { if (!('serviceWorker' in navigator) || location.protocol === 'file:') return; " *
        "navigator.serviceWorker.register(new URL('$(up)$(_OFFLINE_WORKER)', document.baseURI)).catch(function (e) { " *
        "console.warn('offline: the service worker did not register: ' + e.message); }); })();</script>" *
        _OFFLINE_CLOSE
    write(path, SubString(html, 1, prevind(html, at)) * block * SubString(html, at))
    nothing
end

# The files the worker caches on install: every file of the bundle, but for
# the files of a KaTeX or PrismJS copy no page uses. KaTeX is the folder of a
# `katex.min.js` named `katex`; PrismJS the folder of a
# `plugins/autoloader/prism-autoloader.min.js`, as `copy_vendorfiles` and the
# vendor mount lay them out.
function _offline_selected(root, files, math::Bool, languages)
    katex = unique!([dirname(f) * "/" for f in files
                     if basename(f) == "katex.min.js" && basename(dirname(f)) == "katex"])
    prism = Set(f[1:end-ncodeunits(_PRISM_AUTOLOADER)] for f in files
                if f == _PRISM_AUTOLOADER || endswith(f, "/" * _PRISM_AUTOLOADER))
    grammars = Dict(p => _offline_prism_grammars(joinpath(root, p * _PRISM_AUTOLOADER), languages)
                    for p in prism)
    filter(files) do f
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
        push!(get!(Set{String}, versioned, _static_unescape(path)), path * "?" * query)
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
# from its header), a file of the bundle or one copied into its root.
function _offline_icons!(written, root, icon)
    isnothing(icon) && return @NamedTuple{src::String, sizes::String, type::String}[]
    paths = icon isa AbstractString ? [icon] : collect(icon)
    map(paths) do p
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
        if ext == ".svg"
            (; src=_offline_url(rel), sizes="any", type="image/svg+xml")
        elseif ext == ".png"
            (; src=_offline_url(rel), sizes=_offline_png_size(joinpath(root, rel)), type="image/png")
        else
            throw(ArgumentError("offline_site: icon $(repr(p)) is not an .svg or .png file"))
        end
    end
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
    // when the network fails or takes over $(_OFFLINE_NETWORK_TIMEOUT) s. An address
    // with a version query never changes, so it is answered from the cache.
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
        plugins: [{ cachedResponseWillBeUsed: async ({ request, cachedResponse }) =>
          cachedResponse || (await precached(request)) || null }],
      }));
    workbox.precaching.addRoute();
    """
end

"""
    install_button(label="Install as app"; attrs...)

A button that installs the page as an app: hidden until the browser offers
to install it (Chrome and Edge fire `beforeinstallprompt` for a page whose
manifest and service worker [`offline_site`](@ref) wrote; Safari and
Firefox offer installation in their own menus and never show it), then a
click opens the browser's install prompt, and the button hides again once
the app is installed or the prompt was answered. `attrs` go to the
`<button>` (`class`, `id`). Any number of buttons on a page show and hide
together.
"""
install_button(label="Install as app"; attrs...) = h.span(; class="htmxo-install")(
    h.button(; type="button", hidden="", data_htmxo_install="", attrs...)(label),
    h.script(Raw(raw"""
(function (button) {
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
  }
  install.add(button);
})(document.currentScript.previousElementSibling);
""")))
