"""
Runs the package's actual CLI adapter over a tiny fixture suite. This checks
selection, catalog and child-exit contracts without running the full suite.
"""
@testitem "exact-item runner preserves local selectors and child behavior" tags=[:unit, :test_ui] default_imports=false begin
    using Test

    mktempdir() do project
        test_dir = mkpath(joinpath(project, "test"))
        runner = joinpath(test_dir, "runtests.jl")
        cp(joinpath(@__DIR__, "runtests.jl"), runner)
        first_file = joinpath(test_dir, "a.jl")
        write(first_file, """
        @testitem "same" tags=[:fast] default_imports=false begin
            using Test
            println("BODY:a:same")
            @test true
        end
        @testitem "other" tags=[:slow] default_imports=false begin
            using Test
            println("BODY:a:other")
            @test true
        end
        """)
        write(joinpath(test_dir, "b.jl"), """
        @testitem "same" tags=[:slow] default_imports=false begin
            using Test
            println("BODY:b:same")
            @test true
        end
        """)

        function child(args...; env=Pair{String,String}[])
            output = IOBuffer()
            command = `$(Base.julia_cmd()) --startup-file=no --history-file=no --project=$(dirname(Base.active_project())) $runner $args`
            process = run(pipeline(ignorestatus(addenv(command, env...)); stdout=output, stderr=output))
            (code=process.exitcode, output=String(take!(output)))
        end
        bodies(result) = sort!([line for line in split(result.output, '\n') if startswith(line, "BODY:")])
        catalog(result) = [line for line in split(result.output, '\n') if startswith(line, "test/")]
        a = "test/a.jl::same"
        b = "test/b.jl::same"
        other = "test/a.jl::other"

        @testset "full suite and exact batches" begin
            full = child()
            @test full.code == 0
            @test bodies(full) == ["BODY:a:other", "BODY:a:same", "BODY:b:same"]
            one = child("--htmxo-test=$a")
            @test one.code == 0
            @test bodies(one) == ["BODY:a:same"]
            batch = child("--htmxo-test=$a", "--htmxo-test=$b", "--htmxo-test=$a")
            @test batch.code == 0
            @test bodies(batch) == ["BODY:a:same", "BODY:b:same"]
            normalized = child("--htmxo-test", "test\\a.jl::same")
            @test normalized.code == 0
            @test bodies(normalized) == ["BODY:a:same"]
        end

        @testset "local selectors and catalog" begin
            for (args, expected) in (
                    (("--name=same",), [a, b]),
                    (("--tag=slow",), [other, b]),
                    (("--file=test\\a.jl",), [other, a]),
                    (("--htmxo-test=$a", "--htmxo-test=$b", "--tag=slow"), [b]),
                    (("--htmxo-test=$a", "--tag=fast", "--tag=slow"), [a]))
                result = child("--list", args...)
                @test result.code == 0
                @test isempty(bodies(result))
                @test catalog(result) == sort(expected)
            end
            all_items = child("--list")
            @test all_items.code == 0
            @test catalog(all_items) == sort([a, b, other])
            @test isempty(bodies(all_items))

            # A local filter must see all discovered items, even when exact
            # keys exclude them, so these selectors are known but disjoint.
            for args in (("--htmxo-test=$a", "--tag=slow"),
                    ("--name=other", "--file=test/b.jl"))
                for mode in ((), ("--list",))
                    empty = child(args..., mode...)
                    @test empty.code != 0
                    @test contains(empty.output, "matched zero tests")
                    @test isempty(bodies(empty))
                end
            end
        end

        @testset "invalid selections remain errors" begin
            unknown = "test/a.jl::missing"
            for args in (("--htmxo-test=$unknown",),
                    ("--htmxo-test=$a", "--htmxo-test=$unknown"))
                result = child(args...)
                @test result.code != 0
                @test contains(result.output, unknown)
            end
            for arg in ("--htmxo-test=", "--htmxo-test=malformed", "--htmxo-test",
                    "--name=missing", "--tag=missing", "--file=test/missing.jl")
                result = child("--list", arg)
                @test result.code != 0
                @test isempty(bodies(result))
            end
        end

        @testset "source edits, output and failures" begin
            write(first_file, replace(read(first_file, String), "BODY:a:same" => "BODY:a:edited"))
            edited = child("--htmxo-test=$a"; env=["HTMXO_TEST_PROGRESS" => "1"])
            @test edited.code == 0
            @test bodies(edited) == ["BODY:a:edited"]
            @test contains(edited.output, "▶ same")

            # The deliberately failing diagnostic exists only in this temporary
            # child suite; it must retain its output and nonzero exit.
            write(joinpath(test_dir, "failure.jl"), """
            @testitem "failure" default_imports=false begin
                using Test
                println("BODY:failure <unsafe>")
                @test false
            end
            """)
            failed = child("--htmxo-test=test/failure.jl::failure")
            @test failed.code != 0
            @test contains(failed.output, "BODY:failure <unsafe>")
            @test contains(failed.output, "Test Failed")
            listed = child("--list", "--htmxo-test=test/failure.jl::failure")
            @test listed.code == 0
            @test isempty(bodies(listed))
            @test catalog(listed) == ["test/failure.jl::failure"]
        end
    end
end
