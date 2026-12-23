using PrecompileTools: @setup_workload, @compile_workload

# Keep these measured entry points in their owner's image. An application can
# invalidate some of them when it loads more methods, so its package workload
# also requests them in the world in which it will serve.
function _precompile_page_paths()
    precompile(_prestart_walk, (_LabelledControl, _PrestartWalk, Bool))
    precompile(_prestart_walk, (ReportView, _PrestartWalk, Bool))
    precompile(_close_preview_reader!, (_OperationPollEntry,))
    precompile(_sent_ahead_of, (_FreshOperation,))
    precompile(_operation_stream_watch, (Some{_FreshOperation}, String, Channel{String}))
    @static if isdefined(HTTP, :EmptyBody)
        request = HTTP.Request{HTTP.EmptyBody}
        stream = HTTP.Stream{false,request}
        response = HTTP.Response{HTTP.EmptyBody}
        precompile(_frame_buffered!, (request, response))
        precompile(_compress_buffered, (request, response))
        precompile(_sse_coding!, (stream, request))
        precompile(_end_sse_response, (stream,))
        for compressor in (_GzipFrames, _ZstdFrames)
            precompile(_compress_write, (compressor, stream, Ptr{UInt8}, UInt))
            precompile(_compress_finish, (compressor, stream))
        end
        precompile(_finish_sse_body, (SSEStream, Nothing, request, Nothing))
        precompile(_operation_pushable, (HTTP.Response{String},))
        precompile(_store_pushed_answer!, (String, String, HTTP.Response{String}, Dict{Symbol,Any}))
    end
    nothing
end

# Requests through what `serve` runs around a route: HTTP.jl's connection task
# for the handler `serve` builds with its default settings, the request read,
# the access log, the runtime tracker, compression, framing and the response
# write, for a request with and without a body and for each response body type
# `serve` writes. None of it depends on an application, and `dispatch` runs
# below all of it, so without this an app warmed through `dispatch` compiles it
# on its first real request (several seconds; snag first-http-reque-91aceff0).
# The routes live on a private router of `ROUTER`'s type, so the package's own
# routes stay empty, and everything `serve` and the requests change in the
# process is put back before the image is written.
const _SERVED_WORKLOAD_REQUESTS = (
    # A browser's page and fragment requests: compressed answers, with zstd
    # over HTTPS or on localhost and with gzip otherwise.
    ("GET", "/page", "Accept: text/html\r\nAccept-Encoding: gzip, deflate, br, zstd\r\n", ""),
    ("GET", "/page", "Accept: text/html\r\nAccept-Encoding: gzip\r\n", ""),
    ("GET", "/small", "HX-Request: true\r\nAccept-Encoding: gzip\r\n", ""),
    # A script's request: an uncompressed answer.
    ("GET", "/page", "", ""),
    # A form submission: a request with a body.
    ("POST", "/page", "HX-Request: true\r\nAccept-Encoding: gzip\r\n" *
        "Content-Type: application/x-www-form-urlencoded\r\n", "label=precompile"),
    ("POST", "/small", "Content-Type: application/x-www-form-urlencoded\r\n", "label=precompile"),
)

# The process-wide settings `_serve` installs, read and put back around the
# workload: `terminate` would reset them, and close a server `serve` started.
_served_workload_settings() = (OPERATION_LOG[], _SERVER[], _PRESTART_APP[],
    _OPERATION_STREAM[], _OPERATION_PUSH_APP[], _DEV_MODE[], _EAGER_REVISE_STOP[])
function _restore_served_workload_settings!(saved)
    OPERATION_LOG[], _SERVER[], _PRESTART_APP[], _OPERATION_STREAM[],
        _OPERATION_PUSH_APP[], _DEV_MODE[], _EAGER_REVISE_STOP[] = saved
    nothing
end

