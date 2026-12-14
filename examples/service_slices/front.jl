# julia --project=. -t2,1 examples/service_slices/front.jl PORT CONTROL_DIR WRITER_URL READER_URL
# One public address for the writer and the reader. Set HTMXO_SERVICE_TOKEN in
# the environment; the front needs the plan, not an application instance.
started = time()
include("application.jl")
using HTMXObjects
import HTTP
import JSON

length(ARGS) == 4 || error("expected PORT CONTROL_DIR WRITER_URL READER_URL")
port = parse(Int, ARGS[1])
control = abspath(ARGS[2])
mkpath(control)

# A safe read waits HTMXO_FRONT_READ_BOUND_S seconds (30 by default) for its
# response head, and longer, up to five times that, while other requests keep
# receiving theirs. A caller's own deadline cuts earlier and is never extended.
# Unsafe requests have no bound.
const READ_BOUND = parse(Float64, get(ENV, "HTMXO_FRONT_READ_BOUND_S", "30"))
function read_bounds(req)
    req.method in ("GET", "HEAD") || return ReadBound[]
    bounds = [ReadBound(READ_BOUND; cap=5READ_BOUND, every=READ_BOUND / 4,
        extend=activity -> activity.first_byte_seconds_ago < READ_BOUND / 2)]
    deadline = tryparse(Float64, HTTP.header(req, "X-Read-Deadline-S", ""))
    deadline === nothing || push!(bounds, ReadBound(max(0, deadline); status="read_deadline"))
    bounds
end

# Refuse new requests, without forwarding them, while many wait for a head.
admit(req, activity) = activity.waiting >= 256 ? "front_busy" : nothing

# Read refusals name the front's own counts.
function refusal(req, status, outcome, observations)
    status in ("read_timeout", "read_deadline") || return nothing
    waits = observations.waits
    string("STATUS: ", status, "\n", req.method, " ", req.target, " received no response head in time.\n",
        "Waiting now: ", length(waits.waiting), "; answered in the last ",
        Int(observations.window_seconds), " s: ", waits.all.answered, ".\n")
end

front = ServiceFront(ServiceExample.plan(); default=:writer,
    targets=Dict(:writer => ARGS[3], :reader => ARGS[4]),
    token=ENV["HTMXO_SERVICE_TOKEN"], contract="ordered-stream/v1",
    identity_headers=["X-Actor", "X-Request-ID"], read_bounds, admit, refusal)
demo_only = next -> req -> HTTP.header(req, "X-Actor", "") == "demo" ? next(req) : HTTP.Response(401)
mount_front_monitor!(front; middleware=[demo_only], timeout=30)
mount_front_admin!(front)
server = serve(front; port, async=true)

function receipt(name, value)
    temporary = joinpath(control, name * ".tmp")
    write(temporary, JSON.json(value))
    mv(temporary, joinpath(control, name); force=true)
end
receipt("ready.json", (; pid=getpid(), id=front.id, startup_seconds=time() - started))
try
    while !isfile(joinpath(control, "drain"))
        sleep(0.02)
    end
    drained = drain_front!(front; timeout=10, stream_grace=1)
    receipt("drain.json", (; drained, active=front.active))
finally
    close(front)
end
