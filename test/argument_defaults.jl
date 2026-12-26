using TestItemRunner

@testitem "a computed navigation depth stays live without defining methods on each visit" setup=[HTMXOTestFixtures] tags=[:unit] begin
    using HTMXObjects
    const levels = Ref(2)
    @htmx struct ComputedDepth
        @include grandchild = NavDepthGrandchild()
        __page__(content; navigation=nothing, navigation_depth::Int=count(i -> i <= levels[], 1:3)) =
            h.div("children=" * string(length(only(navigation.descendants).children)), content)
        @get index() = "ready"
    end

    # Keep both reads in one function. A new method anywhere would invalidate
    # the shared descriptor even though this type has not changed.
    function inspect_depth()
        app = ComputedDepth()
        index = HTMXObjects._shared_property_index(ComputedDepth)
        world = Base.get_world_counter()
        first_depth = HTMXObjects._page_navigation_depth(app)
        levels[] = 1
        next_depth = HTMXObjects._page_navigation_depth(app)
        same_world = Base.get_world_counter() == world
        same_index = HTMXObjects._shared_property_index(ComputedDepth) === index
        (first_depth, next_depth, same_world, same_index)
    end
    @test inspect_depth() == (2, 1, true, true)
    route!(ComputedDepth(); operation_policy=:blocking)
    @test contains(String(dispatch(:GET, "/").body), "children=0")
    levels[] = 2
    @test contains(String(dispatch(:GET, "/").body), "children=1")
end

# A form shows each argument's default. One that is an expression was not
# evaluated: a choice showed nothing ticked, a constant's name stood in the
# field, and the form then submitted that instead of the default.
@testmodule ArgumentDefaultFixtures begin
using HTMXObjects
export ArgumentDefaultApp, DependentArgumentApp, control, ticked

const DEFAULT_LIMIT = 40

@htmx struct ArgumentDefaultApp
    sizes = [3, 5]
    @options(states) = ["a", "b", "c"]
    @options(none) = ["a", "b", "c"]
    @options(size) = sizes
    @get choices(; states::Vector{String}=["a", "c"], none::Vector{String}=String[],
                 size::Int=last(sizes)) =
        string(join(states, "+"), "|", join(none, "+"), "|", size)
    @get fields(; limit::Int=DEFAULT_LIMIT, rows::Int=first(sizes), kind::Symbol=Symbol(""),
                mode::Symbol=:fast, note=nothing, gap=missing) =
        string(limit, "|", rows, "|", kind, "|", mode, "|", note, "|", gap)
    # Only the route's call binds another argument.
    @get chained(; from::Int=1, upto::Int=from + 1) = string(from, "|", upto)
    @post save(; states::Vector{String}=["b"]) = join(states, "+")
end

@htmx struct DependentArgumentApp
    "Rows"
    @param n::Int = 2
    double = 2n
    @get table(; upto::Int=double + 1) = h.p(string(n, "|", upto))
    @get other() = h.p(n)
    @get index() = semantic_app(__self__; presentation=:tabs, select=entry -> entry.name !== :index)
end

# The attributes of the inputs `name` in `html`.
control(html, name) = [m.match for m in eachmatch(Regex("<input[^>]* name=\"$name\"[^>]*>"), html)]
ticked(html, name) = [match(r" value=\"([^\"]*)\"", tag)[1] for tag in control(html, name)
                      if contains(tag, "checked=\"true\"")]
end

@testitem "a form shows an argument's evaluated default and leaves it to the route" setup=[ArgumentDefaultFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects

    app = ArgumentDefaultApp()
    form(name; kwargs...) = repr("text/html", operation_form(app, name; kwargs...))
    follows(html, name) = all(contains("data-htmxo-follows"), control(html, name))

    for radio_max in (8, 1)
        choices = form(:choices; radio_max)
        @test ticked(choices, "states") == ["a", "c"]
        @test isempty(ticked(choices, "none"))
        @test ticked(choices, "size") == ["5"]
        @test all(name -> follows(choices, name), ("states", "none", "size"))
    end
    @test ticked(form(:save; verb=:POST), "states") == ["b"]

    fields = form(:fields)
    value(html, name) = (m = match(r" value=\"([^\"]*)\"", only(control(html, name)));
                         m === nothing ? "" : m[1])
    @test value(fields, "limit") == "40"
    @test value(fields, "rows") == "3"
    @test value(fields, "kind") == ""
    @test value(fields, "note") == "" && value(fields, "gap") == ""
    @test all(name -> follows(fields, name), ("limit", "rows", "kind", "note", "gap"))
    # A literal is an ordinary value.
    @test value(fields, "mode") == "fast" && !follows(fields, "mode")

    # A given value is no default.
    given = form(:choices; values=(; states=["b"]))
    @test ticked(given, "states") == ["b"] && !follows(given, "states")

    # What only the call can evaluate stays blank, and the route applies it.
    chained = form(:chained)
    @test value(chained, "from") == "1" && value(chained, "upto") == ""
    @test follows(chained, "upto")

    # What the form leaves out, the route's own default supplies.
    route!(app; operation_policy=:blocking)
    answer(url) = String(dispatch(:GET, url).body)
    @test answer("/choices") == "a+c||5"
    @test answer("/fields") == "40|3||fast|nothing|missing"
    @test answer("/chained?from=4") == "4|5"
end

@testitem "an argument's default that reads an input is drawn again when that input changes" setup=[ArgumentDefaultFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects

    route!(DependentArgumentApp(); operation_policy=:blocking)
    page(url) = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    @test contains(only(control(page("/"), "upto")), " value=\"5\"")
    drawn = page("/?n=4")
    @test contains(only(control(drawn, "upto")), " value=\"9\"")
    refresh = match(r"hx-get=\"([^\"]*__htmxo_form=[^\"]*)\"", drawn)
    @test refresh !== nothing
    if refresh !== nothing
        again = page(replace(refresh[1], "&amp;" => "&") * "&n=10")
        @test contains(only(control(again, "upto")), " value=\"21\"")
        @test contains(only(control(again, "upto")), "data-htmxo-follows")
        # A value the reader entered stays.
        kept = page(replace(refresh[1], "&amp;" => "&") * "&n=10&upto=7")
        @test contains(only(control(kept, "upto")), " value=\"7\"")
        @test !contains(only(control(kept, "upto")), "data-htmxo-follows")
    end
end

@testitem "a page's address names an argument that otherwise follows its default" setup=[ArgumentDefaultFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects

    @htmx struct AddressedArguments
        @options(states) = ["a", "b", "c"]
        sizes = [5, 6]
        @options(size) = sizes
        @get chosen(; states::Vector{String}=["a", "c"], size::Int=first(sizes)) =
            h.p(join(states, "+"), size)
        @get other() = h.p("other")
        @get index() = semantic_app(__self__; presentation=:tabs,
                                    select=entry -> entry.name !== :index)
    end
    route!(AddressedArguments(); operation_policy=:blocking)
    page(url) = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    bare = page("/")
    @test ticked(bare, "states") == ["a", "c"]
    @test all(contains("data-htmxo-follows"), control(bare, "states"))
    addressed = page("/?states=b")
    @test ticked(addressed, "states") == ["b"]
    @test !any(contains("data-htmxo-follows"), control(addressed, "states"))
    # A size that is not offered any more is replaced by the default, which the
    # control then follows again.
    for (address, shown, follows) in (("/?size=6", "6", false), ("/?size=9", "5", true))
        sized = page(address)
        @test ticked(sized, "size") == [shown]
        @test any(contains("data-htmxo-follows"), control(sized, "size")) == follows
    end
end
