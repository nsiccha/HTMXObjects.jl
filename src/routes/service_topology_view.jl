# The renderer accepts both local named tuples and JSON observation records.
_service_get(value, key, default=nothing) = _architecture_get(value, key, default)
_service_ms(seconds) = seconds === nothing ? "—" : string(round(seconds * 1000; digits=2), " ms")
_service_time(seconds) = seconds === nothing ? "No activity" : string(Dates.unix2datetime(seconds), " UTC")

function _service_observation_state(observation, now, stale_after)
    observation === nothing && return "Not observed"
    status = string(_service_get(observation, :status, :invalid))
    status == "ok" || return get(Dict("unconfigured" => "Endpoint not configured",
        "unavailable" => "Unreachable or timed out", "denied" => "Access denied",
        "incompatible" => "Contract mismatch", "invalid" => "Invalid observation"), status, status)
    now - _service_get(observation, :checked_at, 0) > stale_after && return "Stale observation"
    snapshot = _service_get(observation, :snapshot)
    streams = _service_get(snapshot, :streams, 0)
    suffix = streams > 0 ? string(" · ", streams, streams == 1 ? " open stream" : " open streams") : ""
    _service_get(snapshot, :accepting, false) || return "Responding · draining" * suffix
    (_service_get(snapshot, :active, 0) > 0 ? "Responding · active" : "Responding · idle") * suffix
end

function _service_metric_table(metric)
    metric === nothing && return h.p("No request statistics available.")
    h.table(
        h.thead(h.tr(h.th("Window"), h.th("Calls"), h.th("Completed"),
            h.th("Failures"), h.th("Mean"), h.th("Maximum"))),
        h.tbody([begin
            counts = _service_get(metric, key)
            latency = _service_get(counts, :latency)
            h.tr(h.th(label; scope="row"),
                h.td(_service_get(counts, :requests, 0)),
                h.td(_service_get(counts, :completed, 0)),
                h.td(_service_get(counts, :failures, 0)),
                h.td(_service_ms(_service_get(latency, :mean_seconds))),
                h.td(_service_ms(_service_get(latency, :max_seconds))))
        end for (key, label) in ((:recent, "Last 60 s"), (:lifetime, "This generation"))]...))
end

function _service_task_table(snapshot)
    tasks = _service_get(snapshot, :tasks, ())
    isempty(tasks) && return ""
    h.div(h.h4("Tasks"), h.table(
        h.thead(h.tr(h.th("Task"), h.th("Resource"), h.th("State"), h.th("Started"),
            h.th("Ended"), h.th("Starts"))),
        h.tbody([begin
            failure = _service_get(task, :error)
            resource = _service_get(task, :resource)
            h.tr(h.th(h.code(string(_service_get(task, :name))); scope="row"),
                h.td(resource === nothing ? "local" : string(resource)),
                h.td(string(_service_get(task, :state)),
                    failure === nothing ? "" : h.details(h.summary("Error"), h.pre(failure))),
                h.td(_service_task_time(_service_get(task, :started_at))),
                h.td(_service_task_time(_service_get(task, :ended_at))),
                h.td(_service_get(task, :starts, 0)))
        end for task in tasks]...)))
end
_service_task_time(seconds) = seconds === nothing ? "—" : _service_time(seconds)

