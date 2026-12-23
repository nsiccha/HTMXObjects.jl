@testitem "a quick start loads changed functions and refuses every other change" tags=[:unit, :server] begin
    # The file a quick start loads before any package.
    const Quick = Module(:Quick)
    Base.include(Quick, joinpath(pkgdir(HTMXObjects), "src", "service_quick.jl"))
    const Q = getglobal(Quick, :_HTMXObjectsQuick)
    source = """
        module Page
        using HTMXObjects
        using PrecompileTools: @compile_workload
        import Base: show
        const LIMIT = 3
        struct Row
            name::String
        end
        macro twice(x)
            :(2 * \$(esc(x)))
        end
        \"\"\"A greeting.\"\"\"
        greet(name; loud=false) = loud ? uppercase(name) : name
        area(x, y=1) = x * y
        kinds(x::Int) = 1
        kinds(x::String) = 2
        added_up(xs) = sum(map(x -> x + 1, xs))
        @inline fast(x) = x
        Base.length(r::Row) = length(r.name)
        include("more.jl")
        @htmx struct Site
            title = greet("a")
            @get page() = h.p(greet("b"), area(2))
        end
        site_name() = :site
        manifest() = service_manifest(Site; name=site_name())
        @compile_workload precompile_service(Site, manifest())
        end
        """
    more = "module Inner\nhelp(x) = x\nend\n"
    files(text; more=more) = Dict("Page.jl" => text, "more.jl" => more)
    forms(all) = Q.forms(f -> get(all, f, nothing), "Page.jl")
    function change(pairs...; base=source, kwargs...)
        text = base
        for (from, to) in pairs
            @test occursin(from, text)
            text = replace(text, from => to; count=1)
        end
        try
            Q.compare(forms(files(base)), forms(files(text; kwargs...)))
        catch err
            err isa Q.Refusal || rethrow()
            (; changes=String[], refused=[err.msg])
        end
    end
    before = "site_name() = :site\n"
    allowed(changes, pairs...; kwargs...) = (r = change(pairs...; kwargs...);
        @test isempty(r.refused); @test r.changes == changes)
    refused(message, pairs...; kwargs...) = (r = change(pairs...; kwargs...);
        @test any(contains(message), r.refused) || r.refused)

    allowed([])
    allowed([], "const LIMIT" => "# a comment\n\nconst LIMIT")
    allowed(["changed greet (Page.jl:12)"], "uppercase(name)" => "lowercase(name)")
    allowed(["changed greet (Page.jl:12)"], "A greeting." => "Another greeting.")
    allowed(["changed area (Page.jl:14)"], "y=1" => "y=2")
    allowed(["changed added_up (Page.jl:17)"], "x -> x + 1" => "x -> x + 2")
    allowed(["changed fast (Page.jl:18)"], "fast(x) = x" => "fast(x) = x + 1")
    allowed(["changed Base.length (Page.jl:19)"], "length(r.name)" => "1")
    allowed(["changed help (more.jl:2)"]; more="module Inner\nhelp(x) = x + 1\nend\n")
    allowed(["added extra (Page.jl:25)", "added EXTRA (Page.jl:26)", "added Extra (Page.jl:27)"],
        before => "extra(x) = x\nconst EXTRA = 4\nstruct Extra\n    x::Int\nend\n" * before)
    # Another method for a function that exists; and one that only moved.
    allowed(["changed kinds (Page.jl:17)"], "kinds(x::String) = 2" => "kinds(x::String) = 2\nkinds(x::Symbol) = 3")
    allowed([], "area(x, y=1) = x * y\n" => "", before => "area(x, y=1) = x * y\n" * before)

    site = "routes or properties of Site (Page.jl:21)"
    refused("changed $site", "area(2)" => "area(3)")
    refused("changed $site", "title = greet(\"a\")" => "title = greet(\"c\")")
    refused("changed $site", "    title" => "    @get other() = h.p(1)\n    title")
    refused("changed $site", "    @get page() = h.p(greet(\"b\"), area(2))\n" => "")
    refused("changed constant LIMIT (Page.jl:5)", "LIMIT = 3" => "LIMIT = 4")
    refused("removed constant LIMIT (Page.jl:5)", "const LIMIT = 3\n" => "")
    refused("changed type Row (Page.jl:6)", "name::String" => "name::Symbol")
    refused("changed macro @twice (Page.jl:9)", "2 * " => "3 * ")
    refused("added macro @thrice (Page.jl:25)", before => "macro thrice(x)\n    x\nend\n" * before)
    refused("added import or export using HTMXObjects, Dates", "using HTMXObjects\n" => "using HTMXObjects, Dates\n")
    refused("added the expression println(1)", before => "println(1)\n" * before)
    refused("changed their order", "const LIMIT = 3\n" => "",
        "macro twice(x)" => "const LIMIT = 3\nmacro twice(x)")
    # Methods an edit no longer creates would stay in the image.
    refused("removed method kinds(String) (Page.jl:16)", "kinds(x::String) = 2\n" => "")
    refused("removed method area(Any, Any) (Page.jl:14)", "area(x, y=1)" => "area(x)")
    refused("removed method kinds(Int) (Page.jl:15)", "kinds(x::Int)" => "kinds(x::Integer)")
    refused("removed method greet(Any) with keywords", "greet(name; loud=false) = loud ? uppercase(name) : name" =>
        "greet(name) = name")
    refused("repeated function kinds", before => "kinds(z::Int) = 7\n" * before)
    refused("added method Base.isempty (Page.jl:25) to another module's function",
        before => "Base.isempty(r::Row) = false\n" * before)
    refused("added method show (Page.jl:25) to another module's function",
        before => "show(io::IO, r::Row) = print(io, 1)\n" * before)
    refused("does not parse", "const LIMIT = 3" => "const LIMIT = (3")
    refused("the source of gone.jl is missing", "include(\"more.jl\")" => "include(\"gone.jl\")")
    refused("includes files from the expression", "include(\"more.jl\")" => "Base.include(Page, \"more.jl\")")
    refused("includes a file by a computed name", "include(\"more.jl\")" => "include(string(LIMIT))")

    # What runs after the image has recorded what ran: found by name.
    refused("changed function manifest (Page.jl:26)", "name=site_name())" => "name=:site)")
    refused("changed function site_name (Page.jl:25)", before => "site_name() = :other\n")
    starts = replace(source, before => "const CACHE = Ref{Any}(() -> greet(\"c\"))\nstart() = CACHE[]()\n" *
        "__init__() = start()\n" * before)
    refused("changed function greet (Page.jl:12), which __init__ (Page.jl:27)", "uppercase(name)" => "lowercase(name)"; base=starts)
    refused("changed __init__ (Page.jl:27)", "__init__() = start()" => "__init__() = nothing"; base=starts)
    refused("changed method Base.length (Page.jl:19)", "length(r.name)" => "1"; base=starts)
    allowed(["changed area (Page.jl:14)"], "y=1" => "y=2"; base=starts)
    pairs = replace(source, before => "const FIRST, SECOND = Ref{Any}(1), Ref{Any}(() -> greet(\"c\"))\n" *
        "__init__() = SECOND[]()\n" * before)
    refused("changed function greet", "uppercase(name)" => "lowercase(name)"; base=pairs)
    evals = replace(source, before => "__init__() = @eval greet(1)\n" * before)
    refused("can run any function", "y=1" => "y=2"; base=evals)
    warms = replace(source, "precompile_service(Site, manifest())" => "begin\n    precompile_service(Site, manifest())\n    fast(1)\nend")
    refused("changed function fast (Page.jl:18)", "fast(x) = x" => "fast(x) = x + 1"; base=warms)
    # Reading the routes runs none of them, unless the package's own function does.
    for call in ("[r.name for r in reflect(Site)]", "select_routes(Site; verb=:GET)", "HTMXObjects.reflect(Site)")
        reads = replace(source, before => "chosen() = $call\n__init__() = chosen()\n" * before)
        allowed(["changed area (Page.jl:14)"], "y=1" => "y=2"; base=reads)
        refused("changed function chosen (Page.jl:25)", "chosen() = " => "chosen() = 1, "; base=reads)
    end
    owned = replace(source, before => "reflect(T) = T()\n__init__() = reflect(Site)\n" * before)
    refused("changed function area (Page.jl:14), which __init__ (Page.jl:26)", "y=1" => "y=2"; base=owned)

    # What the image recorded, by file and line.
    function ran(record, pairs...)
        r = change(pairs...)
        @test isempty(r.refused)
        Q.check_ran(forms(files(source)), r, record)
    end
    greeting = "uppercase(name)" => "lowercase(name)"
    @test isempty(ran([("Page.jl", 14)], greeting))
    @test ran([("Page.jl", 13)], greeting) == ["changed function greet (Page.jl:12), which ran while the package was built"]
    # Another method of the same function ran: only a new method could have been called instead.
    @test isempty(ran([("Page.jl", 15)], "kinds(x::String) = 2" => "kinds(x::String) = 3"))
    @test length(ran([("Page.jl", 15)], "kinds(x::String) = 2" => "kinds(x::String) = 2\nkinds(x::Symbol) = 3")) == 1
