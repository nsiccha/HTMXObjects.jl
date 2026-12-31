using TestItemRunner

# DynamicObjects' reads take options of their own (`force`, `retry_failed`,
# `fetch`), and a route's parameters reach it as keywords of the same call.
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
        @queued @get by_retry_failed(; fails::Bool=false, retry_failed::Bool=false) = work("retry", fails)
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
    # What the body was given is part of its tag. DynamicObjects does not hand a
    # memoized body a keyword named `retry_failed`, so that one shows no value.
    for (route, key, tag) in (("by_again", "again", "again true"), ("by_force", "force", "force true"),
                              ("by_retry_failed", "retry_failed", "retry"), ("plain_force", "force", "plain true"))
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

    # Under a caller's node, the route still gets its `force`, and its node
    # still hangs there.
    route!(OptionNames())
    Treebars.with_progress(:state; description="caller") do parent
        answer = dispatch(:GET, "/plain_force?force=true"; parent)
        @test contains(String(HTMXObjects._message_body_bytes(answer)), "done plain true")
        @test runs() == ["plain true"]
        @test contains(Treebars.render_text(parent), "Count on request.")
    end
end
