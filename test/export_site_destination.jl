using TestItemRunner

@testmodule SiteDestinationFixture begin
    using HTMXObjects
    export SnapshotApp, MODE, CONTENT, DURING_RENDER, tree, site, owner, marker, pages
    const owner = "snapshot-fixture"
    const marker = ".htmxobjects-site.json"
    const pages = ["/snapshot"]
    const MODE = Ref(:good)
    const CONTENT = Ref("old")
    const DURING_RENDER = Ref{Any}(nothing)
    @htmx struct SnapshotApp
        @direct @get snapshot() = begin
            isnothing(DURING_RENDER[]) || DURING_RENDER[]()
            MODE[] == :render_failure && error("fixture rendering failure")
            h.div(h.p(CONTENT[]),
                MODE[] == :broken_link ? Raw("<a href=\"/absent.html\">broken</a>") :
                CONTENT[] == "old" ? h.a("old download"; href="/obsolete") : h.p("new snapshot"))
        end
        @direct @get obsolete() = MIMEResponse("text/plain", "old download")
    end
    function site()
        MODE[] = :good
        CONTENT[] = "old"
        DURING_RENDER[] = nothing
        route!(SnapshotApp())
        joinpath(realpath(mktempdir()), "site")
    end
    tree(dir) = Dict(replace(relpath(joinpath(d, f), dir), '\\' => '/') => read(joinpath(d, f))
                     for (d, _, fs) in walkdir(dir) for f in fs)
end

@testitem "owned export stages, replaces and preserves failed snapshots" setup=[SiteDestinationFixture] tags=[:unit] begin
    using HTMXObjects
    dir = site()
    first = export_site(dir; pages, owner)
    old = tree(dir)
    @test isfile(joinpath(dir, marker))
    @test haskey(old, "obsolete.txt")
    @test first.files == length(old) - 2
    @test first.bytes == sum(length(v) for (k, v) in old if k != marker)
    @test_throws ArgumentError export_site(dir; pages, owner)
    @test_throws ArgumentError export_site(dir; pages, replace=true)
    @test_throws ArgumentError export_site(dir; pages, owner="other", replace=true)
    @test tree(dir) == old

    for mode in (:render_failure, :broken_link)
        MODE[] = mode
        err = try export_site(dir; pages, owner, replace=true); nothing catch e; e end
        @test err isa StaticSiteIncomplete
        @test tree(dir) == old
        @test readdir(dirname(dir)) == ["site"]
        @test !ispath(err.dir)
        @test mode == :render_failure ? !isempty(err.failed) : !isempty(err.unresolved)
    end
    MODE[] = :good
    CONTENT[] = "new"
    replacement = export_site(dir; pages, owner, replace=true)
    @test !isfile(joinpath(dir, "obsolete.txt"))
    @test occursin("new snapshot", read(joinpath(dir, "snapshot.html"), String))
    @test replacement.files == 1
    @test tree(dir)[marker] != old[marker]
    @test readdir(dirname(dir)) == ["site"]
    # A single replace=true call also works on the first export.
    fresh = joinpath(dirname(dir), "fresh")
    @test export_site(fresh; pages, owner, replace=true).files == 1
    empty = mktempdir(dirname(dir))
    @test export_site(empty; pages, owner).files == 1
end

@testitem "owned export keeps directory access permissions" setup=[SiteDestinationFixture] tags=[:unit] begin
    using HTMXObjects
    if !Sys.iswindows()
        dir = site()
        normal = mkdir(joinpath(dirname(dir), "normal"))
        export_site(dir; pages, owner)
        @test filemode(dir) & 0o777 == filemode(normal) & 0o777
        chmod(dir, 0o750)
        CONTENT[] = "new"
        export_site(dir; pages, owner, replace=true)
        @test filemode(dir) & 0o777 == 0o750
        empty = mkdir(joinpath(dirname(dir), "empty"); mode=0o700)
        export_site(empty; pages, owner)
        @test filemode(empty) & 0o777 == 0o700
    end
end

