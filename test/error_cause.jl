using TestItemRunner


@testitem "an app that shows its errors' causes shows a server fault's exception and log entry" tags=[:unit, :server] begin
    using HTMXObjects, HTTP
    import HTMXObjects: _clear_operation_polls!

    struct ShownFault <: Exception
        detail::String
    end
    Base.showerror(io::IO, e::ShownFault) = print(io, "ShownFault: ", e.detail)

    @htmx struct CauseChild
        @get child_boom() = error("child exploded")
    end
    @htmx struct CauseApp
        __show_error_cause__ = true
        @get boom() = error("the <cause> & its\nsecond line")
        @get typed() = throw(ShownFault("unknown distribution :Normal_"))
        @get refused() = throw(CallerFault(404, "unknown probe 7"))
        @get long() = error(repeat("x", 20_000))
        @get missing_param(; n::Int) = h.p(n)
        @include child = CauseChild()
    end
    @htmx struct QuietApp
        @get quiet_boom() = error("not for the caller")
    end
    @htmx struct OffApp
        __show_error_cause__ = false
        @get off_boom() = error("not for the caller either")
    end
    @htmx struct BadSettingApp
        __show_error_cause__ = "yes"
        @get bad_boom() = error("bad setting")
    end
    @htmx struct GermanCauseApp
        __show_error_cause__ = true
        __error_texts__ = error_texts(:de)
        @get german_boom() = error("auf Deutsch")
    end
    _clear_operation_polls!()
    for app in (CauseApp(), QuietApp(), OffApp(), BadSettingApp(), GermanCauseApp())
        route!(app; operation_policy=:blocking)
    end
    body(r) = String(HTMXObjects._message_body_bytes(r))
    hx(target) = dispatch(:GET, target; headers=["HX-Request" => "true"])

    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            answer = hx("/boom")
            uid = HTTP.header(answer, "X-HTMXO-Error-Id")
            path = joinpath(dir, "$uid.log")
            html = body(answer)
            # The error-id line, then the type, bold, and the message as written
            # (escaped), in a block that wraps.
            @test contains(html, "<header>Error</header><p>Something went wrong. Error ID: <code>$uid</code></p>")
            @test contains(html, "<p><strong>ErrorException</strong></p><pre class=\"htmxo-error-cause\">the &lt;cause&gt; &amp; its\nsecond line</pre>")
            # The log entry, under a disclosure that names its file.
            @test contains(html, "<details class=\"htmxo-error-log-entry\"><summary>Log entry <code>$path</code></summary><pre class=\"htmxo-error-log\">")
            @test contains(html, "uid:       $uid")
            @test contains(html, "Stacktrace:")
            # The message's own type prefix is not repeated.
            typed = body(hx("/typed"))
            @test contains(typed, "<p><strong>ShownFault</strong></p><pre class=\"htmxo-error-cause\">unknown distribution :Normal_</pre>")
            # A caller fault's article is unchanged: it shows its message already.
            refused = body(hx("/refused"))
            @test contains(refused, "<header>Not Found</header><p>unknown probe 7</p>")
            @test !contains(refused, "htmxo-error-cause") && !contains(refused, "<details")
            @test !contains(body(hx("/missing_param")), "htmxo-error-cause")
            # A message too long for the page is left out whole; the log holds it.
            long = body(hx("/long"))
            @test contains(long, "<p>The message is 19.531 KiB long, too long for this page; the log entry holds it.</p>")
            @test !contains(long, "htmxo-error-cause")
            @test contains(long, repeat("x", 20_000))   # inside the log entry
            # An `@include`d struct inherits the root's setting.
            @test contains(body(hx("/child/child_boom")), "child exploded</pre>")
            # The Markdown answer carries it too.
            plain = dispatch(:GET, "/boom"; headers=["Accept" => "text/markdown"])
            @test plain.status == 500
            @test contains(body(plain), "**ErrorException**")
            @test contains(body(plain), "the <cause> & its")
            # Without the setting, or with it false, the article is as before.
            for (target, text) in ("/quiet_boom" => "not for the caller", "/off_boom" => "not for the caller either")
                quiet = hx(target)
                quiet_uid = HTTP.header(quiet, "X-HTMXO-Error-Id")
                @test body(quiet) == "<article aria-invalid=\"true\"><header>Error</header><p>Something went wrong. Error ID: <code>$quiet_uid</code></p></article>"
                @test contains(read(joinpath(dir, "$quiet_uid.log"), String), text)
            end
            # refused: a setting that is not a Bool.
            @test_throws "__show_error_cause__ must be true or false, got \"yes\"" HTMXObjects._show_error_cause(BadSettingApp())
            # In the app's language.
            german = body(hx("/german_boom"))
            @test contains(german, "<summary>Protokolleintrag <code>")
            @test contains(german, "auf Deutsch</pre>")
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
end

