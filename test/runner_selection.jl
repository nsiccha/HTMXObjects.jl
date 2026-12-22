"""
Runs the package's own `test/runtests.jl` over a tiny fixture suite: what it adds
to `SelectiveTests.run_test_items`, and what `TestRoutes` relies on when it runs
one item in a child process. SelectiveTests tests the selectors themselves.
"""
@testitem "exact-item runner reports progress, failures and refusals" tags=[:unit, :test_ui] default_imports=false begin
    using Test

    mktempdir() do project
        test_dir = mkpath(joinpath(project, "test"))
        runner = joinpath(test_dir, "runtests.jl")
        cp(joinpath(@__DIR__, "runtests.jl"), runner)
        write(joinpath(test_dir, "a.jl"), """
        @testitem "same" default_imports=false begin
            using Test
            println("BODY:a:same")
            @test true
        end
        """)
        write(joinpath(test_dir, "b.jl"), """
        @testitem "same" default_imports=false begin
            using Test
            println("BODY:b:same <unsafe>")
            @test false
        end
        """)

        function child(args...; env=Pair{String,String}[])
            output = IOBuffer()
            command = `$(Base.julia_cmd()) --startup-file=no --history-file=no --project=$(dirname(Base.active_project())) $runner $args`
            process = run(pipeline(ignorestatus(addenv(command, env...)); stdout=output, stderr=output))
            (code=process.exitcode, output=String(take!(output)))
        end

        # The key is relative to the package, and picks one of two equal names.
        passed = child("--htmxo-test=test/a.jl::same"; env=["HTMXO_TEST_PROGRESS" => "1"])
        @test passed.code == 0
        @test contains(passed.output, "▶ same")
        @test contains(passed.output, "BODY:a:same")
        @test !contains(passed.output, "BODY:b:same")

        # A failing item keeps its output and the nonzero exit.
        failed = child("--htmxo-test=test/b.jl::same"; env=["HTMXO_TEST_PROGRESS" => "0"])
        @test failed.code != 0
        @test !contains(failed.output, "▶")
        @test contains(failed.output, "BODY:b:same <unsafe>")
        @test contains(failed.output, "Test Failed")

        # An item that is gone is an error that names it, and nothing runs.
        missing_key = "test/a.jl::missing"
        refused = child("--htmxo-test=test/a.jl::same", "--htmxo-test=$missing_key")
        @test refused.code != 0
        @test contains(refused.output, missing_key)
        @test !contains(refused.output, "BODY:")
    end
end
