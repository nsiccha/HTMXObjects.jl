# Julia loads this file with -L before the entry script: it prepares a quick
# start, or writes why the package needs a full build and exits. PROGRAM_FILE and
# ARGS already have their final values. The statements are separate because each
# has to see what the one before it loaded.
include("service_quick.jl")

module _HTMXObjectsQuickStart
using .._HTMXObjectsQuick: answer, check_names, check_ran, decide, evaluate, load, refuse, refusing

const ANNOUNCE = ENV["HTMXO_SERVICE_ANNOUNCE"]
const TIMEOUT, PACKAGE, BUILT = readlines(ANNOUNCE * ".preload")
const CHANGE = refusing(() -> decide(PACKAGE, BUILT), ANNOUNCE)
const PKG = refusing(() -> (; pkg=load(CHANGE.id, CHANGE.entry, CHANGE.cache)), ANNOUNCE).pkg
refusing(ANNOUNCE) do
    isdefined(PKG, :__service_ran) || refuse("its image does not say what ran while it was built: ",
        "the package must call precompile_service and be built again")
    (; refused=[check_ran(CHANGE.old, CHANGE, PKG.__service_ran); check_names(PKG, CHANGE)])
end
evaluate(PKG, CHANGE)
# The methods compiled so far are not the service's: the next build skips them.
let HTMXObjects = Base.root_module(Base.PkgId(Base.UUID("b12ef442-5798-4353-80f3-9562b03a0cb6"), "HTMXObjects")),
        trace = HTMXObjects._service_trace()
    isfile(trace) && (HTMXObjects._SERVICE_TRACE_START[] = filesize(trace))
end
println(stderr, "Quick start: loaded ", length(CHANGE.load), " changed definitions into the image of ", PACKAGE)
answer(ANNOUNCE, CHANGE.changes, String[])
touch(ANNOUNCE * ".ready")
timedwait(() -> isfile(ANNOUNCE * ".activate"), parse(Float64, TIMEOUT); pollint=0.02) === :ok || exit(0)
end
