using TestItemRunner

@testitem "service precompilation selects package routes without running their bodies" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    const calls = Ref(0)
    @htmx struct CompileLeaf
        @get index(id::String; view::String="table") = (calls[] += 1; id * view)
    end
    @htmx struct CompileRoot
        @param customer::String = ""
        @get summary(; limit::Int=20) = (calls[] += 1; string(limit))
        @fresh @get status() = (calls[] += 1; JSONResponse((; sample=true)))
        @post summary(; title::String, score::Int=0) = (calls[] += 1; title * string(score))
        @include detail = CompileLeaf()
        @include docs = SwaggerRoutes()
    end
    own = Set([(:GET, "/summary"), (:POST, "/summary"), (:GET, "/status"), (:GET, "/detail/{id}")])
    all_routes = union(own, [(:GET, "/docs")])
    selected(rows) = Set((r.verb, r.path) for r in rows)
    manifest = service_manifest(CompileRoot; name=:site)
    @test selected(manifest.routes) == all_routes
    @test selected(precompile_routes!(CompileRoot)) == own
    @test selected(precompile_service(CompileRoot, manifest)) == own
    @test only(precompile_routes!(CompileRoot, "/docs")).path == "/docs"
    extra = precompile_service(CompileRoot, manifest; compile=["/docs", :status])
    @test selected(extra) == all_routes && length(extra) == length(all_routes)
    plan = service_plan(CompileRoot, [ServiceSlice(:site; routes=[r"^/"])])
    @test selected(precompile_routes!(plan, :site)) == own
    pinned = service_plan(CompileRoot, [ServiceSlice(:site; routes=[r"^/"], compile=["/docs"])])
    @test only(precompile_routes!(pinned, :site)).path == "/docs"
    summary_post = only(select_routes(CompileRoot; verb=:POST, names=:summary))
    @test HTMXObjects._route_keyword_type(CompileRoot, summary_post) === typeof((; title="", score=0))
    @test calls[] == 0

    runtime = ServiceRuntime(plan, :site, CompileRoot(); token="test", contract="compile/1",
                             operation_policy=:blocking)
    @test occursin("API docs", String(runtime(HTTP.Request("GET", "/docs")).body))
    @test String(runtime(HTTP.Request("GET", "/detail/a")).body) == "atable"
    @test String(runtime(HTTP.Request("GET", "/summary")).body) == "20"
    @test occursin("sample", String(runtime(HTTP.Request("GET", "/status")).body))
    @test String(runtime(HTTP.Request("POST", "/summary", ["Content-Type" =>
        "application/x-www-form-urlencoded"], "title=example")).body) == "example0"
    @test calls[] == 4
    @test drain_service!(runtime; timeout=1)
end

