using TestItemRunner

# `versions()` read the file's blob at every commit of the repository and at
# each of its parents. It now asks `git log` for the one path, and keeps that
# walk for a host without a `git` program: both must give the same revisions.
@testitem "a file's versions are the same from git log and from the walk" tags=[:unit] begin
    using HTMXObjects
    using HTMXObjects: GitRepo, _walked_versions, _git_log_versions
    import LibGit2

    git = Sys.which("git")
    if git === nothing
        @test_skip false
    else
        dir = mktempdir()
        run_git(args...; at=0, author="Zoë Ünal <zoe@example.org>") = readchomp(addenv(
            Cmd(`$git -c user.name=Committer -c user.email=c@example.org -c commit.gpgsign=false
                 -c core.autocrlf=false $(collect(String, args))`; dir),
            "GIT_AUTHOR_NAME" => first(split(author, " <")),
            "GIT_AUTHOR_EMAIL" => chop(last(split(author, " <"))),
            "GIT_AUTHOR_DATE" => "$(1_700_000_000 + at) +0100",
            "GIT_COMMITTER_DATE" => "$(1_700_001_000 + at) +0000"))
        file = "notes/ä [1].md" # A name git would quote, and read as a pattern.
        clock = Ref(0)
        function commit(message; files...)
            clock[] += 10
            run_git("add", "-A")
            run_git("commit", "-q", "--allow-empty", "-m", message; at=clock[])
            run_git("rev-parse", "HEAD")
        end
        put(content; to=file) = (mkpath(dirname(joinpath(dir, to))); write(joinpath(dir, to), content))
        merge(branch) = try
            run_git("merge", "-q", "--no-ff", "--no-commit", branch)
        catch # A conflict: the commit that follows resolves it.
        end

        run_git("init", "-q", "-b", "trunk")
        put("other"; to="other.md"); put("near"; to="notes/ä 1.md")
        commit("before the file")
        put("1\n")
        first_sha = commit("first\n\nA body.\n:100644 100644 is no raw line")
        run_git("checkout", "-q", "-b", "side")
        put("2\n"); on_side = commit("on the side")
        run_git("checkout", "-q", "trunk")
        put("changed"; to="other.md"); commit("another file")
        merge("side"); took_side = commit("merge that takes the side")
        run_git("checkout", "-q", "-b", "dropped")
        put("3\n"); dropped = commit("content the merge drops")
        run_git("checkout", "-q", "trunk")
        put("changed again"; to="other.md"); commit("another file again")
        merge("dropped"); put("2\n"); kept_own = commit("merge that keeps its own")
        run_git("checkout", "-q", "-b", "conflicting")
        put("4\n"); theirs = commit("theirs")
        run_git("checkout", "-q", "trunk")
        put("5\n"); ours = commit("ours")
        merge("conflicting"); put("6\n"); resolved = commit("merge with a content of its own")
        Sys.iswindows() || (chmod(joinpath(dir, file), 0o755); commit("mode only"))
        rm(joinpath(dir, file)); deleted = commit("deleted")
        put("6\n"); restored = commit("restored")
        put("7"; to="other.md"); commit("last, another file")

        handle = GitRepo(dir).editor(file)
        versions = handle.versions()
        @test [v.sha for v in versions] ==
              [restored, resolved, ours, theirs, dropped, on_side, first_sha]
        @test isempty(intersect([v.sha for v in versions], [took_side, kept_own, deleted]))
        repo = LibGit2.GitRepo(dir)
        try
            head = string(LibGit2.head_oid(repo))
            for path in (file, "other.md", "notes/ä 1.md", "never.md")
                walked = _walked_versions(repo, path)
                @test GitRepo(dir).editor(path).versions() == walked
                @test _git_log_versions(git, dir, LibGit2.gitdir(repo), head, path) == walked
            end
        finally
            close(repo)
        end
        @test last(versions) == (; sha=first_sha, timestamp=1_700_000_020,
            author="Zoë Ünal <zoe@example.org>",
            message="first\n\nA body.\n:100644 100644 is no raw line\n",
            blob_sha=run_git("rev-parse", "$first_sha:$file"))
        @test [handle.read_version(v.sha) for v in versions] ==
              ["6\n", "6\n", "5\n", "4\n", "3\n", "2\n", "1\n"]

        # A user's own settings for `git log` change nothing.
        for (key, value) in ("log.follow" => "true", "log.showSignature" => "true",
                             "color.ui" => "always", "diff.renames" => "copies",
                             "core.abbrev" => "4", "i18n.logOutputEncoding" => "ISO-8859-1")
            run_git("config", key, value)
        end
        @test handle.versions() == versions

        # Without a `git` program, or with one that fails, the walk answers.
        withenv("PATH" => mktempdir()) do
            @test Sys.which("git") === nothing
            @test handle.versions() == versions
        end
        if !Sys.iswindows()
            broken = mktempdir()
            write(joinpath(broken, "git"), "#!/bin/sh\necho no git here >&2\nexit 3\n")
            chmod(joinpath(broken, "git"), 0o755)
            withenv("PATH" => broken * ":" * ENV["PATH"]) do
                @test_logs (:warn, r"git log. failed") @test handle.versions() == versions
            end
        end
    end
end

# On Julia 1.10, `run` with an `IOBuffer` for the output returns once the program
# has ended, and the buffer is filled by a task of its own. With another task on
# the thread, `versions()` then found nothing in it and answered that the file has
# no history (seen on Windows, GitHub run 51614662203).
@testitem "a file's versions are complete while other tasks keep the thread busy" tags=[:unit] begin
    using HTMXObjects
    using HTMXObjects: GitRepo

    handle = GitRepo(mktempdir()).editor("notes.md")
    @test handle.versions() == [] # No commit yet.
    for content in ("one\n", "two\n", "three\n")
        handle.write!(content; version=handle.current_version(), message=content)
    end
    expected = handle.versions()
    @test length(expected) == 3

    busy = Ref(true)
    # `systemsleep` holds the thread, as a request's computation does.
    others = @async while busy[]
        Libc.systemsleep(0.001)
        yield()
    end
    try
        @test all(_ -> handle.versions() == expected, 1:100)
    finally
        busy[] = false
        wait(others)
    end
end

@testitem "a repository whose HEAD cannot be read has no empty history" tags=[:unit] begin
    using HTMXObjects
    using HTMXObjects: GitRepo
    import LibGit2

    dir = mktempdir()
    handle = GitRepo(dir).editor("notes.md")
    handle.write!("one\n"; version=handle.current_version(), message="one")
    @test length(handle.versions()) == 1
    branch = LibGit2.with(repo -> LibGit2.with(LibGit2.name, LibGit2.head(repo)), LibGit2.GitRepo(dir))
    write(joinpath(dir, ".git", split(branch, '/')...), "no commit id\n")
    @test_throws LibGit2.GitError handle.versions()
end
