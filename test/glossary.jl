using TestItemRunner


@testmodule GlossaryFixture begin
    using HTMXObjects
    import HTMXObjects: h
    const G = Glossary([
        GlossaryTerm("Registerzelle", "Ein Bezirk × Abschnitt mit einem Wert im Unternehmensregister.";
                     forms=["Registerzellen"]),
        GlossaryTerm("Modell vor Benchmarking", "Die Erwartung des Modells, bevor die Registerwerte die Zellen anpassen.";
                     forms=["Modells vor dem Benchmarking"]),
        "Modell" => "Die Deklaration, die die Schätzung erzeugt.",
        "R̂" => "Der Konvergenzwert der Ketten.",
        "posterior" => "The distribution after seeing the data.",
    ]; href="/glossar", title="Glossar")
    html(x) = repr("text/html", x)
    links(s) = count("class=\"htmxo-term\"", s)
    hrefs(s) = [m.captures[1] for m in eachmatch(r"<a href=\"([^\"]*)\" aria-describedby", s)]
end

@testitem "a glossary declares terms, forms and addresses" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    G = GlossaryFixture.G
    @test [t.term for t in G.terms] == ["Modell", "Modell vor Benchmarking", "posterior", "R̂", "Registerzelle"]
    @test Dict(t.term => t.id for t in G.terms) == Dict("Registerzelle" => "registerzelle", "Modell" => "modell",
        "Modell vor Benchmarking" => "modell-vor-benchmarking", "R̂" => "r", "posterior" => "posterior")
    @test GlossaryTerm("Größe", "x").id == "groesse"
    @test GlossaryTerm("95-%-Intervall", "x").id == "95-intervall"
    @test GlossaryTerm("x  y\n z", " d ").term == "x y z"
    @test_throws ArgumentError GlossaryTerm(" ", "d")
    @test_throws ArgumentError GlossaryTerm("a", "  ")
    @test_throws ArgumentError GlossaryTerm("a", "d"; id="has space")
    @test_throws ArgumentError GlossaryTerm("∑", "d")          # no id can be built
    @test GlossaryTerm("∑", "d"; id="sum").id == "sum"
    @test_throws ArgumentError Glossary(GlossaryTerm[])
    @test_throws ArgumentError Glossary(["Zelle" => "a", GlossaryTerm("Zelle!", "b")])     # one id
    @test_throws ArgumentError Glossary([GlossaryTerm("A", "a"; forms=["X"]), GlossaryTerm("B", "b"; forms=["X"])])
    @test_throws ArgumentError Glossary(["a" => "b"]; title=" ")
end

@testitem "the first use of a term in each section links, with its definition" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h
    (; G, html, links, hrefs) = GlossaryFixture

    page = h.article(
        h.h2("Daten"),
        h.p("Die Registerzellen und jede Registerzelle danach."),
        h.p("Noch eine Registerzelle, und Registerzellenwerte sind kein Begriff."),
        h.h2("Modell"),
        h.p("Die Registerzelle im zweiten Abschnitt, das Modell vor\n   Benchmarking und das Modell."),
        h.p("Posterior heißt posterior, R̂ ist der Konvergenzwert."))
    out = html(link_terms(page, G))
    @test links(out) == 6
    @test hrefs(out) == ["/glossar#term-registerzelle", "/glossar#term-registerzelle",
                         "/glossar#term-modell-vor-benchmarking", "/glossar#term-modell",
                         "/glossar#term-posterior", "/glossar#term-r"]
    # The link keeps the text as written; the phrase wins over the term it holds.
    @test contains(out, ">Registerzellen</a>")
    @test contains(out, ">Modell vor\n   Benchmarking</a>")
    @test contains(out, ">Posterior</a>")
    @test !contains(out, ">Registerzellenwerte")
    # The definition is the link's description, in a tooltip beside it.
    for m in eachmatch(r"aria-describedby=\"([^\"]+)\"", out)
        @test count("id=\"$(m.captures[1])\"", out) == 1
    end
    @test occursin(r"class=\"htmxo-term-def\"><span id=\"[^\"]+\" role=\"tooltip\">Ein Bezirk × Abschnitt", out)
    # The box also holds a link to the entry, for a tap (which pins the box
    # instead of following the term's link); it is not part of the description.
    @test contains(out, "</span><a href=\"/glossar#term-registerzelle\" class=\"htmxo-term-more\" tabindex=\"-1\">Glossar →</a></span>")
    # The value given is left as it was (inputs are read-only).
    @test links(html(page)) == 0

    # Each table, figure, caption and disclosure is read on its own.
    scoped = html(link_terms(h.section(
        h.p("Registerzelle im Text."),
        h.table(h.tbody(h.tr(h.td("Registerzelle"), h.td("Registerzelle")))),
        h.figure(h.figcaption("Registerzelle in der Legende")),
        h.details(h.summary("Registerzelle"), h.p("Registerzelle innen")),
        h.p("Registerzelle nach der Tabelle.")), G))
    @test links(scoped) == 4

    # Labels, code, links, controls and marked text stay as they are.
    for skipped in (h.h3("Registerzelle"), h.a("Registerzelle"; href="/x"), h.code("Registerzelle"),
                    h.pre("Registerzelle"), h.button("Registerzelle"), h.label("Registerzelle"),
                    h.table(h.thead(h.tr(h.th("Registerzelle")))), h.th("Registerzelle"),
                    h.p("Registerzelle"; data_htmxo_no_terms=""), h.script("Registerzelle"),
                    h.span("Registerzelle"; class="htmxo-math", data_htmxo_math="inline"))
        @test links(html(link_terms(skipped, G))) == 0
    end
    unchanged = h.div(h.p("nichts"))
    @test link_terms(unchanged, G) === unchanged

    # A header that is a term explains its column instead: `title` and ⓘ.
    header = html(link_terms(render_table([(Registerzelle="a", Wert=1)]; sortable=false), G))
    @test contains(header, "<th><span title=\"Ein Bezirk × Abschnitt mit einem Wert im Unternehmensregister.\">Registerzelle</span>" *
        "<span class=\"htmxo-term htmxo-column-help\"")
    @test links(header) == 0
    own = html(link_terms(h.table(h.thead(h.tr(h.th("Registerzelle"; title="eigene")))), G))
    @test !contains(own, "Ein Bezirk") && !contains(own, "htmxo-column-help")
end

@testitem "term links in Markdown, semantic containers and prose" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    (; G, html, links) = GlossaryFixture

    md = to_markdown_string(link_terms(h.p("Die Registerzellen des Modells."), G))
    @test strip(md) == "Die [Registerzellen](/glossar#term-registerzelle) des Modells."

    section = link_terms(SemanticSection("Registerzelle", "Jede Registerzelle zählt.",
        SemanticCard("Karte", "Eine Registerzelle in der Karte."), h.p("Registerzelle")), G)
    shtml = html(section)
    @test links(shtml) == 2          # the section's own run, and the card's
    @test contains(shtml, "<h2>Registerzelle</h2>")
    smd = to_markdown_string(section)
    @test contains(smd, "## Registerzelle")
    @test contains(smd, "Jede [Registerzelle](/glossar#term-registerzelle) zählt.")
    @test contains(smd, "Eine [Registerzelle](/glossar#term-registerzelle) in der Karte.")
    @test !contains(smd, "Ein Bezirk")   # the tooltip is HTML only

    prose = SemanticProse("Die *Registerzellen* und `Registerzelle` im Code, mit \$x_1\$.")
    linked = link_terms(prose, G)
    @test links(html(linked)) == 1
    @test contains(html(linked), "data-htmxo-math")
    pmd = strip(to_markdown_string(linked))
    @test contains(pmd, "*[Registerzellen](/glossar#term-registerzelle)*")
    @test contains(pmd, "`Registerzelle`")
    @test contains(pmd, "\$x_1\$")
    plain = SemanticProse("Nichts zu verlinken.")
    @test link_terms(plain, G) === plain
    # What the source escaped stays escaped in the linked prose's Markdown.
    escaped = strip(to_markdown_string(link_terms(SemanticProse(raw"Kosten \$5, \*kein\* Stern, je Registerzelle."), G)))
    @test escaped == raw"Kosten \$5, \*kein\* Stern, je [Registerzelle](/glossar#term-registerzelle)."

    # A term the matcher cannot see; without a glossary it is its text.
    use = h.p("Die ", term("Registerzellen-Summe"; of="Registerzelle"), " und ", term("R̂"), ".")
    uhtml = html(link_terms(use, G))
    @test links(uhtml) == 2
    @test contains(uhtml, ">Registerzellen-Summe</a>")
    @test html(use) == "<p>Die <span>Registerzellen-Summe</span> und <span>R̂</span>.</p>"
    @test strip(to_markdown_string(use)) == "Die Registerzellen-Summe und R̂."
    @test_throws ArgumentError link_terms(h.p(term("Zelle")), G)
    @test links(html(link_terms(h.p(term("x"; of="registerzelle")), G))) == 1   # by id

    # Each detail of a master/detail table is opened on its own.
    rows = [(id="a", name="Zeile a"), (id="b", name="Zeile b")]
    mdt = link_terms(master_detail_table(["Name"], rows; key=r -> r.id, master=r -> (h.td(r.name),),
                                         detail=r -> h.p("Registerzelle in ", r.id)), G)
    @test links(html(mdt)) == 2
    @test count("[Registerzelle](/glossar#term-registerzelle) in", to_markdown_string(mdt)) == 2

    # Each tab is read on its own, in HTML and in Markdown.
    tabs = link_terms(h.div(h.p("Registerzelle vorab."),
        tabset("Eins" => h.p("Registerzelle eins"), "Zwei" => h.p("Registerzelle zwei"), "Registerzelle" => "/glossary-lazy-tab")), G)
    @test links(html(tabs)) == 3
    tmd = to_markdown_string(tabs)
    @test contains(tmd, "**Eins**") && contains(tmd, "[Registerzelle](/glossar#term-registerzelle) eins")
    @test contains(tmd, "[Registerzelle](/glossar#term-registerzelle) zwei")
    @test contains(tmd, "**[Registerzelle](/glossary-lazy-tab)**")   # a lazy tab's own link stays

    # Private content is linked as each reader sees it.
    p = link_terms(h.div(private(h.p("Registerzelle privat"); public=h.p("Registerzelle öffentlich")),
                         h.p("Registerzelle danach")), G)
    @test links(with_audience(() -> repr("text/html", p), :private)) == 1
    @test links(with_audience(() -> repr("text/html", p), :public)) == 1
