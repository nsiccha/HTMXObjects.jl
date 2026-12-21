@testitem "only the HTML projection can defer a disclosure body" setup=[HTMXOTestImports] tags=[:unit] begin
    html(x) = repr("text/html", x)
    body = Any[h.p("Model"), " <&> ", private(h.p("SECRET"))]
    eager = SemanticDisclosure("Details", body)
    deferred = SemanticDisclosure("Details", body...; mount=:on_open)
    @test_throws ArgumentError SemanticDisclosure("Details", body; mount=:lazy)
    @test html(eager) == html(SemanticDisclosure("Details", body...; mount=:eager))
    @test html(eager) == html(h.details(h.summary("Details"), body; class="htmxo-semantic-disclosure"))
    @test html(deferred) == html(SemanticDisclosure("Details", body; mount=:on_open))
    @test contains(html(deferred), "<template data-htmxo-disclosure=\"\">&lt;p>Model&lt;/p> &amp;lt;&amp;amp;&amp;gt; ")
    @test !contains(html(deferred), "<p>")
    @test contains(html(link_terms(deferred, Glossary(["Model" => "Definition"]))), "data-htmxo-disclosure")
    for audience in (:public, :private)
        with_audience(audience) do
            for mime in ("text/markdown", "text/plain", "application/vnd.hyperview+xml")
                out = repr(mime, deferred)
                @test out == repr(mime, eager)
                @test contains(out, "Model") && contains(out, "SECRET") == (audience === :private)
            end
        end
    end
    # A cached private rendering still trips the public-answer guard, even
    # if it was cached before the disclosure was rendered.
    rendered = with_audience(() -> html(deferred), :private)
    @test_throws PrivateContentEscaped HTMXObjects._check_public(rendered, "a recording")
    cached = with_audience(() -> Raw(html(private(h.p("SECRET")))), :private)
    wrapped = SemanticDisclosure("Cached", cached; mount=:on_open)
    @test_throws PrivateContentEscaped HTMXObjects._check_public(html(wrapped), "an export")
end

@testitem "static exports filter and rewrite before deferring a disclosure" setup=[HTMXOTestImports] tags=[:unit] begin
    disclose(xs...) = SemanticDisclosure("Details", xs...; mount=:on_open)
    seen = String[]
    target(url) = (push!(seen, url); "local.html")
    exported(x; kwargs...) = repr("text/html", static_transform(h.main(x),
        StaticExport(; controls=:remove, url_map=target, kwargs...)))
    secret = private(h.a("SECRET"; href="/private"))
    button = h.button("Save"; hx_post="/save")
    @test exported(disclose(button)) == "<main></main>"
    @test exported(disclose(disclose(button))) == "<main></main>"
    @test exported(disclose(secret)) == "<main></main>"
    mixed = disclose(button, secret, h.a("Read"; href="/public"))
    out = with_audience(() -> exported(mixed), :private)
    @test seen == ["/public"]
    @test contains(out, "&lt;a href=\"local.html\">Read&lt;/a>")
    @test !contains(out, "SECRET") && !contains(out, "Save") && !contains(out, "/private")
    @test contains(exported(mixed; audience=:private), "SECRET")
    @test seen == ["/public", "/private", "/public"]
end
