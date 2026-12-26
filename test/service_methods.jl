using TestItemRunner

@testitem "a stored list of methods is data, and closures keep their identity across an edit" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: _methods_statement, _methods_text, _methods_resolve, _methods_align, _methods_sites,
        _methods_names, _methods_build, _methods_answer, _methods_read, _methods_write, _methods_translate
    roots = Dict{Symbol,Module}(nameof(m) => m for m in Base.loaded_modules_array())
    type(text) = _methods_resolve(_methods_statement("precompile($text)"), roots)
    # What a trace holds: qualified names, literals, `where` clauses in each form.
    @test type("Tuple{typeof(Base.:(+)), Int64}") == Tuple{typeof(+),Int64}
    @test type("Tuple{Base.Dict{K, V} where V where K}") == Tuple{Dict}
    @test type("Tuple{Base.Ref{T} where Union{}<:T<:Base.Real, Array{T, 1} where T<:Integer}") ==
        Tuple{Ref{T} where T<:Real,Vector{T} where T<:Integer}
    @test type("Tuple{NamedTuple{(:a, :b), Tuple{Int64, String}}, Base.Val{(1, 'c', -2, true)}}") ==
        Tuple{NamedTuple{(:a, :b),Tuple{Int,String}},Val{(1, 'c', -2, true)}}
    # Julia's trace writes a character by its bytes and some values as calls.
    @test type("Tuple{Base.Val{Char(0x79000000)}, Base.Val{Char(0xc39f0000)}}") == Tuple{Val{'y'},Val{'ß'}}
    @test type("Tuple{Base.Val{Int8(-3)}, Base.Val{Int32(3)}, Base.Val{Float16(1.0000)}, Base.Val{1.5000000000000000}}") ==
        Tuple{Val{Int8(-3)},Val{Int32(3)},Val{Float16(1)},Val{1.5}}
    @test type("Tuple{Base.Val{Base.Missing()}, Base.Val{(a=1, b=:c)}, Base.Val{Base.sin}}") ==
        Tuple{Val{missing},Val{(a=1, b=:c)},Val{sin}}
    for text in ("Tuple{Base.Val{Char(0x79000000)}}", "Tuple{Base.Val{Int8(-3)}}", "Tuple{Base.Val{(a=1,)}}", "Tuple{Base.Val{Base.Missing()}}")
        ex = _methods_statement("precompile($text)")
        @test _methods_statement(_methods_text(ex)) == ex
    end
    # A symbol that is no identifier is written in one form and printed in another.
    for text in ("Tuple{Base.Multimedia.MIME{:var\"text/html\"}}", "Tuple{Base.Multimedia.MIME{Symbol(\"text/html\")}}")
        @test type(text) == Tuple{MIME"text/html"}
        ex = _methods_statement("precompile($text)")
        @test _methods_statement(_methods_text(ex)) == ex
    end
    # Everything else is refused before a name is looked up.
    for line in ("run(`x`)", "precompile(run(`x`))", "precompile(Tuple{typeof(f()), Int64})",
            "precompile(Tuple{typeof(sin), Int64}); exit()", "precompile(begin exit() end)",
            "precompile(Tuple{Base.@show(1)})", "precompile(Tuple{Symbol(1)})", "precompile(Tuple{exit()})",
            "precompile(Tuple{Char(1)})", "precompile(Tuple{Int8(f())})", "precompile(Tuple{Base.Val{Base.exit(3)}})",
            "precompile(Tuple{Base.Val{(a=1, 2)}})", "precompile(Tuple{Base.Val{(a=exit(),)}})",
            "precompile(Tuple{typeof(Base.sin), Int", "\xff")
        @test _methods_statement(line) === nothing
    end

    align(old, new) = sort(_methods_align(collect(old), collect(new)))
    @test align("abcb", "axbcb") == [1 => 1, 2 => 3, 3 => 4, 4 => 5]
    @test align("abcd", "bcdx") == [2 => 1, 3 => 2, 4 => 3]
    @test align("abc", "axc") == [1 => 1, 2 => 2, 3 => 3]   # edited in place
    @test align("abc", "axyc") == [1 => 1, 3 => 4]          # which one is `b`?
    @test align("", "a") == align("a", "") == []
    @test align("abac", "xabacy") == [1 => 2, 2 => 3, 3 => 4, 4 => 5]
    @test align("ba", "abac") == [1 => 2, 2 => 3]
    @test align("abac", "ba") == [2 => 1, 3 => 2]
    @test align("abc", "bcda") == [2 => 1, 3 => 2]
    @test align("abcd", "xbycdz") == [1 => 1, 2 => 2, 3 => 4, 4 => 5]
    # Inserting at both ends leaves no common prefix or suffix. The old
    # quadratic table dropped the whole file above 25 million cells.
    for shapes in (string.(1:5001), fill("same", 5001))
        wider = ["before"; shapes; "after"]
        @test _methods_align(shapes, wider) == [i => i + 1 for i in eachindex(shapes)]
        @test _methods_align(wider, shapes) == [i + 1 => i for i in eachindex(shapes)]
    end

    before = """
        first_(xs) = map(x -> x + 1, xs)
        kept(xs) = filter(x -> x > 2, xs)
        gone(xs) = map(x -> x * 100, xs)
        keyword(x; by=1) = x * by
        listed(xs) = [string(x) for x in xs if x > 3]
        """
    after = """
        added(xs) = map(x -> x - 7, xs)
        first_(xs) = map(x -> x + 1, xs)
        kept(xs) = filter(x -> x > 2, xs)
        added_too(xs; by=2) = [x / by for x in xs]
        keyword(x; by=1) = x * by
        listed(xs) = [string(x) for x in xs if x > 3]
        """
    # A build asks at top level, after the definitions; here they are newer than
    # the running code.
    sites(source) = (m = Module(:Listed); Base.include_string(m, source, "src/listed.jl");
        Base.invokelatest(_methods_sites, [m]))
    old, new = sites(before), sites(after)
    names = _methods_names(old, new)
    code(sites, name) = only(s.shape for s in sites if s.name == name)
    for s in old
        # The function's text decides which closure it is; `gone` has none left.
        if s.line == 3
            @test names[(s.mod, s.name)] === nothing
        else
            @test code(new, names[(s.mod, s.name)]) == s.shape
        end
    end
    @test any((((_, name), now),) -> now !== nothing && now != name, names)
    @test _methods_names(old, old) == Dict((s.mod, s.name) => s.name for s in old)

    # A build of this package from a list: what compiled, what this version
    # lacks, and what is no statement.
    known = "precompile(Tuple{typeof(HTMXObjects._methods_path), Symbol})"
    built = _methods_build(HTMXObjects, """
        $known
        precompile(Tuple{typeof(HTMXObjects._no_such_function), Symbol})
        $known
        exit(3)
        precompile(Tuple{typeof(HTMXObj""")
    @test built.counts == (; compiled=1, renamed=0, skipped=1, rejected=2)
    @test built.compiled == [known]
    closure = first(s for s in built.sites if s.mod == "HTMXObjects" && !isempty(s.shape))
    numbered = "precompile(Tuple{typeof(HTMXObjects.identity), HTMXObjects.var\"$(closure.name)\"})"
    trace = tempname()
    answer(lines...) = (write(trace, join(lines, '\n')); _methods_answer(built, trace))
    # Nothing a build could take: known methods, the entry script's own, names
    # made at run time, a line still being written.
    same = answer(known, "precompile(Tuple{typeof(Main.go)})",
        "precompile(Tuple{typeof(HTMXObjects.var\"#made#99999999\")})", "precompile(Tuple{type")
    @test !same.changed && same.source == built.source && same.statements == 1
    # A method the build already failed to compile is kept, but is no reason to rebuild.
    @test !answer(only(built.skipped)).changed
    grown = answer(numbered, "precompile(Tuple{typeof(Base.sin), Float64}) # recompile")
    @test grown.changed && grown.statements == 3
    stored = _methods_read(grown.list)
    @test stored.statements == [known, numbered, "precompile(Tuple{typeof(Base.sin), Float64})"]
    @test closure in stored.sites && allunique(stored.sites)
    @test all(s -> (s.mod, s.file) == (closure.mod, closure.file), stored.sites)
    # A list cut off anywhere keeps the positions of the closures it still names.
    @test _methods_read(grown.list[1:end-20]).sites == stored.sites
    @test !_methods_answer(built, joinpath(tempdir(), "no-such-trace")).changed
    # What a process compiled before it became the service is not in its list.
    first_line = "precompile(Tuple{typeof(Base.sin), Float64})\n"
    write(trace, first_line, "precompile(Tuple{typeof(Base.cos), Float64})\n")
    later = _methods_answer(built, trace; start=ncodeunits(first_line)).list
    @test contains(later, "Base.cos") && !contains(later, "Base.sin")

    # The list of a process that ran another build, taken over in this one's names.
    using_(s) = "precompile(Tuple{typeof(Base.identity), $(s.mod).var\"$(s.name)\"})"
    moved = first(s for s in old if !(names[(s.mod, s.name)] in (nothing, s.name)))
    lost = first(s for s in old if s.line == 3)
    cosine = "precompile(Tuple{typeof(Base.cos), Float64})"
    taken = _methods_translate(_methods_write([using_(moved), using_(lost), cosine, cosine, "exit(3)"], old), new)
    @test [s.text for s in taken.statements] == [using_((; moved.mod, name=names[(moved.mod, moved.name)])), cosine]
    @test [s.renamed for s in taken.statements] == [true, false]
    @test taken.gone == 1 && taken.rejected == 1
    # The process answers it with its own, and asks for a build when that says more.
    write(trace, "precompile(Tuple{typeof(Base.sin), Float64})\n", cosine)
    both = _methods_answer(built, trace; inherited=[known, cosine])
    @test both.changed && _methods_read(both.list).statements == [known, cosine, "precompile(Tuple{typeof(Base.sin), Float64})"]
    @test _methods_answer(built, ""; inherited=[cosine]).changed
    @test !_methods_answer(built, ""; inherited=[known; built.skipped]).changed