# One request of the workload over a fresh connection; its status code.
function _served_workload_request(port, (method, path, headers, body), timeout)
    head = "$method $path HTTP/1.1\r\nHost: 127.0.0.1\r\n$headers" *
           "Content-Length: $(ncodeunits(body))\r\nConnection: close\r\n\r\n"
    socket = Sockets.connect(Sockets.localhost, port)
    exchange = @async try
        write(socket, head, body)
        read(socket, String)
    finally
        close(socket)
    end
    spent = _prewarm_await(exchange, timeout)
    spent === nothing ||
        error(_prewarm_overrun("no answer to $method $path", timeout, spent))
    answer = fetch(exchange)
    m = match(r"^HTTP/1\.1 (\d{3})", answer)
    m === nothing && error("no HTTP answer to $method $path: $(repr(first(answer, 80)))")
    parse(Int, m[1])
end

function _with_served_workload(f)
    saved = _served_workload_settings()
    try
        # The server's tasks inherit this logger: its access-log lines are
        # formatted, as in a live app, but not printed into the build log.
        Base.CoreLogging.with_logger(f, Base.CoreLogging.SimpleLogger(devnull))
    finally
        _restore_served_workload_settings!(saved)
    end
end

function _precompile_served_requests(; timeout::Float64=60.0)
    router = HTTP.Router()
    page = repeat("<p>precompile</p>\n", 128) # over _COMPRESS_MIN_BYTES
    for method in ("GET", "POST"), (path, body) in (("/page", page), ("/small", "<p>ok</p>"))
        HTTP.register!(router, method, path, _ ->
            HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], body))
    end
    statuses = Int[]
    _with_served_workload() do
        server = _serve(router; workload=true, host="127.0.0.1", port=0,
                        listenany=true, async=true, revise=nothing,
                        parallel=:interactive)
        finished = false
        try
            for request in _SERVED_WORKLOAD_REQUESTS
                push!(statuses, _served_workload_request(HTTP.port(server), request, timeout))
            end
            finished = true
        finally
            # After a failure a request may still be open: close at once.
            finished ? close(server) : HTTP.forceclose(server)
        end
    end
    all(==(200), statuses) || error("served workload answered $statuses")
    statuses
end

# A small package-owned surface exercises metadata-driven forms without
# registering a router, starting a server, or executing an application job.
@htmx struct _PrecompileSurface
    @get preview(count::Int=1) = h.p(string(count))
end

# A small package-owned multi-level `@include` hierarchy exercises
# `service_plan`, `ServiceRuntime`, local request execution and draining.
# The optional served workload uses only private loopback listeners.
@htmx struct _PrecompileServiceChild
    "Precompile service index."
    @get index() = h.p("ok")
    "Precompile service plain text response."
    @get plain(name::String) =
        HTTP.Response(200, ["Content-Type" => "text/plain; charset=utf-8"], name)
    @post update(; value::Int=1) = string(value)
end

@htmx struct _PrecompileServiceGroup
    @include child = _PrecompileServiceChild()
end

@htmx struct _PrecompileServiceApp
    @include group = _PrecompileServiceGroup()
end

# Keep the HTTP client from pooling a workload socket. Closing the entire
# pool here would disturb other users of HTTP in the same process.
_workload_connection(next) = function (req)
    response = next(req)
    HTTP.setheader(response, "Connection" => "close")
    response
end

# Use the same handler and control state as run_service, without waiting for
# an exit command or starting a task. Neither runtime declares any tasks.
function _with_workload_service(f, runtime)
    runtime.control = _ServiceControl(Pair{Symbol,Function}[], Channel{Tuple{Float64,Float64}}(1), false)
    try
        server = serve(runtime; workload=true, port=0, async=true)
        try
            f("http://127.0.0.1:$(HTTP.port(server))")
        finally
            HTTP.forceclose(server)
        end
    finally
        runtime.control = nothing
    end
end

