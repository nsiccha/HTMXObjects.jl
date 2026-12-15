using TestItemRunner

@testitem "service provenance belongs to each response, not a retained route answer" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    kept = HTTP.Response(202, ["Content-Type" => "text/plain",
        "X-Request-ID" => "route-id", "X-HTMXO-Service-Generation" => "route-generation",
        "Set-Cookie" => "a=1", "Set-Cookie" => "b=2"], "retained answer";
        request=HTTP.Request("GET", "/origin"))
    if hasfield(typeof(kept), :trailers) # HTTP 2.x metadata
        kept.reason = "Retained"
        HTTP.setheader(kept.trailers, "X-Trailer" => "preserved")
        kept.proto_minor = 0
        kept.close = true
        kept.request_url = "http://example.test/origin"
        kept.previous = HTTP.Response(302)
        kept.redirect_count = 1
    end
    original_headers = copy(kept.headers)
    original_fields = map(name -> getfield(kept, name), fieldnames(typeof(kept)))
    @htmx struct SliceRetainedResponse
        answer::HTTP.Response
        @get retained() = answer
    end
    plan = service_plan(SliceRetainedResponse, [ServiceSlice(:reader; routes=[:retained])])
    app = SliceRetainedResponse(kept)
    first_runtime = ServiceRuntime(plan, :reader, app; token="test-token", contract="fixture/v1")
    second_runtime = ServiceRuntime(plan, :reader, app; token="test-token", contract="fixture/v1")
    first_response = first_runtime(HTTP.Request("GET", "/retained", ["X-Request-ID" => "first"]))
    second_response = second_runtime(HTTP.Request("GET", "/retained", ["X-Request-ID" => "second"]))

    @test HTTP.header(first_response, "X-Request-ID") == "first"
    @test HTTP.header(second_response, "X-Request-ID") == "second"
    @test HTTP.header(first_response, "X-HTMXO-Service-Generation") == first_runtime.generation
    @test HTTP.header(second_response, "X-HTMXO-Service-Generation") == second_runtime.generation
    @test kept.headers == original_headers
    for response in (first_response, second_response)
        @test response !== kept
        @test response.headers !== kept.headers
        for (name, value) in zip(fieldnames(typeof(kept)), original_fields)
            name === :headers && continue
            @test getfield(response, name) === value
            @test getfield(kept, name) === value
        end
        @test response.status == 202
        @test String(HTMXObjects._message_body_bytes(response)) == "retained answer"
        @test HTTP.header(response, "Content-Type") == "text/plain"
        @test [v for (k, v) in response.headers if lowercase(k) == "set-cookie"] == ["a=1", "b=2"]
        @test count(h -> lowercase(first(h)) == "x-request-id", response.headers) == 1
        @test count(h -> lowercase(first(h)) == "x-htmxo-service-generation", response.headers) == 1
    end
    @test first_runtime.active == second_runtime.active == 0
end

@testitem "service selections preserve mounts and separate public internal and compile routes" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    writes = Ref(0)
    @htmx struct SliceFixture
        @param factor::Int = 2
        calls::Base.RefValue{Int} = writes
        pure(x::Int) = x * factor
        @get omitted() = "omitted"
        @include item(key::String) = begin
            @get read(x::Int=3) = string(key, ":", pure(x))
            @post write(; x::Int) = begin
                calls[] += 1
                string(x)
            end
            @get hidden() = string(key)
        end
    end
    routes = reflect(SliceFixture)
    public = select_routes(routes; names=:read)
    hidden = select_routes(routes; names=:hidden)
    write = select_routes(routes; names=:write)
    plan = service_plan(SliceFixture, [
        ServiceSlice(:readers; routes=public, internal=hidden, compile=vcat(public, write)),
        ServiceSlice(:writers; routes=write, owns=[:stream]),
    ]; resources=[:stream => write])
    @test writes[] == 0
    readers = only(filter(s -> s.name === :readers, plan.slices))
    @test DynamicObjects.declaration_node_id(HTMXObjects._declaration_graph_from_application(plan.descriptor),
        SliceFixture, :item) in readers.execution.required
    @test service_owns(plan, :writers, :stream)
    @test !service_owns(plan, :readers, :stream)
    @test_throws ArgumentError service_owns(plan, :writers, :unknown)
    runtime = ServiceRuntime(plan, :readers, SliceFixture(); token="test-token",
                             contract="fixture/v1")
    unsupported = HTTP.Request("GET", "/item/a/hidden")
    unsupported.context[:htmxo_operation_policy] = OperationPolicy(:polling)
    @test_throws ArgumentError HTMXObjects._service_run(runtime, runtime.calls, unsupported)
    @test_throws ArgumentError serve(runtime; revise=:lazy)
    @test_throws ArgumentError serve(runtime; operation_stream=true)
    response = runtime(HTTP.Request("GET", "/item/a%20b/read/4?factor=5"))
    @test response.status == 200
    @test String(response.body) == "a b:20"
    short = runtime(HTTP.Request("GET", "/item/short/read?factor=4"))
    @test short.status == 200
    @test String(short.body) == "short:12"
    @test runtime(HTTP.Request("GET", "/omitted")).status == 404
    @test runtime(HTTP.Request("GET", "/item/a/hidden")).status == 404
    @test runtime(HTTP.Request("POST", "/item/a/write")).status == 404
    # A browser's request to the slice's own route runs under the runtime's
    # operation policy (`OperationPolicy()`, as for `route!`), markers included:
    # a preload of a route without `@preload` is the one-process empty 204. An
    # internal call stays blocking and refuses the markers.
    @test runtime(HTTP.Request("GET", "/item/a/read/4", ["HX-Preloaded" => "true"])).status == 204
    @test runtime(HTTP.Request("GET", "/item/a/read/4?__htmxo_poll=1")).status == 200
    @test HTMXObjects._service_run(runtime, runtime.calls,
        HTTP.Request("GET", "/item/a/hidden?__htmxo_poll=1")).status == 400
    @test String(HTMXObjects._service_run(runtime, runtime.calls,
        HTTP.Request("GET", "/item/a/hidden")).body) == "a"
    @test HTMXObjects.ROUTER(HTTP.Request("GET", "/item/a/read/4")).status == 404
    compiled = precompile_routes!(plan, :readers)
    @test Set(r.name for r in compiled) == Set([:read, :write])
    @test writes[] == 0
    @test drain_service!(runtime; timeout=1)
    @test runtime(HTTP.Request("GET", "/item/a/read/4")).status == 503
end

@testitem "a slice's own public routes keep the runtime's operation policy; dispatch stays blocking" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    using Treebars
    import HTMXObjects: h
    const gates = Dict(k => Base.Event() for k in (:page, :report, :order, :slow, :long))
    const runs = Dict(k => Threads.Atomic{Int}(0) for k in keys(gates))
    gated(key, label) = (Threads.atomic_add!(runs[key], 1); wait(gates[key]); h.p(label))
    @htmx struct SlicePolicyApp
        __page__(body) = htmx(h.main(body); pico_version=nothing)
        "Render the slice page"
        @fresh @get slice_page() = gated(:page, "page-done")
        "Render the slice report"
        @fresh @get slice_report() = gated(:report, "report-done")
        "Submit the slice order"
        @post slice_order(; n::Int=1) = gated(:order, "order-$n")
        "Render the slow part"
        @fresh @get slice_slow() = gated(:slow, "slow-done")
        "Render the long part"
        @fresh @get slice_long() = gated(:long, "long-done")
        @get slice_embed() = String(HTMXObjects._message_body_bytes(
            dispatch(:GET, "/slice_slow"; headers=["HX-Request" => "true", "Accept" => "text/html"])))
    end
    plan = service_plan(SlicePolicyApp, [ServiceSlice(:pages; routes=[
        :slice_page, :slice_report, :slice_order, :slice_slow, :slice_long, :slice_embed])])
    hx = ["HX-Request" => "true", "Accept" => "text/html"]
    ask(rt, target, headers=hx) = rt(HTTP.Request("GET", target, headers))
    text(response) = String(HTMXObjects._message_body_bytes(response))
    running(body) = contains(body, "hx-trigger=\"every ")
    function poll_url(body)
        m = match(r"hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\"", body)
        m === nothing && error("no poll URL in: " * body)
        replace(only(m.captures), "&amp;" => "&")
    end
    function settle(rt, target)
        for _ in 1:400
            body = text(ask(rt, target))
            running(body) || return body
            sleep(0.025)
        end
        error("operation never settled: $target")
    end

    runtime = ServiceRuntime(plan, :pages, SlicePolicyApp(); token="t", contract="policy/v1")
    @test runtime.operation_policy == OperationPolicy()

    # A slow page answers with its shell and a load placeholder at once; the
    # load-triggered request joins the operation the page started.
    shell = ask(runtime, "/slice_page", ["Accept" => "text/html"])
    @test shell.status == 200
    @test HTTP.header(shell, "X-HTMXO-Service-Generation") == runtime.generation
    page = text(shell)
    @test contains(page, "<main>") && contains(page, "data-htmxo-operation-load")
    attach = replace(only(match(r"hx-get=\"([^\"]*__htmxo_operation=[^\"]*)\"", page).captures),
                     "&amp;" => "&")
    @test !contains(attach, "__htmxo_poll=1")
    @test timedwait(() -> runs[:page][] == 1, 5.0; pollint=0.01) === :ok
    attached = ask(runtime, attach)
    @test attached.status == 200
    @test running(text(attached))
    @test runs[:page][] == 1
    # The running operation outlives its request; draining waits for it.
    @test HTMXObjects._service_background_operations(runtime) == 1
    notify(gates[:page])
    @test contains(settle(runtime, poll_url(text(attached))), "page-done")
    @test runs[:page][] == 1
    @test timedwait(() -> HTMXObjects._service_background_operations(runtime) == 0, 5.0;
                    pollint=0.01) === :ok

    # A slow fragment answers with a poller; its polls come back here.
    started = text(ask(runtime, "/slice_report"))
    @test running(started)
    @test running(text(ask(runtime, poll_url(started))))
    notify(gates[:report])
    @test contains(settle(runtime, poll_url(started)), "report-done")
    @test runs[:report][] == 1

    # A slow mutation polls by token and never runs twice.
    submitted = text(runtime(HTTP.Request("POST", "/slice_order",
        [hx; "HTMXO-Swap" => "innerHTML"; "Content-Type" => "application/x-www-form-urlencoded"],
        "n=3")))
    @test running(submitted)
    resume = poll_url(submitted)
    @test contains(resume, "__htmxo_verb=POST")
    notify(gates[:order])
    @test contains(settle(runtime, resume), "order-3")
    @test runs[:order][] == 1

    # `dispatch` inside a route stays blocking: the embedding route (a plain,
    # memoized read, so it polls too) gets the finished fragment, not a poller.
    embedding = text(ask(runtime, "/slice_embed"))
    @test running(embedding)
    @test timedwait(() -> runs[:slow][] == 1, 5.0; pollint=0.01) === :ok
    sleep(0.3)
    @test running(text(ask(runtime, poll_url(embedding))))
    notify(gates[:slow])
    embed_body = settle(runtime, poll_url(embedding))
    @test contains(embed_body, "slow-done") && !running(embed_body)
    @test runs[:slow][] == 1
    # A plain GET of the mutation's path is still not a route.
    @test ask(runtime, "/slice_order").status == 405
    # An internal call refuses the markers a browser's request may carry.
    @test HTMXObjects._service_run(runtime, runtime.calls,
        HTTP.Request("GET", "/slice_report?__htmxo_poll=1", hx)).status == 400

    # `drain_service!` waits for an operation a browser's request started.
    long = text(ask(runtime, "/slice_long"))
    @test running(long)
    @test HTMXObjects._service_background_operations(runtime) == 1
    @test !drain_service!(runtime; timeout=0.3, stream_grace=0.1)
    @test ask(runtime, poll_url(long)).status == 503
    notify(gates[:long])
    @test drain_service!(runtime; timeout=5)

    # `operation_policy=:blocking` keeps the earlier contract.
    blocking = ServiceRuntime(plan, :pages, SlicePolicyApp(); token="t", contract="policy/v1",
                              operation_policy=:blocking)
    @test blocking.operation_policy.mode === :blocking
    plain_page = text(ask(blocking, "/slice_page", ["Accept" => "text/html"]))
    @test contains(plain_page, "page-done") && !contains(plain_page, "data-htmxo-operation-load")
    @test ask(blocking, "/slice_report?__htmxo_poll=1").status == 400
    @test ask(blocking, "/slice_report", [hx; "HX-Preloaded" => "true"]).status == 400
    @test_throws ArgumentError ServiceRuntime(plan, :pages, SlicePolicyApp(); token="t",
        contract="policy/v1", operation_policy=:sometimes)