@testitem "a service manifest describes a slice without constructing or running it" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    import JSON
    runs = Ref(0)
    @htmx struct ManifestWriter
        @get status() = (runs[] += 1; "ok")
        @post append(; value::Int) = (runs[] += 1; string(value))
        @get assess() = (runs[] += 1; "0")
        @get rows(id::Int, page::Int=1) = (runs[] += 1; string(id, ":", page))
        @get export_rows() = (runs[] += 1; "rows")
    end
    manifest = service_manifest(ManifestWriter; name=:writer,
        routes=[:status, :append, :rows, :export_rows], internal=[:assess],
        forwards=["GET /forecast" => :reader, (:POST, "/notify")],
        owns=[:stream], resources=[:stream => [:append, :assess]],
        tasks=[:compactor => :stream], streams=[:export_rows])
    @test runs[] == 0
    @test manifest.service === :writer
    @test manifest.root == join((string.(fullname(parentmodule(ManifestWriter)))..., "ManifestWriter"), ".")
    @test manifest.htmxobjects == string(pkgversion(HTMXObjects))
    @test [(r.verb, r.path) for r in manifest.routes] ==
          [(:GET, "/assess"), (:GET, "/export_rows"), (:GET, "/rows/{id}/{page}"),
           (:GET, "/status"), (:POST, "/append")]
    byname = Dict(r.name => r for r in manifest.routes)
    @test byname[:assess].exposure === :internal
    @test byname[:status].exposure === :public
    @test byname[:append].resources == [:stream]
    @test byname[:assess].resources == [:stream]
    @test isempty(byname[:status].resources)
    @test byname[:export_rows].kind === :stream
    @test byname[:status].kind === :http
    @test [(p.name, p.required) for p in byname[:rows].params] == [(:id, true), (:page, false)]
    @test [(f.verb, f.path, f.destination) for f in manifest.forwards] ==
          [(:GET, "/forecast", :reader), (:POST, "/notify", nothing)]
    @test manifest.owns == [:stream]
    @test manifest.tasks == [(; name=:compactor, resource=:stream)]
    @test length(manifest.contract) == 64

    # The JSON form round-trips exactly, and a file never appears half-written.
    dir = mktempdir()
    path = write_service_manifest(joinpath(dir, "writer.json"), manifest)
    @test readdir(dir) == ["writer.json"]
    document = JSON.parse(read(path, String))
    @test document["schema"] == "htmxobjects.service-manifest/v1"
    @test document["contract"] == manifest.contract
    @test read_service_manifest(path) == manifest

    # Written again, it keeps its permission bits, and no reader finds it
    # missing or half-written. Needs a second thread to read during a write.
    chmod(path, 0o640)
    if Threads.nthreads() > 1
        text = read(path, String)
        stop, caught = Threads.Atomic{Bool}(false), Threads.Atomic{Int}(0)
        reader = Threads.@spawn while !stop[]
            seen = try read(path, String) catch err; err isa SystemError || rethrow(); "" end
            seen == text || Threads.atomic_add!(caught, 1)
        end
        try
            foreach(_ -> write_service_manifest(path, manifest), 1:500)
        finally
            stop[] = true
            wait(reader)
        end
        @test caught[] == 0
    else
        write_service_manifest(path, manifest)
    end
    Sys.iswindows() || @test filemode(path) & 0o777 == 0o640
    @test readdir(dir) == ["writer.json"]

    # The contract follows the interface, not the HTMXObjects version or root name.
    same = service_manifest(ManifestWriter; name=:writer,
        routes=[:status, :append, :rows, :export_rows], internal=[:assess],
        forwards=[(:POST, "/notify"), "GET /forecast" => :reader],
        owns=[:stream], resources=[:stream => [:append, :assess]],
        tasks=[:compactor => :stream], streams=[:export_rows])
    @test same.contract == manifest.contract
    other = service_manifest(ManifestWriter; name=:writer,
        routes=[:status, :append, :rows], internal=[:assess],
        forwards=["GET /forecast" => :reader, (:POST, "/notify")],
        owns=[:stream], resources=[:stream => [:append, :assess]], tasks=[:compactor => :stream])
    @test other.contract != manifest.contract

    # An edited file no longer matches its contract and is refused.
    document["routes"][1]["path"] = "/assessed"
    write(path, JSON.json(document))
    @test_throws ArgumentError read_service_manifest(path)
    document = JSON.parse(JSON.json(HTMXObjects._service_manifest_value(manifest)))
    document["schema"] = "htmxobjects.service-manifest/v0"
    write(path, JSON.json(document))
    @test_throws ArgumentError read_service_manifest(path)

    # Ownership is declared where the routes are: a service executes only the
    # resources it owns, and its tasks run only on owned resources.
    @test_throws ArgumentError service_manifest(ManifestWriter; name=:w,
        routes=[:append], resources=[:stream => [:append]])
    @test_throws ArgumentError service_manifest(ManifestWriter; name=:w,
        routes=[:status], tasks=[:compactor => :stream])
    @test_throws ArgumentError service_manifest(ManifestWriter; name=:w,
        routes=[:status], forwards=["GET /x", (:GET, "/x")])
    @test_throws ArgumentError service_manifest(ManifestWriter; name=:w,
        routes=[:status], forwards=["GET /x" => :w])
    @test_throws ArgumentError service_manifest(ManifestWriter; name=:w, routes=[:missing])
    @test runs[] == 0
end

