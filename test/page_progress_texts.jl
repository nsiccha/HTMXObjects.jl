using TestItemRunner

# An app's `:auto` pollers said "Loading packages: HTMXObjects, WebSim" while its
# worker process got ready, and the app could not change the words: HTMXObjects
# draws those pollers, and Treebars looked nowhere but at the page's language.
# The app now declares `__progress_texts__` once on its root; the value holds like
# `__lang__`, and Treebars reads it through `HTMXObjects.page_progress_texts()`
# (Treebars snag `an-app-s-own-pro-60ae5bae`, todo `0zxyp51`).

@testitem "__progress_texts__ holds for the route, its :auto polls and its subtrees" tags=[:unit] begin
    using HTMXObjects, HTTP, Treebars, Test
    import HTMXObjects: h

    # Rendered on the request's task, so it shows the value the answer holds.
    struct TextsReading end
    words(::Nothing) = "none"
    words(texts::TreebarTexts) = texts.polling
    words(texts::Tuple) = join(map(words, texts), "+")
    Base.show(io::IO, ::MIME"text/html", ::TextsReading) =
        print(io, "<p>words=", words(HTMXObjects.page_progress_texts()), "</p>")

    gate = Base.Event()
    own = treebar_texts(:en; polling="Calculating")
    both = (treebar_texts(:en; polling="Drawing"), treebar_texts(:de; polling="Zeichnet"))
    @htmx struct ProgressTextsLab
        mode::Symbol
        __progress_texts__ = mode === :own ? both : nothing
        @direct @get progress_texts_lab_now() = TextsReading()
    end
    @htmx struct ProgressTextsApp
        __progress_texts__ = own
        "Compute the worded report"
        @get progress_texts_slow() = (wait(gate); TextsReading())
        @direct @get progress_texts_now() = TextsReading()
        @direct @get progress_texts_same() = h.p("same=", HTMXObjects.page_progress_texts() === own)
        @include progress_texts_lab(mode::Symbol) = ProgressTextsLab(mode)
    end
    @htmx struct ProgressTextsPlainApp
        @direct @get progress_texts_plain_now() = TextsReading()
    end
    route!(ProgressTextsApp())
    route!(ProgressTextsPlainApp())

    hx = ["HX-Request" => "true"]
    body(target) = String(HTMXObjects._message_body_bytes(dispatch(:GET, target; headers=hx)))
    running(b) = contains(b, "hx-trigger=\"every ")
    function poll_url(b)
        found = match(Regex("hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\""), b)
        found === nothing && error("no poll URL in response:\n" * b)
        replace(only(found.captures), "&amp;" => "&")
    end
    function settle(target)
        for _ in 1:400
            b = body(target)
            running(b) || return b
            sleep(0.025)
        end
        error("operation never settled: $target")
    end

    try
        @test contains(body("/progress_texts_now"), "words=Calculating<")
        @test contains(body("/progress_texts_same"), "same=true")
        # The innermost declaration wins; `nothing` keeps the enclosing one.
        @test contains(body("/progress_texts_lab/own/progress_texts_lab_now"), "words=Drawing+Zeichnet<")
        @test contains(body("/progress_texts_lab/off/progress_texts_lab_now"), "words=Calculating<")
        @test contains(body("/progress_texts_plain_now"), "words=none<")
        @test HTMXObjects.page_progress_texts() === nothing

        # An `:auto` operation's poll answers hold it too.
        first = body("/progress_texts_slow")
        @test running(first)
        url = poll_url(first)
        @test running(body(url))
        notify(gate)
        @test contains(settle(url), "words=Calculating<")
    finally
        notify(gate)
    end

    # refused: a declaration that is no texts, or not one per language, fails
    # the route, named after its struct, before the route body runs (todo
    # `0zxyp51`'s contract; no silent errors, dev §1)
    @htmx struct ProgressTextsBadApp
        value::Any
        __progress_texts__ = value
        @get progress_texts_bad() = h.p("never rendered")
    end
    route!(ProgressTextsBadApp("Calculating"))
    bad = dispatch(:GET, "/progress_texts_bad"; headers=["Accept" => "text/html"])
    @test bad.status == 500 && !contains(String(HTMXObjects._message_body_bytes(bad)), "never rendered")
    refusal(value) = try
        HTMXObjects._page_meta_of(Any[ProgressTextsBadApp(value)])
        nothing
    catch e
        e
    end
    for value in ("Calculating", :en, (; polling="Calculating"), [own], (own, :de), ())
        err = refusal(value)
        @test err isa ArgumentError && contains(err.msg, "`__progress_texts__` on ProgressTextsBadApp")
    end
    twice = refusal((own, treebar_texts(:de), treebar_texts(:en)))
    @test twice isa ArgumentError && contains(twice.msg, "`__progress_texts__` on ProgressTextsBadApp") &&
        contains(twice.msg, "per language") && contains(twice.msg, "(:en, :de, :en)")