end

@testitem "service plans reject unresolved boundaries and duplicate mutable owners" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct SliceOwnershipFixture
        @get pure() = "pure"
        @get effectful_read() = "touches owned state"
        @get direct_read() = effectful_read()
        @post append(; value::Int) = string(value)
        @get omitted() = "omitted"
    end
    a = ServiceSlice(:a; routes=[:pure])
    b = ServiceSlice(:b; routes=[:pure])
    @test length(service_plan(SliceOwnershipFixture, [a, b]).slices) == 2
    @test_throws ArgumentError service_plan(SliceOwnershipFixture, [a, a])
    @test_throws ArgumentError service_plan(SliceOwnershipFixture,
        [ServiceSlice(:a; routes=[:missing])])
    @test_throws ArgumentError service_plan(SliceOwnershipFixture,
        [ServiceSlice(:a; routes=[:append]), ServiceSlice(:b; routes=[:append])])
    @test_throws ArgumentError service_plan(SliceOwnershipFixture,
        [ServiceSlice(:a; routes=[:pure], forwards=[:append => :b]), b])
    @test_throws ArgumentError service_plan(SliceOwnershipFixture,
        [ServiceSlice(:a; routes=[:pure], forwards=[:append => :missing])])
    @test_throws ArgumentError service_plan(SliceOwnershipFixture,
        [ServiceSlice(:a; routes=[:effectful_read], owns=[:state]),
         ServiceSlice(:b; routes=[:effectful_read])]; resources=[:state => :effectful_read])
    @test_throws ArgumentError service_plan(SliceOwnershipFixture,
        [ServiceSlice(:a; routes=[:effectful_read], owns=[:state]),
         ServiceSlice(:b; routes=[:direct_read], forwards=[:effectful_read => :a])];
        resources=[:state => :effectful_read])
    @test_throws ArgumentError service_plan(SliceOwnershipFixture,
        [ServiceSlice(:a; routes=[:pure], owns=[:state]),
         ServiceSlice(:b; routes=[:pure], owns=[:state])]; resources=[:state => :effectful_read])
    plan = service_plan(SliceOwnershipFixture,
        [ServiceSlice(:a; routes=[:pure], forwards=[:effectful_read => :b]),
         ServiceSlice(:b; routes=[:effectful_read], owns=[:state])];
        resources=[:state => :effectful_read])
    @test_throws ArgumentError ServiceRuntime(plan, :a, SliceOwnershipFixture();
        token="token", contract="v1")
end

@testitem "service dependency plans retain local chains and expose unresolved reads without evaluating" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    evaluations = Ref(0)
    @htmx struct SliceDependencyFixture
        counter::Base.RefValue{Int}
        observations = begin
            counter[] += 1
            5
        end
        helper = observations * 2
        @get assess() = string(helper)
        @get forecast() = dispatch(:GET, "/assess")
        @get local_forecast() = string(helper + 1)
        @get opaque() = getproperty(__self__, Symbol("helper"))
        @get omitted() = "omitted"
    end
    app = SliceDependencyFixture(evaluations)
    plan = service_plan(app, [
        ServiceSlice(:owner; routes=[], internal=[:assess]),
        ServiceSlice(:reader; routes=[:forecast, :local_forecast, :opaque],
            forwards=[:assess => :owner], compile=[:assess]),
    ])
    slice = only(filter(s -> s.name === :reader, plan.slices))
    graph = HTMXObjects._declaration_graph_from_application(plan.descriptor)
    node(name) = DynamicObjects.declaration_node_id(graph, SliceDependencyFixture, name)
    @test node(:helper) in slice.execution.required
    @test node(:observations) in slice.execution.required
    @test node(:assess) ∉ slice.execution.required
    @test node(:assess) in slice.compilation.required
    @test node(:omitted) ∉ slice.execution.required
    external = only(slice.execution.boundaries)
    @test only(filter(n -> n.id == external, slice.execution.nodes)).metadata.name === :assess
    @test any(r -> r.node == external && r.edge !== nothing, slice.execution.reasons)
    @test any(d -> d.node == node(:opaque) && d.kind === :opaque_dependencies, slice.execution.unresolved)
    @test length(service_topology(plan).services) == 2
    @test occursin("Services", sprint(show, MIME"text/html"(), service_topology_view(plan)))
    @test evaluations[] == 0
    repeated = service_plan(SliceDependencyFixture, [
        ServiceSlice(:owner; routes=[], internal=[:assess]),
        ServiceSlice(:reader; routes=[:forecast, :local_forecast, :opaque],
            forwards=[:assess => :owner], compile=[:assess]),
    ])
    @test plan.descriptor == repeated.descriptor
    @test plan.slices == repeated.slices
end

@testitem "service calls preserve policy identity and failures across a real HTTP boundary" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    @htmx struct SliceBoundaryFixture
        counter::Base.RefValue{Int}
        @get identity() = HTTP.header(__req__, "X-Actor", "missing")
        @get view() = dispatch(:GET, "/identity")
        @fresh @get cookie() = HTTP.Response(200,
            ["Set-Cookie" => "service-session=server; Path=/"],
            HTTP.header(__req__, "Cookie", "none"))
        @fresh @get context() = join((
            get(__req__.context, :htmxo_lang, "missing"),
            string(export_audience(__req__)),
            HTTP.header(__req__, "X-HTMXO-Service-Token", "absent")), ":")
        @get context_view() = dispatch(:GET, "/context"; lang="de", audience=:private)
        @fresh @get reported_context() = string(HTMXObjects.page_report())
        @get reported_view() = dispatch(:GET, "/reported_context"; report=true)
        @get unreported_view() = dispatch(:GET, "/reported_context")
        @post update(; value::Int) = begin
            counter[] += 1
            string(value)
        end
        @post local_only() = "local"
    end
    plan = service_plan(SliceBoundaryFixture, [
        ServiceSlice(:front; routes=[:view, :context_view, :update, :cookie, :reported_view, :unreported_view],
            forwards=[:identity => :owner, :context => :owner, :update => :owner, :cookie => :owner,
                      :reported_context => :owner]),
        ServiceSlice(:owner; routes=[], internal=[:identity, :context, :update, :local_only, :cookie,
                                                 :reported_context]),
        ServiceSlice(:observer; routes=[]),
    ])
    checked = Ref(0)
    policy = next -> req -> begin
        checked[] += 1
        HTTP.header(req, "X-Actor", "") == "reader" || return HTTP.Response(401)
        next(req)
    end
    port = free_port()
    # Two runtimes of one root type here share the identical root template;
    # the independent-process fixture verifies actual state isolation.
    app = SliceBoundaryFixture(Ref(0))
    owner = ServiceRuntime(plan, :owner, app; token="secret", contract="v1",
        middleware=[policy], identity_headers=["X-Actor", "X-Request-ID"])
    server = HTTP.serve!(owner, "127.0.0.1", port; verbose=false)
    front = ServiceRuntime(plan, :front, app; token="secret", contract="v1",
        endpoints=Dict(:owner => "http://127.0.0.1:$port"), middleware=[policy],
        identity_headers=["X-Actor", "X-Request-ID"])
    try
        request = HTTP.Request("GET", "/view", ["X-Actor" => "reader", "X-Request-ID" => "request-1"])
        result = front(request)
        @test result.status == 200
        @test String(result.body) == "reader"
        @test HTTP.header(result, "X-Request-ID") == "request-1"
        @test checked[] == 3 # public front, local dispatch policy, remote policy
        context = front(HTTP.Request("GET", "/context_view", ["X-Actor" => "reader"]))
        @test context.status == 200
        @test String(context.body) == "de:private:absent"
        # A report's request stays one on the owner (`page_report`).
        reported = front(HTTP.Request("GET", "/reported_view", ["X-Actor" => "reader"]))
        @test reported.status == 200
        @test String(reported.body) == "true"
        @test String(front(HTTP.Request("GET", "/unreported_view", ["X-Actor" => "reader"])).body) == "false"
        body_headers = ["X-Actor" => "reader", "Content-Type" => "application/x-www-form-urlencoded"]
        written = front(HTTP.Request("POST", "/update", body_headers, "value=7"))
        @test written.status == 200
        @test String(written.body) == "7"
        @test app.counter[] == 1
        cookie = front(HTTP.Request("GET", "/cookie", ["X-Actor" => "reader", "Cookie" => "session=client"]))
        @test String(cookie.body) == "session=client"
        @test HTTP.header(cookie, "Set-Cookie") == "service-session=server; Path=/"
        other_client = front(HTTP.Request("GET", "/cookie", ["X-Actor" => "reader"]))
        @test String(other_client.body) == "none"
        @test front(HTTP.Request("POST", "/update", body_headers, "value=invalid")).status == 400
        @test app.counter[] == 1
        @test front(HTTP.Request("GET", "/view")).status == 401
        @test owner(HTTP.Request("GET", "/identity", ["X-Actor" => "reader"])).status == 404
        @test owner(HTTP.Request("GET", "/identity", ["X-HTMXO-Service-Token" => "wrong"])).status == 403
        headers = ["X-HTMXO-Service-Token" => "secret", "X-HTMXO-Service-Caller" => "front",
                   "X-HTMXO-Service-Contract" => "wrong", "X-HTMXO-Service-Audience" => "private",
                   "X-Actor" => "reader"]
        @test owner(HTTP.Request("GET", "/identity", headers)).status == 409
        headers[3] = "X-HTMXO-Service-Contract" => "v1"
        @test owner(HTTP.Request("POST", "/local_only", headers)).status == 404
        @test owner(HTTP.Request("GET", "/reported_context",
            [headers; "X-HTMXO-Service-Report" => "yes"])).status == 400
        @test String(owner(HTTP.Request("GET", "/reported_context",
            [headers; "X-HTMXO-Service-Report" => "true"])).body) == "true"

        # Observation reads apply identity policy and deployment authentication,
        # but neither execute operations nor increase their counts.
        before = service_observations(owner).snapshot
        peer = service_observations(front; peer=:owner, headers=["X-Actor" => "reader"], timeout=30)
        @test peer.status == :ok
        @test peer.snapshot["generation"] == owner.generation
        @test service_observations(owner).snapshot.operations == before.operations
        observer = ServiceRuntime(plan, :observer, app; token="secret", contract="v1",
            endpoints=Dict(:owner => "http://127.0.0.1:$port"))
        @test service_observations(observer; peer=:owner, headers=["X-Actor" => "reader"]).status == :ok
        @test service_observations(front; peer=:owner).status == :denied
        front.token = "wrong"
        @test service_observations(front; peer=:owner, headers=["X-Actor" => "reader"]).status == :denied
        front.token = "secret"
        front.contract = "wrong"
        @test service_observations(front; peer=:owner, headers=["X-Actor" => "reader"]).status == :incompatible
        front.contract = "v1"
        @test owner(HTTP.Request("GET", HTMXObjects._SERVICE_OBSERVATIONS_PATH)).status == 403
        mount_service_monitor!(front)
        @test front(HTTP.Request("GET", "/services")).status == 401
        page = front(HTTP.Request("GET", "/services", ["X-Actor" => "reader"]))
        @test page.status == 200
        @test occursin("Responding", String(page.body))
        @test HTTP.header(page, "Cache-Control") == "no-store"
        @test drain_service!(owner; timeout=1)
        @test service_observations(front; peer=:owner, headers=["X-Actor" => "reader"]).snapshot["accepting"] == false
    finally
        close(server)
    end
    @test front(HTTP.Request("GET", "/view", ["X-Actor" => "reader"])).status == 502
    @test service_observations(front; peer=:owner, headers=["X-Actor" => "reader"], timeout=0.2).status == :unavailable
    observations = service_observations(front).snapshot
    forward = only(filter(o -> o.path == "/identity", observations.operations))
    @test forward.lifetime.requests == 2
    @test forward.lifetime.transport_errors == 1
    @test forward.lifetime.failures == 1
    @test only(observations.forwards).lifetime.transport_errors == 1