end

@testitem "a quick start serves what a full build of the same source serves" setup=[HTMXOTestImports] tags=[:integration, :server] begin
    import Random
    root = mktempdir()
    env = mkpath(joinpath(root, "env"))
    project = dirname(Base.active_project())
    for file in ("Project.toml", "Manifest.toml", "LocalPreferences.toml")
        isfile(joinpath(project, file)) && cp(joinpath(project, file), joinpath(env, file))
    end
    # `label` ran while the package was built; `HELD` only holds a function.
    code(edit...) = replace("""
        module QuickPage
        using HTMXObjects
        using QuickText: ending
        include_dependency("note.txt")
        using PrecompileTools: @compile_workload
        struct Held
            f::Function
        end
        label(k) = string("label ", k)
        const LABELS = Dict(k => label(k) for k in 1:2)
        heading(name) = "Hello " * name
        const HELD = Held(name -> heading(name))
        totals(xs; by=2) = sum(map(x -> x * by, filter(x -> x > 1, xs)))
        steps(xs) = join(map(x -> x + 1, xs), "-")
        # Compiled for its argument's type when it is first called.
        seldom(x) = string("seldom ", x)
        @htmx struct Site
            @fresh @get greeting() = h.p(heading("page"), " ", HELD.f("held"), " ", string(totals([1, 2, 3])), " ",
                steps([1, 2]), " ", LABELS[1], ending())
            @fresh @get rare() = h.p(Base.invokelatest(seldom, 7))
        end
        manifest() = service_manifest(Site; name=:site)
        @compile_workload precompile_service(Site, manifest())
        end
        """, edit...)
    function release(name, text)
        package = joinpath(root, name)
        mkpath(joinpath(package, "src"))
        write(joinpath(package, "Project.toml"), """
            name = "QuickPage"
            uuid = "0b7d6c1e-54a2-4a8e-9d53-3c1f7e2a9b64"
            version = "0.1.0"

            [deps]
            HTMXObjects = "b12ef442-5798-4353-80f3-9562b03a0cb6"
            PrecompileTools = "aea7be01-6a6a-4083-8856-8a6e6704d82a"
            QuickText = "5d1f0c38-2b7e-4c60-8f1a-9e64b0d7a215"
            """)
        write(joinpath(package, "src", "QuickPage.jl"), text)
        write(joinpath(package, "src", "note.txt"), "read when the package is built")
        package
    end
    dependency = joinpath(root, "QuickText")
    write(joinpath(mkpath(dependency), "Project.toml"),
        "name = \"QuickText\"\nuuid = \"5d1f0c38-2b7e-4c60-8f1a-9e64b0d7a215\"\nversion = \"0.1.0\"\n")
    text_source = joinpath(mkpath(joinpath(dependency, "src")), "QuickText.jl")
    write(text_source, "module QuickText\nending() = \".\"\nend\n")
    first_release = release("first", code())
    token = Random.randstring(32)
    entry = joinpath(root, "site.jl")
    write(entry, """
        using QuickPage, HTMXObjects
        write_service_manifest(ARGS[2], QuickPage.manifest())
        run_service(ServiceRuntime(service_plan([QuickPage.manifest()]), :site, QuickPage.Site();
            token=ENV["HTMXO_SERVICE_TOKEN"], contract="quick/1"))
        """)
    separator = Sys.iswindows() ? ';' : ':'
    child_env = ["JULIA_LOAD_PATH" => HTMXObjects._test_load_path(Sys.iswindows()),
                 "JULIA_PKG_PRECOMPILE_AUTO" => "0", "JULIA_PKG_OFFLINE" => "true",
                 # The package's images go to a private depot.
                 "JULIA_DEPOT_PATH" => join([joinpath(root, "depot"); DEPOT_PATH], separator),
                 "HTMXO_SERVICE_TOKEN" => token]
    function develop(paths...)
        log = tempname()
        cmd = addenv(`$(Base.julia_cmd()) --startup-file=no --project=$env -e
            "using Pkg; Pkg.develop([PackageSpec(path=p) for p in ARGS])" $(collect(paths))`, child_env...)
        open(io -> success(pipeline(cmd; stdout=io, stderr=io)), log, "w") || error(read(log, String))
    end
    # The copied manifest may name this checkout by a relative path.
    develop(pkgdir(HTMXObjects), dependency, first_release)
    logs = joinpath(root, "logs")
    manifest = joinpath(root, "site.json")
    launch = ServiceLaunch(env, entry, :site; args=[manifest], env=child_env, dir=logs)
    timeout = pkgversion(HTTP) >= v"2" ? (; request_timeout=300) : (; readtimeout=300)
    page(origin, path="/greeting") = replace(String(HTTP.get(origin * path; retry=false, timeout...).body), r"\s+" => " ")
    shown(err) = (err isa ServiceLaunchError && err.log !== nothing && println(stderr, read(err.log, String)); rethrow())
    quick_start(; kwargs...) = try
        ServiceQuickStart(launch, :QuickPage; kwargs...)
    catch err
        shown(err)
    end
    current = Ref(try
        launch_service(launch; timeout=1800)
    catch err
        shown(err)
    end)
    try
        front = ServiceFront(service_plan([read_service_manifest(manifest)]); default=:site,
            targets=Dict(:site => current[].origin), token, contract="quick/1")
        function replaced(launch)
            receipt = replace_service!(front, :site; launch, timeout=300, launch_timeout=1800)
            if receipt.outcome !== :replaced
                foreach(log -> println(stderr, log, "\n", read(log, String)), filter(endswith(".log"), readdir(logs; join=true)))
                error("$(receipt.failed_phase): $(receipt.error)")
            end
            current[] = receipt.new
            receipt
        end
        @test occursin("Hello page Hello held 10 2-3 label 1", page(current[].origin))
        # Only this process is asked for this page.
        @test occursin("seldom 7", page(current[].origin, "/rare"))
        seldom = "precompile(Tuple{typeof(QuickPage.seldom), Int64})"
        @test seldom in readlines(current[].trace)

        # A changed function that ran while the package was built is refused, and
        # the process that serves is left alone.
        write(joinpath(first_release, "src", "QuickPage.jl"), code("\"label \"" => "\"name \""))
        quick = quick_start()
        @test quick.refused == ["changed function label (QuickPage.jl:9), which ran while the package was built"]
        @test_throws ArgumentError replace_service!(front, :site; launch=quick)
        @test occursin("label 1", page(current[].origin))

        # So are a new name that already means something, and a change to what
        # else the image was built from.
        page_source = joinpath(first_release, "src", "QuickPage.jl")
        function refused(file, text)
            # Moved back afterwards: Julia 1.10 compares a file's time.
            mv(file, file * ".before")
            write(file, text)
            try
                only(quick_start().refused)
            finally
                mv(file * ".before", file; force=true)
            end
        end
        @test refused(page_source, code("heading(name) =" => "titlecase(x) = x\nheading(name) =")) ==
            "added titlecase (QuickPage.jl:11), a name that already means something in QuickPage"
        note = joinpath(first_release, "src", "note.txt")
        @test occursin("note.txt when it is built, and that file changed", refused(note, "read again"))
        @test occursin(r"a package it depends on changed.*QuickText"s, refused(text_source, "module QuickText\nending() = \"!\"\nend\n"))
        # `@compile_workload` read this preference of the package.
        preferences = joinpath(env, "LocalPreferences.toml")
        had = isfile(preferences) ? read(preferences, String) : nothing
        write(preferences, something(had, ""), "\n[QuickPage]\nprecompile_workload = true\n")
        try
            @test occursin("built with other preferences", only(quick_start().refused))
        finally
            had === nothing ? rm(preferences) : write(preferences, had)
        end
        @test occursin("label 1", page(current[].origin))

        # An error while the changes are loaded fails the start.
        write(joinpath(first_release, "src", "QuickPage.jl"), code("heading(name) =" => "const WRONG = error(\"no such page\")\nheading(name) ="))
        err = try
            ServiceQuickStart(launch, :QuickPage)
        catch err
            err
        end
        @test err isa ServiceLaunchError && err.phase === :start && occursin("no such page", sprint(showerror, err))

        # The next release is another directory. Its functions are called from
        # code the image already compiled, by a stored closure too, and closures
        # change beside others that stay.
        write(joinpath(first_release, "src", "QuickPage.jl"), code())
        edits = ("\"Hello \"" => "GREETING", "heading(name) =" => "const GREETING = \"Welcome \"\nheading(name) =",
            "x -> x * by" => "x -> x * by + 1")
        develop(release("second", code(edits..., "struct Held" => "const HERE = @__DIR__\nstruct Held")))
        @test startswith(only(quick_start(; built=first_release).refused), "HERE (QuickPage.jl:6) names its own directory")
        release("second", code(edits...))
        quick = quick_start(; built=first_release)
        @test isempty(quick.refused)
        @test quick.changes == ["added GREETING (QuickPage.jl:11)", "changed heading (QuickPage.jl:12)",
            "changed totals (QuickPage.jl:14)"]
        receipt = replaced(quick)
        @test receipt.quick == (; package="QuickPage", quick.changes)
        @test receipt.phases.build === nothing && receipt.standby.prepare > 0
        # Without a build the new process keeps the list for the next one.
        @test receipt.methods.list === :kept
        quick_total = receipt.phases.total
        trace = receipt.new.trace
        answered = page(current[].origin)
        @test occursin("Welcome page Welcome held 12 2-3 label 1", answered)

        # The full build of the same source replaces it, and answers the same.
        receipt = replaced(launch)
        @test receipt.quick === nothing && receipt.phases.build > 0
        @test receipt.methods.compiled > 0 && receipt.methods.rejected == 0
        @test !(seldom in readlines(trace)) && receipt.methods.list === :updated
        @test page(current[].origin) == answered
        # The comparison's own methods are not recorded as the service's.
        list = read(joinpath(root, "second", "service_methods", "site.jl"), String)
        early = first(Iterators.filter(line -> startswith(line, "precompile(") && !occursin("Main", line), readlines(trace)))
        @test occursin("precompile(", list) && occursin(seldom, list)
        @test !occursin(HTMXObjects._methods_text(HTMXObjects._methods_statement(early)), list)
        println("Quick start: ready after ", round(quick.standby.prepare; digits=1), " s, serving ",
            round(quick_total; digits=1), " s later. The full build took ",
            round(receipt.phases.build; digits=1), " s. ", receipt.methods)
    finally
        stop_service!(current[]; token, contract="quick/1")
    end
end
