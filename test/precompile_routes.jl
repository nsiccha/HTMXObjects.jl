using TestItemRunner

# Julia can accept a signature that no real request uses. Compile the same app
# with and without precompile_routes! and trace the first visit to each route.
@testitem "a precompiled route has its body compiled before the first request" setup=[HTMXOTestImports] tags=[:integration, :precompile] begin
    dir = mktempdir()
    # `WarmupApp` compiles the code every app shares. It belongs to the package too: an app
    # defined after loading adds methods, and Julia then discards compiled code they affect.
    app = raw"""
        @htmx struct WarmupApp
            @get item(id::Int) = h.p("item $id")
            @post save(id::Int) = h.p("saved $id")
        end
        @htmx struct TracedApp
            # A body with no result must still let the next routes precompile.
            @get broken() = error("always")
            @get item(id::Int) = h.p("item $id")
            @get search(; q="", limit::Int=50) = h.p("$q $limit")
            "A documented route"
            @get documented(id::Int) = h.p("doc $id")
            @post submit(; title::String="t") = h.p(title)
            @post save(id::Int) = h.p("saved $id")
        end
    """
    for (name, rows) in ("PlainRoutes" => "nothing", "CompiledRoutes" => "precompile_routes!(TracedApp)")
        write(joinpath(dir, "$name.jl"), """
            module $name
            using HTMXObjects, PrecompileTools
            import HTMXObjects: h
            $app
            const ROWS = Ref{Any}(nothing)
            @compile_workload ROWS[] = $rows
            end
            """)
    end
    visits = raw"""
        function visit(verb, url)
            request = HTTP.Request(verb, url, Pair{String,String}[], UInt8[])
            first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, request))(request).status
        end
        route!(WarmupApp(); operation_policy=:blocking)
        @assert visit("GET", "/item/1") == 200
        @assert visit("POST", "/save/1") == 200
        route!(TracedApp(); operation_policy=:blocking)
        trace = only(ARGS)
        for (verb, url) in (("GET", "/item/3"), ("GET", "/search?q=a"), ("GET", "/documented/4"),
                            ("POST", "/submit"), ("POST", "/save/2"))
            start = filesize(trace)
            @assert visit(verb, url) == 200
            println("VISIT ", start, ' ', filesize(trace), ' ', verb, ' ', url)
        end
    """
    project = dirname(Base.active_project())
    function traced(package)
        script = joinpath(dir, "visit_$package.jl")
        trace = joinpath(dir, "$package.trace")
        write(script, """
            pushfirst!(LOAD_PATH, $(repr(dir)))
            using HTMXObjects, HTTP, $package
            const WarmupApp, TracedApp = $package.WarmupApp, $package.TracedApp
            rows = $package.ROWS[]
            println("ROWS ", rows === nothing ? "none" : join((r.precompiled for r in rows), ' '))
            $visits""")
        # Coverage turns package images off, and with them the code the requests compiled.
        # Keep trace bytes separate from diagnostics and our own request markers.
        cmd = `$(Base.julia_cmd()) --code-coverage=none --pkgimages=yes --startup-file=no
               --project=$project --trace-compile=$trace $script $trace`
        output = readlines(cmd)
        rows = only(filter(startswith("ROWS "), output))
        compiled = open(trace) do io
            map(filter(startswith("VISIT "), output)) do line
                _, start, stop, route = split(line; limit=4)
                seek(io, parse(Int, start))
                lines = readlines(IOBuffer(read(io, parse(Int, stop) - position(io))))
                route => filter(l -> startswith(l, "precompile(") && occursin("TracedApp", l), lines)
            end
        end
        (; rows, compiled)
    end

    plain, requested = asyncmap(traced, ("PlainRoutes", "CompiledRoutes"))
    @test plain.rows == "ROWS none"
    @test requested.rows == "ROWS " * join(fill(true, 6), ' ')
    @test first.(plain.compiled) == first.(requested.compiled)
    @test length(plain.compiled) == 5
    # Match the route's own compute_property method, excluding progress hooks.
    for ((route, without), (_, with)) in zip(plain.compiled, requested.compiled)
        name = split(route, r"[/?]")[2]
        runs_body(line) = occursin("compute_property", line) && occursin("Val{:$name}", line)
        # The control: without the requests, the first request compiles the body.
        @test any(runs_body, without)
        @test (route, filter(runs_body, with)) == (route, String[])
        @test length(with) < length(without)
        # A memoized route is read through `memoize!`; a mutation computes afresh.
        reads(line) = occursin("memoize!", line)
        @test any(reads, without) == startswith(route, "GET")
        @test (route, filter(reads, with)) == (route, String[])
    end
end