end

@testitem "a service call answers a peer's connection reset as a transport failure" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:unit, :server] begin
    using Sockets
    @htmx struct SliceResetFixture
        @get identity() = "owner"
        @get view() = dispatch(:GET, "/identity")
    end
    plan = service_plan(SliceResetFixture, [
        ServiceSlice(:front; routes=[:view], forwards=[:identity => :owner]),
        ServiceSlice(:owner; routes=[], internal=[:identity]),
    ])
    # The peer accepts each connection, leaves the request unread and closes
    # it: closing with unread input answers with a reset (RST), which HTTP.jl
    # raises as a `SystemError`, not as an `HTTP.HTTPError`.
    port = free_port()
    listener = listen(Sockets.localhost, port)
    peer = @async while isopen(listener)
        local connection = try
            accept(listener)
        catch
            break
        end
        @async (sleep(0.5); close(connection))
    end
    front = ServiceRuntime(plan, :front, SliceResetFixture(); token="secret", contract="v1",
        endpoints=Dict(:owner => "http://127.0.0.1:$port"))
    try
        response = front(HTTP.Request("GET", "/view"))
        @test response.status == 502
        @test occursin("is unavailable", String(response.body))
        @test service_observations(front; peer=:owner, timeout=30).status == :unavailable
        @test only(service_observations(front).snapshot.forwards).lifetime.transport_errors == 1
    finally
        close(listener)
        wait(peer)
    end
end

@testitem "malformed service observations remain distinct from idle peers" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:unit, :server] begin
    import JSON
    @htmx struct ObservationFixture
        @get read() = "ok"
    end
    plan = service_plan(ObservationFixture, [ServiceSlice(:reader; routes=[]),
        ServiceSlice(:writer; routes=[:read])])
    body = Ref("not JSON")
    port = free_port()
    server = HTTP.serve!(_ -> HTTP.Response(200, body[]), "127.0.0.1", port; verbose=false)
    runtime = ServiceRuntime(plan, :reader, ObservationFixture(); token="test", contract="v1",
        endpoints=Dict(:writer => "http://127.0.0.1:$port"))
    try
        @test service_observations(runtime; peer=:writer, timeout=30).status == :invalid
        body[] = JSON.json((; schema="htmxobjects.service-observations/v1",
            service="writer", status="ok", snapshot=Dict()))
        invalid = service_observations(runtime; peer=:writer)
        @test invalid.status == :invalid
        @test invalid.snapshot === nothing
        @test isempty(service_observations(runtime).snapshot.operations)
    finally
        close(server)
    end
end

@testitem "service topology projects ownership visibility and grouped forward operations" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct TopologyCalculation
        twice(x::Int) = 2x
        @get assess(; x::Int) = string(twice(x))
        @post append(; x::Int) = string(x)
        @get forecast(; x::Int) = dispatch(:GET, "/assess?x=$x")
    end
    plan = service_plan(TopologyCalculation, [
        ServiceSlice(:writer; routes=[:append], internal=[:assess], owns=[:stream]),
        ServiceSlice(:reader; routes=[:forecast, :append], forwards=[:assess => :writer, :append => :writer]),
    ]; resources=[:stream => [:append]])
    topology = service_topology(plan)
    @test topology == service_topology(plan.descriptor)
    @test length(topology.services) == 2
    @test length(only(topology.connections).operations) == 2
    writer = only(filter(s -> s.name == :writer, topology.services))
    @test only(topology.resources).owner == writer.id
    @test only(writer.resources) == only(topology.resources).id
    @test only(filter(o -> o.path == "/assess", writer.operations)).exposure == :internal
    @test only(filter(o -> o.path == "/append", writer.operations)).exposure == :public
    @test only(topology.resources).routes == [only(filter(o -> o.path == "/append", writer.operations)).id]
    @test Set(e.kind for e in plan.descriptor.edges if e.fragment == "htmxobjects.services") == Set([:depends_on, :owns, :guards])
    html = sprint(show, MIME"text/html"(), application_explorer_view(plan.descriptor))
    @test occursin("stream", html) && occursin("Forwards", html)
    @test occursin("internal", html) && occursin("public", html)
    @test !occursin("architecture-reference-title", html)
    full = sprint(show, MIME"text/html"(), application_explorer_view(plan.descriptor; view=:map))
    @test occursin("architecture-reference-title", full)
    @test occursin("Services", full)
    reflected = ReflectionRoutes(; plan)
    route!(reflected)
    router = HTMXObjects.ROUTER
    @test occursin("Forwards", String(router(HTTP.Request("GET", "/")).body))
    @test occursin("htmxobjects.services", String(router(HTTP.Request("GET", "/descriptor")).body))
    @test occursin("architecture-reference-title", String(router(HTTP.Request("GET", "/?view=map")).body))
    whole = service_plan(TopologyCalculation, [ServiceSlice(:whole;
        routes=[:append, :forecast], internal=[:assess], owns=[:stream])]; resources=[:stream => [:append]])
    @test isempty(service_topology(whole).connections)
    @test length(service_topology(whole).services) == 1
end

@testitem "service metrics count policy failures bounded routes and in-flight work" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    import JSON
    entered, released = Channel{Nothing}(1), Channel{Nothing}(1)
    @htmx struct MetricsFixture
        entered::Channel{Nothing}
        released::Channel{Nothing}
        @fresh @get read(; value::Int=1) = string(value)
        @fresh @get outer() = dispatch(:GET, "/read?value=9")
        @fresh @get held() = begin
            put!(entered, nothing)
            take!(released)
            "complete"
        end
    end
    plan = service_plan(MetricsFixture, [ServiceSlice(:only; routes=[:read, :outer, :held])])
    app = MetricsFixture(entered, released)
    policy = next -> req -> begin
        HTTP.header(req, "X-Fail") == "throw" && error("policy exception")
        HTTP.header(req, "X-Fail") == "deny" && return HTTP.Response(403)
        next(req)
    end
    runtime = ServiceRuntime(plan, :only, app; token="test", contract="v1", middleware=[policy])
    initial = service_observations(runtime)
    @test all(o -> o.lifetime.requests == 0, initial.snapshot.operations)
    @test runtime(HTTP.Request("GET", "/outer")).status == 200
    @test runtime(HTTP.Request("GET", "/read?value=invalid")).status == 400
    @test runtime(HTTP.Request("GET", "/read", ["X-Fail" => "deny"])).status == 403
    @test_throws ErrorException runtime(HTTP.Request("GET", "/read", ["X-Fail" => "throw"]))
    for i in 1:20
        @test runtime(HTTP.Request("GET", "/read?value=$i")).status == 200
        @test runtime(HTTP.Request("GET", "/missing/$i")).status == 404
    end
    snapshot = service_observations(runtime).snapshot
    read_metric = only(filter(o -> o.path == "/read", snapshot.operations))
    @test read_metric.lifetime.requests == read_metric.lifetime.completed == 24
    @test read_metric.lifetime.failures == 3
    @test read_metric.lifetime.client_errors == 2
    @test read_metric.lifetime.exceptions == 1
    @test read_metric.lifetime.latency.mean_seconds >= 0
    @test read_metric.last_activity !== nothing
    @test read_metric.recent.requests == read_metric.lifetime.requests
    @test read_metric.recent.failures == read_metric.lifetime.failures
    @test read_metric.recent.latency.total_seconds ≈ read_metric.lifetime.latency.total_seconds
    @test length(runtime.metrics) == 3
    @test all(m -> length(m.buckets) == 60, values(runtime.metrics))
    expired = HTMXObjects._service_metric_snapshot(runtime.metrics[(:GET, "/read")], HTMXObjects._service_second() + 61)
    @test expired.recent.requests == 0
    @test expired.lifetime.requests == 24
    pending = @async runtime(HTTP.Request("GET", "/held"))
    take!(entered)
    active = service_observations(runtime).snapshot
    @test active.active == 1
    @test only(filter(o -> o.path == "/held", active.operations)).active == 1
    mount_service_monitor!(runtime)
    @test_throws ArgumentError mount_service_monitor!(runtime; path="/read")
    @test_throws ArgumentError mount_service_monitor!(runtime)
    @test runtime(HTTP.Request("GET", "/services/topology")).status == 200
    direct = runtime(HTTP.Request("GET", "/services"))
    @test occursin("href=\"/services\"", String(direct.body))
    prefixed = runtime(HTTP.Request("GET", "/services",
        ["X-Forwarded-Prefix" => "/p/example/"]))
    @test occursin("href=\"/p/example/services\"", String(prefixed.body))
    # Prefixes belong to each request, never to the retained runtime.
    other_mount = runtime(HTTP.Request("GET", "/services",
        ["X-Forwarded-Prefix" => "/p/another"]))
    @test occursin("href=\"/p/another/services\"", String(other_mount.body))
    @test runtime(HTTP.Request("GET", "/services/observations", ["X-Fail" => "deny"])).status == 403
    @test !drain_service!(runtime; timeout=0.01)
    monitor = runtime(HTTP.Request("GET", "/services/observations"))
    @test monitor.status == 200
    @test only(JSON.parse(String(monitor.body)))["snapshot"]["accepting"] == false
    put!(released, nothing)
    @test fetch(pending).status == 200
    @test drain_service!(runtime; timeout=1)
    @test service_observations(runtime).snapshot.active == 0
    disabled = ServiceRuntime(plan, :only, app; token="test", contract="v1", metrics=false)
    @test disabled(HTTP.Request("GET", "/read")).status == 200
    @test disabled.metrics === nothing
    @test service_observations(disabled).snapshot.metrics == false
    @test isempty(service_observations(disabled).snapshot.operations)
    @test service_observations(disabled).snapshot.generation != initial.snapshot.generation
    stale = merge(initial, (; checked_at=time() - 120))
    html = sprint(show, MIME"text/html"(), service_topology_view(plan; observations=[stale]))
    @test occursin("Stale observation", html)
end