end

@testitem "CompileTraces replays a trace in another process's names" setup=[HTMXOTestImports] tags=[:unit] begin
    using HTMXObjects.CompileTraces
    closures = trace_closures()
    @test count("\tHTMXObjects\t", closures) > 100
    known = "precompile(Tuple{typeof(HTMXObjects._methods_path), Symbol})"
    list = translate_trace([known, "", "# note", "precompile(Tuple{typeof(Base.exit)", "precompile(Tuple{typeof(HTMXObjects._gone), Int64})", known], closures)
    @test [s.text for s in list.statements] == [known, "precompile(Tuple{typeof(HTMXObjects._gone), Int64})"]
    @test [s.index for s in list.statements] == [1, 3] && list.gone == 0 && list.rejected == 1
    @test compile_statement.(list.statements) == [:compiled, :unresolved]
    # A call of a method that does not exist resolves, and Julia does not compile it.
    none = only(translate_trace("precompile(Tuple{typeof(HTMXObjects._methods_path), Int64, Int64})").statements)
    @test compile_statement(none) === :refused
    # A call `Base.exit()` names no value: it is not run.
    @test compile_statement(only(translate_trace("precompile(Tuple{typeof(Base.sin), Base.Val{Base.exit()}})").statements)) === :unresolved
    # The closures of a build whose numbers were others, as after an edit.
    later(name) = replace(name, r"\d+" => d -> string(parse(Int, d) + 900_000))
    names = [split(l, '\t')[3] for l in eachsplit(closures, '\n') if startswith(l, "# closure\tHTMXObjects\t#")]
    old = replace(closures, r"(?<=\tHTMXObjects\t)#[^\t]*" => later)
    using_(name) = "precompile(Tuple{typeof(Base.identity), HTMXObjects.var\"$name\"})"
    asked = names[1:100:end]
    moved = translate_trace(using_.(later.(asked)), old)
    @test length(asked) > 10 && [s.text for s in moved.statements] == using_.(asked)
    @test all(s -> s.renamed, moved.statements) && moved.gone == 0