@testitem "a failed polled operation's terminal shows its cause" tags=[:unit, :server, :semantic] begin
    using HTMXObjects, HTTP, Treebars
    import HTMXObjects: _clear_operation_polls!
    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing

    gate = Base.Event()
    @htmx struct PolledCauseApp
        __show_error_cause__ = true
        "Compute the doomed report"
        @get doomed() = (wait(gate); error("polled cause"))
    end
    _clear_operation_polls!()
    route!(PolledCauseApp())
    body(r) = String(HTMXObjects._message_body_bytes(r))
    hx(target) = dispatch(:GET, target; headers=["HX-Request" => "true"])
    running(r) = contains(body(r), "hx-trigger=\"every ")
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            started = hx("/doomed")
            @test running(started)
            url = replace(only(match(r"hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\"",
                                     body(started)).captures), "&amp;" => "&")
            notify(gate)
            failed = nothing
            for _ in 1:400
                answer = hx(url)
                running(answer) || (failed = answer; break)
                sleep(0.025)
            end
            uid = HTTP.header(failed, "X-HTMXO-Error-Id")
            @test contains(body(failed), "class=\"treebar-terminal\"")
            @test contains(body(failed), "<p><strong>ErrorException</strong></p><pre class=\"htmxo-error-cause\">polled cause</pre>")
            @test contains(body(failed), "<code>$(joinpath(dir, "$uid.log"))</code>")
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
end

@testitem "an app can show a refusal as its message alone" tags=[:unit, :server, :semantic] begin
    using HTMXObjects, HTTP, Treebars
    import HTMXObjects: _clear_operation_polls!
    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing

    gates = Dict(k => Base.Event() for k in ("bare", "bare_fault", "full"))
    @htmx struct BareChild
        @get child_refused() = throw(CallerFault(400, "write it as 100% q 24 x 14"; param=:regimen))
    end
    @htmx struct BareRefusalApp
        __show_refusal_details__ = false
        @get refused() = throw(CallerFault(404, "unknown probe 7"))
        @get number(; n::Int) = h.p(n)
        @get boom() = error("not for the caller")
        "Simulate"
        @get bare() = (wait(gates["bare"]); throw(CallerFault(400, "the regimen does not parse"; param=:regimen)))
        "Simulate"
        @get bare_fault() = (wait(gates["bare_fault"]); error("not for the caller"))
        @include child = BareChild()
    end
    @htmx struct FullRefusalApp
        @get full_refused() = throw(CallerFault(404, "unknown probe 7"))
        "Simulate"
        @get full() = (wait(gates["full"]); throw(CallerFault(400, "the regimen does not parse"; param=:regimen)))
    end
    @htmx struct BadRefusalSettingApp
        __show_refusal_details__ = "no"
    end
    _clear_operation_polls!()
    route!(BareRefusalApp()); route!(FullRefusalApp())
    body(r) = String(HTMXObjects._message_body_bytes(r))
    hx(target) = dispatch(:GET, target; headers=["HX-Request" => "true"])
    uid_of(r) = HTTP.header(r, "X-HTMXO-Error-Id", "")
    function polled(route)
        started = hx("/$route")
        @test contains(body(started), "hx-trigger=\"every ")
        url = replace(only(match(r"hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\"", body(started)).captures), "&amp;" => "&")
        notify(gates[route])
        for _ in 1:400
            answer = hx(url)
            contains(body(answer), "hx-trigger=\"every ") || return answer
            sleep(0.025)
        end
        error("$route did not finish")
    end

    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        logged(r) = !isempty(uid_of(r)) && isfile(joinpath(dir, uid_of(r) * ".log"))
        try
            # The title and what to change. The id stays in the log and a header.
            refused = hx("/refused")
            @test contains(body(refused), "<header>Not Found</header><p>unknown probe 7</p></article>")
            @test !contains(body(refused), "Error ID") && logged(refused)
            # A value the page cannot read, and an `@include`d struct's refusal.
            unread = hx("/number?n=x")
            @test !contains(body(unread), "Error ID") && contains(body(unread), "aria-invalid") && logged(unread)
            child = hx("/child/child_refused")
            @test contains(body(child), "write it as 100% q 24 x 14") && !contains(body(child), "Error ID")
            @test contains(body(child), "data-htmxo-param=\"regimen\"")
            # A slow one leaves out its progress too, and still ends the polling.
            bare = polled("bare")
            @test bare.status == 286 && logged(bare)
            @test contains(body(bare), "the regimen does not parse")
            @test !contains(body(bare), "Error ID") && !contains(body(bare), "treebar-frozen")
            @test contains(body(bare), "class=\"treebar-terminal\"")
            # A server fault keeps its id and its progress.
            fault = hx("/boom")
            @test contains(body(fault), "Error ID: <code>$(uid_of(fault))</code>")
            slow_fault = polled("bare_fault")
            @test contains(body(slow_fault), "Error ID: <code>$(uid_of(slow_fault))</code>")
            @test contains(body(slow_fault), "treebar-frozen")
            # Without the setting a refusal shows both, as before.
            shown = hx("/full_refused")
            @test contains(body(shown), "Error ID: <code>$(uid_of(shown))</code>")
            full = polled("full")
            @test contains(body(full), "Error ID: <code>$(uid_of(full))</code>") && contains(body(full), "treebar-frozen")
            # Only what the reader can correct: not a result the server dropped.
            hides(err) = HTMXObjects._hides_refusal_details(BareRefusalApp(), err)
            @test hides(CallerFault(400, "x")) && !hides(ErrorException("x"))
            # refused: a setting that is not a Bool.
            @test_throws "__show_refusal_details__ must be true or false, got \"no\"" HTMXObjects._hides_refusal_details(BadRefusalSettingApp(), CallerFault(400, "x"))
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
end