@testitem "service precompile workload leaves no global state and shares get-router type" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    tracker = runtime_tracker()
    ledger() = lock(() -> (tracker.next_request, tracker.total_requests,
        [r.id for r in tracker.history], sort!(collect(keys(tracker.inflight)))), tracker.lock)

    before_ledger = ledger()
    before_providers = lock(() -> copy(HTMXObjects._root_providers), HTMXObjects._root_providers_lock)
    before_semantic_roots = lock(() -> copy(HTMXObjects._semantic_root_types), HTMXObjects._root_providers_lock)
    before_templates = copy(HTMXObjects._root_templates)
    before_policies = copy(HTMXObjects._operation_policies)
    before_included = copy(HTMXObjects._included_type_parents)

    @test HTMXObjects._precompile_service_paths() === nothing

    @test ledger() == before_ledger
    @test lock(() -> HTMXObjects._root_providers == before_providers, HTMXObjects._root_providers_lock)
    @test lock(() -> HTMXObjects._semantic_root_types == before_semantic_roots, HTMXObjects._root_providers_lock)
    @test HTMXObjects._root_templates == before_templates
    @test HTMXObjects._operation_policies == before_policies
    @test HTMXObjects._included_type_parents == before_included
    @test !haskey(HTMXObjects._root_templates, HTMXObjects._PrecompileServiceApp)
    @test !haskey(HTMXObjects._operation_policies, HTMXObjects._PrecompileServiceApp)
    @test !haskey(HTMXObjects._included_type_parents, HTMXObjects._PrecompileServiceGroup)
    @test !haskey(HTMXObjects._included_type_parents, HTMXObjects._PrecompileServiceChild)
    for T in (HTMXObjects._PrecompileServiceApp, HTMXObjects._PrecompileServiceGroup,
              HTMXObjects._PrecompileServiceChild)
        @test !haskey(HTMXObjects._property_descriptors_memo.entries, T)
        @test !haskey(HTMXObjects._semantic_descriptor_memo.entries, T)
    end
    # Workload routes stayed on private routers, never on the global ROUTER or _GET_ROUTER.
    @test HTMXObjects.ROUTER(HTTP.Request("GET", "/group/child/plain/ok")).status == 404
    @test HTMXObjects._GET_ROUTER(HTTP.Request("GET", "/group/child/plain/ok")) isa HTMXObjects._NoGetRoute

    # Local service routers share `_GET_ROUTER`'s concrete type so route registration
    # and operation wrappers do not recompile per router closure type.
    @test typeof(HTTP.Router(HTMXObjects._no_get_route, HTMXObjects._no_get_route)) ===
          typeof(HTMXObjects._GET_ROUTER)
end

@testitem "service_plan single-pass descriptor matches application_descriptor and rejects reserved observations path" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct SinglePassChild
        "Documented GET route."
        @get read(id::String) = id
        @get undocumented() = "plain"
    end
    @htmx struct SinglePassApp
        @include child = SinglePassChild()
    end

    plan = service_plan(SinglePassApp, [
        ServiceSlice(:reader; routes=[r"^/child"]),
        ServiceSlice(:empty; routes=[]),
    ])
    reader = only(filter(s -> s.name === :reader, plan.slices))
    empty_slice = only(filter(s -> s.name === :empty, plan.slices))
    @test reader.public isa Vector{NamedTuple}
    @test reader.internal isa Vector{NamedTuple}
    @test isempty(reader.internal)
    @test isempty(empty_slice.public) && empty_slice.public isa Vector{NamedTuple}

    # Reconstruct the services fragment directly from plan.descriptor and verify
    # `application_descriptor(SinglePassApp; contributions=...)` produces the exact same descriptor.
    svc_nodes = NamedTuple[n for n in plan.descriptor.nodes if n.fragment == "htmxobjects.services"]
    svc_edges = NamedTuple[e for e in plan.descriptor.edges if e.fragment == "htmxobjects.services"]
    expected = application_descriptor(SinglePassApp;
        contributions=((; namespace="htmxobjects.services", nodes=svc_nodes, edges=svc_edges),))
    @test plan.descriptor == expected

    # Reserved observations path is rejected even with no forwards configured.
    @htmx struct ReservedObsApp
        @include __htmxobjects = begin
            @include services = begin
                @get observations() = "collision"
            end
        end
    end
    obs_plan = service_plan(ReservedObsApp, [ServiceSlice(:only; routes=[r"^/__htmxobjects"])])
    @test_throws ArgumentError ServiceRuntime(obs_plan, :only, ReservedObsApp();
        token="test", contract="v1")
end

