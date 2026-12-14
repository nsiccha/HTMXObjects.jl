using TestItemRunner

# Snag semantic-context-3e83dac6: a route parameter's NamedTuple descriptor
# has its own type (its fields and their values' types), so every renderer
# helper and closure that took one compiled once per parameter and app. The
# renderer reads each through one concrete type, `_SemanticParam`.
@testitem "the semantic renderer reads every parameter through one concrete type" setup=[HTMXOTestImports] tags=[:unit] begin
    using HTMXObjects.DynamicObjects: option_domain
    SP = HTMXObjects._SemanticParam
    base = (name=:dose_mg, source=:query, type=Float64, required=false, default=60.0,
            doc=nothing, inherited=false)
    param = SP(base)
    # It answers as the NamedTuple did.
    @test param.name === :dose_mg && param.default === 60.0 && param.type === Float64
    @test haskey(param, :default) && !haskey(param, :help)
    @test hasproperty(param, :default) && !hasproperty(param, :help)
    @test get(param, :help, :none) === :none && get(param, :default, 0) === 60.0
    @test_throws KeyError param.help
    # `merge` returns a new parameter and leaves its argument as it was: a
    # renderer's parameters are cached and shared between requests.
    more = merge(param, (; help=(; type=Float64), default=70.0))
    @test more isa SP && more.default === 70.0 && more.help == (; type=Float64)
    @test param.default === 60.0 && !haskey(param, :help)
    @test SP(more) === more
    @test param == SP(base) && hash(param) == hash(SP(base)) && param != more

    @htmx struct ParamShapes
        @param basis::String = "typical"
        @options(basis) = option_domain(["typical" => "Typical", "cohort" => "Cohort"])
        @param dose_mg::Float64 = 60.0
        @help(dose_mg) = "$(dose_mg) mg for the $(basis) basis"
        @param fit::Int = 60
        @param dose::Int = fit
        @resets(dose) = fit
        @get result() = h.p(basis, ":", dose_mg, ":", dose)
    end
    route = HTMXObjects._operation_route(ParamShapes, :result, :GET)
    # The descriptors differ in their fields and their values' types.
    @test length(unique(typeof.(route.params))) > 1
    runtime = HTMXObjects._semantic_runtime_route(ParamShapes(), route)
    @test eltype(runtime.params) === SP
    byname = Dict(p.name => p for p in runtime.params)
    @test issubset([:basis, :dose_mg, :fit, :dose], keys(byname))
    @test haskey(byname[:dose_mg], :help) && byname[:dose_mg].default == 60.0
    @test haskey(byname[:dose], :resets) && !haskey(byname[:fit], :resets)
    @test get(byname[:basis], :domain, nothing) !== nothing
    # A `Records` card draws its fields' controls from the same type.
    field = HTMXObjects._record_field_param(ParamShapes(), ParamShapes, :dose_mg)
    @test field isa SP && haskey(field, :help) && field.kind === :context
    @test HTMXObjects._record_field_param(ParamShapes(), ParamShapes, :dose) isa SP
end
