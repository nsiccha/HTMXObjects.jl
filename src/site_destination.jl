# Filesystem transaction around the existing crawl. The manifest is evidence of
# an explicit ownership declaration, not authentication against hostile writers.
const _SITE_MANIFEST = ".htmxobjects-site.json"

_site_exists(path) = ispath(path) || islink(path)
_site_fs_identity(path) = (s = lstat(path); (s.device, s.inode))

function _site_check_owner(owner)
    isempty(strip(owner)) && throw(ArgumentError("export_site: owner must be a nonempty application label"))
    nothing
end

function _site_destination(dir)
    isempty(dir) && throw(ArgumentError("export_site: destination must not be empty"))
    # Inspect each component before reducing '..': link/../site must not
    # silently select a different directory under lexical normalization.
    path = ""
    for part in splitpath(isabspath(dir) ? String(dir) : joinpath(pwd(), dir))
        part == "." && continue
        if part == ".."
            islink(path) && throw(ArgumentError(
                "export_site: parent traversal through symlink $(repr(path))"))
            path = dirname(path)
        else
            path = joinpath(path, part)
        end
        _site_exists(path) && !isdir(path) && throw(ArgumentError(
            "export_site: path component is not a directory: $(repr(path))"))
    end
    islink(path) && throw(ArgumentError("export_site: destination is a symlink: $(repr(path))"))
    # Resolve the existing directory prefix, leaving any not-yet-created
    # suffix intact. Aliases then share the same lock, stage and destination.
    existing = path
    while !ispath(existing)
        parent = dirname(existing)
        parent == existing && throw(ArgumentError("export_site: filesystem root does not exist: $(repr(existing))"))
        existing = parent
    end
    root = existing == path ? realpath(existing) : joinpath(realpath(existing), relpath(path, existing))
    for protected in (realpath(homedir()), realpath(pwd()))
        path = protected
        while true
            root == path && throw(ArgumentError("export_site: protected destination $(repr(root))"))
            parent = dirname(path)
            path == parent && break
            path = parent
        end
    end
    dirname(root) == root && throw(ArgumentError("export_site: filesystem root is protected"))
    if _site_exists(root)
        isdir(root) || throw(ArgumentError("export_site: destination is not a directory: $(repr(root))"))
        for marker in (".git", ".hg", ".svn", "Project.toml", "JuliaProject.toml", "package.json",
                       "pyproject.toml", "Cargo.toml")
            _site_exists(joinpath(root, marker)) && throw(ArgumentError(
                "export_site: repository/package root $(repr(root)) contains $(repr(marker))"))
        end
    end
    root
end

function _with_site_destination(f, dir)
    # Keep the caller's spelling (including '..') for later alias rechecks.
    requested = isabspath(dir) ? String(dir) : joinpath(pwd(), dir)
    root = _site_destination(dir)
    mkpath(dirname(root))
    parents = _site_parent_chain(root)
    check_path = () -> begin
        _site_destination(requested) == root && _site_destination(root) == root &&
            all(p -> isdir(first(p)) && _site_fs_identity(first(p)) == last(p), parents) ||
            throw(ArgumentError("export_site: destination parent changed during export/adoption"))
        nothing
    end
    check_path()
    # A sibling lock survives renaming the destination. Pidfile's exclusive
    # creation also coordinates different Julia processes. Never steal a lock
    # on an age heuristic: a large export may legitimately take hours.
    lockpath = joinpath(dirname(root), "." * basename(root) * ".htmxo-export.lock")
    Pidfile.mkpidlock(lockpath; wait=false) do
        check_path()
        f(root, check_path)
    end
end