@testitem "live peer switching validates candidates, pins generations, drains pre-admission calls and preserves caller state" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    import JSON
    import Random
    import ScopedValues

    @htmx struct PeerSwitchFixture
        dummy::Int
        @state root_token = Random.randstring(16)
        @state local_counter = Ref(0)

        @fresh @get local_state() = begin
            local_counter[] += 1
            JSONResponse((; root_token, count=local_counter[]))
        end
        @fresh @get aux_ping() = JSONResponse((; aux=get(__req__.context, :peer_tag, "")))
        @fresh @get worker_read() = JSONResponse((; worker=get(__req__.context, :peer_tag, ""),
            actor=HTTP.header(__req__, "X-Actor", "")))
        @fresh @get composite() = begin
            res = dispatch(:GET, "/worker_read"; headers=["Accept" => "application/json"])
            res.status == 200 || return res
            data = JSON.parse(String(res.body))
            JSONResponse((; root_token, worker=data["worker"], actor=data["actor"]))
        end
        @fresh @get worker_held() = begin
            tag = get(__req__.context, :peer_tag, "")
            entered = get(__req__.context, :peer_entered, nothing)
            released = get(__req__.context, :peer_released, nothing)
            entered === nothing || put!(entered, tag)
            released === nothing || take!(released)
            JSONResponse((; worker=tag))
        end
    end

    plan = service_plan(PeerSwitchFixture, [
        ServiceSlice(:front; routes=[:local_state, :worker_read, :composite, :worker_held, :aux_ping],
            forwards=[:worker_read => :worker, :worker_held => :worker, :aux_ping => :aux]),
        ServiceSlice(:worker; routes=[], internal=[:worker_read, :worker_held]),
        ServiceSlice(:aux; routes=[], internal=[:aux_ping]),
        ServiceSlice(:observer; routes=[]),
    ])

    policy = next -> req -> begin
        HTTP.header(req, "X-Actor", "") == "demo" || return HTTP.Response(401)
        next(req)
    end
    auth = ["X-Actor" => "demo", "Accept" => "application/json"]

    # In-process runtimes of one @htmx struct type share ROUTE_ROOT[T], so distinguish
    # peer instances through per-runtime middleware (real process isolation is tested in service_processes.jl).
    tag_mw(tag; entered=nothing, released=nothing) = next -> req -> begin
        req.context[:peer_tag] = tag
        entered === nothing || (req.context[:peer_entered] = entered)
        released === nothing || (req.context[:peer_released] = released)
        next(req)
    end
    entered_a, released_a = Channel{String}(4), Channel{Nothing}(4)
    entered_b, released_b = Channel{String}(4), Channel{Nothing}(4)
    app = PeerSwitchFixture(0)
    # Define the shared managed RootProvider before starting HTTP.serve! tasks so their
    # world age includes its key closure, and key worker routes distinctly from "shared-front".
    provider = RootProvider(; scope=:job,
        key=req -> get(req.context, :peer_tag, nothing) === nothing ? "shared-front" :
            string(req.context[:peer_tag], ":", HTTP.URI(req.target).path),
        retention=RootRetention(; max_entries=16))

    rt_aux = ServiceRuntime(plan, :aux, app; token="tok", contract="v1", root_provider=provider,
        middleware=[policy, tag_mw("aux-1")], identity_headers=["X-Actor", "X-Request-ID"])
    rt_a = ServiceRuntime(plan, :worker, app; token="tok", contract="v1", root_provider=provider,
        middleware=[policy, tag_mw("worker-A"; entered=entered_a, released=released_a)],
        identity_headers=["X-Actor", "X-Request-ID"])
    rt_b = ServiceRuntime(plan, :worker, app; token="tok", contract="v1", root_provider=provider,
        middleware=[policy, tag_mw("worker-B"; entered=entered_b, released=released_b)],
        identity_headers=["X-Actor", "X-Request-ID"])
    rt_bad_token = ServiceRuntime(plan, :worker, app; token="wrong-tok", contract="v1", root_provider=provider,
        middleware=[policy, tag_mw("bad-token")], identity_headers=["X-Actor", "X-Request-ID"])
    rt_bad_contract = ServiceRuntime(plan, :worker, app; token="tok", contract="v2", root_provider=provider,
        middleware=[policy, tag_mw("bad-contract")], identity_headers=["X-Actor", "X-Request-ID"])
    rt_draining = ServiceRuntime(plan, :worker, app; token="tok", contract="v1", root_provider=provider,
        middleware=[policy, tag_mw("draining")], identity_headers=["X-Actor", "X-Request-ID"])
    @test drain_service!(rt_draining; timeout=1)
    rt_imposter = ServiceRuntime(plan, :worker, app; token="tok", contract="v1", root_provider=provider,
        middleware=[policy, tag_mw("imposter")], identity_headers=["X-Actor", "X-Request-ID"])

    port_aux = free_port()
    port_a = free_port()
    port_b = free_port()
    port_bad_tok = free_port()
    port_bad_con = free_port()
    port_draining = free_port()
    port_invalid = free_port()
    port_dead = free_port()

    origin_aux = "http://127.0.0.1:$port_aux"
    origin_a = "http://127.0.0.1:$port_a"
    origin_b = "http://127.0.0.1:$port_b"

    unpinned_front = ServiceRuntime(plan, :front, app; token="tok", contract="v1",
        endpoints=Dict(:worker => origin_a, :aux => origin_aux), root_provider=provider,
        middleware=[policy], identity_headers=["X-Actor", "X-Request-ID"])
    obs_rt = ServiceRuntime(plan, :observer, app; token="tok", contract="v1", root_provider=provider,
        middleware=[policy], identity_headers=["X-Actor", "X-Request-ID"])
    front = ServiceRuntime(plan, :front, app; token="tok", contract="v1",
        endpoints=Dict(:worker => origin_a, :aux => origin_aux),
        root_provider=provider, middleware=[policy], identity_headers=["X-Actor", "X-Request-ID"])
    mount_service_monitor!(front; path="/services", timeout=10)

    active_a_handler = Ref{ServiceRuntime}(rt_a)
    srv_aux = HTTP.serve!(rt_aux, "127.0.0.1", port_aux; verbose=false)
    srv_a = HTTP.serve!(req -> active_a_handler[](req), "127.0.0.1", port_a; verbose=false)
    srv_b = HTTP.serve!(rt_b, "127.0.0.1", port_b; verbose=false)
    srv_bad_tok = HTTP.serve!(rt_bad_token, "127.0.0.1", port_bad_tok; verbose=false)
    srv_bad_con = HTTP.serve!(rt_bad_contract, "127.0.0.1", port_bad_con; verbose=false)
    srv_draining = HTTP.serve!(rt_draining, "127.0.0.1", port_draining; verbose=false)
    srv_invalid = HTTP.serve!(_ -> HTTP.Response(200, "not-json"), "127.0.0.1", port_invalid; verbose=false)

    caller_gen = front.generation
    caller_started = front.started_at
    try
        # Initial unpinned peer works; caller root cache and unrelated peer stay intact.
        st0 = JSON.parse(String(front(HTTP.Request("GET", "/local_state", auth)).body))
        @test st0["count"] == 1
        root_tok = st0["root_token"]
        @test JSON.parse(String(front(HTTP.Request("GET", "/aux_ping", auth)).body))["aux"] == "aux-1"
        p0 = service_peer(front, :worker)
        @test p0.configured == true && p0.origin == origin_a && p0.generation === nothing && p0.active == 0 && isempty(p0.draining)
        @test service_peer(front, :observer).configured == false

        r0 = front(HTTP.Request("GET", "/worker_read", auth))
        @test r0.status == 200
        @test JSON.parse(String(r0.body))["worker"] == "worker-A"
        @test HTTP.header(r0, "X-HTMXO-Service-Generation") == caller_gen

        # Qualify and pin A via switch_service_peer!; ready probes must not pollute live metrics.
        metrics_before_qualify = service_observations(front).snapshot.operations
        qual_a = switch_service_peer!(front, :worker, origin_a; headers=auth, timeout=30,
            ready=c -> c.generation == rt_a.generation &&
                c(:GET, "/worker_read").status == 200 &&
                JSON.parse(String(c(:GET, "/composite").body))["worker"] == "worker-A")
        @test qual_a.switched == true && qual_a.status == :ok
        @test qual_a.current.generation == rt_a.generation
        @test qual_a.previous.generation === nothing
        @test service_peer(front, :worker).generation == rt_a.generation
        @test service_observations(front).snapshot.operations == metrics_before_qualify

        # Argument validation errors throw ArgumentError before I/O.
        @test_throws ArgumentError switch_service_peer!(front, :unknown, origin_b)
        @test_throws ArgumentError switch_service_peer!(front, :front, origin_b)
        @test_throws ArgumentError switch_service_peer!(front, :worker, "http://127.0.0.1:$port_b/path")
        @test_throws ArgumentError switch_service_peer!(front, :worker, origin_b; timeout=0)
        @test_throws ArgumentError switch_service_peer!(front, :worker, origin_b; drain_timeout=-1)
        @test_throws ArgumentError switch_service_peer!(front, :worker, origin_b; headers=["X-HTMXO-Service-Token" => "x"])
        @test_throws ArgumentError switch_service_peer!(front, :worker, origin_b; headers=auth, ready=_ -> "yes")
        @test_throws ArgumentError service_peer(front, :front)
        @test_throws ArgumentError drain_service_peer!(front, :front)
        @test_throws ArgumentError drain_service_peer!(front, :worker; generation=123)

        # Refusals leave worker A active and live metrics untouched.
        refuse_dead = switch_service_peer!(front, :worker, "http://127.0.0.1:$port_dead"; headers=auth, timeout=2)
        @test !refuse_dead.switched && refuse_dead.status == :unavailable
        refuse_tok = switch_service_peer!(front, :worker, "http://127.0.0.1:$port_bad_tok"; headers=auth, timeout=10)
        @test !refuse_tok.switched && refuse_tok.status == :denied
        refuse_auth = switch_service_peer!(front, :worker, origin_b; timeout=10) # missing X-Actor
        @test !refuse_auth.switched && refuse_auth.status == :denied
        refuse_con = switch_service_peer!(front, :worker, "http://127.0.0.1:$port_bad_con"; headers=auth, timeout=10)
        @test !refuse_con.switched && refuse_con.status == :incompatible
        refuse_inv = switch_service_peer!(front, :worker, "http://127.0.0.1:$port_invalid"; headers=auth, timeout=10)
        @test !refuse_inv.switched && refuse_inv.status == :invalid
        refuse_drain = switch_service_peer!(front, :worker, "http://127.0.0.1:$port_draining"; headers=auth, timeout=10)
        @test !refuse_drain.switched && refuse_drain.status == :draining
        refuse_gen = switch_service_peer!(front, :worker, origin_b; headers=auth, candidate_generation="wrong-gen", timeout=10)
        @test !refuse_gen.switched && refuse_gen.status == :generation_mismatch
        refuse_ready = switch_service_peer!(front, :worker, origin_b; headers=auth, ready=_ -> false, timeout=10)
        @test !refuse_ready.switched && refuse_ready.status == :not_ready
        @test_throws ErrorException switch_service_peer!(front, :worker, origin_b; headers=auth, ready=_ -> error("probe boom"), timeout=10)
        refuse_cas = switch_service_peer!(front, :worker, origin_b; headers=auth, expected_generation="stale-gen", timeout=10)
        @test !refuse_cas.switched && refuse_cas.status == :conflict
        refuse_cas_orig = switch_service_peer!(front, :worker, origin_b; headers=auth, expected_origin=origin_b, timeout=10)
        @test !refuse_cas_orig.switched && refuse_cas_orig.status == :conflict
        @test service_peer(front, :worker).generation == rt_a.generation
        @test service_observations(front).snapshot.operations == metrics_before_qualify

        # Held request on A stays on A across A -> B cutover while new requests go to B.
        held_task = @async front(HTTP.Request("GET", "/worker_held", auth))
        @test timedwait(() -> isready(entered_a) || istaskdone(held_task), 10; pollint=0.01) === :ok
        @test isready(entered_a) && take!(entered_a) == "worker-A"
        @test service_peer(front, :worker).active == 1

        # Concurrent CAS race: two tasks both expect rt_a.generation; exactly one wins.
        gate_ready = Channel{Nothing}(2)
        release_ready = Channel{Nothing}(2)
        t_sw1 = @async switch_service_peer!(front, :worker, origin_b; headers=auth,
            expected_generation=rt_a.generation, timeout=30,
            ready=c -> (put!(gate_ready, nothing); take!(release_ready); c(:GET, "/worker_read").status == 200))
        t_sw2 = @async switch_service_peer!(front, :worker, origin_b; headers=auth,
            expected_generation=rt_a.generation, timeout=30,
            ready=c -> (put!(gate_ready, nothing); take!(release_ready); c(:GET, "/worker_read").status == 200))
        take!(gate_ready); take!(gate_ready)
        # Neither switcher holds service.lock during I/O / ready, so live traffic keeps flowing on A.
        @test JSON.parse(String(front(HTTP.Request("GET", "/worker_read", auth)).body))["worker"] == "worker-A"
        put!(release_ready, nothing); put!(release_ready, nothing)
        r_sw1, r_sw2 = fetch(t_sw1), fetch(t_sw2)
        @test count(r -> r.switched, (r_sw1, r_sw2)) == 1
        @test count(r -> !r.switched && r.status == :conflict, (r_sw1, r_sw2)) == 1
        win = r_sw1.switched ? r_sw1 : r_sw2
        @test win.previous.generation == rt_a.generation && win.previous.active >= 1
        @test win.current.generation == rt_b.generation

        # Active peer is now B; A is draining with active == 1; caller identity/state/metrics preserved.
        peer_mid = service_peer(front, :worker)
        @test peer_mid.origin == origin_b && peer_mid.generation == rt_b.generation
        @test length(peer_mid.draining) == 1 && only(peer_mid.draining).generation == rt_a.generation && only(peer_mid.draining).active == 1
        @test !drain_service_peer!(front, :worker; generation=win.previous, timeout=0.05)
        @test !drain_service_peer!(front, :worker; generation=rt_a.generation, timeout=0.05)
        @test JSON.parse(String(front(HTTP.Request("GET", "/worker_read", auth)).body))["worker"] == "worker-B"
        comp_b = JSON.parse(String(front(HTTP.Request("GET", "/composite", auth)).body))
        @test comp_b["worker"] == "worker-B" && comp_b["root_token"] == root_tok
        st1 = JSON.parse(String(front(HTTP.Request("GET", "/local_state", auth)).body))
        @test st1["root_token"] == root_tok && st1["count"] == 2
        @test JSON.parse(String(front(HTTP.Request("GET", "/aux_ping", auth)).body))["aux"] == "aux-1"
        @test front.generation == caller_gen && front.started_at == caller_started

        # Observations and /services monitor reflect B and draining A while retaining caller totals.
        snap_mid = service_observations(front).snapshot
        @test snap_mid.generation == caller_gen && snap_mid.started_at == caller_started
        fwd_worker = only(filter(f -> f.destination == :worker, snap_mid.forwards))
        @test fwd_worker.peer_generation == rt_b.generation
        @test fwd_worker.draining_active == 1 && fwd_worker.draining_generations == 1
        @test fwd_worker.lifetime.requests >= 4
        @test service_observations(front; peer=:worker, headers=auth, timeout=10).snapshot["generation"] == rt_b.generation
        mon_html = String(front(HTTP.Request("GET", "/services", auth)).body)
        @test occursin(rt_b.generation, mon_html) && occursin("1 draining", mon_html)

        # Release held request on A; it completes with A's answer and drains cleanly.
        put!(released_a, nothing)
        held_res = fetch(held_task)
        @test held_res.status == 200 && JSON.parse(String(held_res.body))["worker"] == "worker-A"
        @test drain_service_peer!(front, :worker; generation=win.previous, timeout=5)
        @test isempty(service_peer(front, :worker).draining)

        # Pre-admission race: request selected for B BEFORE switch, paused BEFORE TCP/HTTP reaches B.
        pre_selected = Channel{String}(1)
        pre_proceed = Channel{Nothing}(1)
        pre_task = @async ScopedValues.with(HTMXObjects._SERVICE_BEFORE_FORWARD_IO =>
                (p, orig, gen) -> (p === :worker && (put!(pre_selected, something(gen, "")); take!(pre_proceed)))) do
            front(HTTP.Request("GET", "/worker_read", auth))
        end
        @test take!(pre_selected) == rt_b.generation
        @test rt_b.active == 0 # Worker B has NOT seen the request yet!
        @test service_peer(front, :worker).active == 1

        # Roll back B -> A while pre_task is selected for B but not yet admitted by B.
        rb = switch_service_peer!(front, :worker, origin_a; headers=auth,
            expected_generation=rt_b.generation, timeout=30,
            ready=c -> c(:GET, "/worker_read").status == 200)
        @test rb.switched && rb.current.generation == rt_a.generation && rb.previous.generation == rt_b.generation
        @test JSON.parse(String(front(HTTP.Request("GET", "/worker_read", auth)).body))["worker"] == "worker-A"
        @test !drain_service_peer!(front, :worker; generation=rb.previous, timeout=0.05) # still held pre-admission!
        @test rt_b.active == 0
        # Unblock pre_task: worker B is still accepting because caller waited on drain_service_peer!
        put!(pre_proceed, nothing)
        pre_res = fetch(pre_task)
        @test pre_res.status == 200 && JSON.parse(String(pre_res.body))["worker"] == "worker-B"
        @test drain_service_peer!(front, :worker; generation=rb.previous, timeout=5)
        @test drain_service!(rt_b; timeout=5)
        @test rt_b(HTTP.Request("GET", "/worker_read", auth)).status == 503
        @test HTTP.header(rt_b(HTTP.Request("GET", "/worker_read", auth)), "X-HTMXO-Service-Generation") == rt_b.generation

        # Pinned generation enforcement: same-port replacement with a new generation returns 502 on pinned front,
        # while unpinned static endpoint keeps same-port restart compatibility.
        active_a_handler[] = rt_imposter
        mismatch_res = front(HTTP.Request("GET", "/worker_read", auth))
        @test mismatch_res.status == 502
        @test occursin("generation mismatch", String(mismatch_res.body))
        @test HTTP.header(mismatch_res, "X-HTMXO-Service-Generation") == caller_gen
        @test only(filter(f -> f.destination == :worker, service_observations(front).snapshot.forwards)).lifetime.transport_errors >= 1
        unpinned_res = unpinned_front(HTTP.Request("GET", "/worker_read", auth))
        @test unpinned_res.status == 200 && JSON.parse(String(unpinned_res.body))["worker"] == "imposter"

        # Switching an unconfigured observation-only peer works; caller drain blocks later switches.
        @test service_observations(obs_rt; peer=:aux, headers=auth).status == :unconfigured
        sw_obs = switch_service_peer!(obs_rt, :aux, origin_aux; headers=auth, timeout=10)
        @test sw_obs.switched && sw_obs.previous === nothing && sw_obs.current.generation == rt_aux.generation
        @test service_observations(obs_rt; peer=:aux, headers=auth).status == :ok

        @test drain_service!(front; timeout=5)
        draining_sw = switch_service_peer!(front, :worker, origin_a; headers=auth, timeout=5)
        @test !draining_sw.switched && draining_sw.status == :caller_draining
    finally
        try put!(released_a, nothing) catch end
        try put!(released_b, nothing) catch end
        for srv in (srv_aux, srv_a, srv_b, srv_bad_tok, srv_bad_con, srv_draining, srv_invalid)
            try close(srv) catch end
        end
    end
