using TestItemRunner

# A request names its route's keywords by the query parameters it sends. Below
# the parser those names typed the whole call (runtime job, memo key,
# DynamicObjects' memo machinery), so each new set of parameters compiled that
# chain again: 15 statements, about a second, on its first request (snag
# `route-dispatch-c-21cbba86`). A request now fills in the keywords it omits
# whose default needs no instance, and a route sees one keyword set.
@testmodule RouteKeywordFillFixtures begin
using HTMXObjects
export KeywordFillApp, SEARCH_RUNS, FILL_DEFAULT_LIMIT
export KeywordBindingApp, SENTINEL_RUNS

const SEARCH_RUNS = Ref(0)
const FILL_DEFAULT_LIMIT = 50
FILL_NONCONST_COUNT = 7

@htmx struct KeywordFillApp
    shared = "from the property"
    @get search(; q::String="", limit::Int=FILL_DEFAULT_LIMIT, kind::Symbol=:all,
                exact::Bool=false) =
        (SEARCH_RUNS[] += 1; string(q, "|", limit, "|", kind, "|", exact))
    # Defaults only the route's own call can evaluate: a property (`shared`),
    # a global that is not a constant, a fresh mutable value, and another
    # keyword (`first`, which is also `Base.first`).
    @get kept(; echo::String=shared, count::Int=FILL_NONCONST_COUNT,
              tags::Vector{String}=String[], first::String="a",
              second::String=first) =
        string(echo, "|", count, "|", tags, "|", first, "|", second)
end

const SENTINEL_RUNS = Ref(0)
@htmx struct KeywordBindingApp
    @get from_missing(; missing::String="NA", label=missing) =
        h.p(string(missing, "|", label))
    @get from_nothing(; nothing::String="NA", label=nothing) =
        h.p(string(nothing, "|", label))
    @options label = ("custom",)
    @get typed_missing(; missing::String="NA", label::String=missing) =
        h.p(string(missing, "|", label))
    @get typed_nothing(; nothing::String="NA", label::String=nothing) =
        h.p(string(nothing, "|", label))
    @get sentinels(; a=missing, b=nothing) =
        (SENTINEL_RUNS[] += 1; string(a, "|", b))
end
end

@testitem "missing and nothing in a route default can name an earlier argument" setup=[RouteKeywordFillFixtures] tags=[:unit] begin
    using HTMXObjects
    route!(KeywordBindingApp(); operation_policy=:blocking)
    function fragment(url)
        r = dispatch(:GET, url; headers=["HX-Request" => "true"])
        @test r.status == 200
        # A handler type error also returns 200 with an error fragment.
        String(r.body)
    end
    for source in ("missing", "nothing"), prefix in ("from", "typed")
        path = "/$(prefix)_$source"
        @test fragment(path) == "<p>NA|NA</p>"
        @test fragment("$path?$source=absent") == "<p>absent|absent</p>"
        @test fragment("$path?label=custom&$source=absent") == "<p>absent|custom</p>"
    end
    # Only a submitted label is checked against the declared options.
    @test dispatch(:GET, "/typed_missing?label=absent").status == 400
    @test fragment("/sentinels") == "missing|nothing"
    @test fragment("/sentinels?a=x&b=y") == "x|y"
end

@testitem "genuine missing and nothing defaults share the explicit call's memo entry" setup=[RouteKeywordFillFixtures] tags=[:unit] begin
    using HTMXObjects, HTTP
    app = KeywordBindingApp()
    target = (context=nothing, root=app, leaf=app)
    verb = Verb{:GET}()
    SENTINEL_RUNS[] = 0
    result = HTMXObjects._run_operation(target, KeywordBindingApp, :sentinels, verb,
        HTTP.Request("GET", "/sentinels"), 0, 0; operation_policy=OperationPolicy(:blocking))
    @test isempty(result.kw_pairs)
    @test result.value == "missing|nothing"
    # Query strings cannot send the two singleton values directly.
    @test app.sentinels(verb; a=missing, b=nothing) == result.value
    @test SENTINEL_RUNS[] == 1
end

@testitem "a request that omits a keyword and one that sends its default share one computation" setup=[RouteKeywordFillFixtures] tags=[:unit] begin
    using HTMXObjects, HTTP
    using HTMXObjects: _run_operation
    # One instance answers every request, so its route cache is shared.
    app = KeywordFillApp()
    target = (context=nothing, root=app, leaf=app)
    answer(url) = _run_operation(target, KeywordFillApp, :search, Verb{:GET}(),
                              HTTP.Request("GET", url), 0, 0;
                              operation_policy=OperationPolicy(:blocking)).value
    SEARCH_RUNS[] = 0
    @test answer("/search?q=x") == "x|50|all|false"
    @test answer("/search?q=x&limit=50") == "x|50|all|false"
    @test answer("/search?q=x&kind=all&exact=false") == "x|50|all|false"
    @test SEARCH_RUNS[] == 1
    @test answer("/search?q=x&limit=5") == "x|5|all|false"
    @test SEARCH_RUNS[] == 2
