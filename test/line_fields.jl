# The control of a `String` input shows a long value whole: a text area one line
# high that grows as its value wraps, and otherwise behaves as an `<input>`
# (snag websim-five-help-1b52d93b, decision 0clfcse).

@testmodule LineFieldFixtures begin
    using HTMXObjects
    using HTMXObjects.DynamicObjects: option_domain
    export LineFieldApp, LONG_REGIMEN, SAVED

    const LONG_REGIMEN = join(("100% q 24 x 14" for _ in 1:12), ", then ")
    const SAVED = String[]
    @htmx struct LineFieldApp
        __page__(content) = HTMXObjects.pico_page(content; title="Lines", lang="en", assets=:vendor)
        "Regimen"
        @param regimen::String = "100% q 24 x 14"
        "Comment"
        @param comment::Union{Nothing,String} = nothing
        "Code"
        @param code::String = "A1"
        "Dose"
        @param dose::Float64 = 60.0
        "Arm"
        @param arm::String = "a"
        @options(arm) = option_domain(["a" => "A", "b" => "B"])
        "Result"
        @get result() = h.p("result:", regimen, ":", dose, ":", code, ":", something(comment, "none"); class="result")
        "Other"
        @get other() = h.p("other:", regimen, ":", dose, ":", code, ":", arm, ":", something(comment, "none"); class="result")
        "Save"
        @post save(; title::String) = (push!(SAVED, title); h.p("saved:", title; id="saved"))
        @get index() = semantic_app(__self__; presentation=:tabs, title="Lines",
            select=entry -> entry.name in (:result, :other))
        @get form() = semantic_app(__self__; select=entry -> entry.name === :save)
    end
    # One input keeps a plain field.
    HTMXObjects.semantic_control(::LineFieldApp, ::Val{:code}, c) =
        linput((; code=c.value); label=c.label)
end