end

@testitem "service slices serve their own streams, keep dispatch buffered and end streams on drain" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server, :sse, :ws] begin
    const KEPT_GATE = Base.Event()
    const FOREVER_EXITED = Ref(false)
    @htmx struct SliceStreamFixture
        @ws echo(; suffix::String="") = for msg in __ws__
            HTTP.WebSockets.send(__ws__, String(msg) * suffix)
        end
        @sse ticks(; n::Int=2) = begin
            for i in 1:n
                HTTP.WebSockets.send(__sse__, "tick $i")
            end
            "done $n"
        end
        @sse forever() = begin
            while isopen(__sse__)
                HTTP.WebSockets.send(__sse__, "beat")
                sleep(0.02)
            end
            FOREVER_EXITED[] = true
            nothing
        end
        @fresh @get kept() = begin
            send_ahead("first part"; keep=true)
            wait(KEPT_GATE)
            "last part\n"
        end
        @post upload(; text::String) = string(ncodeunits(text))
        @fresh @get status() = "ok"
    end

    # A stream answers its own public connection; a buffered call cannot.
    @test_throws ArgumentError service_plan(SliceStreamFixture,
        [ServiceSlice(:a; routes=[:status], internal=[:ticks])])
    @test_throws ArgumentError service_plan(SliceStreamFixture, [
        ServiceSlice(:a; routes=[:status], forwards=[:echo => :b]),
        ServiceSlice(:b; routes=[:echo])])
    plan = service_plan(SliceStreamFixture, [
        ServiceSlice(:streams; routes=[:echo, :ticks, :forever, :kept, :upload, :status],
            compile=[:echo, :ticks, :status]),
        ServiceSlice(:caller; routes=[:upload], forwards=[:upload => :streams])])
    app = SliceStreamFixture()
    streams = ServiceRuntime(plan, :streams, app; token="secret", contract="v1")
    precompile_routes!(plan, :streams)
    port = free_port()
    base = "http://127.0.0.1:$port"
    caller = ServiceRuntime(plan, :caller, app; token="secret", contract="v1",
        endpoints=Dict(:streams => base))
    serve(streams; port, async=true, access_log=nothing, operation_log=nothing,
        runtime_tracking=false)
    frames(body) = filter(f -> !isempty(f) && !startswith(f, ":"), split(body, "\n\n"))
    read_limit = pkgversion(HTTP) >= v"2" ? (; request_timeout=30) : (; readtimeout=30)
    within(f, seconds) = (task = @async f(); timedwait(() -> istaskdone(task), seconds) === :ok ?
        fetch(task) : error("timed out after $seconds s"))
    try
        received = HTTP.WebSockets.open("ws://127.0.0.1:$port/echo?suffix=!") do ws
            HTTP.WebSockets.send(ws, "ping")
            String(HTTP.WebSockets.receive(ws))
        end
        @test received == "ping!"
        # The event stream's own head carries the runtime's provenance.
        r = HTTP.get("$base/ticks?n=2"; retry=false, read_limit...)
        @test r.status == 200
        @test HTTP.header(r, "X-HTMXO-Service-Generation") == streams.generation
        @test !isempty(HTTP.header(r, "X-Request-ID", ""))
        @test frames(String(r.body)) == ["data: tick 1", "data: tick 2",
            "event: done\ndata: done 2", "event: close\ndata: "]
        # A streamed Markdown answer arrives part by part.
        early = Channel{String}(1)
        kept_text = Ref("")
        kept = @async HTTP.open("GET", "$base/kept", ["Accept" => "text/markdown"]) do io
            response = HTTP.startread(io)
            seen = UInt8[]
            while !eof(io)
                append!(seen, readavailable(io))
                if isempty(kept_text[]) && occursin("first part", String(copy(seen)))
                    kept_text[] = String(copy(seen))
                    put!(early, HTTP.header(response, "X-HTMXO-Service-Generation", ""))
                end
            end
            kept_text[] = String(seen)
        end
        @test within(() -> take!(early), 30) == streams.generation
        @test !istaskdone(kept)
        @test !occursin("last part", kept_text[])
        notify(KEPT_GATE)
        @test within(() -> fetch(kept), 30).status == 200
        @test occursin("last part", kept_text[])
        # A chunked request body reaches the route whole; a forwarded call
        # to the owning service stays a buffered request.
        uploaded = HTTP.open("POST", "$base/upload",
                ["Content-Type" => "application/x-www-form-urlencoded"]) do io
            write(io, "text=")
            write(io, "hello")
        end
        @test uploaded.status == 200
        forwarded = caller(HTTP.Request("POST", "/upload",
            ["Content-Type" => "application/x-www-form-urlencoded"], "text=abcdef"))
        @test forwarded.status == 200
        @test String(forwarded.body) == "6"
        operations = service_observations(streams).snapshot.operations
        socket = only(filter(o -> o.path == "/echo", operations))
        @test socket.verb === :WEBSOCKET
        @test socket.lifetime.completed == 1
        @test socket.lifetime.failures == 0
        @test only(filter(o -> o.path == "/upload", operations)).lifetime.completed == 2

        # Draining refuses new streams and ends open ones after the grace.
        opened = Channel{Symbol}(2)
        socket_end = @async HTTP.WebSockets.open("ws://127.0.0.1:$port/echo") do ws
            HTTP.WebSockets.send(ws, "hi")
            HTTP.WebSockets.receive(ws)
            put!(opened, :ws)
            try
                HTTP.WebSockets.receive(ws)
                :message
            catch err
                err isa HTTP.WebSockets.WebSocketError || rethrow()
                err.message.code
            end
        end
        event_text = Ref("")
        event_end = @async HTTP.open("GET", "$base/forever") do io
            HTTP.startread(io)
            seen = UInt8[]
            append!(seen, readavailable(io))
            put!(opened, :sse)
            while !eof(io)
                append!(seen, readavailable(io))
            end
            event_text[] = String(seen)
        end
        @test sort!([within(() -> take!(opened), 30) for _ in 1:2]) == [:sse, :ws]
        @test timedwait(() -> service_observations(streams).snapshot.streams == 2, 10) === :ok
        @test drain_service!(streams; timeout=20, stream_grace=0.2)
        @test within(() -> fetch(socket_end), 30) == 1001
        @test within(() -> fetch(event_end), 30).status == 200
        # Ended without the `close` event, so a browser's EventSource reconnects.
        @test "data: beat" in frames(event_text[])
        @test !occursin("event: close", event_text[])
        @test timedwait(() -> FOREVER_EXITED[], 10) === :ok
        @test service_observations(streams).snapshot.streams == 0
        @test HTTP.get("$base/status"; retry=false, status_exception=false, read_limit...).status == 503
        @test_throws Exception HTTP.WebSockets.open(_ -> nothing, "ws://127.0.0.1:$port/echo")
    finally
        notify(KEPT_GATE)
        terminate()
    end
end

@testitem "same-named @include mounts read only their own property, not sibling verb routes" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @htmx struct SameNameExternalChild
        did::String
        @get index() = "ext:" * did
    end
    @htmx struct SameNameInlineBundle
        @get index(; show::String="open") = "list:" * show
        @post index(; question::String="") = "create:" * question
        @delete index(; did::String="") = "delete:" * did
        @include index(did::String) = begin
            @get index() = "inline:" * did
            @post resolve(; choice::String="") = "resolve:" * did * ":" * choice
        end
    end
    @htmx struct SameNameExternalBundle
        @get index() = "ext-list"
        @post index(; title::String="") = "ext-create:" * title
        @include index(did::String) = SameNameExternalChild(did)
    end
    @htmx struct SameNameIncludeFirstBundle
        @include index(did::String) = begin
            @get index() = "first:" * did
        end
        @get index() = "first-list"
        @post index(; title::String="") = "first-create:" * title
    end
    @htmx struct SameNameNamedBundle
        @get item() = "item-list"
        @post item(; x::String="") = "item-create:" * x
        @include item(key::String) = begin
            @get detail() = "item-detail:" * key
        end
    end
    @htmx struct SameNameMountApp
        @include decisions = SameNameInlineBundle()
        @include ext_decisions = SameNameExternalBundle()
        @include first_decisions = SameNameIncludeFirstBundle()
        @include named = SameNameNamedBundle()
    end

    base = DynamicObjects.declaration_graph(SameNameMountApp)
    (; htmx_fragment) = HTMXObjects._application_descriptor_parts(SameNameMountApp)
    descriptor = application_descriptor(SameNameMountApp)

    mount_node(id) = only(filter(n -> n.id == id, htmx_fragment.nodes))
    mount_reads(id) = [e.to for e in htmx_fragment.edges if e.kind === :reads && e.from == id]

    inline_get = DynamicObjects.declaration_node_id(base, SameNameInlineBundle, :index; declaration=1)
    inline_post = DynamicObjects.declaration_node_id(base, SameNameInlineBundle, :index; declaration=2)
    inline_delete = DynamicObjects.declaration_node_id(base, SameNameInlineBundle, :index; declaration=3)
    inline_mount = DynamicObjects.declaration_node_id(base, SameNameInlineBundle, :index; declaration=4)
    @test mount_reads("htmx:mount:decisions/index") == [inline_mount]
    @test mount_node("htmx:mount:decisions/index").metadata.property_nodes == [inline_mount]
    @test !(inline_get in mount_reads("htmx:mount:decisions/index"))
    @test !(inline_post in mount_reads("htmx:mount:decisions/index"))
    @test !(inline_delete in mount_reads("htmx:mount:decisions/index"))

    ext_post = DynamicObjects.declaration_node_id(base, SameNameExternalBundle, :index; declaration=2)
    ext_mount = DynamicObjects.declaration_node_id(base, SameNameExternalBundle, :index; declaration=3)
    @test mount_reads("htmx:mount:ext_decisions/index") == [ext_mount]
    @test mount_node("htmx:mount:ext_decisions/index").metadata.property_nodes == [ext_mount]
    @test !(ext_post in mount_reads("htmx:mount:ext_decisions/index"))

    first_mount = DynamicObjects.declaration_node_id(base, SameNameIncludeFirstBundle, :index; declaration=1)
    first_post = DynamicObjects.declaration_node_id(base, SameNameIncludeFirstBundle, :index; declaration=3)
    @test mount_reads("htmx:mount:first_decisions/index") == [first_mount]
    @test mount_node("htmx:mount:first_decisions/index").metadata.property_nodes == [first_mount]
    @test !(first_post in mount_reads("htmx:mount:first_decisions/index"))

    named_post = DynamicObjects.declaration_node_id(base, SameNameNamedBundle, :item; declaration=2)
    named_mount = DynamicObjects.declaration_node_id(base, SameNameNamedBundle, :item; declaration=3)
    @test mount_reads("htmx:mount:named/item") == [named_mount]
    @test mount_node("htmx:mount:named/item").metadata.property_nodes == [named_mount]
    @test !(named_post in mount_reads("htmx:mount:named/item"))

    @test descriptor == application_descriptor(SameNameMountApp)

    routes = reflect(SameNameMountApp)
    get_routes = select_routes(routes; verb=:GET)
    mut_routes = vcat(select_routes(routes; verb=:POST), select_routes(routes; verb=:DELETE))
    plan = service_plan(SameNameMountApp, [
        ServiceSlice(:readfront; routes=get_routes),
        ServiceSlice(:control; routes=mut_routes, owns=[:state]),
    ]; resources=[:state => mut_routes])
    readfront = only(filter(s -> s.name === :readfront, plan.slices))
    for prop in (inline_mount, ext_mount, first_mount, named_mount)
        @test prop in readfront.execution.required
    end
    for prop in (inline_post, inline_delete, ext_post, first_post, named_post)
        @test !(prop in readfront.execution.required)
    end

    runtime = ServiceRuntime(plan, :readfront, SameNameMountApp(); token="tok", contract="same-name/v1")
    @test String(runtime(HTTP.Request("GET", "/decisions/d1")).body) == "inline:d1"
    @test String(runtime(HTTP.Request("GET", "/ext_decisions/e1")).body) == "ext:e1"
    @test String(runtime(HTTP.Request("GET", "/first_decisions/f1")).body) == "first:f1"
    @test String(runtime(HTTP.Request("GET", "/named/item/k1/detail")).body) == "item-detail:k1"
    @test runtime(HTTP.Request("POST", "/decisions")).status == 405
    @test runtime(HTTP.Request("POST", "/decisions/d1/resolve")).status == 404

    # Positive control: when an @include mount's own body actually reads an
    # owned-resource operation, service_plan still rejects a non-owner slice.
    @htmx struct LeakyIncludeBundle
        @get owned_read() = "owned"
        @post index(; question::String="") = question
        @include index(did::String) = SameNameExternalChild(string(did, ":", owned_read()))
    end
    @htmx struct LeakyMountApp
        @include leaky = LeakyIncludeBundle()
    end
    leaky_routes = reflect(LeakyMountApp)
    leaky_read = filter(r -> r.verb === :GET && r.path == "/leaky/{did}", leaky_routes)
    leaky_owned = filter(r -> !(r.verb === :GET && r.path == "/leaky/{did}"), leaky_routes)
    @test_throws ArgumentError service_plan(LeakyMountApp, [
        ServiceSlice(:readfront; routes=leaky_read),
        ServiceSlice(:control; routes=leaky_owned, owns=[:state]),
    ]; resources=[:state => leaky_owned])