end

@testitem "card-local glossary boundaries survive nesting and an outer glossary" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    (; html, links, hrefs) = GlossaryFixture
    alpha = Glossary(["Model" => "Alpha definition."]; href="/alpha/glossary")
    beta = Glossary(["Model" => "Beta definition."]; href="/beta/glossary")
    page_glossary = Glossary(["Model" => "Page definition.", "Extra" => "Page-only definition."];
                            href="/page/glossary")
    original = h.p("Model, Model. Extra.")
    original_html = html(original)
    linked = link_terms(original, beta)
    # A one-pass transform alone does not reserve the remaining text's glossary.
    unbounded = link_terms(linked, page_glossary)
    @test hrefs(html(unbounded)) == ["/beta/glossary#term-model",
                                    "/page/glossary#term-model", "/page/glossary#term-extra"]

    inner = h.article(linked; data_htmxo_no_terms="")
    outer = h.article(link_terms(h.div(h.p("Model, Model. Extra."), inner), alpha);
                      data_htmxo_no_terms="")
    # An inner card with no matches still reserves its text against the parent.
    unmatched = h.article(link_terms(h.p("Extra."), alpha); data_htmxo_no_terms="")
    page = link_terms(h.main(outer, unmatched, h.p("Model outside.")), page_glossary)
    rendered = html(page)
    @test hrefs(rendered) == ["/alpha/glossary#term-model", "/beta/glossary#term-model",
                              "/page/glossary#term-model"]
    @test links(rendered) == 3
    @test contains(rendered, "Alpha definition.") && contains(rendered, "Beta definition.")
    @test !contains(rendered, "Page-only definition.")
    for m in eachmatch(r"aria-describedby=\"([^\"]+)\"", rendered)
        @test count("id=\"$(m.captures[1])\"", rendered) == 1
    end
    md = to_markdown_string(page)
    for who in ("alpha", "beta", "page")
        @test count("[Model](/$who/glossary#term-model)", md) == 1
    end
    @test !contains(md, "[Extra]")
    @test !contains(md, "definition.")
    @test html(link_terms(page, page_glossary)) == rendered
    @test to_markdown_string(link_terms(page, page_glossary)) == md
    @test html(original) == original_html
    @test links(html(link_terms(h.p("Model"; data_htmxo_no_terms=""), alpha))) == 0
    @test link_terms("Model", alpha) == "Model"

    # Linked content keeps the definition it was built from; rebuild on correction.
    corrected = Glossary(["Model" => "Corrected definition."]; href="/beta/glossary")
    @test contains(html(inner), "Beta definition.")
    @test contains(html(link_terms(original, corrected)), "Corrected definition.")
end

@testitem "used glossary entries share matching semantics across prose and labels" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, Raw
    G = GlossaryFixture.G
    ids(value, g=G; kwargs...) = getproperty.(glossary_terms(value, g; kwargs...), :id)
    text = "Modell vor\n Benchmarking, Registerzellen, Posterior, R̂; Registerzellenwerte."
    @test ids(text) == ["modell-vor-benchmarking", "posterior", "r", "registerzelle"]
    @test ids("Modell vor Benchmarking") == ["modell-vor-benchmarking"]
    @test ids("POSTERIOR") == []
    @test ids(term("an unlisted inflection"; of="registerzelle")) == ["registerzelle"]
    @test_throws ArgumentError ids(term("missing"))
    for node in (h.h2(text), h.code(text), h.pre(text), h.button(text), h.label(text),
                 h.a(text; href="/elsewhere"), h.select(h.option(text)), h.textarea(text), h.th(text))
        @test ids(node) == ids(text)
        @test GlossaryFixture.links(GlossaryFixture.html(link_terms(node, G))) == 0
    end
    @test ids(h.p("Nothing"; title="Modell", data_label="Registerzelle")) == []
    for node in (h.script(text), h.style(text), h.template(text), h.svg(text),
                 h.span(text; data_htmxo_math="inline"), h.div(h.p(text); data_htmxo_no_terms=""),
                 Raw("<p>Modell</p>"), glossary_section(G))
        @test ids(node) == []
    end
    markdown = render_markdown("## Registerzelle\n\n`Modell`\n\n```julia\nposterior\n```\n\n[label](/R̂)")
    @test ids(markdown) == ["modell", "posterior", "registerzelle"]
    @test ids(SemanticCard("Registerzelle", SemanticSection("Modell", SemanticCode("julia", "posterior")))) ==
        ["modell", "posterior", "registerzelle"]
    @test ids(hx_response(h.p("Modell"))) == ["modell"]
    @test ids((h.p("Modell"), h.p("Modell"), h.p("R̂") => "Registerzelle")) == ["modell", "r"]

    g = Glossary(["Model" => "A definition mentioning Extra.", "Extra" => "Another definition."]; href="/outer")
    linked = link_terms(h.p(term("other spelling"; of="model")), g)
    @test ids(linked, g) == ["model"] # Neither tooltip text nor its title is content.
    inner_g = Glossary(["Model" => "A different card's meaning."]; href="/inner")
    inner = h.article(link_terms(h.p("Model Extra Model"), inner_g); data_htmxo_no_terms="")
    @test ids(inner, g) == []
    @test ids(h.article(h.h2("Extra"), inner), g) == ["extra"]
    @test ids(link_terms(h.p("Model"), inner_g), g) == []
    # Explicit stable IDs keep different spellings with the same slug distinct.
    stable = Glossary([GlossaryTerm("R-hat", "One"; id="entry-1"), GlossaryTerm("R hat", "Two"; id="entry-2")])
    @test ids("R-hat R hat", stable) == ["entry-2", "entry-1"]
end

@testitem "used glossary entries respect the reader and deferred private content" tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    g = Glossary(["Public" => "Public definition.", "Fallback" => "Replacement definition.",
                  GlossaryTerm("Secret", "Private definition."; private=true)])
    calls = Ref(0)
    content = private(; public=h.button("Fallback")) do
        calls[] += 1
        @test HTMXObjects._ambient_audience() === :private
        h.section(h.h2("Public"), h.code("Secret"))
    end
    ids(value; kwargs...) = getproperty.(glossary_terms(value, g; kwargs...), :id)
    @test ids(content) == ["fallback"]
    @test calls[] == 0
    @test ids(content; audience=:private) == ["public", "secret"]
    @test calls[] == 1
    @test ids("Secret Public"; audience=:public) == ["public"]
    @test with_audience(() -> ids(content), :private) == ["public", "secret"]
    @test ids(private(() -> error("must not build"))) == []
    @test_throws ArgumentError ids(content; audience=:other)

    for audience in (:public, :private)
        used = glossary_terms(content, g; audience)
        terms_used = h.dl((item for t in used for item in
            (h.dt(term(t.term; of=t.id)), h.dd(t.definition; data_htmxo_no_terms="")))...)
        card = h.article(link_terms((content, terms_used), g); data_htmxo_no_terms="")
        plain = to_markdown_string(card; audience)
        @test occursin(audience === :public ? "Replacement definition." : "Private definition.", plain)
        @test occursin("Private definition.", plain) == (audience === :private)
        @test occursin("Replacement definition.", plain) == (audience === :public)
    end
end

@testitem "glossary link attributes reach every generated entry link" tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    g = Glossary([GlossaryTerm("Model", "A model."; see=["Data"]), "Data" => "Observations."];
                 href="/terms", link_attrs=(data_kb_modal="", class="entry-dialog", data_note="a\"<&"))
    linked = link_terms(h.p("Model"), g)
    html = repr("text/html", linked)
    @test count("data-kb-modal=\"\"", html) == 2
    @test count("data-note=\"a&quot;&lt;&amp;\"", html) == 2
    @test occursin("class=\"htmxo-term-more entry-dialog\"", html)
    @test occursin("tabindex=\"-1\"", html)
    @test occursin("aria-describedby=\"htmxo-term-model-", html)
    @test to_markdown_string(linked) == "[Model](/terms#term-model)\n\n"
    section = repr("text/html", glossary_section(g))
    @test count("data-kb-modal=\"\"", section) == 1
    @test occursin("href=\"/terms#term-data\"", section)
    @test !occursin("data-kb-modal", to_markdown_string(glossary_section(g)))
    @test_throws ArgumentError Glossary(["X" => "Y"]; link_attrs=(href="/wrong",))
    @test_throws ArgumentError Glossary(["X" => "Y"]; link_attrs=(aria_describedby="wrong",))
    @test_throws ArgumentError Glossary(["X" => "Y"]; link_attrs=(; Symbol("aria-describedby") => "wrong"))
    @test_throws ArgumentError Glossary(["X" => "Y"]; link_attrs=(tabindex="-1",))
    @test_throws ArgumentError Glossary(["X" => "Y"]; link_attrs="bad")

    @htmx struct GlossaryDialogApp
        __glossary__ = Glossary(["Model" => "A model."]; href=__prefix__ * "/terms", link_attrs=(data_kb_modal="",))
        @get glossary_dialog_page() = h.p("Model")
    end
    route!(GlossaryDialogApp())
    body = String(HTMXObjects._message_body_bytes(dispatch(:GET, "/glossary_dialog_page"; headers=["HX-Request" => "true"])))
    @test count("data-kb-modal=\"\"", body) == 2
    plain = String(HTMXObjects._message_body_bytes(dispatch(:GET, "/glossary_dialog_page?plain")))
    @test occursin("[Model](/terms#term-model)", plain)
    @test !occursin("data-kb-modal", plain)
end