# Local dispatch misses both HTTP.jl's service handler and the replacement
# client. Switch a private reader to a private writer so the reader also
# performs the candidate observation over HTTP, as a remote caller would.
function _precompile_service_requests(reader, writer)
    ctx = _ReplaceContext(writer.name, writer.token, writer.contract, Pair{String,String}[], 60.0)
    _with_served_workload() do
        _with_workload_service(writer) do origin
            observation = _service_observe_origin(ctx, writer.name, origin;
                headers=ctx.headers, timeout=ctx.timeout)
            observation.status === :ok || error("service observation failed: $(observation.status)")
            manifest = service_manifest(reader; peer=writer.name, origin, timeout=ctx.timeout)
            manifest.status === :ok || error("service manifest failed: $(manifest.status)")
            _with_workload_service(reader) do caller
                target = RemoteRuntime(caller)
                previous = _replace_current(target, ctx)
                checked = _replace_check(target, ctx, origin)
                checked isa NamedTuple && checked.ok || error("a workload target refuses its own service: $checked")
                switched = _replace_switch(target, ctx, origin; adopt_routes=checked.changed, expected_origin=previous.origin,
                    candidate_generation=writer.generation)
                switched.switched || error("service workload switch failed: $(switched.status)")
                _replace_drain(target, ctx, switched, ctx.timeout) || error("peer did not drain")
            end
            _replace_methods(ctx, origin) === nothing || error("the workload's package keeps no methods")
            for action in ("start_tasks", "stop_tasks", "exit")
                response = _replace_control(ctx, origin, ["action" => action])
                response.status == (action == "exit" ? 202 : 200) ||
                    error("service workload $action failed: $(_replace_refused(response))")
            end
        end
    end
    nothing
end

function _precompile_service_paths(served=nothing)
    app = _PrecompileServiceApp()
    try
        single = service_plan(_PrecompileServiceApp,
            [ServiceSlice(:reader; routes=[r"^/group/child"])])
        split = service_plan(_PrecompileServiceApp, [
            ServiceSlice(:reader; routes=[r"^/group/child"], forwards=[:update => :writer]),
            ServiceSlice(:writer; routes=[:update], owns=[:state]),
        ]; resources=[:state => [:update]])
        runtime = ServiceRuntime(single, :reader, app;
            token="precompile-token", contract="precompile/1")
        r_plain = runtime(HTTP.Request("GET", "/group/child/plain/ok"))
        r_node = runtime(HTTP.Request("GET", "/group/child", ["HX-Request" => "true"]))
        r_miss = runtime(HTTP.Request("GET", "/missing"))
        r_plain.status == 200 && r_node.status == 200 && r_miss.status == 404 ||
            error("service workload answered $((r_plain.status, r_node.status, r_miss.status))")
        drain_service!(runtime; timeout=1) || error("service workload did not drain")
        fwd_runtime = ServiceRuntime(split, :reader, app;
            endpoints=Dict(:writer => "http://127.0.0.1:1"),
            token="precompile-token", contract="precompile/1", middleware=[_workload_connection])
        writer_runtime = ServiceRuntime(split, :writer, app;
            token="precompile-token", contract="precompile/1", middleware=[_workload_connection])
        r_post = writer_runtime(HTTP.Request("POST", "/group/child/update"))
        r_post.status == 200 || error("service workload POST answered $(r_post.status)")
        served === nothing || served(fwd_runtime, writer_runtime)
        drain_service!(fwd_runtime; timeout=1) || error("forwarded service workload did not drain")
        drain_service!(writer_runtime; timeout=1) || error("writer service workload did not drain")
        # Manifests: derive, serialize, read back and compose without the root.
        manifests = [_service_manifest_from_json(JSON.parse(
                         _schema_json(_service_manifest_value(service_manifest(split, name)))))
                     for name in (:reader, :writer)]
        composed = service_plan(manifests)
        composed_runtime = ServiceRuntime(composed, :reader, app;
            endpoints=Dict(:writer => "http://127.0.0.1:1"),
            token="precompile-token", contract="precompile/1")
        composed_runtime(HTTP.Request("GET", "/group/child/plain/ok")).status == 200 ||
            error("composed service workload failed")
        service_manifest(composed_runtime).status === :ok || error("service manifest read failed")
        own = service_manifest(_PrecompileServiceApp; name=:whole, owns=[:state],
            resources=[:state => [:update]], tasks=[:sweeper => :state])
        precompile_service(_PrecompileServiceApp, own)
        # A service package's build reads a list, and its process answers one.
        methods = _methods_build(ScopedValues, """
            precompile(Tuple{typeof(Base.identity), Array{T, 1} where T<:Integer})
            precompile(Tuple{typeof(ScopedValues.missing_name), Base.Val{(:a, 1)}})
            """; packages=[ScopedValues])
        methods = _methods_build(ScopedValues, _methods_answer(methods, "").list; packages=[ScopedValues])
        mktemp() do path, io
            write(io, "precompile(Tuple{typeof(Base.sin), Float64})\n")
            close(io)
            _service_json((; package="ScopedValues", _methods_answer(methods, path)...))
        end
        service_warm_routes(_PrecompileServiceApp, own)
        drain_service!(composed_runtime; timeout=1) || error("composed service workload did not drain")
        # Deeper `@include` chains hit `Dict{Tuple{Type,Symbol,Tuple},_ReflectParamEntry}`
        # with `NTuple{D,DataType}` keys; precompile depths 3–4 once here.
        D = Dict{Tuple{Type,Symbol,Tuple},_ReflectParamEntry}
        for K in (Tuple{DataType,Symbol,NTuple{3,DataType}},
                  Tuple{DataType,Symbol,NTuple{4,DataType}})
            precompile(get, (D, K, Nothing))
            precompile(setindex!, (D, _ReflectParamEntry, K))
        end
    finally
        lock(_root_providers_lock) do
            delete!(_root_providers, _PrecompileServiceApp)
            delete!(_semantic_root_types, _PrecompileServiceApp)
        end
        delete!(_root_templates, _PrecompileServiceApp)
        delete!(_operation_policies, _PrecompileServiceApp)
        delete!(_included_type_parents, _PrecompileServiceGroup)
        delete!(_included_type_parents, _PrecompileServiceChild)
        for T in (_PrecompileServiceApp, _PrecompileServiceGroup, _PrecompileServiceChild)
            lock(_property_descriptors_memo.lock) do
                delete!(_property_descriptors_memo.entries, T)
            end
            lock(_semantic_descriptor_memo.lock) do
                delete!(_semantic_descriptor_memo.entries, T)
            end
        end
    end
    nothing