end

@testitem "service slices serve declared vendorfiles, staticfiles and dynamicfiles mounts" setup=[HTMXOTestImports] tags=[:unit] begin
    @htmx struct MountSliceApp
        @get index() = "home"
        @get docs_page() = String(dispatch(:GET, "/docs/hello.txt").body)
        @post mutate(; v::String) = "saved:" * v
    end

    # Snapshot and restore global mount tables so this test leaves no leftovers.
    saved_mounts = lock(() -> copy(HTMXObjects._MOUNTED_ROUTERS), HTMXObjects._MOUNTED_ROUTERS_LOCK)
    saved_files = lock(() -> copy(HTMXObjects._FILE_MOUNTS), HTMXObjects._FILE_MOUNTS_LOCK)
    dir = mktempdir()
    dyn_dir = mktempdir()
    priv_dir = mktempdir()
    alt_dir = mktempdir()
    try
        lock(() -> empty!(HTMXObjects._MOUNTED_ROUTERS), HTMXObjects._MOUNTED_ROUTERS_LOCK)
        lock(() -> empty!(HTMXObjects._FILE_MOUNTS), HTMXObjects._FILE_MOUNTS_LOCK)

        write(joinpath(dir, "hello.txt"), "static-hello")
        write(joinpath(dir, "index.html"), "<h1>Docs Index</h1>")
        write(joinpath(dyn_dir, "live.txt"), "v1")
        write(joinpath(priv_dir, "secret.txt"), "top-secret")
        write(joinpath(alt_dir, "hello.txt"), "runtime-private-hello")

        plan = service_plan(MountSliceApp, [
            ServiceSlice(:readfront; routes=[:index, :docs_page],
                mounts=["/vendor", "docs/", "/dyn", "/secret"]),
            ServiceSlice(:control; routes=[:mutate], owns=[:store]),
        ]; resources=[:store => [:mutate]])

        # Normalization strips trailing slashes and ensures a leading slash.
        rf_slice = only(filter(s -> s.name === :readfront, plan.slices))
        @test rf_slice.mounts == ["/vendor", "/docs", "/dyn", "/secret"]

        # Refuses construction when declared mounts were not mounted yet.
        @test_throws ArgumentError ServiceRuntime(plan, :readfront, MountSliceApp();
            token="tok", contract="mounts/v1")

        # Mount globally, as existing unsplit apps do.
        vendorfiles()
        staticfiles(dir, "/docs")
        dynamicfiles(dyn_dir, "/dyn")
        staticfiles(priv_dir, "/secret"; private=true)

        # Middleware runs around mounted files too.
        seen_mw = String[]
        mw(next) = req -> begin
            push!(seen_mw, req.target)
            resp = next(req)
            HTTP.setheader(resp, "X-Mount-MW" => "yes")
            resp
        end

        rt = ServiceRuntime(plan, :readfront, MountSliceApp();
            token="tok", contract="mounts/v1", middleware=[mw])

        # Vendor asset: 200, ETag, 304 revalidation, ?v= immutable, gzip hint, linked runtime.
        vreq = HTTP.Request("GET", "/vendor/htmx.min.js")
        vresp = rt(vreq)
        @test vresp.status == 200
        @test occursin("htmx", String(vresp.body))
        @test HTTP.header(vresp, "X-Mount-MW") == "yes"
        @test HTTP.header(vresp, "X-HTMXO-Service-Generation") == rt.generation
        @test !isempty(HTTP.header(vresp, "X-Request-ID"))
        @test haskey(vreq.context, :htmxo_asset_encoding)
        etag = HTTP.header(vresp, "ETag")
        @test !isempty(etag)
        @test HTTP.header(vresp, "Cache-Control") == "no-cache"
        v304 = rt(HTTP.Request("GET", "/vendor/htmx.min.js", ["If-None-Match" => etag]))
        @test v304.status == 304
        ver = strip(etag, '"')
        vimm = rt(HTTP.Request("GET", "/vendor/htmx.min.js?v=" * ver))
        @test vimm.status == 200
        @test occursin("immutable", HTTP.header(vimm, "Cache-Control"))
        linked = rt(HTTP.Request("GET", "/vendor/htmxo/table_runtime.js"))
        @test linked.status == 200 && !isempty(linked.body)

        # Missing vendor file returns 404; wrong method returns 405; control does not serve /vendor.
        @test rt(HTTP.Request("GET", "/vendor/no-such-file.js")).status == 404
        @test rt(HTTP.Request("POST", "/vendor/htmx.min.js")).status == 405
        ctrl = ServiceRuntime(plan, :control, MountSliceApp(); token="tok", contract="mounts/v1")
        @test ctrl(HTTP.Request("GET", "/vendor/htmx.min.js")).status == 404

        # Bounded metrics: multiple distinct vendor files aggregate under ONE (:GET, "/vendor/**") bucket.
        obs = service_observations(rt).snapshot
        vendor_ops = filter(op -> op.path == "/vendor/**" || startswith(op.path, "/vendor/"), obs.operations)
        @test length(vendor_ops) == 1
        @test only(vendor_ops).verb === :GET && only(vendor_ops).path == "/vendor/**"
        @test only(vendor_ops).lifetime.requests >= 5

        # staticfiles: file bytes, folder 308 redirect, trailing-slash index, in-process dispatch.
        @test String(rt(HTTP.Request("GET", "/docs/hello.txt")).body) == "static-hello"
        redir = rt(HTTP.Request("GET", "/docs"))
        @test redir.status == 308 && HTTP.header(redir, "Location") == "docs/"
        @test String(rt(HTTP.Request("GET", "/docs/")).body) == "<h1>Docs Index</h1>"
        @test String(rt(HTTP.Request("GET", "/docs_page")).body) == "static-hello"

        # dynamicfiles picks up disk edits on the next request.
        @test String(rt(HTTP.Request("GET", "/dyn/live.txt")).body) == "v1"
        write(joinpath(dyn_dir, "live.txt"), "v2")
        @test String(rt(HTTP.Request("GET", "/dyn/live.txt")).body) == "v2"

        # private=true respects audience context (404 + X-HTMXO-Private for public readers).
        pub_req = HTTP.Request("GET", "/secret/secret.txt")
        pub_req.context[:htmxo_audience] = :public
        pub_resp = rt(pub_req)
        @test pub_resp.status == 404 && HTTP.header(pub_resp, "X-HTMXO-Private") == "true"
        priv_req = HTTP.Request("GET", "/secret/secret.txt")
        priv_req.context[:htmxo_audience] = :private
        @test String(rt(priv_req).body) == "top-secret"

        # mount_service_monitor! refuses shadowing a declared mount.
        @test_throws ArgumentError mount_service_monitor!(rt; path="/vendor/status")
        @test_throws ArgumentError mount_service_monitor!(rt; path="/docs")

        # Runtime-private overloads isolate one runtime without touching global ROUTER or other runtimes.
        staticfiles(rt, alt_dir, "/docs")
        @test String(rt(HTTP.Request("GET", "/docs/hello.txt")).body) == "runtime-private-hello"
        rt_other = ServiceRuntime(plan, :readfront, MountSliceApp(); token="tok", contract="mounts/v1")
        @test String(rt_other(HTTP.Request("GET", "/docs/hello.txt")).body) == "static-hello"
        @test_throws ArgumentError staticfiles(rt, alt_dir, "/undeclared")

        # do-block constructor mounts runtime-private copies with zero global registry state.
        lock(() -> empty!(HTMXObjects._MOUNTED_ROUTERS), HTMXObjects._MOUNTED_ROUTERS_LOCK)
        private_plan = service_plan(MountSliceApp, [
            ServiceSlice(:readfront; routes=[:index], mounts=["/docs", "/vendor"]),
            ServiceSlice(:control; routes=[:mutate], owns=[:store]),
        ]; resources=[:store => [:mutate]])
        rt_priv = ServiceRuntime(private_plan, :readfront, MountSliceApp();
                token="tok", contract="mounts/v1") do r
            staticfiles(r, alt_dir, "/docs")
            vendorfiles(r)
        end
        @test lock(() -> isempty(HTMXObjects._MOUNTED_ROUTERS), HTMXObjects._MOUNTED_ROUTERS_LOCK)
        @test String(rt_priv(HTTP.Request("GET", "/docs/hello.txt")).body) == "runtime-private-hello"
        @test rt_priv(HTTP.Request("GET", "/vendor/htmx.min.js")).status == 200
        # Missing one declared mount inside do-block still throws ArgumentError.
        @test_throws ArgumentError ServiceRuntime(private_plan, :readfront, MountSliceApp();
                token="tok", contract="mounts/v1") do r
            staticfiles(r, alt_dir, "/docs")
        end

        # Unclaimed process-global mount emits @warn unless warn_unclaimed=false.
        staticfiles(alt_dir, "/unclaimed-docs")
        unclaimed_plan = service_plan(MountSliceApp, [
            ServiceSlice(:readfront; routes=[:index]),
            ServiceSlice(:control; routes=[:mutate], owns=[:store]),
        ]; resources=[:store => [:mutate]])
        @test_logs (:warn, r"unclaimed-docs.*not claimed by any slice") ServiceRuntime(
            unclaimed_plan, :readfront, MountSliceApp(); token="tok", contract="mounts/v1")
        @test_logs ServiceRuntime(unclaimed_plan, :readfront, MountSliceApp();
            token="tok", contract="mounts/v1", warn_unclaimed=false)

        # Draining rejects mount requests with 503.
        @test drain_service!(rt; timeout=5)
        @test rt(HTTP.Request("GET", "/docs/hello.txt")).status == 503

        # Validation errors on mount declarations.
        @test_throws ArgumentError ServiceSlice(:a; mounts=["/docs", "docs/"])
        @test_throws ArgumentError ServiceSlice(:a; mounts=["/docs/*"])
        @test_throws ArgumentError service_plan(MountSliceApp, [
            ServiceSlice(:a; routes=[:index], mounts=["/__htmxobjects/services"])])
    finally
        lock(HTMXObjects._MOUNTED_ROUTERS_LOCK) do
            empty!(HTMXObjects._MOUNTED_ROUTERS)
            merge!(HTMXObjects._MOUNTED_ROUTERS, saved_mounts)
        end
        lock(HTMXObjects._FILE_MOUNTS_LOCK) do
            empty!(HTMXObjects._FILE_MOUNTS)
            merge!(HTMXObjects._FILE_MOUNTS, saved_files)
        end
        rm(dir; recursive=true, force=true)
        rm(dyn_dir; recursive=true, force=true)
        rm(priv_dir; recursive=true, force=true)
        rm(alt_dir; recursive=true, force=true)
    end