@testitem "glossary_section lists every entry at its address" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: to_markdown_string
    (; G, html, links) = GlossaryFixture
    section = glossary_section(G; browse=false, collapsed=false)   # the definition list
    out = html(section)
    @test contains(out, "<h2>Glossar</h2>")
    @test contains(out, "<dt id=\"term-registerzelle\"><dfn>Registerzelle</dfn></dt><dd>Ein Bezirk × Abschnitt")
    @test findfirst("term-modell\"", out).start < findfirst("term-registerzelle", out).start
    @test links(html(link_terms(section, G))) == 0
    md = to_markdown_string(section)
    @test startswith(md, "## Glossar\n\n[**Modell**]{#term-modell} — ")      # one blank line, no empty child
    @test contains(md, "[**Registerzelle**]{#term-registerzelle} — Ein Bezirk × Abschnitt mit einem Wert im Unternehmensregister.")
    @test contains(md, "[**R̂**]{#term-r} — Der Konvergenzwert der Ketten.")
    plain = repr("text/plain", section)
    @test startswith(plain, "Glossar\n\nModell — Die Deklaration, die die Schätzung erzeugt.\n\n")
    @test contains(plain, "Registerzelle — Ein Bezirk × Abschnitt mit einem Wert im Unternehmensregister.")
    @test !contains(plain, "HtmlOnly") && !contains(plain, "Node(") && !contains(plain, "{#term-")
end

@testmodule TopicGlossaryFixture begin
    using HTMXObjects
    import HTMXObjects: h
    const GT = Glossary([
        "Raum" => [
            GlossaryTerm("Teilverkehrszelle", "Die Einheit der Schätzung."; forms=["Teilverkehrszellen", "TVZ"],
                         also=["Verkehrsbezirk" => "so in der Leistungsbeschreibung", "TVZ"], see=["KBA-Gebiet", "bezirk"]),
            GlossaryTerm("KBA-Gebiet", "Eine Ebene über den Teilverkehrszellen."; see=["Teilverkehrszelle"]),
            "Bezirk" => "Einer der 12 Berliner Bezirke."],
        "Sampler" => [
            GlossaryTerm("R̂", "Vergleicht die Ketten."; id="rhat", private=true),
            GlossaryTerm("ESS", "Die effektive Stichprobengröße."; private=true, see=["rhat"])],
        "Ergebnisse" => [
            GlossaryTerm("Schätzwert", "Der Mittelwert der Ziehungen."; also=["Mittelwert"], see=["R̂"]),
            GlossaryTerm("Divergenz", "Ein Schritt, bei dem die Integration versagt."; private=true)],
    ]; href="/glossar", title="Glossar")
    html(x) = repr("text/html", x)
    as(audience, f; lang="de") = HTMXObjects._with_page_lang(() -> with_audience(f, audience), lang)
    links(s) = count("class=\"htmxo-term\"", s)
    at(s, needle) = findfirst(needle, s).start
    # A heading `<tag>` reading `text`, with or without attributes (a deck's topic heading has a class).
    heading(s, tag, text) = occursin(Regex("<$tag(?: [^>]*)?>" * text * "</$tag>"), s)
end

