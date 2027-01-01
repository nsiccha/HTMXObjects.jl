using TestItemRunner


@testmodule RecordsFixtures begin
    using HTMXObjects, HTTP, Sockets
    using HTMXObjects.DynamicObjects: option_domain
    export ScenarioApp, PresetApp, CheckedApp, LimitApp, CatalogApp, ResetCardsApp, CheckedResetCardsApp,
           FitPresetsApp, CheckedFitPresetsApp, SiblingDefaultApp,
           sidebar_of, attrs_of, body_of, browser_outcome

    # Card fields that `@resets` on a shared input (`fit`, whose options the
    # indication's domain follows) and on another field of the record
    # (`regimen`); `weight` keeps its edits.
    @htmx struct ResetCardsApp
        "Fit"
        @param fit::String = "new"
        @options(fit) = option_domain(["new" => "New fit", "old" => "Old fit"])
        indications = fit == "new" ? ["Other", "AITL"] : ["AITL", "BLCL"]
        "Indication"
        @param indication::String = first(indications)
        @options(indication) = option_domain([i => i for i in indications])
        @resets(indication) = fit
        "Age (years)"
        @param age::Float64 = fit == "new" ? 50.0 : 60.0
        @resets(age) = fit
        "Regimen"
        @param regimen::String = "daily"
        @options(regimen) = option_domain(["daily" => "Daily", "bid" => "Twice daily"])
        "Dose (mg)"
        @param dose::Float64 = regimen == "daily" ? 100.0 : 50.0
        @resets(dose) = regimen
        "Weight (kg)"
        @param weight::Float64 = 70.0
        "Scenarios"
        @param scenarios::Records = Records(:indication, :age, :regimen, :dose, :weight; label="Scenario")
        @get series() = h.p(join((string(s.indication, "/", s.age, "/", s.regimen, "/", s.dose, "/", s.weight)
                                  for s in scenarios), "|"))
        @get count_cards() = h.p(length(scenarios))
        @get index() = semantic_app(__self__; presentation=:tabs, select=e -> e.name !== :index)
    end

    # The same shared-input resets on a checked list, as web-sim declares them.
    @htmx struct CheckedResetCardsApp
        "Fit"
        @param fit::String = "new"
        @options(fit) = option_domain(["new" => "New fit", "old" => "Old fit"])
        indications = fit == "new" ? ["Other", "AITL"] : ["AITL", "BLCL"]
        "Indication"
        @param indication::String = first(indications)
        @options(indication) = option_domain([i => i for i in indications])
        @resets(indication) = fit
        "Age (years)"
        @param age::Float64 = fit == "new" ? 50.0 : 60.0
        @resets(age) = fit
        "Scenarios"
        @param scenarios::Records = Records(:indication, :age; label="Scenario", check=:line)
        line = string(fit, ":", indication, "/", age)
        @get series() = h.p(join((r.value for r in checked_records(scenarios)), "|"))
        @get count_cards() = h.p(length(scenarios))
        @get index() = semantic_app(__self__; presentation=:tabs, select=e -> e.name !== :index)
    end

    # Presets and defaults computed from a shared input, as web-sim's scenarios
    # are: what the reader leaves alone follows the fit. `age` also resets on it,
    # and the third preset names an age of its own. The "short" fit has one preset.
    fit_presets(fit, days) = fit == "short" ? NamedTuple[(;)] :
        NamedTuple[(;), (regimen="half x $days", on=false), (regimen="double x $days", age=70.0, on=false)]
    shown_records(records) = join((string(r.regimen, "/", r.age, r.on ? "" : "/off") for r in all_records(records)), "|")

    @htmx struct FitPresetsApp
        "Fit"
        @param fit::String = "pk"
        @options(fit) = option_domain(["pk" => "PK", "tumor" => "Tumor", "short" => "Short"])
        days = fit == "tumor" ? 112 : 14
        "Regimen"
        @param regimen::String = string("full x ", days)
        "Age (years)"
        @param age::Float64 = fit == "tumor" ? 60.0 : 50.0
        @resets(age) = fit
        "Scenarios"
        @param scenarios::Records = Records(:regimen, :age; label="Scenario", label_from=:regimen,
            presets=fit_presets(fit, days))
        @get series() = h.p(shown_records(scenarios))
        @get count_cards() = h.p(length(scenarios))
        @get index() = semantic_app(__self__; presentation=:tabs, active=:series, select=e -> e.name !== :index)
    end

    # The same list with a check per card, as web-sim declares it.
    @htmx struct CheckedFitPresetsApp
        "Fit"
        @param fit::String = "pk"
        @options(fit) = option_domain(["pk" => "PK", "tumor" => "Tumor", "short" => "Short"])
        days = fit == "tumor" ? 112 : 14
        "Regimen"
        @param regimen::String = string("full x ", days)
        "Age (years)"
        @param age::Float64 = fit == "tumor" ? 60.0 : 50.0
        @resets(age) = fit
        "Scenarios"
        @param scenarios::Records = Records(:regimen, :age; label="Scenario", label_from=:regimen,
            presets=fit_presets(fit, days), check=:line)
        line = string(fit, regimen, age)
        @get series() = h.p(shown_records(scenarios))
        @get count_cards() = h.p(length(checked_records(scenarios)))
        @get index() = semantic_app(__self__; presentation=:tabs, active=:series, select=e -> e.name !== :index)
    end

    # A field's default that reads another field of its record, without `@resets`.
    @htmx struct SiblingDefaultApp
        @param regimen::String = "daily"
        @options(regimen) = option_domain(["daily" => "Daily", "bid" => "Twice daily"])
        @param dose::Float64 = regimen == "daily" ? 100.0 : 50.0
        @param scenarios::Records = Records(:regimen, :dose; label="Scenario")
        @get series() = h.p(join((string(s.regimen, "/", s.dose) for s in scenarios), "|"))
        @get count_cards() = h.p(length(scenarios))
        @get index() = semantic_app(__self__; presentation=:tabs, active=:series, select=e -> e.name !== :index)
    end

    @htmx struct CheckedApp
        "Sample name"
        @param sample::String = "A"
        starting_prefix = "run"
        @param prefix::String = starting_prefix
        @param samples::Records = Records(:sample; check=:identifier, label_from=:sample,
            presets=[(sample="A",), (sample="B",), (sample="C",)])
        identifier = begin
            prefix == "none" && throw(CallerFault(404, "Choose a prefix"))
            prefix == "?" && throw(CallerFault(400, "Unknown prefix"; param=:prefix))
            sample == "!" && error("Unexpected check failure")
            sample == "?" && throw(CallerFault(400, "Enter a sample name"; param=:sample))
            prefix * sample
        end
        @get series() = begin
            cards = samples
            kept, faults = checked_records(cards), record_faults(cards)
            isempty(kept) && !isempty(faults) && throw(first(faults).fault)
            h.p(join((r.value for r in kept), "|"))
        end
        @get counts() = h.p(length(checked_records(samples)), "/", length(samples))
        @get index() = semantic_app(__self__; presentation=:tabs, active=:series,
                                    select=e -> e.name !== :index)
    end

    @htmx struct CatalogApp
        @param catalog::String = ""
        @options(catalog) = option_domain(["" => "None", "open" => "Open"])
        available = isempty(catalog) ? throw(CallerFault(404, "Choose a catalog")) : ["a", "b"]
        @param code::String = "A"
        @param quantity::Int = length(available)
        @param kind::String = "a"
        @options(kind) = option_domain(available)
        @param tags::Vector{String} = ["a"]
        @options(tags) = option_domain(available)
        """
        Note

        One note per item.
        """
        @param note::String = "ok"
        @relevant(note) = "a" in available
        @param cards::Records = Records(:code, :quantity, :kind, :tags, :note; label_from=:code,
            check=:line, presets=[(code="A",), (code="A", on=false)])
        line = begin
            code == "?" && throw(CallerFault(400, "Enter a code"; param=:code))
            string(catalog, "/", code, "/", quantity, "/", kind, "/", join(tags, ","), "/", note)
        end
        @get series() = h.p(join((r.value for r in checked_records(cards)), "|"))
        @get count_rows() = h.p(length(cards))
        @get index() = semantic_app(__self__; presentation=:tabs, active=:series,
                                    select=e -> e.name !== :index)
    end

    # A card whose count exceeds the shared limit shows its fault at that
    # field (`aria-invalid`), keeping its value.
    @htmx struct LimitApp
        @param limit::Int = 10
        @param count::Int = 5
        @param note::String = "a"
        @param items::Records = Records(:count, :note; check=:line, presets=[(count=5,), (count=2,)])
        line = begin
            count > limit && throw(CallerFault(400, "Over the limit"; param=:count))
            string(limit, "/", count, "/", note)
        end
        @get series() = h.p(join((r.value for r in checked_records(items)), "|"))
        @get index() = semantic_app(__self__; presentation=:tabs, active=:series,
                                    select=e -> e.name !== :index)
    end

    @htmx struct PresetApp
        @param regimen::String = "daily"
        @options(regimen) = option_domain(["daily" => "Daily", "bid" => "Twice daily"])
        @param dose::Float64 = 100.0
        @param scenarios::Records = Records(:regimen, :dose; label="Scenario", label_from=:regimen,
            presets=[(label="Baseline",), (regimen="bid", dose=50, on=false), (regimen="daily",)])
        @get series() = h.p(join((string(s.label, "=", s.dose) for s in scenarios), "|"))
        @get count_series() = h.p(length(scenarios))
        @get index() = semantic_app(__self__; presentation=:tabs, select=e -> e.name !== :index)
    end

    @htmx struct ScenarioApp
        "Prediction basis"
        @param basis::String = "typical"
        @options(basis) = option_domain(["typical" => "Typical subject", "cohort" => "New subjects"])
        """
        Regimen

        Doses as `percent% q hours x count`.
        """
        @param regimen::String = "100% q 24 x 14"
        "Sex"
        @param male::Bool = false
        @options(male) = option_domain([false => "Female", true => "Male"])
        @relevant(male) = basis == "typical"
        "Age (years)"
        @param age::Float64 = 50.0
        @relevant(age) = basis == "typical"
        "Weight (kg)"
        @param weight::Float64 = 70.0
        "Scenarios"
        @param scenarios::Records = Records(:regimen, :male, :age, :weight; label="Scenario")
        spec = string(regimen, "/", male, "/", age, "/", weight)
        "Time course"
        @get timecourse() = h.ul((h.li(s.label, "=", record_view(__self__, s).spec; class="result")
                                  for s in scenarios)...)
        "Summary"
        @get summary() = h.p("summary:", length(scenarios), ":", basis; class="result")
        "Every record"
        @get every() = h.p(join((string(r.label, ":", r.on) for r in all_records(scenarios)), ","))
        @get index() = semantic_app(__self__; presentation=:tabs, title="Simulator",
            select=entry -> !(entry.name in (:index, :every)))
    end

    sidebar_of(html) = match(r"<form id=\"htmxo-semantic-context-[^\"]*\"[^>]*>.*?</form>"s, html).match
    function attrs_of(html, pattern)
        m = match(pattern, html)
        m === nothing && return nothing
        Dict(a.captures[1] => replace(a.captures[2], "&amp;" => "&", "&quot;" => "\"")
             for a in eachmatch(r" ([\w-]+)=\"([^\"]*)\"", m.match))
    end
    body_of(r) = String(HTMXObjects._message_body_bytes(r))

    const reset_helpers = raw"""
      const cards = () => Array.from(document.querySelectorAll('.htmxo-record'));
      const field = name => document.querySelector('[name="' + name + '"]:not([type="hidden"])');
      const checked = name => document.querySelector('[name="' + name + '"]:checked').value;
      const choose = (name, value) => document.querySelector('[name="' + name + '"][value="' + value + '"]').click();
      const result = () => document.querySelector('[data-htmxo-follow="/series"]').textContent;
      function type(name, value) {
        const c = field(name); c.value = value;
        c.dispatchEvent(new Event('input', {bubbles: true}));
        c.dispatchEvent(new Event('change', {bubbles: true}));
      }
      async function until(check, label) {
        const end = Date.now() + 20000;
        while (!check()) {
          if (Date.now() > end) throw Error(label + ': ' + result());
          await new Promise(r => setTimeout(r, 25));
        }
      }
    """

    # The routed app's page at `path`, with the script `driver` (which ends by
    # fetching `/complete?<key>=<value>&…`), opened in headless Chrome: the
    # values the driver reported, or an empty Dict when it reported nothing
    # within 60 s.
    function browser_outcome(driver::AbstractString; path="/", address=path, pico=false)
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        receipt = Channel{String}(1)
        assets = Dict("/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String))
        if pico
            assets["/test-assets/pico.min.css"] = read(HTMXObjects._vendor_file(:pico), String)
        end
        render(url) = repr("text/html", htmx(Raw(body_of(dispatch(:GET, url; headers=["HX-Request" => "true"]))),
            h.script(Raw(driver)); assets="/test-assets", sse_version=nothing, ws_version=nothing,
            preload_version=nothing, pico_version=pico ? HTMXObjects._PICO_VERSION : nothing,
            feedback=false, compose=false, overlay=false))
        page = render(path)
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = HTTP.URI(req.target).path
            # A reload after an edit must render the saved address. A static
            # fixture (address different from path) always serves the same page.
            target == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"],
                address != path || req.target == address ? page : render(req.target))
            if haskey(assets, target)
                mime = endswith(target, ".css") ? "text/css" : "application/javascript"
                return HTTP.Response(200, ["Content-Type" => mime], assets[target])
            end
            target == "/favicon.ico" && return HTTP.Response(204)
            if target == "/complete"
                isready(receipt) || put!(receipt, String(req.target))
                return HTTP.Response(204)
            end
            dispatch(req.method, req.target; headers=collect(req.headers),
                     body=HTMXObjects._request_body_bytes(req))
        end
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port$address`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    timedwait(() -> isready(receipt) || process_exited(process), 60; pollint=0.05)
                    isready(receipt) ? Dict(HTTP.URIs.queryparams(HTTP.URI(take!(receipt)))) :
                                       Dict{String,String}()
                finally
                    process_exited(process) || kill(process)
                    wait(process) # Chrome must finish writing before mktempdir removes its profile.
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "a Records check returns usable values and addresses each local fault" setup=[RecordsFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    route!(CheckedApp(); operation_policy=:blocking)
    request(path) = dispatch(:GET, path; headers=["HX-Request" => "true"])
    mixed = "?samples.1.sample=A&samples.2.on=false&samples.2.sample=%21&samples.3.sample=%3F&samples.4.sample=A&samples.5.sample=%3F"
    @test body_of(request("/series" * mixed)) == "<p>runA|runA</p>"
    @test body_of(request("/counts" * mixed)) == "<p>2/4</p>"
    page = sidebar_of(body_of(request("/" * mixed)))
    @test count("Enter a sample name", page) == 2
    @test count("data-htmxo-record-fault=\"sample\"", page) == 2
    @test contains(page, r"<textarea [^>]*name=\"samples\.3\.sample\"[^>]*aria-invalid=\"true\"")
    @test contains(page, r"<textarea [^>]*name=\"samples\.5\.sample\"[^>]*aria-invalid=\"true\"")
    @test !contains(page, r"<textarea [^>]*name=\"samples\.[124]\.sample\"[^>]*aria-invalid")
    @test HTTP.header(request("/series?samples.1.on=false&samples.2.sample=%3F"), "X-HTMXO-Error-Param") == "samples.2.sample"
    @test HTTP.header(request("/series?prefix=%3F"), "X-HTMXO-Error-Param") == "prefix"
    page = sidebar_of(body_of(request("/?prefix=%3F" * replace(mixed, "?" => "&"; count=1))))
    @test occursin("name=\"samples.5.sample\"", page)
    @test !occursin("data-htmxo-record-fault=", page)
    @test dispatch(:GET, "/?samples.1.sample=%21").status == 500
    @test dispatch(:GET, "/series?samples.1.sample=%21").status == 500
    @test [r.index => (r.record.label, r.value) for r in checked_records(CheckedApp().samples)] ==
        [1 => ("A", "runA"), 2 => ("B", "runB"), 3 => ("C", "runC")]
    @test isempty(record_faults(CheckedApp().samples))
    @test_throws ArgumentError checked_records(ScenarioApp().scenarios)
    app = CheckedApp(; starting_prefix="none")
    @test length(app.samples) == 3
    @test isempty(record_faults(app.samples))
    @test_throws CallerFault checked_records(app.samples)
    route!(app; operation_policy=:blocking)
    @test occursin("name=\"samples.3.sample\"", sidebar_of(body_of(request("/"))))
    @test occursin("name=\"samples.3.sample\"", sidebar_of(body_of(request("/?prefix=run"))))
    @test dispatch(:GET, "/counts").status == 404
    @test body_of(request("/series?prefix=run")) == "<p>runA|runB|runC</p>"
end

@testitem "Records keep an editable page while a shared input blocks field resolution" setup=[RecordsFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    route!(CatalogApp(); operation_policy=:blocking)
    edits = "&cards.1.code=B&cards.1.quantity=7&cards.1.kind=b&cards.1.tags=a&cards.1.tags=b&cards.1.note=keep&cards.2.code=%3F"
    for (query, status, field) in [("", 404, ""), ("catalog=gone", 400, "catalog")]
        for rows in ("", edits)
            suffix = "?" * query * rows
            page = dispatch(:GET, "/" * suffix)
            @test page.status == 200
            form = sidebar_of(body_of(page))
            @test occursin("name=\"catalog\"", form)
            @test occursin("name=\"cards.2.code\"", form)
            @test !occursin("data-htmxo-record-fault=", form)
            if isempty(rows)
                @test occursin("A (2)", form)
            else
                @test occursin(r"name=\"cards\.1\.note\"[^>]*value=\"keep\"", form)
            end
            for path in ("/count_rows", "/series")
                resp = dispatch(:GET, path * suffix)
                @test resp.status == status
                @test HTTP.header(resp, "X-HTMXO-Error-Param", "") == field
                @test occursin(isempty(field) ? "Choose a catalog" : "gone", body_of(resp))
            end
        end
    end
    request(path) = dispatch(:GET, path; headers=["HX-Request" => "true"])
    form = sidebar_of(body_of(request("/?catalog=open" * edits)))
    @test occursin("Enter a code", form)
    @test occursin(r"name=\"cards\.2\.code\"[^>]*aria-invalid=\"true\"", form)
    @test body_of(request("/series?catalog=open" * edits)) == "<p>open/B/7/b/a,b/keep</p>"
    bad = dispatch(:GET, "/series?catalog=open&cards.1.quantity=abc")
    @test bad.status == 400
    @test HTTP.header(bad, "X-HTMXO-Error-Param") == "cards.1.quantity"
end

@testitem "computed card fields stay scoped to their list when a shared choice is stale" setup=[RecordsFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects
    using HTMXObjects.DynamicObjects: option_domain
    const EXTRA_CARD_FIELDS = (:quantity,)
    @htmx struct ComputedFieldsApp
        @param catalog::String = "open"
        @options(catalog) = option_domain(["open"])
        @param code::String = "A"
        @param quantity::Int = length(catalog)
        @param cards::Records = Records(:code, EXTRA_CARD_FIELDS...)
        @get series() = h.p(length(cards))
        @get index() = semantic_app(__self__; presentation=:tabs, select=e -> e.name !== :index)
    end
    route!(ComputedFieldsApp(); operation_policy=:blocking)
    page = dispatch(:GET, "/?catalog=gone&cards.1.code=B")
    @test page.status == 200
    html = body_of(page)
    @test occursin("name=\"cards.1.quantity\"", html)
    @test !occursin("name=\"quantity\"", html)
end

@testitem "checked Records keep controls and unfinished edits across shared changes" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        route!(CheckedApp(); operation_policy=:blocking)
        outcome = browser_outcome(RecordsFixtures.reset_helpers * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          const controls = () => Array.from(document.querySelectorAll('.htmxo-record [name]'))
            .filter(c => c.getClientRects().length);
          const address = () => new URLSearchParams(location.search);
          try {
            await until(() => result() === 'runA|runB|runC', 'initial series');
            const original = controls(), sample = field('samples.1.sample'), label = field('samples.2.label');
            let requests = 0;
            document.addEventListener('htmx:beforeSend', e => {
              if (e.detail.requestConfig.path.includes('__htmxo_form=')) requests++;
            });
            document.body.style.paddingTop = '200vh';
            type('prefix', 'set');
            sample.focus();
            sample.setSelectionRange(0, 1, 'backward');
            window.scrollTo(0, 0);
            await until(() => result() === 'setA|setB|setC', 'shared change');
            const fresh = controls();
            out.identity = original.length === 9 && fresh.length === original.length &&
              original.every((c, i) => c === fresh[i]);
            out.place = document.activeElement === sample && sample.selectionStart === 0 &&
              sample.selectionEnd === 1 && sample.selectionDirection === 'backward' && window.scrollY === 0;

            // Edit synchronously after sending the next controls request. A
            // retry with this unfinished sample would change the result.
            type('prefix', 'pre');
            sample.value = 'Draft';
            sample.dispatchEvent(new Event('input', {bubbles: true}));
            sample.setSelectionRange(1, 3, 'backward');
            await until(() => result() === 'preA|preB|preC', 'committed sample');
            out.draft = field(sample.name) === sample && sample.value === 'Draft' &&
              document.activeElement === sample && sample.selectionStart === 1 &&
              sample.selectionEnd === 3 && sample.selectionDirection === 'backward' &&
              address().get(sample.name) !== 'Draft' && requests === 2;
            sample.dispatchEvent(new Event('change', {bubbles: true}));
            await until(() => result() === 'preDraft|preB|preC' && address().get(sample.name) === 'Draft',
              'sample committed');
            out.name = field('samples.1.label').placeholder === 'Draft';

            // The server trims a committed label. Leave the space and
            // caret alone during typing, even through a second validation.
            type('prefix', 'new');
            label.focus();
            label.value = 'Group ';
            label.dispatchEvent(new Event('input', {bubbles: true}));
            label.setSelectionRange(6, 6);
            await until(() => result() === 'newDraft|newB|newC', 'label pending');
            // Exercise the refocus path on browsers without an atomic move.
            Element.prototype.moveBefore = undefined;
            type('prefix', 'last');
            await until(() => result() === 'lastDraft|lastB|lastC', 'label still pending');
            out.label = field(label.name) === label && label.value === 'Group ' &&
              document.activeElement === label && label.selectionStart === 6 && label.selectionEnd === 6 &&
              !address().get(label.name) && requests === 5;
            label.blur();
            await until(() => field(label.name).value === 'Group' && address().get(label.name) === 'Group',
              'committed label');
            out.checked = requests;
            // A real commit during the refresh still supersedes its answer.
            type('prefix', 'end');
            type('samples.3.sample', 'Z');
            await until(() => result() === 'endDraft|endB|endZ' &&
              address().get('samples.3.sample') === 'Z', 'newer commit');
            out.latest = field('samples.3.sample').value;
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """)
        @test outcome == Dict("identity"=>"true", "place"=>"true", "draft"=>"true",
                              "name"=>"true", "label"=>"true", "checked"=>"6", "latest"=>"Z")
    end
end

# Snag changed-a-shared-afafa6d8, co-report 321fef98: a Playwright screenshot
# hides the caret by setting each field's `caret-color` and restores it to
# the empty value it had, which leaves `style=""` on every field. The next
# shared change then drew every card field again; only the Include boxes,
# whose comparison already dropped an empty style, were kept.
@testitem "checked Records keep controls that the browser or a tool marked" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        route!(LimitApp(); operation_policy=:blocking)
        outcome = browser_outcome(RecordsFixtures.reset_helpers * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          const controls = () => Array.from(document.querySelectorAll('.htmxo-record [name]'))
            .filter(c => c.getClientRects().length);
          const same = (a, b) => a.length > 0 && a.length === b.length && a.every((c, i) => c === b[i]);
          // What a screenshot leaves (Playwright's caret hiding, then its
          // restore) and an autofill marker (Edge's).
          function mark() {
            document.querySelectorAll('input, textarea').forEach(c => {
              c.style.setProperty('caret-color', 'transparent', 'important');
              c.style.setProperty('caret-color', '', '');
              c.setAttribute('fdprocessedid', 'x');
            });
          }
          try {
            await until(() => result() === '10/5/a|10/2/a', 'initial series');
            const original = controls();
            mark();
            // The Include boxes carry their plot colour as a style already.
            out.marked = original.length === 8 && original.filter(c => !c.closest('.htmxo-record-on'))
              .every(c => c.getAttribute('style') === '' && c.hasAttribute('fdprocessedid'));
            type('limit', '20');
            await until(() => result() === '20/5/a|20/2/a', 'first change');
            out.kept = same(original, controls());
            mark();
            type('limit', '30');
            await until(() => result() === '30/5/a|30/2/a', 'second change');
            out.again = same(original, controls());
            // The server draws the first card's count with its fault, then
            // without it: the same value, a different control.
            type('limit', '3');
            await until(() => result() === '3/2/a' &&
              field('items.1.count').getAttribute('aria-invalid') === 'true', 'fault');
            const faulted = field('items.1.count'), others = controls().filter(c => c !== faulted);
            mark();
            type('limit', '40');
            await until(() => result() === '40/5/a|40/2/a', 'fault cleared');
            const count = field('items.1.count');
            out.cleared = count !== faulted && !count.hasAttribute('aria-invalid') && count.value === '5';
            out.others = same(others, controls().filter(c => c !== count));
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """)
        @test outcome == Dict("marked"=>"true", "kept"=>"true", "again"=>"true",
                              "cleared"=>"true", "others"=>"true")
    end
end

@testitem "checked Records keep partial plots and their card colours in sync in a browser" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        route!(CheckedApp(); operation_policy=:blocking)
        outcome = browser_outcome(raw"""
        window.addEventListener('load', async function() {
          const cards = () => Array.from(document.querySelectorAll('.htmxo-record'));
          const sample = i => document.querySelector('[name="samples.' + i + '.sample"]');
          const box = i => cards()[i - 1].querySelector('.htmxo-record-on input');
          const colour = i => box(i).style.getPropertyValue('--htmxo-series-color');
          const result = () => document.querySelector('[data-htmxo-follow="/series"]').textContent;
          const edit = (el, value) => {
            el.value = value;
            el.dispatchEvent(new Event('change', {bubbles:true}));
          };
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) {
              if (Date.now() > end) throw new Error(label + ': ' + result());
              await new Promise(r => setTimeout(r, 25));
            }
          }
          const out = {};
          try {
            await until(() => result() === 'runA|runB|runC', 'initial series');
            document.documentElement.style.setProperty('--aov-category', '#124, #832, #573');
            await until(() => getComputedStyle(box(3)).accentColor === 'rgb(85, 119, 51)', 'palette');
            const second = colour(2), third = colour(3);
            edit(sample(2), '?');
            // htmx colours the redrawn cards on `htmx:load`, in its settle
            // phase. The swap before it already shows `aria-invalid`, on
            // cards that have no colour yet, so wait for the colours too.
            await until(() => result() === 'runA|runC' && sample(2).hasAttribute('aria-invalid') &&
              !colour(2) && colour(3) === second, 'partial result');
            const note = cards()[1].querySelector('.htmxo-field-error');
            out.partial = box(2).checked && !colour(2) && colour(3) === second &&
              getComputedStyle(box(3)).accentColor === 'rgb(136, 51, 34)' &&
              getComputedStyle(box(2)).accentColor !== 'rgb(136, 51, 34)' &&
              note.textContent === 'Enter a sample name' && sample(2).getAttribute('aria-describedby').split(' ').includes(note.id);
            edit(sample(2), 'D');
            await until(() => result() === 'runA|runD|runC' && !sample(2).hasAttribute('aria-invalid') &&
              !document.querySelector('.htmxo-field-error') && colour(2) === second && colour(3) === third, 'correction');
            out.corrected = !document.querySelector('.htmxo-field-error') && colour(2) === second && colour(3) === third;
            edit(sample(2), '?');
            await until(() => result() === 'runA|runC' && !colour(2), 'second partial result');
            cards()[1].querySelector('[data-htmxo-record-action="remove"]').click();
            await until(() => cards().length === 2 && sample(2).value === 'C' && !document.querySelector('.htmxo-field-error'), 'remove');
            document.querySelector('[data-htmxo-reset]').click();
            await until(() => result() === 'runA|runB|runC' && colour(3) === third, 'reset');
            edit(document.querySelector('[name="prefix"]'), 'set');
            await until(() => result() === 'setA|setB|setC', 'shared input read only by check');
            out.reset = true;
            box(2).click();
            await until(() => result() === 'setA|setC', 'disable second card');
            box(3).click();
            await until(() => result() === 'setA', 'disable third card');
            edit(sample(1), '?');
            const stale = () => document.querySelector('[data-htmxo-follow="/series"][data-htmxo-stale]');
            await until(() => stale() && cards()[0].hasAttribute('data-htmxo-record-fault'), 'all cards omitted');
            out.allInvalid = result() === 'setA' && box(1).checked && !colour(1) &&
              cards()[0].querySelectorAll('.htmxo-field-error').length === 1;
            edit(sample(1), 'E');
            await until(() => result() === 'setE' && !sample(1).hasAttribute('aria-invalid') &&
              !stale() && !document.querySelector('.htmxo-field-error') && colour(1), 'recover from all invalid');
            out.recovered = !stale() && !document.querySelector('.htmxo-field-error') && !!colour(1);
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """)
        @test !haskey(outcome, "error") || outcome["error"] === nothing
        @test outcome == Dict("partial"=>"true", "corrected"=>"true", "reset"=>"true",
                              "allInvalid"=>"true", "recovered"=>"true")
    end
end

@testitem "a reader can correct a stale shared choice without losing card edits" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        route!(CatalogApp(); operation_policy=:blocking)
        path = "/?catalog=gone&cards.1.code=B&cards.1.quantity=7&cards.1.kind=b&cards.1.tags=a&cards.1.tags=b&cards.1.note=keep&cards.2.code=%3F"
        outcome = browser_outcome(raw"""
        window.addEventListener('load', async () => {
          const cards = () => Array.from(document.querySelectorAll('.htmxo-record'));
          const colour = card => card.querySelector('.htmxo-record-on input').style.getPropertyValue('--htmxo-series-color');
          const result = () => document.querySelector('[data-htmxo-follow="/series"]').textContent;
          async function until(check) {
            const end = Date.now() + 10000;
            while (!check()) {
              if (Date.now() > end) throw Error(result());
              await new Promise(r => setTimeout(r, 25));
            }
          }
          const out = {};
          try {
            await until(() => cards().length === 2 && colour(cards()[1]));
            out.unmarked = !cards().some(c => c.hasAttribute('data-htmxo-record-fault'));
            document.querySelector('[name="catalog"][value="open"]').click();
            // The redrawn cards are coloured in htmx's settle phase, after
            // the swap that marks the second card invalid.
            await until(() => result() === 'open/B/7/b/a,b/keep' &&
              cards()[1].querySelector('[name="cards.2.code"]').getAttribute('aria-invalid') === 'true' &&
              !!colour(cards()[0]) && !colour(cards()[1]));
            out.corrected = !!colour(cards()[0]) && !colour(cards()[1]) &&
              document.querySelector('[name="cards.1.note"]').value === 'keep';
            document.querySelector('[data-htmxo-reset]').click();
            await until(() => cards().length === 2 && !cards()[1].querySelector('.htmxo-record-on input').checked &&
              document.querySelector('[name="cards.1.code"]').value === 'A');
            out.reset = !cards().some(c => c.hasAttribute('data-htmxo-record-fault'));
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """; path)
        @test outcome == Dict("unmarked"=>"true", "corrected"=>"true", "reset"=>"true")
    end
end

@testitem "a card field's @resets names its sources in each card" setup=[RecordsFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    route!(ResetCardsApp(); operation_policy=:blocking)
    html = body_of(dispatch(:GET, "/?scenarios.1.age=33&scenarios.2.age=44&scenarios.2.dose=7";
                            headers=["HX-Request" => "true"]))
    field(name) = attrs_of(html, Regex("<input[^>]*name=\"\\Q$name\\E\"[^>]*>"))
    for i in 1:2
        # A shared input keeps its name in every card, another field of the
        # record is named in the card's own scope.
        @test field("scenarios.$i.indication")["data-htmxo-resets"] == "fit"
        @test field("scenarios.$i.age")["data-htmxo-resets"] == "fit"
        @test field("scenarios.$i.dose")["data-htmxo-resets"] == "scenarios.$i.regimen"
        @test !haskey(field("scenarios.$i.weight"), "data-htmxo-resets")
        @test !haskey(field("scenarios.$i.regimen"), "data-htmxo-resets")
    end
    # The cards are drawn again when either kind of source changes.
    region = attrs_of(sidebar_of(html),
        r"<div class=\"htmxo-semantic-context-control\"[^>]*__htmxo_context_control=scenarios[^>]*>")
    @test split(region["data-htmxo-depends"]) == ["fit", "scenarios"]
    # The page omits a field that follows its default, so each card takes its
    # default for the inputs sent; an explicit value, as in an address, stays.
    series(query) = dispatch(:GET, "/series?" * query; headers=["HX-Request" => "true"])
    @test body_of(series("fit=old&scenarios.1.age=33&scenarios.2.regimen=bid")) ==
        "<p>AITL/33.0/daily/100.0/70.0|AITL/60.0/bid/50.0/70.0</p>"
    @test HTTP.header(series("fit=old&scenarios.1.indication=Other"), "X-HTMXO-Error-Param") ==
        "scenarios.1.indication"
    # A checked list, as web-sim declares one, names the same sources.
    route!(CheckedResetCardsApp(); operation_policy=:blocking)
    checked = body_of(dispatch(:GET, "/?scenarios.1.indication=Other&scenarios.1.age=33";
                               headers=["HX-Request" => "true"]))
    for name in ("indication", "age")
        @test attrs_of(checked, Regex("<input[^>]*name=\"scenarios\\.1\\.$name\"[^>]*>"))["data-htmxo-resets"] == "fit"
    end
end

@testitem "a card field follows its default again when its @resets source changes, in a browser" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        helpers = RecordsFixtures.reset_helpers
        # Card 1's age and dose and card 2's age and weight are the reader's
        # edits, as a page opened from its address has them.
        route!(ResetCardsApp(); operation_policy=:blocking)
        path = "/?scenarios.1.age=33&scenarios.1.dose=7&scenarios.2.age=44&scenarios.2.weight=80"
        outcome = browser_outcome(helpers * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          try {
            await until(() => cards().length === 2 &&
              result() === 'Other/33.0/daily/7.0/70.0|Other/44.0/daily/100.0/80.0', 'opened');
            // The shared input resets the field in every card, an edit of a
            // field that names no source stays, and the cards show the values
            // the results use: "Other" is no indication of the old fit.
            choose('fit', 'old');
            await until(() => result() === 'AITL/60.0/daily/7.0/70.0|AITL/60.0/daily/100.0/80.0' &&
              field('scenarios.1.age').value === '60' && field('scenarios.2.age').value === '60' &&
              checked('scenarios.1.indication') === 'AITL', 'fit');
            out.fit = String(field('scenarios.2.weight').value === '80' && field('scenarios.1.dose').value === '7');
            // Another field of the record resets the field in its card only.
            type('scenarios.2.dose', '8');
            await until(() => result() === 'AITL/60.0/daily/7.0/70.0|AITL/60.0/daily/8.0/80.0', 'dose edit');
            choose('scenarios.1.regimen', 'bid');
            await until(() => result() === 'AITL/60.0/bid/50.0/70.0|AITL/60.0/daily/8.0/80.0' &&
              field('scenarios.1.dose').value === '50', 'regimen');
            out.card = String(field('scenarios.2.dose').value === '8');
            // Cards numbered again name their own fields.
            cards()[0].querySelector('[data-htmxo-record-action="remove"]').click();
            await until(() => cards().length === 1 && result() === 'AITL/60.0/daily/8.0/80.0', 'removed');
            out.renumbered = field('scenarios.1.dose').getAttribute('data-htmxo-resets');
            choose('scenarios.1.regimen', 'bid');
            await until(() => result() === 'AITL/60.0/bid/50.0/80.0' &&
              field('scenarios.1.dose').value === '50', 'renumbered regimen');
            choose('fit', 'new');
            await until(() => result() === 'Other/50.0/bid/50.0/80.0' &&
              checked('scenarios.1.indication') === 'Other', 'fit again');
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """; path)
        @test outcome == Dict("fit"=>"true", "card"=>"true", "renumbered"=>"scenarios.1.regimen")

        # A checked list's card, as web-sim's scenarios: its stale indication
        # never reaches the result.
        route!(CheckedResetCardsApp(); operation_policy=:blocking)
        path = "/?scenarios.1.indication=Other&scenarios.1.age=33"
        outcome = browser_outcome(helpers * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          try {
            await until(() => result() === 'new:Other/33.0', 'opened');
            choose('fit', 'old');
            await until(() => result() === 'old:AITL/60.0' && checked('scenarios.1.indication') === 'AITL' &&
              field('scenarios.1.age').value === '60', 'fit');
            out.checked = 'true';
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """; path)
        @test outcome == Dict("checked"=>"true")
    end
end

@testitem "Records keep edits across temporary irrelevance until a reset source changes" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        using HTMXObjects.DynamicObjects: option_domain

        @htmx struct BasisCardsApp
            @param fit::String = "first"
            @options(fit) = option_domain(["first" => "First", "next" => "Next"])
            @param basis::String = "typical"
            @options(basis) = option_domain(["typical" => "Typical", "cohort" => "Cohort"])
            @param male::Bool = false
            @options(male) = option_domain([false => "Female", true => "Male"])
            @relevant(male) = basis != "cohort"
            @resets(male) = fit
            @param age::Float64 = fit == "first" ? 48.0 : 55.0
            @relevant(age) = basis != "cohort"
            @resets(age) = fit
            @param weight::Float64 = fit == "first" ? 73.2 : 80.0
            # Only the server can evaluate this condition.
            @relevant(weight) = !startswith(basis, "cohort")
            @resets(weight) = fit
            @param scenarios::Records = Records(:male, :age, :weight; check=:line)
            line = string(male, "/", age, "/", weight)
            @get series() = h.p(fit, " ", basis, " ", join((r.value for r in checked_records(scenarios)), "|"))
            @get count_cards() = h.p(length(scenarios))
            @get index() = semantic_app(__self__; presentation=:tabs, active=:series,
                                        select=e -> e.name !== :index)
        end

        route!(BasisCardsApp(); operation_policy=:blocking)
        path = "/?scenarios.1.male=true&scenarios.1.age=65&scenarios.1.weight=75" *
               "&scenarios.2.on=false&scenarios.2.male=true&scenarios.2.age=66&scenarios.2.weight=77"
        outcome = browser_outcome(RecordsFixtures.reset_helpers * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          const values = () => cards().map((card, i) => {
            const prefix = 'scenarios.' + (i + 1) + '.';
            return [checked(prefix + 'male'), field(prefix + 'age').value, field(prefix + 'weight').value].join('/');
          }).join('|');
          const inAddress = () => Array.from(new URLSearchParams(location.search).keys())
            .filter(k => /\.(age|weight|male)$/.test(k)).length;
          async function change(name, value, prefix) {
            const old = cards()[0];
            choose(name, value);
            await until(() => !old.isConnected && result().startsWith(prefix), prefix);
          }
          try {
            await until(() => result() === 'first typical true/65.0/75.0', 'opened');
            await change('basis', 'cohort', 'first cohort');
            out.hidden = values();
            out.omitted = String(inAddress() === 0 && cards().every(card =>
              card.querySelectorAll('[data-htmxo-relevant][hidden]').length === 3));
            out.cohort = result();
            await change('basis', 'typical', 'first typical');
            out.shown = values();
            out.saved = String(inAddress());
            // The second card was off throughout the switch.
            cards()[1].querySelector('.htmxo-record-on input').click();
            await until(() => result().includes('|'), 'second card');
            out.typical = result();
            // A reader edit also survives a redraw. A fit change while the
            // fields are hidden must clear the edits in both cards.
            type('scenarios.1.age', '67');
            await until(() => result().includes('true/67.0/75.0'), 'edit');
            await change('basis', 'cohort', 'first cohort');
            out.edited = values();
            await change('fit', 'next', 'next cohort');
            await change('basis', 'typical', 'next typical');
            out.reset = values();
            out.next = result();
            out.following = String(inAddress() === 0);
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """; path)
        @test outcome == Dict(
            "hidden"=>"true/65/75|true/66/77", "omitted"=>"true",
            "cohort"=>"first cohort false/48.0/73.2",
            "shown"=>"true/65/75|true/66/77", "saved"=>"6",
            "typical"=>"first typical true/65.0/75.0|true/66.0/77.0",
            "edited"=>"true/67/75|true/66/77", "reset"=>"false/55/80|false/55/80",
            "next"=>"next typical false/55.0/80.0|false/55.0/80.0", "following"=>"true")
    end
end

@testitem "Records reset history follows surviving and duplicated cards in a browser" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        route!(ResetCardsApp(); operation_policy=:blocking)
        helpers = RecordsFixtures.reset_helpers
        # Change to the previous occupant's regimen after reusing its slot.
        for (action, first, second, expected) in (
                ("remove", "daily", "bid", "daily/100.0"),
                ("remove", "bid", "daily", "bid/50.0"),
                ("duplicate", "daily", "bid", "daily/7.0|bid/50.0|bid/8.0"))
            path = "/?scenarios.1.regimen=$first&scenarios.1.dose=7&scenarios.2.regimen=$second&scenarios.2.dose=8"
            outcome = browser_outcome(helpers * "const action = '$action';" * raw"""
            window.addEventListener('load', async () => {
              const out = JSON.parse(sessionStorage.getItem('saved') || '{}');
              const copying = action === 'duplicate', index = copying ? 2 : 1;
              const prefix = 'scenarios.' + index + '.', dose = prefix + 'dose', source = prefix + 'regimen';
              const series = () => result().split('|').map(s => s.split('/').slice(2, 4).join('/')).join('|');
              try {
                if (out.saved) {
                  await until(() => series() === out.shown, 'reload');
                  out.reload = field(dose).value + ' ' + series();
                } else {
                  const first = checked('scenarios.1.regimen'), second = checked('scenarios.2.regimen');
                  const a = first + '/7.0', b = second + '/8.0', next = copying ? second : first;
                  await until(() => series() === a + '|' + b, 'opened');
                  cards()[0].querySelector('[data-htmxo-record-action="' + action + '"]').click();
                  await until(() => series() === (copying ? [a, a, b].join('|') : b), action);
                  const before = field(dose);
                  performance.clearResourceTimings();
                  choose(source, next);
                  await until(() => !before.isConnected && series().split('|')[index - 1].startsWith(next + '/'),
                              'changed regimen');
                  const urls = performance.getEntriesByType('resource').map(e => new URL(e.name));
                  const sent = url => url.searchParams.get(source) + '/' + url.searchParams.get(dose);
                  out.controls = urls.filter(u => u.searchParams.has('__htmxo_form')).map(sent).join(',');
                  out.result = urls.filter(u => u.pathname === '/series' && !u.searchParams.has('__htmxo_form')).map(sent).join(',');
                  out.input = field(dose).value;
                  out.shown = series();
                  out.saved = String(new URLSearchParams(location.search).get(dose));
                  sessionStorage.setItem('saved', JSON.stringify(out));
                  location.reload();
                  return;
                }
              } catch (e) { out.error = String(e); }
              fetch('/complete?' + new URLSearchParams(out));
            });
            """; path)
            regimen = action == "duplicate" ? second : first
            dose = regimen == "daily" ? "100" : "50"
            @test outcome == Dict("controls"=>"$regimen/null", "result"=>"$regimen/null",
                "input"=>dose, "shown"=>expected, "saved"=>"null", "reload"=>"$dose $expected")
        end

        # An edit is pending on card 2 when Duplicate moves it to slot 3.
        # Re-emitting the copy's unchanged regimen must keep its own override.
        path = "/?scenarios.1.regimen=daily&scenarios.1.dose=7&scenarios.2.regimen=bid&scenarios.2.dose=8"
        outcome = browser_outcome(helpers * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          const change = c => c.dispatchEvent(new Event('change', {bubbles: true}));
          const doses = () => cards().map((_, i) => field('scenarios.' + (i + 1) + '.dose').value).join(',');
          try {
            await until(() => result().includes('/bid/8.0/'), 'opened');
            const pending = document.querySelector('[name="scenarios.2.regimen"][value="daily"]');
            pending.checked = true;
            pending.dispatchEvent(new Event('input', {bubbles: true}));
            cards()[0].querySelector('[data-htmxo-record-action="duplicate"]').click();
            await until(() => result().split('|').length === 3 && result().includes('/daily/8.0/'), 'moved');
            change(document.querySelector('[name="scenarios.2.regimen"]:checked'));
            out.unchanged = !field('scenarios.2.dose').hasAttribute('data-htmxo-follows');
            change(pending);
            out.committed = field('scenarios.3.dose').hasAttribute('data-htmxo-follows');
            await until(() => doses() === '7,7,100' && result().endsWith('/daily/100.0/70.0'), 'committed');

            // Edit synchronously after sending the refresh, before its
            // response can replace the controls. Wait for the retried swap.
            const before = field('scenarios.3.dose');
            choose('scenarios.3.regimen', 'bid');
            type('scenarios.3.dose', '11');
            await until(() => !before.isConnected && result().endsWith('/bid/11.0/70.0') &&
              new URLSearchParams(location.search).get('scenarios.3.dose') === '11', 'newer edit');
            out.doses = doses();
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """; path)
        @test outcome == Dict("unchanged"=>"true", "committed"=>"true", "doses"=>"7,7,11")
    end
end

@testitem "Records presets and edits resolve through the same route" setup=[RecordsFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    route!(PresetApp(); operation_policy=:blocking)
    get(path) = dispatch(:GET, path; headers=["HX-Request" => "true"])
    @test body_of(get("/series")) == "<p>Baseline=100.0|Daily=100.0</p>"
    @test all_records(PresetApp().scenarios)[2] == (label="Twice daily", on=false, regimen="bid", dose=50.0)
    @test body_of(get("/series?scenarios.1.regimen=bid&scenarios.2.regimen=bid&scenarios.3.label=Twice%20daily")) ==
        "<p>Twice daily (2)=100.0|Twice daily (3)=100.0|Twice daily=100.0</p>"
    @test body_of(get("/series?scenarios.1.label=Old&scenarios.2.on=false")) == "<p>Old=100.0</p>"
    @test HTTP.header(get("/series?scenarios.1.dose=bad"), "X-HTMXO-Error-Param") == "scenarios.1.dose"
    @test_throws "one of its fields" Records(:a; label_from=:missing)
    @test_throws "preset 1 field" Records(:a; presets=[(b=1,)])
end

@testitem "a card's values the request leaves out are its preset's for the inputs sent" setup=[RecordsFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    for App in (FitPresetsApp, CheckedFitPresetsApp)
        route!(App(); operation_policy=:blocking)
        get(path) = dispatch(:GET, path; headers=["HX-Request" => "true"])
        series(query) = body_of(get("/series?" * query))
        # A request that names no card has the presets of its own inputs.
        @test series("fit=pk") == "<p>full x 14/50.0|half x 14/50.0/off|double x 14/70.0/off</p>"
        @test series("fit=tumor") == "<p>full x 112/60.0|half x 112/60.0/off|double x 112/70.0/off</p>"
        # A card that names its preset takes from it what the request leaves
        # out, and keeps what the request gives.
        cards = "scenarios.1.__preset=1&scenarios.2.__preset=2&scenarios.2.regimen=typed&scenarios.3.__preset=3&scenarios.3.on=true"
        @test series("fit=pk&" * cards) == "<p>full x 14/50.0|typed/50.0/off|double x 14/70.0</p>"
        @test series("fit=tumor&" * cards) == "<p>full x 112/60.0|typed/60.0/off|double x 112/70.0</p>"
        # A blank field takes its default, as an input outside a list does.
        @test series("fit=tumor&scenarios.1.__preset=3&scenarios.1.age=&scenarios.1.regimen=") == "<p>double x 112/70.0/off</p>"
        # Removed or reordered cards keep the preset they name.
        @test series("fit=tumor&scenarios.1.__preset=3") == "<p>double x 112/70.0/off</p>"
        # A card whose preset the new inputs do not have stays, with its fields' defaults.
        @test series("fit=short&" * cards) == "<p>full x 14/50.0|typed/50.0|full x 14/50.0</p>"
        # A request without `__preset`, as in a link written by hand, means what
        # it did: the fields' own defaults, switched on.
        @test series("fit=tumor&scenarios.1.age=33&scenarios.2.regimen=typed") == "<p>full x 112/33.0|typed/60.0</p>"
        for wire in ("0", "-1", "x")
            refused = "/series?scenarios.1.__preset=$wire"
            @test dispatch(:GET, refused).status == 400
            @test HTTP.header(get(refused), "X-HTMXO-Error-Param") == "scenarios.1.__preset"
        end

        # The page: an untouched list follows its presets as a whole, so its
        # first result names no card, and the fit draws the cards again.
        html = body_of(get("/"))
        # The cards as drawn, without the untouched ones a page opened from a
        # link keeps in a template for its Reset.
        cards_of(html) = replace(sidebar_of(html), r"<template data-htmxo-record-defaults.*?</template>"s => "")
        controls(name) = [m.match for m in eachmatch(Regex("<(?:input|textarea)[^>]*name=\"\\Q$name\\E\"[^>]*>"), cards_of(html))]
        # The request of the page's first result, apart from those that draw controls.
        first_load(html) = only(q for q in (HTTP.URIs.unescapeuri(replace(m.captures[1], "&amp;" => "&"))
            for m in eachmatch(r"hx-get=\"/series\?([^\"]*)\"", html)) if !contains(q, "__htmxo_form"))
        for i in 1:3, key in ("__preset", "on", "label", "regimen", "age")
            drawn = controls("scenarios.$i.$key")
            @test !isempty(drawn) && all(contains("data-htmxo-follows"), drawn)
        end
        @test first_load(html) == "fit=pk"
        region = attrs_of(sidebar_of(html),
            r"<div class=\"htmxo-semantic-context-control\"[^>]*__htmxo_context_control=scenarios[^>]*>")
        @test "fit" in split(region["data-htmxo-depends"])
        # Opened with an edit, the other values still follow and the edit does not.
        html = body_of(get("/?" * cards))
        for (name, follows) in ("2.regimen" => false, "3.on" => false, "1.__preset" => false,
                                "1.regimen" => true, "2.on" => true, "3.regimen" => true)
            drawn = controls("scenarios.$name")
            @test !isempty(drawn) && all(d -> contains(d, "data-htmxo-follows") == follows, drawn)
        end
        @test first_load(html) == "fit=pk&" * cards
    end
    # Constant presets and defaults never change: their list is sent as before.
    route!(PresetApp(); operation_policy=:blocking)
    html = body_of(dispatch(:GET, "/"; headers=["HX-Request" => "true"]))
    @test !contains(html, "__preset\"") && !contains(sidebar_of(html), "data-htmxo-follows")
end

@testitem "preset cards follow a changed input until the reader edits them, in a browser" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        helpers = RecordsFixtures.reset_helpers * raw"""
          const shown = () => cards().map((c, i) => field('scenarios.' + (i + 1) + '.regimen').value + '/' +
            Number(field('scenarios.' + (i + 1) + '.age').value) +
            (c.querySelector('.htmxo-record-on input').checked ? '' : '/off')).join('|');
          const wire = () => Array.from(new URLSearchParams(location.search)).filter(p => p[0].startsWith('scenarios.'))
            .map(p => p.join('=')).sort().join('&');
          // The result formats an age as Julia does (50.0).
          const both = (text, label) => until(() => shown() === text &&
            result() === text.replace(/\/(\d+)(?=[|\/]|$)/g, '/$1.0'), label + ' (cards ' + shown() + ')');
        """
        for App in (FitPresetsApp, CheckedFitPresetsApp)
            route!(App(); operation_policy=:blocking)
            outcome = browser_outcome(helpers * raw"""
            window.addEventListener('load', async () => {
              const out = {};
              try {
                // The reader changes no card, only the fit.
                await both('full x 14/50|half x 14/50/off|double x 14/70/off', 'opened');
                choose('fit', 'tumor');
                await both('full x 112/60|half x 112/60/off|double x 112/70/off', 'untouched');
                await until(() => location.search.includes('fit=tumor'), 'address');
                out.untouched = wire();
                // Another fit's presets bring their own number of cards.
                choose('fit', 'short');
                await both('full x 14/50', 'fewer presets');
                choose('fit', 'tumor');
                await both('full x 112/60|half x 112/60/off|double x 112/70/off', 'more presets');
                // One regimen typed, one card switched on: those stay.
                type('scenarios.2.regimen', 'typed');
                await both('full x 112/60|typed/60/off|double x 112/70/off', 'typed');
                cards()[2].querySelector('.htmxo-record-on input').click();
                await both('full x 112/60|typed/60/off|double x 112/70', 'switched on');
                // An edited age resets, to its preset's where that names one.
                type('scenarios.1.age', '33');
                type('scenarios.3.age', '44');
                await both('full x 112/33|typed/60/off|double x 112/44', 'ages');
                choose('fit', 'pk');
                await both('full x 14/50|typed/50/off|double x 14/70', 'edited');
                await until(() => !location.search.includes('fit='), 'default fit');
                out.edited = wire();
                // A copy follows what its card follows; removal keeps each card's preset.
                cards()[2].querySelector('[data-htmxo-record-action="duplicate"]').click();
                cards()[0].querySelector('[data-htmxo-record-action="remove"]').click();
                choose('fit', 'tumor');
                await both('typed/60/off|double x 112/70|double x 112/70', 'copied');
                out.copied = wire();
                document.querySelector('button[data-htmxo-reset]').click();
                await both('full x 14/50|half x 14/50/off|double x 14/70/off', 'reset');
                await until(() => wire() === '', 'reset address');
                choose('fit', 'tumor');
                await both('full x 112/60|half x 112/60/off|double x 112/70/off', 'follows after reset');
              } catch (e) { out.error = String(e); }
              fetch('/complete?' + new URLSearchParams(out));
            });
            """)
            @test outcome == Dict("untouched" => "",
                "edited" => "scenarios.1.__preset=1&scenarios.2.__preset=2&scenarios.2.regimen=typed&scenarios.3.__preset=3&scenarios.3.on=true",
                "copied" => "scenarios.1.__preset=2&scenarios.1.regimen=typed&scenarios.2.__preset=3&scenarios.2.on=true" *
                            "&scenarios.3.__preset=3&scenarios.3.label=&scenarios.3.on=true")
            # The saved address opens the same cards, and they still follow. So
            # does a static page, where the browser applies the address.
            saved = "/?scenarios.1.__preset=1&scenarios.2.__preset=2&scenarios.2.regimen=typed&scenarios.3.__preset=3&scenarios.3.on=true"
            for path in (saved, "/")
                outcome = browser_outcome(helpers * raw"""
                window.addEventListener('load', async () => {
                  const out = {};
                  try {
                    await both('full x 14/50|typed/50/off|double x 14/70', 'opened');
                    choose('fit', 'tumor');
                    await both('full x 112/60|typed/60/off|double x 112/70', 'followed');
                    out.followed = 'true';
                  } catch (e) { out.error = String(e); }
                  fetch('/complete?' + new URLSearchParams(out));
                });
                """; path, address=saved)
                @test outcome == Dict("followed" => "true")
            end
        end
    end
end

@testitem "a card field follows a default that reads another field of its card, in a browser" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        route!(SiblingDefaultApp(); operation_policy=:blocking)
        outcome = browser_outcome(RecordsFixtures.reset_helpers * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          try {
            await until(() => result() === 'daily/100.0', 'opened');
            choose('scenarios.1.regimen', 'bid');
            await until(() => result() === 'bid/50.0' && field('scenarios.1.dose').value === '50', 'followed');
            type('scenarios.1.dose', '8');
            await until(() => result() === 'bid/8.0', 'typed');
            choose('scenarios.1.regimen', 'daily');
            await until(() => result() === 'daily/8.0' && field('scenarios.1.dose').value === '8', 'kept');
            out.passed = 'true';
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """)
        @test outcome == Dict("passed" => "true")
    end
end

@testitem "a Records param is the records switched on, each typed by its fields" setup=[RecordsFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP

    route!(ScenarioApp(); operation_policy=:blocking)
    get(url) = dispatch(:GET, url; headers=["HX-Request" => "true"])
    items(url) = [m.captures[1] for m in eachmatch(r"<li class=\"result\">(.*?)</li>", body_of(get(url)))]
    # Without records in the request: one record, "Scenario 1", of the fields' own values.
    @test items("/timecourse") == ["Scenario 1=100% q 24 x 14/false/50.0/70.0"]
    @test items("/timecourse?age=33") == ["Scenario 1=100% q 24 x 14/false/33.0/70.0"]
    # Records in order, typed; one switched off is left out; a missing label is numbered.
    @test items("/timecourse?scenarios.1.label=A&scenarios.1.age=40&scenarios.2.label=B&scenarios.2.on=false" *
                "&scenarios.3.male=true&scenarios.3.weight=80.5") ==
          ["A=100% q 24 x 14/false/40.0/70.0", "Scenario 3=100% q 24 x 14/true/50.0/80.5"]
    @test body_of(get("/every?scenarios.1.label=A&scenarios.2.label=B&scenarios.2.on=false")) ==
          "<p>A:true,B:false</p>"
    # The page's hidden "false" before its checked box: the last value wins.
    @test items("/timecourse?scenarios.1.on=false&scenarios.1.on=true&scenarios.1.label=A") ==
          ["A=100% q 24 x 14/false/50.0/70.0"]
    # Each record is read under the fields' `@relevant` conditions.
    @test items("/timecourse?basis=cohort&scenarios.1.label=A&scenarios.1.age=40&scenarios.1.male=true") ==
          ["A=100% q 24 x 14/false/50.0/70.0"]
    # A value a field refuses names the field as the page sends it.
    bad = get("/timecourse?scenarios.1.label=A&scenarios.2.age=abc")
    @test HTTP.header(bad, "X-HTMXO-Error-Param") == "scenarios.2.age"
    @test contains(body_of(bad), "Invalid value for parameter scenarios.2.age")
    # The record's relevance check reads basis, which has its own field on the page.
    stale = dispatch(:GET, "/timecourse?basis=unknown"; headers=["Accept" => "text/markdown"])
    @test stale.status == 400
    @test contains(body_of(stale), "Invalid value for parameter basis: \"unknown\"; allowed values: \"typical\", \"cohort\"")
    stale_card = get("/timecourse?basis=unknown&scenarios.1.male=true")
    @test HTTP.header(stale_card, "X-HTMXO-Error-Param") == "basis"
    @test contains(body_of(stale_card), "data-htmxo-param=\"basis\"")
    # A route reads it as a vector of NamedTuples.
    app = ScenarioApp()
    @test collect(app.scenarios) == [(label="Scenario 1", regimen="100% q 24 x 14", male=false, age=50.0, weight=70.0)]
    @test record_view(app, (label="X", regimen="50% q 12 x 3", male=true, age=20.0, weight=60.0)).spec ==
          "50% q 12 x 3/true/20.0/60.0"

    # refused: a list without its fields, one with `@options` or `@relevant`, a field named label.
    @test_throws "needs its fields as its default" @eval @htmx struct NoFields
        @param a::Int = 1
        @param list::Records
        @get f() = h.p(a)
    end
    @test_throws "declare `@options`" @eval @htmx struct OptionList
        @param a::Int = 1
        @param list::Records = Records(:a)
        @relevant(list) = a > 0
        @get f() = h.p(a)
    end
    @test_throws "cannot be named `label` or `on`" Records(:label)
    @test_throws "names a field twice" Records(:a, :a)
end

@testitem "an app page draws a card per record, and keeps the list in its address" setup=[RecordsFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP

    route!(ScenarioApp(); operation_policy=:blocking)
    page(url="/") = body_of(dispatch(:GET, url; headers=["HX-Request" => "true"]))
    html = page()
    sidebar = sidebar_of(html)
    # The list is the sidebar's input (both views read it); its fields are not
    # inputs of the page, but of its cards.
    @test contains(sidebar, "<fieldset class=\"htmxo-records\" data-htmxo-records=\"scenarios\" data-htmxo-record-label=\"Scenario\" data-htmxo-record-copy=\"{label} (copy)\"><legend>Scenarios</legend>")
    names = Set(m.captures[1] for m in eachmatch(r" name=\"([^\"]+)\"", html))
    @test isempty(intersect(names, Set(["regimen", "male", "age", "weight"])))
    @test ["scenarios.1.on", "scenarios.1.label", "scenarios.1.regimen", "scenarios.1.male",
           "scenarios.1.age", "scenarios.1.weight"] ⊆ collect(names)
    # A card: the hidden off value and the Include box, the label, Duplicate, Remove.
    @test contains(sidebar, "<input type=\"hidden\" name=\"scenarios.1.on\" value=\"false\"><label class=\"htmxo-record-on\"><input type=\"checkbox\" name=\"scenarios.1.on\" value=\"true\" checked=\"true\">Include</label>")
    @test contains(sidebar, "<span class=\"htmxo-record-name\" data-name=\"Scenario 1\"><textarea name=\"scenarios.1.label\" rows=\"1\" aria-label=\"Label\" aria-multiline=\"false\" class=\"htmxo-record-label\">Scenario 1</textarea></span>")
    @test contains(sidebar, "data-htmxo-record-action=\"duplicate\">Duplicate</button>")
    # The fold control comes first in the head and names the card's fields;
    # the summary a folded card shows is (empty) after the label.
    @test contains(sidebar, "<div class=\"htmxo-record-head\"><button type=\"button\" class=\"htmxo-record-fold\" aria-expanded=\"true\" aria-controls=\"htmxo-record-fields--scenarios-1\" aria-label=\"Fields\" title=\"Fields\" data-htmxo-record-action=\"fold\"></button><input type=\"hidden\" name=\"scenarios.1.on\"")
    @test contains(sidebar, "</textarea></span><span class=\"htmxo-record-summary\"></span><span class=\"htmxo-record-actions\">")
    @test contains(sidebar, "</div><div id=\"htmxo-record-fields--scenarios-1\" class=\"htmxo-input-section-fields\">")
    @test contains(sidebar, "data-htmxo-record-action=\"add\">Add Scenario</button>")
    # Its fields as their own controls are, `@relevant` included, renamed for
    # the record, ids suffixed for the card.
    @test contains(sidebar, r"data-htmxo-relevant=\"scenarios\.1\.age\" data-show-when=\"[^\"]*basis")
    # A docstring's help text is shown once, above the first card, after the
    # field's label; the card's field names it, unsuffixed.
    help = match(r"name=\"scenarios\.1\.regimen\"[^>]*aria-describedby=\"(htmxo-help-\d+)\"", sidebar)
    @test help !== nothing
    @test contains(sidebar, "<legend>Scenarios</legend><div class=\"htmxo-record-help\"><small id=\"$(help.captures[1])\" class=\"htmxo-help\"><strong>Regimen</strong>: Doses as <code>percent% q hours x count</code>.</small></div><div class=\"htmxo-record\"")
    # Age and weight are short fields, sharing a row.
    @test contains(sidebar, r"<div class=\"htmxo-input-field\" data-htmxo-width=\"short\"><div class=\"htmxo-relevant\" data-htmxo-relevant=\"scenarios\.1\.age\""s)
    # The page shows the records its address names.
    two = sidebar_of(page("/?scenarios.1.label=Low&scenarios.2.label=High&scenarios.2.on=false&scenarios.2.age=30"))
    @test count("class=\"htmxo-record\"", two) == 2
    # Both cards name the one help text.
    @test count("Doses as", two) == 1
    described = [m.captures[1] for m in eachmatch(r"name=\"scenarios\.\d\.regimen\"[^>]*aria-describedby=\"(htmxo-help-\d+)\"", two)]
    @test length(described) == 2 && allequal(described) && contains(two, "<small id=\"$(described[1])\" class=\"htmxo-help\">")
    @test contains(two, r"<textarea name=\"scenarios\.2\.label\"[^>]*>High</textarea>")
    @test contains(two, "<input type=\"checkbox\" name=\"scenarios.2.on\" value=\"true\">Include")
    @test contains(two, r"name=\"scenarios\.2\.age\" type=\"number\" value=\"30\"")
    # What the address leaves out: the one record a request naming none has.
    address = HTMXObjects.JSON.parse(attrs_of(sidebar, r"<form[^>]*>")["data-htmxo-address"])
    default_card = only(address["scenarios"]["records"]["entries"])
    @test default_card["label"] == "Scenario 1"
    @test default_card["fields"]["age"] == ["50.0"]
    # The open tab's first address carries the records.
    first_load = attrs_of(html, r"<div hx-get=\"/timecourse[^\"]*\" hx-trigger=\"load\"[^>]*>")
    query = Dict(HTTP.URIs.queryparams(HTTP.URI(first_load["hx-get"])))
    @test query["scenarios.1.label"] == "Scenario 1" && query["scenarios.1.age"] == "50.0"
    # The cards are one section of the page (`sections`).
    @test contains(repr("text/html", semantic_app(ScenarioApp(); presentation=:tabs,
        select=entry -> !(entry.name in (:index, :every)), sections=["Scenarios" => [:scenarios]])),
        "<fieldset class=\"htmxo-input-section\"><legend>Scenarios</legend><div class=\"htmxo-input-section-fields\"><div class=\"htmxo-input-field\"><fieldset class=\"htmxo-records\"")
    # In German.
    @htmx struct GermanScenarioApp
        __error_texts__ = error_texts(:de)
        "Alter"
        @param age::Float64 = 50.0
        "Szenarien"
        @param scenarios::Records = Records(:age; label="Szenario")
        "Verlauf"
        @get verlauf() = h.p(length(scenarios))
        "Übersicht"
        @get uebersicht() = h.p(length(scenarios))
    end
    german = repr("text/html", semantic_app(GermanScenarioApp(); presentation=:tabs))
    @test contains(german, ">Szenario hinzufügen</button>") && contains(german, ">Duplizieren</button>") &&
          contains(german, "data-htmxo-record-copy=\"{label} (Kopie)\"") &&
          contains(german, "aria-label=\"Felder\" title=\"Felder\" data-htmxo-record-action=\"fold\"")
end

@testitem "a card field's docstring help is shown once above the cards, its @help in each card" setup=[RecordsFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects
    using HTMXObjects.DynamicObjects: option_domain

    @htmx struct HelpedCardsApp
        "Basis"
        @param basis::String = "a"
        @options(basis) = option_domain(["a" => "A", "b" => "B"])
        """
        Dose

        In mg.
        """
        @param dose::Float64 = 1.0
        "Note"
        @param note::String = ""
        @help(note) = string("For dose ", dose)
        """
        Age

        In years.
        """
        @param age::Float64 = 50.0
        @relevant(age) = basis == "a"
        "Cards"
        @param cards::Records = Records(:dose, :note, :age; label="Card")
        "One"
        @get one() = h.p(length(cards), basis)
        "Two"
        @get two() = h.p(length(cards), basis)
        @get index() = semantic_app(__self__; presentation=:tabs, select=entry -> entry.name !== :index)
    end

    route!(HelpedCardsApp(); operation_policy=:blocking)
    page(url) = sidebar_of(body_of(dispatch(:GET, url; headers=["HX-Request" => "true"])))
    two = page("/?cards.1.dose=2&cards.2.dose=3")
    # The docstrings' help texts once each, in field order, before the first
    # card; each card's field names its text.
    dose = match(r"<div class=\"htmxo-record-help\"><small id=\"(htmxo-help-\d+)\" class=\"htmxo-help\"><strong>Dose</strong>: In mg\.</small></div>", two)
    age = match(r"<div class=\"htmxo-record-help\" data-show-when=\"[^\"]*basis[^\"]*\"><small id=\"(htmxo-help-\d+)\" class=\"htmxo-help\"><strong>Age</strong>: In years\.</small></div>", two)
    @test dose !== nothing && age !== nothing && dose.offset < age.offset
    @test age.offset < findfirst("data-htmxo-record=\"1\"", two).start
    @test count("In mg.", two) == 1 && count("In years.", two) == 1
    for i in 1:2
        @test contains(two, Regex("name=\"cards\\.$i\\.dose\"[^>]*aria-describedby=\"$(dose.captures[1])\""))
        @test contains(two, Regex("name=\"cards\\.$i\\.age\"[^>]*aria-describedby=\"$(age.captures[1])\""))
    end
    # A `@help` text is computed for each record, and stays in its card.
    @test count("For dose 2.0", two) == 1 && count("For dose 3.0", two) == 1
    @test findfirst("For dose 3.0", two).start < findfirst("data-htmxo-record-action=\"add\"", two).start
    # An Age that applies to no card hides its help text too.
    @test contains(page("/?basis=b"), r"<div class=\"htmxo-record-help\" hidden(=\"[^\"]*\")? data-show-when=\"[^\"]*\"><small id=\"htmxo-help-\d+\" class=\"htmxo-help\"><strong>Age</strong>")
end

@testitem "cards are added, duplicated, switched off and removed in a browser" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects

        route!(ScenarioApp(); operation_policy=:blocking)
        outcome = browser_outcome(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) { if (Date.now() > end) throw new Error('timeout: ' + label); await sleep(25); }
          }
          const result = () => Array.from(document.querySelectorAll('[data-htmxo-follow="/timecourse"] li')).map(li => li.textContent).join('|');
          const cards = () => Array.from(document.querySelectorAll('.htmxo-record'));
          const field = (i, f) => document.querySelector('[name="scenarios.' + i + '.' + f + '"]');
          const change = el => el.dispatchEvent(new Event('change', {bubbles: true}));
          const address = () => new URLSearchParams(location.search);
          const out = {};
          try {
            await until(() => result() === 'Scenario 1=100% q 24 x 14/false/50.0/70.0', 'first result');
            // Add copies the last card as "Scenario 2"; its age changed reaches the result.
            document.querySelector('[data-htmxo-record-action="add"]').click();
            await sleep(20);
            field(2, 'age').value = '30'; change(field(2, 'age'));
            await until(() => result() === 'Scenario 1=100% q 24 x 14/false/50.0/70.0|Scenario 2=100% q 24 x 14/false/30.0/70.0', 'added');
            out.add = cards().length === 2 && field(2, 'label').value === 'Scenario 2' &&
              address().get('scenarios.2.age') === '30' && address().get('scenarios.2.label') === 'Scenario 2';
            // Duplicate copies the first card after it; the cards are numbered again,
            // and a choice made in a copy stays its own.
            cards()[0].querySelector('[data-htmxo-record-action="duplicate"]').click();
            await sleep(20);
            out.duplicate = cards().map(c => c.querySelector('.htmxo-record-label').value).join('|') ===
              'Scenario 1|Scenario 1 (copy)|Scenario 2' && field(3, 'age').value === '30';
            // The regimen's help text stays once, above the cards, and every
            // card's regimen still names it.
            const helps = document.querySelectorAll('.htmxo-record-help small');
            out.help = helps.length === 1 && cards()[0].previousElementSibling === helps[0].parentElement && [1, 2, 3].every(i => field(i, 'regimen').getAttribute('aria-describedby') === helps[0].id);
            document.querySelector('[name="scenarios.2.male"][value="true"]').click();
            await until(() => result().includes('Scenario 1 (copy)=100% q 24 x 14/true/50.0/70.0'), 'duplicate followed');
            out.own = document.querySelector('[name="scenarios.1.male"][value="false"]').checked;
            // Switching a card off takes it out of the result and into the address as on=false.
            cards()[0].querySelector('.htmxo-record-on input').click();
            await until(() => !result().startsWith('Scenario 1='), 'switched off');
            out.off = address().get('scenarios.1.on') === 'false';
            // Remove drops a card and numbers the rest again.
            // (The removed card was off, so the result does not change: wait for the address.)
            cards()[0].querySelector('[data-htmxo-record-action="remove"]').click();
            await until(() => !address().has('scenarios.3.label'), 'removed');
            out.remove = cards().length === 2 && field(1, 'label').value === 'Scenario 1 (copy)' &&
              address().get('scenarios.1.male') === 'true' && address().get('scenarios.2.age') === '30' &&
              result() === 'Scenario 1 (copy)=100% q 24 x 14/true/50.0/70.0|Scenario 2=100% q 24 x 14/false/30.0/70.0';
            // The last card cannot be removed.
            cards()[1].querySelector('[data-htmxo-record-action="remove"]').click();
            await sleep(20);
            cards()[0].querySelector('[data-htmxo-record-action="remove"]').click();
            await sleep(20);
            out.last = cards().length === 1;
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(Object.entries(out).map(([k, v]) => [k, String(v)])));
        });
        """)
        @test get(outcome, "error", "") == ""
        for key in ("add", "duplicate", "help", "own", "off", "remove", "last")
            @test (key => get(outcome, key, "missing")) == (key => "true")
        end
    end
end

@testitem "editable Records names fit or wrap in open and folded cards" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        @htmx struct NamedCards
            @param regimen::String = "Daily"
            @param scenarios::Records = Records(:regimen; label_from=:regimen)
            @get names() = join((s.label for s in scenarios), ", ")
            @get count_series() = length(scenarios)
            @get index() = semantic_app(__self__; presentation=:tabs, select=e -> e.name !== :index)
        end
        route!(NamedCards(); operation_policy=:blocking)
        outcome = browser_outcome(raw"""
        window.addEventListener('load', function() {
          const card = document.querySelector('.htmxo-record'), form = card.closest('form');
          form.style.cssText = 'box-sizing:border-box;width:350px;padding-inline:2rem';
          const name = card.querySelector('.htmxo-record-label'), include = card.querySelector('.htmxo-record-on');
          const regimen = form.elements['scenarios.1.regimen'], fold = card.querySelector('.htmxo-record-fold');
          const long = '200% q 24 then 100% q 24 x 13';
          const unbroken = 'Comparison'.repeat(18);
          function type(el, text) {
            el.value = text;
            el.dispatchEvent(new Event('input', {bubbles:true}));
          }
          function visible() {
            const box = name.getBoundingClientRect(), head = name.closest('.htmxo-record-head').getBoundingClientRect();
            return box.width > 0 && box.left >= head.left - 1 && box.right <= head.right + 1 &&
              name.scrollWidth <= name.clientWidth + 1 && name.scrollHeight <= name.clientHeight + 1;
          }
          const checks = {};
          checks.sidebar = form.offsetWidth === 350 && !!getComputedStyle(form).getPropertyValue('--pico-font-family');
          const duplicate = card.querySelector('[data-htmxo-record-action="duplicate"]');
          const remove = card.querySelector('[data-htmxo-record-action="remove"]');
          type(regimen, '100% q 24 x 14');
          checks.actionsTogether = true;
          for (let width = 192; width <= 640; width += 8) {
            form.style.width = width + 'px';
            const first = duplicate.getBoundingClientRect(), second = remove.getBoundingClientRect();
            const head = card.querySelector('.htmxo-record-head').getBoundingClientRect();
            checks.actionsTogether &&= first.width > 0 && second.width > 0 && first.top === second.top &&
              first.right <= second.left && second.right <= head.right + 1;
            if (width === 304) checks.actionsBelow = first.top >= name.getBoundingClientRect().bottom;
            if (width === 640) checks.actionsBeside = first.top < name.getBoundingClientRect().bottom;
          }
          form.style.width = '350px';
          for (const state of ['open', 'folded']) {
            if (state === 'folded') fold.click();
            type(regimen, 'Daily');
            // An open sidebar card gives every name the row under Include; a
            // folded one keeps a short name beside it.
            const beside = name.getBoundingClientRect().top < include.getBoundingClientRect().bottom;
            checks[state + '-short'] = name.placeholder === 'Daily' && visible() &&
              beside === (state === 'folded');
            type(regimen, long);
            const oneLineHeight = name.clientHeight;
            checks[state + '-long'] = name.placeholder === long && visible() &&
              name.getBoundingClientRect().top >= include.getBoundingClientRect().bottom;
            type(name, unbroken);
            checks[state + '-wrap'] = visible() && name.clientHeight > oneLineHeight &&
              new FormData(form).get(name.name) === unbroken;
            type(name, '');
            checks[state + '-automatic'] = name.placeholder === long && visible() &&
              name.clientHeight === oneLineHeight && new FormData(form).get(name.name) === '';
          }
          name.focus();
          type(name, 'Custom\nname\n');
          checks.singleLine = name.value === 'Custom name' && !name.dispatchEvent(new InputEvent('beforeinput',
            {inputType:'insertLineBreak', bubbles:true, cancelable:true})) && document.activeElement === name;
          fetch('/complete?' + new URLSearchParams(checks));
        });
        """; pico=true)
        @test get(outcome, "sidebar", "missing") == "true"
        for key in ("actionsTogether", "actionsBelow", "actionsBeside")
            @test (key => get(outcome, key, "missing")) == (key => "true")
        end
        @test get(outcome, "singleLine", "missing") == "true"
        for state in ("open", "folded"), check in ("short", "long", "wrap", "automatic")
            key = "$state-$check"
            @test (key => get(outcome, key, "missing")) == (key => "true")
        end
    end
end

# Snag `record-label-rew-dc082989`, decision `0aez6r6`: a card's automatic name
# follows its regimen, so the name's place must not depend on its text, or
# editing the regimen moves that field and every card below it.
@testitem "an open Records card's fields stay put while its automatic name follows a field" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    using HTMXObjects
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        @htmx struct FollowingNames
            @param regimen::String = "Daily"
            @param scenarios::Records = Records(:regimen; label_from=:regimen)
            @get count_series() = length(scenarios)
            @get index() = semantic_app(__self__; presentation=:tabs, select=e -> e.name !== :index)
        end
        route!(FollowingNames(); operation_policy=:blocking)
        outcome = browser_outcome(raw"""
        window.addEventListener('load', function() {
          const card = document.querySelector('.htmxo-record'), form = card.closest('form');
          form.style.cssText = 'box-sizing:border-box;width:350px;padding-inline:2rem';
          const head = card.querySelector('.htmxo-record-head'), name = card.querySelector('.htmxo-record-label');
          const include = card.querySelector('.htmxo-record-on'), regimen = form.elements['scenarios.1.regimen'];
          function type(el, text) {
            el.value = text;
            el.dispatchEvent(new Event('input', {bubbles:true}));
          }
          // The reported pair (`50% q 12 × 27` gave a head a row shorter than
          // `100% q 24 × 11` in a sidebar) and a short one; each fits a 12rem box.
          const regimens = ['50% q 12 \u00d7 27', '100% q 24 \u00d7 11', 'Daily'];
          // The head's height, the regimen field's offset in the card and
          // where the name sits.
          function layout() {
            const top = card.getBoundingClientRect().top;
            return Math.round(head.getBoundingClientRect().height) + '/' +
              Math.round(regimen.getBoundingClientRect().top - top) + '/' +
              (name.getBoundingClientRect().top < include.getBoundingClientRect().bottom ? 'beside' : 'below');
          }
          const checks = {sidebar: form.offsetWidth === 350, followed: true}, moved = [], places = {};
          for (let width = 304; width <= 640; width += 16) {
            form.style.width = width + 'px';
            const seen = regimens.map(text => {
              type(regimen, text);
              checks.followed &&= name.placeholder === text && name.value === '';
              return layout();
            });
            if (new Set(seen).size !== 1) moved.push(width + ':' + seen.join(','));
            places[width] = seen[0].split('/')[2];
          }
          // Which widths moved, and how, so a failure names them.
          checks.moved = moved.join(' ');
          checks.sidebarBelow = places[352] === 'below';
          checks.wideBeside = places[640] === 'beside';
          fetch('/complete?' + new URLSearchParams(checks));
        });
        """; pico=true)
        for key in ("sidebar", "followed", "sidebarBelow", "wideBeside")
            @test (key => get(outcome, key, "missing")) == (key => "true")
        end
        @test get(outcome, "moved", "missing") == ""
    end
end

@testitem "a card folds to a line of its values and still sends them, in a browser" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects

        route!(ScenarioApp(); operation_policy=:blocking)
        outcome = browser_outcome(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) { if (Date.now() > end) throw new Error('timeout: ' + label); await sleep(25); }
          }
          const result = () => Array.from(document.querySelectorAll('[data-htmxo-follow="/timecourse"] li')).map(li => li.textContent).join('|');
          const cards = () => Array.from(document.querySelectorAll('.htmxo-record'));
          const field = (i, f) => document.querySelector('[name="scenarios.' + i + '.' + f + '"]');
          const change = el => el.dispatchEvent(new Event('change', {bubbles: true}));
          const address = () => new URLSearchParams(location.search);
          const toggle = c => c.querySelector('.htmxo-record-fold');
          const line = c => c.querySelector('.htmxo-record-summary');
          // The summary's text, its separators' no-break spaces as spaces.
          const text = c => line(c).textContent.replace(/\u00a0/g, ' ');
          const fieldsOf = c => c.querySelector('.htmxo-input-section-fields');
          const shown = el => el.getClientRects().length > 0;
          const actions = c => Array.from(c.querySelectorAll('[data-htmxo-record-action="duplicate"], [data-htmxo-record-action="remove"]'));
          const isOpen = c => !c.hasAttribute('data-htmxo-folded') && toggle(c).getAttribute('aria-expanded') === 'true' &&
            shown(fieldsOf(c)) && !shown(line(c)) && actions(c).every(shown) &&
            toggle(c).getAttribute('aria-controls') === fieldsOf(c).id;
          // Folded: the fold control, on/off box, label and summary; the
          // fields, Duplicate and Remove give way.
          const isFolded = c => c.hasAttribute('data-htmxo-folded') && toggle(c).getAttribute('aria-expanded') === 'false' &&
            !shown(fieldsOf(c)) && shown(line(c)) && !actions(c).some(shown) &&
            shown(c.querySelector('.htmxo-record-on')) && shown(c.querySelector('.htmxo-record-label')) &&
            toggle(c).getAttribute('aria-controls') === fieldsOf(c).id;
          const out = {};
          try {
            await until(() => result() === 'Scenario 1=100% q 24 x 14/false/50.0/70.0', 'first result');
            field(1, 'age').value = '33'; change(field(1, 'age'));
            await until(() => result() === 'Scenario 1=100% q 24 x 14/false/33.0/70.0', 'age set');
            // Every card starts open; folding it leaves its head and one line
            // of its values, a choice by its label and a number after its own.
            out.open = isOpen(cards()[0]) && fieldsOf(cards()[0]).id === 'htmxo-record-fields--scenarios-1';
            const openHeight = cards()[0].getBoundingClientRect().height, search = location.search;
            toggle(cards()[0]).click();
            await sleep(400);
            out.folded = isFolded(cards()[0]);
            out.line = text(cards()[0]);
            // Each value with the separator after it is a span, so the line
            // breaks between values.
            out.parts = Array.from(line(cards()[0]).children).map(s => s.textContent).join('|') ===
              '100% q 24 x 14\u00a0·|Female\u00a0·|Age (years): 33\u00a0·|Weight (kg): 70';
            out.heights = Math.round(openHeight) + '>' + Math.round(cards()[0].getBoundingClientRect().height);
            // The fold changes no input, result or address.
            out.unchanged = location.search === search && result() === 'Scenario 1=100% q 24 x 14/false/33.0/70.0';
            // Its line drops and regains the fields that stop and start to
            // apply (Sex and Age apply to the typical subject only).
            document.querySelector('[name="basis"][value="cohort"]').click();
            await until(() => text(cards()[0]) === '100% q 24 x 14 · Weight (kg): 70', 'cohort');
            document.querySelector('[name="basis"][value="typical"]').click();
            await until(() => text(cards()[0]) === '100% q 24 x 14 · Female · Age (years): 33 · Weight (kg): 70', 'typical');
            // While folded, the card's values are still sent: switched off and
            // on again from its head, it is computed with its age.
            const card = cards()[0], include = card.querySelector('.htmxo-record-on input');
            // Only the fields and summary dim. An unrelated direct child catches
            // a return to the broad selector that slowed resizes on other pages.
            const extra = card.appendChild(document.createElement('span'));
            const opacity = el => getComputedStyle(el).opacity;
            include.click();
            out.dimmed = opacity(fieldsOf(card)) === '0.5' && opacity(line(card)) === '0.5' &&
              opacity(include.closest('.htmxo-record-head')) === '1' && opacity(extra) === '1';
            extra.remove();
            await until(() => result() === '', 'switched off');
            cards()[0].querySelector('.htmxo-record-on input').click();
            out.restored = opacity(fieldsOf(cards()[0])) === '1' && opacity(line(cards()[0])) === '1';
            await until(() => result() === 'Scenario 1=100% q 24 x 14/false/33.0/70.0', 'switched on');
            out.sent = isFolded(cards()[0]) && address().get('scenarios.1.age') === '33';
            // Added cards open, copying the last card (folded) as it is
            // in the page; the folded one stays folded.
            document.querySelector('[data-htmxo-record-action="add"]').click();
            await sleep(20);
            out.added = cards().length === 2 && isFolded(cards()[0]) && isOpen(cards()[1]) &&
              fieldsOf(cards()[1]).id === 'htmxo-record-fields--scenarios-2' && field(2, 'age').value === '33';
            // A duplicated card opens; folding its source leaves it open.
            cards()[1].querySelector('[data-htmxo-record-action="duplicate"]').click();
            await sleep(20);
            toggle(cards()[1]).click();
            out.copies = cards().length === 3 && isFolded(cards()[0]) && isFolded(cards()[1]) && isOpen(cards()[2]) &&
              cards()[2].querySelector('.htmxo-record-label').value === 'Scenario 2 (copy)';
            await until(() => result().split('|').length === 3, 'three results');
            // A fold follows its card when the cards are numbered again
            // (Remove shows once the first card is unfolded).
            toggle(cards()[0]).click();
            cards()[0].querySelector('[data-htmxo-record-action="remove"]').click();
            await until(() => result().split('|').length === 2, 'removed');
            out.renumbered = isFolded(cards()[0]) && isOpen(cards()[1]) &&
              fieldsOf(cards()[0]).id === 'htmxo-record-fields--scenarios-1' &&
              fieldsOf(cards()[1]).id === 'htmxo-record-fields--scenarios-2' &&
              text(cards()[0]) === '100% q 24 x 14 · Female · Age (years): 33 · Weight (kg): 70';
            // Unfolding shows the fields again.
            toggle(cards()[0]).click();
            out.unfolded = isOpen(cards()[0]) && text(cards()[0]) === '';
          } catch (e) { out.error = String(e) + ' | result=' + result() + ' | line=' + (cards()[0] ? text(cards()[0]) : ''); }
          fetch('/complete?' + new URLSearchParams(Object.entries(out).map(([k, v]) => [k, String(v)])));
        });
        """)
        @test get(outcome, "error", "") == ""
        for key in ("open", "folded", "parts", "unchanged", "dimmed", "restored", "sent", "added", "copies", "renumbered", "unfolded")
            @test (key => get(outcome, key, "missing")) == (key => "true")
        end
        @test get(outcome, "line", "missing") == "100% q 24 x 14 · Female · Age (years): 33 · Weight (kg): 70"
        @info "Records card height, open > folded (px)" heights = get(outcome, "heights", "missing")
    end
end

@testitem "a folded card stays folded when its form's controls are drawn again, in a browser" setup=[RecordsFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        using HTMXObjects.DynamicObjects: option_domain

        # One view reads the cards, so they are in its own form, beside a
        # choice whose options read another input: changing that input draws
        # the form's controls, the cards among them, again.
        @htmx struct RedrawnCardsApp
            "Basis"
            @param basis::String = "a"
            @options(basis) = option_domain(["a" => "A", "b" => "B"])
            "Kind"
            @param kind::String = "x"
            @options(kind) = option_domain(basis == "a" ? ["x" => "X", "y" => "Y"] : ["x" => "X", "z" => "Z"])
            "Dose (mg)"
            @param dose::Float64 = 1.0
            "Cards"
            @param cards::Records = Records(:dose; label="Card")
            "One"
            @get one() = h.p(string(basis, kind, ":", join((c.dose for c in cards), ",")); class="result")
            "Two"
            @get two() = h.p("two")
            @get index() = semantic_app(__self__; presentation=:tabs, select=entry -> entry.name !== :index)
        end
        route!(RedrawnCardsApp(); operation_policy=:blocking)
        outcome = browser_outcome(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) { if (Date.now() > end) throw new Error('timeout: ' + label); await sleep(25); }
          }
          const result = () => (document.querySelector('[data-htmxo-follow="/one"] .result') || {}).textContent || '';
          const cards = () => Array.from(document.querySelectorAll('.htmxo-record'));
          const line = c => c.querySelector('.htmxo-record-summary').textContent.replace(/ /g, ' ');
          const out = {};
          try {
            await until(() => result() === 'ax:1.0', 'first result');
            document.querySelector('[data-htmxo-record-action="add"]').click();
            await until(() => result() === 'ax:1.0,1.0', 'added');
            const first = cards()[0];
            first.querySelector('.htmxo-record-fold').click();
            out.folded = first.hasAttribute('data-htmxo-folded') && line(first) === 'Dose (mg): 1';
            // The controls are drawn again: Kind offers Z.
            document.querySelector('[name="basis"][value="b"]').click();
            await until(() => document.querySelector('[name="kind"][value="z"]') && result() === 'bx:1.0,1.0', 'redrawn');
            await sleep(100);
            out.redrawn = !first.isConnected && cards().length === 2;
            out.kept = cards()[0].hasAttribute('data-htmxo-folded') &&
              cards()[0].querySelector('.htmxo-record-fold').getAttribute('aria-expanded') === 'false' &&
              line(cards()[0]) === 'Dose (mg): 1' && !cards()[1].hasAttribute('data-htmxo-folded');
          } catch (e) { out.error = String(e) + ' | result=' + result(); }
          fetch('/complete?' + new URLSearchParams(Object.entries(out).map(([k, v]) => [k, String(v)])));
        });
        """)
        @test get(outcome, "error", "") == ""
        for key in ("folded", "redrawn", "kept")
            @test (key => get(outcome, key, "missing")) == (key => "true")
        end
    end
end
