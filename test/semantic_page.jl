using TestItemRunner

@testmodule SemanticPageFixtures begin
    using HTMXObjects
    using HTMXObjects.DynamicObjects: option_domain
    export SimPage, FitsPage, CriterionPage, IdentifierPage, ToggledPage, UPLOADS, sidebar_of, tab_of, tag_attrs,
           result_text
    export TwoAppsPage

    const UPLOADS = String[]

    @htmx struct SimPage
        "Fit"
        @param fit::String = "one"
        @options(fit) = option_domain(["one" => "One output", "two" => "Two outputs"])
        "Prediction basis"
        @param basis::String = "typical"
        @options(basis) = option_domain(["typical" => "Typical subject", "cohort" => "New subjects"])
        "Subjects"
        @param subjects::Int = 100
        @relevant(subjects) = basis != "typical"
        "Male"
        @param male::Bool = false
        @relevant(male) = basis == "typical"
        "Dose (mg)"
        @param dose::Float64 = 60.0
        "Scale"
        @param scale::String = "value"
        @options(scale) = option_domain(["value" => "Value", "change" => "Change"])
        "Doses (mg)"
        @param doses::String = "5, 10"
        "Output"
        @param output::String = "a"
        outputs = fit == "two" ? ["a", "b"] : ["a"]
        # Not a comparison of inputs: the page asks the server.
        @relevant(output) = length(outputs) > 1
        "Read by no operation"
        @param unused::Int = 0
        scenario = string(fit, "/", basis, "/", subjects, "/", male)
        "Time course"
        @get timecourse() = h.p("timecourse:", scenario, ":", dose, ":", scale; class="result")
        "Dose–response"
        @get dose_response() = h.p("dose_response:", scenario, ":", doses, ":", output; class="result")
        "Fraction responding"
        @get fraction(; threshold::Float64 = -50.0) =
            h.p("fraction:", scenario, ":", doses, ":", output, ":", threshold; class="result")
        "Add a fit"
        @post upload(; name::String) = (push!(UPLOADS, name); h.p("added:", name; class="result"))
        @get index() = semantic_app(__self__; presentation=:tabs,
            title="Simulator", select=entry -> entry.name !== :index)
    end

    @htmx struct FitsPage
        fits = ["x", "y"]
        "Fit"
        @param fit::String = isempty(fits) ? "" : first(fits)
        @options(fit) = option_domain(fits)
        "Subjects"
        @param n::Int = length(fits) + 1
        "Profile"
        @get profile() = h.p("profile:", fit, ":", n)
        "Summary"
        @get summary() = h.p("summary:", fit, ":", n)
    end

    # Defaults computed from another input: the page starts the threshold from
    # each output's standard response criterion.
    const CRITERIA = Dict("pk" => (; quantity="cmin", direction="above", threshold=-50.0),
                          "pbmc" => (; quantity="min_change", direction="below", threshold=-30.0))
    @htmx struct CriterionPage
        "Output"
        @param output::String = "pk"
        @options(output) = option_domain(["pk" => "PK", "pbmc" => "PBMC"])
        criterion = CRITERIA[output]
        "Response quantity"
        @param response_quantity::String = criterion.quantity
        @options(response_quantity) = option_domain(output == "pk" ?
            ["cmin" => "Cmin", "cmax" => "Maximum", "auc" => "AUC"] :
            ["cmin" => "Cmin", "min_change" => "Maximal decrease", "auc" => "AUC"])
        "Direction"
        @param direction::String = criterion.direction
        @options(direction) = option_domain(["above" => "Above", "below" => "Below"])
        "Threshold"
        @param threshold::Float64 = criterion.threshold
        "Profile"
        @get criterion_profile() = h.p("profile:", output; class="result")
        "Fraction responding"
        @get responding() = h.p("responding:", output, ":", response_quantity, ":",
                                direction, ":", threshold; class="result")
        "Add a fit"
        @post add_fit(; name::String) = h.p("added:", name; class="result")
        @get index() = semantic_app(__self__; presentation=:tabs,
            title="Criterion", select=entry -> entry.name !== :index)
    end

    module Defaults
        const DEFAULT_TARGET = -50.0
        const DEFAULT_DIRECTION = "below"
    end
    using .Defaults: DEFAULT_TARGET, DEFAULT_DIRECTION

    @htmx struct IdentifierPage
        @param target::Float64 = DEFAULT_TARGET
        @param direction::String = DEFAULT_DIRECTION
        @options(direction) = option_domain(["above", "below"])
        @param base::Float64 = -25.0
        @param threshold::Float64 = base
        @param literal::Symbol = :above
        @get profile() = h.p("profile:", base; class="result")
        @get responding() = h.p("responding:", target, ":", direction, ":",
                                threshold, ":", literal; class="result")
        @get index() = semantic_app(__self__; presentation=:tabs,
            select=entry -> entry.name !== :index)
    end

    # A default computed from a fixed field reads no input, whatever else the
    # extraction of its input reads: here its `@relevant` condition reads
    # `limited`, and the struct's first `@options` declaration reads `level`
    # (snag `export-site-rele-5a6fd953`).
    @htmx struct ToggledPage
        settings::Any = (; start = 1.5)
        "Level"
        @param level::String = "low"
        "Unit"
        @param unit::String = "a"
        @options(unit) = option_domain(level == "low" ? ["a", "b"] : ["a"])
        "Limited"
        @param limited::Bool = true
        "Limit"
        @param limit::Float64 = Float64(settings.start)
        @options(limit) = number_domain(0.0, 10.0)
        @relevant(limit) = limited == true
        "Profile"
        @get profile() = h.p("profile:", level, ":", unit, ":", limited, ":", limit; class="result")
        @get index() = semantic_app(__self__; presentation=:tabs,
            select=entry -> entry.name !== :index)
    end

    # Two mounted apps on one page, each with an input `rate` and the tabs
    # `result` and `other`, computed in the browser so a static export follows.
    const TWICE_JS = """
    export function twice(rate) { return { total: 2 * rate }; }
    export const INPUTS = [{ name: "rate", type: "Float64" }];
    """
    const TRIPLE_JS = """
    export function triple(rate) { return { total: 3 * rate }; }
    export const INPUTS = [{ name: "rate", type: "Float64" }];
    """
    const TWO_TABS = entry -> entry.name in (:result, :other)
    @htmx struct TwoAppsFirst
        "Rate of the first picture"
        @param rate::Float64 = 3.0
        @options(rate) = number_domain(0, 40; step=1)
        fit = (; total=2 * rate)
        @browser(fit) = browser_module(; source=TWICE_JS, entry=:twice)
        @get index() = semantic_app(__self__; presentation=:tabs, select=TWO_TABS)
        "Twice"
        @get result() = with_caption("Double", h.p(h.strong(bound(fit.total; digits=1); data_result="first")))
        "Also twice"
        @get other() = h.p(h.strong(bound(fit.total; digits=1); data_other="first"))
    end
    @htmx struct TwoAppsSecond
        "Rate of the second picture"
        @param rate::Float64 = 10.0
        @options(rate) = number_domain(0, 40; step=1)
        fit = (; total=3 * rate)
        @browser(fit) = browser_module(; source=TRIPLE_JS, entry=:triple)
        "Triple"
        @get result() = with_caption("Triple", h.p(h.strong(bound(fit.total; digits=1); data_result="second")))
        "Also triple"
        @get other() = h.p(h.strong(bound(fit.total; digits=1); data_other="second"))
    end
    @htmx struct TwoAppsPage
        @include first = TwoAppsFirst()
        @include second = TwoAppsSecond()
        __page__(content) = HTMXObjects.pico_page(content; title="Two apps", lang="en",
            assets=:vendor, runtime=:linked)
        @get index() = h.article(numbered(
            h.p("Before the first picture."),
            h.section(semantic_app(first; presentation=:tabs, select=TWO_TABS)),
            h.p("Between the pictures."),
            h.section(semantic_app(second; presentation=:tabs, select=TWO_TABS))))
        @get one() = h.section(semantic_app(first; presentation=:tabs, select=TWO_TABS))
        @get without() = h.div(
            h.section(semantic_app(first; presentation=:tabs, select=TWO_TABS, url_state=false)),
            h.section(semantic_app(second; presentation=:tabs, select=TWO_TABS)))
    end

    # The sidebar form, and one tab's content, of a rendered page.
    sidebar_of(html) = match(r"<form id=\"htmxo-semantic-context-[^\"]*\" class=\"htmxo-semantic-context htmxo-semantic-sidebar\".*?</form>"s, html).match
    tab_of(html, name) = match(Regex("<div class=\"htmxo-semantic-tab\" data-operation=\"$(name)\".*?(?=<div id=\"[^\"]*-tabs-tab-|</main>|\$)", "s"), html).match
    # The attributes of the first `<tag …>` whose opening tag matches `pattern`.
    function tag_attrs(html, pattern)
        m = match(pattern, html)
        m === nothing && return nothing
        Dict(a.captures[1] => replace(a.captures[2], "&amp;" => "&", "&quot;" => "\"")
             for a in eachmatch(r" ([\w-]+)=\"([^\"]*)\"", m.match))
    end
    result_text(response) = replace(String(response.body), r"<[^>]*>" => "")
end

@testitem "an unavailable generated choice returns to its current default" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects

    route!(CriterionPage(); operation_policy=:blocking)
    page(url) = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    html = page("/?tab=responding&output=pk&response_quantity=cmax")
    region = tag_attrs(tab_of(html, "responding"), r"<div class=\"htmxo-semantic-controls\"[^>]*>")
    refreshed = page(region["hx-get"] * "&output=pbmc&response_quantity=cmax")
    expected = "<input type=\"radio\" name=\"response_quantity\" value=\"min_change\" checked=\"true\" data-htmxo-follows=\"\">"
    @test contains(refreshed, expected)
    @test !contains(refreshed, "value=\"cmax\"")

    # An address opened after its choices changed recovers in the same way.
    recovered = page("/?tab=responding&output=pbmc&response_quantity=cmax")
    @test contains(recovered, expected)
    @test !contains(recovered, "name=\"response_quantity\" value=\"cmax\"")
    load = tag_attrs(recovered, r"<div hx-get=\"/responding[^\"]*\" hx-trigger=\"load\"[^>]*>")
    @test load !== nothing
    if load !== nothing
        @test load["hx-get"] == "/responding?output=pbmc"
        @test result_text(dispatch(:GET, load["hx-get"]; headers=["HX-Request" => "true"])) ==
              "responding:pbmc:min_change:below:-30.0"
    end

    # Still offered means still the reader's choice, including a nondefault.
    kept = page(region["hx-get"] * "&output=pbmc&response_quantity=auc")
    @test contains(kept, "<input type=\"radio\" name=\"response_quantity\" value=\"auc\" checked=\"true\">")
    # Recovery belongs to the generated form; execution still rejects stale inputs.
    @test contains(page("/responding?output=pbmc&response_quantity=cmax"),
                   "Invalid value for parameter response_quantity")