@testitem "manifest-composed plans serve a slice's own streams and keep boundaries buffered" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server, :sse, :ws] begin
    @htmx struct ManifestStreams
        @ws echo() = for msg in __ws__
            HTTP.WebSockets.send(__ws__, String(msg) * "!")
        end
        @sse ticks(; n::Int=2) = begin
            for i in 1:n
                HTTP.WebSockets.send(__sse__, "tick $i")
            end
            "done $n"
        end
        @fresh @get status() = "ok"
    end
    manifest = service_manifest(ManifestStreams; name=:streams)
    @test Dict(r.name => r.kind for r in manifest.routes) ==
          Dict(:echo => :ws, :ticks => :sse, :status => :http)
    # A stream answers its own public connection; boundaries are buffered calls.
    @test_throws ArgumentError service_manifest(ManifestStreams; name=:s,
        routes=[:status], internal=[:ticks])
    @test_throws ArgumentError service_manifest(ManifestStreams; name=:s,
        routes=[:status], forwards=["SSE /ticks"])
    # `streams` marks executed HTTP routes only.
    @test_throws ArgumentError service_manifest(ManifestStreams; name=:s, streams=[:ticks])
    @test_throws ArgumentError service_manifest(ManifestStreams; name=:s,
        routes=[:status], streams=[:status, :echo])
    # A manifest naming a reserved service route is refused when composed.
    reserved = HTMXObjects._service_manifest_route(
        (; verb=:GET, path="/__htmxobjects/services/manifest", name=:m, params=NamedTuple[]),
        :public, Symbol[], :http)
    @test_throws ArgumentError service_plan([HTMXObjects._service_build_manifest(:s, manifest.root,
        [reserved], NamedTuple[], Symbol[], NamedTuple[])])
    @test [r.name for r in service_warm_routes(ManifestStreams, manifest)] == [:status]

    plan = service_plan([manifest])
    runtime = ServiceRuntime(plan, :streams, ManifestStreams(); token="t", contract="c")
    @test precompile_service(ManifestStreams, manifest) isa Vector
    port = free_port()
    server = serve(runtime; port, async=true, access_log=nothing, operation_log=nothing,
        runtime_tracking=false)
    read_limit = pkgversion(HTTP) >= v"2" ? (; request_timeout=30) : (; readtimeout=30)
    try
        @test HTTP.WebSockets.open("ws://127.0.0.1:$port/echo") do ws
            HTTP.WebSockets.send(ws, "ping")
            String(HTTP.WebSockets.receive(ws))
        end == "ping!"
        r = HTTP.get("http://127.0.0.1:$port/ticks?n=2"; retry=false, read_limit...)
        @test r.status == 200
        @test HTTP.header(r, "X-HTMXO-Service-Generation") == runtime.generation
        @test occursin("data: tick 2", String(r.body))
        @test service_observations(runtime).snapshot.manifest == manifest.contract
    finally
        @test drain_service!(runtime; timeout=10)
        close(server)
    end
end

@testitem "manifests derived from a single-root plan compose into the same plan" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct ManifestRoundTrip
        @get pure(x::Int=1) = string(2x)
        @get assess() = "assessed"
        @post append(; value::Int) = string(value)
        @get forecast() = dispatch(:GET, "/assess")
        @include item(key::String) = begin
            @get read() = string(key)
        end
    end
    plan = service_plan(ManifestRoundTrip, [
        ServiceSlice(:writer; routes=[:pure, :append], internal=[:assess], owns=[:stream],
                     tasks=[:compactor => :stream]),
        ServiceSlice(:reader; routes=[:pure, :forecast, :read, :assess],
                     forwards=[:assess => :writer]),
    ]; resources=[:stream => [:append, :assess]])
    manifests = [service_manifest(plan, name) for name in (:writer, :reader)]
    @test manifests[1] === only(filter(s -> s.name === :writer, plan.slices)).manifest
    reader = manifests[2]
    @test only(reader.forwards) == (; verb=:GET, path="/assess", destination=:writer, exposure=:public)
    @test manifests[1].tasks == [(; name=:compactor, resource=:stream)]
    # A mount's parameter belongs to the mount prefix, not to the route's own parameters.
    mounted = only(r for r in reader.routes if r.name === :read)
    @test mounted.path == "/item/{key}/read" && isempty(mounted.params)

    composed = service_plan(manifests; resources=[:stream])
    @test composed.root === nothing
    keyset(routes) = Set((r.verb, r.path) for r in routes)
    for name in (:writer, :reader)
        a = only(filter(s -> s.name === name, plan.slices))
        b = only(filter(s -> s.name === name, composed.slices))
        @test keyset(a.public) == keyset(b.public)
        @test keyset(a.local_routes) == keyset(b.local_routes)
        @test a.forwards == b.forwards
        @test a.owns == b.owns
        @test a.tasks == b.tasks
        @test b.manifest == a.manifest
        @test b.execution === nothing
    end
    @test [(r.name, r.owner) for r in composed.resources] == [(:stream, :writer)]
    @test keyset(only(composed.resources).routes) == keyset(only(plan.resources).routes)
    # The topology is the same projection either way.
    project(t) = (Set((s.name, Set((o.verb, o.path, o.role, o.exposure) for o in s.operations), length(s.resources))
                      for s in t.services),
                  length(t.connections), [(r.name, length(r.routes)) for r in t.resources])
    @test project(service_topology(composed)) == project(service_topology(plan))
    view = sprint(show, MIME"text/html"(), service_topology_view(composed))
    @test occursin("reader", view) && occursin("writer", view)

    # The composed plan runs the same routes; a single-root plan still works as before.
    app = ManifestRoundTrip()
    for p in (plan, composed)
        runtime = ServiceRuntime(p, :writer, app; token="t", contract="c")
        @test String(runtime(HTTP.Request("GET", "/pure/4")).body) == "8"
        @test runtime(HTTP.Request("GET", "/assess")).status == 404
        @test runtime(HTTP.Request("POST", "/append?value=3")).status == 200
        @test service_manifest(runtime).manifest == manifests[1]
        @test service_observations(runtime).snapshot.manifest == manifests[1].contract
        reader_runtime = ServiceRuntime(p, :reader, app; token="t", contract="c",
            endpoints=Dict(:writer => "http://127.0.0.1:1"))
        @test String(reader_runtime(HTTP.Request("GET", "/item/k/read")).body) == "k"
        @test reader_runtime(HTTP.Request("POST", "/append?value=3")).status == 404
    end
    @test_throws ArgumentError precompile_routes!(composed, :writer)
    @test_throws ArgumentError service_warm_routes(composed, :reader)
    @test Set(r.name for r in service_warm_routes(plan, :reader)) == Set([:pure, :forecast, :read])
    @test Set(r.name for r in service_warm_routes(plan, :writer)) == Set([:pure])
    @test Set(r.name for r in service_warm_routes(plan, :writer; resources=true)) == Set([:pure])
