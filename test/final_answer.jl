using TestItemRunner

@testitem "final_answer reads a slow page as the browser ends up showing it" tags=[:unit, :server] begin
    using HTMXObjects, HTTP, Sockets
    using Treebars
    import HTMXObjects: h
    const page_gate, part_gate = Base.Event(), Base.Event()
    const runs, part_runs = Threads.Atomic{Int}(0), Threads.Atomic{Int}(0)
    @htmx struct SettledPages
        __page__(body) = htmx(h.main(h.h1("Shell"), body, h.footer("end")); pico_version=nothing)
        @fresh @get slow() = (Threads.atomic_add!(runs, 1); wait(page_gate); h.p("page-done"))
        @fresh @get part() = (Threads.atomic_add!(part_runs, 1); wait(part_gate); h.p("part-done"))
        @fresh @get broken() = (sleep(1.5); error("broken on purpose"))
        @get quick() = h.p("quick-done")
    end
    route!(SettledPages())
    asked = Tuple{String,Vector}[]
    ask(target, headers) = (push!(asked, (target, headers)); dispatch(:GET, target; headers))
    settled(target; kwargs...) = final_answer(ask, target; wall_seconds=60, pause=0.05, kwargs...)

    quick = settled("/quick")
    @test quick.requests == 1 && quick.status == quick.final_status == 200 && contains(quick.body, "quick-done")
    @test only(asked) == ("/quick", ["Accept" => "text/html"])

    # A page: the answer stands where the loading content was, inside the shell.
    Timer(_ -> notify(page_gate), 3)
    page = settled("/slow"; headers=["Cookie" => "a=b"])
    @test page.requests > 1 && page.status == 200 && page.final_status == 286 && page.error_id == ""
    @test contains(page.body, r"Shell.*page-done.*end"s) && !contains(page.body, "data-htmxo-operation-load")
    @test contains(page.answer, "page-done") && !contains(page.answer, "Shell")
    @test runs[] == 1
    @test all(("Cookie" => "a=b") in headers for (target, headers) in asked[2:end])
    @test all(("HX-Request" => "true") in headers for (target, headers) in asked[3:end])

    # A fragment, over HTTP: the first answer is the poller itself. Its polls join
    # that one run, also when the caller's `HX-Request` comes right before `Accept`.
    port = let s = Sockets.listenany(Sockets.localhost, 20000); close(s[2]); Int(s[1]) end
    server = serve(; port, async=true, access_log=nothing, runtime_tracking=false)
    try
        Timer(_ -> notify(part_gate), 3)
        part = final_answer("http://127.0.0.1:$port/part"; headers=["HX-Request" => "true", "Accept" => "text/html"],
                            wall_seconds=60, pause=0.05)
        @test part.requests > 1 && part.final_status == 286 && contains(part.body, "part-done") && part.body == part.answer
        @test part_runs[] == 1
    finally
        close(server)
        HTMXObjects._SERVER[] = nothing
    end

    # A failure ends the operation too, and names its error.
    failed = settled("/broken")
    @test failed.requests > 1 && !isempty(failed.error_id) && HTTP.header(failed.response, "X-HTMXO-Error-Id") == failed.error_id

    # An operation that does not end within the limit is an error.
    reset(page_gate)
    late = try settled("/slow"; wall_seconds=2) catch e e end
    notify(page_gate)
    @test late isa ErrorException && contains(late.msg, "/slow was still running after")
end

@testitem "a poll address opened as a page runs its route once and shows the result" tags=[:unit, :server] begin
    using HTMXObjects, HTTP
    using Treebars
    import HTMXObjects: h
    const gate, runs = Base.Event(), Threads.Atomic{Int}(0)
    @htmx struct ReopenedPages
        __page__(body) = htmx(h.main(h.h1("Shell"), body); pico_version=nothing)
        @fresh @get slow(n::Int=1) = (Threads.atomic_add!(runs, 1); wait(gate); h.p("done-$n"))
    end
    route!(ReopenedPages())
    page, hx = Pair{String,String}[], ["HX-Request" => "true"]
    asked = String[]
    # The route ends at the fifth request, so some polls find it still running.
    function ask(target, headers)
        push!(asked, target)
        length(asked) == 5 && notify(gate)
        length(asked) > 100 && error("no answer after 100 requests")
        dispatch(:GET, target; headers)
    end
    next(body) = replace(match(r"hx-get=\"([^\"]*__htmxo_operation=[^\"]*)\"", body)[1], "&amp;" => "&")
    named(target) = count("__htmxo_operation=", target)

    # An operation that another page polls, and the address of its placeholder.
    running = next(String(dispatch(:GET, "/slow?n=2"; headers=hx).body))
    placeholder = next(String(dispatch(:GET, "/slow?n=2"; headers=["Accept" => "text/html"]).body))
    @test contains(running, "__htmxo_poll=1") && !contains(placeholder, "__htmxo_poll=1")
    unknown = replace(running, r"__htmxo_operation=\w+" => "__htmxo_operation=" * "0"^64)
    @test timedwait(() -> runs[] == 2, 60) === :ok

    # Two tokens name no operation: such a poll starts the route again, once.
    twice = running * "&__htmxo_operation=" * "1"^64
    for (address, headers) in ((running, page), (placeholder, page), (unknown, page), (unknown, hx), (twice, hx))
        reset(gate)
        empty!(asked)
        before = runs[]
        shown = try final_answer(ask, address; headers, wall_seconds=60, pause=0.05) catch e e end
        notify(gate)
        @test shown isa NamedTuple && shown.final_status == 286 && contains(shown.body, "done-2")
        @test shown isa NamedTuple && contains(shown.body, "Shell") == isempty(headers)
        @test runs[] == before + 1
        @test length(asked) >= 5 && all(target -> named(target) == 1, asked[2:end])
    end

    # The page that polls the first operation still gets its answer from that run.
    before = runs[]
    first_page = dispatch(:GET, running; headers=hx)
    @test first_page.status == 286 && contains(String(first_page.body), "done-2") && runs[] == before
end