end

@testitem "every set of query parameters reaches a route as one keyword set" setup=[RouteKeywordFillFixtures] tags=[:unit] begin
    using HTMXObjects
    using HTMXObjects: _route_call_pairs, _route_keyword_fills, _KwLiteral, _KwGlobal
    app = KeywordFillApp()
    fills = _route_keyword_fills(KeywordFillApp, Val(:search), Verb{:GET}())
    @test first.(fills) == (:q, :limit, :kind, :exact)
    @test fills[1][2] == _KwLiteral("") && fills[3][2] == _KwLiteral(:all)
    @test fills[2][2] isa _KwGlobal && fills[2][2].name === :FILL_DEFAULT_LIMIT
    sent = [Pair{Symbol,Any}[], Pair{Symbol,Any}[:q => "x"],
            Pair{Symbol,Any}[:limit => 5, :exact => true],
            Pair{Symbol,Any}[:q => "y", :kind => :some]]
    calls = [NamedTuple(_route_call_pairs(app, KeywordFillApp, :search, Verb{:GET}(), s))
             for s in sent]
    @test allequal(typeof.(calls))
    search = only(select_routes(KeywordFillApp; names=:search))
    @test HTMXObjects._route_keyword_type(KeywordFillApp, search) === typeof(first(calls))
    @test calls[1] == (q="", limit=50, kind=:all, exact=false)
    @test calls[3] == (q="", limit=5, kind=:all, exact=true)
end

@testitem "defaults that read the instance, another keyword or a fresh value are left to the route" setup=[RouteKeywordFillFixtures] tags=[:unit] begin
    using HTMXObjects
    using HTMXObjects: _route_call_pairs, _route_keyword_fills, _KwLiteral, _KwGlobal
    fills = Dict(_route_keyword_fills(KeywordFillApp, Val(:kept), Verb{:GET}()))
    # `shared` and `FILL_NONCONST_COUNT` name globals the request side checks
    # when it fills: a property of the struct, and a global that is not constant.
    @test fills[:echo] isa _KwGlobal && fills[:count] isa _KwGlobal
    @test fills[:tags] === nothing && fills[:second] === nothing
    @test fills[:first] == _KwLiteral("a")
    app = KeywordFillApp()
    kept = only(select_routes(KeywordFillApp; names=:kept))
    @test HTMXObjects._route_keyword_type(KeywordFillApp, kept) === typeof((; first="a"))
    @test _route_call_pairs(app, KeywordFillApp, :kept, Verb{:GET}(), Pair{Symbol,Any}[]) ==
          Pair{Symbol,Any}[:first => "a"]
    route!(app)
    get_body(url) = (r = dispatch(:GET, url); @test r.status == 200; String(r.body))
    @test get_body("/kept") == "from the property|7|String[]|a|a"
    @test get_body("/kept?first=z") == "from the property|7|String[]|z|z"
    @test get_body("/kept?echo=e&count=3&tags=t&second=s") == "e|3|[\"t\"]|a|s"
    # A default naming a type parameter of its struct reads the parameter.
    @test HTMXObjects._struct_type_params(:(struct Foo{K, T<:Real} end)) == [:K, :T]
end

@testitem "submitted keywords keep declaration order across gaps and precede the sorted splat" tags=[:unit] begin
    using HTMXObjects, HTTP
    using HTMXObjects: _route_call_pairs, _run_operation

    @htmx struct MixedKeywords
        @get mixed(; a::Int=1, b::Int=a, c::Int, d::Int=c, e::Int=5, fields...) =
            (a, b, c, d, e, Tuple(keys(fields)))
    end

    app = MixedKeywords()
    verb = Verb{:GET}()
    target = (context=nothing, root=app, leaf=app)
    function check(query, submitted, called, expected)
        op = _run_operation(target, MixedKeywords, :mixed, verb,
            HTTP.Request("GET", "/mixed?$query"), 0, 0; operation_policy=OperationPolicy(:blocking))
        @test _route_call_pairs(app, MixedKeywords, :mixed, verb, op.kw_pairs) == called
        @test op.kw_pairs == submitted
        @test op.value == expected
    end
    check("c=3", [:c=>3], [:a=>1, :c=>3, :e=>5], (1, 1, 3, 3, 5, ()))
    check("z=last&d=4&c=3&x=first&a=8",
          [:a=>8, :c=>3, :d=>4, :x=>"first", :z=>"last"],
          [:a=>8, :c=>3, :d=>4, :e=>5, :x=>"first", :z=>"last"],
          (8, 8, 3, 4, 5, (:x, :z)))
end