end

@testitem "composing manifests refuses conflicts and unresolved ownership" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct ManifestConflictA
        @get shared() = "a"
        @get item(id::Int) = string(id)
        @post write(; value::Int) = string(value)
        @get read() = "a"
    end
    @htmx struct ManifestConflictB
        @get shared() = "b"
        @get item(key::String) = key
        @post write(; value::Int) = string(value)
        @get read() = "b"
        @get item_other(id::Int, page::Int=1) = string(id)
    end
    m(T, name; kw...) = service_manifest(T; name, kw...)
    a = m(ManifestConflictA, :a; routes=[:shared])
    b = m(ManifestConflictB, :b; routes=[:shared])
    # Overlapping pure routes are fine, as in single-root plans.
    @test length(service_plan([a, b]).slices) == 2
    @test_throws ArgumentError service_plan([a, m(ManifestConflictB, :a; routes=[:shared])])
    @test_throws ArgumentError service_plan(ServiceManifest[])
    # Templates the router cannot tell apart.
    @test_throws ArgumentError service_plan([m(ManifestConflictA, :a; routes=[:item]),
                                             m(ManifestConflictB, :b; routes=[:item])])
    # A mutation executes in at most one service.
    @test_throws ArgumentError service_plan([m(ManifestConflictA, :a; routes=[:write]),
                                             m(ManifestConflictB, :b; routes=[:write])])
    # Exactly one owner per resource, and only the owner executes its routes.
    @test_throws ArgumentError service_plan([m(ManifestConflictA, :a; routes=[:shared], owns=[:r]),
                                             m(ManifestConflictB, :b; routes=[:shared], owns=[:r])])
    @test_throws ArgumentError service_plan([a, b]; resources=[:unowned])
    owner = m(ManifestConflictA, :a; routes=[:read], owns=[:r], resources=[:r => [:read]])
    @test_throws ArgumentError service_plan([owner, m(ManifestConflictB, :b; routes=[:read])])
    @test service_plan([owner, m(ManifestConflictB, :b; routes=[:shared], forwards=["GET /read"])];
                       resources=[:r]).slices[2].forwards == Dict((:GET, "/read") => :a)
    # Forwards resolve to exactly one executing service.
    @test_throws ArgumentError service_plan([a, m(ManifestConflictB, :b; routes=[:shared],
                                                 forwards=["GET /nowhere"])])
    @test_throws ArgumentError service_plan([a, m(ManifestConflictB, :b; routes=[:read],
                                                 forwards=["GET /read" => :missing])])
    @test_throws ArgumentError service_plan([a, m(ManifestConflictB, :b; routes=[:read],
                                                 forwards=["GET /read" => :a])])
    c = m(ManifestConflictB, :c; routes=[:read])
    d = m(ManifestConflictA, :d; routes=[:read])
    caller = m(ManifestConflictB, :caller; routes=[:shared], forwards=["GET /read"])
    @test_throws ArgumentError service_plan([c, d, caller])
    named = m(ManifestConflictB, :caller; routes=[:shared], forwards=["GET /read" => :d])
    resolved = service_plan([c, d, named])
    slice = only(filter(s -> s.name === :caller, resolved.slices))
    @test slice.forwards == Dict((:GET, "/read") => :d)
    @test only(slice.manifest.forwards).destination === :d
    # A route at a reserved service path cannot be described.
    @htmx struct ManifestReservedApp
        @include __htmxobjects = begin
            @include services = begin
                @get manifest() = "collision"
            end
        end
    end
    @test_throws ArgumentError service_manifest(ManifestReservedApp; name=:r)