function _site_inventory(root)
    inventory = Dict{String,String}()
    pending = [root]
    while !isempty(pending)
        dir = pop!(pending)
        for name in readdir(dir)
            dir == root && name == _SITE_MANIFEST && continue
            path = joinpath(dir, name)
            s = lstat(path)
            key = _slash_relpath(path, root)
            if isdir(s)
                inventory[key] = "directory"
                push!(pending, path)
            elseif isfile(s)
                inventory[key] = open(io -> bytes2hex(SHA.sha256(io)), path)
            else
                throw(ArgumentError("export_site: snapshot contains a symlink or special file: $(repr(path))"))
            end
        end
    end
    inventory
end

function _site_owned_snapshot(root, owner)
    marker = joinpath(root, _SITE_MANIFEST)
    isfile(lstat(marker)) || throw(ArgumentError(
        "export_site: $(repr(root)) has no regular ownership manifest; explicitly adopt an older snapshot first"))
    bytes = read(marker)
    manifest = try
        JSON.parse(String(copy(bytes)))
    catch err
        throw(ArgumentError("export_site: invalid ownership manifest: " * sprint(showerror, err)))
    end
    manifest isa AbstractDict && get(manifest, "format", nothing) == "HTMXObjects.export_site" &&
        get(manifest, "version", nothing) == 1 || throw(ArgumentError("export_site: unsupported ownership manifest"))
    get(manifest, "owner", nothing) == owner || throw(ArgumentError("export_site: snapshot belongs to another owner"))
    inventory = _site_inventory(root)
    get(manifest, "inventory", nothing) == inventory || throw(ArgumentError(
        "export_site: snapshot contents changed since export/adoption; refusing replacement"))
    (; identity=_site_fs_identity(root), inventory, marker=bytes)
end

function _site_write_manifest(root, owner, inventory)
    marker = joinpath(root, _SITE_MANIFEST)
    _site_exists(marker) && throw(ArgumentError("export_site: reserved output name $(repr(_SITE_MANIFEST))"))
    # Exclusive creation refuses even a dangling symlink or a concurrent file.
    io = Base.Filesystem.open(marker, Base.JL_O_WRONLY | Base.JL_O_CREAT | Base.JL_O_EXCL, 0o600)
    try
        write(io, JSON.json((; format="HTMXObjects.export_site", version=1, owner, inventory)))
    finally
        close(io)
    end
    nothing
end

# Identity of the parent chain, so a moved/replaced parent is detected before
# promotion. Content files are compared by SHA-256, streamed with bounded memory.
function _site_parent_chain(root)
    chain = Pair{String,typeof(_site_fs_identity(dirname(root)))}[]
    path = dirname(root)
    while true
        push!(chain, path => _site_fs_identity(path))
        parent = dirname(path)
        parent == path && return chain
        path = parent
    end
end

function _site_recheck(root, previous, check_path, owner)
    check_path()
    if isnothing(previous)
        !_site_exists(root) || throw(ArgumentError("export_site: destination appeared during export"))
    else
        isdir(root) && _site_fs_identity(root) == previous.identity ||
            throw(ArgumentError("export_site: destination directory changed during export"))
        if isnothing(previous.marker)
            isempty(readdir(root)) || throw(ArgumentError("export_site: destination is no longer empty"))
        else
            _site_owned_snapshot(root, owner) == previous ||
                throw(ArgumentError("export_site: ownership manifest changed during export"))
        end
    end
    nothing
end

# Base's rename/mv on Julia 1.10 can fall back to copying and recursively
# removing the source on *any* rename error. Promotion must be rename-only:
# permissions, mount points and a failed rename must preserve the old tree.
function _site_rename(src, dst)
    _site_exists(dst) && throw(ArgumentError("export_site: promotion target exists: $(repr(dst))"))
    err = ccall(:jl_fs_rename, Int32, (Cstring, Cstring), src, dst)
    err < 0 && Base.uv_error("export_site rename $(repr(src)) to $(repr(dst))", err)
    nothing
end