function _service_event_table(snapshot)
    events = _service_get(snapshot, :events, ())
    isempty(events) && return ""
    h.div(h.h4("Events"), h.table(
        h.thead(h.tr(h.th("Channel"), h.th("Owner"), h.th("Published"), h.th("Delivered"),
            h.th("Forwarded"), h.th("Coalesced"), h.th("Dropped"), h.th("Pending"),
            h.th("Latency (mean / max)"))),
        h.tbody([begin
            failure = _service_get(event, :last_error)
            latency = _service_get(event, :latency)
            received = _service_get(event, :received, 0)
            h.tr(h.th(h.code(string(_service_get(event, :channel))),
                    h.div(string("Subscribers ", _service_get(event, :subscribers, 0),
                        " · Feeds ", _service_get(event, :feeds, 0))); scope="row"),
                h.td(string(_service_get(event, :owner))),
                h.td(_service_get(event, :published, 0)),
                h.td(_service_get(event, :delivered, 0),
                    received > 0 ? string(" (", received, " from peers)") : "",
                    _service_get(event, :gaps, 0) > 0 ?
                        h.div(string("Delivery gaps: ", _service_get(event, :gaps))) : "",
                    _service_get(event, :subscriber_errors, 0) > 0 ?
                        h.div(string("Subscriber errors: ", _service_get(event, :subscriber_errors))) : ""),
                h.td(_service_get(event, :forwarded, 0)),
                h.td(_service_get(event, :coalesced, 0)),
                h.td(_service_get(event, :dropped, 0),
                    failure === nothing ? "" : h.details(h.summary("Last error"), h.pre(failure))),
                h.td(_service_get(event, :pending, 0)),
                h.td(_service_ms(_service_get(latency, :mean_seconds)), " / ",
                    _service_ms(_service_get(latency, :max_seconds))))
        end for event in events]...)); class="htmxo-service-events")
end

function _service_operation_detail(operation, metric, names)
    destination = _service_get(operation, :destination)
    role = string(_service_get(operation, :role))
    exposure = string(_service_get(operation, :exposure))
    h.details(
        h.summary(h.code(string(_service_get(operation, :verb), " ", _service_get(operation, :path))),
            " · ", exposure, " · ", role,
            destination === nothing ? "" : " → " * names[destination]),
        metric === nothing ? h.p("No request statistics available.") : h.div(
            h.p(string(_service_get(metric, :active, 0), " active · Last activity: ",
                _service_time(_service_get(metric, :last_activity)))),
            _service_metric_table(metric),
            h.p(let counts = _service_get(metric, :lifetime)
                string("Failure totals: ", _service_get(counts, :client_errors, 0), " client errors · ",
                    _service_get(counts, :server_errors, 0), " server errors · ",
                    _service_get(counts, :exceptions, 0), " exceptions · ",
                    _service_get(counts, :transport_errors, 0), " transport failures")
            end)))
end

function _service_topology_styles()
    h.style(Raw("""
.htmxo-services { --htmxo-services-gap: 1rem; }
.htmxo-services > section > div {
    display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 26rem), 1fr));
    gap: var(--htmxo-services-gap); align-items: start;
}
.htmxo-services article { min-width: 0; margin: 0; }
.htmxo-services code { white-space: normal; overflow-wrap: anywhere; }
.htmxo-services article > header h3 { margin-bottom: 0.4rem; }
.htmxo-services table { font-size: 0.85em; }
.htmxo-services .htmxo-service-events { overflow-x: auto; }
.htmxo-services summary code { color: inherit; }
.htmxo-services [data-role="connection"] > header { border-inline-start: 0.25rem solid var(--pico-primary-border); }
.htmxo-services [data-role="connection"] > header a { overflow-wrap: anywhere; }
"""))
end

