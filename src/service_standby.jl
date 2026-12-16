# Julia loads this file with -L before running the normal entry script.
# PROGRAM_FILE and ARGS already have their final values. Load packages
# without adding the application's imports to Main.
module _HTMXObjectsStandby

# Snapshot only the packages loaded in advance. The service's own source
# should change between preparation and activation. Compare contents in the
# same process so a preserved mtime cannot hide an edit.
function shared_inputs(packages)
    files = String[]
    for package in packages
        path = Base.find_package(package)
        path === nothing && error("cannot preload package $package in this project")
        push!(files, path)
        basename(dirname(path)) == "src" || continue
        root = dirname(dirname(path))
        for name in ("Project.toml", "JuliaProject.toml", "LocalPreferences.toml")
            file = joinpath(root, name)
            isfile(file) && push!(files, file)
        end
        for dir in (joinpath(root, "src"), joinpath(root, "ext"))
            isdir(dir) || continue
            for (path, _, names) in walkdir(dir), name in names
                endswith(name, ".jl") && push!(files, joinpath(path, name))
            end
        end
    end
    project = Base.active_project()
    if project !== nothing
        push!(files, project)
        dir = dirname(project)
        for name in readdir(dir)
            occursin(r"^(Julia)?(Manifest(-v\d+\.\d+)?|LocalPreferences)\.toml$", name) &&
                push!(files, joinpath(dir, name))
        end
    end
    [file => hash(read(file, String)) for file in sort!(unique!(files))]
end

function prepare()
    announce = ENV["HTMXO_SERVICE_ANNOUNCE"]
    config = readlines(announce * ".preload")
    timeout = parse(Float64, first(config))
    packages = unique(["HTMXObjects"; config[2:end]])
    before = shared_inputs(packages)
    for name in packages
        Base.require(Main, Symbol(name))
    end
    touch(announce * ".ready")
    timedwait(() -> isfile(announce * ".activate"), timeout; pollint=0.02) === :ok || exit(0)
    if shared_inputs(packages) != before
        println(stderr, "The standby's project or shared packages changed. Prepare a new standby.")
        exit(1)
    end
end

prepare()
end
