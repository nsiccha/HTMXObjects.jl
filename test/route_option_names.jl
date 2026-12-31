using TestItemRunner

# DynamicObjects' reads take options of their own (`force`, `retry_failed`,
# `fetch`). A route's parameter of that name is the route's, on every way to it.
@testitem "a parameter named like a read option leaves its operation alone" tags=[:unit, :semantic] begin
    using HTMXObjects, Treebars
    import HTMXObjects: h
    import HTMXObjects.DynamicObjects: @fetch!
    const seen = Channel{Any}(Inf)
    runs() = (all = Any[]; while isready(seen) push!(all, take!(seen)) end; all)
    @htmx struct OptionNames
        "Count the pages."
        slow_count(tag) = (sleep(0.6); tag)
        work(tag, fails) = (put!(seen, tag); @fetch!(__status__, slow_count(tag));
                            fails && error("failed on purpose"); h.p("done $tag"))
        @queued @get by_again(; fails::Bool=false, again::Bool=false) = work("again $again", fails)
        @queued @get by_force(; fails::Bool=false, force::Bool=false) = work("force $force", fails)
        @queued @get by_retry_failed(; fails::Bool=false, retry_failed::Bool=false) = work("retry $retry_failed", fails)
        @queued @get by_fetch(; fails::Bool=false, fetch::Bool=false) = work("fetch $fetch", fails)
        "Count on request."
        @get plain_force(; fails::Bool=false, force::Bool=false) = work("plain $force", fails)
    end
    route!(OptionNames(); operation_policy=OperationPolicy(:polling; grace_period=0.0))
    pages = String[]
    function ask(target, headers)
        answer = dispatch(:GET, target; headers)
        push!(pages, String(copy(HTMXObjects._message_body_bytes(answer))))
        answer
    end
    follow(url) = (empty!(pages); final_answer(ask, url; headers=["HX-Request" => "true"],
                                               wall_seconds=30, pause=0.05))
    # What the body was given is part of its tag.
    for (route, key, tag) in (("by_again", "again", "again true"), ("by_force", "force", "force true"),
                              ("by_retry_failed", "retry_failed", "retry true"), ("by_fetch", "fetch", "fetch true"),
                              ("plain_force", "force", "plain true"))
        @testset "$route" begin
            done = follow("/$route?$key=true")
            @test done.requests > 2 && isempty(done.error_id) && contains(done.answer, "done $tag")
            @test runs() == [tag]
            @test any(contains("Count the pages"), pages[1:end-1])

            failed = follow("/$route?fails=true&$key=true")
            @test failed.requests > 2 && !isempty(failed.error_id)
            @test runs() == [tag]
        end
    end
end

@testitem "a parameter named like a read option reaches the route on every path" tags=[:unit, :semantic] begin
    using HTMXObjects, Treebars
    import HTMXObjects: h
    const seen = Channel{Any}(Inf)
    const gate = Ref(Base.Event())
    runs() = (all = Any[]; while isready(seen) push!(all, take!(seen)) end; all)
    given(tag) = (put!(seen, tag); wait(gate[]); h.p("done $tag"))
    @htmx struct OptionPaths
        "Read with force."
        @get force(n::Int; force::Bool=false) = given("$n $force")
        "Read with retry_failed."
        @get retry(n::Int; retry_failed::Bool=false) = given("$n $retry_failed")
        "Read with fetch."
        @get fetches(n::Int; fetch::Bool=false) = given("$n $fetch")
        "Read queued."
        @queued @get queued(n::Int; force::Bool=false, retry_failed::Bool=false, fetch::Bool=false) =
            given("$n $force $retry_failed $fetch")
        "Submit."
        @post submit(n::Int; force::Bool=false, retry_failed::Bool=false, fetch::Bool=false) =
            given("$n $force $retry_failed $fetch")
    end
    body(answer) = String(copy(HTMXObjects._message_body_bytes(answer)))
    hold!() = gate[] = Base.Event()
    three = "force=true&retry_failed=true&fetch=true"
    cases = ((:GET, "force", "force=true", "true", "Read with force."),
             (:GET, "retry", "retry_failed=true", "true", "Read with retry_failed."),
             (:GET, "fetches", "fetch=true", "true", "Read with fetch."),
             (:GET, "queued", three, "true true true", "Read queued."),
             (:POST, "submit", three, "true true true", "Submit."))

    app = OptionPaths()
    route!(app; operation_policy=OperationPolicy(:polling; grace_period=0.0))
    for governed in (false, true)
        # Makes the root a semantic app's: retained, and its reads governed.
        governed && HTMXObjects._activate_semantic_root_provider!(app)
        @test (OptionPaths in HTMXObjects._semantic_root_types) == governed
        @testset "$verb $route, governed=$governed" for (verb, route, query, given_values, description) in cases
            blocking(n; kw...) = dispatch(verb, "/$route/$n?$query"; operation_policy=:blocking, kw...)
            hold!()
            notify(gate[])
            answer = blocking(1)
            @test answer.status == 200 && contains(body(answer), "done 1 $given_values")
            @test runs() == ["1 $given_values"]

            hold!()
            Treebars.with_progress(:state; description="caller") do parent
                running = Threads.@spawn blocking(2; parent)
                started = timedwait(() -> isready(seen) || istaskdone(running), 60; pollint=0.01)
                during = Treebars.render_text(parent)
                notify(gate[])
                nested = fetch(running)
                @test started === :ok && runs() == ["2 $given_values"]
                @test nested.status == 200 && contains(body(nested), "done 2 $given_values")
                # A read's node stays in the caller's tree; a submission's leaves it
                # when it ends. A governed read's is attached only then.
                verb === :GET && @test contains(Treebars.render_text(parent), description)
                (governed && verb === :GET) || @test contains(during, description)
            end

            verb === :GET || continue
            hold!()
            requests = Ref(0)
            polled = final_answer("/$route/3?$query"; headers=["HX-Request" => "true"],
                                  wall_seconds=60, pause=0.05) do target, headers
                (requests[] += 1) == 4 && notify(gate[])
                dispatch(:GET, target; headers)
            end
            @test polled.requests > 3 && isempty(polled.error_id)
            @test contains(polled.answer, "done 3 $given_values")
            @test runs() == ["3 $given_values"]
        end
    end
