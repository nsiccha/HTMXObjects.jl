using TestItemRunner

# A route's declared `__lang__` held only around the page shell, which runs
# after the operation has rendered its poller, so Treebars wrote the `:auto`
# poller of a German page in English ("❚❚ Polling — 6s so far"). The language
# now holds while the operation runs, and Treebars reads it through
# `HTMXObjects.page_lang()` (snag `treebars-poller-b46d6ecb`, todo `00ffv2g`).

@testitem "an :auto poller writes Treebars' words in the page's __lang__" tags=[:unit] begin
    using HTMXObjects, HTTP, Treebars, Test
    import HTMXObjects: h

    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing
    gate = Base.Event()
    @htmx struct PageLangGermanApp
        __lang__ = "de"
        "Bericht berechnen"
        @get page_lang_de_slow() = (wait(gate); h.p("fertig"))
        @direct @get page_lang_de_now() = h.p("lang=", something(HTMXObjects.page_lang(), "none"))
    end
    @htmx struct PageLangPlainApp
        "Compute the report"
        @get page_lang_plain_slow() = (wait(gate); h.p("done"))
        @direct @get page_lang_plain_now() = h.p("lang=", something(HTMXObjects.page_lang(), "none"))
    end
    route!(PageLangGermanApp())
    route!(PageLangPlainApp())
    hx = ["HX-Request" => "true"]
    body(target) = String(HTMXObjects._message_body_bytes(dispatch(:GET, target; headers=hx)))
    try
        german = body("/page_lang_de_slow")
        @test contains(german, "treebar-poller")
        @test contains(german, "data-treebar-texts")
        @test contains(german, "Läuft")
        @test contains(german, "Live-Aktualisierung anhalten")
        @test !contains(german, ">Polling<")
        plain = body("/page_lang_plain_slow")
        @test contains(plain, "treebar-poller")
        @test !contains(plain, "data-treebar-texts")
        @test contains(plain, ">Polling<")
        @test contains(plain, "Pause live updates")
        # A route body that runs on the request's task (`@direct`) reads it too;
        # outside a route there is none.
        @test contains(body("/page_lang_de_now"), "lang=de")
        @test contains(body("/page_lang_plain_now"), "lang=none")
        @test HTMXObjects.page_lang() === nothing
    finally
        notify(gate)
    end
end

# An app that declared its pages German still got English error articles until
# it also set `__error_texts__`.
@testitem "error messages are written in the page's declared language" tags=[:unit] begin
    using HTMXObjects, HTTP, Test
    import HTMXObjects: h

    @htmx struct ErrorLangGermanApp
        __lang__ = "de"
        __page__(body) = HTMXObjects.pico_page(body)
        @get error_lang_de(; region::String) = h.p(region)
        @get error_lang_de_broken() = error("kaputt")
        @get error_lang_de_part() = h.div(safely(() -> error("kaputt"); obj=__self__), safely(() -> error("kaputt")))
        @get error_lang_de_list() = h.form(HTMXObjects.choice_list((; region="a"), ["a", "b"]))
    end
    @htmx struct ErrorLangOwnApp
        __lang__ = "de"
        __error_texts__ = error_texts(:en)
        @get error_lang_own_broken() = error("broken")
        @get error_lang_own_list() = h.form(HTMXObjects.choice_list((; region="a"), ["a", "b"]; texts=__error_texts__))
    end
    @htmx struct ErrorLangPlainApp
        @get error_lang_plain_broken() = error("broken")
        @get error_lang_plain_list() = h.form(HTMXObjects.choice_list((; region="a"), ["a", "b"]; texts=__error_texts__))
    end
    foreach(route!, (ErrorLangGermanApp(), ErrorLangOwnApp(), ErrorLangPlainApp()))
    body(target; hx=true) = String(HTMXObjects._message_body_bytes(dispatch(:GET, target;
        headers=hx ? ["HX-Request" => "true"] : ["Accept" => "text/html"], operation_policy=:blocking)))
    de, en = error_texts(:de), error_texts(:en)
    words(t) = first(split(t.server_fault, "{id}"))
    @test words(de) != words(en)
    @test contains(body("/error_lang_de_broken"), words(de)) && !contains(body("/error_lang_de_broken"), words(en))
    @test contains(body("/error_lang_de"), replace(de.missing_param, "{name}" => "region"))
    @test count(words(de), body("/error_lang_de_part")) == 2
    @test contains(body("/error_lang_de_list"), de.choice_search)
    # The page's own runtime has the same words.
    @test contains(body("/error_lang_de_list"; hx=false), "data-htmxo-error-texts") && contains(body("/error_lang_de_list"; hx=false), de.request_failed)
    # The app's own setting wins, and a page without a language stays English.
    @test contains(body("/error_lang_own_broken"), words(en)) && contains(body("/error_lang_own_list"), en.choice_search)
    @test contains(body("/error_lang_plain_broken"), words(en)) && contains(body("/error_lang_plain_list"), en.choice_search)
end