end

@testitem "a running :auto poller writes the app's __progress_texts__" tags=[:unit] begin
    using HTMXObjects, HTTP, Treebars, Test
    import HTMXObjects: h

    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing
    gate = Base.Event()
    # What a computation's node shows while its worker process loads packages.
    function load_packages(status, noted)
        Treebars.with_progress(status; description="") do phase
            Treebars.update_progress!(phase,
                DynamicObjects.progress_notes(:loading_packages; packages="HTMXObjects, WebSim"))
            notify(noted)
            wait(gate)
        end
        h.p("done")
    end
    own_noted, plain_noted, german_noted = Base.Event(), Base.Event(), Base.Event()
    own = treebar_texts(:en,
        DynamicObjects.progress_notes => (loading_packages = "Starting the simulator",);
        polling="Calculating")
    @htmx struct ProgressTextsOwnApp
        __progress_texts__ = own
        "Simulate"
        @get progress_texts_own_slow() = load_packages(__status__, own_noted)
    end
    @htmx struct ProgressTextsBuiltinApp
        "Simulate"
        @get progress_texts_builtin_slow() = load_packages(__status__, plain_noted)
    end
    # English words say nothing about a German page.
    @htmx struct ProgressTextsGermanApp
        __lang__ = "de"
        __progress_texts__ = own
        "Simulieren"
        @get progress_texts_german_slow() = load_packages(__status__, german_noted)
    end
    hx = ["HX-Request" => "true"]
    body(target) = String(HTMXObjects._message_body_bytes(dispatch(:GET, target; headers=hx)))
    function poll(target, noted)
        found = match(Regex("hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\""), body(target))
        wait(noted)
        body(replace(only(found.captures), "&amp;" => "&"))
    end
    # Treebars follows the declaration from the generation that reads the
    # accessor; an older one keeps its built-in words.
    follows = isdefined(Base.get_extension(Treebars, :HTMXObjectsExt), :_page_texts)
    route!(ProgressTextsOwnApp())
    route!(ProgressTextsBuiltinApp())
    route!(ProgressTextsGermanApp())
    try
        worded = poll("/progress_texts_own_slow", own_noted)
        builtin = poll("/progress_texts_builtin_slow", plain_noted)
        german = poll("/progress_texts_german_slow", german_noted)
        @test all(contains("treebar-poller"), (worded, builtin, german))
        @test contains(builtin, "Loading packages: HTMXObjects, WebSim") && contains(builtin, ">Polling<")
        @test contains(german, "Pakete werden geladen: HTMXObjects, WebSim") && !contains(german, "Starting the simulator")
        if follows
            @test contains(worded, "Starting the simulator") && !contains(worded, "Loading packages")
            @test contains(worded, ">Calculating<") && !contains(worded, ">Polling<")
        else
            @test_broken contains(worded, "Starting the simulator")
        end
    finally
        notify(gate)
    end
end
