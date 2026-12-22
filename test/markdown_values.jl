using TestItemRunner

@testitem "Markdown distinguishes numeric data from page siblings" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: to_markdown_string as md

    @test md(nothing) == ""
    @test md("value") == "value"
    @test md(1.25) == "1.25"
    @test md([1.25, 2.5]) == "[1.25, 2.5]"
    matrix = [1 2; 3 4]
    @test md(matrix) == "[1 2; 3 4]"
    for xs in (Any[1, 2], Any[1 2; 3 4], Float64[], view(matrix, :, 1), 1:3)
        @test md(xs) == string(xs)
    end
    @test md(Any[]) == ""
    @test md(["a", "b"]) == "ab"
    @test md([h.div("a"), h.div("b")]) == "a\n\nb"
    mixed = Any["lead ", h.strong("bold"), " ", 2.5]
    @test md(mixed) == md(h.div(mixed)) == "lead **bold** 2.5"
    @test md(h.div([1.25, 2.5])) == "1.252.5"
    @test md(h.div(matrix)) == "1324"
    @test md(Any[1, h.form(h.input(value="hidden")), 2]) == "12"
    @test md(Any[1, HTMXObjects.private("hidden"), 2]) == "12"
    @test md(Any[h.form("hidden"), nothing]) == ""
    @test md(h.p("Size:", h.select(h.option(42)))) == "Size: 42\n\n"
    choice = h.label(h.input(type="radio", checked=true), h.span(42; class="htmxo-choice-label"))
    @test md(h.fieldset(h.legend("Size:"), choice; data_htmxo_choice_list="")) == "Size: 42\n\n"
    @test md(SemanticFields(data=matrix, text=mixed)) ==
        "- **data:** [1 2; 3 4]\n- **text:** lead **bold** 2.5\n"
end

@testitem "Markdown delegates to the selected value and keeps custom renderers" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: to_markdown_string as md, private

    struct Highlight end
    Base.show(io::IO, ::MIME"text/markdown", ::Highlight) = print(io, "**special**")
    struct Measurements <: AbstractVector{Int} end
    Base.size(::Measurements) = (2,)
    Base.getindex(::Measurements, i::Int) = i
    Base.show(io::IO, ::MIME"text/markdown", ::Measurements) = print(io, "1 to 2")
    struct Broken end
    Base.show(::IO, ::MIME"text/markdown", ::Broken) = error("renderer failed")
    @test md(Highlight()) == "**special**"
    @test md(Any[Highlight(), "!!"]) == "**special**!!"
    @test md(Measurements()) == "1 to 2"
    @test_throws "renderer failed" md(Broken())
    @test_throws "renderer failed" md(Any["lead ", Broken()])

    @test repr("text/markdown", report_view("body", "paper")) == "body"
    @test repr("text/markdown", private("secret"; public="safe")) == "safe"
    @test repr("text/markdown", private("secret")) == ""
    @test repr("text/markdown", HTMXObjects._TabsetPart(h.span(), 2.5)) == "2.5"
    @test HTMXObjects._relative_label("A") == "A"
    @test HTMXObjects._relative_label(ColumnSpec("A")) == "A"
    @test HTMXObjects._relative_label(h.strong("A")) == "**A**"

    paper = private([1 2; 3 4]; public=[5, 6])
    value = report_view(Any["screen", h.form("hidden")], paper)
    @test md(value) == "screen"
    @test md(value; report=true) == "[5, 6]"
    marked = md(value; report=true, audience=:private)
    @test contains(marked, "not public") && contains(marked, "[1 2; 3 4]")
    @test md(private([1, 2]; mark=false); audience=:private) == "[1, 2]"
    @test md(private(Broken(); public=Highlight())) == "**special**"
    @test md(report_view(Broken(), Highlight()); report=true) == "**special**"
end

@testitem "Markdown records ordinary top-level and nested responses for the public" tags=[:unit] begin
    using HTMXObjects, HTTP
    import HTMXObjects as O

    for page_chain in (Any[(;)], Any[])
        mktempdir() do record_dir
            function recorded(name, value)
                path = "/" * name
                req = HTTP.Request("GET", path, ["Accept" => "text/markdown"])
                response = O.with_audience(:private) do
                    O._resolve_response(page_chain, req, value; record_dir, save_path=path)
                end
                @test response.status == 200
                body = String(O._response_bytes(response))
                saved = read(joinpath(record_dir, "md", name * ".md"), String)
                body, saved
            end
            @test recorded("hello", "hello") == ("hello", "hello")
            @test recorded("data", [1 2; 3 4]) == ("[1 2; 3 4]", "[1 2; 3 4]")
            mixed = Any["lead ", O.private("secret"; public="safe", mark=false), h.form("hidden")]
            @test recorded("mixed", mixed) == ("lead secret", "lead safe")
        end
    end
end

# An `?error` read is saved under the page's own path. An included object's
# route used to save the filtered answer there, or nothing without errors.
@testitem "an ?error read records the whole page, at the root and in an include" tags=[:unit] begin
    using HTMXObjects, HTTP

    @htmx struct ErrorRecordingApp
        __page__(content) = h.main(content)
        @get top() = h.p("whole top page")
        @include part = begin
            @get nested() = h.p("whole nested page")
        end
    end
    mktempdir() do record_dir
        route!(ErrorRecordingApp(); record_dir)
        for (path, text) in ("/top" => "whole top page", "/part/nested" => "whole nested page")
            response = dispatch(:GET, path * "?error")
            @test String(HTMXObjects._response_bytes(response)) == "(no errors)"
            saved = read(joinpath(record_dir, lstrip(path, '/') * ".html"), String)
            @test contains(saved, "<main>") && contains(saved, text)
        end
    end
end