end

# `_materialize_route` reads a memoized route in two ways: under a caller's node,
# and otherwise with `fetch`, which waits for the value or gets a handle to poll.
# `fetch` belongs to that read: a route that does not declare it never sees it.
@testitem "a memoized route answers the same inline, polled and under a caller's node" tags=[:unit, :semantic] begin
    using HTMXObjects, Treebars
    import HTMXObjects: h
    const seen = Channel{Any}(Inf)
    runs() = (all = Any[]; while isready(seen) push!(all, take!(seen)) end; all)
    @htmx struct ReadPaths
        work(tag) = (put!(seen, tag); sleep(0.6); h.p("done $tag"))
        "Count alone."
        @get alone(id::Int; n::Int=1) = work("alone $id $n")
        "Count beside a fresh submission."
        @get beside(id::Int; n::Int=1) = work("beside $id $n")
        # `@fresh` marks the property's name in DynamicObjects, so a plain call of
        # the GET route would compute afresh too, and hand `fetch` to its body.
        @fresh @post beside(id::Int; n::Int=1) = work("posted $id $n")
    end
    body(answer) = String(copy(HTMXObjects._message_body_bytes(answer)))
    hx = ["HX-Request" => "true"]
    for (route, description) in (("alone", "Count alone."), ("beside", "Count beside a fresh submission."))
        @testset "$route" begin
            route!(ReadPaths())
            inline = dispatch(:GET, "/$route/1?n=2"; headers=hx, operation_policy=:blocking)
            @test inline.status == 200 && contains(body(inline), "done $route 1 2")
            @test runs() == ["$route 1 2"]

            Treebars.with_progress(:state; description="caller") do parent
                nested = dispatch(:GET, "/$route/2?n=3"; headers=hx, parent, operation_policy=:blocking)
                @test nested.status == 200 && contains(body(nested), "done $route 2 3")
                @test runs() == ["$route 2 3"]
                @test contains(Treebars.render_text(parent), description)
            end

            route!(ReadPaths(); operation_policy=OperationPolicy(:polling; grace_period=0.0))
            polled = final_answer("/$route/3?n=4"; headers=hx, wall_seconds=30, pause=0.05) do target, headers
                dispatch(:GET, target; headers)
            end
            @test polled.requests > 2 && isempty(polled.error_id)
            @test contains(polled.answer, "done $route 3 4")
            @test runs() == ["$route 3 4"]
        end
    end
end

@testitem "precompile_routes! accepts a memoized route named like a @fresh one" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h
    @htmx struct FreshFirst
        @fresh @post beside(id::Int; fetch::Bool=false) = h.p("posted $id $fetch")
        @get beside(id::Int; fetch::Bool=false) = h.p("read $id $fetch")
    end
    @htmx struct FreshLast
        @get beside(id::Int; fetch::Bool=false) = h.p("read $id $fetch")
        @fresh @post beside(id::Int; fetch::Bool=false) = h.p("posted $id $fetch")
    end
    for App in (FreshFirst, FreshLast)
        rows = precompile_routes!(App)
        @test sort([row.verb for row in rows]) == [:GET, :POST]
        @test all(row -> row.precompiled, rows)
        route!(App(); operation_policy=:blocking)
        for (verb, word) in ((:GET, "read"), (:POST, "posted"))
            answer = dispatch(verb, "/beside/1?fetch=true")
            @test contains(String(HTMXObjects._message_body_bytes(answer)), "$word 1 true")
        end
    end
end