function _site_promote(stage, root; move=_site_rename)
    if !_site_exists(root)
        move(stage, root)
        return
    end
    backup = mktempdir(dirname(root); prefix="." * basename(root) * ".htmxo-backup-", cleanup=false)
    old = joinpath(backup, "previous")
    try
        move(root, old)
    catch
        rm(backup) # still empty; never recursively delete after a failed move
        rethrow()
    end
    try
        move(stage, root)
    catch promotion
        try
            move(old, root)
        catch restoration
            # CompositeException's concise display shows only its first error.
            # Put the recovery location first, keeping both causes available.
            throw(CompositeException(Any[ErrorException(
                "export_site: could not restore the previous snapshot; retained at $(repr(old))"),
                promotion, restoration]))
        end
        rm(backup)
        rethrow(promotion)
    end
    try
        rm(backup; recursive=true)
    catch err
        throw(ErrorException("export_site: new snapshot installed at $(repr(root)), but backup cleanup failed at " *
            repr(backup) * ": " * sprint(showerror, err)))
    end
    nothing
end

function _site_transaction(render, root, owner, replace, check_path)
    previous = if isdir(root)
        if isempty(readdir(root))
            (; identity=_site_fs_identity(root), inventory=Dict{String,String}(), marker=nothing)
        else
            replace || throw(ArgumentError("export_site: nonempty destination requires replace=true"))
            _site_owned_snapshot(root, owner)
        end
    else
        nothing
    end
    permissions = isnothing(previous) ? nothing : filemode(root) & 0o7777
    container = mktempdir(dirname(root); prefix="." * basename(root) * ".htmxo-stage-", cleanup=false)
    identity = _site_fs_identity(container)
    try
        # mktempdir is private (0700). The installed directory needs normal
        # mkdir/umask permissions, or the existing destination's permissions.
        stage = mkdir(joinpath(container, "site"))
        result = render(stage)
        _site_recheck(root, previous, check_path, owner)
        _site_write_manifest(stage, owner, _site_inventory(stage))
        isnothing(permissions) || chmod(stage, permissions)
        _site_recheck(root, previous, check_path, owner)
        _site_promote(stage, root)
        result
    finally
        # A failed render owns only its staging directory. Never remove a path
        # another writer substituted, or the backup needed for manual recovery.
        if isdir(container) && !islink(container) && _site_fs_identity(container) == identity
            rm(container; recursive=true)
        end
    end
end

"""
    adopt_export_site(dir; owner) -> nothing

Explicitly declare that every existing file and directory in `dir` belongs to
one application snapshot. Adds `.htmxobjects-site.json`, with the nonempty
application label `owner` and a SHA-256 inventory, without changing, deleting
or renaming content. Use once for an older snapshot, then refresh it with
[`export_site`](@ref)`(dir; pages, owner, replace=true)`. Adoption does not prove
that the files came from this exporter; declaring their ownership is the
caller's responsibility.

An existing manifest is never overwritten: a matching, unchanged snapshot is
an idempotent success; a different owner, unsupported manifest or changed
inventory is refused. Existing directory parents are resolved to their physical
paths, including macOS temporary-directory aliases. The destination itself and
its contents cannot be symlinks; special files, traversal out of a symlink via
`..`, and protected destinations are refused under the same rules as
`export_site`. A competing call fails while
the destination's sibling lock is held. Do not edit the snapshot between
adoption and replacement: added, missing or changed files cause refusal.
"""
function adopt_export_site(dir::AbstractString; owner::AbstractString)
    _site_check_owner(owner)
    _with_site_destination(dir) do root, check_path
        isdir(root) || throw(ArgumentError("adopt_export_site: snapshot directory does not exist"))
        if _site_exists(joinpath(root, _SITE_MANIFEST))
            _site_owned_snapshot(root, owner)
        else
            identity = _site_fs_identity(root)
            inventory = _site_inventory(root)
            check_path()
            _site_fs_identity(root) == identity &&
                _site_inventory(root) == inventory || throw(ArgumentError("adopt_export_site: snapshot changed during adoption"))
            _site_write_manifest(root, String(owner), inventory)
        end
        nothing
    end
end