end

@testitem "a runtime from a composed plan loads only its own root and checks peers' manifests" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    module ManifestWriterPackage
        using HTMXObjects
        const values = Float64[]
        @htmx struct Writer
            @post append(; value::Float64) = (push!(values, value); string(length(values)))
            @get assess() = JSONResponse((; total=sum(values; init=0.0)))
            @get status() = "writer"
        end
        manifest() = service_manifest(Writer; name=:writer, routes=[:append, :status],
            internal=[:assess], owns=[:stream], resources=[:stream => [:append, :assess]])
    end
    module ManifestReaderPackage
        using HTMXObjects
        import JSON
        @htmx struct Reader
            @get forecast(; scale::Float64=2.0) = begin
                answer = dispatch(:GET, "/assess")
                answer.status == 200 || return answer
                string(JSON.parse(String(answer.body))["total"] * scale)
            end
            @get status() = "reader"
        end
        manifest() = service_manifest(Reader; name=:reader, forwards=["GET /assess"])
    end
    dir = mktempdir()
    write_service_manifest(joinpath(dir, "writer.json"), ManifestWriterPackage.manifest())
    write_service_manifest(joinpath(dir, "reader.json"), ManifestReaderPackage.manifest())
    # Each process composes the plan from the files alone.
    plan = service_plan([read_service_manifest(joinpath(dir, "writer.json")),
                         read_service_manifest(joinpath(dir, "reader.json"))])
    @test only(filter(s -> s.name === :reader, plan.slices)).forwards == Dict((:GET, "/assess") => :writer)

    # The wrong package, or a package that moved on since its manifest, is refused.
    @test_throws ArgumentError ServiceRuntime(plan, :writer, ManifestReaderPackage.Reader();
        token="t", contract="c")
    stale = HTMXObjects._service_build_manifest(:writer, ManifestWriterPackage.manifest().root,
        vcat(ManifestWriterPackage.manifest().routes,
             [(; verb=:GET, path="/gone", name=:gone, kind=:http, exposure=:public,
                 params=NamedTuple[], resources=Symbol[])]),
        NamedTuple[], [:stream], NamedTuple[])
    @test_throws ArgumentError ServiceRuntime(service_plan([stale]), :writer,
        ManifestWriterPackage.Writer(); token="t", contract="c")
    @test_throws ArgumentError precompile_service(ManifestWriterPackage.Writer, stale)

    port = free_port()
    writer = ServiceRuntime(plan, :writer, ManifestWriterPackage.Writer(); token="t", contract="c")
    server = HTTP.serve!(writer, "127.0.0.1", port; verbose=false)
    origin = "http://127.0.0.1:$port"
    reader = ServiceRuntime(plan, :reader, ManifestReaderPackage.Reader(); token="t", contract="c",
        endpoints=Dict(:writer => origin))
    try
        @test writer(HTTP.Request("POST", "/append?value=1.5")).status == 200
        @test writer(HTTP.Request("POST", "/append?value=2.5")).status == 200
        answer = reader(HTTP.Request("GET", "/forecast?scale=3"))
        @test answer.status == 200
        @test String(answer.body) == "12.0"
        @test reader(HTTP.Request("GET", "/assess")).status == 404
        @test HTTP.request("GET", origin * "/assess"; status_exception=false).status == 404
        # The manifest route answers authenticated peers only.
        @test HTTP.request("GET", origin * "/__htmxobjects/services/manifest";
                           status_exception=false).status == 403
        # A process's first remote reads compile their path; under host load that
        # can exceed the 2 s default, as in the other first-observation tests.
        read = service_manifest(reader; peer=:writer, timeout=30)
        @test read.status === :ok
        @test read.manifest == only(filter(s -> s.name === :writer, plan.slices)).manifest
        @test service_manifest(reader; peer=:writer, origin="http://127.0.0.1:1").status === :unavailable
        wrong = ServiceRuntime(plan, :reader, ManifestReaderPackage.Reader(); token="t", contract="other",
            endpoints=Dict(:writer => origin))
        @test service_manifest(wrong; peer=:writer, timeout=30).status === :incompatible
        observed = service_observations(reader; peer=:writer, timeout=30)
        @test observed.status === :ok
        @test observed.snapshot["manifest"] == read.manifest.contract
        @test precompile_service(ManifestReaderPackage.Reader, ManifestReaderPackage.manifest()) isa Vector
        @test [r.name for r in service_warm_routes(ManifestWriterPackage.Writer,
            ManifestWriterPackage.manifest())] == [:status]
        mount_service_monitor!(reader)
        topology = reader(HTTP.Request("GET", "/services/topology"))
        @test topology.status == 200
    finally
        close(server)
    end
