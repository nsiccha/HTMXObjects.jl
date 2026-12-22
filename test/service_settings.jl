using TestItemRunner

@testitem "service_settings reads one process's service from its environment" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct SettingsFixture
        @get count() = "3"
        @get view() = dispatch(:GET, "/count")
    end
    plan = service_plan(SettingsFixture, [
        ServiceSlice(:front; routes=[:view], forwards=[:count => :owner]),
        ServiceSlice(:owner; routes=[], internal=[:count]),
    ])
    env(pairs...) = Dict{String,String}(pairs...)
    full = env("HTMXO_SERVICE" => "front", "HTMXO_SERVICE_TOKEN" => "s3cret ",
        "HTMXO_SERVICE_ENDPOINTS" => " owner = http://127.0.0.1:9181/ , other=https://peer.example",
        "HTMXO_SERVICE_CONTRACT" => "v2")
    settings = service_settings(full; contract="v1")
    @test settings.name === :front
    @test settings.token == "s3cret " # as it is set: the peers compare it exactly
    @test settings.contract == "v2"
    @test settings.endpoints == Dict(:owner => "http://127.0.0.1:9181", :other => "https://peer.example")
    @test settings.manifest_dir === nothing
    @test !occursin("s3cret", repr(settings))
    @test !occursin("s3cret", repr("text/plain", settings))

    # No token: the application runs unsplit, also with a role or a contract set.
    @test service_settings(env()) === nothing
    @test service_settings(env("HTMXO_SERVICE" => "front", "HTMXO_SERVICE_TOKEN" => "",
        "HTMXO_SERVICE_CONTRACT" => "v1")) === nothing
    # Another prefix names every variable.
    renamed = service_settings(env("KB_SERVICE" => "owner", "KB_SERVICE_TOKEN" => "t",
        "HTMXO_SERVICE" => "front"); prefix="KB_SERVICE", contract="v1")
    @test (renamed.name, renamed.contract, renamed.endpoints) == (:owner, "v1", Dict{Symbol,String}())

    refused(message, pairs...; kw...) = begin
        err = try
            service_settings(env(pairs...); kw...)
        catch e
            e
        end
        @test err isa ArgumentError
        @test occursin(message, err.msg)
        @test !occursin("s3cret", err.msg)
    end
    token = "HTMXO_SERVICE_TOKEN" => "s3cret"
    name = "HTMXO_SERVICE" => "front"
    peers(spec) = "HTMXO_SERVICE_ENDPOINTS" => spec
    refused("HTMXO_SERVICE does not name", token; contract="v1")
    refused("HTMXO_SERVICE_CONTRACT is not set", token, name)
    refused("HTMXO_SERVICE_ENDPOINTS is set but HTMXO_SERVICE_TOKEN is not", name, peers("owner=http://a"))
    refused("HTMXO_SERVICE_MANIFEST_DIR is set but HTMXO_SERVICE_TOKEN is not", "HTMXO_SERVICE_MANIFEST_DIR" => "/x")
    refused("\"owner\" is not name=origin", token, name, peers("owner"); contract="v1")
    refused("\"owner=\" is not name=origin", token, name, peers("owner="); contract="v1")
    refused("names owner twice", token, name, peers("owner=http://a,owner=http://b"); contract="v1")
    refused("must be an HTTP origin", token, name, peers("owner=http://a/path"); contract="v1")

    # The runtime takes its slice, peers and credentials from them, and writes
    # the manifest a front composes its plan from.
    mktempdir() do dir
        folder = joinpath(dir, "manifests")
        settings = service_settings(merge(full, env("HTMXO_SERVICE_MANIFEST_DIR" => folder,
            "HTMXO_SERVICE_ENDPOINTS" => "owner=http://127.0.0.1:9181")))
        entered = Ref(0)
        runtime = ServiceRuntime(plan, settings, SettingsFixture(); request_timeout=7,
            middleware=[next -> req -> (entered[] += 1; next(req))])
        @test (runtime.name, runtime.token, runtime.contract) == (:front, "s3cret ", "v2")
        @test service_peer(runtime, :owner).origin == "http://127.0.0.1:9181"
        @test runtime.request_timeout == 7
        @test runtime(HTTP.Request("GET", "/nowhere")).status == 404
        @test entered[] == 1
        @test readdir(folder) == ["front.json"]
        @test read_service_manifest(joinpath(folder, "front.json")).service === :front
        called = Ref(false)
        ServiceRuntime(_ -> (called[] = true), plan, settings, SettingsFixture())
        @test called[]
        @test_throws "takes token from its settings" ServiceRuntime(plan, settings, SettingsFixture(); token="t")
    end
    # What the plan needs and the settings lack is still refused.
    unknown = service_settings(merge(full, env("HTMXO_SERVICE" => "typo")))
    @test_throws "unknown service" ServiceRuntime(plan, unknown, SettingsFixture())
    lonely = service_settings(env(token, name); contract="v1")
    @test_throws "missing endpoint for service owner" ServiceRuntime(plan, lonely, SettingsFixture())
end

@testitem "dispatch's peer_timeout bounds one call to another service, not a local one" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:unit, :server] begin
    @htmx struct PeerTimeoutFixture
        @fresh @get nap() = (sleep(3); "rested")
        @fresh @get here() = (sleep(1.5); "local")
        @fresh @get plain() = dispatch(:GET, "/nap")
        @fresh @get short() = dispatch(:GET, "/nap"; peer_timeout=0.5)
        @fresh @get long() = dispatch(:GET, "/nap"; peer_timeout=60)
        @fresh @get own() = dispatch(:GET, "/here"; peer_timeout=0.5)
    end
    plan = service_plan(PeerTimeoutFixture, [
        ServiceSlice(:front; routes=[:plain, :short, :long, :own], internal=[:here], forwards=[:nap => :owner]),
        ServiceSlice(:owner; routes=[], internal=[:nap]),
    ])
    port = free_port()
    app = PeerTimeoutFixture()
    owner = ServiceRuntime(plan, :owner, app; token="t", contract="v1")
    server = HTTP.serve!(owner, "127.0.0.1", port; verbose=false)
    front(timeout) = ServiceRuntime(plan, :front, app; token="t", contract="v1",
        endpoints=Dict(:owner => "http://127.0.0.1:$port"), request_timeout=timeout)
    answer(runtime, path) = (r = runtime(HTTP.Request("GET", path)); (r.status, String(r.body)))
    try
        patient, hasty = front(60), front(0.5)
        # Compile both paths first, so that only the wait is timed.
        @test answer(patient, "/plain") == (200, "rested")
        # Shorter than the runtime's own limit.
        status, body = answer(patient, "/short")
        @test status == 502
        @test occursin("the operation outcome may be unknown", body)
        # Longer than it.
        @test answer(hasty, "/plain")[1] == 502
        @test answer(hasty, "/long") == (200, "rested")
        # A route this process answers itself runs to its end.
        @test answer(patient, "/own") == (200, "local")
    finally
        close(server)
    end
    route!(PeerTimeoutFixture())
    @test String(dispatch(:GET, "/here"; peer_timeout=0.5).body) == "local"
    for bad in (0, -1, Inf, NaN, true, "1")
        @test_throws "peer_timeout must be a finite, positive number" dispatch(:GET, "/here"; peer_timeout=bad)
    end
end