"""
    service_topology_view(plan_or_topology; observations=(), refresh="", stale_after=30)

Render service blocks, resource ownership and one arrow per forwarding pair.
Operations expand in place to show their complete request statistics. Pass a
collection of [`service_observations`](@ref) results to attach snapshots;
unobserved, failed and stale reads stay distinct from an idle responding peer.
`stale_after` is the snapshot age in seconds at render time. No requests or
application computations occur while rendering. `refresh` optionally supplies
an ordinary link for taking a fresh snapshot in the containing application.
"""
function service_topology_view(plan_or_topology; observations=(), refresh="", stale_after::Real=30)
    isfinite(stale_after) && stale_after > 0 || throw(ArgumentError("stale_after must be finite and positive"))
    topology = plan_or_topology isa ServicePlan ? service_topology(plan_or_topology) : plan_or_topology
    _service_get(topology, :schema) == "htmxobjects.service-topology/v1" ||
        throw(ArgumentError("expected htmxobjects.service-topology/v1"))
    services = _service_get(topology, :services)
    resources = Dict(_service_get(r, :id) => r for r in _service_get(topology, :resources))
    names = Dict(_service_get(s, :id) => string(_service_get(s, :name)) for s in services)
    subscriptions = Dict(id => String[] for id in keys(names))
    for r in values(resources), id in _service_get(r, :listeners, ())
        push!(subscriptions[id], string(_service_get(r, :name), " from ", names[_service_get(r, :owner)]))
    end
    observed = Dict(string(_service_get(o, :service)) => o for o in observations)
    metrics = Dict{String,Any}()
    forwards = Dict{Tuple{String,String},Any}()
    for (name, observation) in observed
        snapshot = _service_get(observation, :snapshot)
        metrics[name] = Dict((string(_service_get(o, :verb)), _service_get(o, :path)) => o
            for o in _service_get(snapshot, :operations, ()))
        for forward in _service_get(snapshot, :forwards, ())
            forwards[(name, string(_service_get(forward, :destination)))] = forward
        end
    end
    now = time()
    blocks = [begin
        id, name = _service_get(service, :id), string(_service_get(service, :name))
        observation = get(observed, name, nothing)
        snapshot = _service_get(observation, :snapshot)
        operations = _service_get(service, :operations)
        operation_metrics = get(metrics, name, Dict())
        owned = _service_get(service, :resources)
        h.article(
            h.header(h.h3(name), h.p(_service_observation_state(observation, now, stale_after))),
            isempty(owned) ? h.p("No owned resources") :
                h.p("Owns: ", join((string(_service_get(resources[r], :name)) for r in owned), ", ")),
            isempty(subscriptions[id]) ? "" :
                h.p("Listens to ", join(sort!(subscriptions[id]), ", ")),
            snapshot === nothing ? "" : h.p(h.small(
                "Generation ", h.code(_service_get(snapshot, :generation)), " · started ",
                _service_time(_service_get(snapshot, :started_at)), " · ",
                _service_get(snapshot, :metrics, false) ? "Statistics enabled" : "Statistics disabled")),
            snapshot === nothing ? "" : _service_task_table(snapshot),
            snapshot === nothing ? "" : _service_event_table(snapshot),
            h.h4("Operations"),
            [_service_operation_detail(op,
                get(operation_metrics, (string(_service_get(op, :verb)), _service_get(op, :path)), nothing), names)
                for op in operations]...;
            id, data_service=name)
    end for service in services]
    connections = [begin
        source, destination = names[_service_get(c, :source)], names[_service_get(c, :destination)]
        metric = get(forwards, (source, destination), nothing)
        peer_gen = metric === nothing ? nothing : _service_get(metric, :peer_generation)
        draining_active = metric === nothing ? 0 : _service_get(metric, :draining_active, 0)
        h.article(
            h.header(h.h3(h.a(source; href="#" * _service_get(c, :source)), " → ",
                h.a(destination; href="#" * _service_get(c, :destination))),
                h.p("Forwards · ", _service_observation_state(get(observed, destination, nothing), now, stale_after))),
            peer_gen === nothing && draining_active == 0 ? "" : h.p(h.small(
                (peer_gen === nothing ? Any["Unpinned peer"] : Any["Pinned generation ", h.code(peer_gen)])...,
                draining_active > 0 ? string(" · ", draining_active, " draining") : "")),
            h.ul([h.li(h.code(string(_service_get(op, :verb), " ", _service_get(op, :path))))
                for op in _service_get(c, :operations)]...),
            _service_metric_table(metric),
            metric === nothing ? "" : h.p(h.small("Last forward: ",
                _service_time(_service_get(metric, :last_activity)))); data_role="connection")
    end for c in _service_get(topology, :connections)]
    h.section(_service_topology_styles(),
        h.header(h.h1("Services"),
            h.p(string(length(services), " services · ", length(connections), " forward connections · ",
                length(resources), " owned resources")),
            isempty(observations) ? h.p("Declarations only; no runtime observations attached.") :
                h.p("Snapshots taken on request. An idle service may still be responding; a failed read is not zero traffic."),
            isempty(refresh) ? "" : h.a("Refresh observations"; href=refresh)),
        h.section(h.h2("Service operations and ownership"), h.div(blocks...)),
        h.section(h.h2("Forward connections"), isempty(connections) ? h.p("No forwarded operations.") : h.div(connections...));
        class="htmxo-services")
end
