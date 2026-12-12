# Provision the active environment from a clean checkout:
#
#     julia --project=. test/provision.jl
#
# (`test/select.jl` runs this before forwarding its arguments to `Pkg.test`.)
#
# General cannot supply part of the dependency closure: HTMX and Treebars are
# unregistered, and General's DynamicObjects stops below the `[compat]` bound.
# `Manifest.toml` is gitignored, so a fresh checkout's `Pkg.test()` stops at
# instantiate with `expected package HTMX [27f3e1ef] to be registered`, and
# Julia 1.10 ignores `[sources]` altogether.
#
# Apply the project's Git sources in one batched `Pkg.add`. This also moves
# registered packages to a declared fork and refreshes stale Git revisions.
# Keep explicit development paths. UNREGISTERED only fills missing entries.
#
# On Julia 1.10, `Pkg.add` moves the weak/test dependency Treebars into
# `[deps]`. Restore `Project.toml` byte for byte and keep the added packages
# in the manifest that the test selector instantiates.
using Pkg
include("support/git_sources.jl")

# Git sources for the packages that `[sources]` does not name.
const UNREGISTERED = Dict(
    "DynamicObjects" => Dict("url" => "https://github.com/nsiccha/DynamicObjects.jl", "rev" => "pre-inference"),
    "HTMX" => Dict("url" => "https://github.com/nsiccha/HTMX.jl", "rev" => "dev"),
)

# Pkg only keeps dependencies reachable from the active project. Treat Git
# extras as roots in memory during both Pkg.add and Pkg.test so a test-only
# source such as SelectiveTests survives setup and test sandbox creation.
function prepare_sources!(env, git_sources)
    for (name, uuid) in env.project.extras
        haskey(git_sources, name) && (env.project.deps[name] = uuid)
    end
    preserve_developed_sources!(env, git_sources)
end

git_sources_for(project) = filter(s -> haskey(s.second, "url"), get(project, "sources", Dict()))

# Hash the project as Pkg reads it. On Julia 1.13 the normal save path
# first adds sources for the fallback URLs to the project.
function record_project_hash!(env)
    env.manifest.other["project_hash"] = if isdefined(Pkg.Types, :workspace_resolve_hash)
        Pkg.Types.workspace_resolve_hash(env)
    else
        Pkg.Types.project_resolve_hash(env.project)
    end
end

function checkout_test_options()
    env = Pkg.Types.EnvCache()
    paths = prepare_sources!(env, git_sources_for(Pkg.TOML.parsefile(env.project_file)))
    record_project_hash!(env)
    isempty(paths) && return (; env)

    # Pkg.test reads [sources] again from disk when building its sandbox.
    # Reinstate development paths there before precompiling or running tests.
    function restore_paths()
        Base.active_project() == env.project_file && error("Expected an isolated test project")
        Pkg.develop([PackageSpec(; path=abspath(dirname(env.manifest_file), p)) for p in paths])
    end
    (; env, test_fn=restore_paths)
end

function provision_unregistered!(project_file=Base.active_project())
    project_bytes = read(project_file)
    project = Pkg.TOML.parsefile(project_file)
    uuids = merge(get(project, "extras", Dict()), get(project, "weakdeps", Dict()), project["deps"])
    git_sources = git_sources_for(project)
    manifest_file = Base.project_file_manifest_path(project_file)
    manifest = manifest_file === nothing ? Dict() : Pkg.TOML.parsefile(manifest_file)
    manifest_entries = Dict(Base.UUID(entry["uuid"]) => entry for entries in values(get(manifest, "deps", Dict())) for entry in entries)
    function provided(name)
        entry = get(manifest_entries, Base.UUID(uuids[name]), nothing)
        git_source_provided(entry, get(git_sources, name, nothing))
    end
    specs = [
        PackageSpec(; name, uuid=Base.UUID(uuids[name]), url=source["url"], rev=get(source, "rev", nothing))
        for (name, source) in sort!(collect(merge(UNREGISTERED, git_sources)); by=first) if !provided(name)
    ]
    isempty(specs) && return specs
    env = Pkg.Types.EnvCache(project_file)
    prepare_sources!(env, git_sources)
    # Precompiling against the rewritten `Project.toml` fails the extensions;
    # `Pkg.test` precompiles once the file is restored.
    withenv("JULIA_PKG_PRECOMPILE_AUTO" => "0") do
        try
            Pkg.add(specs; env)
        finally
            read(project_file) == project_bytes || write(project_file, project_bytes)
        end
    end
    # Pkg.add already resolved the graph. A second resolve from the restored
    # project would discard the extras before Pkg.test creates its sandbox.
    restored = Pkg.Types.EnvCache(project_file)
    record_project_hash!(restored)
    Pkg.Types.write_manifest(restored)
    specs
end

provision_unregistered!()