end

@testitem "@relevant reads a @param's default where it does not apply" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects

    route!(SimPage(); operation_policy=:blocking)
    get(url) = result_text(dispatch(:GET, url; headers=["HX-Request" => "true"]))
    # Submitted, but the typical subject has no subjects to count.
    @test get("/timecourse?basis=typical&subjects=7") == "timecourse:one/typical/100/false:60.0:value"
    @test get("/timecourse?basis=cohort&subjects=7") == "timecourse:one/cohort/7/false:60.0:value"
    # A checked box submits "true"; it applies only to the typical subject.
    @test get("/timecourse?basis=typical&male=true") == "timecourse:one/typical/100/true:60.0:value"
    @test get("/timecourse?basis=cohort&male=true") == "timecourse:one/cohort/100/false:60.0:value"
    # A condition on a computed property.
    @test get("/dose_response?fit=one&output=b") == "dose_response:one/typical/100/false:5, 10:a"
    @test get("/dose_response?fit=two&output=b") == "dose_response:two/typical/100/false:5, 10:b"

    # The condition is a property, and the parameter reads it.
    @test HTMXObjects._param_relevance(SimPage) ==
          (subjects=:(basis != "typical"), male=:(basis == "typical"), output=:(length(outputs) > 1))
    @test :__relevant_subjects__ in property_descriptor(SimPage, :subjects).dependencies
    # Reflection still reads the parameter's type, default and doc.
    @test HTMXObjects._reflect_local_param(SimPage, :subjects) ==
          (type=Int, required=false, default=100, doc="Subjects")
    @test HTMXObjects._reflect_local_param(SimPage, :output) ==
          (type=String, required=false, default="a", doc="Output")

    # refused: the value a @relevant parameter takes where it does not apply is its default.
    no_default = :(@htmx struct RelevantNoDefault
        @param basis::String = "typical"
        @param subjects::Int
        @relevant(subjects) = basis != "typical"
    end)
    @test_throws "no default" macroexpand(@__MODULE__, no_default)
    # refused: a @relevant condition belongs to a @param of the same struct.
    unknown = :(@htmx struct RelevantUnknown
        @param basis::String = "typical"
        @relevant(subjects) = basis != "typical"
    end)
    @test_throws "names no `@param`" macroexpand(@__MODULE__, unknown)
    # refused: a delegated parameter is extracted, and so gated, by the struct it delegates to.
    delegated = :(@htmx struct RelevantDelegated
        @param (; basis) = __parent__
        @relevant(basis) = true
    end)
    @test_throws "delegates" macroexpand(@__MODULE__, delegated)
end

@testitem "a @relevant condition of inputs is evaluated in the browser" tags=[:unit, :semantic] begin
    using HTMXObjects

    names = Set([:basis, :subjects, :male, :kind])
    client(ex) = HTMXObjects._client_relevance(ex, names)
    @test client(:(basis != "typical")) ==
          Dict("field" => "basis", "op" => "neq", "value" => "typical", "numeric" => false)
    @test client(:(subjects > 1)) ==
          Dict("field" => "subjects", "op" => "gt", "value" => "1", "numeric" => true)
    # The input on the right is compared from the left.
    @test client(:(1 < subjects)) ==
          Dict("field" => "subjects", "op" => "gt", "value" => "1", "numeric" => true)
    @test client(:male) == Dict("field" => "male", "op" => "eq", "value" => "true")
    @test client(:(kind == :a)) ==
          Dict("field" => "kind", "op" => "eq", "value" => "a", "numeric" => false)
    @test client(:(basis in ("cohort", "covariates"))) == Dict("field" => "basis", "op" => "in",
        "values" => ["cohort", "covariates"], "numeric" => false)
    @test client(:(basis ∉ ["cohort"]))["not"]["op"] == "in"
    both = client(:(basis != "typical" && !male))
    @test both["all"][1]["field"] == "basis"
    @test both["all"][2] == Dict("not" => Dict("field" => "male", "op" => "eq", "value" => "true"))
    @test haskey(client(:(male || subjects >= 2)), "any")
    # Anything else is evaluated on the server.
    @test client(:(length(outputs) > 1)) === nothing
    @test client(:(basis == other)) === nothing
    @test client(:(outputs == "a")) === nothing
    @test client(:(basis != "typical" && length(outputs) > 1)) === nothing
end

@testitem "presentation=:tabs puts shared inputs in a sidebar and each operation in a tab" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP

    route!(SimPage(); operation_policy=:blocking)
    page(url="/") = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    html = page()
    sidebar = sidebar_of(html)
    names_in(s) = Set(m.captures[1] for m in eachmatch(r" name=\"(\w+)\"", s))
    # What several operations read is in the sidebar; what none reads is no
    # control (a mutation's form carries its value, as a stacked one does).
    @test names_in(sidebar) == Set(["fit", "basis", "subjects", "male", "doses", "output"])
    @test count("name=\"unused\"", html) == 1
    @test contains(tab_of(html, "upload"), "<input type=\"hidden\" name=\"unused\" value=\"0\">")
    # What one operation reads is in its tab, with its own arguments.
    @test names_in(tab_of(html, "timecourse")) == Set(["dose", "scale"])
    @test names_in(tab_of(html, "fraction")) == Set(["threshold"])
    @test !contains(tab_of(html, "dose_response"), "<form")
    # A mutation keeps its form and button, sent with the sidebar.
    upload = tab_of(html, "upload")
    @test contains(upload, "<form hx-post=\"/upload\"")
    @test contains(upload, "hx-include=\"#htmxo-semantic-context-")
    @test contains(upload, "<button")
    @test names_in(upload) ⊇ Set(["name"])
    @test !any(name -> contains(upload, "name=\"$(name)\""), ("fit", "basis", "subjects"))
    # Labels come from the parameters' docstrings; few options are radios.
    @test contains(sidebar, "<legend>Prediction basis</legend>")
    @test contains(sidebar, "<input type=\"radio\" name=\"basis\" value=\"typical\" checked=\"true\">")
    # The sidebar applies a change at once, so its `Bool` is a switch.
    @test contains(sidebar, "<input type=\"checkbox\" name=\"male\" role=\"switch\" value=\"true\">")

    # An input that does not apply starts hidden; its condition rides along
    # for the browser, or, when the browser cannot evaluate it, the control
    # re-renders when the input it reads changes.
    subjects = tag_attrs(sidebar, r"<div class=\"htmxo-relevant\" data-htmxo-relevant=\"subjects\"[^>]*>")
    @test haskey(subjects, "hidden")
    @test subjects["data-show-when"] == "{\"field\":\"basis\",\"numeric\":false,\"op\":\"neq\",\"value\":\"typical\"}"
    male = tag_attrs(sidebar, r"<div class=\"htmxo-relevant\" data-htmxo-relevant=\"male\"[^>]*>")
    @test !haskey(male, "hidden")
    output = tag_attrs(sidebar, r"<div class=\"htmxo-relevant\" data-htmxo-relevant=\"output\"[^>]*>")
    @test haskey(output, "hidden") && !haskey(output, "data-show-when")
    region = tag_attrs(sidebar, r"<div class=\"htmxo-semantic-context-control\"[^>]*>")
    @test region["data-htmxo-depends"] == "fit"
    @test contains(page("/?basis=cohort"), r"data-htmxo-relevant=\"subjects\" data-show-when")

    # Each read's result follows its inputs: its address, the forms it is
    # sent, and the inputs it reads.
    result(name) = tag_attrs(html, Regex("<div id=\"[^\"]*-get-$(replace(name, "_" => "-"))-result\"[^>]*>"))
    timecourse = result("timecourse")
    @test timecourse["data-htmxo-follow"] == "/timecourse"
    @test split(timecourse["data-htmxo-inputs"]) ==
          ["#" * tag_attrs(sidebar, r"<form[^>]*>")["id"], "#" * timecourse["id"] * "-inputs"]
    @test timecourse["data-htmxo-reads"] == "basis dose fit male scale subjects"
    @test result("dose_response")["data-htmxo-reads"] == "basis doses fit male output subjects"
    @test result("fraction")["data-htmxo-reads"] == "basis doses fit male output subjects threshold"
    @test haskey(timecourse, "data-htmxo-live") && timecourse["hx-sync"] == "this:replace"
    # The open tab's result starts with the page, asked for with the values
    # the page shows, but not an input that does not apply.
    first_load = tag_attrs(html, r"<div hx-get=\"/timecourse[^\"]*\" hx-trigger=\"load\"[^>]*>")
    @test HTTP.URI(first_load["hx-get"]).path == "/timecourse"
    @test Dict(HTTP.URIs.queryparams(HTTP.URI(first_load["hx-get"]))) == Dict("fit" => "one",
        "basis" => "typical", "male" => "false", "doses" => "5, 10", "dose" => "60.0",
        "scale" => "value")
    @test count("hx-trigger=\"load\"", html) == 1

    # The page address names the open tab; `active` names it otherwise.
    @test count("hx-trigger=\"load\"", page("/?tab=fraction")) == 1
    @test contains(page("/?tab=fraction"), r"<div hx-get=\"/fraction\?")
    @test contains(page("/?tab=fraction"), r"class=\"contrast\" data-panel=\"tab-3\" data-tab-name=\"fraction\"")
    app = SimPage()
    @test contains(repr("text/html", semantic_app(app; presentation=:tabs, active=:dose_response,
        select=entry -> entry.name !== :index)), r"<div hx-get=\"/dose_response\?")

    # `shared` chooses the sidebar; each tab then shows what it reads of the rest.
    chosen = repr("text/html", semantic_app(app; presentation=:tabs, shared=[:fit, :basis],
        select=entry -> entry.name !== :index))
    @test names_in(sidebar_of(chosen)) == Set(["fit", "basis"])
    @test names_in(tab_of(chosen, "timecourse")) == Set(["subjects", "male", "dose", "scale"])
    @test names_in(tab_of(chosen, "dose_response")) == Set(["subjects", "male", "doses", "output"])

    # refused: a sidebar of inputs no operation takes would offer nothing to change.
    @test_throws "no operation of the surface takes" semantic_app(app; presentation=:tabs,
        shared=[:nope], select=entry -> entry.name !== :index)
    # refused: compact actions and a shared result are the stacked surface's.
    @test_throws "presentation must be :stacked or :tabs" semantic_app(app; presentation=:cards)
    @test_throws "compact=true is a :stacked option" semantic_app(app; presentation=:tabs, compact=true)
    @test_throws "shared= chooses the sidebar" semantic_app(app; shared=[:fit])
end