end

@setup_workload let rows = [(; id=i, name="row $i", amount=i / 10) for i in 1:2]
    @compile_workload begin
        _precompile_page_paths()
        # Only an optimization: a host without a loopback network still builds
        # the package, and its first served request compiles this instead.
        try
            _precompile_served_requests()
        catch err
            @warn "HTMXObjects could not precompile `serve`'s request path; an app's first served request compiles it" exception=(err, catch_backtrace())
        end
        _precompile_service_paths() do reader, writer
            try
                _precompile_service_requests(reader, writer)
            catch err
                @warn "HTMXObjects could not precompile live service requests" exception=(err, catch_backtrace())
            end
        end
        table = master_detail_table(["Name", "Amount"], rows;
            key=x -> x.id, master=x -> h.tr(h.td(x.name), number_cell(x.amount)),
            detail=x -> h.p(x.name), id="precompile-table")
        repr(MIME"text/html"(), table)
        _table_markdown(table)
        try
            surface = semantic_app(_PrecompileSurface())
            for runtime in (:inline, :linked)
                page = htmx(surface; runtime, assets="/vendor")
                repr(MIME"text/html"(), page)
            end
        finally
            # semantic_app retains its root for later operations. A workload
            # has no later request: never serialize its synthetic root state.
            lock(_root_providers_lock) do
                delete!(_root_providers, _PrecompileSurface)
                delete!(_semantic_root_types, _PrecompileSurface)
            end
            delete!(_property_descriptors_memo.entries, _PrecompileSurface)
            delete!(_semantic_descriptor_memo.entries, _PrecompileSurface)
        end
    end
end
