@testmodule TestCatalogProjectionFixtures begin
    using HTMXObjects

    @htmx struct CatalogApp
        project = ""
        @include tests = TestRoutes(; project)
    end

    function with_catalog(f)
        mktempdir() do project
            mkpath(joinpath(project, "test"))
            write(joinpath(project, "Project.toml"), "name = \"PlainCatalogFixture\"\n")
            write(joinpath(project, "test", "items.jl"), """
            \"\"\"Explains the **alpha contract**.\"\"\"
            @testitem "alpha contract" tags=[:unit] begin
                error("catalog discovery must not execute a test body")
            end
            @testitem "beta contract" begin
                error("catalog discovery must not execute a test body")
            end
            """)
            route!(CatalogApp(; project); prefix="/catalog-projection")
            f(project)
        end
    end
end

"""
The catalog's informational rows survive the form-chrome projection. Both
mounted reads and the public renderer keep metadata and current job state;
selection boxes and execution controls remain available only in HTML.
"""
@testitem "TestRoutes keeps its catalog in Markdown" setup=[TestCatalogProjectionFixtures] tags=[:unit, :test_ui] begin
    using HTMXObjects, HTTP, Markdown
    import HTMXObjects: to_markdown_string

    TestCatalogProjectionFixtures.with_catalog() do project
        catalog = discover_test_items(project)
        @test isempty(catalog.errors)
        @test getproperty.(catalog.items, :name) == ["alpha contract", "beta contract"]
        root = "/catalog-projection/tests"
        html_response = dispatch(:GET, root; operation_policy=:blocking)
        @test html_response.status == 200
        html = String(html_response.body)
        @test contains(html, "Run selected")
        @test contains(html, "Run tag:")
        @test contains(html, "hx-post=\"$root/run_selected\"")
        for item in catalog.items
            @test contains(html, item.name)
            @test contains(html, "name=\"names\" value=\"$(item.id)\"")
            @test contains(html, "hx-post=\"$root/run/$(item.id)\"")
        end

        markdown = to_markdown_string(test_list(project; prefix=root))
        @test contains(markdown, "2 pending (2 total)")
        @test contains(markdown, "| Test | Description | Tags | Status |")
        @test contains(markdown, "alpha contract")
        @test contains(markdown, "beta contract")
        @test contains(markdown, "test/items.jl:")
        @test contains(markdown, "Explains the **alpha contract**.")
        @test contains(markdown, "#unit")
        @test count("| pending |", markdown) == 2
        @test any(x -> x isa Markdown.Table, Markdown.parse(markdown).content)
        @test !contains(markdown, "Action")
        @test !contains(markdown, "Run selected")
        @test !contains(markdown, "Run tag:")
        @test !contains(markdown, "[ ]")
        @test !contains(markdown, "/run/")
        @test all(item -> !contains(markdown, item.id), catalog.items)
        for path in (root, "$root/status"), (suffix, headers) in (
                ("?plain", Pair{String,String}[]),
                ("?markdown", Pair{String,String}[]),
                ("", ["Accept" => "text/markdown"]))
            response = dispatch(:GET, path * suffix; headers, operation_policy=:blocking)
            @test response.status == 200
            @test startswith(HTTP.header(response, "Content-Type"), "text/markdown")
            @test String(response.body) == markdown
        end

        # A recorded failed run exercises the actual snapshot-to-row path
        # without starting an unrelated package test process.
        first_item = first(catalog.items)
        log_path = joinpath(project, "run.log")
        write(log_path, "captured fixture failure\n")
        job = HTMXObjects.TestRunJob("fixture-job", [first_item.key], [first_item.name],
            :failed, 1.0, 1.0, 2.0, 1, log_path, nothing, "")
        store = HTMXObjects._test_store(project)
        lock(store.lock) do
            pushfirst!(store.jobs, job)
        end
        response = dispatch(:GET, "$root/status?plain"; operation_policy=:blocking)
        @test response.status == 200
        failed = String(response.body)
        @test contains(failed, "1 failed, 1 pending (2 total)")
        @test contains(failed, "| failed")
        @test count("| pending |", failed) == 1
        @test contains(failed, "Run output")
        @test contains(failed, "captured fixture failure")
        @test contains(failed, "exit 1")
    end
end

@testitem "TestRoutes Markdown retains empty counts and catalog errors" tags=[:unit, :test_ui] begin
    using HTMXObjects
    import HTMXObjects: to_markdown_string

    mktempdir() do project
        empty_catalog = to_markdown_string(test_list(project))
        @test contains(empty_catalog, "# Tests")
        @test contains(empty_catalog, "(0 total)")
        @test contains(empty_catalog, "| Test | Description | Tags | Status |")
        write(joinpath(project, "broken.jl"), "function broken(\n")
        broken_catalog = to_markdown_string(test_list(project; notice="Unknown test selection"))
        @test contains(broken_catalog, "Catalog errors")
        @test contains(broken_catalog, "broken.jl")
        @test contains(broken_catalog, "Unknown test selection")
        @test contains(broken_catalog, "(0 total)")
    end
end
