# One service process of a generated slice, timed phase by phase.
#
#   julia --project=ENV server.jl PKG PORT DIR WARM MODE [SOURCE_DIR]
#
# PKG     the generated slice package (for example Slice30k)
# PORT    the port to bind
# DIR     a control directory: receipts are written here, commands read from here
# WARM    startup warm-up before binding: none | routes (precompile_routes!) |
#         requests (every GET route once, in process)
# MODE    image   — `using PKG` from its package image (the ordinary path)
#         source  — include PKG's source as a plain module, no package image of PKG
#         standby — load the dependencies, write standby.json, wait for DIR/go,
#                   then `using PKG` (a pre-started process)
#
# Writes DIR/ready.json once listening: wall-clock stamps of each phase and the
# compile time inside each. Afterwards it polls DIR for `stats` (writes
# stats.json: compile time and RSS so far) and `exit` (drains and exits).
# Needs HTMXO_SERVICE_TOKEN in the environment.
const T_SCRIPT = time()
Base.cumulative_compile_timing(true)
compile_s() = Base.cumulative_compile_time_ns()[1] / 1e9

length(ARGS) in (5, 6) || error("expected PKG PORT DIR WARM MODE [SOURCE_DIR]")
const PKG = Symbol(ARGS[1])
const PORT = parse(Int, ARGS[2])
const DIR = abspath(ARGS[3])
const WARM = Symbol(ARGS[4])
const MODE = Symbol(ARGS[5])
WARM in (:none, :routes, :requests) || error("WARM must be none, routes or requests")
MODE in (:image, :source, :standby) || error("MODE must be image, source or standby")

stamps = Pair{String,Float64}[]
compiles = Pair{String,Float64}[]
mark!(name) = (push!(stamps, name => time()); push!(compiles, name => compile_s()))
mark!("script")

function receipt(name, value)
    temporary = joinpath(DIR, name * ".tmp")
    write(temporary, HTMXObjects.JSON.json(value))
    mv(temporary, joinpath(DIR, name); force=true)
end

using HTMXObjects
import SharedCore
mark!("deps")

if MODE === :standby
    receipt("standby.json", (; pid=getpid(), stamps=Dict(stamps), threads=Threads.nthreads()))
    go = joinpath(DIR, "go")
    while !isfile(go)
        sleep(0.002)
    end
    mark!("go")
end

if MODE === :source
    include(joinpath(abspath(ARGS[6]), "src", string(PKG, ".jl")))
else
    @eval using $PKG
end
const M = getfield(Main, PKG)
mark!("slice")

runtime = Base.invokelatest(M.runtime, :front; token=ENV["HTMXO_SERVICE_TOKEN"])
mark!("runtime")

warm_info = if WARM === :routes
    length(Base.invokelatest(precompile_routes!, runtime.plan, :front))
elseif WARM === :requests
    statuses = Base.invokelatest(M.request_workload, runtime)
    all(==(200), statuses) || error("startup warm-up answered $(unique(statuses))")
    length(statuses)
else
    0
end
mark!("warm")

server = serve(runtime; port=PORT, async=true, parallel=:interactive,
    runtime_tracking=false, access_log=nothing, operation_log=nothing)
mark!("bound")

launched = parse(Float64, get(ENV, "BENCH_LAUNCHED_AT", string(T_SCRIPT)))
receipt("ready.json", (; pid=getpid(), generation=runtime.generation, mode=MODE, warm=WARM,
    warm_info, threads=Threads.nthreads(), launched, stamps=Dict(stamps),
    compile=Dict(compiles), rss_bytes=process_rss_bytes(), marker=Base.invokelatest(M.probe_marker),
    julia=string(VERSION), options=Base.JLOptions().use_pkgimages))

try
    while true
        if isfile(joinpath(DIR, "stats"))
            rm(joinpath(DIR, "stats"))
            receipt("stats.json", (; compile_s=compile_s(), rss_bytes=process_rss_bytes(), at=time()))
        end
        if isfile(joinpath(DIR, "exit"))
            drain_service!(runtime; timeout=10)
            break
        end
        sleep(0.01)
    end
finally
    close(server)
end