@testitem "a glossary by topic keeps its order, its other names and its related entries" setup=[TopicGlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h
    (; GT, links, html) = TopicGlossaryFixture
    @test first.(GT.topics) == ["Raum", "Sampler", "Ergebnisse"]
    @test [t.term for t in last(GT.topics[1])] == ["Teilverkehrszelle", "KBA-Gebiet", "Bezirk"]   # as written
    @test [t.term for t in GT.terms][1:3] == ["Bezirk", "Divergenz", "ESS"]                         # alphabetically
    entry(id) = HTMXObjects._glossary_by_id(GT, id)
    @test entry("teilverkehrszelle").see == ["kba-gebiet", "bezirk"]       # by term or by id, held by id
    @test entry("schaetzwert").see == ["rhat"]
    @test entry("teilverkehrszelle").also == ["Verkehrsbezirk" => "so in der Leistungsbeschreibung", "TVZ" => ""]
    @test entry("rhat").private && !entry("schaetzwert").private
    # An other name is shown, not matched; a form is matched.
    @test links(html(link_terms(h.p("Der Verkehrsbezirk."), GT))) == 0
    @test links(html(link_terms(h.p("Die TVZ."), GT))) == 1

    @test_throws ArgumentError Glossary(["Raum" => [GlossaryTerm("A", "a"; see=["B"])]])            # undeclared
    @test_throws ArgumentError Glossary([GlossaryTerm("A", "a"; see=["a"])])                       # itself
    @test_throws ArgumentError Glossary(["Raum" => ["A" => "a"], "B" => "b"])                      # partly a topic
    @test_throws ArgumentError Glossary(["Raum" => [], "Daten" => ["A" => "a"]])                   # an empty topic
    @test_throws ArgumentError Glossary(["Raum" => ["A" => "a"], "Raum" => ["B" => "b"]])          # twice
    @test_throws ArgumentError Glossary([" " => ["A" => "a"]])
    @test_throws ArgumentError GlossaryTerm("A", "a"; also=[" "])
    @test_throws ArgumentError GlossaryTerm("A", "a"; also=["B" => " "])
    @test_throws ArgumentError GlossaryTerm("A", "a"; see=[""])
end

@testitem "glossary_section shows topics, other names, related entries and private entries by reader" setup=[TopicGlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: to_markdown_string
    (; GT, html, as, at) = TopicGlossaryFixture
    section = glossary_section(GT; browse=false, collapsed=false)   # the definition list

    inside = as(:private, () -> html(section))
    @test contains(inside, "<h2>Glossar</h2>")
    @test at(inside, "<h3>Raum</h3>") < at(inside, "<h3>Sampler</h3>") < at(inside, "<h3>Ergebnisse</h3>")
    @test at(inside, "term-teilverkehrszelle\"") < at(inside, "term-kba-gebiet\"") < at(inside, "term-bezirk\"")
    @test contains(inside, "<small>Auch: Verkehrsbezirk (so in der Leistungsbeschreibung), TVZ</small>")
    @test contains(inside, "<small>Siehe auch: <a href=\"/glossar#term-kba-gebiet\">KBA-Gebiet</a>, " *
                           "<a href=\"/glossar#term-bezirk\">Bezirk</a></small>")
    # Private entries are there for a private reader, marked in place.
    for id in ("rhat", "ess", "divergenz")
        @test contains(inside, "id=\"term-$id\"")
    end
    @test contains(inside, "<!--htmxo-private-->")
    @test count(r"<dt[^>]*class=\"htmxo-private\"", inside) == 1      # Divergenz; the Sampler topic is marked whole
    @test contains(inside, "<a href=\"/glossar#term-rhat\">R̂</a>")      # Schätzwert's related entry
    english = as(:private, () -> html(section); lang=nothing)
    @test contains(english, "<small>Also: Verkehrsbezirk") && contains(english, "<small>See also: ")

    # A public reader gets none of them: no entry, no topic, no link to one.
    public = as(:public, () -> html(section))
    for gone in ("term-rhat", "term-ess", "term-divergenz", "<h3>Sampler</h3>", "R̂", "htmxo-private")
        @test !contains(public, gone)
    end
    @test contains(public, "<h3>Ergebnisse</h3>") && contains(public, "id=\"term-schaetzwert\"")
    # Schätzwert's only related entry is private: no line of related entries.
    @test contains(public, "<dd>Der Mittelwert der Ziehungen.<small>Auch: Mittelwert</small></dd>")

    md = as(:private, () -> to_markdown_string(section))
    @test contains(md, "## Glossar\n\n### Raum\n\n[**Teilverkehrszelle**]{#term-teilverkehrszelle} — Die Einheit der Schätzung.\\\n" *
                       "*Auch:* Verkehrsbezirk (so in der Leistungsbeschreibung), TVZ\\\n" *
                       "*Siehe auch:* [KBA-Gebiet](/glossar#term-kba-gebiet), [Bezirk](/glossar#term-bezirk)\n\n")
    @test contains(md, "::: {.htmxo-private}")                          # the Sampler topic
    @test contains(md, "*nicht öffentlich:* [**Divergenz**]{#term-divergenz}")
    @test !contains(md, "*nicht öffentlich:* [**R̂**]")                 # marked once, by its topic
    pmd = as(:public, () -> to_markdown_string(section))
    @test !contains(pmd, "Sampler") && !contains(pmd, "term-rhat") && !contains(pmd, "Divergenz")
    @test endswith(pmd, "[**Schätzwert**]{#term-schaetzwert} — Der Mittelwert der Ziehungen.\\\n*Auch:* Mittelwert")

    plain = as(:public, () -> repr("text/plain", section))
    @test contains(plain, "Teilverkehrszelle — Die Einheit der Schätzung.\nAuch: Verkehrsbezirk (so in der Leistungsbeschreibung), TVZ\n" *
                          "Siehe auch: KBA-Gebiet, Bezirk")
    @test !contains(plain, "R̂") && !contains(plain, "{#term-")
end

@testitem "glossary_section's browse form: a deck of cards by topic, behind a bar that names its size" setup=[TopicGlossaryFixture] tags=[:unit] begin
    # Snag `glossary-browse-c6f89f4a` (Portfolio), decision `1qy5toq`: the
    # browse form for every app, collapsed where the glossary sits among other content.
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    (; GT, html, as, at, links, heading) = TopicGlossaryFixture
    section = glossary_section(GT)
    list = glossary_section(GT; browse=false, collapsed=false)

    inside = as(:private, () -> html(section))
    # Collapsed below a page's title: one bar holding the heading and the size.
    @test contains(inside, "<details class=\"htmxo-glossary-disclosure\"><summary><h2>Glossar</h2>" *
                           "<span class=\"htmxo-glossary-size\">7 Begriffe in 3 Themen</span></summary>")
    @test !contains(inside, "<details class=\"htmxo-glossary-disclosure\" open")
    # A deck without the grid/carousel switch, its buttons or an address parameter.
    @test contains(inside, "class=\"htmxo-deck htmxo-glossary-deck\"") && contains(inside, "aria-label=\"Glossar\"")
    # (The deck's own style and script name these classes, so look for the elements.)
    for gone in ("<div class=\"htmxo-deck-views\"", "<div class=\"htmxo-deck-nav\"", "data-htmxo-deck-view-param",
                 "data-htmxo-deck-card-param", "<dl")
        @test !contains(inside, gone)
    end
    @test contains(inside, "placeholder=\"Glossar durchsuchen…\"") && contains(inside, "<legend>Thema</legend>")
    @test contains(inside, "Kein Eintrag passt zur Suche.")
    # Topics as pills with their counts, in the order written; the topics' headings below the bar's.
    @test contains(inside, "value=\"\" checked=\"true\">Alle<span class=\"htmxo-deck-count\" data-htmxo-deck-count=\"\">7</span>")
    for (topic, n) in ("Raum" => 3, "Sampler" => 2, "Ergebnisse" => 2)
        @test contains(inside, "value=\"$topic\">$topic<span class=\"htmxo-deck-count\" data-htmxo-deck-count=\"$topic\">$n</span>")
        @test heading(inside, "h3", topic)
    end
    # One card per entry at its address, under its topic, in the order written;
    # its other spellings are search words, its other names and related entries shown.
    @test at(inside, "id=\"term-teilverkehrszelle\"") < at(inside, "id=\"term-kba-gebiet\"") <
          at(inside, "id=\"term-bezirk\"") < at(inside, "id=\"term-rhat\"") < at(inside, "id=\"term-schaetzwert\"")
    @test contains(inside, "<article id=\"term-teilverkehrszelle\" class=\"htmxo-deck-card\" data-htmxo-deck-group=\"Raum\" " *
                           "data-htmxo-deck-search=\"Teilverkehrszellen TVZ\"")
    @test contains(inside, "<p class=\"htmxo-glossary-term\"><dfn>Teilverkehrszelle</dfn></p><p>Die Einheit der Schätzung.</p>" *
                           "<small>Auch: Verkehrsbezirk (so in der Leistungsbeschreibung), TVZ</small>" *
                           "<small>Siehe auch: <a href=\"/glossar#term-kba-gebiet\">KBA-Gebiet</a>, " *
                           "<a href=\"/glossar#term-bezirk\">Bezirk</a></small>")
    @test count(r"<article id=\"term-[a-z-]+\" class=\"htmxo-deck-card\"", inside) == 7
    @test count(r"<div class=\"htmxo-private\"", inside) == 3                    # R̂, ESS, Divergenz
    @test contains(inside, "<a href=\"/glossar#term-rhat\">R̂</a>")
    @test links(inside) == 0 && links(as(:private, () -> html(link_terms(section, GT)))) == 0

    # A public reader: neither the private entries nor their topic, and the size counts what remains.
    public = as(:public, () -> html(section))
    @test contains(public, "<span class=\"htmxo-glossary-size\">4 Begriffe in 2 Themen</span>")
    for gone in ("term-rhat", "term-ess", "term-divergenz", "Sampler", "R̂", "htmxo-private")
        @test !contains(public, gone)
    end
    @test contains(public, "data-htmxo-deck-count=\"\">4</span>") && contains(public, "data-htmxo-deck-count=\"Ergebnisse\">1</span>")
    @test contains(as(:private, () -> html(section); lang=nothing), ">7 terms in 3 topics<")
    @test contains(as(:public, () -> html(glossary_section(Glossary(["A" => [GlossaryTerm("X", "x.")]]))); lang=nothing),
                   ">1 term in 1 topic<")
    @test contains(html(glossary_section(Glossary(["X" => "x.", "Y" => "y."]))), "<h2>Glossary</h2><span class=\"htmxo-glossary-size\">2 terms</span>")

    # A page that is the glossary alone is open; `collapsed` overrides either way.
    page = as(:private, () -> html(glossary_section(GT; level=1)))
    @test !contains(page, "<details") && contains(page, "<h1>Glossar</h1>") && heading(page, "h2", "Raum")
    @test !contains(as(:private, () -> html(glossary_section(GT; collapsed=false))), "<details")
    @test contains(as(:private, () -> html(glossary_section(GT; level=1, collapsed=true))), "<summary><h1>Glossar</h1>")
    # The list form collapses too, its topics still below the bar's heading.
    collapsed_list = as(:private, () -> html(glossary_section(GT; browse=false)))
    @test contains(collapsed_list, "<summary><h2>Glossar</h2>") && contains(collapsed_list, "<h3>Raum</h3>") &&
          contains(collapsed_list, "<dl class=\"htmxo-glossary\"") && !contains(collapsed_list, "htmxo-deck")

    # Every other format is the list form's, for each reader and language.
    forms = [section => list, glossary_section(GT; browse=false) => list,
             glossary_section(GT; level=1) => glossary_section(GT; level=1, browse=false, collapsed=false)]
    for audience in (:private, :public), lang in ("de", nothing), (form, as_list) in forms
        @test as(audience, () -> to_markdown_string(form); lang) == as(audience, () -> to_markdown_string(as_list); lang)
        @test as(audience, () -> repr("text/plain", form); lang) == as(audience, () -> repr("text/plain", as_list); lang)
    end
    @test glossary_terms(section, GT; audience=:private) == []

    # In a numbered document the bar's heading carries the section's number, as the Markdown's does.
    doc = numbered(SemanticSection("Ergebnis", h.p("Text")), section)
    numbered_html = as(:private, () -> html(doc))
    numbered_md = as(:private, () -> to_markdown_string(doc))
    @test contains(numbered_html, "<section class=\"htmxo-semantic-section htmxo-glossary-section\" id=\"section-2\">" *
                                  "<details class=\"htmxo-glossary-disclosure\"><summary><h2><span class=\"htmxo-section-number\">2</span> Glossar</h2>")
    @test contains(numbered_md, "## 2 Glossar {#section-2}\n\n### 2.1 Raum {#section-2-1}")
end

@testitem "a private term links for a private reader only" setup=[TopicGlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    (; GT, html, as, links) = TopicGlossaryFixture
    page = link_terms(h.p("R̂ und Schätzwert."), GT)
    inside = as(:private, () -> html(page))
    @test links(inside) == 2 && contains(inside, "Vergleicht die Ketten.")
    public = as(:public, () -> html(page))
    @test links(public) == 1
    @test contains(public, "<p>R̂ und ") && !contains(public, "term-rhat") && !contains(public, "Vergleicht")
    @test strip(as(:public, () -> to_markdown_string(page))) == "R̂ und [Schätzwert](/glossar#term-schaetzwert)."
    @test contains(as(:private, () -> to_markdown_string(page)), "[R̂](/glossar#term-rhat)")
    @test links(as(:public, () -> html(link_terms(h.p(term("R̂")), GT)))) == 0

    # A column named after a private term is explained to a private reader only.
    table = render_table([(ESS=1, Schätzwert=2)]; sortable=false)
    @test contains(as(:private, () -> html(link_terms(table, GT))), "title=\"Die effektive Stichprobengröße.\"")
    publictable = as(:public, () -> html(link_terms(table, GT)))
    @test !contains(publictable, "Stichprobengröße") && contains(publictable, "title=\"Der Mittelwert der Ziehungen.\"")

    # A report lists what its reader may see, and links a related entry only where it lists it.
    used = h.p("R̂, Schätzwert und TVZ.")
    report(audience) = HTMXObjects._glossary_report(as(audience, () -> to_markdown_string(link_terms(used, GT))), GT;
                                                    audience, lang="de-DE")
    inside = report(:private)
    @test contains(inside, "*nicht öffentlich:* [**R̂**]{#term-rhat} — Vergleicht die Ketten.")
    @test contains(inside, "*Siehe auch:* [R̂](#term-rhat)")                # listed in the report
    @test contains(inside, "*Siehe auch:* KBA-Gebiet, Bezirk")             # not listed: no link
    for m in eachmatch(r"\]\(#term-([a-z0-9-]+)\)", inside)
        @test contains(inside, "{#term-$(m.captures[1])}")               # every link has a target
    end
    public = report(:public)
    @test !contains(public, "term-rhat") && !contains(public, "nicht öffentlich")
    @test contains(public, "[**Schätzwert**]{#term-schaetzwert} — Der Mittelwert der Ziehungen.\\\n*Auch:* Mittelwert\n")
end

@testitem "a root's glossary by topic: the live app shows private entries, a public export leaves them out" setup=[TopicGlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h
    (; links) = TopicGlossaryFixture
    @htmx struct GlossaryTopicApp
        __glossary__ = TopicGlossaryFixture.GT
        __lang__ = "de"
        @get glossary_topic_glossar() = glossary_section(__glossary__)
        @get glossary_topic_text() = h.p("R̂ und Schätzwert.")
    end
    route!(GlossaryTopicApp())
    body(target; kw...) = String(HTMXObjects._message_body_bytes(dispatch(:GET, target; headers=["HX-Request" => "true"], kw...)))
    live = body("/glossary_topic_glossar"; audience=:private)
    @test contains(live, "id=\"term-rhat\"") && contains(live, "Siehe auch: ")
    @test links(body("/glossary_topic_text"; audience=:private)) == 2
    @test !contains(body("/glossary_topic_glossar"; audience=:public), "term-rhat")
    exported = body("/glossary_topic_glossar"; static=StaticExport(; record_base="/base"))
    @test !contains(exported, "term-rhat") && !contains(exported, "Sampler") && contains(exported, "id=\"term-schaetzwert\"")
    # The bar names the glossary's size as each reader sees it; the export's topics sit below its heading.
    @test contains(live, ">7 Begriffe in 3 Themen<") && contains(exported, ">4 Begriffe in 2 Themen<")
    @test TopicGlossaryFixture.heading(exported, "h3", "Ergebnisse")
    text = body("/glossary_topic_text"; static=StaticExport(; record_base="/base"))
    @test links(text) == 1 && !contains(text, "term-rhat")
end

@testitem "a page that is the glossary alone has the glossary's title as its h1" setup=[TopicGlossaryFixture] tags=[:unit] begin
    # Snag `serving-verkehrs-a871a8f7`: `@get glossar() = glossary_section(__glossary__)`
    # rendered `<h2>Glossar` and `<h3>` topics, with no `<h1>` on the page.
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    (; GT, html, as, links, heading) = TopicGlossaryFixture
    page = as(:private, () -> html(glossary_section(GT; level=1)))
    @test count("<h1>", page) == 1 && contains(page, "<h1>Glossar</h1>")
    @test heading(page, "h2", "Raum") && heading(page, "h2", "Sampler") && !contains(page, "<h3")
    @test contains(page, "id=\"term-teilverkehrszelle\"")
    md = as(:private, () -> to_markdown_string(glossary_section(GT; level=1)))
    @test startswith(md, "# Glossar\n\n## Raum\n\n")
    # Embedded in a larger page, the glossary opens where the nesting places it.
    @test contains(as(:private, () -> html(glossary_section(GT))), "<h2>Glossar</h2>")
    @test heading(as(:private, () -> html(glossary_section(GT))), "h3", "Raum")

    @htmx struct GlossaryPageApp
        __glossary__ = TopicGlossaryFixture.GT
        __lang__ = "de"
        @get glossary_page_glossar() = glossary_section(__glossary__; level=1)
        @get glossary_page_text() = h.p("Der Schätzwert.")
    end
    route!(GlossaryPageApp())
    body(target; headers=[], kw...) =
        String(HTMXObjects._message_body_bytes(dispatch(:GET, target; headers, kw...)))
    full = body("/glossary_page_glossar"; audience=:public)
    @test count("<h1>", full) == 1 && contains(full, "<h1>Glossar</h1>") && heading(full, "h2", "Raum")
    plain = body("/glossary_page_glossar"; headers=["Accept" => "text/markdown"])
    @test occursin(r"(^|\n)# Glossar\n\n## Raum\n", plain) && !occursin(r"(^|\n)## Glossar", plain)
    exported = body("/glossary_page_glossar"; static=StaticExport(; record_base="/base"))
    @test contains(exported, "<h1>Glossar</h1>") && heading(exported, "h2", "Ergebnisse")
    # The public answer still leaves out the topic whose terms are all private.
    @test !contains(full, "Sampler")
    @test links(body("/glossary_page_text")) == 1
end

@testitem "a root's __glossary__ links its answers and explains its columns" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: h
    (; links, hrefs) = GlossaryFixture

    @htmx struct GlossaryRootApp
        __glossary__ = GlossaryFixture.G
        @get glossary_root_page() = h.article(h.p("Die Registerzelle im Text."),
            sortable_table(["Registerzelle", ColumnSpec("Modell"), ColumnSpec("Wert"; help="eigene Hilfe")],
                           [h.tr(h.td("a"), h.td("b"), h.td("c"))]))
        @get glossary_root_glossar() = glossary_section(__glossary__)
        @get glossary_root_hx() = hx_response(h.p("Die Registerzelle gespeichert."); toast="Gespeichert")
    end
    @htmx struct GlossaryPlainApp
        @get glossary_plain_page() = h.p("Die Registerzelle im Text.")
    end
    @htmx struct GlossaryBadApp
        __glossary__ = "Registerzelle"
        @get glossary_bad_page() = h.p("x")
    end
    route!(GlossaryRootApp())
    route!(GlossaryPlainApp())
    route!(GlossaryBadApp())
    body(target; headers=["HX-Request" => "true"]) = String(HTMXObjects._message_body_bytes(dispatch(:GET, target; headers)))

    fragment = body("/glossary_root_page")
    @test links(fragment) == 1
    @test hrefs(fragment) == ["/glossar#term-registerzelle"]
    # A sortable column named after a term explains it with the definition;
    # an explanation of the app's own is kept.
    @test contains(fragment, "title=\"Ein Bezirk × Abschnitt mit einem Wert im Unternehmensregister.\"")
    @test contains(fragment, "title=\"Die Deklaration, die die Schätzung erzeugt.\"")
    @test contains(fragment, "title=\"eigene Hilfe\"")
    @test count("htmxo-column-help\"", fragment) == 3
    @test links(body("/glossary_root_page"; headers=[])) == 1      # the full page too
    md = body("/glossary_root_page"; headers=["Accept" => "text/markdown"])
    @test contains(md, "Die [Registerzelle](/glossar#term-registerzelle) im Text.")
    @test contains(body("/glossary_root_glossar"), "id=\"term-registerzelle\"")
    # An `hx_response` answer links its value and keeps its headers.
    hx = dispatch(:GET, "/glossary_root_hx"; headers=["HX-Request" => "true"])
    @test links(String(HTMXObjects._message_body_bytes(hx))) == 1
    @test HTTP.header(hx, "X-HTMXO-Toast") == "Gespeichert"

    plain = body("/glossary_plain_page")
    @test links(plain) == 0
    @test contains(plain, "Die Registerzelle im Text.")
    # A declaration that is no `Glossary` is the route's error, named after its struct.
    bad = dispatch(:GET, "/glossary_bad_page"; headers=["Accept" => "text/html"])
    @test bad.status == 500
    err = try
        HTMXObjects._page_meta_of(Any[GlossaryBadApp()])
        nothing
    catch e
        e
    end
    @test err isa ArgumentError && contains(err.msg, "`__glossary__` on GlossaryBadApp")
end

@testitem "a report_view keeps the web figure's column help and caption links" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    (; G, html, hrefs) = GlossaryFixture

    web_figure() = h.figure(
        h.table(h.thead(h.tr(h.th("Modell"; scope="col"))), h.tbody(h.tr(h.td("42")))),
        h.figcaption("Modell, Registerzelle, Modell."))
    paper_figure() = h.p("Posterior on paper.")
    view = report_view(web_figure(), paper_figure())
    linked = link_terms(view, G)
    @test glossary_terms(view, G) == glossary_terms(web_figure(), G)
    @test hrefs(html(linked)) == ["/glossar#term-modell", "/glossar#term-registerzelle"]
    @test to_markdown_string(linked) == to_markdown_string(link_terms(web_figure(), G))
    @test to_markdown_string(linked; report=true) == to_markdown_string(paper_figure(); report=true)
    @test html(view) == html(web_figure())

    @htmx struct GlossaryReportApp
        __glossary__ = GlossaryFixture.G
        @get glossary_report_figure() = SemanticSection("Results", report_view(web_figure(), paper_figure()))
    end
    route!(GlossaryReportApp())
    body(target; kw...) = String(HTMXObjects._message_body_bytes(dispatch(:GET, target; kw...)))
    for (options, prefix) in ((NamedTuple(), ""), ((static=StaticExport(; record_base="/base"),), "/base"))
        page = body("/glossary_report_figure"; options...)
        @test count("htmxo-column-help-mark", page) == 1
        @test hrefs(page) == prefix .* hrefs(html(linked))
        @test contains(page, ">42</td>") && !contains(page, "on paper")
    end
    @test contains(body("/glossary_report_figure?plain"), "[Modell](/glossar#term-modell)")
    paper = body("/glossary_report_figure?plain"; report=true)
    @test contains(paper, "Posterior on paper.") && !contains(paper, "#term-")
end

@testitem "a web-only first use does not consume the report's next link" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    (; G, html, links) = GlossaryFixture
    for shared in (h.p("Modell here."), SemanticProse("Modell here."))
        web = h.p("Modell online.")
        page = link_terms(h.div(report_view(web, nothing), shared), G)
        @test links(html(page)) == 1
        @test to_markdown_string(page) == to_markdown_string(link_terms(h.div(web, shared), G))
        @test to_markdown_string(page; report=true) ==
              to_markdown_string(link_terms(h.div(shared), G); report=true)
    end

    # A web-only heading starts a new section only on the web.
    before, after = h.p("Modell before."), h.p("Modell after.")
    heading = report_view(h.h2("Web"), nothing)
    page = link_terms(h.div(before, heading, after), G)
    @test links(html(page)) == 2
    @test to_markdown_string(page; report=true) ==
          to_markdown_string(link_terms(h.div(before, after), G); report=true)

    # A private alternative can contain a view, and vice versa.
    inside = private(report_view(h.p("Modell online."), nothing); public=h.p("Public"))
    nested = link_terms(h.div(report_view(inside, nothing), after), G)
    @test to_markdown_string(nested; report=true) ==
          to_markdown_string(link_terms(h.div(after), G); report=true)
    split = link_terms(h.div(inside, after), G)
    @test contains(to_markdown_string(split; report=true), "[Modell](/glossar#term-modell) after.")
end

@testitem "a static export keeps term links on the exported glossary" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h
    (; links, hrefs) = GlossaryFixture

    @htmx struct GlossaryExportApp
        __glossary__ = Glossary(GlossaryFixture.G.terms; href="/glossary_export_glossar", title="Glossar")
        @get glossary_export_page() = h.p("Die Registerzelle im Text.")
        @get glossary_export_glossar() = glossary_section(__glossary__)
    end
    route!(GlossaryExportApp())
    page = String(HTMXObjects._message_body_bytes(dispatch(:GET, "/glossary_export_page";
        static=StaticExport(; record_base="/base"))))
    @test links(page) == 1
    @test hrefs(page) == ["/base/glossary_export_glossar#term-registerzelle"]

    dir = mktempdir()
    export_site(dir; pages=["/glossary_export_page"])
    exported = read(joinpath(dir, static_file_name("/glossary_export_page")), String)
    @test links(exported) == 1
    target = only(hrefs(exported))
    @test endswith(target, "#term-registerzelle")
    file = joinpath(dir, first(split(target, '#')))
    @test isfile(file)
    @test contains(read(file, String), "id=\"term-registerzelle\"")
end

@testitem "exporting an unchanged page twice writes the same term ids, and a live answer new ones" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h
    part() = link_terms(h.section(h.p("Die Registerzelle im Teil.")), GlossaryFixture.G)
    @htmx struct GlossaryIdsApp
        __glossary__ = GlossaryFixture.G
        @get glossary_ids_page() = h.div(h.p("Die Registerzelle im Text."), part())
        @get glossary_ids_part() = part()
    end
    route!(GlossaryIdsApp())
    body(r) = String(HTMXObjects._message_body_bytes(r))
    ids(s) = [m[1] for m in eachmatch(r" id=\"(htmxo-term-[^\"]*)\"", s)]
    fetch(path; kw...) = body(dispatch(:GET, path; headers=["HX-Request" => "true"], operation_policy=:blocking, kw...))
    export_one(path) = fetch(path; static=StaticExport(; runtime=:linked))
    one, other = export_one("/glossary_ids_page"), export_one("/glossary_ids_page")
    @test one == other && length(ids(one)) == 2 && allunique(ids(one))
    @test all(id -> occursin(r"^htmxo-term-registerzelle-[0-9a-z]+-1$", id), ids(one))
    @test isdisjoint(ids(one), ids(export_one("/glossary_ids_part")))
    live = [ids(fetch("/glossary_ids_page")) for _ in 1:2]
    @test isdisjoint(live...) && isdisjoint(live[1], ids(one))
end

@testitem "a report's term links point into the glossary it ends with" setup=[GlossaryFixture] tags=[:unit] begin
    using HTMXObjects, Test
    import HTMXObjects: h, to_markdown_string
    G = GlossaryFixture.G
    md = to_markdown_string(link_terms(h.article(h.p("Die Registerzelle und das Modell."),
                                                 h.p("Ein [Link](/glossar#term-unbekannt) bleibt.")), G))
    report = HTMXObjects._glossary_report(md, G)
    @test contains(report, "[Registerzelle](#term-registerzelle)")
    @test contains(report, "[Modell](#term-modell)")
    @test contains(report, "[Link](/glossar#term-unbekannt)")
    # The appended glossary lists the terms used, alphabetically.
    @test endswith(report, "## Glossar\n\n[**Modell**]{#term-modell} — Die Deklaration, die die Schätzung erzeugt.\n\n" *
                           "[**Registerzelle**]{#term-registerzelle} — Ein Bezirk × Abschnitt mit einem Wert im Unternehmensregister.\n")
    @test !contains(report, "term-posterior}")
    # A report that carries the glossary itself gets no second copy.
    whole = HTMXObjects._glossary_report(md * "\n\n" * to_markdown_string(glossary_section(G)), G)
    @test count("{#term-registerzelle}", whole) == 1
    # Nothing linked, nothing appended.
    @test HTMXObjects._glossary_report("Kein Begriff.", G) == "Kein Begriff."
end

@testitem "pdf_report links a value's terms into its appended glossary" setup=[GlossaryFixture] tags=[:quarto] begin
    using HTMXObjects, Test
    import HTMXObjects: h
    if isnothing(Sys.which("quarto"))
        @test_skip true
    else
        dir = mktempdir()
        out = pdf_report(h.article(h.p("Die Registerzelle und das Modell vor Benchmarking.")),
                         joinpath(dir, "glossar.pdf"); title="Bericht", lang="de-DE", glossary=GlossaryFixture.G)
        @test isfile(out)
        if !isnothing(Sys.which("pdftotext"))
            text = read(`pdftotext -layout $out -`, String)
            @test contains(text, "Glossar")
            @test contains(text, "Die Erwartung des Modells")
        end
    end
end

@testitem "pdf_report appends other names and related entries, and private ones for a private reader" setup=[TopicGlossaryFixture] tags=[:quarto] begin
    using HTMXObjects, Test
    import HTMXObjects: h
    if isnothing(Sys.which("quarto"))
        @test_skip true
    else
        dir = mktempdir()
        page = h.article(h.p("Die TVZ, der Schätzwert und R̂."))
        texts = map((:private, :public)) do audience
            out = pdf_report(page, joinpath(dir, "glossar-$audience.pdf"); title="Bericht", lang="de-DE",
                             glossary=TopicGlossaryFixture.GT, audience)
            @test isfile(out)
            # pdftotext's default encoding is Latin-1 on Windows (xpdf), which
            # would turn "ö" into another byte; ask for UTF-8 everywhere.
            isnothing(Sys.which("pdftotext")) ? nothing : read(`pdftotext -enc UTF-8 -layout $out -`, String)
        end
        if !any(isnothing, texts)
            inside, public = texts
            @test contains(inside, "Auch: Verkehrsbezirk")
            @test contains(inside, "Siehe auch:")
            @test contains(inside, "Vergleicht die Ketten.")
            @test contains(inside, "nicht öffentlich")
            @test !contains(public, "Vergleicht die Ketten.")
            @test contains(public, "Auch: Mittelwert")
        end
    end
end

@testitem "glossary entry attributes support a delegated in-place dialog" setup=[ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, Test
        import HTMXObjects: h, Raw
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        g = Glossary([GlossaryTerm("Model", "A model."; see=["Data"]), "Data" => "Observations."];
                     href="/entries", link_attrs=(data_kb_modal="", class="entry-dialog-link"))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', () => {
          const checks = [];
          const dialog = document.getElementById('entry-dialog');
          const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
          document.addEventListener('click', event => {
            const link = event.target.closest('a[data-kb-modal]');
            if (!link) return;
            event.preventDefault();
            dialog.dataset.entry = link.getAttribute('href');
            dialog.showModal();
          });
          const first = document.querySelector('.htmxo-term > a');
          first.focus();
          const tip = document.getElementById(first.getAttribute('aria-describedby'));
          check('focus description', tip && tip.textContent === 'A model.');
          check('tooltip shown', getComputedStyle(tip.closest('.htmxo-term-def')).display === 'block');
          const links = [...document.querySelectorAll('a[data-kb-modal]')];
          check('all entry links configured', links.length === 3);
          check('runtime class retained', !!document.querySelector('.htmxo-term-more.entry-dialog-link'));
          for (const [i, link] of links.entries()) {
            link.click();
            check('dialog ' + i, dialog.open && dialog.dataset.entry === link.getAttribute('href'));
            dialog.close();
          }
          const out = document.createElement('pre'); out.id = 'checks';
          out.textContent = checks.join('\n'); document.body.appendChild(out);
        });
        """))
        content = h.main(link_terms(h.p("Model"), g), glossary_section(g),
                         h.dialog(h.p("Entry"); id="entry-dialog"), driver)
        mktempdir() do dir
            file = joinpath(dir, "dialog.html")
            write(file, repr("text/html", htmx(content; htmx_version=nothing, sse_version=nothing,
                ws_version=nothing, preload_version=nothing, hyperscript_version=nothing,
                katex_version=nothing, feedback=false)))
            profile = joinpath(dir, "profile")
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$file`)
            result = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(result)
            checks = split(result.captures[1], '\n')
            @test length(checks) == 7
            @test all(s -> endswith(s, ":true"), checks)
        end
    end
end

@testitem "a term's definition opens on hover or focus, inside the window and outside scrolling tables" setup=[GlossaryFixture, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, Test
        import HTMXObjects: h, Raw
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', function () {
          const checks = [];
          const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
          const runtime = document.documentElement.classList.contains('htmxo-terms');
          const parts = id => {
            const link = document.querySelector('#' + id + ' .htmxo-term > a');
            return {link, box: document.getElementById(link.getAttribute('aria-describedby')).closest('.htmxo-term-def')};
          };
          const shown = box => getComputedStyle(box).display === 'block';
          // Whether the box's centre is the box, i.e. nothing clips or covers it.
          const visible = box => {
            const b = box.getBoundingClientRect();
            const at = document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2);
            return at !== null && box.contains(at);
          };
          const prose = parts('prose'), p = document.getElementById('prose');
          const height = p.getBoundingClientRect().height;
          check('hidden at rest', !shown(prose.box));
          check('reads as text', getComputedStyle(prose.link).color === getComputedStyle(p).color);
          check('dotted underline', getComputedStyle(prose.link).textDecorationStyle === 'dotted');
          prose.link.focus();
          check('open on focus', shown(prose.box));
          check('beside, not in, the line', p.getBoundingClientRect().height === height);
          check('below the term', prose.box.getBoundingClientRect().top >= prose.link.getBoundingClientRect().bottom - 1);
          prose.link.blur();
          check('closed after focus', !shown(prose.box));
          const cell = parts('scroller');
          cell.link.focus();
          check('table cell open', shown(cell.box));
          check('table cell unclipped', visible(cell.box));
          cell.link.blur();
          const edge = parts('edge');
          edge.link.focus();
          check('edge inside the window', edge.box.getBoundingClientRect().right <= document.documentElement.clientWidth);
          if (runtime) {
            document.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));
            check('escape closes', !shown(edge.box));
            edge.link.blur();
            prose.link.dispatchEvent(new MouseEvent('mouseover', {bubbles: true}));
            check('open on hover', shown(prose.box));
            prose.link.dispatchEvent(new MouseEvent('mouseout', {bubbles: true, relatedTarget: document.body}));
            check('closed after hover', !shown(prose.box));
          }
          const out = document.createElement('pre'); out.id = 'checks';
          out.textContent = checks.join('\n'); document.body.appendChild(out);
        });
        """))
        content = link_terms(h.main(
            h.p("Die Registerzelle steht im Text."; id="prose"),
            h.div(h.table(h.tbody((h.tr(h.td(i == 6 ? "Registerzelle" : "Zeile $i")) for i in 1:6)...));
                  id="scroller", style="overflow: auto; height: 3em; margin-top: 2em"),
            h.p("Am Rand steht das Modell"; id="edge", style="text-align: right"),
            driver; style="max-width: 30rem"), GlossaryFixture.G)
        dir = mktempdir()
        shell = joinpath(dir, "shell.html")
        write(shell, repr("text/html", htmx(content; htmx_version=nothing, sse_version=nothing, ws_version=nothing,
            preload_version=nothing, hyperscript_version=nothing, katex_version=nothing, feedback=false)))
        # The control: the stylesheet alone, without the runtime.
        bare = joinpath(dir, "bare.html")
        write(bare, "<!DOCTYPE html>" * repr("text/html", h.html(h.head(h.meta(; charset="utf-8"), htmxo_utility_styles()),
                                                               h.body(content))))
        results = Dict{String,Dict{String,Bool}}()
        for (name, file) in (("shell", shell), ("bare", bare))
            profile = mktempdir()
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=300,700 --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$file`)
            m = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(m)
            results[name] = Dict(String(first(split(l, ':'))) => endswith(l, ":true") for l in split(m.captures[1], '\n'))
        end
        @test all(values(results["shell"]))
        @test length(results["shell"]) == 13
        @test results["shell"]["table cell unclipped"] && !results["bare"]["table cell unclipped"]
        @test results["bare"]["open on focus"] && results["bare"]["closed after focus"]
    end
end

@testitem "a tap shows a term's definition in place, and a column's ⓘ explains it without sorting" setup=[GlossaryFixture, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, Test
        import HTMXObjects: h, Raw
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        # The reported shape (snag `touch-input-glos-8670d990`): on a touch
        # screen a tap on a term's use left the page for the glossary, and a
        # tap on a column's ⓘ sorted the column while its help, a `title`
        # alone, never showed. A tap is the event sequence a touch browser
        # sends: pointer events of type touch, then the emulated mouseover and
        # the click. A bubbling listener records whether the click's default
        # (following a link) still stood, and stops it so the page stays.
        driver = h.script(Raw(raw"""
        window.addEventListener('load', function () {
          const checks = [];
          const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
          let followed = null;
          window.addEventListener('click', e => { followed = !e.defaultPrevented; e.preventDefault(); });
          const tap = (el, type = 'touch') => {
            followed = null;
            for (const t of ['pointerover', 'pointerdown', 'pointerup'])
              el.dispatchEvent(new PointerEvent(t, {bubbles: true, pointerType: type}));
            if (type === 'touch') el.dispatchEvent(new MouseEvent('mouseover', {bubbles: true}));
            el.dispatchEvent(new PointerEvent('click', {bubbles: true, cancelable: true, detail: 1, pointerType: type}));
          };
          const click = el => {
            followed = null;
            el.dispatchEvent(new PointerEvent('pointerover', {bubbles: true, pointerType: 'mouse'}));
            el.dispatchEvent(new MouseEvent('mouseover', {bubbles: true}));
            el.dispatchEvent(new PointerEvent('click', {bubbles: true, cancelable: true, detail: 1, pointerType: 'mouse'}));
          };
          const shown = el => getComputedStyle(el).display !== 'none';
          const term = document.querySelector('#prose .htmxo-term');
          const link = term.querySelector(':scope > a'), box = term.querySelector('.htmxo-term-def');
          const more = box.querySelector('.htmxo-term-more');
          const elsewhere = document.getElementById('elsewhere');
          check('more hidden at rest', !shown(more));
          tap(link);
          check('tap stays on the page', followed === false);
          check('tap shows the definition', shown(box));
          check('tap shows the entry link', shown(more) && more.getAttribute('href') === link.getAttribute('href'));
          tap(link);
          check('second tap closes', !shown(box) && followed === false);
          link.dispatchEvent(new MouseEvent('mouseout', {bubbles: true, relatedTarget: elsewhere}));
          tap(link);
          check('third tap opens again', shown(box));
          tap(elsewhere);
          check('tap elsewhere closes', !shown(box));
          tap(link, 'pen');
          check('pen tap stays and shows', followed === false && shown(box) && shown(more));
          document.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));
          check('escape closes', !shown(box));
          link.dispatchEvent(new MouseEvent('mouseout', {bubbles: true, relatedTarget: elsewhere}));
          tap(more);
          check('the entry link follows', followed === true);
          tap(elsewhere);
          click(link);
          check('a mouse click follows the link', followed === true);
          link.dispatchEvent(new MouseEvent('mouseout', {bubbles: true, relatedTarget: elsewhere}));
          // Enter clicks with detail 0, also right after a tap elsewhere.
          tap(elsewhere);
          link.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, detail: 0}));
          check('enter follows the link', followed === true);

          const th = document.getElementById('explained').closest('table').tHead.rows[0].cells[0];
          const help = th.querySelector('.htmxo-column-help'), mark = help.querySelector('.htmxo-column-help-mark');
          const helpBox = help.querySelector('.htmxo-term-def');
          const sort = () => th.getAttribute('aria-sort');
          check('help hidden at rest', !shown(helpBox));
          tap(mark);
          check('ⓘ tap shows the help', shown(helpBox) && helpBox.textContent === 'Log-density time.');
          check('ⓘ tap does not sort', sort() === null);
          tap(mark);
          check('second ⓘ tap closes', !shown(helpBox));
          help.dispatchEvent(new MouseEvent('mouseout', {bubbles: true, relatedTarget: elsewhere}));
          tap(th.querySelector('.htmxo-sort-control'));
          check('label tap sorts', sort() === 'ascending' && !shown(helpBox));
          mark.dispatchEvent(new PointerEvent('pointerover', {bubbles: true, pointerType: 'mouse'}));
          mark.dispatchEvent(new MouseEvent('mouseover', {bubbles: true}));
          check('ⓘ hover shows the help', shown(helpBox));
          mark.dispatchEvent(new PointerEvent('click', {bubbles: true, cancelable: true, detail: 1, pointerType: 'mouse'}));
          help.dispatchEvent(new MouseEvent('mouseout', {bubbles: true, relatedTarget: elsewhere}));
          check('ⓘ click pins the help', shown(helpBox) && sort() === 'ascending');
          click(elsewhere);
          check('click elsewhere closes the help', !shown(helpBox));
          const out = document.createElement('pre'); out.id = 'checks';
          out.textContent = checks.join('\n'); document.body.appendChild(out);
        });
        """))
        rows = [h.tr(h.td("2"), h.td("b")), h.tr(h.td("1"), h.td("a"))]
        content = link_terms(h.main(
            h.p("Die Registerzelle steht im Text."; id="prose"),
            h.p("Hier steht nichts."; id="elsewhere"),
            sortable_table([ColumnSpec("Primal"; help="Log-density time."), "Name"], rows; id="explained"),
            driver), GlossaryFixture.G)
        dom = mktempdir() do dir
            shell = joinpath(dir, "shell.html")
            write(shell, repr("text/html", htmx(content; htmx_version=nothing, sse_version=nothing, ws_version=nothing,
                preload_version=nothing, hyperscript_version=nothing, katex_version=nothing, feedback=false)))
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=400,800 --virtual-time-budget=2000 --dump-dom --user-data-dir=$(joinpath(dir, "profile")) file://$shell`)
        end
        m = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
        @test !isnothing(m)
        results = Dict(String(first(split(l, ':'))) => endswith(l, ":true") for l in split(m.captures[1], '\n'))
        for (name, ok) in sort!(collect(results))
            @test (name, ok) == (name, true)
        end
        @test length(results) == 20
    end
