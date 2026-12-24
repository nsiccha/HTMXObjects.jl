# The launcher runs this file in the service's project to build it, before
# HTMXObjects itself is known to be built: it loads the standard library only.
# Arguments: the report `precompile_service` writes, then, when the replaced
# process answered a list of methods, its package, its service, the list's file
# and the SHA-256 of the list its own image was built from (empty if the list
# has grown since).

# Under `Pkg.test` and similar load paths `Pkg` is not in the environment.
# Appending keeps the caller's entries first, so the project resolves as it
# will when the service runs.
"@stdlib" in LOAD_PATH || push!(LOAD_PATH, "@stdlib")
import Pkg, SHA

module _HTMXObjectsBuild
import ..SHA

# Store the list in the service's package. Returns the package when that
# changed its list, else `nothing`: a list that says nothing new is left alone,
# since the package is rebuilt when the file changes.
function store(package, service, list, source)
    id = Base.identify_package(package)
    entry = id === nothing ? nothing : Base.locate_package(id)
    if entry === nothing
        println("The project has no package $package to store the list of methods in.")
        return nothing
    end
    text = read(list)
    path = joinpath(dirname(dirname(entry)), "service_methods", service * ".jl")
    if isfile(path)
        stored = read(path)
        (stored == text || bytes2hex(SHA.sha256(stored)) == source) && return nothing
    end
    try
        mkpath(dirname(path))
        # Not Treebars' `replace_file`: no package may be loaded here. `mv` with
        # `force=true` would remove the old list first on Julia 1.10 and 1.11.
        temporary = "$path.tmp-$(getpid())"
        write(temporary, text)
        Base.Filesystem.rename(temporary, path)
    catch err
        err isa Union{Base.IOError,SystemError} || rethrow()
        println("The list of methods could not be stored: ", sprint(showerror, err))
        return nothing
    end
    println("Stored the list of methods in ", path)
    id
end
end

report = ARGS[1]
stored = length(ARGS) == 5 ? _HTMXObjectsBuild.store(ARGS[2:5]...) : nothing
# Without strict mode Julia 1.13 can report a compile error and still exit
# successfully, and the launcher would start a candidate whose build failed.
Pkg.precompile(; strict=true)
# An image built while the package had no list does not depend on the new file.
stored === nothing || isfile(report) || Base.compilecache(stored)
isfile(report) && println("Methods compiled from the list: ", read(report, String))