end

@testitem "service packages build, load and serve only their own slice" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    import JSON
    import Random
    # Work on a copy, so the edit below never touches the repository.
    root = mktempdir()
    example = joinpath(root, "service_packages")
    cp(joinpath(@__DIR__, "..", "examples", "service_packages"), example)
    env = joinpath(root, "env")
    mkpath(env)
    project = dirname(Base.active_project())
    for file in ("Project.toml", "Manifest.toml", "LocalPreferences.toml")
        isfile(joinpath(project, file)) && cp(joinpath(project, file), joinpath(env, file))
    end
    depot = joinpath(root, "depot")
    child_env = ["JULIA_LOAD_PATH" => HTMXObjects._test_load_path(Sys.iswindows()),
                 "JULIA_PKG_PRECOMPILE_AUTO" => "0",
                 # New package images go to a private depot; packages and registries are read from
                 # this process's depots. They are listed: from Julia 1.11 on, a trailing empty
                 # entry expands without the user depot, which holds the registries.
                 "JULIA_DEPOT_PATH" => join([depot; DEPOT_PATH], Sys.iswindows() ? ';' : ':'),
                 "HTMXO_SERVICE_TOKEN" => Random.randstring(32)]
    julia(args...) = addenv(`$(Base.julia_cmd()) --startup-file=no --project=$env $args`, child_env...)
    function run_logged(cmd, name)
        log = joinpath(root, name * ".log")
        ok = open(io -> success(pipeline(cmd; stdout=io, stderr=io)), log, "w")
        ok || error("$name failed:\n" * read(log, String))
        log
    end
    # The copied manifest may name this checkout by a relative path.
    packages = [pkgdir(HTMXObjects); [joinpath(example, p) for p in ("SharedCore", "WriterService", "ReaderService")]]
    run_logged(julia("-e", "using Pkg; Pkg.offline(true); Pkg.develop([PackageSpec(path=p) for p in ARGS])",
                     packages...), "develop")
    script = joinpath(example, "serve.jl")
    manifests = joinpath(root, "manifests")
    mkpath(manifests)
    timings = Dict{String,Float64}()
    for role in ("writer", "reader")
        timings[role] = @elapsed run_logged(julia("--threads=2,1", script, "manifest", role, manifests),
                                            "manifest-$role")
    end
    @test sort!(readdir(manifests)) == ["reader.json", "writer.json"]
    stale(name) = begin
        code = "id = Base.identify_package($(repr(name))); print(Base.isprecompiled(id))"
        read(julia("-e", code), String) == "false"
    end
    @test !any(stale, ("SharedCore", "WriterService", "ReaderService"))

    children = []
    function start(role, port; writer_url="")
        control = mkpath(joinpath(root, "control-" * role))
        log = joinpath(control, "server.log")
        io = open(log, "w")
        args = isempty(writer_url) ? () : (writer_url,)
        process = run(pipeline(julia("--threads=2,1", script, "run", role, string(port), manifests,
                                     control, args...); stdout=io, stderr=io); wait=false)
        child = (; role, process, control, log, io, url="http://127.0.0.1:$port")
        push!(children, child)
        child
    end
    function await_file(child, name; timeout=600)
        path = joinpath(child.control, name)
        timedwait(() -> isfile(path) || process_exited(child.process), timeout; pollint=0.05) === :ok &&
            isfile(path) || error("$(child.role) did not write $name:\n" * read(child.log, String))
        JSON.parse(read(path, String))
    end
    request(child, path; method="GET") = HTTP.request(method, child.url * path;
        status_exception=false, retry=false)
    try
        writer = start("writer", free_port())
        reader = start("reader", free_port(); writer_url=writer.url)
        writer_ready, reader_ready = await_file(writer, "ready.json"), await_file(reader, "ready.json")
        # Neither process loads the other service's package.
        @test writer_ready["loaded"] == ["SharedCore", "WriterService"]
        @test reader_ready["loaded"] == ["ReaderService", "SharedCore"]
        @test writer_ready["manifest"] == read_service_manifest(joinpath(manifests, "writer.json")).contract
        for (sequence, value) in enumerate((2.0, 4.0))
            @test request(writer, "/append?sequence=$sequence&value=$value"; method="POST").status == 200
        end
        forecast = request(reader, "/forecast?scale=3")
        @test forecast.status == 200
        @test JSON.parse(String(forecast.body)) == Dict("sequence" => 2, "forecast" => 27.0)
        @test request(reader, "/assess").status == 404
        @test request(reader, "/append?sequence=3&value=1"; method="POST").status == 404
        for child in children
            touch(joinpath(child.control, "drain"))
            @test await_file(child, "drain.json")["drained"] == true
            wait(child.process)
        end
    finally
        for child in children
            process_running(child.process) && kill(child.process)
            close(child.io)
        end
    end

    # Editing one service package leaves the shared core and the other service built.
    open(joinpath(example, "ReaderService", "src", "ReaderService.jl"), "a") do io
        println(io, "\n# an edit to the reader only")
    end
    @test stale("ReaderService")
    @test !stale("WriterService")
    @test !stale("SharedCore")
    rebuild = @elapsed run_logged(julia("-e", "using ReaderService"), "rebuild-reader")
    @test !stale("ReaderService")
    @info "service package build receipts" first_manifest_seconds=timings rebuild_reader_seconds=rebuild