end

@testitem "a table's CSV, sort and search read a term's text, not its definition" setup=[ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, Test
        import HTMXObjects: h, Raw
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        # The reported shape (snag `table-csv-glossa-9d6a022c`): a
        # `render_table` of plain labels under a glossary. Its cells' first
        # uses of "Prior" and "median" became term links whose hidden box (the
        # definition and its "Glossary →" link) went into the ⬇ CSV field, the
        # sort key and the search text: the CSV read "PriorWhat a Bayesian
        # model …Glossary →: individual reports", and ascending put "Prior:
        # network median" before "Prior: individual reports" ("Prior:" sorts
        # before "PriorW").
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
          const checks = [];
          const check = (name, ok) => checks.push(name + ':' + Boolean(ok));
          const body = document.getElementById('prior'), table = body.closest('table');
          check('the cells link their terms', body.querySelectorAll('.htmxo-term > a + .htmxo-term-def').length === 2);
          const order = () => Array.from(body.rows).map(r => r.cells[1].textContent).join('|');
          const control = table.tHead.rows[0].cells[0].querySelector('.htmxo-sort-control');
          control.click();
          check('ascending by the text shown', order() === '9.5 [1.5, 110]|13 [0.024, 4300]|13 [0.30, 360]');
          control.click();
          check('descending by the text shown', order() === '13 [0.30, 360]|13 [0.024, 4300]|9.5 [1.5, 110]');
          control.click();
          const createURL = URL.createObjectURL, anchorClick = HTMLAnchorElement.prototype.click;
          let blob = null;
          URL.createObjectURL = b => { blob = b; return 'blob:test'; };
          HTMLAnchorElement.prototype.click = function() {};
          try { downloadTableCsv(body, 'prior.csv'); } finally {
            URL.createObjectURL = createURL; HTMLAnchorElement.prototype.click = anchorClick;
          }
          const input = table.closest('.htmxo-searchable-table').querySelector('input[type="search"]');
          const search = q => {
            input.value = q;
            input.dispatchEvent(new Event('input', {bubbles: true}));
            return Array.from(body.rows).filter(r => !r.hidden).length;
          };
          check('a word only a definition holds finds no row', search('bayesian') === 0);
          check('the entry link text finds no row', search('glossary') === 0);
          check('a word a cell shows finds its row', search('individual') === 1);
          check('a linked term finds its row', search('median') === 1);
          check('an empty search shows every row', search('') === 3);
          const out = document.createElement('pre'); out.id = 'checks';
          out.textContent = checks.join('\n'); document.body.appendChild(out);
          document.body.dataset.csv = blob ? await blob.text() : '';
          document.body.dataset.done = '1';
        });
        """))
        g = Glossary(["Prior" => "What a Bayesian model assumes about an unknown quantity before it sees the data.",
                      "median" => "The middle value: half of the plausible values lie below it and half above."])
        table = render_table((; quantity=["Prior: individual reports", "Prior: network median", "Observed reports"],
                                interval=["13 [0.024, 4300]", "13 [0.30, 360]", "9.5 [1.5, 110]"]);
            id="prior", columns=[:quantity => "Distribution", :interval => "Range"], searchable=true)
        content = link_terms(h.main(table, driver), g)
        dom = mktempdir() do dir
            shell = joinpath(dir, "shell.html")
            write(shell, repr("text/html", htmx(content; htmx_version=nothing, sse_version=nothing, ws_version=nothing,
                preload_version=nothing, hyperscript_version=nothing, katex_version=nothing, feedback=false)))
            dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=2000 --dump-dom --user-data-dir=$(joinpath(dir, "profile")) file://$shell`)
        end
        @test contains(dom, "data-done=\"1\"")
        m = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
        @test !isnothing(m)
        results = Dict(String(first(split(l, ':'))) => endswith(l, ":true") for l in split(m.captures[1], '\n'))
        for (name, ok) in sort!(collect(results))
            @test (name, ok) == (name, true)
        end
        @test length(results) == 8
        csv = match(r"data-csv=\"([^\"]*)\"", dom)
        @test !isnothing(csv)
        unescape(s) = replace(s, "&quot;" => "\"", "&#10;" => "\n", "&amp;" => "&", "&lt;" => "<", "&gt;" => ">")
        # Exported after a third click, sorted ascending as the reporter's was.
        @test unescape(csv.captures[1]) == join(["Distribution,Range",
            "Observed reports,\"9.5 [1.5, 110]\"",
            "Prior: individual reports,\"13 [0.024, 4300]\"",
            "Prior: network median,\"13 [0.30, 360]\""], "\n")
    end
end

@testitem "a glossary's browse form: the bar, the search, the topics, and links that reveal an entry" setup=[ChromeDump] tags=[:unit, :browser] begin
    # Snag `glossary-browse-c6f89f4a`: a link to an entry opens the collapsed
    # glossary and clears a search or topic that hides the entry. Snag
    # `glossary-nav-lin-22df7dc0`: so does a link to the glossary itself, here
    # to an app's own section around it, as Portfolio's nav links its glossary.
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h, Raw
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        g = Glossary([
            "Raum" => [GlossaryTerm("Teilverkehrszelle", "Die Einheit der Schätzung."; forms=["Zellenverbund"]),
                       GlossaryTerm("KBA-Gebiet", "Eine Ebene darüber."; see=["Teilverkehrszelle"]),
                       "Bezirk" => "Einer der Berliner Bezirke."],
            "Ergebnisse" => ["Schätzwert" => "Der Mittelwert der Ziehungen.", "Intervall" => "Die Spanne der Ziehungen."]];
            title="Glossar")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
            const checks = [];
            const check = (name, ok, seen) => checks.push(ok ? name + ':true' : name + ' ' + JSON.stringify(seen) + ':false');
            const tick = ms => new Promise(r => setTimeout(r, ms));
            const box = document.querySelector('details.htmxo-glossary-disclosure');
            const deck = document.querySelector('.htmxo-glossary-deck');
            const bar = deck.querySelector('.htmxo-deck-bar');
            const search = deck.querySelector('.htmxo-deck-search');
            const card = id => document.getElementById('term-' + id);
            const visible = el => el.getClientRects().length > 0;
            const shown = () => [...deck.querySelectorAll('.htmxo-deck-card')].filter(visible).map(c => c.id.slice(5)).join(',');
            const type = words => { search.value = words; search.dispatchEvent(new Event('input', {bubbles: true})); };
            const pill = value => deck.querySelector('.htmxo-deck-groups input[value="' + value + '"]');
            const count = value => deck.querySelector('[data-htmxo-deck-count="' + value + '"]').textContent;
            const none = value => pill(value).closest('label').hasAttribute('data-htmxo-deck-none');
            const status = () => deck.querySelector('[data-htmxo-deck-status]').textContent;
            const inView = el => { const r = el.getBoundingClientRect(); return r.top >= bar.getBoundingClientRect().bottom - 1 && r.top < innerHeight; };
            const seen = id => ({open: box.open, shown: shown(), search: search.value, all: pill('').checked, hash: location.hash,
                                 target: card(id).matches(':target'), top: card(id).getBoundingClientRect().top,
                                 bar: bar.getBoundingClientRect().bottom, scroll: scrollY});
            const revealed = id => box.open && visible(card(id)) && card(id).matches(':target') && inView(card(id)) &&
                                   search.value === '' && pill('').checked;
            const prose = id => document.querySelector('.htmxo-term > a[href="#term-' + id + '"]');
            const wrapper = document.getElementById('glossar');
            const nav = id => document.querySelector('nav a[href="#' + id + '"]');
            // The glossary's own section, brought to the top of the window, or as near as
            // the page's end allows: the page is then scrolled to its end, the section in view.
            const atTop = () => {
                const top = wrapper.getBoundingClientRect().top, end = document.documentElement.scrollHeight - innerHeight;
                return Math.abs(top) < 2 || (top > 0 && top < innerHeight / 2 && Math.abs(scrollY - end) < 2);
            };
            const where = () => ({open: box.open, hash: location.hash, top: wrapper.getBoundingClientRect().top, scroll: scrollY,
                                  end: document.documentElement.scrollHeight - innerHeight});
            try {
                if (location.hash === '#term-bezirk') {
                    await tick(300);
                    check('opened-at-entry', revealed('bezirk') && shown() === 'teilverkehrszelle,kba-gebiet,bezirk,schaetzwert,intervall', seen('bezirk'));
                } else if (location.hash === '#glossar') {
                    await tick(300);
                    check('opened-at-glossary', box.open && atTop() && wrapper.matches(':target'), where());
                } else {
                    // Closed, the box is its bar alone (its content keeps boxes `getClientRects` measures).
                    const summary = box.querySelector('summary').getBoundingClientRect().height;
                    check('collapsed', !box.open && box.getBoundingClientRect().height < summary + 4 && box.contains(card('bezirk')) &&
                          box.querySelector('summary h2').textContent === 'Glossar' &&
                          box.querySelector('.htmxo-glossary-size').textContent === '5 Begriffe in 2 Themen',
                          [box.getBoundingClientRect().height, summary]);
                    box.querySelector('summary').click();
                    await tick(50);
                    check('opens', box.open && box.getBoundingClientRect().height > summary + 200 && shown() === 'teilverkehrszelle,kba-gebiet,bezirk,schaetzwert,intervall' &&
                          count('') === '5' && count('Raum') === '3' && count('Ergebnisse') === '2', seen('bezirk'));
                    // The search finds an entry by a spelling it does not show; the pills count what it leaves.
                    type('zellenverbund');
                    check('search-form', shown() === 'teilverkehrszelle' && status() === 'Treffer: 1 von 5' &&
                          count('') === '1' && count('Raum') === '1' && count('Ergebnisse') === '0' && none('Ergebnisse') && !none('Raum'),
                          [shown(), status(), count(''), count('Raum'), count('Ergebnisse')]);
                    type('ziehungen');
                    check('search-definition', shown() === 'schaetzwert,intervall' && count('Raum') === '0' && none('Raum'), shown());
                    type('');
                    check('search-cleared', shown().split(',').length === 5 && count('Raum') === '3' && !none('Raum') && status() === '', shown());
                    pill('Ergebnisse').click();
                    check('topic', shown() === 'schaetzwert,intervall' && status() === 'Treffer: 2 von 5', shown());
                    // A link to an entry the topic hides, while the glossary is closed: it opens, clears the topic, scrolls, highlights.
                    box.open = false;
                    scrollTo(0, 0);
                    prose('teilverkehrszelle').click();
                    await tick(300);
                    check('link-reveals', revealed('teilverkehrszelle'), seen('teilverkehrszelle'));
                    // The same link again, after the reader closed the glossary and scrolled away: no hashchange, still revealed.
                    box.open = false;
                    scrollTo(0, 0);
                    await tick(50);
                    prose('teilverkehrszelle').click();
                    await tick(300);
                    check('same-link-again', revealed('teilverkehrszelle'), seen('teilverkehrszelle'));
                    // A related entry's link inside the deck, while the search hides its target.
                    type('kba');
                    check('search-kba', shown() === 'kba-gebiet', shown());
                    card('kba-gebiet').querySelector('a[href="#term-teilverkehrszelle"]').click();
                    await tick(300);
                    check('related-link-reveals', revealed('teilverkehrszelle') && shown().split(',').length === 5, seen('teilverkehrszelle'));
                    // A modified click (a new tab) is the browser's: the deck stays as it is.
                    type('kba');
                    prose('bezirk').dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, ctrlKey: true}));
                    await tick(50);
                    check('modified-click', search.value === 'kba' && shown() === 'kba-gebiet', seen('bezirk'));
                    // The highlight differs from a card's own background.
                    const bg = el => getComputedStyle(el).backgroundColor;
                    type('');
                    check('highlight', bg(card('teilverkehrszelle')) !== bg(card('bezirk')), [bg(card('teilverkehrszelle')), bg(card('bezirk'))]);
                    // A nav's link to the app's section around the glossary opens it; the browser scrolls there.
                    box.open = false;
                    scrollTo(0, 0);
                    await tick(50);
                    nav('glossar').click();
                    await tick(300);
                    check('nav-link-opens', box.open && atTop() && location.hash === '#glossar', where());
                    // The same link again, after the reader closed it and scrolled away: no hashchange, still opened.
                    box.open = false;
                    scrollTo(0, 0);
                    await tick(50);
                    nav('glossar').click();
                    await tick(300);
                    check('nav-link-again', box.open && atTop(), where());
                    // A link to the page's main, which holds the glossary further down, leaves it closed.
                    box.open = false;
                    nav('inhalt').click();
                    await tick(300);
                    check('main-link-leaves-closed', !box.open && location.hash === '#inhalt', where());
                    // The address changed by a script (no click) opens it and brings it into view.
                    scrollTo(0, 0);
                    location.hash = '#glossar';
                    await tick(300);
                    check('hashchange-opens', box.open && atTop(), where());
                }
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.join('\n');
            document.body.appendChild(result);
        });
        """))
        content = h.main(; id="inhalt", class="container")(
            h.nav(h.ul(h.li(h.a("Inhalt"; href="#inhalt")), h.li(h.a("Glossar"; href="#glossar")))),
            h.h1("Seite"),
            link_terms(h.div(h.p("Die Teilverkehrszelle, das KBA-Gebiet, der Bezirk und der Schätzwert."),
                             h.div(; style="height: 1400px")), g),
            h.section(; id="glossar")(glossary_section(g)))
        page = HTMXObjects._with_page_lang("de") do
            repr("text/html", htmx(content, driver; pico_version="2", hyperscript_version=nothing,
                                   feedback=false, compose=false, overlay=false))
        end
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            HTTP.URI(req.target).path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) : HTTP.Response(404)
        end
        checks(target) = mktempdir() do profile
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --virtual-time-budget=20000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port$target`; timeout=120)
            m = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            isnothing(m) ? String[] : split(m[1], '\n')
        end
        try
            for (target, n) in ("/" => 16, "/#term-bezirk" => 1, "/#glossar" => 1)
                lines = checks(target)
                @test length(lines) == n
                for line in lines
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("glossary browse ($target): ", line)
                end
            end
        finally
            close(server)
        end
    end
end