@testitem "adoption is explicit, non-destructive and cannot bless later changes" setup=[SiteDestinationFixture] tags=[:unit] begin
    using HTMXObjects
    dir = site()
    export_site(dir; pages)
    original = tree(dir)
    @test !haskey(original, marker)
    @test_throws ArgumentError export_site(dir; pages, owner, replace=true)
    @test tree(dir) == original
    @test adopt_export_site(dir; owner) === nothing
    adopted = tree(dir)
    @test Dict(k => v for (k, v) in adopted if k != marker) == original
    @test adopt_export_site(dir; owner) === nothing
    @test tree(dir) == adopted
    @test_throws ArgumentError adopt_export_site(dir; owner="other")
    @test tree(dir) == adopted
    CONTENT[] = "new"
    @test export_site(dir; pages, owner, replace=true).files == 1
    @test !isfile(joinpath(dir, "obsolete.txt"))

    for change in (:added, :missing, :modified, :directory, :marker, :invalid_marker)
        dir = site()
        export_site(dir; pages, owner)
        change == :added && write(joinpath(dir, "unrelated.txt"), "keep me")
        change == :missing && rm(joinpath(dir, "obsolete.txt"))
        change == :modified && write(joinpath(dir, "obsolete.txt"), "changed")
        change == :directory && mkdir(joinpath(dir, "unrelated-empty-directory"))
        change == :marker && rm(joinpath(dir, marker))
        change == :invalid_marker && write(joinpath(dir, marker), "{}")
        before = tree(dir)
        @test_throws ArgumentError export_site(dir; pages, owner, replace=true)
        @test tree(dir) == before
        if change != :marker
            @test_throws ArgumentError adopt_export_site(dir; owner)
            @test tree(dir) == before
        end
        @test readdir(dirname(dir)) == ["site"]
    end
end

@testitem "export destinations refuse protected paths and symlinks" setup=[SiteDestinationFixture] tags=[:unit] begin
    using HTMXObjects
    dir = site()
    for protected in (pwd(), dirname(pwd()), homedir(), dirname(homedir()), abspath("/"))
        @test_throws ArgumentError export_site(protected; pages, owner, replace=true)
        @test_throws ArgumentError adopt_export_site(protected; owner)
    end
    for metadata in (".git", "Project.toml", "package.json")
        protected = mktempdir(dirname(dir))
        write(joinpath(protected, metadata), "protected")
        @test_throws ArgumentError adopt_export_site(protected; owner)
        @test_throws ArgumentError export_site(protected; pages, owner, replace=true)
        @test readdir(protected) == [metadata]
    end
    @test_throws ArgumentError export_site(dir; pages, owner="  ")
    @test_throws ArgumentError adopt_export_site(dir; owner="")
    @test_throws ArgumentError adopt_export_site(dir; owner)
    @test !ispath(dir)
    write(dir, "ordinary file")
    @test_throws ArgumentError export_site(dir; pages, owner, replace=true)
    @test read(dir, String) == "ordinary file"
    rm(dir)
    export_site(dir; pages, owner)
    if !Sys.iswindows() # Windows symlink creation requires a separate host privilege.
        alias = joinpath(dirname(dir), "alias")
        symlink(dir, alias)
        for path in (alias, joinpath(alias, "child"), alias * "/../hidden")
            @test_throws ArgumentError export_site(path; pages, owner, replace=true)
            @test_throws ArgumentError adopt_export_site(path; owner)
        end
        outside = joinpath(dirname(dir), "outside.txt")
        write(outside, "never touch")
        for name in ("link", "dangling", marker)
            name == marker && rm(joinpath(dir, marker))
            symlink(name == "dangling" ? outside * ".absent" : outside, joinpath(dir, name))
            @test_throws ArgumentError export_site(dir; pages, owner, replace=true)
            @test_throws ArgumentError adopt_export_site(dir; owner)
            @test islink(joinpath(dir, name))
            @test read(outside, String) == "never touch"
            rm(joinpath(dir, name))
        end
    end
end

