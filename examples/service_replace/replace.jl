# julia --project=. -t2,1 examples/service_replace/replace.jl [--standby]
# Starts a counter process and a pages process behind one front in this
# process, then replaces the counter with release 2 while requests keep
# arriving, and prints the receipt. HTMXO_SERVICE_TOKEN is generated if unset.
include("application.jl")
using .ReplaceExample
using HTMXObjects
import HTTP
import Random

token = get!(ENV, "HTMXO_SERVICE_TOKEN", Random.randstring(32))
contract = ReplaceExample.CONTRACT
project = dirname(Base.active_project())
entry = joinpath(@__DIR__, "service.jl")
data_dir = mktempdir()
actor = ["X-Actor" => "ops"]

# The first counter precompiles the project; the other launches reuse it.
counter = launch_service(ServiceLaunch(project, entry, "counter"; args=[data_dir]))
pages = launch_service(ServiceLaunch(project, entry, "pages"; args=[data_dir, counter.origin],
    build=false))
front = ServiceFront(ReplaceExample.plan(); default=:pages,
    targets=Dict(:counter => counter.origin, :pages => pages.origin),
    token, contract, identity_headers=ReplaceExample.IDENTITY)
server = serve(front; port=0, async=true)
url = "http://127.0.0.1:$(HTTP.port(server))"
println("Front on ", url, "; counter ", counter, "; pages ", pages)

# Optionally pay for Julia and HTMXObjects before the replacement.
spec = ServiceLaunch(project, entry, "counter"; args=[data_dir],
    env=Dict("REPLACE_EXAMPLE_RELEASE" => "2"), build=false)
standby = "--standby" in ARGS ? ServiceStandby(spec) : nothing

# Requests through the front while the counter is replaced.
answers = Dict{Int,Int}()
running = Ref(true)
load = @async while running[]
    response = HTTP.post(url * "/add?value=1", actor; status_exception=false, retry=false)
    answers[response.status] = get(answers, response.status, 0) + 1
end

# The front and the pages process both send requests to the counter: both
# switch to the new process. The candidate is warmed and must answer its
# status before any caller moves.
receipt = try
    replace_service!([front, RemoteRuntime(pages.origin)], :counter;
        launch=something(standby, spec), headers=actor, warm=["/status", "/total"], timeout=60,
        ready=candidate -> candidate("GET", "/status").status == 200)
finally
    running[] = false
    standby === nothing || close(standby)
    wait(load)
end

println("Outcome: ", receipt.outcome, receipt.failed_phase === nothing ? "" :
    " (failed at $(receipt.failed_phase): $(receipt.error))")
receipt.standby === nothing || println("  prepare   ", round(receipt.standby.prepare; digits=3),
    " s (before replacement)")
for (phase, seconds) in pairs(receipt.phases)
    println("  ", rpad(phase, 9), seconds === nothing ? "-" : string(round(seconds; digits=3), " s"))
end
println("Answers during the replacement: ", answers)
println(String(HTTP.get(url * "/status", actor).body))
println(String(HTTP.get(url * "/report", actor).body))
print(read(ReplaceExample.owners_path(data_dir), String))

# Stop the processes: the new counter, or the old one after a rollback.
current = receipt.outcome === :replaced ? receipt.new : counter
stop_service!(pages; token, contract, headers=actor)
stop_service!(current; token, contract, headers=actor)
close(server)
