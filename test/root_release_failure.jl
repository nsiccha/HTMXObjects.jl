using TestItemRunner

@testmodule RootReleaseFailureFixtures begin
    using HTMXObjects
    export ReleaseRoot, prime_failure

    # Inject a failure at the common priming boundary without relying on a
    # particular DynamicObjects constructor or include implementation.
    struct ReleaseRoot{Fail}
        value::Int
    end
    ReleaseRoot{Fail}(; kwargs...) where {Fail} = ReleaseRoot{Fail}(1)
    const prime_failure = ErrorException("replacement root could not be primed")
    function HTMXObjects._prime_managed_root!(root::ReleaseRoot{Fail}) where {Fail}
        Fail && throw(prime_failure)
        root
    end
end

@testitem "evicted roots are released even when replacement priming fails" setup=[RootReleaseFailureFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects
    import HTMXObjects: _ManagedRootFactory, _RetainedRoot,
        _managed_root_release_handler, _seed_semantic_root!

    original_handler = _managed_root_release_handler[]
    try
        for fail in (false, true), insertion in (:provider, :semantic), reason in (:ttl, :lru)
            T = ReleaseRoot{fail}
            factory = _ManagedRootFactory(
                RootRetention(max_entries=1, ttl=reason === :ttl ? 1 : nothing);
                clock=() -> 2.0)
            old = T(0)
            factory.entries[(T, :old)] = _RetainedRoot(old, 0.0)
            events = Any[]
            _managed_root_release_handler[] = event -> begin
                @test !islocked(factory.lock)
                push!(events, event)
            end
            provider = RootProvider(factory; scope=:job, key=_ -> :new)
            context = OperationContext(HTTP.Request("GET", "/"), "", "/", :http, :job, :new)
            insert() = insertion === :provider ? factory(T, context) :
                       _seed_semantic_root!(provider, T(1))

            caught = try
                insert()
                nothing
            catch err
                err
            end
            @test caught === (fail ? prime_failure : nothing)
            @test length(events) == 1
            if length(events) == 1
                @test only(events).root === old
                @test only(events).key === :old
                @test only(events).reason === reason
                @test only(events).scope === :job
            end
            @test length(factory.entries) == (fail ? 0 : 1)
            if fail
                @test_throws ErrorException insert()
                @test length(events) == 1 # the removed root is released once
            end
        end
    finally
        _managed_root_release_handler[] = original_handler
    end
end
