@testmodule PdfFixtures begin
    using HTMXObjects
    import HTMXObjects: h
    export tiny_pdf, PDF_PAGES, html, PDF3, PdfExportApp

    # A PDF of text lines in Helvetica, one page per entry, each line its own
    # text run: enough for PDF.js to draw the pages and read their words. Page i
    # is stored turned by `rotate[i]` degrees, its text begins with `place[i]`.
    function tiny_pdf(pages::Vector{Vector{String}}; rotate=fill(0, length(pages)), place=fill("72 720 Td", length(pages)))
        esc(s) = replace(s, '\\' => "\\\\", '(' => "\\(", ')' => "\\)")
        n = length(pages)
        kids = [4 + 2(i - 1) for i in 1:n]
        objs = String["<< /Type /Catalog /Pages 2 0 R >>",
                      "<< /Type /Pages /Kids [$(join(("$k 0 R" for k in kids), " "))] /Count $n >>",
                      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"]
        for (i, lines) in enumerate(pages)
            content = "BT /F1 14 Tf $(place[i]) 20 TL " * join(("(" * esc(l) * ") Tj T*" for l in lines), " ") * " ET"
            push!(objs, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Rotate $(rotate[i]) " *
                        "/Resources << /Font << /F1 3 0 R >> >> /Contents $(kids[i] + 1) 0 R >>")
            push!(objs, "<< /Length $(sizeof(content)) >>\nstream\n$content\nendstream")
        end
        io = IOBuffer()
        write(io, "%PDF-1.4\n")
        offsets = Int[]
        for (i, o) in enumerate(objs)
            push!(offsets, position(io))
            write(io, "$i 0 obj\n$o\nendobj\n")
        end
        xref = position(io)
        write(io, "xref\n0 $(length(objs) + 1)\n0000000000 65535 f \n")
        for off in offsets
            write(io, lpad(off, 10, '0'), " 00000 n \n")
        end
        write(io, "trailer\n<< /Size $(length(objs) + 1) /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n")
        take!(io)
    end

    # Synthetic inventory text, written for these rendering tests.
    const PDF_PAGES = [
        ["Section 1: Sample inventory",
         "Sample tracking is the task of every collector and of",
         "everyone who works with samples in the shared collection.",
         "Other text on the first page."],
        ["Section 2: Reporting",
         "A new sample is reported to the shared catalog within one day.",
         "The record names the material collected and the storage shelf."]]
    const PDF3 = tiny_pdf([PDF_PAGES; [["Section 3: Records",
                                        "Every sample is kept for two weeks in the shared collection."]]])

    html(x) = repr("text/html", x)

    # A panel in an app, for its static export (snag pdf-panel-static-81f73b0d):
    # its files come from routes without an extension, as a sample app does. A
    # page with one document, with references to it and to a file it does not
    # list, one with pills and one with a searchable list.
    @htmx struct PdfExportApp
        __page__(content) = htmx(h.main(content); assets=:vendor, runtime=:linked,
            pico_version=HTMXObjects._PICO_VERSION)
        @get index() = pdf_beside(
            h.article(
                h.p("Records ", pdf_ref("(LB, p. 3)", "/pdfx_datei/lb"; page=3, panel="orig", id="r3",
                                        quoted="kept for two weeks in the shared collection"), "."),
                h.p("Reports ", pdf_ref("(annex, p. 2)", "/pdfx_datei/anlage"; page=2, panel="orig", id="r2",
                                        quoted="reported to the shared catalog"), "."),
                pdf_toggle("orig", "Originale"; id="toggle"),
                h.p("Trips ", pdf_ref("(Methodik)", "/pdfx_text#methodik"; kind=:html, panel="orig", id="rh",
                                      quoted="follow a Poisson distribution"), "."),
                h.p(h.a("Pills"; href="/pdfx_pills"), " ", h.a("List"; href="/pdfx_list"))),
            pdf_panel(["Sammlungsbeschreibung" => "/pdfx_datei/lb"]; id="orig"))
        @get pdfx_pills() = pdf_panel(["LB" => "/pdfx_datei/lb", "Anlage" => "/pdfx_datei/anlage",
                                       (title="Text", url="/pdfx_text", kind=:html)]; id="pills")
        @get pdfx_list() = pdf_panel(["Teil $i" => "/pdfx_datei/teil$i" for i in 1:9]; id="list")
        @direct @get pdfx_datei(name::String) = MIMEResponse("application/pdf", PDF3)
        # an HTML document the panel loads as a fragment (snag pdf-panel-shows-b0bebb33)
        @get pdfx_text() = h.article(h.h2("Methodik"; id="methodik"),
                                     h.p("Trips per zone follow a Poisson distribution."))
    end
end

@testitem "pdf_ref is a link to the page that names its passage" setup=[PdfFixtures] tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    r = pdf_ref("(S. 12)", "/files/k.pdf#zoom=50"; page=12, panel="orig", quoted="Proben erhalten eine eindeutige Kennung")
    s = html(r)
    @test occursin("href=\"/files/k.pdf#page=12\"", s)              # the file at its page, its own fragment dropped
    @test occursin("data-htmxo-pdf-url=\"/files/k.pdf\"", s)
    @test occursin("data-htmxo-pdf-page=\"12\"", s)
    @test occursin("data-htmxo-pdf-panel=\"orig\"", s) && occursin("aria-controls=\"orig\"", s)
    @test occursin("data-htmxo-pdf-quote=\"Proben erhalten eine eindeutige Kennung\"", s)
    key = match(r"data-htmxo-pdf-key=\"([^\"]+)\"", s)[1]
    hue = parse(Int, match(r"data-htmxo-pdf-hue=\"(\d)\"", s)[1])
    @test 1 <= hue <= 8
    # one passage, one key and one colour, wherever it is quoted; another passage, another key
    again = html(pdf_ref("ebd.", "/files/k.pdf"; page=12, panel="orig", quoted="Proben erhalten eine eindeutige Kennung"))
    @test occursin("data-htmxo-pdf-key=\"$key\"", again) && occursin("data-htmxo-pdf-hue=\"$hue\"", again)
    @test !occursin(key, html(pdf_ref("x", "/files/k.pdf"; page=13, panel="orig", quoted="Proben erhalten eine eindeutige Kennung")))
    # a key and a colour of one's own
    own = html(pdf_ref("LB 3.2", "/doc.pdf"; page=2, panel="p", quoted="words here", key="lb-3-2", hue=3,
                       document="Sammlungsbeschreibung", class="ref"))
    @test occursin("data-htmxo-pdf-key=\"lb-3-2\"", own) && occursin("data-htmxo-pdf-hue=\"3\"", own)
    @test occursin("data-htmxo-pdf-document=\"Sammlungsbeschreibung\"", own) && occursin("class=\"ref\"", own)
    # without quoted words: the page's top, no passage, no key
    plain = html(pdf_ref("Sammlungsbeschreibung", "/doc.pdf"; panel="p"))
    @test occursin("href=\"/doc.pdf#page=1\"", plain)
    @test !occursin("data-htmxo-pdf-key", plain) && !occursin("data-htmxo-pdf-quote", plain) && !occursin("data-htmxo-pdf-hue", plain)
    @test !occursin("data-htmxo-pdf-quote", html(pdf_ref("x", "/doc.pdf"; panel="p", quoted="  ")))
    cite(page; kw...) = pdf_ref("clause", "/doc.pdf"; panel="p", page, quoted="a continuing quotation", kw...)
    span = cite(5:6)
    @test strip(to_markdown_string(span)) == "[clause](/doc.pdf#page=5)"
    @test occursin("href=\"/doc.pdf#page=5\"", html(span))
    @test occursin("data-htmxo-pdf-page=\"5\"", html(span)) && occursin("data-htmxo-pdf-last=\"6\"", html(span))
    @test html(cite(5:5)) == html(cite(5))
    @test !occursin("data-htmxo-pdf-last", html(cite(5)))
    @test match(r"data-htmxo-pdf-key=\"([^\"]+)\"", html(span))[1] != match(r"data-htmxo-pdf-key=\"([^\"]+)\"", html(cite(5)))[1]
    @test html(cite(5:1:6)) == html(span)
    for invalid in (0:2, 6:5, 6:-1:5, 5:2:9, [5, 6], 5.0:6.0)
        @test_throws ArgumentError cite(invalid)
    end
    @test_throws ArgumentError cite(5:6; kind=:html)
    # its Markdown is the link
    @test strip(to_markdown_string(h.p("Siehe ", r, "."))) == "Siehe [(S. 12)](/files/k.pdf#page=12)."
    # refused
    @test_throws ArgumentError pdf_ref("x", "/doc.pdf"; panel="p", page=0)
    @test_throws ArgumentError pdf_ref("x", "/doc.pdf"; panel="p", hue=9)
    @test_throws ArgumentError pdf_ref("x", "/doc.pdf"; panel="p", hue=0)
    @test_throws ArgumentError pdf_ref("x", ""; panel="p")
    @test_throws ArgumentError pdf_ref("x", "/doc.pdf"; panel="")
    @test_throws ArgumentError pdf_ref("x", "/doc.pdf"; panel="p", quoted=12)
end

@testitem "pdf_panel: a closed panel in the page's language, HTML only" setup=[PdfFixtures] tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    p = pdf_panel(["Konzept" => "/files/k.pdf#page=3", "/code/raw?path=docs/a%20b/plan.pdf"]; id="orig", assets=false)
    s = html(p)
    @test occursin(r"<aside id=\"orig\" class=\"htmxo-pdf-panel\" hidden", s)
    @test occursin("data-htmxo-pdf-viewer=\"\"", s) && occursin("data-htmxo-pdf-link=\"orig\"", s)   # its group is its id
    @test occursin("<label><input type=\"radio\" name=\"htmxo-pdf-document-orig\" value=\"/files/k.pdf\" checked=\"true\">Konzept</label>", s)
    @test occursin("value=\"/code/raw?path=docs/a%20b/plan.pdf\">plan.pdf</label>", s)               # named by its file
    @test occursin("href=\"/files/k.pdf\"", s)                                                       # "open file", the first
    @test occursin("aria-label=\"Document\"", s) && occursin("data-text-page=\"page {page} of {pages}\"", s)
    @test occursin("data-htmxo-pdfjs=\"\"", s)                                                       # PDF.js from where the page's libraries come
    # an app that rewrites the attribute to its own build still finds it
    @test haskey(HTMXObjects.HTMX.attrs(pdf_panel(; id="x", assets=false).content), Symbol("data-htmxo-pdfjs"))
    @test !occursin("window.htmxoPdf", s)                                                            # assets=false
    @test occursin("window.htmxoPdf", html(pdf_panel(; id="x")))                                     # carried by default
    @test occursin("data-htmxo-pdf-link=\"crosswalk\"", html(pdf_panel(; id="x", link="crosswalk", pdfjs="/vendor/pdfjs")))
    @test occursin("data-htmxo-pdfjs=\"/vendor/pdfjs/\"", html(pdf_panel(; id="x", pdfjs="/vendor/pdfjs", assets=false)))
    @test occursin("data-htmxo-pdfjs-resources-auto=\"\"", s)
    resources = html(pdf_panel(; id="x", pdfjs_resources="../support", assets=false))
    @test occursin("data-htmxo-pdfjs-resources=\"../support\"", resources)
    @test !occursin("data-htmxo-pdfjs-resources-auto", resources)
    @test !occursin("data-htmxo-pdfjs-resources", html(pdf_panel(; id="x", pdfjs_resources=nothing, assets=false)))
    for invalid in (:guess, "", false, (wasmUrl="/wasm/",))
        @test_throws ArgumentError pdf_panel(; id="x", pdfjs_resources=invalid)
    end
    @test occursin("<span class=\"htmxo-pdf-title\" data-htmxo-pdf-url=\"/one.pdf\">one.pdf</span>", html(pdf_panel("/one.pdf"; id="x", assets=false)))
    # Markdown leaves it out
    @test strip(to_markdown_string(h.div(h.p("Text"), p))) == "Text"
    # the page's language, or texts of one's own
    de = HTMXObjects._with_page_lang(() -> html(pdf_panel(; id="x", assets=false)), "de-DE")
    @test occursin("aria-label=\"Dokument\"", de) && occursin("data-text-page=\"Seite {page} von {pages}\"", de)
    @test occursin("aria-label=\"Document\"", HTMXObjects._with_page_lang(() -> html(pdf_panel(; id="x", assets=false)), "fr"))
    own = html(pdf_panel(; id="x", assets=false, texts=pdf_panel_texts(:de; label="Originale")))
    @test occursin("aria-label=\"Originale\"", own) && occursin(">Farben</button>", own)
    @test pdf_panel_texts(:de).not_found == "Die zitierten Worte stehen nicht auf dieser Seite"
    @test pdf_panel_texts(:de).search == "Suchen…" && pdf_panel_texts(:de).no_match == "Kein passendes Dokument"
    @test_throws ArgumentError pdf_panel_texts(:fr)
    @test_throws ArgumentError pdf_panel_texts(; page="Seite {seite}")
    @test_throws ArgumentError pdf_panel_texts(; label_typo="x")
    @test_throws ArgumentError pdf_panel(; id="x", texts=table_texts())
    @test_throws ArgumentError pdf_panel(["/a.pdf", "A" => "/a.pdf#page=2"]; id="x")                # listed twice
    @test_throws ArgumentError pdf_panel([42]; id="x")
    @test_throws ArgumentError pdf_panel(; id="")
end

@testitem "pdf_panel: PDF.js comes from where the page's other libraries do" setup=[PdfFixtures] tags=[:unit] begin
    # Snag vendor-pdfjs-for-bd3f7bb3: a page with vendored libraries still
    # loaded PDF.js from jsDelivr. A panel can arrive in a fragment, which does
    # not know the page's `assets`, so the shell names the copy for it.
    using HTMXObjects, HTTP
    import HTMXObjects: h, _PDFJS_VERSION
    shell(; kw...) = html(htmx(h.p("x"); kw...))
    template(module_url) = "<template id=\"htmxo-pdfjs\" data-htmxo-pdfjs-module=\"$module_url\"></template>"
    @test occursin(template("/vendor/pdfjs/build/pdf.min.js"), shell(; assets=:vendor))
    # a linked runtime's addresses carry the version, for a year-long cache
    @test occursin(template("../assets/vendor/pdfjs/build/pdf.min.js?v=$_PDFJS_VERSION"),
                   shell(; assets="../assets/vendor", runtime=:linked))
    @test occursin(template("vendor/pdfjs/build/pdf.min.js"),
                   html(h.head(vendor_head("vendor"; packages=(:htmx, :pdfjs))...)))
    # no template from the CDN: the panel's script knows that address
    @test !occursin("id=\"htmxo-pdfjs\"", shell())
    script = html(pdf_panel_script())
    @test occursin("'https://cdn.jsdelivr.net/npm/pdfjs-dist@$_PDFJS_VERSION/build/pdf.min.mjs'", script)
    @test !occursin("{{", script)
    # a record_base goes before the template's address, as before a link's
    moved = html(static_transform(htmx(h.p("x"); assets=:vendor), StaticExport(; record_base="/demo")))
    @test occursin("data-htmxo-pdfjs-module=\"/demo/vendor/pdfjs/build/pdf.min.js\"", moved)

    # The mount serves npm's files in npm's layout, its modules as `.js`.
    vendorfiles()
    package = HTMXObjects._vendor_file(:pdfjs)
    get(path) = dispatch(:GET, "/vendor/pdfjs/$path")
    for name in ("pdf", "pdf.worker")
        r = get("build/$name.min.js")
        @test r.status == 200 && HTTP.header(r, "Content-Type") == "text/javascript; charset=utf-8"
        @test r.body == read(joinpath(package, "build", "$name.min.mjs"))
    end
    for f in ("cmaps/UniJIS-UCS2-H.bcmap", "standard_fonts/FoxitSymbol.pfb", "standard_fonts/LiberationSans-Regular.ttf")
        @test get(f).body == read(joinpath(package, split(f, '/')...))
    end
    # The licences go with the maps and fonts they cover.
    @test get("cmaps/LICENSE.txt").status == 200 && get("standard_fonts/LICENSE_FOXIT.txt").status == 200
end

@testitem "pdf_panel: the document chooser is never a native select box" setup=[PdfFixtures] tags=[:unit] begin
    using HTMXObjects
    docs(n) = ["Document $i" => "/d$i.pdf" for i in 1:n]
    panel(n; kw...) = html(pdf_panel(docs(n); id="p", assets=false, kw...))
    chooser(s) = match(r"<div class=\"htmxo-pdf-documents\" data-htmxo-pdf-document=\"\" data-htmxo-pdf-pills=\"8\">(.*?)</div><div class=\"htmxo-pdf-controls\">"s, s)[1]
    @test all(n -> !occursin("<select", panel(n)) && !occursin("<option", panel(n)), 0:12)
    # none yet: an empty chooser, which a reference fills
    @test chooser(panel(0)) == ""
    # one: its title as text, carrying its address; no control
    one = html(pdf_panel(["Sammlungsbeschreibung, Stand März 2026" => "/unterlagen/lb"]; id="p", link="g", assets=false))
    @test chooser(one) == "<span class=\"htmxo-pdf-title\" data-htmxo-pdf-url=\"/unterlagen/lb\">Sammlungsbeschreibung, Stand März 2026</span>"
    @test !occursin("type=\"radio\"", one)
    # two to eight: radio_group's pills, named for the panel, the first chosen
    for n in (2, 8)
        c = chooser(panel(n))
        @test startswith(c, "<fieldset><legend>Documents</legend><label><input type=\"radio\" name=\"htmxo-pdf-document-p\" value=\"/d1.pdf\" checked=\"true\">Document 1</label>")
        @test count("type=\"radio\"", c) == n && count("checked", c) == 1 && !occursin("htmxo-choice", c)
    end
    # more: the searchable list, its field showing the first, its words the panel's
    many = chooser(panel(9))
    @test occursin("<fieldset class=\"htmxo-choice-list\" data-htmxo-choice-list=\"\"><legend>Documents</legend>", many)
    @test occursin("<span class=\"htmxo-choice-current\">Document 1</span>", many)
    @test occursin("placeholder=\"Search…\"", many) && occursin(">No matching document</p>", many)
    @test count("<input type=\"radio\" name=\"htmxo-pdf-document-p\"", many) == 9 && count("checked", many) == 1
    de = HTMXObjects._with_page_lang(() -> chooser(panel(9)), "de")
    @test occursin("<legend>Dokumente</legend>", de) && occursin("placeholder=\"Suchen…\"", de) && occursin(">Kein passendes Dokument</p>", de)
    own = chooser(panel(9; texts=pdf_panel_texts(; search="Find a file", no_match="None")))
    @test occursin("placeholder=\"Find a file\"", own) && occursin(">None</p>", own)
    # the words a reference's added document is drawn with
    s = panel(2)
    @test occursin("data-text-documents=\"Documents\"", s) && occursin("data-text-search=\"Search…\"", s) &&
          occursin("data-text-no-match=\"No matching document\"", s)
    # the controls stay together, the page line between its buttons
    @test occursin(r"<div class=\"htmxo-pdf-controls\"><span class=\"htmxo-pdf-pager\"><button type=\"button\" data-htmxo-pdf-step=\"-1\"[^>]*>‹</button><span class=\"htmxo-pdf-page-info\" data-htmxo-pdf-page-info=\"\"></span><button type=\"button\" data-htmxo-pdf-step=\"1\"[^>]*>›</button></span>", s)
end

@testitem "pdf_toggle and pdf_beside" setup=[PdfFixtures] tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    t = html(pdf_toggle("orig"))
    @test occursin("data-htmxo-pdf-toggle=\"orig\"", t) && occursin("aria-controls=\"orig\"", t)
    @test occursin("aria-pressed=\"false\"", t) && occursin(">Document</button>", t)
    @test occursin(">Dokument</button>", HTMXObjects._with_page_lang(() -> html(pdf_toggle("orig")), "de"))
    @test occursin(">Originale</button>", html(pdf_toggle("orig", "Originale"; class="secondary")))
    @test strip(to_markdown_string(h.div(h.p("a"), pdf_toggle("orig")))) == "a"
    b = html(pdf_beside(h.p("content"), pdf_panel(; id="orig", assets=false)))
    @test occursin(r"^<div class=\"htmxo-pdf-beside\" data-htmxo-pdf-beside=\"\" data-htmxo-pdf-placements=\"beside\" data-htmxo-pdf-placement=\"beside\" data-htmxo-pdf-default=\"beside\"><div class=\"htmxo-pdf-beside-content\"><p>content</p></div><aside id=\"orig\"", b)
end

@testitem "pdf_overlay and pdf_beside: where the panel stands, and the switch between placements" setup=[PdfFixtures] tags=[:unit] begin
    # Todo 0eqeadr (Claude:pdf-crosslinks, decision 0v6tyyq): a panel floating
    # over the page, on the right or below, with a switch; pdf_beside offers it too.
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    panel = pdf_panel(; id="quellen", assets=false)
    o = html(pdf_overlay(panel))
    @test occursin(r"^<div class=\"htmxo-pdf-float\" data-htmxo-pdf-float=\"\" data-htmxo-pdf-placements=\"right bottom\" data-htmxo-pdf-placement=\"right\" data-htmxo-pdf-default=\"right\"><aside id=\"quellen\"", o)
    @test occursin("data-htmxo-pdf-placement=\"bottom\" data-htmxo-pdf-default=\"bottom\"", html(pdf_overlay(panel; placement=:bottom)))
    @test occursin("data-htmxo-pdf-placements=\"bottom\" data-htmxo-pdf-placement=\"bottom\"", html(pdf_overlay(panel; placements=(:bottom,))))
    @test occursin("data-htmxo-pdf-placements=\"bottom right\"", html(pdf_overlay(panel; placements=[:bottom, :right])))
    @test occursin("class=\"htmxo-pdf-float page-pdf\"", html(pdf_overlay(panel; class="page-pdf")))
    @test strip(to_markdown_string(h.div(h.p("Text"), pdf_overlay(panel)))) == "Text"          # HTML only
    b = html(pdf_beside(h.p("x"), panel; placements=(:beside, :right, :bottom)))
    @test occursin("data-htmxo-pdf-placements=\"beside right bottom\" data-htmxo-pdf-placement=\"beside\" data-htmxo-pdf-default=\"beside\"", b)
    @test occursin("data-htmxo-pdf-placement=\"right\"", html(pdf_beside(h.p("x"), panel; placements=(:beside, :right), placement=:right)))
    @test strip(to_markdown_string(pdf_beside(h.p("x"), panel; placements=(:beside, :bottom)))) == "x"
    # refused: no placement, an unknown or repeated one, one beside nothing, a start not offered
    @test_throws ArgumentError pdf_overlay(panel; placements=())
    @test_throws ArgumentError pdf_overlay(panel; placements=(:beside, :right))
    @test_throws ArgumentError pdf_overlay(panel; placements=(:left,))
    @test_throws ArgumentError pdf_overlay(panel; placements=(:right, :right))
    @test_throws ArgumentError pdf_overlay(panel; placements=(:bottom,), placement=:right)
    @test_throws ArgumentError pdf_beside(h.p("x"), panel; placements=(:top,))
    @test_throws ArgumentError pdf_beside(h.p("x"), panel; placement=:right)
    # the panel's bar carries the switch, hidden until a place offers two placements
    s = html(panel)
    switch = match(r"<span class=\"htmxo-pdf-places\" role=\"group\" aria-label=\"Where the document stands\" data-htmxo-pdf-places=\"\" hidden=\"true\">(.*?)</span><button type=\"button\" data-htmxo-pdf-close"s, s)
    @test !isnothing(switch)
    buttons = collect(eachmatch(r"<button type=\"button\" data-htmxo-pdf-place=\"(\w+)\" aria-pressed=\"false\" aria-label=\"([^\"]+)\" title=\"[^\"]+\" hidden=\"true\"><svg ", switch[1]))
    @test [m[1] for m in buttons] == ["beside", "right", "bottom"]
    @test [m[2] for m in buttons] == ["Beside the text", "Over the page, on the right", "Over the page, below"]
    @test occursin("data-text-resize=\"Size of the document\"", s) && occursin("data-text-reopen=\"Show the document again\"", s)
    de = HTMXObjects._with_page_lang(() -> html(pdf_panel(; id="x", assets=false)), "de")
    @test occursin("aria-label=\"Wo das Dokument steht\"", de) && occursin("aria-label=\"Über der Seite, unten\"", de) &&
          occursin("data-text-reopen=\"Dokument wieder zeigen\"", de)
    own = html(pdf_panel(; id="x", assets=false, texts=pdf_panel_texts(; bottom="Unten", reopen="Wieder")))
    @test occursin("aria-label=\"Unten\"", own) && occursin("data-text-reopen=\"Wieder\"", own)
end

@testitem "pdf_ref and pdf_panel take HTML documents: an anchor, no pages" setup=[PdfFixtures] tags=[:unit] begin
    # Snag pdf-panel-shows-b0bebb33: a cited brief section or code range is an
    # HTML fragment, shown in the same panel as the PDFs.
    using HTMXObjects
    import HTMXObjects: h, to_markdown_string
    r = html(pdf_ref("(Methodik)", "/agents/a/briefs/b#annahmen"; kind=:html, panel="orig",
                     quoted="Fahrten je Zone folgen einer Poisson-Verteilung"))
    @test occursin("href=\"/agents/a/briefs/b#annahmen\"", r)             # the address as given, its anchor kept
    @test occursin("data-htmxo-pdf-url=\"/agents/a/briefs/b\"", r)         # the document: the address without it
    @test occursin("data-htmxo-pdf-kind=\"html\"", r) && occursin("data-htmxo-pdf-anchor=\"annahmen\"", r)
    @test !occursin("data-htmxo-pdf-page", r) && !occursin("#page=", r)
    key = match(r"data-htmxo-pdf-key=\"([^\"]+)\"", r)[1]
    # the anchor is part of the passage's key, as a PDF's page is
    @test !occursin(key, html(pdf_ref("x", "/agents/a/briefs/b#andere"; kind=:html, panel="orig",
                                      quoted="Fahrten je Zone folgen einer Poisson-Verteilung")))
    @test occursin(key, html(pdf_ref("x", "/agents/a/briefs/b#annahmen"; kind=:html, panel="orig",
                                     quoted="Fahrten je Zone folgen einer Poisson-Verteilung")))
    # no anchor: the document's top; a query stays part of the address
    code = html(pdf_ref("(L. 4–9)", "/code?path=src/m.jl&line=4-9"; kind=:html, panel="orig"))
    @test occursin("href=\"/code?path=src/m.jl&amp;line=4-9\"", code) && !occursin("data-htmxo-pdf-anchor", code)
    @test occursin("data-htmxo-pdf-document=\"m.jl\"", code)
    # a PDF reference is as before: its key does not change
    pdf = html(pdf_ref("(S. 12)", "/files/k.pdf"; page=12, panel="orig", quoted="Proben erhalten eine eindeutige Kennung"))
    @test occursin("href=\"/files/k.pdf#page=12\"", pdf) && !occursin("data-htmxo-pdf-kind", pdf)
    @test occursin("data-htmxo-pdf-key=\"$(HTMXObjects._thread_digest("/files/k.pdf#page=12\nProben erhalten eine eindeutige Kennung"))\"", pdf)
    @test occursin("href=\"/files/k.pdf#page=1\"", html(pdf_ref("x", "/files/k.pdf"; panel="orig", kind=:pdf)))
    @test strip(to_markdown_string(h.p("Siehe ", pdf_ref("Annahmen", "/m#a"; kind=:html, panel="p"), "."))) ==
          "Siehe [Annahmen](/m#a)."
    @test_throws ArgumentError pdf_ref("x", "/m#a"; kind=:html, panel="p", page=2)
    @test_throws ArgumentError pdf_ref("x", "/m"; kind=:word, panel="p")
    @test_throws ArgumentError pdf_ref("x", "/m.pdf"; panel="p", page=1.5)
    # the panel lists PDFs and HTML documents together; an HTML document says so
    one = html(pdf_panel((title="Methodik", url="/m#a", kind=:html); id="p", assets=false))
    @test occursin("<span class=\"htmxo-pdf-title\" data-htmxo-pdf-url=\"/m\" data-htmxo-pdf-kind=\"html\">Methodik</span>", one)
    @test occursin("data-text-not-in-document=\"The quoted words were not found in this document\"", one)
    pills = html(pdf_panel(["LB" => "/lb.pdf", (url="/plan.pdf",), (title="Methodik", url="/m", kind=:html)]; id="p", assets=false))
    @test occursin("value=\"/lb.pdf\" checked=\"true\">LB</label>", pills)
    @test occursin("value=\"/plan.pdf\">plan.pdf</label>", pills)                                     # a record, named by its file
    @test occursin("value=\"/m\" data-htmxo-pdf-kind=\"html\">Methodik</label>", pills)
    @test count("data-htmxo-pdf-kind", pills) == 1
    many = html(pdf_panel([i == 9 ? (title="Methodik", url="/m", kind=:html) : "/d$i.pdf" for i in 1:9]; id="p", assets=false))
    @test occursin("<input type=\"radio\" name=\"htmxo-pdf-document-p\" value=\"/m\" data-htmxo-pdf-kind=\"html\">", many)
    @test count("data-htmxo-pdf-kind", many) == 1
    @test pdf_panel_texts(:de).not_in_document == "Die zitierten Worte stehen nicht in diesem Dokument"
    @test_throws ArgumentError pdf_panel([(url="/m", kind=:word)]; id="p")
    @test_throws ArgumentError pdf_panel([(url="",)]; id="p")
    @test_throws ArgumentError pdf_panel([(url="/m", other=1)]; id="p")
    @test_throws ArgumentError pdf_panel([(url="/m", title=3)]; id="p")
    @test_throws ArgumentError pdf_panel(["/m", (url="/m#x", kind=:html)]; id="p")                  # listed twice
end

@testitem "pdf_panel in a static export loads the files the export wrote" setup=[PdfFixtures] tags=[:unit] begin
    using HTMXObjects, Treebars
    route!(PdfExportApp())
    vendorfiles()
    dir = joinpath(mktempdir(), "site")
    export_site(dir; pages=["/"])
    for f in ("pdfx_datei-lb.pdf", "pdfx_datei-anlage.pdf", "pdfx_datei-teil1.pdf", "pdfx_datei-teil9.pdf",
              "pdfx_pills.html", "pdfx_list.html")
        @test isfile(joinpath(dir, f))
    end
    @test read(joinpath(dir, "pdfx_datei-lb.pdf")) == PDF3
    index = read(joinpath(dir, "index.html"), String)
    # PDF.js goes with the panel, whole, and the page names it.
    @test occursin("data-htmxo-pdfjs-module=\"vendor/pdfjs/build/pdf.min.js?v=$(HTMXObjects._PDFJS_VERSION)\"", index)
    for (file, source) in HTMXObjects._vendor_files(:pdfjs)
        @test read(joinpath(dir, "vendor", split(file, '/')...)) == read(source)
    end
    tag(s, id) = match(Regex("<a [^>]*id=\"$id\"[^>]*>"), s).match
    # a reference: its link and its file name the written file
    r3 = tag(index, "r3")
    @test occursin("href=\"pdfx_datei-lb.pdf#page=3\"", r3) && occursin("data-htmxo-pdf-url=\"pdfx_datei-lb.pdf\"", r3)
    # a file the panel does not list keeps the title the live page gives it
    r2 = tag(index, "r2")
    @test occursin("data-htmxo-pdf-url=\"pdfx_datei-anlage.pdf\"", r2) && occursin("data-htmxo-pdf-document=\"anlage\"", r2)
    # the lone document and the "open file" link
    @test occursin("<span class=\"htmxo-pdf-title\" data-htmxo-pdf-url=\"pdfx_datei-lb.pdf\">Sammlungsbeschreibung</span>", index)
    @test occursin(r"<a [^>]*data-htmxo-pdf-file=\"\"[^>]*>", index) &&
          occursin("href=\"pdfx_datei-lb.pdf\"", match(r"<a [^>]*data-htmxo-pdf-file=\"\"[^>]*>", index).match)
    # pills and a searchable list: each document's radio names its written file
    pills = read(joinpath(dir, "pdfx_pills.html"), String)
    @test occursin("value=\"pdfx_datei-lb.pdf\" checked=\"true\">LB</label>", pills)
    @test occursin("value=\"pdfx_datei-anlage.pdf\">Anlage</label>", pills)
    list = read(joinpath(dir, "pdfx_list.html"), String)
    @test count(r"<input type=\"radio\" name=\"htmxo-pdf-document-list\" value=\"pdfx_datei-teil\d\.pdf\"", list) == 9
    # an HTML document: the panel loads the fragment the export wrote below hx/,
    # the reference's link names the page (snag pdf-panel-shows-b0bebb33)
    rh = tag(index, "rh")
    @test occursin("data-htmxo-pdf-url=\"hx/pdfx_text.html\"", rh) && occursin("href=\"pdfx_text.html#methodik\"", rh)
    @test occursin("data-htmxo-pdf-kind=\"html\"", rh)
    fragment = read(joinpath(dir, "hx", "pdfx_text.html"), String)
    @test occursin("<h2 id=\"methodik\">Methodik</h2>", fragment) && !occursin("<html", fragment)
    @test occursin("<html", read(joinpath(dir, "pdfx_text.html"), String))
    @test occursin("value=\"hx/pdfx_text.html\" data-htmxo-pdf-kind=\"html\">Text</label>", pills)
    @test "hx/pdfx_text.html" in HTMXObjects._site_references(index)
    # no panel is left with an address of the live app
    for page in (index, pills, list)
        @test !occursin("data-htmxo-pdf-url=\"/", page) && !occursin("value=\"/pdfx", page)
    end
    # the reference check reads a panel's addresses, so one that escaped the walk fails the export
    @test "pdfx_datei-lb.pdf" in HTMXObjects._site_references(index)
    @test HTMXObjects._site_references("<span data-htmxo-pdf-url=\"/x\">x</span>") == ["/x"]
    # a request-scoped export puts its record_base before them, as before a link
    spec = StaticExport(; record_base="/demo")
    page = String(dispatch(:GET, "/"; static=spec).body)
    @test occursin("data-htmxo-pdf-url=\"/demo/pdfx_datei/lb\"", tag(page, "r3")) &&
          occursin("href=\"/demo/pdfx_datei/lb#page=3\"", tag(page, "r3"))
    @test occursin("data-htmxo-pdf-url=\"/demo/pdfx_datei/lb\">Sammlungsbeschreibung</span>", page)
    @test occursin("value=\"/demo/pdfx_datei/anlage\">Anlage</label>",
                   String(dispatch(:GET, "/pdfx_pills"; static=spec).body))
    @test occursin("data-htmxo-pdf-url=\"/demo/hx/pdfx_text\"", tag(page, "rh")) &&
          occursin("href=\"/demo/pdfx_text#methodik\"", tag(page, "rh"))
    @test occursin("value=\"/demo/hx/pdfx_text\" data-htmxo-pdf-kind=\"html\">Text</label>",
                   String(dispatch(:GET, "/pdfx_pills"; static=spec).body))
    # the live page keeps the app's addresses
    live = String(dispatch(:GET, "/").body)
    @test occursin("data-htmxo-pdf-url=\"/pdfx_datei/lb\">Sammlungsbeschreibung</span>", live)
    @test occursin("data-htmxo-pdf-url=\"/pdfx_datei/anlage\"", tag(live, "r2"))
    @test occursin("value=\"/pdfx_datei/anlage\">Anlage</label>", String(dispatch(:GET, "/pdfx_pills").body))
end

@testitem "pdf_panel browser: an exported panel served from a subdirectory shows the files the export wrote" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    # Snag pdf-panel-static-81f73b0d: served from /demo/, the exported panel
    # fetched the live /unterlagen/lb outside the bundle and showed no page.
    using HTMXObjects, HTTP, Sockets, Treebars
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        route!(PdfExportApp())
        vendorfiles()
        dir = joinpath(mktempdir(), "site")
        export_site(dir; pages=["/"])
        driver = raw"""<script>
        window.addEventListener('load', async function () {
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            const tick = () => fetch('/tick').then(r => r.text());
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await tick(); return cond(); };
            const aside = document.getElementById('orig'), view = aside.querySelector('[data-htmxo-pdf-pages]');
            const line = () => aside.querySelector('[data-htmxo-pdf-page-info]').textContent;
            const note = () => aside.querySelector('[data-htmxo-pdf-note]').textContent;
            const href = () => aside.querySelector('[data-htmxo-pdf-file]').getAttribute('href');
            const page = n => aside.querySelector('.htmxo-pdf-page[data-htmxo-pdf-page="' + n + '"]');
            const drawn = n => page(n) && page(n).hasAttribute('data-htmxo-pdf-drawn');
            const busy = () => view.getAttribute('aria-busy') === 'true';
            const shown = () => aside.htmxoPdfFile && aside.htmxoPdfFile.url;
            const radios = () => aside.querySelectorAll('[data-htmxo-pdf-document] input[type="radio"]');
            const radio = url => aside.querySelector('[data-htmxo-pdf-document] input[value="' + url + '"]');
            const seen = () => ({line: line(), note: note(), href: href(), busy: busy(), shown: shown(),
                                 hidden: aside.hidden, radios: Array.from(radios(), r => r.value)});
            const settled = (url, n) => wait(() => !busy() && shown() === url && drawn(n) && line() === 'page ' + n + ' of 3');
            try {
                // the toggle opens the lone document: the file the export wrote
                document.getElementById('toggle').click();
                await settled('pdfx_datei-lb.pdf', 1);
                check('toggle-shows-written-file', !aside.hidden && shown() === 'pdfx_datei-lb.pdf' &&
                      line() === 'page 1 of 3' && note() === '', seen());
                // a reference goes to its passage in that file, and marks it
                document.getElementById('r3').click();
                await settled('pdfx_datei-lb.pdf', 3);
                await wait(() => aside.querySelector('.htmxo-pdf-hit[data-htmxo-pdf-active]'));
                check('ref-marks-passage', line() === 'page 3 of 3' && href() === 'pdfx_datei-lb.pdf#page=3' &&
                      aside.querySelector('.htmxo-pdf-hit[data-htmxo-pdf-active]'), seen());
                // a reference to a file the panel does not list adds it, titled as the live page titles it
                document.getElementById('r2').click();
                await settled('pdfx_datei-anlage.pdf', 2);
                const added = radio('pdfx_datei-anlage.pdf');
                check('unlisted-added', radios().length === 2 && added && added.checked &&
                      added.closest('label').textContent.trim() === 'anlage', seen());
                // the first document's pill: the same file, not a second entry for it
                radio('pdfx_datei-lb.pdf').closest('label').click();
                await settled('pdfx_datei-lb.pdf', 1);
                check('pill-back', radios().length === 2 && radio('pdfx_datei-lb.pdf').checked && note() === '', seen());
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        </script>"""
        index = joinpath(dir, "index.html")
        write(index, replace(read(index, String), "</body>" => driver * "</body>"))
        types = Dict(".html" => "text/html; charset=utf-8", ".js" => "text/javascript", ".css" => "text/css",
                     ".pdf" => "application/pdf", ".woff2" => "font/woff2", ".svg" => "image/svg+xml")
        requested = String[]
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        # The bundle below /demo/, as a static server holds it; nothing else is there.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.unescapeuri(HTTP.URI(req.target).path)
            path == "/tick" && return (sleep(0.05); HTTP.Response(200, "ok"))
            push!(requested, path)
            file = startswith(path, "/demo/") ? joinpath(dir, path[7:end]) : ""
            isfile(file) || return HTTP.Response(404)
            HTTP.Response(200, ["Content-Type" => get(types, last(splitext(file)), "application/octet-stream")], read(file))
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --virtual-time-budget=120000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/demo/index.html`; timeout=180)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel export browser: ", line)
                end
                @test count(==('\n'), checks[1]) + 1 == 4
            end
            # every file the page asked for is in the bundle, the PDFs among them
            outside = filter(p -> !startswith(p, "/demo/") && p != "/favicon.ico", requested)
            @test isempty(outside)
            isempty(outside) || println("pdf_panel export browser: requests outside the bundle: ", outside)
            @test "/demo/pdfx_datei-lb.pdf" in requested && "/demo/pdfx_datei-anlage.pdf" in requested
            @test "/demo/vendor/pdfjs/build/pdf.min.js" in requested && "/demo/vendor/pdfjs/build/pdf.worker.min.js" in requested
        finally
            close(server)
        end
    end
end

@testitem "pdf_panel browser: hover lights, only a click moves" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        pdf = tiny_pdf(PDF_PAGES)
        ref(id, text; kw...) = pdf_ref(text, "/doc.pdf"; panel="orig", id, kw...)
        two_lines = "every collector and of everyone who works with samples"
        parts = ["Each", "qualified bidder shall supply", "the survey and the map",
                 "together with two references", "for a final review marked", "OK"]
        span_pdf = tiny_pdf(vcat([["Cover"]],
            [["Booklet header", part, "Quality control footer"] for part in parts], [["OK"]]))
        span_ref = pdf_ref("Clause, pp. 2–7", "/span.pdf"; page=2:7, panel="orig", id="span-ref",
                           quoted=join(parts, " "), key="clause", hue=4)
        content = h.div(; id="content")(
            h.p(ref("a", "(p. 1)"; page=1, quoted=two_lines), " Sample tracking is everyone's task."),
            h.p("Records go to the shared catalog ", ref("b", "(p. 2)"; page=2, quoted="reported to the shared catalog"), "."),
            h.p("As above ", ref("c", "(ibid.)"; page=1, quoted=two_lines), "; ",
                ref("d", "(missing)"; page=2, quoted="This sentence is not in the document at all"), "; ",
                ref("e", "the reporting page"; page=2), "; ",
                pdf_ref("elsewhere", "/doc.pdf"; panel="nowhere", id="nowhere", quoted="words that are elsewhere")),
            # a row of a linked table: the row names the passage, its reference does not
            sortable_table(["Requirement"], [h.tr(h.td(ref("row-ref", "LB 2"; page=2, key="req-1",
                    quoted="The record names the material collected")); data_htmxo_link_key="req-1", id="row")];
                link="orig-link", id="reqs"),
            h.template(; id="late")(ref("f", "(late)"; page=1, quoted="Other text on the first page")),
            h.template(; id="late-span")(span_ref),
            sortable_table(["Clause"], [h.tr(h.td("Review "; id="span-cell"); data_htmxo_link_key="clause",
                id="span-row")]; link="orig-link", id="span-table"),
            pdf_ref("Last page of the clause", "/span.pdf"; page=7, panel="orig", id="span-last"),
            pdf_ref("Incomplete quotation", "/span.pdf"; page=3:7, panel="orig",
                    quoted=parts[2] * " OK", key="missing-middle"),
            h.div(; style="height: 3000px"))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
            const checks = [];
            const check = (name, ok) => checks.push([name, Boolean(ok)]);
            // Each wait asks the server, which answers after 50 ms: Chrome's
            // virtual clock cannot outrun PDF.js's real work.
            const tick = () => fetch('/tick').then(r => r.text());
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await tick(); return cond(); };
            const events = [], gotos = [];
            document.addEventListener('htmxo:link', e => events.push(e.detail));
            document.addEventListener('htmxo:pdf-goto', e => gotos.push(e.detail.key));
            const aside = document.getElementById('orig'), beside = aside.closest('[data-htmxo-pdf-beside]');
            const ref = id => document.getElementById(id), key = id => ref(id).dataset.htmxoPdfKey;
            const hits = k => [...aside.querySelectorAll('.htmxo-pdf-hit')].filter(x => x.dataset.htmxoPdfKey === k);
            const lit = el => el.hasAttribute('data-htmxo-pdf-lit'), active = el => el.hasAttribute('data-htmxo-pdf-active');
            const over = (el, from) => el.dispatchEvent(new PointerEvent('pointerover', {bubbles: true, relatedTarget: from || null}));
            const note = () => aside.querySelector('[data-htmxo-pdf-note]').textContent;
            const pageLine = () => aside.querySelector('[data-htmxo-pdf-page-info]').textContent;
            const bar = aside.querySelector('.htmxo-pdf-bar');
            const inPanel = el => {
                const r = el.getBoundingClientRect();
                return r.top >= bar.getBoundingClientRect().bottom && r.bottom <= aside.getBoundingClientRect().bottom;
            };
            const unmodified = el => new Promise(ok => {   // whether the panel took a click on `el`
                el.addEventListener('click', e => { ok(e.defaultPrevented); e.preventDefault(); }, {once: true});
            });
            try {
                // closed at first; every reference lightly highlighted
                check('closed', aside.hidden && !beside.hasAttribute('data-htmxo-pdf-open'));
                check('toggle-unpressed', ref('toggle').getAttribute('aria-pressed') === 'false');
                check('chip-tinted', getComputedStyle(ref('a')).backgroundColor !== 'rgba(0, 0, 0, 0)');
                check('same-passage-same-key', key('a') === key('c') && key('a') !== key('b'));
                // pointing at a reference lights it and its twin; nothing opens or scrolls
                const y0 = scrollY;
                over(ref('a'));
                const said = events[events.length - 1];
                check('hover-announces', said && said.group === 'orig-link' && said.keys.join() === key('a') && said.source === ref('a'));
                check('hover-lights-twin', lit(ref('c')) && !lit(ref('b')));
                check('hover-no-open', aside.hidden && scrollY === y0);
                over(document.body, ref('a'));
                check('hover-ends', !lit(ref('c')) && events[events.length - 1].keys.length === 0);
                // a click opens the panel beside the text at the passage, marked most strongly,
                // the reference staying where it was on screen
                const before = ref('b').getBoundingClientRect().top;
                ref('b').click();
                check('opened', !aside.hidden && beside.hasAttribute('data-htmxo-pdf-open') && ref('toggle').getAttribute('aria-pressed') === 'true');
                check('held', Math.abs(ref('b').getBoundingClientRect().top - before) < 2);
                check('beside', aside.getBoundingClientRect().left >= ref('content').getBoundingClientRect().right);
                await wait(() => hits(key('b')).some(active) && pageLine() !== '' &&
                    aside.querySelector('.htmxo-pdf-page[data-htmxo-pdf-page="2"][data-htmxo-pdf-drawn]'));
                check('b-marked', hits(key('b')).length === 1 && active(hits(key('b'))[0]) && active(ref('b')));
                const page2 = aside.querySelector('.htmxo-pdf-page[data-htmxo-pdf-page="2"]');
                check('b-part-of-its-line', hits(key('b'))[0].getBoundingClientRect().width < 0.5 * page2.getBoundingClientRect().width);
                check('b-in-view', inPanel(hits(key('b'))[0]));
                check('page-line', pageLine() === 'page 2 of 2');
                check('note-empty', note() === '');
                check('two-pages', aside.querySelectorAll('.htmxo-pdf-page').length === 2);
                // another reference to the file keeps its pages laid out as they are
                const laidOut = aside.querySelector('.htmxo-pdf-page');
                ref('b').click();
                await wait(() => pageLine() === 'page 2 of 2' && hits(key('b')).some(active));
                for (let i = 0; i < 6; i++) await tick();   // a new layout would have replaced the pages by now
                check('no-relayout', aside.querySelector('.htmxo-pdf-page') === laidOut);
                // a's passage on page 1: one mark for both references, over two lines, in their colour
                await wait(() => hits(key('a')).length > 0);
                check('a-two-lines', hits(key('a')).length === 2);
                check('a-colour', hits(key('a'))[0].dataset.htmxoPdfHue === ref('a').dataset.htmxoPdfHue);
                // pointing at a reference while open lights its mark and scrolls nothing, even after a pause
                const s0 = aside.scrollTop, y1 = scrollY;
                over(ref('a'));
                check('hover-lights-mark', hits(key('a')).every(lit));
                for (let i = 0; i < 8; i++) await tick();
                check('hover-no-scroll', aside.scrollTop === s0 && scrollY === y1);
                over(document.body, ref('a'));
                check('hover-mark-ends', !hits(key('a')).some(lit));
                // pointing at a mark lights its references and scrolls nothing
                hits(key('a'))[0].dispatchEvent(new MouseEvent('mouseover', {bubbles: true}));
                check('mark-lights-refs', lit(ref('a')) && lit(ref('c')) && !lit(ref('b')));
                check('mark-hover-no-scroll', aside.scrollTop === s0 && scrollY === y1);
                aside.dispatchEvent(new MouseEvent('mouseleave'));
                check('mark-hover-ends', !lit(ref('a')));
                // a linked table row lights the passage keyed like it; its reference says nothing itself
                await wait(() => hits('req-1').length > 0);
                const n0 = events.length;
                over(ref('row-ref'));
                const fromRow = events.slice(n0);
                check('row-lights-mark', hits('req-1').length === 1 && lit(hits('req-1')[0]) && lit(ref('row-ref')));
                check('row-speaks-once', fromRow.length === 1 && fromRow[0].source === ref('row'));
                over(document.body, ref('row-ref'));
                // pointing at the passage lights the row; a click on it, its reference in view, scrolls nothing
                scrollTo(0, 0);
                await tick();
                hits('req-1')[0].dispatchEvent(new MouseEvent('mouseover', {bubbles: true}));
                check('mark-lights-row', ref('row').dataset.htmxoLinked === '' && lit(ref('row-ref')));
                hits('req-1')[0].click();
                check('mark-click-stays', scrollY === 0 && ref('row-ref').hasAttribute('data-htmxo-pdf-flash') && ref('row').dataset.htmxoLinked === '');
                aside.dispatchEvent(new MouseEvent('mouseleave'));
                check('mark-row-ends', !('htmxoLinked' in ref('row').dataset));
                // the panel stays in view while the page scrolls by
                scrollTo(0, document.body.scrollHeight);
                await tick();
                const top = aside.getBoundingClientRect().top;
                check('sticky', top >= 0 && top < 40 && aside.getBoundingClientRect().bottom <= innerHeight + 1);
                // a click on a mark goes to its reference, flashed
                hits(key('a'))[0].click();
                const r = ref('a').getBoundingClientRect();
                check('mark-goes', r.top >= 0 && r.bottom <= innerHeight && ref('a').hasAttribute('data-htmxo-pdf-flash'));
                check('goto-event', gotos.join() === 'req-1,' + key('a'));
                check('mark-gone-to', hits(key('a')).every(active) && !active(hits(key('b'))[0]));
                // quoted words the page lacks: the page's top, and the note says so
                ref('d').click();
                await wait(() => note() === 'The quoted words were not found on this page');
                check('not-found', note() === 'The quoted words were not found on this page');
                // a reference without quoted words: its page's top, no note, no passage gone to
                ref('e').click();
                await wait(() => note() === '');
                check('page-ref', note() === '' && !aside.querySelector('.htmxo-pdf-hit[data-htmxo-pdf-active]'));
                // a reference that arrives later is marked on the page drawn
                ref('a').click();
                await wait(() => hits(key('a')).some(active) && pageLine() === 'page 1 of 2');
                const late = document.getElementById('late').content.firstElementChild.cloneNode(true);
                ref('content').appendChild(late);
                late.dispatchEvent(new CustomEvent('htmx:load', {bubbles: true}));
                await wait(() => hits(key('f')).length > 0);
                check('late-marked', hits(key('f')).length === 1);
                if (!hits(key('f')).length) check('late-debug ' + JSON.stringify({tasks: aside.htmxoPdfFile.boxes.map(e => !!e.task),
                    drawn: aside.htmxoPdfFile.boxes.map(e => Array.from(e.drawn)), f: key('f'), url: ref('f').dataset.htmxoPdfUrl,
                    refs: document.querySelectorAll('[data-htmxo-pdf-panel="orig"]').length, hits: aside.querySelectorAll('.htmxo-pdf-hit').length}), false);
                // colours off: only the passages pointed at and gone to show
                aside.querySelector('[data-htmxo-pdf-colours]').click();
                check('colours-off', aside.dataset.htmxoPdfHues === 'off' && getComputedStyle(hits(key('f'))[0]).visibility === 'hidden' &&
                    getComputedStyle(hits(key('a'))[0]).visibility === 'visible');
                aside.querySelector('[data-htmxo-pdf-colours]').click();
                check('colours-on', getComputedStyle(hits(key('f'))[0]).visibility === 'visible');
                // the bar's next page
                aside.querySelector('[data-htmxo-pdf-step="1"]').click();
                check('step', pageLine() === 'page 2 of 2');
                // a modified click, and a reference whose panel is not on the page, open the file itself
                const ctrl = unmodified(ref('b'));
                ref('b').dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, ctrlKey: true}));
                check('modified-click-own', !(await ctrl) && !active(ref('b')));
                const lone = unmodified(ref('nowhere'));
                ref('nowhere').click();
                check('no-panel-own', !(await lone));
                // closed: the content has the whole width, nothing gone to
                aside.querySelector('[data-htmxo-pdf-close]').click();
                check('closed-again', aside.hidden && !beside.hasAttribute('data-htmxo-pdf-open') &&
                    ref('toggle').getAttribute('aria-pressed') === 'false' && !active(ref('a')));
                // the toggle opens it as it was
                ref('toggle').click();
                check('reopened', !aside.hidden && aside.querySelectorAll('.htmxo-pdf-page').length === 2 && ref('toggle').getAttribute('aria-pressed') === 'true');
                // Discover the citation from its last page, with its beginning off screen.
                ref('span-last').click();
                const pages = aside.querySelector('[data-htmxo-pdf-pages]');
                const box = n => pages.querySelector('.htmxo-pdf-page[data-htmxo-pdf-page="' + n + '"]');
                const ready = () => !pages.hasAttribute('aria-busy');
                await wait(() => ready() && box(7)?.hasAttribute('data-htmxo-pdf-drawn') &&
                    !box(2).hasAttribute('data-htmxo-pdf-drawn'));
                const lateSpan = ref('late-span').content.firstElementChild.cloneNode(true);
                ref('span-cell').appendChild(lateSpan);
                lateSpan.dispatchEvent(new CustomEvent('htmx:load', {bubbles: true}));
                const part = n => box(n).querySelector('.htmxo-pdf-hit[data-htmxo-pdf-key="clause"]');
                await wait(() => part(7));
                check('span-last-visible-first', part(7) && !part(2) && !box(2).hasAttribute('data-htmxo-pdf-drawn'));
                // Visit each intervening page. All marks cover the second line (the body).
                const visit = async n => {
                    window.htmxoPdf.show(aside, {url: '/span.pdf', page: n});
                    await wait(ready);
                };
                for (let n = 6; n >= 3; n--) await visit(n);
                // A wrapped document chooser can cover the panel's usual landing position.
                bar.style.minHeight = (aside.clientHeight / 2) + 'px';
                lateSpan.click();
                await wait(() => ready() && part(2) && active(part(2)));
                check('span-click-opens-start', pageLine() === 'page 2 of 8' && inPanel(part(2)) &&
                    lateSpan.getAttribute('href') === '/span.pdf#page=2');
                const all = hits('clause');
                check('span-each-page-once', all.length === 6 && [2,3,4,5,6,7].every(n => part(n)) && all.every(active));
                check('span-missing-middle', hits('missing-middle').length === 1 && box(3).contains(hits('missing-middle')[0]));
                check('span-body-including-short-ends', all.every(el => el.style.top === part(3).style.top &&
                    el.dataset.htmxoPdfHue === '4') && part(2).offsetWidth < part(3).offsetWidth &&
                    part(7).offsetWidth < part(2).offsetWidth);
                const spanScroll = aside.scrollTop;
                over(lateSpan);
                check('span-row-lights-every-part', all.every(lit) && aside.scrollTop === spanScroll);
                over(document.body, lateSpan);
                await visit(8);
                check('span-stops-at-last', !part(8) && hits('clause').length === 6);
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(pdf_toggle("orig"; id="toggle"),
                pdf_beside(content, pdf_panel(["Fixture" => "/doc.pdf"]; id="orig", link="orig-link"))), driver;
            extra_head=(sortable_table_js(), sortable_table_styles()),
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) :
            path == "/doc.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) :
            path == "/span.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], span_pdf) :
            path == "/tick" ? (sleep(0.05); HTTP.Response(200, "ok")) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --virtual-time-budget=120000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`; timeout=180)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel browser: ", line)
                end
                @test count(==('\n'), checks[1]) + 1 == 52
            end
        finally
            close(server)
        end
    end
end

@testitem "pdf_panel browser: the document chooser grows from a title to pills to a searchable list" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        pdf = tiny_pdf(PDF_PAGES)
        long = "Sammlungsbeschreibung, Stand März 2026, mit allen Anlagen, Messwerten und Beschreibungen der Materialien"
        content = h.div(; id="content")(
            h.p(pdf_toggle("one"; id="tone"), " ", pdf_ref("(Konzept)", "/b.pdf"; panel="one", id="rb", document="Konzept")),
            h.p(pdf_ref("(Ninth)", "/d9.pdf"; panel="eight", id="r9", document="Ninth"), " ",
                pdf_ref("(Later)", "/m13.pdf"; panel="many", id="r13")),
            h.div(; style="height: 1500px"))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
            const checks = [];
            const check = (name, ok) => checks.push([name, Boolean(ok)]);
            const LONG = document.getElementById('long').textContent;
            const panel = id => document.getElementById(id), ref = id => document.getElementById(id);
            const box = id => panel(id).querySelector('[data-htmxo-pdf-document]');
            const radios = id => [...box(id).querySelectorAll('input[type="radio"]')];
            const checkedUrl = id => (radios(id).find(r => r.checked) || {}).value;
            const shown = id => panel(id).htmxoPdfFile && panel(id).htmxoPdfFile.url;
            const field = id => box(id).querySelector('.htmxo-choice-current').textContent;
            const titles = id => radios(id).map(r => r.closest('label').textContent.trim());
            const oneLine = id => { const bar = panel(id).querySelector('.htmxo-pdf-bar');
                const a = bar.querySelector('[data-htmxo-pdf-step="-1"]').getBoundingClientRect();
                const b = bar.querySelector('[data-htmxo-pdf-step="1"]').getBoundingClientRect();
                return Math.abs(a.top - b.top) < 2 && bar.scrollWidth <= bar.clientWidth + 1; };
            try {
                check('no-select', document.querySelectorAll('select').length === 0);
                // one document: its title, no control; the toggle opens it
                const title = box('one').querySelector('.htmxo-pdf-title');
                check('one-title', title && title.textContent === LONG && radios('one').length === 0);
                ref('tone').click();
                check('one-opens', !panel('one').hidden && shown('one') === '/a.pdf');
                check('one-fits', oneLine('one') && title.scrollWidth <= title.clientWidth + 1);
                // a reference to a file not listed: a row of pills, the new file chosen
                ref('rb').click();
                check('one-to-pills', radios('one').length === 2 && box('one').querySelector('fieldset > legend').textContent === 'Documents' &&
                    checkedUrl('one') === '/b.pdf' && shown('one') === '/b.pdf');
                check('pill-titles', titles('one').join('|') === LONG + '|Konzept');
                const pill = radios('one')[1].closest('label');
                check('pill-look', getComputedStyle(pill).borderTopLeftRadius !== '0px' && getComputedStyle(radios('one')[1]).opacity === '0');
                check('pills-fit', oneLine('one'));
                // a pill's click shows its document
                radios('one')[0].closest('label').click();
                check('pill-chooses', checkedUrl('one') === '/a.pdf' && shown('one') === '/a.pdf');
                // eight documents are pills; a ninth makes them a searchable list
                check('eight-pills', radios('eight').length === 8 && !box('eight').querySelector('.htmxo-choice-list'));
                ref('r9').click();
                check('eight-to-list', box('eight').querySelector('.htmxo-choice-list') && radios('eight').length === 9 &&
                    checkedUrl('eight') === '/d9.pdf' && field('eight') === 'Ninth' && shown('eight') === '/d9.pdf');
                const list = box('eight').querySelector('.htmxo-choice-panel');
                box('eight').querySelector('.htmxo-choice-field').click();
                check('list-opens', list.matches(':popover-open'));
                const search = list.querySelector('.htmxo-choice-search');
                search.value = 'D3';
                search.dispatchEvent(new Event('input', {bubbles: true}));
                check('list-filters', [...list.querySelectorAll('.htmxo-choice-option')].filter(o => !o.classList.contains('htmxo-choice-out')).length === 1);
                search.dispatchEvent(new KeyboardEvent('keydown', {key: 'Enter', bubbles: true, cancelable: true}));
                check('list-chooses', checkedUrl('eight') === '/d3.pdf' && shown('eight') === '/d3.pdf' && field('eight') === 'D3' &&
                    !list.matches(':popover-open'));
                // a list drawn by the server: a row's click shows its document; a reference adds a row
                box('many').querySelector('.htmxo-choice-field').click();
                box('many').querySelector('input[value="/m5.pdf"]').closest('label').click();
                check('many-chooses', checkedUrl('many') === '/m5.pdf' && shown('many') === '/m5.pdf' && field('many') === 'Many 5');
                ref('r13').click();
                check('many-adds-row', radios('many').length === 13 && checkedUrl('many') === '/m13.pdf' && field('many') === 'm13.pdf' &&
                    shown('many') === '/m13.pdf');
                // each panel keeps its own choice
                check('own-choice', checkedUrl('one') === '/a.pdf' && checkedUrl('eight') === '/d3.pdf');
                check('still-no-select', document.querySelectorAll('select').length === 0);
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(h.div(; id="long", hidden=true)(long),
                pdf_beside(content, pdf_panel([long => "/a.pdf"]; id="one")),
                pdf_panel(["D$i" => "/d$i.pdf" for i in 1:8]; id="eight"),
                pdf_panel(["Many $i" => "/m$i.pdf" for i in 1:12]; id="many")), driver;
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) :
            endswith(path, ".pdf") ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --virtual-time-budget=20000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`; timeout=120)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel chooser browser: ", line)
                end
                @test count(==('\n'), checks[1]) + 1 == 18
            end
        finally
            close(server)
        end
    end
end

@testitem "pdf_panel browser: a document chosen in the chooser opens at its first page" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        pdf = tiny_pdf([PDF_PAGES; [["Section 3: Records",
                                     "Every sample is kept for two weeks in the shared collection."]]])
        content = h.div(; id="content")(
            h.p("Records ", pdf_ref("(LB, p. 3)", "/lb.pdf"; page=3, panel="orig", id="r3",
                                    quoted="kept for two weeks in the shared collection"), "."),
            h.p("Reports ", pdf_ref("(LB 2, p. 2)", "/lb2.pdf"; page=2, panel="orig", id="r2",
                                    quoted="reported to the shared catalog"), "."),
            h.div(; style="height: 1500px"))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            const tick = () => fetch('/tick').then(r => r.text());
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await tick(); return cond(); };
            const aside = document.getElementById('orig'), view = aside.querySelector('[data-htmxo-pdf-pages]');
            const line = () => aside.querySelector('[data-htmxo-pdf-page-info]').textContent;
            const href = () => aside.querySelector('[data-htmxo-pdf-file]').getAttribute('href');
            const page = n => aside.querySelector('.htmxo-pdf-page[data-htmxo-pdf-page="' + n + '"]');
            const drawn = n => page(n) && page(n).hasAttribute('data-htmxo-pdf-drawn');
            const busy = () => view.getAttribute('aria-busy') === 'true';
            const radio = url => aside.querySelector('[data-htmxo-pdf-document] input[value="' + url + '"]');
            const shown = () => aside.htmxoPdfFile && aside.htmxoPdfFile.url;
            // page n's top in the panel's upper third: the panel is at that page
            const at = n => { const top = page(n).getBoundingClientRect().top - aside.getBoundingClientRect().top;
                              return top >= 0 && top < aside.clientHeight / 3; };
            const seen = () => ({line: line(), href: href(), busy: busy(), pages: view.children.length,
                                 scrollTop: aside.scrollTop, shown: shown(), drawn1: drawn(1)});
            const settled = (url, n) => wait(() => !busy() && shown() === url && drawn(n) && line() === 'page ' + n + ' of 3');
            // every page's canvas is an image named by its place in the file
            const names = () => Array.from(view.querySelectorAll('.htmxo-pdf-page > canvas'),
                                           c => c.getAttribute('role') + ' ' + c.getAttribute('aria-label')).join(', ');
            try {
                // the first file, gone to its third page by a reference
                document.getElementById('r3').click();
                await settled('/lb.pdf', 3);
                check('page-names', names() === 'img page 1 of 3, img page 2 of 3, img page 3 of 3', names());
                check('lb-page-3', line() === 'page 3 of 3' && at(3) && aside.scrollTop > 0 && drawn(1), seen());
                // the other file's pill: at once the old pages, page line and place are gone
                radio('/lb2.pdf').closest('label').click();
                check('switch-at-once', radio('/lb2.pdf').checked && href() === '/lb2.pdf#page=1' && line() === '' &&
                    view.children.length === 0 && aside.scrollTop === 0 && busy(), seen());
                // what the reporter waited for holds only once the new file is shown, at page 1
                await wait(() => href() === '/lb2.pdf#page=1' && line().startsWith('page') && drawn(1));
                check('reporter-wait', line() === 'page 1 of 3' && shown() === '/lb2.pdf' && !busy(), seen());
                await settled('/lb2.pdf', 1);
                check('lb2-first-page', at(1) && !busy(), seen());
                // back to the first file: its first page, not the third it was at
                radio('/lb.pdf').closest('label').click();
                check('back-at-once', line() === '' && view.children.length === 0 && busy(), seen());
                await settled('/lb.pdf', 1);
                check('lb-first-page', at(1) && radio('/lb.pdf').checked, seen());
                // a reference to the other file goes to its own page
                document.getElementById('r2').click();
                await settled('/lb2.pdf', 2);
                await wait(() => aside.querySelector('.htmxo-pdf-hit[data-htmxo-pdf-active]'));
                check('ref-own-page', line() === 'page 2 of 3' && aside.querySelector('.htmxo-pdf-hit[data-htmxo-pdf-active]'), seen());
                check('ref-chooses', radio('/lb2.pdf').checked && href() === '/lb2.pdf#page=2', seen());
                // a German panel names a file's pages in its own words, by that file's count
                const de = document.getElementById('de');
                window.htmxoPdf.show(de, {url: '/short.pdf', page: 1});
                await wait(() => de.querySelectorAll('.htmxo-pdf-page').length === 2);
                check('page-names-de', Array.from(de.querySelectorAll('canvas[role="img"]'), c => c.getAttribute('aria-label')).join(', ') ===
                    'Seite 1 von 2, Seite 2 von 2', de.innerText);
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(pdf_beside(content,
                pdf_panel(["LB" => "/lb.pdf", "LB 2" => "/lb2.pdf"]; id="orig")),
                pdf_panel("/short.pdf"; id="de", texts=pdf_panel_texts(:de), assets=false)), driver;
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) :
            path == "/lb.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) :
            path == "/short.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], tiny_pdf(PDF_PAGES)) :
            # the other file takes a while: the switch is seen before it is shown
            path == "/lb2.pdf" ? (sleep(1); HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf)) :
            path == "/tick" ? (sleep(0.05); HTTP.Response(200, "ok")) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --virtual-time-budget=120000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`; timeout=180)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel switch browser: ", line)
                end
                @test count(==('\n'), checks[1]) + 1 == 10
            end
        finally
            close(server)
        end
    end
