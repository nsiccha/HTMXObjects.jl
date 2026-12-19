using TestItemRunner

# `precompile_routes!` names types, and Julia accepts a request for types no request ever
# uses. So compare with what really happens: precompile one app into two packages, with and
# without the requests, and list what the first request of each route still compiles.
@testitem "a precompiled route has its body compiled before the first request" setup=[HTMXOTestImports] tags=[:integration, :precompile] begin
    dir, depot = mktempdir(), mktempdir()
    # `WarmupApp` compiles the code every app shares. It belongs to the package too: an app
    # defined after loading adds methods, and Julia then discards compiled code they affect.
    app = raw"""
        @htmx struct WarmupApp
            @get item(id::Int) = h.p("item $id")
            @post save(id::Int) = h.p("saved $id")
        end
        @htmx struct TracedApp
            @get item(id::Int) = h.p("item $id")
            @get search(; q="", limit::Int=50) = h.p("$q $limit")
            "A documented route"
            @get documented(id::Int) = h.p("doc $id")
            @post submit(; title::String="t") = h.p(title)
            @post save(id::Int) = h.p("saved $id")
            # Its body has no result type. It must not stop the other routes.
            @get broken() = error("always")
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
        marker(text) = (write(stderr, text); flush(stderr))
        function visit(verb, url)
            request = HTTP.Request(verb, url, Pair{String,String}[], UInt8[])
            first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, request))(request).status
        end
        route!(WarmupApp(); operation_policy=:blocking)
        visit("GET", "/item/1"), visit("POST", "/save/1")
        route!(TracedApp(); operation_policy=:blocking)
        marker("\n")
        for (verb, url) in (("GET", "/item/3"), ("GET", "/search?q=a"), ("GET", "/documented/4"),
                            ("POST", "/submit"), ("POST", "/save/2"))
            marker("\nCALL $verb $url\n")
            status = Base.invokelatest(visit, verb, url)
            marker("\nDONE $status\n")
        end
    """
    project = dirname(Base.active_project())
    path = join([depot; DEPOT_PATH], Sys.iswindows() ? ';' : ':')
    function traced(package)
        script = joinpath(dir, "visit_$package.jl")
        write(script, """
            pushfirst!(LOAD_PATH, $(repr(dir)))
            using HTMXObjects, HTTP, $package
            const WarmupApp, TracedApp = $package.WarmupApp, $package.TracedApp
            rows = $package.ROWS[]
            println(rows === nothing ? "none" : join((r.precompiled for r in rows), ' '))
            $visits""")
        # Coverage turns package images off, and with them the code the requests compiled.
        cmd = addenv(`$(Base.julia_cmd()) --code-coverage=none --pkgimages=yes --startup-file=no
                      --project=$project --trace-compile=stderr $script`, "JULIA_DEPOT_PATH" => path)
        out, err = IOBuffer(), IOBuffer()
        ok = success(pipeline(ignorestatus(cmd); stdout=out, stderr=err))
        log = String(take!(err))
        ok || println(log)
        compiled = Pair{String,Vector{String}}[]
        open_call = false
        for line in eachline(IOBuffer(log))
            if startswith(line, "CALL ")
                push!(compiled, line[6:end] => String[])
                open_call = true
            elseif startswith(line, "DONE ")
                @test line == "DONE 200"
                open_call = false
            elseif open_call && startswith(line, "precompile(") && occursin("TracedApp", line)
                push!(last(last(compiled)), line)
            end
        end
        (; ok, rows=strip(String(take!(out))), compiled)
    end

    plain, requested = asyncmap(traced, ("PlainRoutes", "CompiledRoutes"))
    @test plain.ok && requested.ok
    @test plain.rows == "none"
    @test requested.rows == join(fill(true, 6), ' ')
    @test first.(plain.compiled) == first.(requested.compiled)
    @test length(plain.compiled) == 5
    # A route's body is a method the app's module adds to `DynamicObjects.compute_property`.
    runs_body(line) = occursin("compute_property", line)
    for ((route, without), (_, with)) in zip(plain.compiled, requested.compiled)
        # The control: without the requests, the first request compiles the body.
        @test any(runs_body, without)
        @test (route, filter(runs_body, with)) == (route, String[])
        @test length(with) < length(without)
    end
end