@testitem "a tabs page re-renders a control the way the page showed it" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects

    route!(SimPage(); operation_policy=:blocking)
    html = String(dispatch(:GET, "/"; headers=["HX-Request" => "true"]).body)
    region = tag_attrs(sidebar_of(html), r"<div class=\"htmxo-semantic-context-control\"[^>]*>")
    refresh(values) = String(dispatch(:GET, region["hx-get"] * "&" *
        join(["$k=$v" for (k, v) in values], "&"); headers=["HX-Request" => "true"]).body)
    # The output applies once the fit predicts two; the refresh renders the
    # sidebar's text control, not a hidden input.
    one = refresh(["fit" => "one", "output" => "a"])
    @test contains(one, "data-htmxo-relevant=\"output\" hidden=\"true\"")
    two = refresh(["fit" => "two", "output" => "b"])
    @test contains(two, "<div class=\"htmxo-relevant\" data-htmxo-relevant=\"output\">")
    @test contains(two, "<label>Output<textarea name=\"output\"")
    @test contains(two, ">b</textarea>")
    @test tag_attrs(two, r"<div class=\"htmxo-semantic-context-control\"[^>]*>") == region
end

@testitem "semantic_control renders one input of an app its own way" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects

    HTMXObjects.semantic_control(::SimPage, ::Val{:dose}, c) =
        ninput((; dose=c.value); label=c.label * " per day", min=0, step="any")
    HTMXObjects.semantic_control(::SimPage, ::Val{:subjects}, c) =
        ninput((; subjects=c.value); label=c.label, min=1, step=1)
    HTMXObjects.semantic_control(::SimPage, ::Val{:threshold}, c) =
        ninput((; threshold=c.value); label="Threshold (%)", max=0, step="any")
    try
        route!(SimPage(); operation_policy=:blocking)
        html = String(dispatch(:GET, "/"; headers=["HX-Request" => "true"]).body)
        @test contains(tab_of(html, "timecourse"), "<label>Dose (mg) per day<input")
        @test contains(tab_of(html, "timecourse"), "min=\"0\"")
        @test contains(tab_of(html, "fraction"), "<label>Threshold (%)<input")
        # A @relevant input keeps its condition around the app's control.
        @test contains(sidebar_of(html), r"data-htmxo-relevant=\"subjects\" hidden=\"true\"[^>]*><label>Subjects<input[^>]*min=\"1\""s)
        # The stacked surface and a plain operation form use it too.
        stacked = repr("text/html", semantic_app(SimPage(); select=entry -> entry.name === :fraction))
        @test contains(stacked, "<label>Threshold (%)<input")
        @test contains(repr("text/html", operation_form(SimPage(), :fraction)), "<label>Threshold (%)<input")
    finally
        for name in (:dose, :subjects, :threshold)
            Base.delete_method(which(HTMXObjects.semantic_control, (SimPage, Val{name}, Any)))
        end
    end
end

