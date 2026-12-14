# julia --project=. examples/service_replace/service.jl ROLE DATA_DIR [COUNTER_ORIGIN]
# One service process: ROLE is `counter` or `pages`; pages needs the counter's
# origin. Set HTMXO_SERVICE_TOKEN. `launch_service` and `replace_service!`
# start this script through a `ServiceLaunch`; it serves on an ephemeral port
# until a control request asks it to drain and exit.
include("application.jl")
using .ReplaceExample
using HTMXObjects

role = Symbol(ARGS[1])
data_dir = ARGS[2]
endpoints = length(ARGS) >= 3 ? Dict(:counter => ARGS[3]) : Dict{Symbol,String}()
runtime = ReplaceExample.runtime(role; data_dir, endpoints, token=ENV["HTMXO_SERVICE_TOKEN"])
run_service(runtime; tasks=role === :counter ? ReplaceExample.tasks(data_dir) : nothing)
