# A missing declaration means the URL is only a fallback for a missing package.
function git_source_provided(entry, declared)
    isnothing(entry) && return false
    isnothing(declared) && return true
    haskey(entry, "path") && return true
    get(entry, "repo-url", nothing) == declared["url"] &&
        get(entry, "repo-rev", nothing) == get(declared, "rev", nothing)
end

# Pkg with native [sources] support also reconsiders packages outside the
# add list. Let the manifest's development path win during that resolution.
function preserve_developed_sources!(env, git_sources)
    paths = String[]
    hasproperty(env.project, :sources) || return paths
    for (name, uuid) in env.project.deps
        haskey(git_sources, name) || continue
        entry = get(env.manifest, uuid, nothing)
        if !isnothing(entry) && !isnothing(entry.path)
            push!(paths, entry.path)
            delete!(env.project.sources, name)
        end
    end
    paths
end