@testitem "a tabs page's results follow their inputs in a browser" setup=[SemanticPageFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        empty!(UPLOADS)
        route!(SimPage(); operation_policy=:blocking)
        assets = Dict("/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String))
        receipt = Channel{String}(1)
        counts = Dict{String,Int}()
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) {
              if (Date.now() > end) throw new Error('timeout: ' + label);
              await sleep(25);
            }
          }
          const counts = async () => (await fetch('/counts')).json();
          const shown = name => document.querySelector('[id$="-get-' + name.replace('_', '-') + '-result"]').textContent;
          const relevant = name => !document.querySelector('[data-htmxo-relevant="' + name + '"]').hidden;
          const tab = name => document.querySelector('a[data-tab-name="' + name + '"]').click();
          function choose(name, value) {
            const input = document.querySelector('input[name="' + name + '"][value="' + value + '"]');
            input.click();
          }
          function type(name, value) {
            const input = document.querySelector('[name="' + name + '"]');
            input.value = value;
            input.dispatchEvent(new Event('change', {bubbles: true}));
          }
          async function expect(route, n, label) {
            const c = await counts();
            if ((c[route] || 0) !== n) throw new Error(label + ': ' + route + ' asked ' + (c[route] || 0) + ' times, expected ' + n);
          }
          try {
            // The open tab's result came with the page.
            await until(() => shown('timecourse') === 'timecourse:one/typical/100/false:60.0:value', 'first');
            await expect('/timecourse', 1, 'first');
            if (relevant('subjects') || !relevant('male') || relevant('output')) throw new Error('first relevance');
            // A sidebar input it reads: asked again, and the inputs that
            // apply now show.
            choose('basis', 'cohort');
            await until(() => shown('timecourse') === 'timecourse:one/cohort/100/false:60.0:value', 'cohort');
            if (!relevant('subjects') || relevant('male')) throw new Error('cohort relevance');
            type('subjects', '7');
            await until(() => shown('timecourse') === 'timecourse:one/cohort/7/false:60.0:value', 'subjects');
            await expect('/timecourse', 3, 'subjects');
            // A tab opened for the first time asks for its result.
            tab('dose_response');
            await until(() => shown('dose_response') === 'dose_response:one/cohort/7/false:5, 10:a', 'dose_response');
            await expect('/dose_response', 1, 'dose_response');
            // Back to a tab whose inputs did not change: nothing is asked.
            tab('timecourse');
            await sleep(700);
            await expect('/timecourse', 3, 'unchanged tab');
            // An input that stops applying is not sent, and changing it then asks nothing.
            choose('basis', 'typical');
            await until(() => shown('timecourse') === 'timecourse:one/typical/100/false:60.0:value', 'typical');
            if (relevant('subjects')) throw new Error('typical relevance');
            type('subjects', '9');
            await sleep(700);
            await expect('/timecourse', 4, 'hidden input');
            // The tab's own input.
            choose('scale', 'change');
            await until(() => shown('timecourse') === 'timecourse:one/typical/100/false:60.0:change', 'scale');
            await expect('/timecourse', 5, 'scale');
            // dose_response reads basis, which changed while it was hidden,
            // and not scale.
            tab('dose_response');
            // This page disabled request feedback, including the early cue.
            if (document.querySelector('.htmxo-loading-status, [data-htmxo-follow][aria-busy]'))
              throw new Error('feedback=false ignored');
            await until(() => shown('dose_response') === 'dose_response:one/typical/100/false:5, 10:a', 'dose_response again');
            await expect('/dose_response', 2, 'dose_response again');
            tab('timecourse'); await sleep(500); tab('dose_response'); await sleep(700);
            await expect('/dose_response', 2, 'dose_response unchanged');
            await expect('/timecourse', 5, 'timecourse unchanged');
            // A condition the server evaluates: the output applies once the
            // fit predicts two.
            choose('fit', 'two');
            await until(() => relevant('output'), 'output');
            type('output', 'b');
            await until(() => shown('dose_response') === 'dose_response:two/typical/100/false:5, 10:b', 'output b');
            // A mutation: every other result is asked for again when shown.
            tab('upload');
            const form = document.querySelector('form[hx-post="/upload"]');
            form.querySelector('[name="name"]').value = 'third';
            form.requestSubmit();
            await until(() => document.querySelector('[id$="-post-upload-result"]').textContent === 'added:third', 'upload');
            const before = (await counts())['/dose_response'];
            tab('dose_response');
            await sleep(800);
            await fetch('/complete?status=passed&before=' + before);
          } catch (error) {
            await fetch('/complete?status=' + encodeURIComponent(String(error)));
          }
        }, {once: true});
        """))
        page = repr("text/html", htmx(Raw(String(dispatch(:GET, "/";
                headers=["HX-Request" => "true"]).body)), driver;
            assets="/test-assets", sse_version=nothing, ws_version=nothing,
            preload_version=nothing, pico_version=nothing,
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
            path == "/counts" && return HTTP.Response(200, ["Content-Type" => "application/json"],
                "{" * join(["\"$k\":$v" for (k, v) in counts], ",") * "}")
            if path == "/complete"
                isready(receipt) || put!(receipt, String(req.target))
                return HTTP.Response(204)
            end
            contains(req.target, "__htmxo_form") || (counts[path] = get(counts, path, 0) + 1)
            dispatch(req.method, req.target; headers=collect(req.headers),
                     body=HTMXObjects._request_body_bytes(req))
        end
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/`
                browser_log = joinpath(profile, "browser.log")
                process = run(pipeline(cmd; stdout=devnull, stderr=browser_log); wait=false)
                try
                    @test timedwait(() -> isready(receipt) || process_exited(process), 90; pollint=0.05) === :ok
                    outcome = isready(receipt) ? take!(receipt) : read(browser_log, String)
                    @test startswith(outcome, "/complete?status=passed")
                    before = parse(Int, match(r"before=(\d+)", outcome)[1])
                    # The upload cleared what the results were asked for, so
                    # showing dose_response asked again.
                    @test counts["/dose_response"] == before + 1
                    @test UPLOADS == ["third"]
                finally
                    process_exited(process) || kill(process)
                    wait(process)
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "a tabs page keeps its inputs in the page address" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP

    route!(SimPage(); operation_policy=:blocking)
    page(url="/") = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    form_attrs(html) = tag_attrs(html, r"<form[^>]*>")
    html = page()
    # Each form of inputs names those the address keeps and what each shows
    # when the address names nothing, as its control sends it.
    @test form_attrs(sidebar_of(html))["data-htmxo-address"] ==
          """{"basis":["typical"],"doses":["5, 10"],"fit":["one"],"male":["false"],"output":["a"],"subjects":["100"]}"""
    @test form_attrs(tab_of(html, "timecourse"))["data-htmxo-address"] ==
          """{"dose":["60.0"],"scale":["value"]}"""
    @test form_attrs(tab_of(html, "fraction"))["data-htmxo-address"] == """{"threshold":["-50.0"]}"""
    # A mutation's own inputs are not page state.
    @test !haskey(form_attrs(tab_of(html, "upload")), "data-htmxo-address")

    # The page shows the values its address names: the sidebar's, a tab's own
    # `@param`s and its arguments; the open tab's result starts with them.
    opened = page("/?basis=cohort&subjects=7&dose=30&scale=change&threshold=-30&tab=fraction")
    sidebar = sidebar_of(opened)
    # Submitted values must not become defaults when a request view also
    # carries the serializable input used by worker-bound parameters.
    @test form_attrs(sidebar)["data-htmxo-address"] ==
          form_attrs(sidebar_of(html))["data-htmxo-address"]
    @test form_attrs(tab_of(opened, "timecourse"))["data-htmxo-address"] ==
          form_attrs(tab_of(html, "timecourse"))["data-htmxo-address"]
    @test contains(sidebar, "<input type=\"radio\" name=\"basis\" value=\"cohort\" checked=\"true\">")
    @test contains(sidebar, r"<input[^>]* name=\"subjects\"[^>]* value=\"7\"")
    @test contains(tab_of(opened, "timecourse"), r"<input[^>]* name=\"dose\"[^>]* value=\"30\"")
    @test contains(tab_of(opened, "timecourse"),
                   "<input type=\"radio\" name=\"scale\" value=\"change\" checked=\"true\">")
    @test contains(tab_of(opened, "fraction"), r"<input[^>]* name=\"threshold\"[^>]* value=\"-30\"")
    first_load = tag_attrs(opened, r"<div hx-get=\"/fraction[^\"]*\" hx-trigger=\"load\"[^>]*>")
    query = Dict(HTTP.URIs.queryparams(HTTP.URI(first_load["hx-get"])))
    @test query["basis"] == "cohort" && query["subjects"] == "7" && query["threshold"] == "-30.0"
    @test result_text(dispatch(:GET, first_load["hx-get"]; headers=["HX-Request" => "true"])) ==
          "fraction:one/cohort/7/false:5, 10:a:-30.0"
    # A value the address does not name keeps the page's default.
    @test contains(tab_of(page("/?tab=fraction"), "fraction"),
                   r"<input[^>]* name=\"threshold\"[^>]* value=\"-50\"")
    # A float field shows the number as written, not `string`'s `10000.0`.
    @test contains(tab_of(page("/?tab=fraction&threshold=10000"), "fraction"),
                   r"<input[^>]* name=\"threshold\"[^>]* value=\"10000\"")

    # `values=` gives an input the value it shows without the address; the
    # address still wins over it.
    app = SimPage()
    valued = repr("text/html", semantic_app(app; presentation=:tabs,
        values=(; threshold=-40.0), select=entry -> entry.name !== :index))
    @test form_attrs(tab_of(valued, "fraction"))["data-htmxo-address"] == """{"threshold":["-40.0"]}"""

    # A default computed from other properties is the value it computes.
    computed = repr("text/html", semantic_app(FitsPage(); presentation=:tabs))
    @test form_attrs(sidebar_of(computed))["data-htmxo-address"] == """{"fit":["x"],"n":["3"]}"""

    # `url_state=false` leaves the address to the tab.
    off = repr("text/html", semantic_app(app; presentation=:tabs, url_state=false,
        select=entry -> entry.name !== :index))
    @test !contains(off, "data-htmxo-address")
    # refused: the stacked surface has no page address to keep.
    @test_throws "url_state= keeps the inputs of presentation=:tabs" semantic_app(app; url_state=true)
    @test_throws "url_state must be true or false" semantic_app(app; presentation=:tabs, url_state=1,
        select=entry -> entry.name !== :index)
end

@testitem "a numbered article with two sidebar apps leaves the main landmark to the page shell" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects
    route!(TwoAppsPage(); operation_policy=:blocking)
    static = StaticExport(; controls=:disable, runtime=:linked, audience=:public)
    html = String(HTMXObjects._response_bytes(dispatch(:GET, "/"; static)))
    @test count(r"<main\b", html) == 1
    @test count(r"<div id=\"htmxo-semantic-page-[^\"]+-content\">", html) == 2
    @test count("class=\"tabset htmxo-app-layout\"", html) == 2
    @test [m[1] for m in eachmatch(r"htmxo-caption-number\">(Figure \d+):", html)] == ["Figure 1", "Figure 2"]

    response = dispatch(:GET, "/"; headers=["Accept" => "text/markdown"], report=true)
    report = String(HTMXObjects._response_bytes(response))
    @test occursin("Figure 1: Double", report)
    @test occursin("Figure 2: Triple", report)
end

@testitem "apps on one page keep their inputs and open tab under their own names in the page address" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP

    route!(TwoAppsPage(); operation_policy=:blocking)
    page(url) = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    # Each app's `rate` field, the tab each app opens on, its address name.
    rates(html) = [m.captures[1] for m in
                   eachmatch(r"<input[^>]* name=\"rate\"[^>]* value=\"([^\"]*)\"", html)]
    opened(html) = [m.captures[1] for m in
                    eachmatch(r"<a[^>]* class=\"contrast\"[^>]* data-tab-name=\"([^\"]*)\"", html)]
    scopes(html) = unique(m.captures[1] for m in eachmatch(r" data-htmxo-url-scope=\"([^\"]*)\"", html))
    shown(html, name) = [m.captures[1] for m in
                         eachmatch(Regex("<strong data-$(name)=\"[a-z]+\"><span[^>]*>([^<]*)<"), html)]

    # Each app's form of inputs and its tab bar carry the app's address name,
    # its mount path with dots; the browser uses it once the page shows apps of
    # more than one name.
    html = page("/")
    @test scopes(html) == ["first", "second"]
    form = tag_attrs(html, r"<form[^>]* data-htmxo-address=[^>]*>")
    @test form["data-htmxo-url-scope"] == "first"
    tabs = tag_attrs(html, r"<div[^>]* data-tab-param=[^>]*>")
    @test tabs["data-tab-param"] == "tab" && tabs["data-htmxo-url-scope"] == "first"
    @test rates(html) == ["3", "10"] && opened(html) == ["result", "result"]

    # The server reads an app's own name first: its field, its result and its
    # open tab.
    both = page("/?first.rate=5&second.rate=9&first.tab=other")
    @test rates(both) == ["5", "9"]
    @test opened(both) == ["other", "result"]
    @test shown(both, "other")[1] == "10.0" && shown(both, "result")[2] == "27.0"
    # A link written before the apps were told apart names them plainly, and
    # every app reads it as before; the app's own name wins over it.
    @test rates(page("/?rate=9")) == ["9", "9"]
    @test opened(page("/?tab=other")) == ["other", "other"]
    @test rates(page("/?first.rate=5&rate=9")) == ["5", "9"]
    @test opened(page("/?tab=other&second.tab=result")) == ["other", "result"]
    # Its own name with no value: the app shows its default, not the plain value.
    @test rates(page("/?first.rate=&rate=9")) == ["3", "9"]

    # A page of one app, and the app's own page, read the plain names, and the
    # app's own name too.
    @test scopes(page("/one")) == ["first"]
    @test rates(page("/one?rate=7")) == ["7"]
    @test rates(page("/first/?rate=7")) == ["7"] && rates(page("/first/?first.rate=8")) == ["8"]

    # `url_state=false` keeps only the tab, also under the app's name.
    off = page("/without?first.tab=other&first.rate=5")
    @test opened(off) == ["other", "result"]
    @test scopes(off) == ["first", "second"]
    @test !contains(match(r"<section>.*?</section>"s, off).match, "data-htmxo-address")

    # `tabset(…; url_scope)` names the app a tabset belongs to; a tabset that
    # passes none renders and is named as before.
    plain = repr("text/html", tabset("A" => "a", "B" => "b"))
    scoped = repr("text/html", tabset("A" => "a", "B" => "b"; url_scope="first"))
    @test !contains(plain, "data-htmxo-url-scope")
    @test contains(scoped, " data-htmxo-url-scope=\"first\"")
    @test tag_attrs(plain, r"<div[^>]*>")["id"] != tag_attrs(scoped, r"<div[^>]*>")["id"]
    @test !contains(repr("text/html", tabset("A" => "a"; url_param=nothing, url_scope="first")),
                    "data-htmxo-url-scope")
end

@testitem "a default computed from other inputs shows its value and follows them" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP

    route!(CriterionPage(); operation_policy=:blocking)
    page(url) = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    result(url) = result_text(dispatch(:GET, url; headers=["HX-Request" => "true"]))
    fields(html) = [m.match for m in
        eachmatch(r"<input[^>]*name=\"(response_quantity|direction|threshold)\"[^>]*>", html)]
    html = page("/?tab=responding")
    tab = tab_of(html, "responding")
    # Each control shows the value its default computes, never the default's
    # source text, which a number field sent back as `threshold=criterion.threshold`
    # (snag computed-param-d-28e49790).
    @test !contains(html, "criterion.")
    @test contains(tab, r"<input name=\"threshold\" type=\"number\" value=\"-50\"[^>]* data-htmxo-follows=\"\">")
    @test contains(tab, "<input type=\"radio\" name=\"response_quantity\" value=\"cmin\" checked=\"true\" data-htmxo-follows=\"\">")
    @test contains(tab, "<input type=\"radio\" name=\"direction\" value=\"above\" checked=\"true\" data-htmxo-follows=\"\">")
    # Every field of an input the reader has not set is marked, and no hidden
    # input carries its value: the server computes it for the inputs sent.
    @test length(fields(html)) == 6 && all(f -> contains(f, "data-htmxo-follows"), fields(html))
    @test !contains(html, r"<input type=\"hidden\" name=\"(response_quantity|direction|threshold)\"")
    first_load = tag_attrs(html, r"<div hx-get=\"/responding[^\"]*\" hx-trigger=\"load\"[^>]*>")
    @test first_load["hx-get"] == "/responding?output=pk"
    @test result(first_load["hx-get"]) == "responding:pk:cmin:above:-50.0"
    @test result("/responding?output=pbmc") == "responding:pbmc:min_change:below:-30.0"
    # The tab's controls are drawn again when the output changes, showing the
    # default computed for the output sent; a value the reader set stays.
    region = tag_attrs(tab, r"<div class=\"htmxo-semantic-controls\"[^>]*>")
    @test region["data-htmxo-depends"] == "output"
    pbmc = page(region["hx-get"] * "&output=pbmc")
    @test contains(pbmc, r"<input name=\"threshold\" type=\"number\" value=\"-30\"[^>]* data-htmxo-follows=\"\">")
    @test contains(pbmc, "<input type=\"radio\" name=\"direction\" value=\"below\" checked=\"true\" data-htmxo-follows=\"\">")
    set = page(region["hx-get"] * "&output=pbmc&threshold=-10&direction=above")
    @test contains(set, "<input name=\"threshold\" type=\"number\" value=\"-10\" step=\"any\">")
    @test contains(set, "<input type=\"radio\" name=\"direction\" value=\"above\" checked=\"true\">")
    @test contains(set, "<input type=\"radio\" name=\"response_quantity\" value=\"min_change\" checked=\"true\" data-htmxo-follows=\"\">")
    # The address keeps such an input once the reader sets it, whatever its
    # value: its default changes with the output.
    @test tag_attrs(tab, r"<form[^>]*>")["data-htmxo-address"] ==
          """{"direction":null,"response_quantity":null,"threshold":null}"""
    # A value the address names is the reader's: shown, sent, not following.
    named = tab_of(page("/?tab=responding&output=pbmc&threshold=-10"), "responding")
    @test contains(named, "<input name=\"threshold\" type=\"number\" value=\"-10\" step=\"any\">")
    @test contains(named, "<input type=\"radio\" name=\"direction\" value=\"below\" checked=\"true\" data-htmxo-follows=\"\">")
    # A default that reads no input follows too; its address default stays
    # the value it computes ("a tabs page keeps its inputs in the page address").
    @test contains(repr("text/html", semantic_app(FitsPage(); presentation=:tabs)),
                   "<input type=\"radio\" name=\"fit\" value=\"x\" checked=\"true\" data-htmxo-follows=\"\">")
end

@testitem "identifier defaults render their values and follow their inputs" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, JSON

    route!(IdentifierPage(); operation_policy=:blocking)
    page(url) = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    result(url) = result_text(dispatch(:GET, url; headers=["HX-Request" => "true"]))
    field(html, name) = tag_attrs(html, Regex("<input[^>]*name=\"$name\"[^>]*>"))
    html = page("/?tab=responding")
    tab = tab_of(html, "responding")
    @test !contains(html, "DEFAULT_TARGET")
    @test !contains(html, "DEFAULT_DIRECTION")
    @test field(tab, "target")["value"] == "-50"
    @test field(tab, "threshold")["value"] == "-25"
    @test contains(tab, r"<textarea[^>]*name=\"literal\"[^>]*>above</textarea>")
    @test !contains(tab, r"<textarea[^>]*name=\"literal\"[^>]*data-htmxo-follows")
    @test contains(tab, "name=\"direction\" value=\"below\" checked=\"true\"")
    first_load = tag_attrs(tab, r"<div hx-get=\"/responding[^\"]*\" hx-trigger=\"load\"[^>]*>")
    @test !contains(first_load["hx-get"], "DEFAULT_")
    @test result(first_load["hx-get"]) == "responding:-50.0:below:-25.0:above"

    # A bare property reference follows the changed input on a control refresh.
    region = tag_attrs(tab, r"<div class=\"htmxo-semantic-controls\"[^>]*>")
    @test region["data-htmxo-depends"] == "base"
    refreshed = page(region["hx-get"] * "&base=-30")
    @test field(refreshed, "target")["value"] == "-50"
    @test field(refreshed, "threshold")["value"] == "-30"
    @test haskey(field(refreshed, "threshold"), "data-htmxo-follows")
    @test result("/responding?base=-30") == "responding:-50.0:below:-30.0:above"

    # Explicit request and form values win, including a literal Symbol default.
    named = page("/?tab=responding&base=-30&target=-10&threshold=-5&literal=below")
    @test field(named, "target")["value"] == "-10"
    @test field(named, "threshold")["value"] == "-5"
    @test field(named, "literal")["value"] == "below"
    @test !haskey(field(named, "target"), "data-htmxo-follows")
    @test result("/responding?base=-30&target=-10&threshold=-5&literal=below") ==
        "responding:-10.0:below:-5.0:below"
    form = repr("text/html", operation_form(IdentifierPage(), :responding;
        values=(; target=-12.0, threshold=-7.0)))
    @test contains(form, "name=\"target\" value=\"-12.0\"")
    @test contains(form, "name=\"threshold\" value=\"-7.0\"")
    @test contains(form, "type=\"hidden\" name=\"literal\" value=\"above\"")
    @test !contains(form, "DEFAULT_")

    # A constant's page-address default is its value; an input-dependent one
    # stays unset so returning to it continues to follow the other input.
    defaults = JSON.parse(tag_attrs(tab, r"<form[^>]*>")["data-htmxo-address"])
    @test defaults["target"] == ["-50.0"]
    @test defaults["threshold"] === nothing
    @test defaults["literal"] == ["above"]
end

@testitem "a default that reads no input is not drawn again for its @relevant condition or another input's @options" setup=[SemanticPageFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, JSON

    route!(ToggledPage(); operation_policy=:blocking)
    page(url) = String(dispatch(:GET, url; headers=["HX-Request" => "true"]).body)
    result(url) = result_text(dispatch(:GET, url; headers=["HX-Request" => "true"]))
    html = page("/")
    @test result("/profile") == "profile:low:a:true:1.5"
    # The server draws the controls again when `level` changes, which the
    # options of `unit` read. It does not when `limited` does: the default of
    # `limit` reads the fixed field `settings` only, and the browser evaluates
    # the condition (`data-show-when`).
    redrawn = [m.captures[1] for m in eachmatch(
        r"<div hx-get=\"[^\"]*__htmxo_controls=1[^\"]*\" hx-trigger=\"change\"[^>]*>\s*<label>[^<]*<(?:input|textarea) [^>]*name=\"([^\"]*)\"", html)]
    @test redrawn == ["level"]
    @test contains(html, r"<div class=\"htmxo-relevant\" data-htmxo-relevant=\"limit\" data-show-when=")
    # So the address default of `limit` is the value it computes, as for any
    # default that reads no input; `null` is for one that changes with others.
    defaults = Dict{String,Any}()
    for m in eachmatch(r"<form[^>]* data-htmxo-address=\"[^\"]*\"[^>]*>", html)
        merge!(defaults, JSON.parse(tag_attrs(m.match, r"<form[^>]*>")["data-htmxo-address"]))
    end
    @test defaults["limit"] == ["1.5"]
end

@testitem "a default computed from other inputs follows them in a browser" setup=[SemanticPageFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        route!(CriterionPage(); operation_policy=:blocking)
        assets = Dict("/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String))
        receipt = Channel{String}(1)
        asked = String[]
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) {
              if (Date.now() > end) throw new Error('timeout: ' + label + ' at ' + location.search +
                ' showing ' + shown());
              await sleep(25);
            }
          }
          const shown = () => document.querySelector('[id$="-get-responding-result"]').textContent;
          const address = () => Array.from(new URLSearchParams(location.search))
            .map(p => p.join('=')).sort().join('&');
          const checked = name => document.querySelector('input[name="' + name + '"]:checked').value;
          const field = name => document.querySelector('input[name="' + name + '"]');
          const choose = (name, value) => document.querySelector('input[name="' + name + '"][value="' + value + '"]').click();
          function type(name, value) {
            const input = field(name);
            input.value = value;
            input.dispatchEvent(new Event('input', {bubbles: true}));
            input.dispatchEvent(new Event('change', {bubbles: true}));
          }
          try {
            await until(() => shown() === 'responding:pk:cmin:above:-50.0', 'first');
            // The inputs the reader has not set follow the output's criterion.
            choose('output', 'pbmc');
            await until(() => shown() === 'responding:pbmc:min_change:below:-30.0', 'pbmc');
            await until(() => field('threshold').value === '-30' && checked('direction') === 'below' &&
                              checked('response_quantity') === 'min_change', 'pbmc controls');
            // The address keeps what the reader set, not what follows it.
            await until(() => address() === 'output=pbmc&tab=responding', 'pbmc address');
            // A value the reader sets stays when the output changes again.
            type('threshold', '-10');
            await until(() => shown() === 'responding:pbmc:min_change:below:-10.0', 'typed');
            choose('output', 'pk');
            await until(() => shown() === 'responding:pk:cmin:above:-10.0', 'pk');
            await until(() => checked('direction') === 'above' && field('threshold').value === '-10', 'pk controls');
            choose('direction', 'below');
            await until(() => shown() === 'responding:pk:cmin:below:-10.0', 'direction');
            choose('output', 'pbmc');
            await until(() => shown() === 'responding:pbmc:min_change:below:-10.0', 'pbmc again');
            await until(() => checked('response_quantity') === 'min_change', 'quantity follows');
            await until(() => address() === 'direction=below&output=pbmc&tab=responding&threshold=-10',
                        'final address');
            // An explicit choice that disappears returns to the new default,
            // then follows defaults again. A still offered choice stays explicit.
            choose('output', 'pk');
            await until(() => shown() === 'responding:pk:cmin:below:-10.0' &&
                              checked('response_quantity') === 'cmin' &&
                              document.querySelector('input[name="response_quantity"][value="cmax"]'),
                        'before stale choice');
            choose('response_quantity', 'cmax');
            await until(() => shown() === 'responding:pk:cmax:below:-10.0', 'maximum');
            choose('output', 'pbmc');
            await until(() => shown() === 'responding:pbmc:min_change:below:-10.0' &&
                              checked('response_quantity') === 'min_change', 'recovered quantity');
            await until(() => address() === 'direction=below&output=pbmc&tab=responding&threshold=-10',
                        'recovered address');
            choose('output', 'pk');
            await until(() => shown() === 'responding:pk:cmin:below:-10.0' &&
                              checked('response_quantity') === 'cmin', 'recovered default follows');
            choose('response_quantity', 'auc');
            await until(() => shown() === 'responding:pk:auc:below:-10.0', 'shared choice');
            choose('output', 'pbmc');
            await until(() => shown() === 'responding:pbmc:auc:below:-10.0' &&
                              checked('response_quantity') === 'auc', 'shared choice stays');
            await until(() => address() === 'direction=below&output=pbmc&response_quantity=auc&tab=responding&threshold=-10',
                        'explicit address');
            await fetch('/complete?status=passed&search=' + encodeURIComponent(address()));
          } catch (error) {
            await fetch('/complete?status=' + encodeURIComponent(String(error)));
          }
        }, {once: true});
        """))
        render(target) = repr("text/html", htmx(Raw(String(dispatch(:GET, target;
                headers=["HX-Request" => "true"]).body)), driver;
            assets="/test-assets", sse_version=nothing, ws_version=nothing,
            preload_version=nothing, pico_version=nothing,
            feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], render(req.target))
            haskey(assets, path) &&
                return HTTP.Response(200, ["Content-Type" => "application/javascript"], assets[path])
            path == "/favicon.ico" && return HTTP.Response(204)
            if path == "/complete"
                isready(receipt) || put!(receipt, String(req.target))
                return HTTP.Response(204)
            end
            path == "/responding" && push!(asked, String(req.target))
            # A domain refresh can take longer than the result debounce (cold
            # compilation or a remote dependency). Results must wait for it.
            occursin("__htmxo_form=", req.target) && sleep(0.65)
            dispatch(req.method, req.target; headers=collect(req.headers),
                     body=HTMXObjects._request_body_bytes(req))
        end
        try
            mktempdir() do profile
                url = "http://127.0.0.1:$port/?tab=responding"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile $url`
                browser_log = joinpath(profile, "browser.log")
                process = run(pipeline(cmd; stdout=devnull, stderr=browser_log); wait=false)
                try
                    @test timedwait(() -> isready(receipt) || process_exited(process), 90; pollint=0.05) === :ok
                    outcome = isready(receipt) ? take!(receipt) : read(browser_log, String)
                    @test startswith(outcome, "/complete?status=passed")
                    # The reader set the output, the threshold and the
                    # direction; the response quantity follows the output.
                    @test HTTP.URIs.unescapeuri(outcome) ==
                          "/complete?status=passed&search=direction=below&output=pbmc&response_quantity=auc&tab=responding&threshold=-10"
                    # No request sent the default's source text, and none sent
                    # an input before the reader set it.
                    @test !any(contains("criterion."), asked)
                    typed = findfirst(contains("threshold=-10"), asked)
                    @test typed !== nothing
                    @test !any(contains(r"[?&](threshold|direction|response_quantity)="), asked[1:typed-1])
                    @test any(url -> contains(url, "output=pk") && contains(url, "response_quantity=cmax"), asked)
                    @test !any(url -> !contains(url, "__htmxo_form=") &&
                        contains(url, "output=pbmc") && contains(url, "response_quantity=cmax"), asked)
                finally
                    process_exited(process) || kill(process)
                    wait(process)
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "a tabs page writes its inputs into the page address in a browser" setup=[SemanticPageFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        route!(SimPage(); operation_policy=:blocking)
        assets = Dict("/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String))
        receipt = Channel{String}(1)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) {
              if (Date.now() > end) throw new Error('timeout: ' + label + ' at ' + location.search);
              await sleep(25);
            }
          }
          const shown = name => document.querySelector('[id$="-get-' + name.replace('_', '-') + '-result"]').textContent;
          const relevant = name => !document.querySelector('[data-htmxo-relevant="' + name + '"]').hidden;
          const tab = name => document.querySelector('a[data-tab-name="' + name + '"]').click();
          const param = name => new URLSearchParams(location.search).get(name);
          const control = name => document.querySelector('[name="' + name + '"]');
          const choose = (name, value) => document.querySelector('input[name="' + name + '"][value="' + value + '"]').click();
          function type(name, value) {
            const input = control(name);
            input.value = value;
            input.dispatchEvent(new Event('change', {bubbles: true}));
          }
          try {
            const before = sessionStorage.getItem('htmxo-test-address');
            if (before !== null) {
              // Reloaded: the page shows what its address names.
              if (location.search !== before) throw new Error('reload changed the address: ' + location.search);
              await until(() => shown('fraction') === 'fraction:one/cohort/7/false:5, 10:a:-30.0', 'reloaded result');
              if (!document.querySelector('input[name="basis"][value="cohort"]').checked) throw new Error('reloaded basis');
              if (control('subjects').value !== '7' || !relevant('subjects')) throw new Error('reloaded subjects');
              // The field shows the number as the reader typed it, not `-30.0`.
              if (control('threshold').value !== '-30') throw new Error('reloaded threshold: ' + control('threshold').value);
              await fetch('/complete?status=passed&search=' + encodeURIComponent(location.search));
              return;
            }
            await until(() => shown('timecourse') === 'timecourse:one/typical/100/false:60.0:value', 'first');
            await sleep(300);
            if (location.search !== '') throw new Error('the first load wrote the address: ' + location.search);
            // A sidebar input, and one that applies once it is set.
            choose('basis', 'cohort');
            await until(() => param('basis') === 'cohort', 'basis');
            type('subjects', '7');
            await until(() => param('subjects') === '7', 'subjects');
            // The open tab stays in the address beside them; a tab's own input.
            tab('fraction');
            await until(() => param('tab') === 'fraction', 'tab');
            type('threshold', '-30');
            await until(() => param('threshold') === '-30', 'threshold');
            if (param('basis') !== 'cohort' || param('tab') !== 'fraction') throw new Error('kept: ' + location.search);
            // Back at its default, an input is left out.
            type('threshold', '-50.0');
            await until(() => param('threshold') === null, 'threshold default');
            // An input that stops applying is left out, a checkbox is written.
            choose('basis', 'typical');
            await until(() => param('basis') === null && param('subjects') === null, 'typical');
            control('male').click();
            await until(() => param('male') === 'true', 'male');
            control('male').click();
            await until(() => param('male') === null, 'male default');
            // A condition the server evaluates: the output leaves the address
            // once its re-rendered control is hidden.
            choose('fit', 'two');
            await until(() => relevant('output'), 'output applies');
            type('output', 'b');
            await until(() => param('output') === 'b' && param('fit') === 'two', 'output');
            choose('fit', 'one');
            await until(() => !relevant('output'), 'output hidden');
            await until(() => param('output') === null && param('fit') === null, 'output left out');
            // A value the reader set before comes back with its input.
            choose('basis', 'cohort');
            await until(() => param('subjects') === '7', 'subjects back');
            type('threshold', '-30');
            await until(() => param('threshold') === '-30', 'threshold again');
            if (location.search !== '?tab=fraction&basis=cohort&subjects=7&threshold=-30')
              throw new Error('address: ' + location.search);
            sessionStorage.setItem('htmxo-test-address', location.search);
            location.reload();
          } catch (error) {
            await fetch('/complete?status=' + encodeURIComponent(String(error)));
          }
        }, {once: true});
        """))
        render(target) = repr("text/html", htmx(Raw(String(dispatch(:GET, target;
                headers=["HX-Request" => "true"]).body)), driver;
            assets="/test-assets", sse_version=nothing, ws_version=nothing,
            preload_version=nothing, pico_version=nothing,
            feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], render(req.target))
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
                browser_log = joinpath(profile, "browser.log")
                process = run(pipeline(cmd; stdout=devnull, stderr=browser_log); wait=false)
                try
                    @test timedwait(() -> isready(receipt) || process_exited(process), 90; pollint=0.05) === :ok
                    outcome = isready(receipt) ? take!(receipt) : read(browser_log, String)
                    @test startswith(outcome, "/complete?status=passed")
                    @test HTTP.URIs.unescapeuri(outcome) ==
                          "/complete?status=passed&search=?tab=fraction&basis=cohort&subjects=7&threshold=-30"
                finally
                    process_exited(process) || kill(process)
                    wait(process)
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "apps on one page keep their own inputs and open tab in the page address in a browser" setup=[SemanticPageFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        route!(TwoAppsPage(); operation_policy=:blocking)
        vendorfiles()
        # One driver for the live page and its static export. Each step that
        # reopens the page stores where it is in sessionStorage.
        driver(live) = """
        <script>
        const LIVE = $(live);
        """ * raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
          async function until(check, label) {
            const end = Date.now() + 10000;
            while (!check()) {
              if (Date.now() > end) throw new Error('timeout: ' + label + ' at ' + location.search);
              await sleep(25);
            }
          }
          const fields = () => Array.from(document.querySelectorAll('input[name="rate"]:not([type="range"])'));
          const rates = () => fields().map(c => c.value).join(',');
          const text = s => (document.querySelector(s) || {}).textContent;
          const opened = () => Array.from(document.querySelectorAll('.tabset > nav a.contrast')).map(a => a.dataset.tabName).join(',');
          const params = () => Array.from(new URLSearchParams(location.search)).map(p => p.join('=')).sort().join('&');
          function type(i, value) {
            const c = fields()[i];
            c.value = value;
            c.dispatchEvent(new Event('input', {bubbles: true}));
            c.dispatchEvent(new Event('change', {bubbles: true}));
          }
          const tab = (i, name) => document.querySelectorAll('.tabset')[i].querySelector('a[data-tab-name="' + name + '"]').click();
          const step = sessionStorage.getItem('htmxo-test-step');
          try {
            if (document.querySelectorAll('main').length !== 1 ||
                document.querySelectorAll('main article .htmxo-semantic-page .tabset > aside').length !== 2)
              throw new Error('expected one main landmark containing both sidebar apps');
            if (step === null) {
              await until(() => text('[data-result=first]') === '6.0' && text('[data-result=second]') === '30.0', 'first');
              await sleep(300);
              if (location.search !== '') throw new Error('the first load wrote the address: ' + location.search);
              // Each app's input and tab under the app's own name.
              type(0, '5');
              await until(() => params() === 'first.rate=5', 'first rate');
              type(1, '9');
              await until(() => params() === 'first.rate=5&second.rate=9', 'second rate');
              await until(() => text('[data-result=first]') === '10.0' && text('[data-result=second]') === '27.0', 'results');
              tab(0, 'other');
              await until(() => params() === 'first.rate=5&first.tab=other&second.rate=9', 'first tab');
              sessionStorage.setItem('htmxo-test-step', 'reopened');
              location.reload();
            } else if (step === 'reopened') {
              // Reopened: each app as it was.
              await until(() => rates() === '5,9', 'reopened rates: ' + rates());
              await until(() => opened() === 'other,result', 'reopened tabs: ' + opened());
              await until(() => text('[data-other=first]') === '10.0' && text('[data-result=second]') === '27.0',
                          'reopened results');
              // The server renders a live page at the address; a static page is
              // the page at its defaults, which the browser sets.
              const rendered = fields().map(c => c.getAttribute('value')).join(',');
              if (rendered !== (LIVE ? '5,9' : '3,10')) throw new Error('rendered: ' + rendered);
              // A link written before the apps were told apart.
              sessionStorage.setItem('htmxo-test-step', 'old');
              location.search = '?rate=9&tab=other';
            } else if (step === 'old') {
              await until(() => rates() === '9,9' && opened() === 'other,other', 'old link: ' + rates() + ' ' + opened());
              // The next change writes every app under its own name.
              type(1, '4');
              await until(() => params() === 'first.rate=9&second.rate=4&tab=other', 'old link converted');
              tab(1, 'result');
              await until(() => params() === 'first.rate=9&first.tab=other&second.rate=4&second.tab=result',
                          'old tab converted');
              sessionStorage.removeItem('htmxo-test-step');
              await fetch('/complete?status=passed&search=' + encodeURIComponent(params()));
            }
          } catch (error) {
            sessionStorage.removeItem('htmxo-test-step');
            await fetch('/complete?status=' + encodeURIComponent(String(error)));
          }
        }, {once: true});
        </script>
        """
        function run_page(serve, url)
            receipt = Channel{String}(1)
            socket = listen(Sockets.localhost, 0)
            port = Int(getsockname(socket)[2])
            close(socket)
            server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
                path = HTTP.URI(req.target).path
                if path == "/complete"
                    isready(receipt) || put!(receipt, String(req.target))
                    return HTTP.Response(204)
                end
                path == "/favicon.ico" && return HTTP.Response(204)
                serve(req)
            end
            try
                mktempdir() do profile
                    cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile --window-size=1400,1600 http://127.0.0.1:$port$url`
                    browser_log = joinpath(profile, "browser.log")
                    process = run(pipeline(cmd; stdout=devnull, stderr=browser_log); wait=false)
                    try
                        timedwait(() -> isready(receipt) || process_exited(process), 90; pollint=0.05)
                        isready(receipt) ? HTTP.URIs.unescapeuri(take!(receipt)) : read(browser_log, String)
                    finally
                        process_exited(process) || kill(process)
                        wait(process)
                    end
                end
            finally
                close(server)
            end
        end
        expected = "/complete?status=passed&search=first.rate=9&first.tab=other&second.rate=4&second.tab=result"
        # A live page: the server renders each app at its own values.
        live = run_page("/") do req
            response = dispatch(req.method, req.target; headers=collect(req.headers),
                                body=HTMXObjects._request_body_bytes(req))
            HTTP.URI(req.target).path == "/" || return response
            HTTP.Response(200, ["Content-Type" => "text/html"],
                          replace(String(response.body), "</body>" => driver(true) * "</body>"))
        end
        @test live == expected
        # Its static export: the browser applies the address.
        mktempdir() do dir
            site = joinpath(dir, "site")
            export_site(site; pages=["/"])
            static = run_page("/index.html") do req
                path = HTTP.URIs.unescapeuri(HTTP.URI(req.target).path)
                file = joinpath(site, lstrip(path == "/" ? "/index.html" : path, '/'))
                isfile(file) || return HTTP.Response(404)
                body = read(file, String)
                endswith(file, "index.html") && (body = replace(body, "</body>" => driver(false) * "</body>"))
                type = endswith(file, ".js") ? "application/javascript" :
                       endswith(file, ".css") ? "text/css" : "text/html"
                HTTP.Response(200, ["Content-Type" => type], body)
            end
            @test static == expected
        end
    end
