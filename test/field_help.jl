using TestItemRunner


@testmodule FieldHelpFixtures begin
    using HTMXObjects, HTTP, Sockets
    using HTMXObjects.DynamicObjects: option_domain
    export HelpPage, GlossedPage, SharedHelpOnlyPage, RacingHelpPage, schedule_of, sidebar_of,
           tab_of, attrs_of, browser_outcome, warm_page

    function schedule_of(regimen)
        m = match(r"^(\d+)% q (\d+) x (\d+)$", strip(regimen))
        m === nothing && throw(CallerFault(400,
            "the regimen $(repr(regimen)) does not parse: write it as 100% q 24 x 14"; param=:regimen))
        (percent=parse(Int, m[1]), every=parse(Int, m[2]), doses=parse(Int, m[3]))
    end

    @htmx struct HelpPage
        """
        Regimen

        Doses as `percent% q hours x count`:
        `100% q 24 x 14` is 14 doses, one every 24 h.
        """
        @param regimen::String = "100% q 24 x 14"
        "Dose (mg)"
        @param dose_mg::Float64 = 60.0
        @help(dose_mg) = let s = schedule_of(regimen)
            "$(s.doses) doses of $(dose_mg * s.percent / 100) mg every $(s.every) h"
        end
        "Days"
        @param days::Int = 7
        "Seed"
        @param seed::Int = 1
        @help(seed) = nothing
        plan = schedule_of(regimen)
        "Time course"
        @get timecourse() = h.p("timecourse:", plan.doses, ":", dose_mg, ":", seed; class="result")
        "Summary"
        @get summary() = h.p("summary:", plan.doses, ":", days, ":", seed; class="result")
        @get index() = semantic_app(__self__; presentation=:tabs, title="Simulator",
            select=entry -> entry.name !== :index)
    end

    # Every input is shared by both views, so each is a control of the
    # sidebar's context group (web-sim's `dose_mg`, snag
    # `a-control-whose-a759bf49`): the dose's help text alone reads the
    # regimen, while the regimen sets the options of `shown`.
    @htmx struct SharedHelpOnlyPage
        "Regimen"
        @param regimen::String = "100% q 24 x 14"
        "Dose (mg)"
        @param dose_mg::Float64 = 60.0
        @help(dose_mg) = let s = schedule_of(regimen)
            "$(s.doses) doses of $(dose_mg * s.percent / 100) mg every $(s.every) h"
        end
        plan = schedule_of(regimen)
        "Doses shown"
        @param shown::Int = 1
        @options(shown) = option_domain([i => string(i) for i in 1:plan.doses])
        @help(shown) = "of $(plan.doses)"
        "Time course"
        @get timecourse() = h.p("timecourse:", plan.doses, ":", dose_mg, ":", shown; class="result")
        "Summary"
        @get summary() = h.p("summary:", plan.doses, ":", dose_mg, ":", shown; class="result")
        @get index() = semantic_app(__self__; presentation=:tabs, title="Simulator",
            select=entry -> entry.name !== :index)
    end

    # `c`'s options read `a`, slowly for "slow", and its help text reads `b`.
    @htmx struct RacingHelpPage
        "A"
        @param a::String = "x"
        "B"
        @param b::Int = 1
        choices_for(k::String) = (k == "slow" && sleep(1.5); ["p" => "P", "q" => "Q"])
        "C"
        @param c::String = "p"
        @options(c) = option_domain(choices_for(a))
        @help(c) = "b is $b"
        "One"
        @get one() = h.p("one:", a, ":", b, ":", c; class="result")
        "Two"
        @get two() = h.p("two:", a, ":", b, ":", c; class="result")
        @get index() = semantic_app(__self__; presentation=:tabs, title="Racing",
            select=entry -> entry.name !== :index)
    end

    # The same inputs under a root with a glossary whose term the fault's
    # message uses (snag `on-web-sim-s-gen-fa2a5324`: web-sim's "regimen").
    const DOSING = Glossary([GlossaryTerm("regimen",
        "The dosing schedule: 100% q 24 x 14 is the dose once a day for 14 days.";
        forms=["Regimen", "regimens"])])

    @htmx struct GlossedPage
        __glossary__ = DOSING
        """
        Regimen

        Doses as `percent% q hours x count`.
        """
        @param regimen::String = "100% q 24 x 14"
        plan = schedule_of(regimen)
        "Course"
        @get course() = h.p("course:", plan.doses; class="result")
        "Totals"
        @get totals() = h.p("totals:", plan.doses; class="result")
        @get index() = semantic_app(__self__; presentation=:tabs, title="Simulator",
            select=entry -> entry.name !== :index)
    end

    # The app page at "/" with `driver` appended, served with the vendored htmx
    # to headless Chrome; the page's requests go to the routes registered last.
    # What the driver reported to `/complete`, or `nothing` if it never did
    # within `timeout` seconds.
    function browser_outcome(driver; timeout=60)
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        receipt = Channel{String}(1)
        assets = Dict("/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String))
        page = repr("text/html", htmx(Raw(String(dispatch(:GET, "/"; headers=["HX-Request" => "true"]).body)), driver;
            assets="/test-assets", sse_version=nothing, ws_version=nothing, preload_version=nothing, pico_version=nothing,
            feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], page)
            haskey(assets, path) &&
                return HTTP.Response(200, ["Content-Type" => "application/javascript"], assets[path])
            path == "/favicon.ico" && return HTTP.Response(204)
            if path == "/complete"
                isready(receipt) || put!(receipt, String(req.target))
                return HTTP.Response(204)
            end
            dispatch(req.method, req.target; headers=collect(req.headers),
                     body=HTMXObjects._request_body_bytes(req))
        end
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    timedwait(() -> isready(receipt) || process_exited(process), timeout; pollint=0.05)
                    isready(receipt) ? Dict(HTTP.URIs.queryparams(HTTP.URI(take!(receipt)))) : nothing
                finally
                    process_exited(process) || kill(process)
                end
            end
        finally
            close(server)
        end
    end

    # Ask, in process, for what the page at "/" asks for after an edit (its
    # results and its controls' and help texts' refreshes, with the inputs
    # `query`), so a slow host compiles those routes before a browser's clock
    # starts.
    function warm_page(query)
        hx = ["HX-Request" => "true"]
        html = String(dispatch(:GET, "/"; headers=hx).body)
        for m in eachmatch(r"hx-get=\"([^\"]*__htmxo_form=1[^\"]*)\"", html)
            dispatch(:GET, replace(m.captures[1], "&amp;" => "&") * "&" * query; headers=hx)
        end
        for m in eachmatch(r"data-htmxo-follow=\"([^\"?]+)\"", html)
            dispatch(:GET, m.captures[1] * "?" * query; headers=hx)
        end
        nothing
    end

    sidebar_of(html) = match(r"<form id=\"htmxo-semantic-context-[^\"]*\" class=\"htmxo-semantic-context htmxo-semantic-sidebar\".*?</form>"s, html).match
    tab_of(html, name) = match(Regex("<div class=\"htmxo-semantic-tab\" data-operation=\"$(name)\".*?(?=<div id=\"[^\"]*-tabs-tab-|\$)", "s"), html).match
    function attrs_of(html, pattern)
        m = match(pattern, html)
        m === nothing && return nothing
        Dict(a.captures[1] => replace(a.captures[2], "&amp;" => "&", "&quot;" => "\"")
             for a in eachmatch(r" ([\w-]+)=\"([^\"]*)\"", m.match))
    end
end

@testitem "a @param's help text is drawn under its control" setup=[FieldHelpFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects

    route!(HelpPage(); operation_policy=:blocking)
    page(url="/") = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    html = page()
    sidebar = sidebar_of(html)
    # A docstring's first paragraph is the label, the rest its help text (one
    # line; a span between backticks is code), which the field names.
    m = match(r"<label>Regimen<textarea name=\"regimen\"[^>]* aria-describedby=\"(htmxo-help-\d+)\">[^<]*</textarea><small id=\"(htmxo-help-\d+)\" class=\"htmxo-help\">(.*?)</small></label>"s, sidebar)
    @test m !== nothing
    @test m.captures[1] == m.captures[2]
    @test m.captures[3] == "Doses as <code>percent% q hours x count</code>: <code>100% q 24 x 14</code> is 14 doses, one every 24 h."
    # `@help` computes its text for the request, from any input.
    help(s, name) = something(match(Regex("name=\"$(name)\"[^>]*><small id=\"htmxo-help-\\d+\" class=\"htmxo-help\">(.*?)</small>", "s"), s),
                              (; captures=[nothing])).captures[1]
    @test help(tab_of(html, "timecourse"), "dose_mg") == "14 doses of 60.0 mg every 24 h"
    @test help(tab_of(page("/?regimen=50%25%20q%2012%20x%203&dose_mg=40"), "timecourse"), "dose_mg") ==
          "3 doses of 20.0 mg every 12 h"
    # It is drawn again when what it reads changes: its control refreshes with
    # the regimen (in the sidebar) and with its own value.
    region = attrs_of(tab_of(html, "timecourse"), r"<div class=\"htmxo-semantic-controls\"[^>]*>")
    @test region["data-htmxo-depends"] == "regimen"
    refreshed = String(dispatch(:GET, region["hx-get"] * "&regimen=100%25%20q%208%20x%2021&dose_mg=10";
        headers=["HX-Request" => "true"]).body)
    @test help(refreshed, "dose_mg") == "21 doses of 10.0 mg every 8 h"
    # Where the text cannot be computed because an input is at fault, the
    # control has no help text; the faulty input's field says why.
    @test help(tab_of(page("/?regimen=nope"), "timecourse"), "dose_mg") === nothing
    # A `@help` that gives `nothing`, and a one-paragraph docstring: no help text.
    @test !contains(sidebar, "name=\"seed\"") || help(sidebar, "seed") === nothing
    @test contains(tab_of(html, "summary"), "<label>Days<input name=\"days\" type=\"number\" value=\"7\"></label>")
    # semantic_control receives it.
    HTMXObjects.semantic_control(::HelpPage, ::Val{:regimen}, c) =
        h.label(c.label, h.input(; name="regimen", value=c.value), h.p(c.help; class="own-help"))
    try
        @test contains(page(), "<p class=\"own-help\">Doses as `percent% q hours x count`")
    finally
        Base.delete_method(which(HTMXObjects.semantic_control, (HelpPage, Val{:regimen}, Any)))
    end
end

@testitem "@help is refused for an input the struct does not declare, and twice for one" tags=[:unit, :semantic] begin
    using HTMXObjects

    @test_throws "`@help(nope)` names no `@param` of this struct" @eval @htmx struct BadHelp
        @param n::Int = 1
        @help(nope) = "x"
        @get f() = h.p(n)
    end
    @test_throws "a `@param` has two `@help` declarations: n" @eval @htmx struct TwiceHelp
        @param n::Int = 1
        @help(n) = "x"
        @help(n) = "y"
        @get f() = h.p(n)
    end
end

@testitem "a caller fault that names its input says so to the page" setup=[FieldHelpFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    import HTMXObjects: _clear_operation_polls!

    @test CallerFault(400, "x").param === nothing
    @test CallerFault(400, "x"; param="regimen").param === :regimen
    @test_throws "CallerFault param must name an input" CallerFault(400, "x"; param=1)

    _clear_operation_polls!()
    route!(HelpPage(); operation_policy=:blocking)
    hx(url) = dispatch(:GET, url; headers=["HX-Request" => "true"])
    body(r) = String(HTMXObjects._message_body_bytes(r))
    # An htmx answer names the input in a header and on its article.
    bad = hx("/timecourse?regimen=nope")
    @test bad.status == 200
    @test HTTP.header(bad, "X-HTMXO-Error-Param") == "regimen"
    @test contains(body(bad), "<article aria-invalid=\"true\" data-htmxo-param=\"regimen\"><header>Bad Request</header><p>the regimen &quot;nope&quot; does not parse")
    # A submitted value its type refuses names its parameter too.
    typed = hx("/summary?days=soon")
    @test HTTP.header(typed, "X-HTMXO-Error-Param") == "days"
    # A fault about no input, and a good answer, name none.
    @test !HTTP.hasheader(hx("/timecourse"), "X-HTMXO-Error-Param")
    # The Markdown answer is unchanged: the 400 and its message.
    plain = dispatch(:GET, "/timecourse?regimen=nope"; headers=["Accept" => "text/markdown"])
    @test plain.status == 400
    @test contains(body(plain), "the regimen \"nope\" does not parse")
    @test !HTTP.hasheader(plain, "X-HTMXO-Error-Param")

    # A polled operation's failing answer names it as well.
    gate = Base.Event()
    @htmx struct PolledParamApp
        "Slow"
        @get slow(; n::Int=1) = (wait(gate); throw(CallerFault(422, "n is refused"; param=:n)))
    end
    route!(PolledParamApp())
    started = hx("/slow?n=2")
    url = replace(only(match(r"hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\"", body(started)).captures), "&amp;" => "&")
    notify(gate)
    failed = final_answer((target, headers) -> hx(target), url; wall_seconds=30, pause=0.025).response
    @test HTTP.header(failed, "X-HTMXO-Error-Param") == "n"
    @test contains(body(failed), "data-htmxo-param=\"n\"")
end

@testitem "editing a shared input refreshes its own help in place" setup=[RecordsFixtures, ControlFocusFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects

        @htmx struct SharedHelpPage
            @param amount::Int = 1
            @help(amount) = "Amount `$amount`"
            @param fit::Int = 60
            @param dose::Int = fit
            @resets(dose) = fit
            @param count::Int = 14
            @param scenarios::Records = Records(:count; check=:schedule)
            schedule = count
            total = sum(s.count for s in scenarios)
            @help(dose) = "$total doses of $dose mg"
            @get course() = h.p("course:", amount, ":", dose, ":", total; class="result")
            @get summary() = h.p(amount, dose, total)
            @get index() = semantic_app(__self__; presentation=:tabs, active=:course,
                select=e -> e.name !== :index)
        end
        route!(SharedHelpPage(); operation_policy=:blocking)
        outcome = browser_outcome(FOCUS_PRELUDE * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          const help = el => document.getElementById(el.getAttribute('aria-describedby'));
          const edit = (el, value) => { el.value = value; changed(el); };
          const settled = value => until(() => result('course:') === 'course:' + value, value);
          try {
            await settled('1:60:14');
            const amount = field('amount'), dose = field('dose');
            const a = help(amount), d = help(dose);
            amount.focus();
            edit(amount, 2);
            await settled('2:60:14');
            out.self = a.querySelector('code').textContent;
            out.focus = document.activeElement === amount && amount === field('amount') && help(amount) === a;
            for (const value of [65, 70]) {
              edit(dose, value);
              await settled('2:' + value + ':14');
              out[value] = d.textContent;
            }
            edit(dose, 71);
            edit(dose, 76);
            await settled('2:76:14');
            out.latest = d.textContent;
            out.kept = dose === field('dose') && help(dose) === d && document.activeElement === amount;
            edit(field('scenarios.1.count'), 7);
            await settled('2:76:7');
            // Only the dose's help text reads the cards: it is drawn again
            // alone, and the result does not wait for it.
            await until(() => help(field('dose')).textContent === '7 doses of 76 mg', 'records help');
            out.records = help(field('dose')).textContent;
            out.recordsKept = String(field('dose') === dose && help(dose) === d);
            edit(field('fit'), 50);
            await settled('2:50:7');
            out.reset = field('dose').value + '/' + help(field('dose')).textContent;
          } catch (e) { out.error = String(e); }
          report(out);
        });
        """)
        @test outcome == Dict("self"=>"2", "focus"=>"true", "65"=>"14 doses of 65 mg",
            "70"=>"14 doses of 70 mg", "latest"=>"14 doses of 76 mg", "kept"=>"true",
            "records"=>"7 doses of 76 mg", "recordsKept"=>"true", "reset"=>"50/7 doses of 50 mg")
    end
end

@testitem "the semantic follow script declares each of its helpers once" tags=[:unit, :semantic] begin
    using HTMXObjects

    # A second controlsNamed silently replaced the lookup used by markField.
    # Check the outer helpers of the first closure even without Chrome.
    follow = first(split(HTMXObjects._runtime_text(:semantic_follow), "\n})();"; limit=2))
    helpers = [m[1] for m in eachmatch(r"^  function ([\w$]+)\("m, follow)]
    @test "markField" in helpers
    @test allunique(helpers)
end

@testitem "a page shows a fault at its input's field and keeps the result it shows in a browser" setup=[FieldHelpFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects

        route!(HelpPage(); operation_policy=:blocking)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) { if (Date.now() > end) throw new Error('timeout: ' + label); await sleep(25); }
          }
          const result = () => document.querySelector('[data-htmxo-follow="/timecourse"]');
          const regimen = () => document.querySelector('[name="regimen"]');
          const error = () => document.querySelector('.htmxo-field-error');
          function set(value) {
            regimen().value = value;
            regimen().dispatchEvent(new Event('change', {bubbles: true}));
          }
          const out = {};
          try {
            await until(() => result().textContent.includes('timecourse:14'), 'first result');
            const shown = result().textContent;
            // A regimen that does not parse: the field says so, the result stays, faded.
            set('nope');
            await until(() => error(), 'field error');
            out.field = regimen().getAttribute('aria-invalid') === 'true' &&
              regimen().getAttribute('data-htmxo-invalid') === 'regimen' &&
              error().textContent.includes('does not parse') &&
              regimen().getAttribute('aria-describedby').split(' ').includes(error().id) &&
              regimen().nextElementSibling === error();
            out.kept = result().textContent === shown && result().hasAttribute('data-htmxo-stale') &&
              getComputedStyle(result()).opacity < 1;
            // The page address keeps what the reader typed.
            out.address = new URLSearchParams(location.search).get('regimen') === 'nope';
            // A good regimen clears both and shows its result.
            set('100% q 12 x 3');
            await until(() => result().textContent.includes('timecourse:3'), 'corrected result');
            await sleep(50);
            out.cleared = !error() && !regimen().hasAttribute('aria-invalid') &&
              !regimen().hasAttribute('data-htmxo-invalid') &&
              !result().hasAttribute('data-htmxo-stale') &&
              !(regimen().getAttribute('aria-describedby') || '').includes('field-error');
            // The help text is still there.
            out.help = !!document.querySelector('label small.htmxo-help');
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(Object.entries(out).map(([k, v]) => [k, String(v)])));
        });
        """))
        outcome = browser_outcome(driver)
        @test outcome !== nothing
        outcome = something(outcome, Dict{String,String}())
        @test !haskey(outcome, "error") || outcome["error"] == ""
        for key in ("field", "kept", "address", "cleared", "help")
            @test get(outcome, key, "missing") == "true"
        end
    end
end

@testitem "an input set back to the value of the result a fault kept clears the fault, asking nothing, in a browser" setup=[FieldHelpFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects

        # Snag `fault-message-st-3662cf85`: a fault kept the result drawn with
        # the earlier values, so setting them back matched that result's key,
        # no request went out, and the message and the fade stayed for good.
        # A `Bool` has only two values, so this is how a switch's fault ends.
        @htmx struct RevertFaultPage
            "Keep"
            @param keep::Bool = true
            "Boxed"
            @param boxed::Bool = false
            @control(boxed) = :checkbox
            "Note"
            @param note::String = "n"
            checked = begin
                keep || throw(CallerFault(400, "Keep it"; param=:keep))
                boxed && throw(CallerFault(400, "No frame here"; param=:boxed))
                note == "bad" && throw(CallerFault(400, "Not that note"; param=:note))
                string(keep, ":", boxed, ":", note)
            end
            @get trend() = h.p("trend:", checked; class="result")
            @get table() = h.p("table:", checked)
            @get index() = semantic_app(__self__; presentation=:tabs, active=:trend,
                select=e -> e.name !== :index)
        end
        route!(RevertFaultPage(); operation_policy=:blocking)
        warm_page("keep=false")
        warm_page("note=bad")
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) { if (Date.now() > end) throw new Error('timeout: ' + label); await sleep(25); }
          }
          const region = () => document.querySelector('[data-htmxo-follow="/trend"]');
          const control = name => document.querySelector('input[name="' + name + '"]:not([type="hidden"])');
          const note = () => document.querySelector('.htmxo-field-error');
          let asked = 0;
          document.addEventListener('htmx:beforeRequest', e => {
            if (((e.detail.requestConfig || {}).path || '').startsWith('/trend')) asked++;
          });
          // The message, the field's marks and the result's fade.
          function marks(name) {
            const c = control(name);
            return [!!note(), c.getAttribute('aria-invalid') || '-', c.getAttribute('data-htmxo-invalid') || '-',
              (c.getAttribute('aria-describedby') || '').includes('field-error'),
              region().hasAttribute('data-htmxo-stale')].join(',');
          }
          function set(name, value) {
            const c = control(name);
            if (c.type === 'checkbox') c.click();
            else { c.value = value; c.dispatchEvent(new Event('change', {bubbles: true})); }
          }
          const out = {};
          try {
            await until(() => document.querySelector('.result'), 'first result');
            const shown = region().textContent;
            for (const [name, bad, good] of [['keep'], ['boxed'], ['note', 'bad', 'n']]) {
              set(name, bad);
              await until(() => note() && region().hasAttribute('data-htmxo-stale'), name + ' fault');
              const marked = marks(name), before = asked;
              set(name, good);
              await until(() => !note() && !region().hasAttribute('data-htmxo-stale'), name + ' cleared');
              await sleep(300);
              out[name] = marked + ' ' + marks(name) + ' asked=' + (asked - before) +
                ' kept=' + (region().textContent === shown);
            }
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(Object.entries(out).map(([k, v]) => [k, String(v)])));
        });
        """))
        outcome = something(browser_outcome(driver), Dict{String,String}())
        @test outcome == Dict(
            "keep" => "true,true,keep,true,true false,-,-,false,false asked=0 kept=true",
            "boxed" => "true,true,boxed,true,true false,-,-,false,false asked=0 kept=true",
            "note" => "true,true,note,true,true false,-,-,false,false asked=0 kept=true")
    end
end

@testitem "a fault's message under a glossary links its terms" setup=[FieldHelpFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    import HTMXObjects: _clear_operation_polls!

    _clear_operation_polls!()
    route!(GlossedPage())
    answer = dispatch(:GET, "/course?regimen=nope"; headers=["HX-Request" => "true"])
    text = String(HTMXObjects._message_body_bytes(answer))
    # The paragraph the page copies under the field: the term is a link that
    # names its definition, which sits beside it in a box the page hides.
    @test HTTP.header(answer, "X-HTMXO-Error-Param") == "regimen"
    m = match(r"<article aria-invalid=\"true\" data-htmxo-param=\"regimen\"><header>Bad Request</header><p>the <span class=\"htmxo-term\"><a href=\"#term-regimen\" aria-describedby=\"([^\"]+)\">regimen</a><span class=\"htmxo-term-def\"><span id=\"([^\"]+)\" role=\"tooltip\">The dosing schedule: [^<]*</span>", text)
    @test m !== nothing
    @test m !== nothing && m.captures[1] == m.captures[2]
    @test contains(text, "</span></span> &quot;nope&quot; does not parse: write it as 100% q 24 x 14</p>")
end

@testitem "a fault's message under its field reads as a sentence, its terms linked, in a browser" setup=[FieldHelpFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        import HTMXObjects: _clear_operation_polls!

        _clear_operation_polls!()
        route!(GlossedPage())
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) { if (Date.now() > end) throw new Error('timeout: ' + label); await sleep(25); }
          }
          const region = name => document.querySelector('[data-htmxo-follow="/' + name + '"]');
          const regimen = () => document.querySelector('[name="regimen"]');
          const note = () => document.querySelector('.htmxo-field-error');
          const shown = el => getComputedStyle(el).display !== 'none';
          const unique = () => {
            const ids = Array.from(document.querySelectorAll('[id]'), el => el.id);
            return new Set(ids).size === ids.length;
          };
          // A term's link in `within`, the definition it names, and that definition's box.
          function term(within) {
            const a = within.querySelector('.htmxo-term > a');
            const tip = a && document.getElementById(a.getAttribute('aria-describedby'));
            return {a, tip, box: tip && tip.closest('.htmxo-term-def')};
          }
          function set(value) {
            regimen().value = value;
            regimen().dispatchEvent(new Event('change', {bubbles: true}));
          }
          const out = {};
          try {
            await until(() => region('course').textContent.includes('course:14'), 'first result');
            set('nope');
            await until(() => note(), 'field error');
            const t = term(note());
            // The message reads as the sentence; its term is a link whose
            // definition, in the note itself, stays hidden.
            out.sentence = note().innerText.trim() ===
              'the regimen "nope" does not parse: write it as 100% q 24 x 14';
            out.linked = !!t.a && t.a.textContent === 'regimen' && t.a.getAttribute('href') === '#term-regimen' &&
              !!t.tip && note().contains(t.tip) && t.tip.textContent.startsWith('The dosing schedule');
            out.hidden = !!t.box && !shown(t.box);
            // Focus opens the definition, in the page's text colour, not the fault's.
            t.a.focus();
            await until(() => shown(t.box), 'definition opens');
            out.opens = getComputedStyle(t.box).color !== getComputedStyle(note()).color;
            t.a.blur();
            await until(() => !shown(t.box), 'definition closes');
            // A region with nothing to keep shows the fault's article too: each
            // copy's link names its own definition, and no id is repeated.
            document.querySelector('[role="tab"][data-tab-name="totals"]').click();
            await until(() => region('totals').querySelector('article[data-htmxo-param]'), 'article in totals');
            await until(() => note(), 'field error again');
            const article = region('totals').querySelector('article[data-htmxo-param]');
            const inArticle = term(article), inNote = term(note());
            out.both = !!inArticle.tip && article.contains(inArticle.tip) &&
              !!inNote.tip && note().contains(inNote.tip) && unique();
            // A good regimen clears the note and shows its result.
            set('100% q 12 x 3');
            await until(() => region('totals').textContent.includes('totals:3'), 'corrected result');
            await sleep(50);
            out.cleared = !note() && !(regimen().getAttribute('aria-describedby') || '').includes('field-error') && unique();
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(Object.entries(out).map(([k, v]) => [k, String(v)])));
        });
        """))
        outcome = browser_outcome(driver)
        @test outcome !== nothing
        outcome = something(outcome, Dict{String,String}())
        @test !haskey(outcome, "error") || outcome["error"] == ""
        for key in ("sentence", "linked", "hidden", "opens", "both", "cleared")
            @test get(outcome, key, "missing") == "true"
        end
    end
