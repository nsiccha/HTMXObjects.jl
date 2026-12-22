# Service settings from the environment: what one process of a split application
# needs to know about its deployment. `ServiceLaunch(...; env)` passes the
# variables on; `service_settings` reads them.

"""
    ServiceSettings

One service process's deployment settings, read by [`service_settings`](@ref)
and used by `ServiceRuntime(plan, settings, app)`: its slice's `name`, the
`token` and `contract` it shares with its peers, their `endpoints`, and
`manifest_dir`, or `nothing`. Printing it leaves the token out.
"""
struct ServiceSettings
    name::Symbol
    token::String
    contract::String
    endpoints::Dict{Symbol,String}
    manifest_dir::Union{Nothing,String}
end

Base.show(io::IO, s::ServiceSettings) = print(io, "ServiceSettings(", repr(s.name),
    "; contract=", repr(s.contract), ", endpoints=", s.endpoints,
    ", manifest_dir=", repr(s.manifest_dir), ", token=<hidden>)")

"""
    service_settings(env=ENV; prefix="HTMXO_SERVICE", contract=nothing)
        -> Union{Nothing,ServiceSettings}

Read this process's service settings from environment variables, or `nothing`
when no token is set: the application then runs unsplit, and its start code
needs no other test.

```julia
settings = service_settings(; contract="shop/v1")
settings === nothing ? serve(; port) :
    serve(ServiceRuntime(shop_plan(), settings, Shop(); middleware); port)
```

| variable | value |
|---|---|
| `HTMXO_SERVICE` | the slice this process serves |
| `HTMXO_SERVICE_TOKEN` | the deployment secret every service shares |
| `HTMXO_SERVICE_ENDPOINTS` | the peers it calls: `name=origin`, separated by commas |
| `HTMXO_SERVICE_CONTRACT` | the contract version; without it, the `contract` keyword |
| `HTMXO_SERVICE_MANIFEST_DIR` | optional: where the runtime writes its manifest, as `<slice>.json` |

`prefix` replaces `HTMXO_SERVICE` in all five names. An empty variable counts as
unset. An incomplete or malformed setting is an `ArgumentError` that says which
one and never shows the token: a token without a slice name or a contract, an
entry that is not `name=origin`, an origin that is not `http(s)://host[:port]`,
a peer named twice, or endpoints or a manifest directory without a token.

A launcher passes the variables with [`ServiceLaunch`](@ref)`(...; env)`.
"""
function service_settings(env=ENV; prefix::AbstractString="HTMXO_SERVICE", contract=nothing)
    names = (; name=prefix, token=prefix * "_TOKEN", endpoints=prefix * "_ENDPOINTS",
        contract=prefix * "_CONTRACT", manifest_dir=prefix * "_MANIFEST_DIR")
    # The token stays as it is set: a front or a peer may read it itself.
    values = map(key -> String(key == names.token ? get(env, key, "") : strip(get(env, key, ""))), names)
    if isempty(values.token)
        # Meant as a service, but it would start as the whole application.
        for key in (:endpoints, :manifest_dir)
            isempty(values[key]) || throw(ArgumentError("$(names[key]) is set but $(names.token) is not"))
        end
        return nothing
    end
    isempty(values.name) && throw(ArgumentError(
        "$(names.token) is set but $(names.name) does not name this process's service"))
    version = isempty(values.contract) ? something(contract, "") : values.contract
    isempty(version) && throw(ArgumentError(
        "$(names.contract) is not set, and service_settings got no contract"))
    ServiceSettings(Symbol(values.name), values.token, String(version),
        _service_settings_endpoints(names.endpoints, values.endpoints),
        isempty(values.manifest_dir) ? nothing : values.manifest_dir)
end

function _service_settings_endpoints(variable, spec)
    endpoints = Dict{Symbol,String}()
    for entry in split(spec, ','; keepempty=false)
        parts = strip.(split(entry, '='; limit=2))
        length(parts) == 2 && !any(isempty, parts) || throw(ArgumentError(
            "$variable: $(repr(strip(entry))) is not name=origin"))
        peer = Symbol(parts[1])
        haskey(endpoints, peer) && throw(ArgumentError("$variable names $peer twice"))
        endpoints[peer] = _service_origin(peer, parts[2])
    end
    endpoints
end

function ServiceRuntime(setup::Union{Nothing,Function}, plan::ServicePlan, settings::ServiceSettings,
        @nospecialize(app); kwargs...)
    given = intersect(keys(kwargs), (:endpoints, :token, :contract))
    isempty(given) || throw(ArgumentError(
        "ServiceRuntime(plan, settings, app) takes $(join(given, ", ", " and ")) from its settings"))
    service = ServiceRuntime(setup, plan, settings.name, app; settings.endpoints, settings.token,
        settings.contract, kwargs...)
    settings.manifest_dir === nothing || write_service_manifest(
        joinpath(mkpath(settings.manifest_dir), "$(service.name).json"), service_manifest(plan, service.name))
    service
end
ServiceRuntime(plan::ServicePlan, settings::ServiceSettings, @nospecialize(app); kwargs...) =
    ServiceRuntime(nothing, plan, settings, app; kwargs...)