end

@testitem "a tabs page can fold its shared inputs above the tabs" setup=[SemanticPageFixtures, ChromeDump] tags=[:semantic, :browser] begin
    using HTMXObjects
    app = FitsPage()
    route!(app; operation_policy=:blocking)
    surface(; kw...) = semantic_app(app; presentation=:tabs, kw...)
    fold = (below=1100, label="Scenario and settings")
    page = surface(; sidebar_fold=fold)
    toggle_attrs(node) = tag_attrs(repr("text/html", node), r"<button [^>]*htmxo-sidebar-toggle[^>]*>")
    @test toggle_attrs(page)["aria-expanded"] == "false"
    @test toggle_attrs(surface(; sidebar_fold=merge(fold, (open=true,))))["aria-expanded"] == "true"
    @test !contains(repr("text/html", surface()), "htmxo-sidebar-toggle")
    @test !contains(repr("text/html", surface(; sidebar_fold=fold, shared=[])), "htmxo-sidebar-toggle")
    @test repr("text/markdown", page) == repr("text/markdown", surface())
    @test_throws "viewport width" surface(; sidebar_fold=merge(fold, (below=0,)))
    @test_throws "visible label" surface(; sidebar_fold=merge(fold, (label=" ",)))
    @test_throws "presentation=:tabs" semantic_app(app; sidebar_fold=fold)

    if get(ENV, "HTMXO_BROWSER_TESTS", "") == "1"
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        driver = h.script(Raw(raw"""
        window.addEventListener('load', () => {
            const layout = document.querySelector('.htmxo-app-layout');
            const nav = layout.querySelector('nav'), side = layout.querySelector('aside');
            const button = side.querySelector('button'), fields = document.getElementById(button.getAttribute('aria-controls'));
            const form = fields.querySelector('form'), result = layout.querySelector('.tab-panel');
            const width = () => Math.round(result.getBoundingClientRect().width);
            const full = Math.round(layout.getBoundingClientRect().width);
            const narrow = innerWidth < 1100;
            const shown = el => el.getClientRects().length > 0;
            let ok = shown(button) === narrow;
            if (narrow) {
                ok &&= side.nextElementSibling === nav && width() === full;
                ok &&= shown(form) === (button.getAttribute('aria-expanded') === 'true');
                const startedOpen = shown(form);
                button.click();
                ok &&= shown(form) !== startedOpen && width() === full;
                button.click();
                ok &&= shown(form) === startedOpen && form === fields.querySelector('form');
            } else {
                ok &&= nav.nextElementSibling === side && shown(form) && width() < full;
            }
            document.body.dataset.fold = String(ok);
        });
        """))
        mktempdir() do dir
            for (width, opened) in ((980, false), (1099, true), (1100, false), (1400, true))
                body = surface(; sidebar_fold=merge(fold, (open=opened,)))
                head = h.head(htmxo_utility_styles(), tabset_script(), driver)
                fixture = joinpath(dir, "page.html")
                write(fixture, repr("text/html", h.html(head, h.body(body))))
                dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-dev-shm-usage --window-size=$width,900 --dump-dom --user-data-dir=$dir/profile file://$fixture`)
                @test (width, opened, occursin("<body data-fold=\"true\">", dom)) == (width, opened, true)
            end
        end
    end
