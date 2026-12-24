using TestItemRunner

# DynamicObjects reports a docstring in a struct body that no declaration follows
# (0.5.85). `@htmx` adds declarations of its own to the body: one behind the
# author's last line would take a docstring left there, and nothing would be
# reported.

@testitem "a docstring left at the end of an @htmx body is reported" tags=[:unit] begin
    using HTMXObjects, Logging
    using HTMXObjects: DynamicObjects

    expand(source, file) = include_string(@__MODULE__, source, file)

    # The default of `upto` is an expression, so the struct gets a method for it.
    @test_logs (:warn, r"TrailingDefault: no declaration follows the description at default\.jl:4, .*\"Left behind\.\"") min_level=Logging.Warn expand("""
    @htmx struct TrailingDefault
        sizes = [3, 5]
        @get rows(; upto::Int=last(sizes)) = string(upto)
        "Left behind."
    end
    """, "default.jl")
    @test HTMXObjects._route_argument_default(TrailingDefault(), Val(:rows),
        HTMXObjects.Verb{:GET}(), Val(:upto)) == 5

    # A `Records` input has a property for what the request sent, which would have
    # taken the text as its description.
    @test_logs (:warn, r"TrailingRecords: .* at records\.jl:5, .*\"Left behind\.\"") min_level=Logging.Warn expand("""
    @htmx struct TrailingRecords
        @param dose::Float64 = 1.0
        "Scenarios"
        @param scenarios::Records = Records(:dose)
        "Left behind."
    end
    """, "records.jl")
    description(name) = DynamicObjects._property_description(TrailingRecords(), Val(name))
    @test description(:scenarios) == "Scenarios"
    @test DynamicObjects.metafirst(TrailingRecords, HTMXObjects._record_input_property(:scenarios)).doc === nothing

    # The body of an inline child goes through the same steps.
    @test_logs (:warn, r" at child\.jl:6, .*\"Left in the child\.\"") min_level=Logging.Warn expand("""
    @htmx struct TrailingChild
        @include part = begin
            sizes = [3, 5]
            @param scenarios::Records = Records(:size)
            @get rows(; upto::Int=last(sizes)) = string(upto)
            "Left in the child."
        end
    end
    """, "child.jl")
end

@testitem "an @htmx body whose docstrings all have a declaration gives no warning" tags=[:unit] begin
    using HTMXObjects, Logging

    @test_logs min_level=Logging.Warn include_string(@__MODULE__, """
    @htmx struct AllDescribed
        sizes = [3, 5]
        "Dose"
        @param dose::Float64 = 1.0
        "Scenarios"
        @param scenarios::Records = Records(:dose)
        @include part = begin
            "Limits"
            limits = [1, 2]
            "Rows of the part"
            @get rows(; upto::Int=last(limits)) = string(upto)
        end
        "Rows"
        @get rows(; upto::Int=last(sizes)) = string(upto)
    end
    """, "described.jl")
end

@testitem "a failing argument default's stack trace names the route's line" tags=[:unit] begin
    using HTMXObjects

    include_string(@__MODULE__, """
    @htmx struct FailingDefault
        sizes = Int[]
        @get rows(; upto::Int=first(sizes)) = string(upto)
        @get other() = "other"
    end
    """, "failing.jl")
    frames = try
        HTMXObjects._route_argument_default(FailingDefault(), Val(:rows),
            HTMXObjects.Verb{:GET}(), Val(:upto))
        nothing
    catch
        stacktrace(catch_backtrace())
    end
    @test frames !== nothing
    @test [frame.line for frame in something(frames, []) if endswith(string(frame.file), "failing.jl")] == [3]
end