end

@testitem "service slices declare and run raw HTTP handlers with resource guards and poll-marker passthrough" setup=[HTMXOTestImports] tags=[:unit] begin
    @htmx struct RawProxyApp
        @get p() = "proxy-directory"
        @get status() = "ok"
        @post save(; v::String) = "saved:" * v
    end

    saved_mounts = lock(() -> copy(HTMXObjects._MOUNTED_ROUTERS), HTMXObjects._MOUNTED_ROUTERS_LOCK)
    saved_raw = lock(() -> copy(HTMXObjects._RAW_HANDLERS), HTMXObjects._RAW_HANDLERS_LOCK)
    try
        lock(() -> empty!(HTMXObjects._MOUNTED_ROUTERS), HTMXObjects._MOUNTED_ROUTERS_LOCK)
        lock(() -> empty!(HTMXObjects._RAW_HANDLERS), HTMXObjects._RAW_HANDLERS_LOCK)

        # @get /p coexists cleanly with raw handlers * /p/{slug} and * /p/{slug}/**.
        plan = service_plan(RawProxyApp, [
            ServiceSlice(:readfront; routes=[:p, :status]),
            ServiceSlice(:control; routes=[:save], owns=[:proxy_state],
                handlers=["* /p/{slug}", "* /p/{slug}/**"]),
        ]; resources=[:proxy_state => [:save, "* /p/{slug}", "* /p/{slug}/**"]])

        # Topology includes raw handlers and their guarding resources.
        topo = service_topology(plan)
        ctrl_topo = only(filter(s -> s.name === :control, topo.services))
        @test (:*, "/p/{slug}") in [(op.verb, op.path) for op in ctrl_topo.operations]
        @test (:*, "/p/{slug}/**") in [(op.verb, op.path) for op in ctrl_topo.operations]
        res_topo = only(filter(r -> r.name === :proxy_state, topo.resources))
        @test length(res_topo.routes) == 3
        @test occursin("/p/{slug}/**", sprint(show, MIME"text/html"(), service_topology_view(plan)))

        # One shared app-wide handler table may be passed to every runtime; each
        # runtime mounts only its own slice's declarations.
        proxy_fn(req) = begin
            slug = get(HTTP.getparams(req), "slug", "")
            preload = HTTP.header(req, "HX-Preloaded", "")
            HTTP.Response(200, "slug=$slug method=$(req.method) target=$(req.target) preload=$preload")
        end
        shared_handlers = [
            "* /p/{slug}" => proxy_fn,
            "* /p/{slug}/**" => proxy_fn,
        ]
        mw(next) = req -> begin
            resp = next(req)
            HTTP.setheader(resp, "X-Raw-MW" => "checked")
            resp
        end

        rf = ServiceRuntime(plan, :readfront, RawProxyApp(); token="tok", contract="raw/v1",
            handlers=shared_handlers, middleware=[mw])
        ctrl = ServiceRuntime(plan, :control, RawProxyApp(); token="tok", contract="raw/v1",
            handlers=shared_handlers, middleware=[mw])

        @test String(rf(HTTP.Request("GET", "/p")).body) == "proxy-directory"
        @test rf(HTTP.Request("GET", "/p/bruno")).status == 404
        @test ctrl(HTTP.Request("GET", "/p")).status == 404

        r1 = ctrl(HTTP.Request("GET", "/p/bruno"))
        @test r1.status == 200
        @test String(r1.body) == "slug=bruno method=GET target=/p/bruno preload="
        @test HTTP.header(r1, "X-Raw-MW") == "checked"
        @test HTTP.header(r1, "X-HTMXO-Service-Generation") == ctrl.generation

        # Raw handlers bypass _ServiceBlockingRouter so proxied HTMXObjects apps'
        # poll/operation/preload markers pass through. The @htmx routes on the
        # same runtime run them under its operation policy, and refuse them with
        # 400 under `operation_policy=:blocking`.
        r_poll = ctrl(HTTP.Request("POST", "/p/bruno/run?__htmxo_poll=1"))
        @test r_poll.status == 200 && occursin("target=/p/bruno/run?__htmxo_poll=1", String(r_poll.body))
        r_op = ctrl(HTTP.Request("GET", "/p/bruno/run?__htmxo_operation=op99"))
        @test r_op.status == 200 && occursin("__htmxo_operation=op99", String(r_op.body))
        r_pre = ctrl(HTTP.Request("GET", "/p/bruno/page", ["HX-Preloaded" => "true"]))
        @test r_pre.status == 200 && occursin("preload=true", String(r_pre.body))
        @test rf(HTTP.Request("GET", "/status?__htmxo_poll=1")).status == 200
        @test rf(HTTP.Request("GET", "/status?__htmxo_operation=op99")).status == 200
        @test rf(HTTP.Request("GET", "/status", ["HX-Preloaded" => "true"])).status == 204
        rf_blocking = ServiceRuntime(plan, :readfront, RawProxyApp(); token="tok", contract="raw/v1",
            handlers=shared_handlers, middleware=[mw], operation_policy=:blocking)
        @test rf_blocking(HTTP.Request("GET", "/status?__htmxo_poll=1")).status == 400
        @test rf_blocking(HTTP.Request("GET", "/status?__htmxo_operation=op99")).status == 400
        @test rf_blocking(HTTP.Request("GET", "/status", ["HX-Preloaded" => "true"])).status == 400

        # Bounded per-template metrics (not keyed by concrete slug/URL).
        ctrl_obs = service_observations(ctrl).snapshot
        sub_op = only(filter(op -> op.verb === :* && op.path == "/p/{slug}/**", ctrl_obs.operations))
        @test sub_op.lifetime.requests == 3

        # Missing declared handler, undeclared handler, duplicate, non-callable are refused.
        @test_throws ArgumentError ServiceRuntime(plan, :control, RawProxyApp();
            token="tok", contract="raw/v1", handlers=["* /p/{slug}" => proxy_fn])
        @test_throws ArgumentError ServiceRuntime(plan, :readfront, RawProxyApp();
            token="tok", contract="raw/v1", handlers=["GET /not-in-plan" => proxy_fn])
        @test_throws ArgumentError ServiceRuntime(plan, :control, RawProxyApp();
            token="tok", contract="raw/v1",
            handlers=["* /p/{slug}" => proxy_fn, "* /p/{slug}" => proxy_fn, "* /p/{slug}/**" => proxy_fn])
        @test_throws ArgumentError ServiceRuntime(plan, :control, RawProxyApp();
            token="tok", contract="raw/v1",
            handlers=["* /p/{slug}" => "not-callable", "* /p/{slug}/**" => proxy_fn])

        # mount_service_monitor! refuses shadowing a raw handler.
        @test_throws ArgumentError mount_service_monitor!(ctrl; path="/p/services")

        # Plan validation errors: resource violation, duplicate mutating/* owner,
        # colliding templates, collision with @htmx route, collision with mount glob,
        # reserved paths, bad wildcards/verbs.
        @test_throws ArgumentError service_plan(RawProxyApp, [
            ServiceSlice(:readfront; routes=[:p], handlers=["* /p/{slug}"]),
            ServiceSlice(:control; routes=[:save], owns=[:proxy_state]),
        ]; resources=[:proxy_state => [:save, "* /p/{slug}"]])
        @test_throws ArgumentError service_plan(RawProxyApp, [
            ServiceSlice(:a; routes=[:p], handlers=["* /p/{slug}"]),
            ServiceSlice(:b; routes=[:status], handlers=["* /p/{slug}"]),
        ])
        @test_throws ArgumentError service_plan(RawProxyApp, [
            ServiceSlice(:a; routes=[:p], handlers=["GET /p/{a}/**"]),
            ServiceSlice(:b; routes=[:status], handlers=["GET /p/{b}/**"]),
        ])
        @test_throws ArgumentError service_plan(RawProxyApp, [
            ServiceSlice(:a; routes=[:p], handlers=["GET /p"]),
        ])
        @test_throws ArgumentError service_plan(RawProxyApp, [
            ServiceSlice(:a; routes=[:p], mounts=["/vendor"]),
            ServiceSlice(:b; routes=[:status], handlers=["* /vendor/**"]),
        ])
        @test_throws ArgumentError service_plan(RawProxyApp, [
            ServiceSlice(:a; routes=[:p], handlers=["GET /__htmxobjects/services/observations"]),
        ])
        @test_throws ArgumentError ServiceSlice(:a; handlers=["GET /a/**/b"])
        @test_throws ArgumentError ServiceSlice(:a; handlers=["BREW /tea"])

        # route_handler! registers on unsplit ROUTER and feeds unclaimed-handler warnings.
        route_handler!("GET", "/unsplit-raw-probe", req -> HTTP.Response(200, "unsplit-ok"))
        @test String(HTMXObjects.ROUTER(HTTP.Request("GET", "/unsplit-raw-probe")).body) == "unsplit-ok"
        @test_logs (:warn, r"GET /unsplit-raw-probe.*not claimed by any slice") ServiceRuntime(
            plan, :readfront, RawProxyApp(); token="tok", contract="raw/v1", handlers=shared_handlers)
        @test_logs ServiceRuntime(plan, :readfront, RawProxyApp();
            token="tok", contract="raw/v1", handlers=shared_handlers, warn_unclaimed=false)
    finally
        lock(HTMXObjects._MOUNTED_ROUTERS_LOCK) do
            empty!(HTMXObjects._MOUNTED_ROUTERS)
            merge!(HTMXObjects._MOUNTED_ROUTERS, saved_mounts)
        end
        lock(HTMXObjects._RAW_HANDLERS_LOCK) do
            empty!(HTMXObjects._RAW_HANDLERS)
            merge!(HTMXObjects._RAW_HANDLERS, saved_raw)
        end
    end
end