end

@testitem "a tabs page fits its content and its tab bar spans the sidebar and result" setup=[ChromeDump] tags=[:browser, :semantic] begin
    # A `presentation=:tabs` surface is one part of a page: between paragraphs
    # of an article, or under the page's title. It took the window's height as
    # its minimum, leaving the window's height less its content empty before
    # the next paragraph, and a page alone scrolled although its content fitted
    # (snag tabs-surface-wit-b2cf6818). An `app_layout` that is the page's
    # shell still fills the window, its sidebar's divider to the bottom.
    using HTMXObjects
    @htmx struct EmbeddedDose
        "Dose"
        @param dose::Float64 = 200.0
        @options(dose) = number_domain(50, 400; step=10, digits=0)
        "Clearance"
        @param clearance::Float64 = 10.0
        @options(clearance) = number_domain(5, 20; step=0.5, digits=1)
        "Exposure"
        @get exposure() = h.p("Exposure ", string(dose / clearance), ".")
    end
    driver = h.script(Raw(raw"""
        window.addEventListener('load', function() {
            const out = document.body.dataset;
            try {
                const layout = document.querySelector('.htmxo-app-layout'), box = layout.getBoundingClientRect();
                if (layout.closest('.htmxo-semantic-page') && innerWidth >= 768) {
                    const nav = layout.querySelector('[role=tablist]').getBoundingClientRect();
                    const side = layout.querySelector('aside').getBoundingClientRect();
                    const panel = layout.querySelector('[role=tabpanel]').getBoundingClientRect();
                    out.spans = String(Math.abs(nav.left - box.left) < 1 && Math.abs(nav.right - box.right) < 1);
                    out.columns = String(nav.bottom <= side.top && nav.bottom <= panel.top && side.right < panel.left);
                }
                // Where the sidebar's and the main column's content ends.
                const end = Math.max(...Array.from(layout.children).flatMap(column => Array.from(column.children))
                    .map(part => part.getBoundingClientRect().bottom));
                // No more below its content than a column's padding and its last
                // element's margin (1rem each): not the window less the content.
                out.fits = String(box.bottom - end <= 48);
                const after = document.getElementById('after');
                if (after) out.follows = String(after.getBoundingClientRect().top - end <= 64);
                out.scrolls = String(document.documentElement.scrollHeight > innerHeight);
                out.fills = String(Math.abs(box.height - innerHeight) <= 1);
                out.measured = [Math.round(box.height), Math.round(end - box.top), innerHeight].join(' ');
            } catch (error) {
                out.error = String(error);
            }
            out.done = '1';
        });
        """))
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        surface(; kws...) = semantic_app(EmbeddedDose(); presentation=:tabs,
            shared=[:dose, :clearance], url_state=false, kws...)
        pages = [
            "embedded" => h.main(; class="container")(h.article(
                h.p("Text before the picture."), surface(), h.p("Text after the picture."; id="after"))),
            "alone" => h.main(; class="container")(surface(; title="A dose picture")),
            "shell" => app_layout(nav_sidebar(["Table" => "/", "Gallery" => "/gallery"]),
                h.p("One paragraph.")),
        ]
        for (name, content) in pages, width in (1400, 980, 600)
            dom = mktempdir() do directory
                copy_vendorfiles(joinpath(directory, "vendor"); packages=(:pico,))
                fixture = joinpath(directory, "page.html")
                write(fixture, repr("text/html", htmx(content; assets="vendor",
                    pico_version=HTMXObjects._PICO_VERSION, htmx_version=nothing,
                    hyperscript_version=nothing, preload_version=nothing, extra_head=(driver,))))
                profile = joinpath(directory, "profile")
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=$width,1000 --virtual-time-budget=4000 --dump-dom --user-data-dir=$profile file://$fixture`)
            end
            # The driver's marks on <body>, so a failure names them, not the page.
            body = match(r"<body([^>]*)>", dom)
            marks = Dict(m[1] => m[2] for m in eachmatch(r"data-(\w+)=\"([^\"]*)\"",
                isnothing(body) ? "" : body[1]))
            # layout height, where its content ends, window height
            @info "tabs page height" name width measured = get(marks, "measured", nothing)
            @test get(marks, "done", nothing) == "1"
            @test get(marks, "error", nothing) === nothing
            if name == "shell"
                @test (name, width, get(marks, "fills", nothing)) == (name, width, "true")
                @test (name, width, get(marks, "scrolls", nothing)) == (name, width, "false")
            else
                if width >= 768
                    @test (name, width, get(marks, "spans", nothing)) == (name, width, "true")
                    @test (name, width, get(marks, "columns", nothing)) == (name, width, "true")
                end
                @test (name, width, get(marks, "fits", nothing)) == (name, width, "true")
                @test (name, width, get(marks, "fills", nothing)) == (name, width, "false")
                name == "embedded" && @test (name, width, get(marks, "follows", nothing)) == (name, width, "true")
                name == "alone" && @test (name, width, get(marks, "scrolls", nothing)) == (name, width, "false")
            end
        end
    end