end

@testitem "service manifests carry mounts and raw handlers through JSON and plan composition" setup=[HTMXOTestImports] tags=[:unit] begin
    import JSON

    @htmx struct ManifestMountRead
        @get p() = "proxy-list"
    end
    @htmx struct ManifestMountControl
        @post save(; v::String) = "saved:" * v
    end
    @htmx struct ManifestMountWhole
        @get p() = "proxy-list"
        @post save(; v::String) = "saved:" * v
    end

    m_read = service_manifest(ManifestMountRead; name=:readfront, routes=[:p],
        mounts=["/vendor", "docs/"])
    m_ctrl = service_manifest(ManifestMountControl; name=:control, routes=[:save],
        owns=[:proxy], handlers=["* /p/{slug}", "* /p/{slug}/**"],
        resources=[:proxy => [:save, "* /p/{slug}", "* /p/{slug}/**"]])

    @test m_read.mounts == ["/docs", "/vendor"] || m_read.mounts == ["/vendor", "/docs"]
    @test Set(m_read.mounts) == Set(["/vendor", "/docs"])
    @test [(h.verb, h.path, h.resources) for h in m_ctrl.handlers] ==
        [(:*, "/p/{slug}", [:proxy]), (:*, "/p/{slug}/**", [:proxy])]

    # Contract hash changes when mounts or handlers change.
    m_read_plain = service_manifest(ManifestMountRead; name=:readfront, routes=[:p])
    m_ctrl_plain = service_manifest(ManifestMountControl; name=:control, routes=[:save],
        owns=[:proxy], resources=[:proxy => [:save]])
    @test m_read.contract != m_read_plain.contract
    @test m_ctrl.contract != m_ctrl_plain.contract

    # JSON round-trip preserves mounts, handlers, resources and contract hash,
    # and older JSON manifests omitting "mounts"/"handlers" still validate.
    dir = mktempdir()
    try
        p_read = write_service_manifest(joinpath(dir, "readfront.json"), m_read)
        p_ctrl = write_service_manifest(joinpath(dir, "control.json"), m_ctrl)
        @test read_service_manifest(p_read) == m_read
        @test read_service_manifest(p_ctrl) == m_ctrl

        plain_path = write_service_manifest(joinpath(dir, "plain.json"), m_read_plain)
        raw_json = JSON.parse(read(plain_path, String))
        delete!(raw_json, "mounts")
        delete!(raw_json, "handlers")
        legacy_path = joinpath(dir, "legacy.json")
        write(legacy_path, JSON.json(raw_json))
        @test read_service_manifest(legacy_path) == m_read_plain

        # Composed plan matches single-root plan in topology and runtime execution.
        composed = service_plan([read_service_manifest(p_read), read_service_manifest(p_ctrl)])
        whole = service_plan(ManifestMountWhole, [
            ServiceSlice(:readfront; routes=[:p], mounts=["/vendor", "/docs"]),
            ServiceSlice(:control; routes=[:save], owns=[:proxy],
                handlers=["* /p/{slug}", "* /p/{slug}/**"]),
        ]; resources=[:proxy => [:save, "* /p/{slug}", "* /p/{slug}/**"]])

        @test composed.root === nothing
        @test service_topology(composed).services ==
            [(; id=s.id, name=s.name, operations=s.operations, resources=s.resources)
             for s in service_topology(composed).services]
        operations(plan, name) = [(op.verb, op.path) for op in only(service for service in
            service_topology(plan).services if service.name === name).operations]
        for name in (:readfront, :control)
            @test operations(composed, name) == operations(whole, name)
        end
        @test composed.descriptor.metadata.statistics.routes == 6
        for plan in (composed, whole)
            @test count(edge -> edge.kind === :guards, plan.descriptor.edges) == 3
        end
        @test length(only(composed.resources).handlers) == 2

        docs_dir = mktempdir()
        try
            write(joinpath(docs_dir, "guide.txt"), "composed-guide")
            proxy_fn(req) = HTTP.Response(200, "composed:" * req.target)
            handlers = ["* /p/{slug}" => proxy_fn, "* /p/{slug}/**" => proxy_fn]
            rf = ServiceRuntime(composed, :readfront, ManifestMountRead();
                    token="tok", contract="m/v1", handlers, warn_unclaimed=false) do r
                staticfiles(r, docs_dir, "/docs")
                vendorfiles(r)
            end
            ctrl = ServiceRuntime(composed, :control, ManifestMountControl();
                token="tok", contract="m/v1", handlers, warn_unclaimed=false)
            @test String(rf(HTTP.Request("GET", "/docs/guide.txt")).body) == "composed-guide"
            @test rf(HTTP.Request("GET", "/vendor/htmx.min.js")).status == 200
            @test String(ctrl(HTTP.Request("POST", "/p/app1/run?__htmxo_poll=x")).body) ==
                "composed:/p/app1/run?__htmxo_poll=x"
        finally
            rm(docs_dir; recursive=true, force=true)
        end

        # Composition rejects cross-manifest conflicts on raw handlers, mounts and resources.
        m_dup = service_manifest(ManifestMountRead; name=:other, routes=[:p],
            handlers=["* /p/{slug}"])
        @test_throws ArgumentError service_plan([m_ctrl, m_dup])

        m_collide_mount = service_manifest(ManifestMountControl; name=:control, routes=[:save],
            handlers=["* /vendor/**"])
        @test_throws ArgumentError service_plan([m_read, m_collide_mount])

        @test_throws ArgumentError service_manifest(ManifestMountRead; name=:readfront, routes=[:p],
            handlers=["GET /x"], resources=[:ghost => ["GET /x"]])

        # Cross-manifest resource violation: control owns :proxy and marks GET /shared
        # as touching :proxy, while readfront also declares GET /shared.
        m_rf_shared = service_manifest(ManifestMountRead; name=:readfront, routes=[:p],
            handlers=["GET /shared"])
        m_ctrl_shared = service_manifest(ManifestMountControl; name=:control, routes=[:save],
            owns=[:proxy], handlers=["GET /shared"],
            resources=[:proxy => [:save, "GET /shared"]])
        @test_throws ArgumentError service_plan([m_rf_shared, m_ctrl_shared])
    finally
        rm(dir; recursive=true, force=true)
    end
