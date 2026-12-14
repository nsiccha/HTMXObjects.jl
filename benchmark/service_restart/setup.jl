# Prepare a work directory for run.jl.
#
#   julia --startup-file=no setup.jl WORK BASE_ENV [--core LINES] [--slice NAME=LINES]... [--noimage]
#
# BASE_ENV is any resolved environment in which HTMXObjects loads (for example
# the consumer environment of the repository resolver). setup.jl
#   1. generates the shared core and the slices into WORK/gen (generate.jl);
#   2. copies BASE_ENV's Project.toml and Manifest.toml to WORK/env and
#      develops the generated packages there with Pkg;
#   3. compiles everything once, so a measured build compiles only the slice
#      (with --noimage also the `--pkgimages=no` caches no_pkgimages needs).
# Nothing here is timed.
length(ARGS) >= 2 || error("usage: setup.jl WORK BASE_ENV [--core LINES] [--slice NAME=LINES]... [--noimage]")
const WORK = abspath(ARGS[1])
const BASE = abspath(ARGS[2])
noimage = "--noimage" in ARGS
genargs = String[a for a in ARGS[3:end] if a != "--noimage"]

include(joinpath(@__DIR__, "generate.jl"))
gen = joinpath(WORK, "gen")
rm(gen; recursive=true, force=true)
main([gen; genargs])

env = joinpath(WORK, "env")
mkpath(env)
for f in ("Project.toml", "Manifest.toml")
    cp(joinpath(BASE, f), joinpath(env, f); force=true)
end
slices = [split(genargs[i + 1], "=")[1] for i in eachindex(genargs) if genargs[i] == "--slice"]
# Path dependencies of the base environment are developed again by absolute
# path, so the copy also works when the base names them relative to itself.
import TOML
based = String[]
for (_, entries) in get(TOML.parsefile(joinpath(BASE, "Manifest.toml")), "deps", Dict())
    for e in entries
        haskey(e, "path") && push!(based, abspath(joinpath(BASE, e["path"])))
    end
end
paths = [based; joinpath(gen, "SharedCore"); [joinpath(gen, s) for s in slices]]
# The slice loaded from source (variant `source`) imports its dependencies from
# the environment, so each must be a direct dependency there. Only the missing
# ones are added: adding one already present (PrecompileTools in the consumer
# environment) can make the resolver refuse the pinned versions.
direct = keys(get(TOML.parsefile(joinpath(BASE, "Project.toml")), "deps", Dict()))
missing_deps = [d for d in ("HTTP", "JSON", "PrecompileTools") if !(d in direct)]
julia = joinpath(Sys.BINDIR, Base.julia_exename())
develop = """
using Pkg
Pkg.develop([PackageSpec(path=p) for p in $(repr(paths))]; preserve=Pkg.PRESERVE_ALL)
isempty($(repr(missing_deps))) || Pkg.add($(repr(missing_deps)); preserve=Pkg.PRESERVE_ALL)
"""
run(addenv(`$julia --startup-file=no --project=$env -e $develop`,
    "JULIA_PKG_PRECOMPILE_AUTO" => "0", "JULIA_PKG_OFFLINE" => "true"))
load = "using HTMXObjects, SharedCore" * join([", " * s for s in slices])
t = time()
run(`$julia --startup-file=no --project=$env -e $load`)
println("SETUP_COMPILE_S ", round(time() - t; digits=1))
if noimage
    t = time()
    run(`$julia --startup-file=no --pkgimages=no --project=$env -e $load`)
    println("SETUP_COMPILE_NOIMAGE_S ", round(time() - t; digits=1))
end
println("SETUP_DONE ", WORK)