@testitem "a String input's control is a one-line text area that wraps" setup=[LineFieldFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    route!(LineFieldApp(); operation_policy=:blocking)
    page(url; headers=["HX-Request" => "true"]) = String(dispatch(:GET, url; headers).body)
    tag(html, name) = only(m.match for m in eachmatch(Regex("<(?:input|textarea|select)[^>]*name=\"$name\"[^>]*>"), html))
    html = page("/")
    regimen = tag(html, "regimen")
    @test startswith(regimen, "<textarea ") && contains(regimen, "class=\"htmxo-line\"")
    @test contains(regimen, "rows=\"1\"") && contains(regimen, "aria-multiline=\"false\"")
    @test contains(html, ">100% q 24 x 14</textarea>")
    # An optional text is one too. Numbers and choices keep their controls, and
    # so does an input whose app draws it itself.
    @test startswith(tag(html, "comment"), "<textarea ")
    @test startswith(tag(html, "dose"), "<input ")
    @test !contains(html, r"<textarea[^>]*name=\"arm\"")
    @test startswith(tag(html, "code"), "<input ")
    # Any other type an operation takes as text is drawn as before.
    drawn(T, value=nothing) = repr("text/html", HTMXObjects._typed_control(T, "x", "X", value, (;)))
    @test all(T -> contains(drawn(T), "<input "), (Symbol, Int, Union{Nothing,Float64}))
    @test all(T -> contains(drawn(T), "htmxo-line"), (String, Union{Nothing,String}, SubString{String}))
    # The value stays one line, as an `<input>`'s does, and is escaped once.
    @test contains(drawn(String, "a \r\n b\nc\n"), ">a b c</textarea>")
    @test contains(drawn(String, "a < b & c"), ">a &lt; b &amp; c</textarea>")
    @test contains(drawn(String, ""), "></textarea>")
    # Required, described and read back like any other control.
    @test contains(page("/form"), r"<textarea[^>]*name=\"title\"[^>]*required")
    @test contains(page("/?regimen=50%25%20q%2012"), ">50% q 12</textarea>")
    # Markdown shows its value as an `<input>`'s; a text area for prose stays out.
    shown(control) = HTMXObjects.to_markdown_string(h.div(control))
    line = HTMXObjects._typed_control(String, "x", "Regimen", "100% q 24", (;))
    @test shown(line) == shown(linput("x"; label="Regimen", value="100% q 24"))
    @test !contains(shown(h.label("Note", h.textarea("prose"; name="note"))), "prose")
end

@testitem "a String input's control wraps, and keeps an input's Enter and paste, in a real browser" setup=[LineFieldFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTMXObjects.BrowserChecks, HTTP
        empty!(SAVED)
        route!(LineFieldApp(); operation_policy=:blocking)
        vendorfiles()
        # A browser without `field-sizing`: it says so, and does not size by it.
        older(handler) = req -> begin
            response = handler(req)
            contains(req.target, "older=1") || return response
            page = String(HTMXObjects._message_body_bytes(response))
            body = replace(page,
                "<head>" => "<head><script>CSS.supports = () => false;</script>" *
                    "<style>textarea.htmxo-line { field-sizing: fixed !important; }</style>"; count=1)
            body == page && error("the page has no <head> to change")
            HTTP.Response(response.status, ["Content-Type" => "text/html; charset=utf-8"], body)
        end
        server = serve(; host="127.0.0.1", port=0, listenany=true, async=true,
            middleware=[older], operation_log=nothing, access_log=nothing)
        base = "http://127.0.0.1:$(HTTP.port(server))"
        paste(b, text) = evaluate(b, """(() => {
            const data = new DataTransfer(); data.setData('text/plain', $(HTMXObjects.JSON.json(text)));
            document.activeElement.dispatchEvent(new ClipboardEvent('paste', {clipboardData: data, bubbles: true, cancelable: true}));
        })()""")
        height(b, name) = evaluate(b, "document.querySelector('[name=\"$name\"]').getBoundingClientRect().height")
        value(b, name) = evaluate(b, "document.querySelector('[name=\"$name\"]').value")
        whole(b) = evaluate(b, "(f => f.scrollHeight <= f.clientHeight + 1 && f.scrollWidth <= f.clientWidth + 1)(document.querySelector('[name=\"regimen\"]'))")
        select(b, name) = evaluate(b, "(f => { f.focus(); f.select(); })(document.querySelector('[name=\"$name\"]'))")
        settled = "document.querySelector('.tab-panel:not(.u-hidden) .result')"
        try
            with_browser() do b
                for query in ("", "?older=1")
                    @test open_page(b, "$base/$query"; ready="window.htmx && window.__htmxoSemanticFollow && $settled")
                    # A short value: as high as the `<input>` beside it.
                    @test wait_for(b, "Math.abs(document.querySelector('[name=\"regimen\"]').offsetHeight - document.querySelector('[name=\"code\"]').offsetHeight) <= 1")
                    one = height(b, "regimen")
                    # A long one shows whole, on more lines, and shrinks again.
                    select(b, "regimen")
                    type_text(b, LONG_REGIMEN)
                    @test wait_for(b, "document.querySelector('[name=\"regimen\"]').offsetHeight > $(1.8one)")
                    @test whole(b) === true
                    # Enter applies it, leaves the focus, and adds no line.
                    press(b, "Enter")
                    @test wait_for(b, "$settled.textContent.includes($(repr(LONG_REGIMEN)))")
                    @test evaluate(b, "document.activeElement.name") == "regimen"
                    @test value(b, "regimen") == LONG_REGIMEN
                    select(b, "regimen")
                    type_text(b, "50% q 12")
                    @test wait_for(b, "document.querySelector('[name=\"regimen\"]').offsetHeight <= $(one + 1)")
                    # Pasted line breaks become spaces, where the caret is, and
                    # one undo takes the paste back.
                    press(b, "End")
                    paste(b, "\n x 2,\r\n  then\n100% q 24\n")
                    @test value(b, "regimen") == "50% q 12 x 2, then 100% q 24"
                    evaluate(b, "document.execCommand('undo')")
                    @test value(b, "regimen") == "50% q 12"
                    press(b, "Enter")
                    @test wait_for(b, "$settled.textContent.includes(':50% q 12:') || $settled.textContent.includes('result:50% q 12:')")
                end

                # Enter submits a form through its button, once, as from an `<input>`.
                @test open_page(b, "$base/form"; ready="window.htmx && window.__htmxoSemanticFollow")
                # An empty required field is the browser's to refuse.
                select(b, "title")
                press(b, "Enter")
                sleep(0.3)
                @test isempty(SAVED)
                type_text(b, "first title")
                press(b, "Enter")
                @test wait_for(b, "document.getElementById('saved')?.textContent === 'saved:first title'")
                sleep(0.3)
                @test SAVED == ["first title"]
            end
        finally
            close(server)
        end
    end
end