end

@testitem "both service plan constructors resolve and persist event listeners" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    import JSON
    @htmx struct ListenerPlan
        @get status() = "ok"
    end
    owner = ServiceSlice(:source; routes=[:status], owns=[:news])
    listener = ServiceSlice(:sink; subscribes=[:news, :news])
    plan = service_plan(ListenerPlan, [owner, listener]; resources=[:news => []])
    source = service_manifest(plan, :source)
    sink = service_manifest(plan, :sink)
    @test sink.subscribes == [:news]
    @test sink == service_manifest(ListenerPlan; name=:sink, routes=[], subscribes=[:news])
    @test sink.contract != service_manifest(ListenerPlan; name=:sink, routes=[]).contract
    mktempdir() do dir
        path = write_service_manifest(joinpath(dir, "sink.json"), sink)
        @test read_service_manifest(path) == sink
        doc = JSON.parse(read(path, String))
        doc["subscribes"] = ["other"]
        write(path, JSON.json(doc))
        @test_throws ArgumentError read_service_manifest(path)
        doc["subscribes"] = "news"
        write(path, JSON.json(doc))
        @test_throws ArgumentError read_service_manifest(path)
        # A v1 manifest with no subscriptions keeps its old contract.
        write_service_manifest(path, source)
        old = JSON.parse(read(path, String))
        delete!(old, "subscribes")
        write(path, JSON.json(old))
        @test read_service_manifest(path) == source
    end
    for p in (plan, service_plan([sink, source]))
        @test only(p.resources).listeners == [:sink]
        t = service_topology(p)
        @test only(t.resources).listeners == [only(s.id for s in t.services if s.name == :sink)]
        @test occursin("Listens to news from source", sprint(show, MIME"text/html"(), service_topology_view(t)))
        @test isempty(t.connections)  # subscriptions do not create an HTTP forward
        @test_throws ArgumentError ServiceRuntime(p, :source, ListenerPlan(); token="t", contract="c")
    end
    # A missing owner must fail at planning, before a runtime can subscribe.
    @test_throws ArgumentError service_plan(ListenerPlan, [listener])
    @test_throws ArgumentError service_plan([sink])
end