end

@testitem "pdf_panel browser: a screen reader reads a page's words, the mouse selects them" setup=[PdfFixtures, TabsetBrowser] tags=[:unit, :browser] begin
    # Todo 0013sr7: a page was only a picture, so nobody could read or select
    # its words. Chrome's own accessibility tree and a real mouse, over CDP.
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    import JSON
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        # page 3 is a scan: no words. Page 4 ends high up, and page 5 follows it.
        pages = [PDF_PAGES; [String[]]; [["Section 4: Records", "Kept for two weeks."]];
                 [["Section $n: Appendix", "Line one of appendix $n."] for n in 5:12]]
        pdf = tiny_pdf(pages)
        site(texts) = repr("text/html", htmx(h.main(
                h.p("Reports ", pdf_ref("(p. 2)", "/doc.pdf"; page=2, panel="orig", id="r2",
                                        quoted="is reported to the shared catalog"), "."),
                h.div(; id="box", style="width: 700px")(pdf_panel("/doc.pdf"; id="orig", texts)));
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path in ("/en", "/de") ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"],
                                                   site(pdf_panel_texts(Symbol(path[2:end])))) :
            path == "/doc.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) : HTTP.Response(404)
        end
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --remote-debugging-port=0 '--remote-allow-origins=*' --user-data-dir=$profile about:blank`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    active = joinpath(profile, "DevToolsActivePort")
                    @test timedwait(() -> isfile(active) && countlines(active) >= 2, 30; pollint=0.05) === :ok
                    devtools = strip(first(readlines(active)))
                    targets = JSON.parse(String(HTTP.get("http://127.0.0.1:$devtools/json/list").body))
                    target = only(t for t in targets if t["type"] == "page")
                    HTTP.WebSockets.open(target["webSocketDebuggerUrl"]; suppress_close_error=true) do ws
                        b = Browser(ws, Ref(0))
                        send(method; kw...) = JSON.parse(TabsetBrowser.call(b, method, JSON.json((; kw...))))["result"]
                        js(source) = get(send("Runtime.evaluate"; expression=source, returnByValue=true, awaitPromise=true)["result"], "value", nothing)
                        mouse(type, x, y; buttons=1) = send("Input.dispatchMouseEvent"; type, x, y, button="left", buttons, clickCount=1)
                        page(n) = "document.querySelector('.htmxo-pdf-page[data-htmxo-pdf-page=\"$n\"]')"
                        words(n) = "$(page(n)).querySelector('.htmxo-pdf-words')"
                        # What a screen reader is given on page n: every image and text, in its order.
                        function read(n)
                            object = send("Runtime.evaluate"; expression=page(n))["result"]["objectId"]
                            nodes = send("Accessibility.queryAXTree"; objectId=object)["nodes"]
                            [string(x["role"]["value"], ": ", x["name"]["value"]) for x in nodes
                             if !get(x, "ignored", false) && x["role"]["value"] in ("image", "StaticText")]
                        end
                        # Page 2 is laid out, drawn and marked, at the panel's settled width.
                        shown = "(() => { const v = document.querySelector('[data-htmxo-pdf-pages]'), p = $(page(2)); return p && " *
                            "!v.hasAttribute('aria-busy') && parseFloat(p.style.width) === v.clientWidth && $(words(2)) && $(words(4)) && p.querySelector('.htmxo-pdf-hit'); })()"
                        for (locale, name) in ("en" => n -> "page $n of 12", "de" => n -> "Seite $n von 12")
                            @test open_page(b, "http://127.0.0.1:$port/$locale"; ready="window.htmxoPdf")
                            js("window.went = 0; document.addEventListener('htmxo:pdf-goto', () => { window.went++; }); document.getElementById('r2').click()")
                            @test wait_for(b, shown)
                            @test read(1) == ["image: $(name(1))"; "StaticText: " .* pages[1]]
                            @test read(2) == ["image: $(name(2))"; "StaticText: " .* pages[2]]
                            # a scanned page keeps its name and claims nothing else
                            @test read(3) == ["image: $(name(3))"]
                        end
                        # The words lie over the picture's: the run's box starts where the PDF puts it (72 of 612 pt).
                        @test js("(() => { const p = $(page(2)).getBoundingClientRect(), s = $(words(2)).firstElementChild.getBoundingClientRect(); return Math.abs((s.left - p.left) / p.width - 72 / 612) < 0.005; })()") === true
                        # A click on a mark over the words goes to its reference.
                        spot(el) = js("(() => { const r = $el.getBoundingClientRect(); return [r.left, r.right, (r.top + r.bottom) / 2]; })()")
                        hit = spot("$(page(2)).querySelector('.htmxo-pdf-hit')")
                        line = spot("$(words(2)).querySelectorAll('span')[1]")
                        function drag(x0, y0, x1, y1)
                            js("getSelection().removeAllRanges(); window.went = 0")
                            mouse("mouseMoved", x0, y0; buttons=0)
                            mouse("mousePressed", x0, y0)
                            for k in 1:8
                                mouse("mouseMoved", x0 + (x1 - x0) * k / 8, y0 + (y1 - y0) * k / 8)
                            end
                            mouse("mouseReleased", x1, y1; buttons=0)
                            js("new Promise(ok => setTimeout(ok, 50))")
                            js("getSelection().toString()"), js("window.went")
                        end
                        @test js("document.elementFromPoint($(hit[1] + 20), $(hit[3])).className") == "htmxo-pdf-hit"
                        @test drag(hit[1] + 20, hit[3], hit[1] + 20, hit[3]) == ("", 1)
                        # Selecting words across a mark, or from inside one on, never does.
                        @test drag(line[1] + 1, line[3], line[2] - 1, line[3]) == (pages[2][2], 0)
                        text, went = drag(hit[1] + 20, hit[3], hit[2] - 20, hit[3])
                        @test 10 < length(text) < length("is reported to the shared catalog") && contains("is reported to the shared catalog", text) && went == 0
                        # From one line to the next, the gap between them does not jump to the page's end.
                        first_line = spot("$(words(2)).querySelectorAll('span')[0]")
                        gap = (first_line[3] + line[3]) / 2
                        text, went = drag(first_line[1] + 1, first_line[3], first_line[1] + 60, gap)
                        @test length(text) > 3 && startswith(pages[2][1], strip(text)) && went == 0
                        @test js("document.getElementById('orig').hasAttribute('data-htmxo-pdf-selecting')") === false
                        # The words follow the panel's width.
                        wide = js("$(words(2)).querySelectorAll('span')[1].getBoundingClientRect().width")
                        js("window.old = $(page(2)); document.getElementById('box').style.width = '500px'")
                        @test wait_for(b, "$(page(2)) !== window.old && $shown")
                        narrow = js("$(words(2)).querySelectorAll('span')[1].getBoundingClientRect().width")
                        share = js("parseFloat($(page(2)).style.width)") / js("parseFloat(window.old.style.width)")
                        @test share < 0.8 && isapprox(narrow / wide, share; atol=0.02)
                        # A screen reader reads on: it brings each page's end into
                        # view, and the next page's words are there. Those far
                        # behind are let go, unless they are selected.
                        js("getSelection().selectAllChildren($(words(2)))")
                        for n in 3:11
                            js("($(words(n)) ? $(words(n)).querySelector('span:last-of-type') : $(page(n))).scrollIntoView({block: 'nearest'})")
                            @test wait_for(b, words(n + 1))
                        end
                        @test read(12) == ["image: Seite 12 von 12"; "StaticText: " .* pages[12]]
                        @test wait_for(b, "!$(words(4))")
                        @test js("Boolean($(words(2)))") === true
                    end
                finally
                    process_exited(process) || kill(process)
                    timedwait(() -> process_exited(process), 5; pollint=0.05) === :ok || kill(process, Base.SIGKILL)
                    wait(process)
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "pdf_panel browser: opening and closing keep the reference in place" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        pdf = tiny_pdf(PDF_PAGES)
        # Rows that wrap anew when the table narrows or widens, under the
        # table's sticky control line and header.
        words = "Every collector makes sure that everyone who works with samples in the collection knows these conventions"
        rows = [h.tr(h.td("Requirement $i"),
                     h.td(repeat(words * " ", 1 + i % 3),
                          pdf_ref("(p. $(1 + i % 2))", "/doc.pdf"; page=1 + i % 2, panel="orig", id="ref-$i",
                                  quoted=isodd(i) ? "reported to the shared catalog" : "the task of every collector")),
                     h.td(repeat("The offer meets it. ", 1 + (i + 1) % 4)))
                for i in 1:60]
        content = h.div(; id="content")(sortable_table(["Requirement", "Text", "Offer"], rows; id="reqs"),
                                        h.div(; style="height: 1500px"))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            const tick = () => fetch('/tick').then(r => r.text());
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await tick(); return cond(); };
            const aside = document.getElementById('orig');
            const top = el => el.getBoundingClientRect().top;
            // A resized table can retain its column percentages. The control
            // for changed wrapping is the columns' actual rendered widths.
            const columns = () => [...document.querySelectorAll('colgroup[data-htmxo-columns] > col')].map(c => c.getBoundingClientRect().width).join();
            // `act`, then where `el` is at once and once the table has sized its columns for its new width
            async function kept(name, el, act) {
                const before = top(el), held = columns();
                act();
                const now = top(el);
                for (let i = 0; i < 8; i++) await tick();
                const settled = top(el);
                check(name + '-at-once', Math.abs(now - before) < 1, {before, now});
                check(name + '-settled', Math.abs(settled - before) < 1, {before, settled});
                check(name + '-wrapped-anew', columns() !== held, {held});   // the content did move under it
            }
            try {
                await wait(() => columns() !== '');
                // a reference clicked in the middle of the window stays there, opening and closing
                const ref = document.getElementById('ref-30');
                ref.closest('tr').scrollIntoView({block: 'center'});
                await tick();
                await kept('open', ref, () => ref.click());
                await wait(() => aside.querySelector('.htmxo-pdf-page[data-htmxo-pdf-drawn]'));
                aside.querySelector('[data-htmxo-pdf-step="1"]').click();
                await tick();
                await kept('close', ref, () => aside.querySelector('[data-htmxo-pdf-close]').click());
                check('closed', aside.hidden);
                // the toggle: the first row shown below the table's sticky header stays
                scrollBy(0, 300);
                await tick();
                const x = document.getElementById('content').getBoundingClientRect().left + 24;
                check('header-stuck', document.elementFromPoint(x, 4).closest('thead, .htmxo-table-toolbar'));
                let cell = null;
                for (let y = 4; !cell && y < innerHeight; y += 4) cell = document.elementFromPoint(x, y).closest('tbody td');
                await kept('toggle-open', cell, () => document.getElementById('toggle').click());
                await kept('toggle-close', cell, () => document.getElementById('toggle').click());
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(pdf_toggle("orig"; id="toggle"),
                pdf_beside(content, pdf_panel(["Fixture" => "/doc.pdf"]; id="orig"))), driver;
            extra_head=(sortable_table_js(), sortable_table_styles()),
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) :
            path == "/doc.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) :
            path == "/tick" ? (sleep(0.05); HTTP.Response(200, "ok")) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1200 --virtual-time-budget=120000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`; timeout=180)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel keep browser: ", line)
                end
                @test count(==('\n'), checks[1]) + 1 == 14
            end
        finally
            close(server)
        end
    end