@testitem "export rechecks destination identity and inventory after rendering" setup=[SiteDestinationFixture] tags=[:unit] begin
    using HTMXObjects
    for change in (:file, :directory, :marker, :parent)
        dir = site()
        export_site(dir; pages, owner)
        old = tree(dir)
        moved = dir * "-moved"
        DURING_RENDER[] = () -> begin
            if change == :file
                write(joinpath(dir, "user.txt"), "user addition")
            elseif change == :marker
                write(joinpath(dir, marker), read(joinpath(dir, marker), String) * "\n")
            elseif change == :directory
                mv(dir, moved)
                cp(moved, dir)
            else
                # Move the parent away and replace the path with another tree.
                mv(dirname(dir), dirname(dir) * "-moved")
                mkpath(dir)
                write(joinpath(dir, "user.txt"), "new parent")
            end
        end
        @test_throws ArgumentError export_site(dir; pages, owner, replace=true)
        DURING_RENDER[] = nothing
        if change == :directory
            @test tree(dir) == tree(moved) == old
        elseif change == :parent
            @test read(joinpath(dir, "user.txt"), String) == "new parent"
            @test tree(joinpath(dirname(dir) * "-moved", "site")) == old
        else
            @test read(joinpath(dir, "snapshot.html")) == old["snapshot.html"]
            @test change == :file ? isfile(joinpath(dir, "user.txt")) : tree(dir)[marker] != old[marker]
        end
    end
end

@testitem "competing exporter processes cannot write the same destination" setup=[SiteDestinationFixture] tags=[:unit] begin
    using HTMXObjects
    dir = site()
    export_site(dir; pages, owner)
    before = tree(dir)
    lockpath = joinpath(dirname(dir), ".site.htmxo-export.lock")
    # A real second process holds the same exclusive sibling lock. Only stdlib
    # loading is needed; no second package build or route registration.
    code = "import FileWatching.Pidfile; Pidfile.mkpidlock(ARGS[1]) do; println(\"locked\"); flush(stdout); readline(); end"
    open(`$(Base.julia_cmd()) --startup-file=no -e $code $lockpath`, "r+") do child
        @test readline(child) == "locked"
        try
            @test_throws HTMXObjects.Pidfile.PidlockedError export_site(dir; pages, owner, replace=true)
            @test_throws HTMXObjects.Pidfile.PidlockedError adopt_export_site(dir; owner)
            @test tree(dir) == before
        finally
            println(child)
            flush(child)
        end
    end
    CONTENT[] = "new"
    @test export_site(dir; pages, owner, replace=true).files == 1
end

@testitem "promotion failure restores the old tree or names its recoverable backup" setup=[SiteDestinationFixture] tags=[:unit] begin
    using HTMXObjects
    for fail_at in (1, 2, 3)
        dir = site()
        export_site(dir; pages, owner)
        old = tree(dir)
        stage = mktempdir(dirname(dir))
        write(joinpath(stage, "new.txt"), "new")
        calls = Ref(0)
        move = (src, dst) -> begin
            calls[] += 1
            (calls[] == fail_at || (fail_at == 3 && calls[] == 2)) && error("injected rename failure $(calls[])")
            HTMXObjects._site_rename(src, dst)
        end
        err = try HTMXObjects._site_promote(stage, dir; move); nothing catch e; e end
        @test err isa Exception
        @test read(joinpath(stage, "new.txt"), String) == "new"
        if fail_at == 3
            @test err isa CompositeException
            @test !ispath(dir)
            backups = filter(n -> occursin("htmxo-backup-", n), readdir(dirname(dir); join=true))
            @test length(backups) == 1
            previous = joinpath(only(backups), "previous")
            @test tree(previous) == old
            @test occursin(repr(previous), sprint(showerror, err))
        else
            @test tree(dir) == old
            @test !any(n -> occursin("htmxo-backup-", n), readdir(dirname(dir)))
        end
    end
end

@testitem "owned exports retain default inline-shell output and reject reserved names" setup=[HTMXOTestImports, ExportSiteFixture] tags=[:unit] begin
    route!(InlineSiteApp())
    vendorfiles()
    parent = realpath(mktempdir())
    legacy, owned = joinpath(parent, "legacy"), joinpath(parent, "owned")
    export_site(legacy; pages=["/"])
    export_site(owned; pages=["/"], owner="inline-fixture")
    @test bundle_tree(legacy) == Dict(k => v for (k, v) in bundle_tree(owned) if k != ".htmxobjects-site.json")
    @test isempty(subdirectory_misses(owned))
    before = bundle_tree(owned)
    @test_throws ArgumentError export_site(owned; pages=["/"], owner="inline-fixture", replace=true,
        file_name=(a; kwargs...) -> ".htmxobjects-site.json")
    @test bundle_tree(owned) == before
end