end

@testitem "a tabs page bounds each result: result_height" tags=[:unit, :semantic] begin
    # A result taller than its bound scrolls inside itself instead of
    # lengthening the page: a 201-row table in a picture embedded in an
    # article made the page 15,072 px tall (snag keep-the-caesium-ac035f3b).
    using HTMXObjects
    @htmx struct BoundedRows
        "Rows"
        @param rows::Int = 3
        "Table"
        @get numbers() = render_table((; row = collect(1:rows)))
        "Note"
        @post note(; text::String = "") = h.p(text)
    end
    page(; kws...) = repr("text/html", semantic_app(BoundedRows(); presentation=:tabs,
        url_state=false, kws...))
    regions(html) = [m.match for m in eachmatch(
        r"<div [^>]*class=\"htmxo-semantic-operation-result\"[^>]*>", html)]
    # Every result carries its bound: the following read and the mutation's.
    window = regions(page())
    @test length(window) == 2
    @test all(r -> contains(r, "data-htmxo-result-height=\"window\"") && !contains(r, "style="), window)
    rem = regions(page(; result_height="32rem"))
    @test length(rem) == 2
    @test all(r -> contains(r, "data-htmxo-result-height=\"32rem\"") &&
                   contains(r, "style=\"--htmxo-result-height: 32rem\""), rem)
    @test contains(page(; result_height=" min(32rem, 80vh) "), "style=\"--htmxo-result-height: min(32rem, 80vh)\"")
    @test contains(page(; result_height="calc(100dvh - 4rem)"), "data-htmxo-result-height=\"calc(100dvh - 4rem)\"")
    # `nothing` keeps the results growing with the page, as before.
    unbounded = regions(page(; result_height=nothing))
    @test length(unbounded) == 2
    @test !any(r -> contains(r, "data-htmxo-result-height"), unbounded)
    # The length goes into a `style` attribute: only a length passes.
    for bad in ("32rem; color: red", "", "red", "32rem\" onclick=\"x", "url(x)", 512, :tall)
        @test_throws ArgumentError page(; result_height=bad)
    end
    @test_throws "CSS length such as \"32rem\"" page(; result_height="red")
    # A :tabs option, like the sidebar's.
    @test_throws "bounds the results of presentation=:tabs" repr("text/html",
        semantic_app(BoundedRows(); result_height="32rem"))
    @test contains(repr("text/html", semantic_app(BoundedRows())), "htmxo-semantic-operation-result")
    # The bound is CSS; the page runtime keeps a result that fits in the page.
    css = repr("text/html", HTMXObjects.htmxo_utility_styles())
    @test contains(css, "[data-htmxo-result-height] { --htmxo-frame-height: var(--htmxo-result-height, calc(100dvh - var(--htmxo-sticky-top, 0px))); max-height: var(--htmxo-frame-height); overflow: auto; }")
    @test contains(css, "[data-htmxo-result-height][data-htmxo-result-fits] { overflow: visible; }")
    @test contains(css, "[data-htmxo-result-height]:not([data-htmxo-result-fits]) > * { --htmxo-sticky-top: 0px; }")
    @test contains(css, ".table-wrap[data-htmxo-width=\"wide\"] { overflow: auto; max-height: calc(var(--htmxo-frame-height, 100vh - var(--htmxo-sticky-top, 0px)) - var(--htmxo-table-toolbar-h, 0px));")
    script = repr("text/html", semantic_follow_script())
    @test contains(script, "window.__htmxoResultBounds")
    @test contains(script, "data-htmxo-result-fits")