end

@testitem "a page opened with an input at fault shows the fault in its result and at its field in a browser" setup=[FieldHelpFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        route!(HelpPage(); operation_policy=:blocking)
        receipt = Channel{String}(1)
        # The page's first answer for the open tab is a fault about the regimen:
        # its load placeholder is no result to keep, so the article replaces it.
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) { if (Date.now() > end) throw new Error('timeout: ' + label); await sleep(25); }
          }
          const region = () => document.querySelector('[data-htmxo-follow="/timecourse"]');
          const out = {};
          try {
            await until(() => region().querySelector('article[aria-invalid]'), 'the fault in the result');
            out.article = region().textContent.includes('does not parse') &&
              !region().querySelector('progress, [hx-trigger="load"]') &&
              !region().hasAttribute('data-htmxo-stale');
            const note = document.querySelector('.htmxo-field-error');
            out.field = !!note && note.textContent.includes('does not parse') &&
              document.querySelector('[name="regimen"]').getAttribute('aria-invalid') === 'true';
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(Object.entries(out).map(([k, v]) => [k, String(v)])));
        });
        """))
        assets = Dict("/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String))
        page = repr("text/html", htmx(Raw(String(dispatch(:GET, "/?regimen=nope"; headers=["HX-Request" => "true"]).body)), driver;
            assets="/test-assets", sse_version=nothing, ws_version=nothing, preload_version=nothing,
            pico_version=nothing, feedback=false, compose=false, overlay=false))
        @test contains(page, r"<div hx-get=\"/timecourse\?[^\"]*regimen=nope[^\"]*\" hx-trigger=\"load\"")
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], page)
            haskey(assets, path) &&
                return HTTP.Response(200, ["Content-Type" => "application/javascript"], assets[path])
            path == "/favicon.ico" && return HTTP.Response(204)
            if path == "/complete"
                isready(receipt) || put!(receipt, String(req.target))
                return HTTP.Response(204)
            end
            dispatch(req.method, req.target; headers=collect(req.headers),
                     body=HTMXObjects._request_body_bytes(req))
        end
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    @test timedwait(() -> isready(receipt) || process_exited(process), 60; pollint=0.05) === :ok
                    outcome = isready(receipt) ? Dict(HTTP.URIs.queryparams(HTTP.URI(take!(receipt)))) : Dict{String,String}()
                    @test get(outcome, "error", "") == ""
                    for key in ("article", "field")
                        @test (key => get(outcome, key, "missing")) == (key => "true")
                    end
                finally
                    process_exited(process) || kill(process)
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "a shared control whose help text alone reads another input asks for that text alone" setup=[FieldHelpFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects

    route!(SharedHelpOnlyPage(); operation_policy=:blocking)
    page(url="/") = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    region_of(html, name) = match(Regex("<div class=\"htmxo-semantic-context-control\"[^>]*" *
        "__htmxo_context_control=$(name)[^>]*>.*?</small>", "s"), html).match
    sidebar = sidebar_of(page())
    dose = region_of(sidebar, "dose_mg")
    # The region holding the field no longer redraws on a regimen change (it
    # read the regimen only through the help text)...
    region = attrs_of(dose, r"<div class=\"htmxo-semantic-context-control\"[^>]*>")
    @test region["data-htmxo-depends"] == ""
    # ...its help text does, alone, as it already did on the dose's own change.
    note = attrs_of(dose, r"<small[^>]*class=\"htmxo-help\"[^>]*>")
    @test note["data-htmxo-help-depends"] == "regimen"
    @test note["hx-trigger"] ==
        "change from:closest .htmxo-semantic-context-control target::valid, htmxo-refresh-help"
    @test contains(note["hx-get"], "__htmxo_help=1")
    @test contains(note["hx-get"], "__htmxo_context_control=dose_mg")
    @test (note["hx-target"], note["hx-swap"], note["hx-sync"]) == ("this", "innerHTML", "this:replace")
    # The field names the note, and the answer is that note's new text.
    @test contains(dose, "aria-describedby=\"$(note["id"])\"")
    answer = page(note["hx-get"] * "&regimen=50%25%20q%2012%20x%203&dose_mg=40")
    @test answer == "<span>3 doses of 20.0 mg every 12 h</span>"

    # A control whose options read the regimen is drawn again whole, its help
    # text with it: the note asks for nothing itself.
    shown = region_of(sidebar, "shown")
    @test attrs_of(shown, r"<div class=\"htmxo-semantic-context-control\"[^>]*>")["data-htmxo-depends"] == "regimen"
    shown_note = attrs_of(shown, r"<small[^>]*class=\"htmxo-help\"[^>]*>")
    @test !haskey(shown_note, "hx-get") && !haskey(shown_note, "data-htmxo-help-depends")

    # A `semantic_control` that draws the help text itself, without the note,
    # is drawn again whole as before.
    HTMXObjects.semantic_control(::SharedHelpOnlyPage, ::Val{:dose_mg}, c) =
        h.label(c.label, h.input(; name="dose_mg", value=c.value), h.p(c.help; class="own-help"))
    try
        own = match(Regex("<div class=\"htmxo-semantic-context-control\"[^>]*" *
            "__htmxo_context_control=dose_mg[^>]*>"), sidebar_of(page())).match
        @test attrs_of(own, r"<div[^>]*>")["data-htmxo-depends"] == "regimen"
    finally
        Base.delete_method(which(HTMXObjects.semantic_control, (SharedHelpOnlyPage, Val{:dose_mg}, Any)))
    end
end

@testitem "changing an input a shared control's help text alone reads keeps that control's field, in a browser" setup=[FieldHelpFixtures, ControlFocusFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects

        route!(SharedHelpOnlyPage(); operation_policy=:blocking)
        warm_page("regimen=50%25%20q%2012%20x%203&dose_mg=60&shown=1")
        outcome = browser_outcome(h.script(Raw(FOCUS_PRELUDE * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          const help = el => document.getElementById(el.getAttribute('aria-describedby'));
          // The help text under a choice, whose fieldset names it, in its region.
          const noteOf = name => field(name).closest('.htmxo-semantic-context-control')
            .querySelector('.htmxo-help');
          try {
            await until(() => result('timecourse:').startsWith('timecourse:14:'), 'first result');
            const dose = field('dose_mg'), note = help(dose), shown = field('shown');
            // The reader changes the regimen, then types in the dose field
            // before the answers arrive.
            const regimen = field('regimen');
            regimen.value = '50% q 12 x 3'; changed(regimen);
            dose.focus(); dose.value = '75';
            // Read the field on the page now, so a redrawn one reports itself.
            await until(() => help(field('dose_mg')).textContent === '3 doses of 30.0 mg every 12 h', 'dose help');
            await until(() => !shown.isConnected, 'shown redrawn');
            await until(() => result('timecourse:').startsWith('timecourse:3:'), 'new result');
            out.help = help(field('dose_mg')).textContent;
            out.kept = String(field('dose_mg') === dose && help(dose) === note && note.isConnected);
            out.typed = field('dose_mg').value;
            out.focus = String(document.activeElement === field('dose_mg'));
            out.shown = noteOf('shown').textContent;
          } catch (e) { out.error = String(e); }
          report(out);
        });
        """)); timeout=120)
        @test outcome == Dict("help"=>"3 doses of 30.0 mg every 12 h", "kept"=>"true",
            "typed"=>"75", "focus"=>"true", "shown"=>"of 3")

        # A help text asked for while its control's own answer is still to
        # come is asked for again once that answer is in: the answer was
        # drawn from the inputs sent before the change.
        route!(RacingHelpPage(); operation_policy=:blocking)
        warm_page("a=x&b=2&c=p")
        raced = browser_outcome(h.script(Raw(FOCUS_PRELUDE * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          const noteOf = name => field(name).closest('.htmxo-semantic-context-control')
            .querySelector('.htmxo-help');
          try {
            await until(() => result('one:').startsWith('one:x:1:'), 'first result');
            const c = field('c');
            const a = field('a'); a.value = 'slow'; changed(a);
            await sleep(150);
            const b = field('b'); b.value = '2'; changed(b);
            await until(() => !c.isConnected, 'c redrawn');
            const end = Date.now() + 5000;
            while (noteOf('c').textContent !== 'b is 2' && Date.now() < end) await sleep(25);
            await sleep(500);
            out.help = noteOf('c').textContent;
          } catch (e) { out.error = String(e); }
          report(out);
        });
        """)); timeout=120)
        @test raced == Dict("help"=>"b is 2")
    end
end

@testitem "the help text of a checkbox or a switch covers none of its label in a browser" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        # A switch whose label wraps in the sidebar, a checkbox, a text field
        # to compare them with, and a checkbox in a record's card.
        @htmx struct BoxHelpPage
            """
            Apply a detection limit to every sample

            Values below it count as censored.
            """
            @param has_limit::Bool = true
            """
            Boxed

            Draws a frame.
            """
            @param boxed::Bool = false
            @control(boxed) = :checkbox
            """
            Note

            Shown under the figure.
            """
            @param note::String = "n"
            "Censored"
            @param censored::Bool = false
            @help(censored) = "Below the limit."
            "Samples"
            @param samples::Records = Records(:censored; label="Sample")
            @get trend() = h.p(has_limit, boxed, note, length(samples))
            @get table() = h.p(has_limit, boxed, note, length(samples))
        end

        # The room between the end of what a note follows (the last line of the
        # label's text, or the field) and the note, in px, by its field's name.
        driver = h.script(Raw(raw"""
            window.addEventListener('load', function() {
                const out = document.body.dataset;
                const bottom = label => {
                    const text = Array.from(label.childNodes).filter(n => n.nodeType === 3 && n.data.trim());
                    const range = document.createRange();
                    range.selectNodeContents(text[text.length - 1]);
                    return Math.max(...Array.from(range.getClientRects()).map(r => r.bottom));
                };
                const gap = (note, end) => Math.round((note.getBoundingClientRect().top - end) * 10) / 10;
                const all = {};
                document.querySelectorAll('label > .htmxo-help').forEach(note => {
                    const label = note.parentElement, field = label.querySelector('[name]');
                    all[field.name] = gap(note, field.type === 'checkbox' ? bottom(label) :
                        field.getBoundingClientRect().bottom);
                });
                const fault = document.querySelector('#fault .htmxo-field-error');
                all.fault = gap(fault, bottom(fault.parentElement));
                out.gaps = Object.keys(all).sort().map(k => k + '=' + all[k]).join(' ');
                out.done = '1';
            });
            """))
        content = h.main(; class="container")(
            semantic_app(BoxHelpPage(); presentation=:tabs, url_state=false, reset=false,
                select=entry -> entry.name in (:trend, :table)),
            # A fault's message as the page's script puts it at a box.
            h.label(h.input(; type="checkbox", name="faulty"), "Faulty",
                    h.small("must be off here"; class="htmxo-field-error"); id="fault"),
            driver)
        for pico in (HTMXObjects._PICO_VERSION, nothing)
            dom = mktempdir() do directory
                copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
                fixture = joinpath(directory, "page.html")
                write(fixture, repr("text/html", htmx(content; assets="vendor",
                    pico_version=pico, htmx_version=nothing,
                    hyperscript_version=nothing, preload_version=nothing)))
                profile = joinpath(directory, "profile")
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1400,1600 --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile file://$fixture`)
            end
            @test contains(dom, "data-done=\"1\"")
            gaps = Dict(String(k) => parse(Float64, v) for (k, v) in
                split.(split(match(r"data-gaps=\"([^\"]*)\"", dom).captures[1]), '='))
            @test issetequal(keys(gaps), ["has_limit", "boxed", "note", "samples.1.censored", "fault"])
            # Nothing is covered, and each note is as close as a text field's.
            for (name, gap) in gaps
                @test 0 <= gap <= 8
            end
        end
    end
end

@testitem "a fault about a Bool input shows its message under the box and its label in a browser" setup=[FieldHelpFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        using HTMXObjects.DynamicObjects: option_domain

        # A switch with help text, a checkbox in an input section, a checkbox
        # in a record's card, and a group of checkboxes to compare them with.
        @htmx struct BoolFaultPage
            """
            Apply a detection limit

            Values below it count as censored.
            """
            @param has_limit::Bool = true
            "Boxed"
            @param boxed::Bool = false
            @control(boxed) = :checkbox
            "Note"
            @param note::String = "n"
            "Groups"
            @param groups::Vector{String} = ["a"]
            @options(groups) = option_domain(["a" => "A", "b" => "B"])
            "Censored"
            @param censored::Bool = false
            "Samples"
            @param samples::Records = Records(:censored; label="Sample")
            checked = begin
                has_limit || throw(CallerFault(400, "Keep the limit"; param=:has_limit))
                boxed && throw(CallerFault(400, "No frame here"; param=:boxed))
                "b" in groups && throw(CallerFault(400, "No group B"; param=:groups))
                for (i, s) in enumerate(samples)
                    s.censored && throw(CallerFault(400, "Not censored"; param=Symbol("samples.", i, ".censored")))
                end
                string(note, length(samples))
            end
            @get trend() = h.p("trend:", checked; class="result")
            @get table() = h.p("table:", checked)
            @get index() = semantic_app(__self__; presentation=:tabs, active=:trend,
                sections=["Drawing" => [:boxed, :note]], select=e -> e.name !== :index)
        end
        route!(BoolFaultPage(); operation_policy=:blocking)
        warm_page("has_limit=false")
        # Each case opens the page afresh and sets one input (`probe`) at fault.
        driver = raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) { if (Date.now() > end) throw new Error('timeout: ' + label); await sleep(25); }
          }
          const note = () => document.querySelector('.htmxo-field-error');
          const box = (name, value) => document.querySelector('input[type="checkbox"][name="' + name + '"]' +
            (value ? '[value="' + value + '"]' : ''));
          // What a label or a group holds, in order.
          const parts = el => Array.from(el.childNodes).map(n => n.nodeType === 3 ? n.data.trim() :
            n.matches('.htmxo-field-error') ? '!' + n.textContent :
            n.matches('.htmxo-help') ? '?' : n.matches('input') ? (n.type === 'hidden' ? '' : '[]') :
            n.textContent.trim()).filter(Boolean).join('|');
          // The label's text stands beside its box, and the message below both.
          function beside(input) {
            const label = input.closest('label'), range = document.createRange();
            range.selectNodeContents(Array.from(label.childNodes).find(n => n.nodeType === 3 && n.data.trim()));
            const text = range.getBoundingClientRect(), b = input.getBoundingClientRect();
            return text.top < b.bottom && text.bottom > b.top && note().getBoundingClientRect().top >= b.bottom - 1;
          }
          const out = {};
          try {
            await until(() => document.querySelector('.result'), 'first result');
            if (probe === 'groups') {
              box('groups', 'b').click();
              await until(note, 'groups error');
              out.groups = parts(box('groups', 'b').closest('fieldset'));
            } else {
              box(probe).click();
              await until(note, probe + ' error');
              out[probe] = parts(box(probe).closest('label')) + ' ' + beside(box(probe)) + ' ' +
                box(probe).getAttribute('aria-describedby').split(' ').includes(note().id);
            }
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(Object.entries(out).map(([k, v]) => [k, String(v)])));
        });
        """
        outcome(name) = browser_outcome(h.script(Raw("const probe = \"" * name * "\";\n" * driver)))
        @test outcome("has_limit") == Dict("has_limit" => "[]|Apply a detection limit|!Keep the limit|? true true")
        @test outcome("boxed") == Dict("boxed" => "[]|Boxed|!No frame here true true")
        @test outcome("samples.1.censored") == Dict("samples.1.censored" => "[]|Censored|!Not censored true true")
        @test outcome("groups") == Dict("groups" => "Groups|A|B|!No group B")
    end
end