end

@testitem "pdf_panel browser: an HTML document beside the text, its passages marked over its words" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    # Snag pdf-panel-shows-b0bebb33: a cited brief section or code range (an HTML
    # fragment) opens in the same panel as the PDFs, under the same reader rule.
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        pdf = tiny_pdf(PDF_PAGES)
        # The fragment its address answers an htmx GET with; a plain GET gets a full page.
        brief = """
            <article>
            <h2 id="intro">Introduction</h2>
            <p id="p-early">The zones are counted once a year by the office.</p>
            <p id="p-long">Trips per zone follow a <em>Poisson distribution</em> whose rate grows with the number of residents and workplaces in the zone and in its neighbours.</p>
            <h2 id="later">Later section</h2>
            <p id="p-late">Again: the zones are counted once a year by the office, and nobody else counts them.</p>
            <pre><code class="language-julia" id="code">function rate(zone)
                exp(alpha + beta * log(residents(zone)))
            end</code></pre>
            <div style="height: 1500px"></div>
            <p id="p-end">The last words of the document stand here at its very end.</p>
            </article>"""
        ref(id, text, url; kw...) = pdf_ref(text, url; panel="orig", id, kind=:html, kw...)
        content = h.div(; id="content")(
            h.p("Trips ", ref("h1", "(model)", "/brief"; quoted="follow a Poisson distribution whose rate grows"),
                " are counted ", ref("h2", "(later)", "/brief#later"; quoted="the zones are counted once a year by the office"), "."),
            h.p("The rate ", ref("h3", "(code)", "/brief"; quoted="exp(alpha + beta * log(residents(zone)))"),
                "; the section ", ref("h4", "(later section)", "/brief#later"), "; ",
                ref("h5", "(missing)", "/brief"; quoted="This sentence is not in the document at all"), "; ",
                ref("h6", "(end)", "/brief"; quoted="The last words of the document stand here"), "; ",
                ref("hb", "(broken)", "/broken"; quoted="words that cannot be shown"), "; ",
                pdf_ref("(p. 2)", "/doc.pdf"; panel="orig", id="pd", page=2, quoted="reported to the shared catalog")),
            h.template(; id="late")(ref("hl", "(late)", "/brief"; quoted="number of residents and workplaces")),
            h.div(; style="height: 2000px"))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
            const checks = [];
            const check = (name, ok) => checks.push([name, Boolean(ok)]);
            const tick = () => fetch('/tick').then(r => r.text());
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await tick(); return cond(); };
            const aside = document.getElementById('orig'), beside = aside.closest('[data-htmxo-pdf-beside]');
            const ref = id => document.getElementById(id), key = id => ref(id).dataset.htmxoPdfKey;
            const hits = k => [...aside.querySelectorAll('.htmxo-pdf-hit')].filter(x => x.dataset.htmxoPdfKey === k);
            const lit = el => el.hasAttribute('data-htmxo-pdf-lit'), active = el => el.hasAttribute('data-htmxo-pdf-active');
            const over = (el, from) => el.dispatchEvent(new PointerEvent('pointerover', {bubbles: true, relatedTarget: from || null}));
            const note = () => aside.querySelector('[data-htmxo-pdf-note]').textContent;
            const busy = () => aside.querySelector('[data-htmxo-pdf-pages]').hasAttribute('aria-busy');
            const pageLine = () => aside.querySelector('[data-htmxo-pdf-page-info]').textContent;
            const pager = () => getComputedStyle(aside.querySelector('.htmxo-pdf-pager')).display;
            const inPanel = el => { const a = aside.getBoundingClientRect(), r = el.getBoundingClientRect(); return r.top >= a.top && r.bottom <= a.bottom; };
            const meets = (a, b) => { const r = a.getBoundingClientRect(), s = b.getBoundingClientRect();
                                      return r.left < s.right && r.right > s.left && r.top < s.bottom && r.bottom > s.top; };
            const doc = id => aside.querySelector('.htmxo-pdf-html [id="' + id + '"]');
            // where words stand on screen, as the test finds them itself: the last line's box
            const wordsAt = (node, words) => { const i = node.data.indexOf(words), r = document.createRange();
                                               r.setStart(node, i); r.setEnd(node, i + words.length);
                                               const all = r.getClientRects(); return all[all.length - 1]; };
            const near = (a, b) => Math.abs(a.right - b.right) < 1.5 && Math.abs(a.top - b.top) < 1.5;
            const unmodified = el => new Promise(ok => {
                el.addEventListener('click', e => { ok(e.defaultPrevented); e.preventDefault(); }, {once: true});
            });
            let loads = 0;
            document.addEventListener('htmx:load', e => { if (e.target.closest && e.target.closest('.htmxo-pdf-html')) loads++; });
            try {
                // a click on a reference to an HTML document opens it beside the text at the passage
                ref('h1').click();
                await wait(() => !busy() && hits(key('h1')).length > 0);
                check('opened', !aside.hidden && beside.hasAttribute('data-htmxo-pdf-open'));
                check('html-kind', aside.dataset.htmxoPdfKind === 'html' && !!doc('p-long'));
                check('fragment-swapped', !aside.textContent.includes('FULL PAGE') && loads > 0);
                check('no-page-line', pager() === 'none' && pageLine() === '');
                check('chosen', aside.querySelector('input[type="radio"][value="/brief"]').checked);
                check('h1-active', hits(key('h1')).every(active) && active(ref('h1')));
                check('h1-in-view', inPanel(hits(key('h1'))[0]));
                check('h1-over-its-words', hits(key('h1')).every(x => meets(x, doc('p-long'))) &&
                    hits(key('h1')).some(x => meets(x, doc('p-long').querySelector('em'))));
                const tail = doc('p-long').lastChild, h1last = () => hits(key('h1'))[hits(key('h1')).length - 1].getBoundingClientRect();
                const before = wordsAt(tail, 'rate grows');
                check('h1-ends-at-its-words', near(h1last(), before));
                check('fragment-untouched', !aside.querySelector('.htmxo-pdf-html .htmxo-pdf-hit') &&
                    doc('p-long').innerHTML.includes('<em>Poisson distribution</em> whose'));
                check('note-empty', note() === '');
                // the panel wider: the words wrap anew and the marks follow them
                beside.style.setProperty('--htmxo-pdf-width', '60%');
                await wait(() => near(h1last(), wordsAt(tail, 'rate grows')), 40);
                const after = wordsAt(tail, 'rate grows');
                check('resize-follows', near(h1last(), after) && (Math.abs(after.top - before.top) > 1 || Math.abs(after.right - before.right) > 1));
                // from the anchor on: the same words before it are not the passage
                ref('h2').click();
                await wait(() => !busy() && hits(key('h2')).some(active));
                check('anchor-first', hits(key('h2')).length > 0 &&
                    hits(key('h2')).every(x => meets(x, doc('p-late')) && !meets(x, doc('p-early'))));
                // a script that changes the fragment: the marks follow the words
                doc('p-early').append(' More words.'.repeat(60));
                await wait(() => hits(key('h2')).length > 0 && hits(key('h2')).every(x => meets(x, doc('p-late'))), 40);
                check('change-follows', hits(key('h2')).length > 0 && hits(key('h2')).every(x => meets(x, doc('p-late'))));
                // an anchor without quoted words: its element at the top, below the bar
                ref('h4').click();
                await wait(() => !busy());
                const bar = aside.querySelector('.htmxo-pdf-bar').getBoundingClientRect().bottom, top = doc('later').getBoundingClientRect().top;
                check('anchor-top', top >= bar - 1 && top < bar + 40 && note() === '');
                // quoted words the document lacks: said so
                ref('h5').click();
                await wait(() => note() === 'The quoted words were not found in this document');
                check('not-in-document', note() === 'The quoted words were not found in this document');
                // code the page's PrismJS highlights is marked over its tokens, the code left to PrismJS
                await wait(() => doc('code') && doc('code').querySelector('.token'), 600);
                ref('h3').click();
                await wait(() => !busy() && hits(key('h3')).some(active));
                check('code-highlighted', !!doc('code').querySelector('.token'));
                check('code-marked', hits(key('h3')).length > 0 && hits(key('h3')).every(x => meets(x, doc('code'))) &&
                    !doc('code').querySelector('.htmxo-pdf-hit'));
                // one box for the line, its tokens, spaces and punctuation together
                check('code-one-box', hits(key('h3')).length === 1);
                // a passage far down: the panel scrolls to it
                ref('h6').click();
                await wait(() => !busy() && hits(key('h6')).some(active));
                check('far-in-view', inPanel(hits(key('h6'))[0]));
                // pointing lights both and scrolls nothing; a click on a passage goes to its reference
                ref('h1').click();
                await wait(() => !busy() && hits(key('h1')).some(active) && inPanel(hits(key('h1'))[0]));
                const s0 = aside.scrollTop, y0 = scrollY;
                over(ref('h2'));
                check('hover-lights-mark', hits(key('h2')).every(lit) && !hits(key('h1')).some(lit) && aside.scrollTop === s0 && scrollY === y0);
                over(document.body, ref('h2'));
                check('hover-ends', !hits(key('h2')).some(lit));
                hits(key('h1'))[0].dispatchEvent(new MouseEvent('mouseover', {bubbles: true}));
                check('mark-lights-ref', lit(ref('h1')) && !lit(ref('h2')) && aside.scrollTop === s0 && scrollY === y0);
                aside.dispatchEvent(new MouseEvent('mouseleave'));
                scrollTo(0, document.body.scrollHeight);
                await tick();
                hits(key('h1'))[0].click();
                const r = ref('h1').getBoundingClientRect();
                check('mark-goes', r.top >= 0 && r.bottom <= innerHeight && ref('h1').hasAttribute('data-htmxo-pdf-flash'));
                // a reference that arrives later is marked in the document shown
                const late = document.getElementById('late').content.firstElementChild.cloneNode(true);
                ref('content').appendChild(late);
                late.dispatchEvent(new CustomEvent('htmx:load', {bubbles: true}));
                await wait(() => hits(key('hl')).length > 0, 40);
                check('late-marked', hits(key('hl')).length > 0 && hits(key('hl')).every(x => meets(x, doc('p-long'))));
                // colours off: only the passages pointed at and gone to show
                aside.querySelector('[data-htmxo-pdf-colours]').click();
                check('colours-off', getComputedStyle(hits(key('hl'))[0]).visibility === 'hidden' &&
                    getComputedStyle(hits(key('h1'))[0]).visibility === 'visible');
                aside.querySelector('[data-htmxo-pdf-colours]').click();
                // a PDF after the HTML document: its pages and page line, the document gone
                ref('pd').click();
                await wait(() => pageLine() === 'page 2 of 2' && hits(key('pd')).some(active));
                check('pdf-after-html', aside.dataset.htmxoPdfKind === 'pdf' && !aside.querySelector('.htmxo-pdf-doc') &&
                    pager() !== 'none' && aside.querySelector('input[type="radio"][value="/doc.pdf"]').checked);
                check('pdf-marked', hits(key('pd')).length === 1);
                // and the HTML document again: no pages, no page line
                ref('h1').click();
                await wait(() => !busy() && hits(key('h1')).some(active));
                check('html-after-pdf', aside.dataset.htmxoPdfKind === 'html' && !aside.querySelector('.htmxo-pdf-page') && pageLine() === '');
                // a document that fails to load says so
                ref('hb').click();
                await wait(() => note().startsWith('The file could not be shown'));
                check('broken', note().startsWith('The file could not be shown: 500') && !busy());
                // chosen in the chooser, an HTML document opens at its top
                aside.querySelector('input[type="radio"][value="/brief"]').click();
                await wait(() => !busy() && !!doc('intro'));
                check('chosen-top', aside.dataset.htmxoPdfKind === 'html' && aside.scrollTop === 0 && note() === '');
                // a modified click opens the document itself
                const ctrl = unmodified(ref('h1'));
                ref('h1').dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, ctrlKey: true}));
                check('modified-click-own', !(await ctrl));
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(pdf_beside(content,
                pdf_panel(["Fixture" => "/doc.pdf", (title="Brief", url="/brief", kind=:html)]; id="orig"))), driver;
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        html_type = ["Content-Type" => "text/html; charset=utf-8"]
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" ? HTTP.Response(200, html_type, page) :
            path == "/brief" ? HTTP.Response(200, html_type, HTTP.header(req, "HX-Request") == "true" ? brief :
                                             "<!doctype html><html><body><p>FULL PAGE</p></body></html>") :
            path == "/broken" ? HTTP.Response(500, "broken") :
            path == "/doc.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) :
            path == "/tick" ? (sleep(0.05); HTTP.Response(200, "ok")) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --virtual-time-budget=120000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`; timeout=180)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel browser (HTML): ", line)
                end
                @test count(==('\n'), checks[1]) + 1 == 32
            end
        finally
            close(server)
        end
    end
end

@testitem "pdf_panel browser: floating over the page, the switch, resizing, the edge tab and a modal dialog" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    # Todo 0eqeadr (Claude:pdf-crosslinks, decision 0v6tyyq): a page-level panel,
    # mounted once outside the content, floats on the right or below; the reader
    # switches, resizes and reopens it, the choice and the size survive a reload,
    # and a reference inside a showModal() dialog opens it above the dialog. In
    # light and in dark.
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        pdf = tiny_pdf(PDF_PAGES)
        two_lines = "every collector and of everyone who works with samples"
        ref(id, text; kw...) = pdf_ref(text, "/doc.pdf"; panel="page-pdf", id, kw...)
        filler(n) = [h.p("Filler paragraph $i of the dialog, so that it scrolls.") for i in 1:n]
        content = h.div(; id="content")(
            h.p("Intro ", ref("r1", "(p. 1)"; page=1, quoted=two_lines), " and the toggle ", pdf_toggle("page-pdf"; id="toggle"), "."),
            h.div(; style="height: 700px"),
            h.p("Lower down ", ref("r2", "(p. 2)"; page=2, quoted="reported to the shared catalog"), "."),
            h.p("Another panel ", pdf_ref("(other)", "/doc.pdf"; panel="other-pdf", id="ro", page=1), "."),
            h.div(; style="height: 2500px"),
            h.dialog(; id="modal")(h.article(; style="max-height: 70vh; overflow: auto")(
                filler(6)..., h.p("In the dialog ", ref("rd", "(dialog)"; page=1, quoted="Other text on the first page")), filler(30)...)))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
            const theme = new URLSearchParams(location.search).get('theme') || 'light';
            document.documentElement.setAttribute('data-theme', theme);
            const phase = sessionStorage.getItem('phase') || '1';
            const checks = JSON.parse(sessionStorage.getItem('checks') || '[]');
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            // Each wait asks the server (50 ms of real time, for PDF.js's real work), then lets
            // 20 ms of virtual time pass: virtual time stands still while a fetch is pending, so
            // waits of fetches alone left Chrome no animation frame, in which PDF.js draws.
            const tick = () => fetch('/tick').then(r => r.text()).then(() => new Promise(ok => setTimeout(ok, 20)));
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await tick(); return cond(); };
            const aside = document.getElementById('page-pdf'), home = aside.parentElement;
            const wrap = () => aside.closest('[data-htmxo-pdf-float]'), placement = () => wrap().dataset.htmxoPdfPlacement;
            const ref = id => document.getElementById(id), rect = el => el.getBoundingClientRect();
            const W = () => document.documentElement.clientWidth, H = () => innerHeight;
            const rem = parseFloat(getComputedStyle(document.documentElement).fontSize);
            const handle = () => wrap().querySelector(':scope > .htmxo-pdf-resize');
            const tab = () => document.querySelector('[data-htmxo-pdf-tab="page-pdf"]');
            const button = p => aside.querySelector('[data-htmxo-pdf-place="' + p + '"]');
            const pressed = p => button(p).getAttribute('aria-pressed') === 'true';
            const drawn = n => aside.querySelector('.htmxo-pdf-page[data-htmxo-pdf-page="' + n + '"][data-htmxo-pdf-drawn]');
            const busy = () => aside.querySelector('[data-htmxo-pdf-pages]').hasAttribute('aria-busy');
            const pageLine = () => aside.querySelector('[data-htmxo-pdf-page-info]').textContent;
            const near = (a, b, d = 2) => Math.abs(a - b) <= d;
            // the pages laid out at the panel's width (a new width lays them out again, after a while)
            const laidOut = () => { const v = aside.querySelector('[data-htmxo-pdf-pages]'), pg = aside.querySelector('.htmxo-pdf-page');
                                    return !!pg && Math.abs(rect(pg).width - Math.max(200, v.clientWidth)) < 1.5; };
            // whether a click at the middle of `el` reaches it (not inert, not covered)
            const reach = el => { const r = rect(el), at = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
                                  return !!at && (at === el || el.contains(at)); };
            const width = () => rect(ref('content')).width, scrolls = () => document.documentElement.scrollWidth > W();
            const pointer = (type, el, x, y, kind) => el.dispatchEvent(new PointerEvent(type, {bubbles: true, cancelable: true,
                pointerId: 7, isPrimary: true, button: 0, buttons: type === 'pointerup' ? 0 : 1, clientX: x, clientY: y, pointerType: kind || 'mouse'}));
            const drag = (el, dx, dy, kind) => { const r = rect(el), x = r.left + r.width / 2, y = r.top + r.height / 2;
                pointer('pointerdown', el, x, y, kind); pointer('pointermove', el, x + dx / 2, y + dy / 2, kind);
                pointer('pointermove', el, x + dx, y + dy, kind); pointer('pointerup', el, x + dx, y + dy, kind); };
            const key = (el, k) => el.dispatchEvent(new KeyboardEvent('keydown', {key: k, bubbles: true, cancelable: true}));
            const kept = name => localStorage.getItem(name);
            const rgb = c => (c.match(/[\d.]+/g) || []).map(Number);
            const lum = c => { const v = rgb(c).slice(0, 3).map(x => { x /= 255; return x <= 0.03928 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4); });
                               return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]; };
            const contrast = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };
            const opaque = c => { const v = rgb(c); return v.length === 3 || v[3] === 1; };
            // an element's text against what lies behind it: its own background, else the first opaque one around it
            const ink = el => { let bg = el; while (bg && !opaque(getComputedStyle(bg).backgroundColor)) bg = bg.parentElement;
                                return contrast(getComputedStyle(el).color, bg ? getComputedStyle(bg).backgroundColor : 'rgb(255, 255, 255)'); };
            try {
                if (phase === '1') {
                    const w0 = width();
                    check('theme', document.documentElement.dataset.theme === theme);
                    check('closed', aside.hidden && !wrap().hasAttribute('data-htmxo-pdf-open') && !tab() && kept('htmxo-pdf-placement') === null);
                    // a reference opens it on the right, over the page, which keeps its layout
                    ref('r1').click();
                    await wait(() => !busy() && drawn(1));
                    const p = rect(aside);
                    check('opens-right', !aside.hidden && placement() === 'right' && near(p.right, W()) && near(p.top, 0) &&
                          near(p.bottom, H()) && near(p.width, Math.max(22 * rem, 0.4 * W())), {p, W: W(), rem});
                    check('right-keeps-layout', width() === w0 && !scrolls(), {w0, now: width()});
                    check('right-opaque', opaque(getComputedStyle(aside).backgroundColor) && reach(aside.querySelector('[data-htmxo-pdf-close]')));
                    check('switch', !aside.querySelector('[data-htmxo-pdf-places]').hidden && !button('right').hidden &&
                          !button('bottom').hidden && button('beside').hidden && pressed('right') && !pressed('bottom'));
                    check('switch-ink', ink(button('right')) >= 4.5 && ink(button('bottom')) >= 4.5, [ink(button('right')), ink(button('bottom'))]);
                    // its left edge: a separator, dragged by touch and moved by the arrow keys
                    const edge = handle();
                    check('separator', edge && edge.getAttribute('role') === 'separator' && edge.tabIndex === 0 &&
                          edge.getAttribute('aria-orientation') === 'vertical' &&
                          edge.getAttribute('aria-valuenow') === String(Math.round(100 * p.width / W())) &&
                          reach(edge) && near(rect(edge).left + rect(edge).width / 2, p.left), edge && rect(edge));
                    drag(edge, -100, 0, 'touch');
                    const p2 = rect(aside);
                    check('drag-right', near(p2.width, p.width + 100) && near(p2.right, W()) && kept('htmxo-pdf-size-right') === String(Math.round(p2.width)),
                          {was: p.width, now: p2.width, kept: kept('htmxo-pdf-size-right')});
                    edge.focus();
                    key(edge, 'ArrowRight');
                    check('keys-right', document.activeElement === edge && near(rect(aside).width, p2.width - 16) &&
                          kept('htmxo-pdf-size-right') === String(Math.round(rect(aside).width)) &&
                          near(rect(edge).left + rect(edge).width / 2, rect(aside).left));
                    // switched below: the whole width, half the window high
                    button('bottom').click();
                    await wait(() => !busy() && drawn(1));
                    const b = rect(aside);
                    check('to-bottom', placement() === 'bottom' && near(b.left, 0) && near(b.right, W()) && near(b.bottom, H()) &&
                          near(b.height, 0.5 * H()) && pressed('bottom') && !pressed('right'), {b});
                    check('bottom-kept', kept('htmxo-pdf-placement') === 'bottom');
                    check('bottom-keeps-layout', width() === w0 && !scrolls());
                    check('bottom-separator', handle().getAttribute('aria-orientation') === 'horizontal' &&
                          near(rect(handle()).top + rect(handle()).height / 2, b.top) && reach(handle()));
                    await wait(() => laidOut() && drawn(1));
                    const pg = rect(aside.querySelector('.htmxo-pdf-page'));
                    check('bottom-reading-width', pg.width <= 56 * rem + 1 && pg.width > 400 && Math.abs((pg.left - b.left) - (b.right - pg.right)) < 40, {pg, b});
                    drag(handle(), 0, -100);
                    check('drag-bottom', near(rect(aside).height, b.height + 100) && kept('htmxo-pdf-size-bottom') === String(Math.round(rect(aside).height)),
                          {was: b.height, now: rect(aside).height});
                    // a reference the panel would cover is lifted just above it
                    scrollTo(0, scrollY + rect(ref('r2')).top - (rect(aside).top + 60));
                    await tick();
                    const y0 = scrollY;
                    check('r2-covered', rect(ref('r2')).top > rect(aside).top);
                    ref('r2').click();
                    await wait(() => !busy() && drawn(2));
                    const r2 = rect(ref('r2'));
                    check('ref-in-view', r2.bottom <= rect(aside).top && r2.bottom > rect(aside).top - 40 && scrollY > y0,
                          {r2, top: rect(aside).top, y0, y: scrollY});
                    // closed, it leaves a tab on its edge, which reopens it at the same document and place
                    aside.scrollTop = 150;
                    await tick(); await tick();
                    const at0 = aside.scrollTop, url0 = aside.htmxoPdfFile.url;
                    aside.querySelector('[data-htmxo-pdf-close]').click();
                    const t = tab();
                    check('closed-tab', aside.hidden && t && !t.hidden && t.textContent === 'Document' && near(rect(t).bottom, H()) &&
                          rect(t).right <= W() && reach(t), t && rect(t));
                    check('tab-ink', ink(t) >= 4.5, ink(t));
                    check('closed-keeps-layout', width() === w0 && !scrolls());
                    t.click();
                    await wait(() => !busy());
                    check('tab-reopens', !aside.hidden && t.hidden && aside.htmxoPdfFile.url === url0 && near(aside.scrollTop, at0) &&
                          placement() === 'bottom', {at: aside.scrollTop, at0});
                    // the toggle as ever
                    ref('toggle').click();
                    check('toggle-closes', aside.hidden && ref('toggle').getAttribute('aria-pressed') === 'false' && !tab().hidden);
                    ref('toggle').click();
                    check('toggle-opens', !aside.hidden && ref('toggle').getAttribute('aria-pressed') === 'true' && tab().hidden);
                    // a modal dialog puts the page out of reach; a reference in it opens the panel above it
                    const dialog = ref('modal');
                    dialog.showModal();
                    check('page-inert', !reach(aside.querySelector('[data-htmxo-pdf-close]')));
                    ref('rd').scrollIntoView({block: 'end'});
                    ref('rd').click();
                    const rdKey = ref('rd').dataset.htmxoPdfKey;
                    await wait(() => !busy() && aside.querySelector('.htmxo-pdf-hit[data-htmxo-pdf-key="' + rdKey + '"][data-htmxo-pdf-active]'));
                    const controls = ['[data-htmxo-pdf-close]', '[data-htmxo-pdf-colours]', '[data-htmxo-pdf-step="1"]',
                                      '[data-htmxo-pdf-place="right"]'].map(q => aside.querySelector(q));
                    check('in-dialog', dialog.contains(aside) && !aside.hidden && placement() === 'bottom' && near(rect(aside).bottom, H()));
                    check('dialog-controls-reached', controls.every(reach) && reach(handle()), controls.map(reach));
                    const close = aside.querySelector('[data-htmxo-pdf-close]');
                    close.focus();
                    check('dialog-focus', document.activeElement === close);
                    check('dialog-ref-in-view', rect(ref('rd')).bottom <= rect(aside).top && rect(ref('rd')).top >= rect(dialog.querySelector('article')).top,
                          {rd: rect(ref('rd')), top: rect(aside).top});
                    const mark = aside.querySelector('.htmxo-pdf-hit[data-htmxo-pdf-key="' + rdKey + '"]');
                    check('dialog-mark-reached', reach(mark));
                    mark.click();
                    check('dialog-mark-goes', ref('rd').hasAttribute('data-htmxo-pdf-flash'));
                    aside.querySelector('[data-htmxo-pdf-step="1"]').click();
                    check('dialog-step', pageLine() === 'page 2 of 2');
                    // the dialog's content replaced: the panel stays in it, at its place (one it went to at
                    // once: a smooth scroll does not finish under the virtual clock)
                    window.htmxoPdf.show('page-pdf', {url: '/doc.pdf', page: 2});
                    await wait(() => !busy() && laidOut());
                    await tick();
                    const at1 = aside.scrollTop, tracked = aside.htmxoPdfScrolled;
                    dialog.replaceChildren(dialog.querySelector('article').cloneNode(true));
                    await tick();
                    check('replaced-keeps-panel', dialog.contains(aside) && !aside.hidden && reach(close) && at1 > 100 && near(aside.scrollTop, at1),
                          {inside: dialog.contains(aside), at: aside.scrollTop, at1, tracked});
                    // the dialog closed: the panel back on the page, open and usable
                    dialog.close();
                    await wait(() => !dialog.contains(aside));
                    await tick();
                    const marks = [];
                    for (let it = document.createNodeIterator(document.body, NodeFilter.SHOW_COMMENT), n; (n = it.nextNode());) marks.push(n.data);
                    check('dialog-closed', home.contains(aside) && wrap() === home && !aside.hidden && placement() === 'bottom' &&
                          reach(close) && reach(handle()) && !document.querySelector('[data-htmxo-pdf-carrier]') &&
                          !marks.some(m => m.includes('htmxo-pdf-panel')), {home: home.contains(aside), marks});
                    sessionStorage.setItem('phase', '2');
                    sessionStorage.setItem('checks', JSON.stringify(checks));
                    location.reload();
                    return;
                }
                // after a reload: the reader's placement and sizes
                ref('r1').click();
                await wait(() => !busy() && drawn(1));
                check('reload-placement', placement() === 'bottom' && pressed('bottom'));
                check('reload-size-bottom', near(rect(aside).height, Number(kept('htmxo-pdf-size-bottom'))), [rect(aside).height, kept('htmxo-pdf-size-bottom')]);
                button('right').click();
                check('reload-size-right', placement() === 'right' && near(rect(aside).width, Number(kept('htmxo-pdf-size-right'))));
                aside.querySelector('[data-htmxo-pdf-close]').click();
                // storage that throws: the app's own placement (this panel's is below)
                const getItem = Storage.prototype.getItem;
                Storage.prototype.getItem = function () { throw new Error('denied'); };
                const other = document.getElementById('other-pdf');
                ref('ro').click();
                await wait(() => !other.hidden);
                check('storage-throws', other.closest('[data-htmxo-pdf-float]').dataset.htmxoPdfPlacement === 'bottom' &&
                      getItem.call(localStorage, 'htmxo-pdf-placement') === 'right');
                Storage.prototype.getItem = getItem;
            } catch (error) {
                check('error ' + error.message, false);
            }
            sessionStorage.clear();
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(content, pdf_overlay(pdf_panel(; id="page-pdf")),
                pdf_overlay(pdf_panel(["Fixture" => "/doc.pdf"]; id="other-pdf"); placement=:bottom)), driver;
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) :
            path == "/doc.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) :
            path == "/tick" ? (sleep(0.05); HTTP.Response(200, "ok")) : HTTP.Response(404)
        end
        try
            for theme in ("light", "dark")
                dom = mktempdir() do profile
                    dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --virtual-time-budget=180000 --dump-dom --user-data-dir=$profile "http://127.0.0.1:$port/?theme=$theme"`; timeout=240)
                end
                checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
                @test !isnothing(checks)
                if !isnothing(checks)
                    for line in split(checks[1], '\n')
                        @test endswith(line, ":true")
                        endswith(line, ":true") || println("pdf_panel floating browser ($theme): ", line)
                    end
                    @test count(==('\n'), checks[1]) + 1 == 38
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "pdf_panel browser: beside with a switch, the divider resizes it, a narrow screen shows it below" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    # Todo 0eqeadr: the LAN chat and the card deck keep the panel beside their
    # content and gain the switch; the divider resizes it, keeping the clicked
    # reference in place while the content wraps anew.
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        pdf = tiny_pdf(PDF_PAGES)
        words = "Every collector makes sure that everyone who works with samples in the collection knows these conventions. "
        content = h.div(; id="content")(
            [h.p(repeat(words, 3), pdf_ref("(p. $(1 + i % 2))", "/doc.pdf"; page=1 + i % 2, panel="orig", id="ref-$i",
                                           quoted=isodd(i) ? "reported to the shared catalog" : "the task of every collector"))
             for i in 1:30]...)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
            const narrowRun = new URLSearchParams(location.search).has('narrow');
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            // Each wait asks the server (50 ms of real time, for PDF.js's real work), then lets
            // 20 ms of virtual time pass: virtual time stands still while a fetch is pending, so
            // waits of fetches alone left Chrome no animation frame, in which PDF.js draws.
            const tick = () => fetch('/tick').then(r => r.text()).then(() => new Promise(ok => setTimeout(ok, 20)));
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await tick(); return cond(); };
            const aside = document.getElementById('orig'), wrap = aside.closest('[data-htmxo-pdf-beside]');
            const box = wrap.querySelector(':scope > .htmxo-pdf-beside-content');
            const placement = () => wrap.dataset.htmxoPdfPlacement, rect = el => el.getBoundingClientRect();
            const W = () => document.documentElement.clientWidth, H = () => innerHeight;
            const handle = () => wrap.querySelector(':scope > .htmxo-pdf-resize'), tab = () => wrap.querySelector(':scope > .htmxo-pdf-tab');
            const button = p => aside.querySelector('[data-htmxo-pdf-place="' + p + '"]');
            const drawn = () => aside.querySelector('.htmxo-pdf-page[data-htmxo-pdf-drawn]');
            const busy = () => aside.querySelector('[data-htmxo-pdf-pages]').hasAttribute('aria-busy');
            const near = (a, b, d = 2) => Math.abs(a - b) <= d;
            const reach = el => { const r = rect(el), at = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
                                  return !!at && (at === el || el.contains(at)); };
            const pointer = (type, el, x, y) => el.dispatchEvent(new PointerEvent(type, {bubbles: true, cancelable: true,
                pointerId: 3, isPrimary: true, button: 0, buttons: type === 'pointerup' ? 0 : 1, clientX: x, clientY: y, pointerType: 'mouse'}));
            const key = (el, k) => el.dispatchEvent(new KeyboardEvent('keydown', {key: k, bubbles: true, cancelable: true}));
            const settle = async () => { for (let i = 0; i < 8; i++) await tick(); };
            try {
                const full = rect(box).width, ref = document.getElementById('ref-14');
                ref.scrollIntoView({block: 'center'});
                await tick();
                if (narrowRun) {
                    // a narrow screen: below, whatever the placement, the content keeping its width; no switch
                    ref.click();
                    await wait(() => !busy() && drawn());
                    check('narrow-below', placement() === 'bottom' && aside.htmxoPdfPlace === 'beside' && near(rect(aside).left, 0) &&
                          near(rect(aside).right, W()) && near(rect(aside).bottom, H()) && near(rect(box).width, full), {p: rect(aside)});
                    check('narrow-no-switch', getComputedStyle(aside.querySelector('[data-htmxo-pdf-places]')).display === 'none');
                    check('narrow-ref-in-view', rect(ref).bottom <= rect(aside).top, {r: rect(ref), top: rect(aside).top});
                } else {
                    // beside at first: the content narrows, the divider stands between the two
                    const before = rect(ref).top;
                    ref.click();
                    await wait(() => !busy() && drawn());
                    await settle();
                    check('beside', placement() === 'beside' && rect(box).width < full - 300 && rect(aside).left >= rect(box).right &&
                          near(rect(ref).top, before, 1), {box: rect(box), aside: rect(aside), before, now: rect(ref).top});
                    const edge = handle();
                    check('divider', edge && rect(edge).left >= rect(box).right - 1 && rect(edge).right <= rect(aside).left + 1 &&
                          edge.getAttribute('aria-orientation') === 'vertical' && reach(edge));
                    check('switch-three', ['beside', 'right', 'bottom'].every(p => !button(p).hidden) && button('beside').getAttribute('aria-pressed') === 'true');
                    // dragged 120 px to the left: the panel wider, the content narrower, the reference where it was
                    const pw = rect(aside).width, cw = rect(box).width, top = rect(ref).top, r = rect(edge);
                    pointer('pointerdown', edge, r.left + r.width / 2, r.top + 50);
                    pointer('pointermove', edge, r.left + r.width / 2 - 60, r.top + 50);
                    pointer('pointermove', edge, r.left + r.width / 2 - 120, r.top + 50);
                    pointer('pointerup', edge, r.left + r.width / 2 - 120, r.top + 50);
                    await settle();
                    check('divider-drag', near(rect(aside).width, pw + 120) && near(rect(box).width, cw - 120) && near(rect(ref).top, top, 1) &&
                          localStorage.getItem('htmxo-pdf-size-beside') === String(Math.round(rect(aside).width)),
                          {pw, now: rect(aside).width, cw, box: rect(box).width, top, at: rect(ref).top});
                    // the keys: End is the largest, Home the smallest size
                    edge.focus();
                    key(edge, 'End');
                    check('divider-end', near(rect(box).width, 240, 1), rect(box).width);
                    key(edge, 'Home');
                    check('divider-home', near(rect(aside).width, 240, 1) && localStorage.getItem('htmxo-pdf-size-beside') === '240', rect(aside).width);
                    key(edge, 'ArrowLeft');
                    check('divider-key', near(rect(aside).width, 256, 1));
                    // on the right, over the page: the content gets its width back
                    button('right').click();
                    await settle();
                    check('to-right', placement() === 'right' && near(rect(box).width, full) && near(rect(aside).right, W()) &&
                          button('right').getAttribute('aria-pressed') === 'true');
                    // back beside, at the size it had there
                    button('beside').click();
                    await settle();
                    check('back-beside', placement() === 'beside' && near(rect(aside).width, 256, 1) && rect(aside).left >= rect(box).right);
                    // closed: its tab at the content's edge, which reopens it beside the content
                    aside.querySelector('[data-htmxo-pdf-close]').click();
                    await settle();
                    const t = tab();
                    check('beside-tab', aside.hidden && t && !t.hidden && rect(t).left >= rect(box).right && rect(t).right <= rect(wrap).right + 1 &&
                          rect(t).top > 0 && rect(t).bottom < H() && reach(t), t && {t: rect(t), box: rect(box), wrap: rect(wrap)});
                    t.click();
                    await wait(() => !busy() && drawn());
                    check('tab-reopens', !aside.hidden && t.hidden && placement() === 'beside' && drawn() && rect(aside).left >= rect(box).right,
                          {hidden: aside.hidden, tab: t.hidden, at: placement(), drawn: !!drawn(), busy: busy()});
                }
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.main(pdf_beside(content, pdf_panel(["Fixture" => "/doc.pdf"]; id="orig");
                                                         placements=(:beside, :right, :bottom))), driver;
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) :
            path == "/doc.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) :
            path == "/tick" ? (sleep(0.05); HTTP.Response(200, "ok")) : HTTP.Response(404)
        end
        try
            for (size, query, n) in (("1400,1000", "", 11), ("600,900", "?narrow=1", 3))
                dom = mktempdir() do profile
                    dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=$size --virtual-time-budget=120000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/$query`; timeout=180)
                end
                checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
                @test !isnothing(checks)
                if !isnothing(checks)
                    for line in split(checks[1], '\n')
                        @test endswith(line, ":true")
                        endswith(line, ":true") || println("pdf_panel beside switch browser ($size): ", line)
                    end
                    @test count(==('\n'), checks[1]) + 1 == n
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "pdf_panel browser: the pages follow the panel's width when only its surroundings change it" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    # Snag pdf-panel-width-56126eb3: the pages were laid out again only when the
    # window was resized, at whatever width the panel had then, 200 px in a
    # hidden table row. Each case is a page of its own, in a frame the driver
    # sizes as a window. It runs in real time: under Chrome's virtual time the
    # frames' own timers hardly advance. An image that arrives once the checks
    # are done holds the load event, at which Chrome writes the page out.
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        pdf = tiny_pdf(PDF_PAGES)
        panel(title="Fixture"; kw...) = pdf_panel([title => "/doc.pdf"]; id="orig", kw...)
        words = repeat("words of the other column ", 12)
        frame(body...) = repr("text/html", htmx(h.style("body { margin: 0 } main { padding: 0 }"),
            h.main(pdf_ref("(p. 2)", "/doc.pdf"; page=2, panel="orig", id="ref", quoted="reported to the shared catalog"), body...);
            pico_version=nothing, hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        frames = Dict(
            "/box" => frame(h.div(; id="box", style="width: 800px")(panel())),
            "/row" => frame(h.table(; style="width: 100%")(h.tr(h.td("Name"), h.td("Text")),
                                                            h.tr(; id="row")(h.td(; colspan="2")(panel())))),
            "/cell" => frame(h.table(; style="width: 100%")(h.tr(h.td(words), h.td(panel(repeat("A long title ", 8)))))),
            "/flow" => frame(h.div(; style="--htmxo-pdf-height: none")(panel())),
            "/beside" => frame(h.div(; id="row")(pdf_beside(h.p("Text"), panel()))))
        driver = raw"""
        <!DOCTYPE html><html><body><img src="/hold" alt=""><script>
        (async function () {
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            const sleep = ms => new Promise(ok => setTimeout(ok, ms));
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await sleep(25); return cond(); };
            const settle = () => sleep(600);   // three times what a new width waits
            // The page `name` in a frame, its reference clicked and the passage's page drawn.
            async function open(name, width, height) {
                const f = document.createElement('iframe');
                f.style.cssText = 'display: block; border: 0; width: ' + width + 'px; height: ' + height + 'px';
                f.src = name;
                document.body.append(f);
                await new Promise(ok => f.onload = ok);
                const win = f.contentWindow, doc = f.contentDocument, aside = doc.getElementById('orig');
                const view = aside.querySelector('[data-htmxo-pdf-pages]'), layouts = [];
                const page = () => { const p = view.querySelector('.htmxo-pdf-page'); return p ? Math.round(parseFloat(p.style.width)) : 0; };
                new win.MutationObserver(list => { if (list.some(r => r.addedNodes.length)) layouts.push(page()); }).observe(view, {childList: true});
                const o = {f, win, doc, aside, view, layouts, page, row: doc.getElementById('row'),
                    size: (w, h) => { f.style.width = w + 'px'; if (h) f.style.height = h + 'px'; },
                    note: () => aside.querySelector('[data-htmxo-pdf-note]').textContent,
                    fits: () => view.clientWidth > 0 && page() === view.clientWidth && aside.scrollWidth === aside.clientWidth,
                    seen: () => ({view: view.clientWidth, page: page(), sideways: aside.scrollWidth - aside.clientWidth, layouts}),
                    show: async () => { doc.getElementById('ref').click(); await wait(() => !view.hasAttribute('aria-busy') && view.querySelector('[data-htmxo-pdf-drawn]')); }};
                return o;
            }
            try {
                // its surroundings narrow the panel and widen it again
                let p = await open('/box', 1000, 700);
                const box = p.doc.getElementById('box');
                await p.show();
                const wide = p.page();
                check('opens-at-its-width', p.fits() && wide > 700, p.seen());
                box.style.width = '500px';
                await wait(p.fits);
                check('narrowed', p.fits() && p.page() < 500, p.seen());
                box.style.width = '800px';
                await wait(p.fits);
                check('widened', p.fits() && p.page() === wide, p.seen());
                p.f.remove();
                // a new width while the file still loads: the passage is reached all the same
                p = await open('/box', 1000, 700);
                p.doc.getElementById('ref').click();
                p.doc.getElementById('box').style.width = '500px';
                p.win.htmxoPdf.toggle('orig', true);
                await wait(() => !p.view.hasAttribute('aria-busy') && p.view.querySelector('.htmxo-pdf-hit') && p.fits());
                check('narrowed-while-loading', p.note() === '' && p.fits() && p.aside.scrollTop > 100, [p.note(), p.seen(), p.aside.scrollTop]);
                p.f.remove();
                // an open table row follows a narrower window: the pages do not hold the table open
                p = await open('/row', 1000, 700);
                await p.show();
                p.size(700);
                await wait(() => p.fits() && p.page() < 700);
                check('open-row', p.fits() && p.doc.documentElement.scrollWidth <= 700, [p.seen(), p.doc.documentElement.scrollWidth]);
                // a row hidden while the window is resized is laid out once it is shown again, never at 200 px
                p.layouts.length = 0;
                p.row.hidden = true;
                await sleep(50);
                p.size(900);
                await settle();
                check('hidden-row-waits', p.layouts.length === 0, p.seen());
                p.row.hidden = false;
                await wait(() => p.fits() && p.page() > 700);
                check('shown-again', p.fits() && p.page() > 700 && p.layouts.length === 1, p.seen());
                p.f.remove();
                // the panel's kept size survives the same (it was set to -16px)
                p = await open('/beside', 1000, 700);
                localStorage.setItem('htmxo-pdf-size-beside', '420');
                await p.show();
                const kept = () => p.doc.querySelector('.htmxo-pdf-beside').style.getPropertyValue('--htmxo-pdf-reader-width');
                p.row.hidden = true;
                await sleep(50);
                p.size(900);
                await settle();
                p.row.hidden = false;
                await settle();
                check('kept-size', kept() === '420px' && p.fits(), [kept(), p.seen()]);
                localStorage.clear();
                p.f.remove();
                // a column sized by its content does not creep with the pages in it
                p = await open('/cell', 900, 700);
                await p.show();
                await settle();
                check('no-creep', p.fits() && p.layouts.length <= 2, p.seen());
                p.f.remove();
                // the window's own scrollbar, which the pages bring, narrows the panel
                p = await open('/flow', 980, 700);
                await p.show();
                await wait(p.fits);
                check('scrollbar', p.fits() && p.win.innerWidth > p.doc.documentElement.clientWidth, p.seen());
                p.f.remove();
                // a window whose scrollbar the pages bring at one width and lose at the next: they settle, and fit
                p = await open('/flow', 800, 3000);
                await p.show();
                p.layouts.length = 0;
                p.size(800, Math.ceil(p.doc.querySelector('main').getBoundingClientRect().height) - 8);
                await wait(() => p.layouts.length > 0);
                await settle();
                const settled = p.layouts.length;
                await settle();
                check('no-flicker', settled > 0 && p.layouts.length === settled && p.page() <= p.view.clientWidth &&
                      p.aside.scrollWidth === p.aside.clientWidth, [settled, p.seen()]);
                p.f.remove();
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
            fetch('/done');
        })();
        </script></body></html>
        """
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        done = Base.Event()
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            page = path == "/" ? driver : get(frames, path, nothing)
            page !== nothing ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) :
            path == "/doc.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) :
            path == "/hold" ? (wait(done); HTTP.Response(204)) :
            path == "/done" ? (notify(done); HTTP.Response(204)) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1200 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`; timeout=120)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel width browser: ", line)
                end
                @test count(==('\n'), checks[1]) + 1 == 11
            end
        finally
            notify(done)
            close(server)
        end
    end