end

@testitem "a tabs page chooses result heights by tab name" tags=[:unit, :semantic] begin
    using HTMXObjects
    import HTMXObjects: to_markdown_string
    @htmx struct TabHeights
        @get figure() = h.p("Picture and facts")
        @get numbers() = render_table((; row=collect(1:3)))
        @post note(; text::String="") = h.p(text)
    end
    page(obj=TabHeights(); kws...) = semantic_app(obj; presentation=:tabs,
        url_state=false, kws...)
    results(obj=TabHeights(); kws...) = Dict(entry.tab => repr("text/html", entry.result)
        for entry in page(obj; layout=identity, kws...).operations)
    bounded(html, height) = contains(html, "data-htmxo-result-height=\"$height\"")
    unbounded(html) = !contains(html, "data-htmxo-result-height")

    heights = (figure=nothing, numbers="32rem", note="18rem")
    mixed = results(; result_height=heights)
    @test unbounded(mixed["figure"])
    @test bounded(mixed["numbers"], "32rem")
    @test bounded(mixed["note"], "18rem") # The action's result uses its own bound too.
    partial = results(; result_height=(figure=nothing,))
    @test unbounded(partial["figure"])
    @test bounded(partial["numbers"], "window")
    @test bounded(partial["note"], "window")
    @test results(; result_height=(;)) == results()
    @test results(; result_height=Dict{String,Any}()) == results()
    dictionary = Dict{Any,Any}(:figure => nothing, "numbers" => "32rem", :note => "18rem")
    original = copy(dictionary)
    @test results(; result_height=dictionary) == mixed
    @test dictionary == original
    @test bounded(results(; result_height=(figure=:window,))["figure"], "window")
    @test to_markdown_string(page(; result_height=heights)) == to_markdown_string(page())
    @test_throws "which is no tab" page(; result_height=(typo=nothing,))
    @test_throws "its tabs are" page(; result_height=Dict("typo" => "32rem"))
    @test_throws "more than once" page(; result_height=Dict(:figure => nothing, "figure" => "32rem"))
    @test_throws "CSS length" page(; result_height=(figure="red",))
    @test_throws "which is no tab" page(; select=entry -> entry.name == :figure,
        result_height=(numbers="32rem",))
    @test_throws "bounds the results" semantic_app(TabHeights(); result_height=heights)

    @htmx struct MountedTabHeights
        @include first = TabHeights()
        @include second = TabHeights()
    end
    # Duplicate operation names use generated verb/path names, just as active= does.
    obj = MountedTabHeights()
    names = page(obj; layout=identity).tab_names
    @test length(names) == length(unique(names)) == 6
    @test "figure" ∉ names
    selected = first(names)
    mounted = results(obj; result_height=Dict(selected => nothing), active=selected)
    @test unbounded(mounted[selected])
    @test all(bounded(mounted[name], "window") for name in names if name != selected)
    @test_throws "which is no tab" page(obj; result_height=(figure=nothing,))
end

@testitem "a tabs page's long result scrolls inside its bound in a browser" tags=[:browser, :semantic] begin
    # The caesium pictures' Table tab: three tables (201, 1 and 151 rows) of
    # one result beside a sidebar, which the original picture held in one
    # 32rem box with each header at its top (snag keep-the-caesium-ac035f3b).
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets, JSON
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        @htmx struct LongPicture
            "Rows"
            @param rows::Int = 201
            "Table"
            @get numbers() = h.div(
                render_table((; year = collect(1:rows), value = collect(0.5:1:rows)); id="trend"),
                render_table((; chosen = [1.0]); id="chosen"),
                render_table((; grid = collect(1:min(rows, 150)),
                    density = collect(0.25:1:min(rows, 150))); id="prior"))
            "Picture"
            @get picture() = h.p("Rows: ", string(rows); class="short")
            @get index() = semantic_app(__self__; presentation=:tabs, url_state=false,
                select=entry -> entry.name in (:numbers, :picture))
            @get rem() = semantic_app(__self__; presentation=:tabs, url_state=false,
                result_height="32rem", select=entry -> entry.name in (:numbers, :picture))
            @get unbounded() = semantic_app(__self__; presentation=:tabs, url_state=false,
                result_height=nothing, select=entry -> entry.name in (:numbers, :picture))
            @get mixed() = semantic_app(__self__; presentation=:tabs, url_state=false,
                result_height=(numbers="32rem", picture=nothing),
                select=entry -> entry.name in (:numbers, :picture))
        end
        route!(LongPicture(); operation_policy=:blocking)
        assets = Dict("/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String))
        receipts = Channel{String}(1)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
          async function until(check, label) {
            const end = Date.now() + 15000;
            while (!check()) {
              if (Date.now() > end) throw new Error('timeout: ' + label);
              await sleep(25);
            }
          }
          const region = name => document.querySelector('[id$="-get-' + name + '-result"]');
          // `render_table(…; id)` names the table's body.
          const rows = id => document.querySelectorAll('#' + id + ' > tr').length;
          const head = id => document.getElementById(id).closest('table').tHead;
          const tab = name => document.querySelector('a[data-tab-name="' + name + '"]').click();
          const out = {};
          try {
            const table = region('numbers');
            await until(() => rows('trend') === 201, 'trend rows');
            await until(() => rows('prior') === 150, 'prior rows');
            await sleep(400);
            const box = table.getBoundingClientRect();
            out.page = document.documentElement.scrollHeight;
            out.window = innerHeight;
            out.box = Math.round(box.height);
            out.overflow = getComputedStyle(table).overflowY;
            out.fits = table.hasAttribute('data-htmxo-result-fits');
            // The trend table's header at the box top once its rows scroll,
            // with no row showing above it.
            table.scrollTop = 2500;
            await sleep(200);
            const top = table.getBoundingClientRect().top;
            const trend = head('trend').getBoundingClientRect();
            out.headOffset = Math.round(trend.top - top);
            const hit = document.elementFromPoint(trend.left + 20, top + 2);
            out.topIsHead = !!(hit && hit.closest('thead') === head('trend'));
            // The last table's header at the box top too, further down.
            table.scrollTop = table.scrollHeight;
            await sleep(200);
            out.priorOffset = Math.round(head('prior').getBoundingClientRect().top -
                                         table.getBoundingClientRect().top);
            table.scrollTop = 0;
            // A short result stays in the page.
            tab('picture');
            const picture = region('picture');
            await until(() => picture.querySelector('.short'), 'picture');
            await sleep(400);
            out.shortFits = picture.hasAttribute('data-htmxo-result-fits');
            out.shortOverflow = getComputedStyle(picture).overflowY;
            out.pictureBound = picture.hasAttribute('data-htmxo-result-height');
            // The table shrinks below its bound: it leaves its box.
            const input = document.querySelector('input[name="rows"]');
            input.value = '5';
            input.dispatchEvent(new Event('change', {bubbles: true}));
            await until(() => picture.textContent.includes('Rows: 5'), 'picture rows');
            tab('numbers');
            await until(() => rows('trend') === 5, 'five rows');
            await sleep(400);
            out.shrunkFits = table.hasAttribute('data-htmxo-result-fits');
            out.shrunkOverflow = getComputedStyle(table).overflowY;
            out.status = 'passed';
          } catch (error) {
            out.status = String(error);
          }
          await fetch('/complete', {method: 'POST', body: JSON.stringify(out)});
        }, {once: true});
        """))
        function measured(path)
            page = repr("text/html", htmx(Raw(String(dispatch(:GET, path;
                    headers=["HX-Request" => "true"]).body)), driver;
                assets="/test-assets", sse_version=nothing, ws_version=nothing,
                preload_version=nothing, pico_version=nothing,
                feedback=false, compose=false, overlay=false))
            socket = listen(Sockets.localhost, 0)
            port = Int(getsockname(socket)[2])
            close(socket)
            server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
                target = HTTP.URI(req.target).path
                target == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], page)
                haskey(assets, target) &&
                    return HTTP.Response(200, ["Content-Type" => "application/javascript"], assets[target])
                target == "/favicon.ico" && return HTTP.Response(204)
                if target == "/complete"
                    isready(receipts) || put!(receipts, String(req.body))
                    return HTTP.Response(204)
                end
                dispatch(req.method, req.target; headers=collect(req.headers),
                         body=HTMXObjects._request_body_bytes(req))
            end
            try
                mktempdir() do profile
                    cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=1600,1100 --user-data-dir=$profile http://127.0.0.1:$port/`
                    log = joinpath(profile, "browser.log")
                    process = run(pipeline(cmd; stdout=devnull, stderr=log); wait=false)
                    try
                        @test timedwait(() -> isready(receipts) || process_exited(process), 90; pollint=0.05) === :ok
                        isready(receipts) ? JSON.parse(take!(receipts)) : Dict("status" => read(log, String))
                    finally
                        process_exited(process) || kill(process)
                        wait(process)
                    end
                end
            finally
                close(server)
            end
        end
        for (path, bound) in ("/" => :window, "/rem" => 512, "/unbounded" => nothing,
                             "/mixed" => 512)
            out = measured(path)
            @info "bounded tabs result" path out
            @test (path, get(out, "status", nothing)) == (path, "passed")
            get(out, "status", nothing) == "passed" || continue
            # A short result and a shrunk one stay in the page.
            @test (path, out["shortOverflow"]) == (path, "visible")
            @test (path, out["shrunkOverflow"]) == (path, "visible")
            if isnothing(bound)
                # Positive control: unbounded, the page is the tables' length.
                @test out["page"] > 3 * out["window"]
                @test out["overflow"] == "visible"
                continue
            end
            @test (path, out["overflow"], out["fits"]) == (path, "auto", false)
            @test (path, out["pictureBound"]) == (path, path != "/mixed")
            @test (path, out["shortFits"], out["shrunkFits"]) == (path, path != "/mixed", true)
            # The box is the bound: the window's height, or 32rem.
            @test (path, out["box"]) == (path, bound === :window ? out["window"] : bound)
            @test out["page"] < 2 * out["window"]
            # Each table's header sticks at the box top, nothing above it.
            @test (path, out["headOffset"], out["topIsHead"]) == (path, 0, true)
            @test (path, out["priorOffset"]) == (path, 0)
        end
    end
end
