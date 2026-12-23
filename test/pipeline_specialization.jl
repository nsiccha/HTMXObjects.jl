using TestItemRunner

# The operation pipeline between a route's handler and its body is generic, so
# it is inferred and compiled once for every route, not once per route type and
# keyword set. Up to 0.1.309 `@nospecialize` alone kept one machine-code copy of
# each pipeline function but still inferred it once per route, and the closures
# over a route's values (the runtime-job block, the fresh computation, the
# materialization block) were compiled once per route. Every promotion of the
# KnowledgeBase replayed both (snag operation-pipeli-43942fef).
@testmodule PipelineSpecializationFixtures begin
    using HTMXObjects
    import HTMXObjects: h
    export PIPELINE_ROUTES, has_code, code_signatures, routed

    const PIPELINE_ROUTES = Type[]
    for i in 1:6
        T = Symbol("PipelineRoute", i)
        K = isodd(i) ? :String : :Int
        d = isodd(i) ? "x" : 1
        @eval begin
            @htmx struct $T
                "Read pipeline route $($i)"
                @get $(Symbol("pipeline_get", i))(; k::$K=$d) =
                    h.p(string("get", $i, ":", k))
                "Write pipeline route $($i)"
                @post $(Symbol("pipeline_post", i))(; k::$K=$d) =
                    h.p(string("post", $i, ":", k))
                "Queued pipeline route $($i)"
                @queued @get $(Symbol("pipeline_queued", i))(; k::$K=$d) =
                    h.p(string("queued", $i, ":", k))
            end
            push!(PIPELINE_ROUTES, $T)
        end
    end

    # A method instance counts only if it holds code (a cached CodeInstance,
    # inferred or compiled). From Julia 1.14 an instance can also be an empty
    # record of a call signature that was then widened; it costs nothing.
    has_code(mi) = mi isa Core.MethodInstance && isdefined(mi, :cache)

    # Every method instance of `f`: its own methods and, for a function with
    # keywords, the keyword body. A keyword function's `Core.kwcall` method is
    # left out: `Base.@nospecializeinfer` does not reach it, which is why the
    # pipeline passes route-typed values positionally.
    function code_signatures(f)
        ms = collect(methods(f))
        for m in copy(ms)
            isempty(Base.kwarg_decl(m)) && continue
            append!(ms, methods(Base.bodyfunction(m)))
        end
        [mi.specTypes for m in unique(ms) for mi in Base.specializations(m)
         if has_code(mi)]
    end
    routed(sig) = any(T -> occursin(string(nameof(T)), string(sig)), PIPELINE_ROUTES)
end

# What a poller needs compiled waits for a cold route's body, which holds the
# compile lock, so it is compiled once for all routes too, Treebars' part of it
# included (snag cold-route-body-09f5f874). A route parameter named like one of
# Treebars' own poller options reaches the route, not the poller.
@testitem "the way to a poller is compiled once for every route" setup=[PipelineSpecializationFixtures] tags=[:unit] begin
    using HTMXObjects, Treebars
    import HTMXObjects: h
    extension = Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt)
    body(response) = String(HTMXObjects._message_body_bytes(response))
    hx = ["HX-Request" => "true"]
    operation_policy = OperationPolicy(:polling; grace_period=0.0)
    for (i, T) in enumerate(PIPELINE_ROUTES)
        route!(T())
        v = isodd(i) ? "y" : "2"
        for verb in (:GET, :POST)
            answer = dispatch(verb, "/pipeline_$(lowercase(string(verb)))$i?k=$v";
                              headers=hx, operation_policy)
            @test answer.status == 200
        end
    end
    release = Base.Event()     # so that its first answer is a poller
    @htmx struct PipelineOptionApp
        @get pipeline_option(; label::String="none", chrome::String="none") =
            (wait(release); h.p(label, "/", chrome))
    end
    route!(PipelineOptionApp())
    poller = body(dispatch(:GET, "/pipeline_option?label=mine&chrome=plain";
                           headers=hx, operation_policy))
    poll_url = replace(match(r"hx-get=\"([^\"]*)\"", poller)[1], "&amp;" => "&")
    notify(release)
    @test timedwait(20; pollint=0.05) do
        contains(body(dispatch(:GET, poll_url; headers=hx, operation_policy)),
                 "mine/plain")
    end === :ok

    for f in (Treebars.polling_fetchindex, extension._poll_operation,
              extension._polled_answer, HTMXObjects._join_sent_ahead!,
              HTMXObjects._sent_ahead_of, HTMXObjects._runtime_await,
              HTMXObjects._await_operation_finish,
              HTMXObjects._operation_ready_terminal_fallback)
        sigs = code_signatures(f)
        @test !isempty(sigs)
        @test !any(routed, sigs)
    end
end

@testitem "the operation pipeline is inferred once for every route" setup=[PipelineSpecializationFixtures] tags=[:unit] begin
    using HTMXObjects
    body(response) = String(HTMXObjects._message_body_bytes(response))
    hx = ["HX-Request" => "true"]
    for (i, T) in enumerate(PIPELINE_ROUTES)
        route!(T())
        v = isodd(i) ? "y" : "2"
        for operation_policy in (:auto, :blocking)
            @test contains(body(dispatch(:GET, "/pipeline_get$i?k=$v";
                headers=hx, operation_policy)), "get$i:$v")
            @test contains(body(dispatch(:POST, "/pipeline_post$i?k=$v";
                headers=hx, operation_policy)), "post$i:$v")
        end
        @test contains(body(dispatch(:GET, "/pipeline_get$i?k=$v")), "get$i:$v")
        # A `@queued` route runs as a runtime job, through the job queue; both
        # requests answer inline (a polled first call may outlast the grace
        # period while it compiles).
        for queued in (dispatch(:GET, "/pipeline_queued$i?k=$v"; headers=hx,
                                operation_policy=:blocking),
                       dispatch(:GET, "/pipeline_queued$i?k=$v"))
            @test queued.status == 200
            @test contains(body(queued), "queued$i:$v")
        end
    end

    # Control: the requests really reached six route types, and what a route
    # declares itself (its argument extractor) still compiles per route.
    @test count(routed, code_signatures(HTMXObjects._extract_args)) >= length(PIPELINE_ROUTES)

    for f in (HTMXObjects._run_operation, HTMXObjects._execute_operation,
              HTMXObjects._execute_operation_fresh, HTMXObjects._with_runtime_job,
              HTMXObjects._bind_operation_context, HTMXObjects._execute_materialization,
              HTMXObjects._materialize_route, HTMXObjects._check_undeclared_params,
              HTMXObjects._operation_poll_signature, HTMXObjects._operation_grace_fetch,
              HTMXObjects._start_background_operation, HTMXObjects._new_operation_poll_entry)
        sigs = code_signatures(f)
        @test !isempty(sigs)
        @test !any(routed, sigs)
    end
    # The pipeline hands work on as an `_UntypedCall`, whose call compiles once
    # per appended job type, never per route.
    calls = [mi.specTypes for m in methods(HTMXObjects._UntypedCall(identity, ()))
             for mi in Base.specializations(m) if has_code(mi)]
    @test !isempty(calls)
    @test !any(routed, calls)
end