end

@testitem "a replacement is built with the methods the old process compiled, also after an edit" setup=[HTMXOTestImports] tags=[:integration, :server] begin
    import JSON, Random, SHA
    root = mktempdir()
    env = mkpath(joinpath(root, "env"))
    project = dirname(Base.active_project())
    for file in ("Project.toml", "Manifest.toml", "LocalPreferences.toml")
        isfile(joinpath(project, file)) && cp(joinpath(project, file), joinpath(env, file))
    end
    package = joinpath(root, "ListedPage")
    source = joinpath(mkpath(joinpath(package, "src")), "ListedPage.jl")
    write(joinpath(package, "Project.toml"), """
        name = "ListedPage"
        uuid = "3f0c7a52-5d5e-4a57-9a0f-7c1f0f6e2b19"
        version = "0.1.0"

        [deps]
        HTMXObjects = "b12ef442-5798-4353-80f3-9562b03a0cb6"
        PrecompileTools = "aea7be01-6a6a-4083-8856-8a6e6704d82a"
        """)
    code(edit) = """
        module ListedPage
        using HTMXObjects
        using PrecompileTools: @compile_workload
        struct Row
            name::String
            score::Float64
        end
        $edit
        ranked(rows) = map(r -> (r.name, r.score * 2), sort(rows; by=r -> r.score))
        labels(rows; digits=1) = [string(n, " ", round(s; digits)) for (n, s) in ranked(rows) if s > 0]
        @htmx struct Site
            @fresh @get ranking() = h.ul((h.li(h.b(l)) for l in labels([Row("b", 2.0), Row("a", 1.0)]))...)
        end
        manifest() = service_manifest(Site; name=:site)
        @compile_workload precompile_service(Site, manifest(); routes=false)
        end
        """
    write(source, code(""))
    token = Random.randstring(32)
    manifest = joinpath(root, "site.json")
    entry = joinpath(root, "site.jl")
    write(entry, """
        using ListedPage, HTMXObjects
        write_service_manifest(ARGS[2], ListedPage.manifest())
        run_service(ServiceRuntime(service_plan([ListedPage.manifest()]), :site, ListedPage.Site();
            token=ENV["HTMXO_SERVICE_TOKEN"], contract="listed/1"))
        """)
    separator = Sys.iswindows() ? ';' : ':'
    child_env = ["JULIA_LOAD_PATH" => HTMXObjects._test_load_path(Sys.iswindows()),
                 "JULIA_PKG_PRECOMPILE_AUTO" => "0", "JULIA_PKG_OFFLINE" => "true",
                 # The package's images go to a private depot.
                 "JULIA_DEPOT_PATH" => join([joinpath(root, "depot"); DEPOT_PATH], separator),
                 "HTMXO_SERVICE_TOKEN" => token]
    # Without code coverage: on Julia 1.10 it turns the compiled code of images
    # off, and every process then compiles what its image already holds.
    plain = Cmd(filter(arg -> !startswith(arg, r"--(code-coverage|pkgimages)"), Base.julia_cmd().exec))
    julia(args...) = addenv(`$plain --startup-file=no --project=$env $args`, child_env...)
    function run_logged(cmd)
        log = tempname()
        open(io -> success(pipeline(cmd; stdout=io, stderr=io)), log, "w") || error(read(log, String))
        read(log, String)
    end
    # The copied manifest may name this checkout by a relative path.
    run_logged(julia("-e", "using Pkg; Pkg.develop([PackageSpec(path=p) for p in ARGS])",
        pkgdir(HTMXObjects), package))
    launch = ServiceLaunch(env, entry, :site; args=[manifest], env=child_env, julia=plain, dir=joinpath(root, "logs"))
    timeout = pkgversion(HTTP) >= v"2" ? (; request_timeout=300) : (; readtimeout=300)
    # The methods the process compiles for its first request to the page.
    function first_page(service)
        before = length(readlines(service.trace))
        response = HTTP.get(service.origin * "/ranking"; retry=false, timeout...)
        @test occursin("<b>a 2.0</b>", replace(String(response.body), r"\s*\n\s*" => ""))
        readlines(service.trace)[before+1:end]
    end
    list = joinpath(package, "service_methods", "site.jl")
    # An error shows a log's last lines; Julia prints a failed build's cause first.
    current = Ref(try
        launch_service(launch; timeout=1800)
    catch err
        err isa ServiceLaunchError && err.log !== nothing && println(stderr, read(err.log, String))
        rethrow()
    end)
    try
        @test current[].methods == (; compiled=0, renamed=0, skipped=0, rejected=0)
        @test !isfile(list)
        cold = first_page(current[])
        builds = [current[].timings.build]
        front = ServiceFront(service_plan([read_service_manifest(manifest)]); default=:site,
            targets=Dict(:site => current[].origin), token, contract="listed/1")
        function replaced()
            receipt = replace_service!(front, :site; launch, timeout=300, launch_timeout=1800)
            if receipt.outcome !== :replaced
                for log in filter(endswith(".log"), readdir(joinpath(root, "logs"); join=true))
                    println(stderr, log, "\n", read(log, String))
                end
                error("$(receipt.failed_phase): $(receipt.error)")
            end
            current[] = receipt.new
            push!(builds, receipt.phases.build)
            receipt
        end
        # The same source: its image holds no list yet, and is built again.
        receipt = replaced()
        @test receipt.methods.list === :updated && receipt.methods.renamed == 0
        @test receipt.methods.compiled > 0 && receipt.methods.rejected == 0
        same = first_page(current[])
        # Closures added before the others renumber every one of them.
        write(source, code("""
            added(xs) = map(x -> x + 1, filter(x -> x > 1, xs))
            added_too(xs; by=3) = [x * by for x in xs]"""))
        receipt = replaced()
        @test receipt.methods.renamed > 0 && receipt.methods.rejected == 0
        edited = first_page(current[])
        println("First page: ", length(cold), " methods compiled at first, then ", length(same), " and ",
            length(edited), " after an edit. Builds: ", join(round.(builds; digits=1), ", "), " s. ",
            receipt.methods, "\n", join(edited, "\n"))
        for compiled in (same, edited)
            # A twentieth of a short list would be no method at all.
            @test length(compiled) <= max(5, length(cold) ÷ 20)
            @test !any(contains("ListedPage"), compiled)
        end

        # A list that says nothing new leaves the package as it is built.
        build(args...) = (report = tempname(); (; report, log=run_logged(addenv(
            julia(joinpath(pkgdir(HTMXObjects), "src", "service_build.jl"), report, args...),
            "HTMXO_SERVICE_BUILD_REPORT" => report))))
        stored = read(list, String)
        other = joinpath(root, "other.jl")
        write(other, "precompile(Tuple{typeof(Base.sin), Float64})\n")
        kept = build("ListedPage", "site", other, bytes2hex(SHA.sha256(stored)))
        @test !isfile(kept.report) && read(list, String) == stored
        # A damaged list runs nothing, and its other statements still compile.
        marker = joinpath(root, "marker")
        write(list, stored * "touch($(repr(marker)))\nprecompile(Tuple{typeof(ListedPage.la")
        damaged = JSON.parsefile(build().report)
        @test damaged["rejected"] == 2 && !isfile(marker)
        @test damaged["compiled"] == receipt.methods.compiled
    finally
        stop_service!(current[]; token, contract="listed/1")
    end
end
