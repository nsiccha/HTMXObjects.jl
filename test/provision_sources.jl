"""
Setup must adopt a declared Git revision even when the registered package
has the same version. A local development checkout remains the user's choice.
"""
@testitem "provisioning honors declared Git sources and local paths" tags=[:unit] default_imports=false begin
    using Test
    include(joinpath(@__DIR__, "support", "git_sources.jl"))

    source = Dict("url" => "https://example.test/Parser.jl.git", "rev" => "fixed")
    registered = Dict("version" => "1.0.4", "git-tree-sha1" => "registry-tree")
    current = merge(registered, Dict("repo-url" => source["url"], "repo-rev" => source["rev"]))
    @test !git_source_provided(nothing, source)
    @test !git_source_provided(registered, source)
    @test git_source_provided(current, source)
    @test !git_source_provided(merge(current, Dict("repo-rev" => "older")), source)
    @test !git_source_provided(merge(current, Dict("repo-url" => "other")), source)
    @test git_source_provided(Dict("path" => "../Parser.jl"), source)

    # Installing another package must not let native [sources] support
    # replace the local path of a package omitted from the add list.
    git_sources = Dict("Parser" => source, "Other" => source)
    project = (deps=Dict("Parser" => 1, "Other" => 2), sources=copy(git_sources))
    manifest = Dict(1 => (path="../Parser.jl",), 2 => (path=nothing,))
    paths = preserve_developed_sources!((; project, manifest), git_sources)
    @test paths == ["../Parser.jl"]
    @test !haskey(project.sources, "Parser")
    @test project.sources["Other"] == source

    # A fallback URL only fills a missing dependency.
    @test !git_source_provided(nothing, nothing)
    @test git_source_provided(registered, nothing)
    @test git_source_provided(current, nothing)
end