end

@testitem "pdf_panel browser: a passage's mark covers its words however they are turned" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    # Todo 05xg5ci: a mark was always drawn upright from its run's start, so it
    # stood beside words that read sideways or upside down, even beside the page.
    # PDF.js's own text layer says where the words are. In real time, as in the
    # item before this one.
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        quoted = "is reported to the shared catalog"
        # The text of the last two runs up the page: sideways on an upright page,
        # and upright again on a turned one, as a wide table is often stored.
        names = ["upright", "turned-90", "turned-180", "turned-270", "sideways-text", "wide-table"]
        pdf = tiny_pdf(fill(PDF_PAGES[2], 6); rotate=[0, 90, 180, 270, 0, 90],
                       place=[fill("72 720 Td", 4); fill("0 1 -1 0 72 72 Tm", 2)])
        driver = raw"""
        <img src="/hold" alt=""><script>
        (async function () {
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await new Promise(ok => setTimeout(ok, 25)); return cond(); };
            const around = r => [r.left, r.top, r.right, r.bottom].map(Math.round);
            try {
                await wait(() => window.htmxoPdf);
                const aside = document.getElementById('orig'), names = NAMES, quoted = 'QUOTED';
                for (let n = 1; n <= names.length; n++) {
                    const page = () => aside.querySelector('.htmxo-pdf-page[data-htmxo-pdf-page="' + n + '"]');
                    document.getElementById('r' + n).click();
                    await wait(() => page() && page().querySelector('.htmxo-pdf-words') && page().querySelector('.htmxo-pdf-hit'));
                    const run = Array.from(page().querySelectorAll('.htmxo-pdf-words span')).find(s => s.textContent.includes(quoted));
                    const words = document.createRange(), from = run.textContent.indexOf(quoted);
                    words.setStart(run.firstChild, from);
                    words.setEnd(run.firstChild, from + quoted.length);
                    const w = words.getBoundingClientRect(), hits = page().querySelectorAll('.htmxo-pdf-hit'), m = hits[0].getBoundingClientRect();
                    const both = Math.max(0, Math.min(w.right, m.right) - Math.max(w.left, m.left)) * Math.max(0, Math.min(w.bottom, m.bottom) - Math.max(w.top, m.top));
                    const share = [both / (w.width * w.height), both / (m.width * m.height)];
                    check(names[n - 1] + '-covers-its-words', hits.length === 1 && Math.min(...share) > 0.75, [share, around(w), around(m)]);
                    check(names[n - 1] + '-not-sideways', aside.scrollWidth === aside.clientWidth, [aside.scrollWidth, aside.clientWidth]);
                }
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
            fetch('/done');
        })();
        </script>"""
        driver = replace(driver, "NAMES" => "['" * join(names, "', '") * "']", "QUOTED" => quoted)
        site = repr("text/html", htmx(h.main(
                (h.p("Reports ", pdf_ref("(p. $n)", "/doc.pdf"; page=n, panel="orig", id="r$n", quoted)) for n in eachindex(names))...,
                h.div(; style="width: 700px")(pdf_panel("/doc.pdf"; id="orig")));
            hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        site = replace(site, "</body>" => driver * "</body>")
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        done = Base.Event()
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], site) :
            path == "/doc.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) :
            path == "/hold" ? (wait(done); HTTP.Response(204)) :
            path == "/done" ? (notify(done); HTTP.Response(204)) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`; timeout=120)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel turned pages browser: ", line)
                end
                @test count(==('\n'), checks[1]) + 1 == 2length(names)
            end
        finally
            notify(done)
            close(server)
        end
    end
end

@testitem "pdf_panel browser: every placement ends above a bar fixed at the bottom of the window" setup=[PdfFixtures, ChromeDump] tags=[:unit, :browser] begin
    # Snag pdf-overlay-floa-0fc53f98 (Claude:pdf-crosslinks): the KB's overlay bar
    # (`htmx(...; overlay=true)`) is fixed along the window's bottom and publishes
    # its live height as `--htmxo-overlay-h`; an app's own fixed bottom bar
    # declares `--htmxo-sticky-bottom`. The panel ends above the higher of the
    # two in every placement, and below `--htmxo-sticky-top` (given in rem here),
    # follows the bar as it grows, and its tab and resize edge stay usable.
    using HTMXObjects, HTTP, Sockets
    import HTMXObjects: h
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        pdf = tiny_pdf(PDF_PAGES)
        ref(id, text; kw...) = pdf_ref(text, "/doc.pdf"; panel="pdf", id, kw...)
        content = h.div(; id="content")(
            h.p("Intro ", ref("r1", "(p. 1)"; page=1, quoted="every collector and of everyone who works with samples"), "."),
            h.div(; style="height: 1200px"),
            h.p("Lower down ", ref("r2", "(p. 2)"; page=2, quoted="reported to the shared catalog"), "."),
            h.div(; style="height: 2500px"))
        # A sticky header 3rem high, and a bar like the KB's: fixed along the
        # bottom, its live height in `--htmxo-overlay-h` and the body's padding.
        shell = h.style(Raw(raw"""
        :root { --htmxo-sticky-top: 3rem; }
        #head { position: sticky; top: 0; z-index: 40; height: 3rem; margin: 0; background: #ddd; }
        #bar { position: fixed; left: 0; right: 0; bottom: 0; height: 70px; z-index: 2147483000; background: #222; }
        """))
        bar = h.script(Raw(raw"""
        (function () {
            const bar = document.getElementById('bar');
            const sync = () => { document.documentElement.style.setProperty('--htmxo-overlay-h', bar.offsetHeight + 'px');
                                 document.body.style.paddingBottom = bar.offsetHeight + 'px'; };
            new ResizeObserver(sync).observe(bar);
            sync();
        })();
        """))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
            const checks = [];
            const check = (name, ok, seen) => checks.push([ok ? name : name + ' ' + JSON.stringify(seen), Boolean(ok)]);
            // Each wait asks the server (50 ms of real time, for PDF.js's real work), then lets
            // 20 ms of virtual time pass, so that Chrome draws frames (see the floating item).
            const tick = () => fetch('/tick').then(r => r.text()).then(() => new Promise(ok => setTimeout(ok, 20)));
            const wait = async (cond, n = 400) => { for (let i = 0; i < n && !cond(); i++) await tick(); return cond(); };
            const aside = document.getElementById('pdf'), wrap = aside.closest('[data-htmxo-pdf-placements]');
            const placement = () => wrap.dataset.htmxoPdfPlacement, rect = el => el.getBoundingClientRect();
            const ref = id => document.getElementById(id), bar = document.getElementById('bar');
            const H = () => innerHeight, rem = parseFloat(getComputedStyle(document.documentElement).fontSize), T = 3 * rem;
            const floor = () => H() - rect(bar).height;
            const handle = () => wrap.querySelector(':scope > .htmxo-pdf-resize'), tab = () => wrap.querySelector(':scope > .htmxo-pdf-tab');
            const button = p => aside.querySelector('[data-htmxo-pdf-place="' + p + '"]');
            const drawn = n => aside.querySelector('.htmxo-pdf-page[data-htmxo-pdf-page="' + n + '"][data-htmxo-pdf-drawn]');
            const busy = () => aside.querySelector('[data-htmxo-pdf-pages]').hasAttribute('aria-busy');
            const hit = key => aside.querySelector('.htmxo-pdf-hit[data-htmxo-pdf-key="' + key + '"]');
            const near = (a, b, d = 2) => Math.abs(a - b) <= d;
            const at = (x, y) => document.elementFromPoint(x, y);
            // whether a click at the middle of `el` reaches it, and one just above its lower edge
            const reach = el => { const r = rect(el), e = at(r.left + r.width / 2, r.top + r.height / 2); return !!e && (e === el || el.contains(e)); };
            const reachLow = el => { const r = rect(el), e = at(r.left + r.width / 2, r.bottom - 4); return !!e && (e === el || el.contains(e)); };
            const pointer = (type, el, x, y) => el.dispatchEvent(new PointerEvent(type, {bubbles: true, cancelable: true,
                pointerId: 5, isPrimary: true, button: 0, buttons: type === 'pointerup' ? 0 : 1, clientX: x, clientY: y, pointerType: 'mouse'}));
            const drag = (el, dy) => { const r = rect(el), x = r.left + r.width / 2, y = r.top + r.height / 2;
                pointer('pointerdown', el, x, y); pointer('pointermove', el, x, y + dy / 2);
                pointer('pointermove', el, x, y + dy); pointer('pointerup', el, x, y + dy); };
            const setBar = px => { bar.style.height = px + 'px'; return wait(() => getComputedStyle(document.documentElement).getPropertyValue('--htmxo-overlay-h').trim() === px + 'px'); };
            const settle = async () => { for (let i = 0; i < 4; i++) await tick(); };
            try {
                check('bar', near(floor(), H() - 70, 0.5) && getComputedStyle(document.documentElement).getPropertyValue('--htmxo-overlay-h').trim() === '70px');
                // beside, stuck below the header: its lower edge (and the divider's) above the bar
                ref('r1').click();
                await wait(() => !busy() && drawn(1));
                scrollTo(0, 300);
                await settle();
                const s = rect(aside);
                check('beside', placement() === 'beside' && near(s.top, T + 0.5 * rem) && near(s.bottom, floor() - 0.5 * rem) &&
                      near(rect(handle()).bottom, floor() - 0.5 * rem) && reachLow(aside), {s, floor: floor(), handle: rect(handle())});
                // on the right: from the header down to the bar, its edge too
                button('right').click();
                await settle();
                const p = rect(aside);
                check('right', placement() === 'right' && near(p.top, T) && near(p.bottom, floor()) &&
                      near(rect(handle()).bottom, floor()) && reachLow(aside), {p, floor: floor(), T});
                // below: half the window high, standing on the bar
                button('bottom').click();
                await settle();
                const b = rect(aside);
                check('bottom', placement() === 'bottom' && near(b.bottom, floor()) && near(b.height, 0.5 * H()) &&
                      near(rect(handle()).top + rect(handle()).height / 2, b.top) && reach(handle()) && reachLow(aside), {b, floor: floor()});
                // dragged up as far as it goes: 2.5rem short of the header, which is given in rem
                drag(handle(), -1000);
                await tick();
                const most = floor() - T - 2.5 * rem;
                check('bottom-highest', near(rect(aside).height, most) && near(rect(aside).bottom, floor()) &&
                      localStorage.getItem('htmxo-pdf-size-bottom') === String(Math.round(most)), {h: rect(aside).height, most});
                drag(handle(), 400);
                await tick();
                // the bar grows (the KB's chat opens): the panel rises with it, and back
                await setBar(300);
                await tick();
                check('follows-bar', near(rect(aside).bottom, H() - 300) && rect(aside).top >= T - 0.5, rect(aside));
                await setBar(70);
                await tick();
                check('follows-bar-back', near(rect(aside).bottom, floor()), rect(aside));
                // an app's own fixed bottom bar higher than the KB's: the higher one counts
                document.documentElement.style.setProperty('--htmxo-sticky-bottom', '90px');
                await tick();
                check('sticky-bottom', near(rect(aside).bottom, H() - 90), rect(aside));
                document.documentElement.style.removeProperty('--htmxo-sticky-bottom');
                await tick();
                // closed below: its tab stands on the bar, where it takes a click
                aside.querySelector('[data-htmxo-pdf-close]').click();
                check('bottom-tab', !tab().hidden && near(rect(tab()).bottom, floor()) && reach(tab()), rect(tab()));
                tab().click();
                await wait(() => !busy());
                // on the right, a reference under the bar is not in view: its mark scrolls it above the bar
                button('right').click();
                await settle();
                scrollTo(0, scrollY + rect(ref('r2')).top - 300);
                await tick();
                ref('r2').click();
                const key = ref('r2').dataset.htmxoPdfKey;
                await wait(() => !busy() && drawn(2) && hit(key));
                scrollTo(0, scrollY + rect(ref('r2')).top - (H() - 40));
                await tick();
                check('r2-under-bar', rect(ref('r2')).top > floor(), rect(ref('r2')));
                hit(key).click();
                await tick();
                check('mark-lifts-ref', rect(ref('r2')).bottom <= floor() && rect(ref('r2')).top >= T, rect(ref('r2')));
                // closed on the right: its tab in the middle of the band between the header and the bar
                aside.querySelector('[data-htmxo-pdf-close]').click();
                const t = rect(tab());
                check('right-tab', near((t.top + t.bottom) / 2, (T + floor()) / 2) && reach(tab()), {t, T, floor: floor()});
            } catch (error) {
                check('error ' + error.message, false);
            }
            const result = document.createElement('pre');
            result.id = 'checks';
            result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
            document.body.appendChild(result);
        });
        """))
        page = repr("text/html", htmx(h.h1(; id="head")("Header"),
                h.main(pdf_beside(content, pdf_panel(["Fixture" => "/doc.pdf"]; id="pdf"); placements=(:beside, :right, :bottom))),
                h.div(; id="bar"), bar, driver;
            extra_head=(shell,), hyperscript_version=nothing, feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" ? HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], page) :
            path == "/doc.pdf" ? HTTP.Response(200, ["Content-Type" => "application/pdf"], pdf) :
            path == "/tick" ? (sleep(0.05); HTTP.Response(200, "ok")) : HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1280,900 --virtual-time-budget=120000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`; timeout=180)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            if !isnothing(checks)
                for line in split(checks[1], '\n')
                    @test endswith(line, ":true")
                    endswith(line, ":true") || println("pdf_panel bottom bar browser: ", line)
                end
                @test count(==('\n'), checks[1]) + 1 == 12
            end
        finally
            close(server)
        end
    end
end
