using TestItemRunner

# Shared imports are evaluated independently inside every test item.
@testsnippet HTMXOTestImports begin
    using Random, HTMXObjects, HTTP, Tables
    import HTMXObjects: _convert_param
end

# A free loopback port for an item's test server. A hard-coded port collides
# with whatever else holds it — a long-running app or a concurrent suite on a
# shared host — and the item then errors with `bind: Address already in use`.
@testmodule HTMXOTestPorts begin
import Sockets
export free_port

function free_port()
    socket = Sockets.listen(Sockets.localhost, 0)
    port = Int(Sockets.getsockname(socket)[2])
    close(socket)
    port
end
end

# Route fixtures are evaluated once per TestItemRunner process and imported by
# each item. Test bodies remain independent while avoiding repeated macro work.
@testmodule HTMXOTestFixtures begin
using HTMXObjects
import HTTP

export TestApp, IndexApp, AllDefaultsApp, PostApp, WarmupSelectApp,
    WarmupPrecompileApp, WarmupLiveApp, WarmupOperationApp,
    _WARMUP_PRECOMPILE_CALLS, TypedApp,
    NothingDefaultApp, RecordApp, ParamApp, ParamBlockApp,
    ParamRequiredApp, ParamPostApp, MountSubRoutes, MountRootApp,
    AppDataApp, AppDataSingletonApp, PrefixDefaultApp, HeaderApp,
    TestUIHost, ProviderApp, SemanticApp, SemanticAutoApp, SemanticParamApp,
    SemanticRequiredParamApp, IndexedSemanticAutoApp,
    ZeroConfigSemanticApp, ZeroConfigSemanticChild, ZeroConfigSemanticHost,
    MountedSemanticOps, MountedSemanticRoot,
    PolicyApp, FreshPolicyApp, MediaRangeApp, SlowPolicyApp,
    SlowInstrumentedPolicyApp,
    SlowPagePolicyApp, FastPagePolicyApp, SlowRecordApp,
    MultiVerbPolicyApp, MutationVerbApp, reset_mutation_verbs!, mutation_verb_runs,
    reset_slow_page!, release_slow_page!, slow_page_runs,
    PreloadApp, reset_preload!, release_preload!, preload_count,
    LiveMorphApp, LiveMorphNoExtApp, reset_live_morph!, live_morph_interims,
    LiveParseApp, reset_live_parse!, live_parse_interims,
    LiveUnwrapEdgeApp, reset_live_unwrap!, live_unwrap_interims, live_unwrap_raw_poll,
    LiveGateApp, reset_live_gate!, live_gate_interims,
    LiveEventMorphApp, reset_event_morph!, event_morph_interims,
    LiveRaceApp, reset_race!, race_interim!, race_release!, race_status,
    race_hold!, _RACE_HELD, LiveVetoApp,
    AutoUnwrapApp, reset_auto_unwrap!, auto_unwrap_pings,
    ComposeSettleApp, warm_browser_page,
    StackedSemanticRoute, ContextSemanticApp, ExternalContextApp, ExternalContextChild, JobScopedApp,
    ParamlessHostApp, ParamlessHostChild,
    BareExternalApp, BareExternalChild, InlineContextApp,
    _SINGLETON_APPDATA,
    # Navigation / reflection-graph, Resource and page-wrapper fixtures. A
    # `@testmodule` is an ordinary module, so an item only sees what is
    # exported here — an unexported fixture is `UndefVarError` at the item,
    # not a load failure, which is why the omission survived every selective
    # run and only a full suite exposed it.
    NavLeaf, NavSection, NavRoot, NavPlainRoot,
    ArchitectureLeaf, ArchitectureRoot, ArchitectureExplorerHost,
    ARCHITECTURE_TARGET, ARCHITECTURE_COMPUTES,
    NavChainChild, NavChainRoot, NavSlurpRoot,
    NavDepthGreat, NavDepthGrandchild, NavDepthChild, NavDepthRoot,
    NavDepth1Child, NavDepth1Root, NavDepthBadChild, NavDepthBadRoot,
    SwapView, SwapSection, SwapRoot,
    NoteDraft, InertCollection, NOTE_STORE, _reset_note_store!, ResourceApp,
    MockPage, BluntPage, ValuePageLeaf, ValuePageRoot, BluntPageRoot,
    IndexedMountChild, IndexedMountRoot, SingleRouteIncludeRoot,
    DomainNode, DomainChild, StageChild, DomainRoot, DomainParamRoot,
    SemanticNodeParamApp, SemanticCardPageApp, BoolPropRoot,
    EditorMountRoot, RawBodyApp,
    OpenAPIWidgets, OpenAPIRoot,
    DispatchProbeApp, DPARENT_SEEN, DAMBIENT_SEEN, DNESTED_SEEN,
    StaticExportApp, reset_static_gate!, release_static_gate!,
    LiveThreadApp, LIVE_THREAD, reset_live_thread!

@htmx struct TestApp
    title = "Test"
    @get index() = h.h1(title)
    @get item(id) = h.p("Item: $id")
end

@htmx struct IndexApp
    @get index() = h.h1("home")
end

@htmx struct AllDefaultsApp
    @get viz(; pn="") = h.p("Viz: $(isempty(pn) ? "all" : pn)")
end

@htmx struct PostApp
    @post submit(; name="") = h.p("Hello $name")
end

# Fixtures for the ergonomic warm collection (reflect/select/precompile/prewarm).
# WarmupSelectApp carries the load-bearing collision: a literal
# `/agents/foryou` beside an indexed `/agents/{id}`, so URL resolution must
# prefer the exact segment over the `{param}` one.
@htmx struct WarmupSelectApp
    @get status() = h.p("ok")
    @post submit(; name="") = h.p("Hello $name")
    @include agents = begin
        @get foryou() = h.p("foryou")
        @get index(id::Int) = h.p("agent $id")
    end
end

# Never served anywhere: the canary proves precompile_routes! compiles
# without executing (any execution increments the counter).
const _WARMUP_PRECOMPILE_CALLS = Ref(0)
@htmx struct WarmupPrecompileApp
    @get index() = (_WARMUP_PRECOMPILE_CALLS[] += 1; h.p("warm"))
    @get item(id::Int) = h.p("item $id")
end

@htmx struct WarmupLiveApp
    @get index() = h.p("home")
    @get item(id::Int) = h.p("item $id")
    @post submit(; name="world") = h.p("hi $name")
end

# `prewarm_routes!(...; operations=true)`: `:auto` reads, a mutation and a
# `@direct` read, under page chrome so that a navigation can defer too. With
# several threads a fast operation may finish before its first HTMX response is
# assembled and answer at once, so the HTMX transports use work that yields.
@htmx struct WarmupOperationApp
    __page__(body) = htmx(h.main(body); pico_version=nothing)
    @get read() = h.p("read")
    @get slow() = (sleep(0.3); h.p("slow"))
    @post submit(; name="world") = (sleep(0.3); h.p("hi $name"))
    @direct @get direct() = h.p("direct")
end

# A POST route that declares a kwarg beside one that declares nothing at all —
# the two shapes a raw (non-form) request body reaches through the argument
# extractor. See the `raw POST body` test items (snag `bodyparams-form-525c2ab8`).
@htmx struct RawBodyApp
    @post upload(; ext="jl") = h.p("stored .$ext")
    @post stalecheck() = h.p("ok")
end

@htmx struct TypedApp
    @get typed(n::Int) = h.p("N=$n")
end

# Docstring'd routes exercising the OpenAPI serializer: a plain docstring, a
# `# Arguments`-documented path param, a POST body param, a same-named
# GET+POST pair (operationId dedup), an inherited `@param`, varied scalar
# types, and a `@ws` route (skipped — OpenAPI has no WebSocket operation).
@htmx struct OpenAPIWidgets
    @param token::String = "anon"

    "List all widgets."
    @get widgets() = h.p("all")

    """
    Fetch one widget.

    # Arguments
    - `id`: the widget id
    """
    @get widget(id::Int) = h.p("one $id")

    "Create a widget."
    @post widget(; name::String="w") = h.p("made $name")

    "Current status."
    @get status() = h.p("ok")

    "Update status."
    @post status(; level::Int=1) = h.p("set")

    @get search(; q::String="", limit::Int=10, exact::Bool=false, score::Float64=0.0) =
        h.p("q=$q limit=$limit exact=$exact score=$score")

    @ws live() = h.p("ws")
end

@htmx struct OpenAPIRoot
    @include api = OpenAPIWidgets()
    @include openapi = OpenAPIRoutes(; root=OpenAPIRoot, title="Widgets", version="2.0.0")
    @include docs = SwaggerRoutes(; title="Widgets docs", spec_url="/openapi")
end

@htmx struct NothingDefaultApp
    @get filtered(; filter=nothing) = h.p("filter=$(repr(filter))")
end

@htmx struct RecordApp
    @get index() = h.h1("Home")
    @get post(id) = h.p("Post $id")
end

@htmx struct ParamApp
    @param vessels::Vector{String} = ["Tablet-20"]
    @param n_bootstrap::String = "10"
    @param note = "default-note"
    @get index() = h.div("vessels=$(join(vessels, ",")) n=$n_bootstrap note=$note")
    child = struct ChildView
        @get show() = h.p("child sees: $(join(vessels, ",")) / $n_bootstrap")
    end
end

@htmx struct ParamBlockApp
    @param begin
        a::Int = 1
        b::String = "x"
    end
    @get index() = h.p("a=$a b=$b")
end

@htmx struct ParamRequiredApp
    @param fit_key::String
    @get index() = h.p("fit=$fit_key")
end

@htmx struct ParamPostApp
    @param name::String = "anon"
    @post submit() = h.p("submit $name")
end

# For __self__/"path" + __appdata__ smoke tests
@htmx struct MountSubRoutes
    @get show() = h.p("sub show: $(__self__/"x")")
end

@htmx struct MountRootApp
    @get index() = h.p("root index: $(__self__/"foo")")
    @include sub = MountSubRoutes()
end

@htmx struct AppDataApp
    @get index() = h.p("appdata=$(repr(__appdata__))")
    @include sub = MountSubRoutes()
end

# Module-level singleton pattern: struct body sets __appdata__ default
const _SINGLETON_APPDATA = (; counter=Ref(7), label="singleton")

@htmx struct AppDataSingletonApp
    __appdata__ = _SINGLETON_APPDATA
    @get index() = h.p("appdata=$(repr(__appdata__))")
    @include sub = MountSubRoutes()
end

# Struct-body-default __prefix__ — must survive route!() with no explicit
# `prefix=` kwarg. The conditional-prefix logic in _register_routes is what
# keeps the struct's own default from being clobbered by an empty mount_prefix.
@htmx struct PrefixDefaultApp
    __prefix__ = "/baked-in"
    @get index() = h.p("root: $(__self__/"foo")")
    @include sub = MountSubRoutes()
end

@htmx struct HeaderApp
    @header x_test_agent::String = ""
    @header x_count::Int = 0

    @get probe() = "agent=$(x_test_agent) count=$(x_count)"
end

@htmx struct TestUIHost
    @include tests = TestRoutes(; project=pkgdir(HTMXObjects))
end

@htmx struct ProviderApp
    label::String

    @get index() = h.p("root $(label)")
    @include nested = begin
        @get show(; count::Int) = h.p("$(label):$(count):$(__route__)")
        @ws stream(id::Int; suffix::String) = "$(label):$(id):$(suffix):$(__route__)"
    end
end

@htmx struct SemanticApp
    # `dataset`'s domain depends on `cohort`, so `cohort` is a FIELD: a declared
    # domain reads the node it is evaluated against, and the framework remakes
    # that node with the submitted value before asking. `run` never declares
    # `cohort` — reading it in the body is enough for the `dependson` walk to
    # promote it to a `:context` input, and DO infers the domain's dependency
    # from the same walk, so there is no `dependencies=` to keep in sync by hand.
    @options cohort = (:north, :south)
    cohort::Symbol

    choices(key::Symbol) = key === :north ? (
        (value=:n1, label="North 1", group="North"),
        (value=:n2, label="North 2", disabled=true),
    ) : (:s1,)

    @options dataset = choices(cohort)
    @options mode = (
        (value=:fast, label="Fast"),
        (value=:safe, label="Safe", help="Full checks"),
        (value=:unsafe, label="Unsafe", disabled=true),
    )
    @get run(; dataset::Symbol, mode::Symbol=:fast, count::Int=1) =
        h.p("$(dataset):$(cohort):$(mode):$(count)")

    @include nested = begin
        @options quality = (:quick, :full)
        @post execute(; quality::Symbol=:quick) =
            h.p("nested:$(quality)")
    end
end

# The graph is the only operation registry: adding another route inside this
# mounted child is enough for `semantic_app` to discover, render, and execute
# it. The enclosing selection is declared once and inherited as hidden context.
@htmx struct SemanticAutoApp
    @param study::Symbol = :alpha

    @include models = begin
        @options model = (:base, :full)
        @get fit(; model::Symbol=:base) =
            h.p("fit:$(study):$(model)")

        @options draws = (10, 20)
        @post predict(; draws::Int=10) =
            h.p("predict:$(study):$(draws)")
    end
end

# Unlike `study` above, this enclosing request parameter has an authored domain.
# It is one shared visible selection for every operation in the mounted child.
@htmx struct SemanticParamApp
    @param model::Symbol = :one
    @options(model) = (:one, :two)

    @include workspace = begin
        @get fit() = h.p("fit:$(model)")
        @post predict() = h.p("predict:$(model)")
    end
end

@htmx struct SemanticRequiredParamApp
    @param model::Symbol
    @options(model) = (:one, :two)
    @get index() = h.p("required:$(model)")
end

@htmx struct IndexedSemanticAutoApp
    @include models(model::Symbol) = begin
        @options mode = (:quick, :full)
        @get run(; mode::Symbol=:quick) =
            h.p("$(model):$(mode)")
    end
end

@htmx struct ZeroConfigSemanticApp
    @options study = (:north, :south)
    study::Symbol
    @options dose = (50, 100)
    dose::Int

    unrelated = Ref("survives")

    @get fit() = h.p("fit:$(study):$(dose):$(objectid(unrelated))")
    @post predict() = h.p("predict:$(study):$(dose):$(objectid(unrelated))")
end


@htmx struct ZeroConfigSemanticChild
    @options study = (:north, :south)
    study::Symbol
    @options dose = (50, 100)
    dose::Int

    unrelated = Ref("mounted-survives")

    @post predict() = h.p("mounted:$(study):$(dose):$(objectid(unrelated))")
end


@htmx struct ZeroConfigSemanticHost
    @include models = ZeroConfigSemanticChild(:north, 50)
end

# `semantic_app` rendered on a mounted instance BELOW the root. Every generated
# operation URL is built from that instance's `__prefix__`, so the prefix has to
# stay correct on the second and later requests too — once the first render
# installs the managed job-scoped provider, a request reaches the graph through
# `DynamicObjects.remount`, which deliberately masks a retained `__prefix__`.
@htmx struct MountedSemanticOps
    @options model = (:base, :full)
    @get fit(; model::Symbol=:base) = h.p("fit:$(model)")
    @post predict(; draws::Int=10) = h.p("predict:$(draws)")
end

@htmx struct MountedSemanticRoot
    @include mounted = begin
        @include ops = MountedSemanticOps()
        @get index() = semantic_app(ops; title="Mounted operations")
    end
end

# `model`'s domain depends on `study`, so `study` is a field of the node the
# domain is evaluated against — not another argument of `analyze`. That makes
# the child an external one: an inline `@include … = begin … end` is constructed
# with no arguments and so cannot carry a required field. `fit_key` still comes
# from the enclosing `@param` by delegation, and is carried as hidden context
# rather than generated as a control.
@htmx struct ContextAnalysisChild
    @param (; fit_key) = __parent__

    model_options(key::Symbol) = key === :alpha ? (
        (value=:a1, label="Alpha 1"),
        (value=:a2, label="Alpha 2"),
    ) : (
        (value=:b1, label="Beta 1"),
        (value=:b2, label="Beta 2"),
    )

    @options study = (
        (value=:alpha, label="Alpha"),
        (value=:beta, label="Beta"),
    )
    study::Symbol

    @options model = model_options(study)
    @get analyze(; model::Symbol) =
        h.p("$(fit_key):$(study):$(model)")

    @get raw_context(; count::Int=1)::MIMEResponse =
        MIMEResponse("text/plain", "$(fit_key):$(count)")
end

@htmx struct ContextSemanticApp
    @param fit_key::String
    @include analysis = ContextAnalysisChild(:alpha)
end

# A separately declared child that also *reads* the enclosing `@param` in its
# own route body needs the delegation line: `operation_form` carries the
# enclosing value as hidden context for either include shape, but only an
# inline child inherits the parent's `@param` as a property. Without the
# delegation, `fit_key` here is an unbound name and the route throws
# `UndefVarError` the first time it is actually executed.
@htmx struct ExternalContextChild
    @param (; fit_key) = __parent__
    @options value = (:ok, :alt)
    @get analyze(; value::Symbol=:ok) =
        h.p("$(fit_key):$(value)")
    @get structured(; value::Symbol=:ok) =
        (summary=h.p("structured:$(value)"), status="ready")
end

@htmx struct ExternalContextApp
    @param fit_key::String
    @include models = ExternalContextChild()
end

# A parent that declares NO params: its @include child stays renderable
# standalone, since there is no inherited context to lose.
@htmx struct ParamlessHostChild
    @options value = (:ok, :alt)
    @get analyze(; value::Symbol=:ok) =
        h.p("paramless:$(value)")
end

@htmx struct ParamlessHostApp
    @include kid = ParamlessHostChild()
    @get index() = h.div("host")
end

# Job-scoped root provider fixture: an @param the root reads, plus a mounted
# external child whose generated form must carry the *current* request's value.
@htmx struct JobScopedApp
    payload = "none"
    @param fit_key::String
    @include models = ExternalContextChild()
    @get index() = h.div(h.span(fit_key), h.span(payload),
                         operation_form(models, :analyze; target_id="#job"))
end

# The same mount without the delegation — the form still carries the context,
# but the child owns no `fit_key` property.
@htmx struct BareExternalChild
    @get probe(; note::String="hi") = h.p("bare:$(note)")
end

@htmx struct BareExternalApp
    @param fit_key::String
    @include models = BareExternalChild()
end

@htmx struct InlineContextApp
    @param fit_key::String
    @include models = begin
        @get probe(; note::String="hi") = h.p("inline:$(note)")
    end
end

@htmx struct PolicyApp
    @get html(; count::Int=1) = h.p("html:$(count)")
    @get raw(; count::Int=1)::MIMEResponse =
        MIMEResponse("text/plain", "raw:$(count)")
    @get response(; count::Int=1)::HTTP.Response =
        HTTP.Response(202, ["Content-Type" => "application/json"];
                      body="{\"count\":$(count)}")
    @ws stream(; count::Int=1) = "ws:$(count)"
end

# A declaration-site fresh route is the per-route opt-out used when the route
# renders its own `polling_fetchindex` transport. Its body must execute without
# receiving HTMXObjects' reserved two-phase `fetch` keyword.
@htmx struct FreshPolicyApp
    @fresh @get html(; count::Int=1) = h.p("fresh:$(count)")
end

# A route returning a raw 206 byte-range response with a `Vector{UInt8}` body.
# The body type is load-bearing: any serve-time layer reading the body via
# `String(response.body)` steals the Vector buffer and serves headers with zero
# body bytes, as Oxygen 1.10's metrics middleware once did (snag
# `206-response-bod-9c3f8c18`).
@htmx struct MediaRangeApp
    @get ping() = h.p("pong")
    @get media(key::String, file::String) = HTTP.Response(
        206,
        ["Content-Type" => "video/mp4",
         "Content-Length" => "1000",
         "Content-Range" => "bytes 0-999/5000",
         "Accept-Ranges" => "bytes"];
        body=Vector{UInt8}(codeunits("0123456789"^100)))
end

# A route whose body is slow enough that "did the request task run it to
# completion?" is observable. `PolicyApp`'s bodies are instant, so they cannot
# distinguish a genuine non-blocking start from a blocking one.
@htmx struct SlowPolicyApp
    @get slow(; count::Int=1) = (sleep(3.0); h.p("slow:$(count)"))
end

# Instrumented counterpart to SlowPolicyApp: the same slow body plus an instant
# route. `:auto` polls pending-capable routes with no annotation, so both this
# fixture and the plain one above poll — the markers shape the progress tree,
# never the transport decision.
@htmx struct SlowInstrumentedPolicyApp
    @get @progress instant(; count::Int=1) = h.p("instant:$(count)")
    @get @progress slow(; count::Int=1) = (sleep(3.0); h.p("slow:$(count)"))
end

const slow_page_gate = Ref{Base.Event}(Base.Event())
const slow_page_runs = Ref(0)

function reset_slow_page!()
    slow_page_gate[] = Base.Event()
    slow_page_runs[] = 0
    nothing
end

release_slow_page!() = notify(slow_page_gate[])

function slow_page_work(count)
    slow_page_runs[] += 1
    wait(slow_page_gate[])
    h.p("terminal:$(count)"; id="slow-page-terminal")
end

function slow_page_driver()
    h.script(Raw(raw"""
    (function() {
      var phaseKey = 'htmxo-direct-page-phase';
      var phase = sessionStorage.getItem(phaseKey) || 'first';

      document.addEventListener('DOMContentLoaded', function() {
        var hasShell = !!document.getElementById('slow-page-shell');
        var hasLoader = !!document.querySelector('[data-htmxo-operation-load]');
        var hasTerminal = !!document.getElementById('slow-page-terminal');
        if (phase === 'first') {
          if (hasShell && hasLoader) document.body.dataset.firstShell = '1';
        } else {
          // The reload revisits a memoized operation: the shell returns with
          // the terminal already inline — no placeholder, no refetch, no
          // poller — so the second-visit terminal markers are set here rather
          // than in the afterSwap flow below, which never fires. The
          // first-visit markers come along from sessionStorage for the same
          // reason: nothing else restores them.
          document.body.dataset.firstShell =
            sessionStorage.getItem('htmxo-saw-first-shell') || '';
          document.body.dataset.firstPoller =
            sessionStorage.getItem('htmxo-saw-first-poller') || '';
          document.body.dataset.firstTerminalPause =
            sessionStorage.getItem('htmxo-saw-first-terminal-pause') || '';
          document.body.dataset.firstTerminalPoll =
            sessionStorage.getItem('htmxo-saw-first-terminal-poll') || '';
          document.body.dataset.firstTerminalProgress =
            sessionStorage.getItem('htmxo-saw-first-terminal-progress') || '';
          if (hasShell) document.body.dataset.secondShell = '1';
          if (hasShell && hasTerminal && !hasLoader) {
            document.body.dataset.secondInlineTerminal = '1';
            document.body.dataset.terminal = '1';
            document.body.dataset.secondDirectTerminal = '1';
          }
        }
      });

      document.body.addEventListener('htmx:afterSwap', function() {
        if (document.querySelector('[hx-trigger*="every"]')) {
          document.body.dataset[phase === 'first' ? 'firstPoller' : 'secondPoller'] = '1';
        }
        if (!document.getElementById('slow-page-terminal')) return;

        var hasPause = Array.from(document.querySelectorAll('button')).some(function(button) {
          return button.textContent.indexOf('Pause') !== -1;
        });
        var hasPollTrigger = !!document.querySelector('[hx-trigger*="every"]');
        var hasProgress = Array.from(document.querySelectorAll('details summary')).some(function(summary) {
          return summary.textContent.indexOf('Progress') !== -1;
        });

        if (phase === 'first') {
          sessionStorage.setItem('htmxo-saw-first-shell', document.body.dataset.firstShell || '');
          sessionStorage.setItem('htmxo-saw-first-poller', document.body.dataset.firstPoller || '');
          sessionStorage.setItem('htmxo-saw-first-terminal-pause', hasPause ? '1' : '0');
          sessionStorage.setItem('htmxo-saw-first-terminal-poll', hasPollTrigger ? '1' : '0');
          sessionStorage.setItem('htmxo-saw-first-terminal-progress', hasProgress ? '1' : '0');
          sessionStorage.setItem(phaseKey, 'second');
          setTimeout(function() { location.reload(); }, 50);
        } else {
          document.body.dataset.firstShell = sessionStorage.getItem('htmxo-saw-first-shell') || '';
          document.body.dataset.firstPoller = sessionStorage.getItem('htmxo-saw-first-poller') || '';
          document.body.dataset.firstTerminalPause =
            sessionStorage.getItem('htmxo-saw-first-terminal-pause') || '';
          document.body.dataset.firstTerminalPoll =
            sessionStorage.getItem('htmxo-saw-first-terminal-poll') || '';
          document.body.dataset.firstTerminalProgress =
            sessionStorage.getItem('htmxo-saw-first-terminal-progress') || '';
          document.body.dataset.terminal = '1';
          document.body.dataset.secondDirectTerminal =
            document.body.dataset.secondPoller === '1' ? '0' : '1';
        }
      });
    })();
    """))
end

@htmx struct SlowPagePolicyApp
    __page__(content) = htmx(
        h.main(h.h1("DIRECT PAGE SHELL"), content; id="slow-page-shell"),
        slow_page_driver(); hyperscript_version=nothing, feedback=false,
        compose=false, overlay=false)
    @get @progress slow(; count::Int=1) = slow_page_work(count)
end

# Fast counterpart to SlowPagePolicyApp: a computed page-shell route that
# finishes inside the grace budget, so a direct visit must render it inline.
@htmx struct FastPagePolicyApp
    __page__(content) = htmx(
        h.main(h.h1("FAST PAGE SHELL"), content; id="fast-page-shell");
        hyperscript_version=nothing, feedback=false,
        compose=false, overlay=false)
    @get fast() = h.p("fast content"; id="fast-page-terminal")
end

# Slower than `record!`'s grace period, fast enough to record in a test. Pins
# that static export keeps capturing the finished HTML now that the zero-config
# default is `:auto` — an `hx=true` recording is a synthesized HTMX request, so
# without the forced `:blocking` it would write a Treebars poller to disk.
@htmx struct SlowRecordApp
    @get index() = h.main(h.p("home"))
    @get slowrec() = (sleep(0.5); h.p("finished"))
end

# `@preload` fixtures: an unmarked route (a preload must do no work on it), a
# fast marked route (answered inline, reusable by the browser), a gated slow
# marked route (answered 204 and joined by the click), and a marked mutation
# (never speculative, marker or not).
const preload_gate = Ref{Base.Event}(Base.Event())
const preload_runs = Dict{Symbol,Int}()
const preload_runs_lock = ReentrantLock()

function reset_preload!()
    preload_gate[] = Base.Event()
    lock(() -> empty!(preload_runs), preload_runs_lock)
    nothing
end

release_preload!() = notify(preload_gate[])
preload_count(name) = lock(() -> get(preload_runs, name, 0), preload_runs_lock)

function preload_work(name, n; gated::Bool=false)
    lock(() -> (preload_runs[name] = get(preload_runs, name, 0) + 1),
         preload_runs_lock)
    gated && wait(preload_gate[])
    h.p("$(name):$(n)"; id="preload-$(name)")
end

@htmx struct PreloadApp
    @get plain(; n::Int=1) = preload_work(:plain, n)
    @preload @get fast(; n::Int=1) = preload_work(:fast, n)
    @get @preload slow(; n::Int=1) = preload_work(:slow, n; gated=true)
    @preload @post submit(; n::Int=1) = preload_work(:submit, n)
end

# Live-refresh morph fixtures (snag live-refresh-ter-ca6f5ff9): a
# self-refreshing aggregate section (periodic trigger, outer swap) over a
# render that answers fast once, then blocks until its own interim poller
# has been served. The test server counts INITIAL interims (non-poll
# requests whose body points at a `__htmxo_poll` URL); each slow render
# waits for its own count, so slow cycles stay slow with no wall-clock
# timing. `LiveMorphNoExtApp` serves the same flow with no morph engine on
# the page: its seed swap is core `outerHTML` and the driver flips the live
# element to `morph:outerHTML` after the fast settle, isolating the
# engine-absent fallback in the terminal path.
const live_morph_interims = Ref(0)

reset_live_morph!() = (live_morph_interims[] = 0; nothing)

const _LIVE_MORPH_EXT =
    "https://cdn.jsdelivr.net/npm/idiomorph@$(HTMXObjects._IDIOMORPH_VERSION)/dist/idiomorph-ext.min.js"

function live_morph_driver(; flip_swap::Bool=false, slow_cycles::Int=1)
    h.script(Raw("""
    (function() {
      var slow = $slow_cycles;
      var flip = $(flip_swap ? "true" : "false");
      function fire(n) {
        var sec = document.getElementById('live-morph');
        htmx.ajax('GET', 'panel?n=' + n,
          {target: sec, swap: sec.getAttribute('hx-swap'), source: sec});
      }
      function content() {
        var sec = document.getElementById('live-morph');
        return sec ? sec.textContent : '';
      }
      window.addEventListener('load', function() {
        fire(1);
        var phase = 2;
        var iv = setInterval(function() {
          var sec = document.getElementById('live-morph');
          if (!sec) return;
          if (phase === 2 && sec.hasAttribute('data-htmxo-live-settled')) {
            if (flip) sec.setAttribute('hx-swap', 'morph:outerHTML');
            fire(2);
            phase = 3;
          } else if (phase === 3 && content().indexOf('rows n=2') !== -1) {
            if (slow < 2) {
              clearInterval(iv);
              document.body.dataset.liveMorphDone = '1';
            } else {
              fire(3);
              phase = 4;
            }
          } else if (phase === 4 && content().indexOf('rows n=3') !== -1) {
            clearInterval(iv);
            document.body.dataset.liveMorphDone = '1';
          }
        }, 50);
      });
    })();
    """))
end

function live_morph_section(n, swap)
    h.section("rows n=$n"; id="live-morph", hx_get="panel?n=$n",
        hx_trigger="every 60s", hx_swap=swap, hx_ext="morph")
end

function live_morph_panel(n, swap)
    if n != 1
        while live_morph_interims[] < n - 1
            sleep(0.01)
        end
    end
    live_morph_section(n, swap)
end

function live_morph_shell(content; ext::Bool, flip_swap::Bool, slow_cycles::Int)
    extra = ext ? (h.script(""; src=_LIVE_MORPH_EXT),
                   live_morph_driver(; flip_swap, slow_cycles)) :
                  (live_morph_driver(; flip_swap, slow_cycles),)
    htmx(content; hyperscript_version=nothing, feedback=false, compose=false,
         thread=false, overlay=false, extra_head=extra)
end

@htmx struct LiveMorphApp
    __page__(content) =
        live_morph_shell(content; ext=true, flip_swap=false, slow_cycles=2)
    @get index() = live_morph_section(0, "morph:outerHTML")
    @get panel(; n::Int=1) = live_morph_panel(n, "morph:outerHTML")
end

@htmx struct LiveMorphNoExtApp
    __page__(content) =
        live_morph_shell(content; ext=false, flip_swap=true, slow_cycles=1)
    @get index() = live_morph_section(0, "outerHTML")
    @get panel(; n::Int=1) = live_morph_panel(n, "outerHTML")
end

# Live-refresh answer classification cost (snag serve-a-large-ag-b3caa84b): a
# self-refreshing section carrying a large payload, refreshed three times — a
# fast answer that settles it, a fast answer straight into the settled section,
# then a slow one diverted through the reporter (its render waits for its own
# interim, counted by the test server as in `LiveMorphApp`). The page counts,
# per refresh, the `<template>` parses of a string that large: that is how the
# page scripts parse an answer, while htmx's own swap parses with `DOMParser`.
const live_parse_interims = Ref(0)

reset_live_parse!() = (live_parse_interims[] = 0; nothing)

const _LIVE_PARSE_PAYLOAD = 200_000

function live_parse_driver()
    h.script(Raw("""
    (function() {
      var big = $(_LIVE_PARSE_PAYLOAD), refresh = 0, parses = [0, 0, 0, 0];
      var native = Object.getOwnPropertyDescriptor(Element.prototype, 'innerHTML');
      Object.defineProperty(HTMLTemplateElement.prototype, 'innerHTML', {
        configurable: true,
        get: function() { return native.get.call(this); },
        set: function(v) {
          if (typeof v === 'string' && v.length >= big) parses[refresh] += 1;
          native.set.call(this, v);
        }
      });
      function fire(n) {
        refresh = n;
        var sec = document.getElementById('live-parse');
        htmx.ajax('GET', 'panel?n=' + n, {target: sec, swap: 'outerHTML', source: sec});
      }
      function shows(n) {
        var sec = document.getElementById('live-parse');
        return !!sec && sec.textContent.indexOf('rows n=' + n) !== -1 &&
          sec.hasAttribute('data-htmxo-live-settled');
      }
      window.addEventListener('load', function() {
        fire(1);
        var iv = setInterval(function() {
          if (refresh < 3 && shows(refresh)) {
            fire(refresh + 1);
          } else if (refresh === 3 && shows(3)) {
            clearInterval(iv);
            document.body.dataset.liveParses = parses.slice(1).join(',');
            document.body.dataset.liveParseDone = '1';
          }
        }, 50);
      });
    })();
    """))
end

function live_parse_section(n)
    h.section(h.p("rows n=$n"), h.p(repeat("payload ", _LIVE_PARSE_PAYLOAD ÷ 8 + 1));
        id="live-parse", hx_get="panel?n=$n", hx_trigger="every 60s", hx_swap="outerHTML")
end

function live_parse_panel(n)
    if n == 3
        while live_parse_interims[] < 1
            sleep(0.01)
        end
    end
    live_parse_section(n)
end

@htmx struct LiveParseApp
    __page__(content) =
        htmx(content; hyperscript_version=nothing, feedback=false, compose=false,
             thread=false, overlay=false, extra_head=(live_parse_driver(),))
    @get index() = h.section("rows n=0"; id="live-parse", hx_get="panel?n=0",
        hx_trigger="every 60s", hx_swap="outerHTML")
    @get panel(; n::Int=1) = live_parse_panel(n)
end

# Live-refresh + auto-terminal zero-parse unwrap and fallback controls (snag
# live-refresh-ter-a3a15a04): exercises (1) a rich single-root `_auto_terminal_node`
# with nested divs/scripts/styles/templates/tables/svg/comments + internal OOB
# (0 parses), (2) a hand-crafted terminal with a trailing sibling after `</div>`
# (1 fallback parse, no corruption), (3) a nested `.treebar-terminal` wrapper
# (1 fallback parse), (4) an adversarial `</script foo></div>` inside `<script>`
# (1 fallback parse), (5) a `<tbody>`-wrapped table-row `:auto` terminal (0 parses),
# and (6) an `HX-Retarget`/`HX-Reswap` finalized poll terminal in
# `auto_terminal_script` (0 parses).
const live_unwrap_interims = Ref(0)

reset_live_unwrap!() = (live_unwrap_interims[] = 0; nothing)

function live_unwrap_driver()
    h.script(Raw("""
    (function() {
      var big = $(_LIVE_PARSE_PAYLOAD), phase = 0, parses = [0, 0, 0, 0, 0, 0, 0];
      var native = Object.getOwnPropertyDescriptor(Element.prototype, 'innerHTML');
      Object.defineProperty(HTMLTemplateElement.prototype, 'innerHTML', {
        configurable: true,
        get: function() { return native.get.call(this); },
        set: function(v) {
          if (typeof v === 'string' && v.length >= big) parses[phase] += 1;
          native.set.call(this, v);
        }
      });
      function live() { return document.getElementById('unwrap-live'); }
      function text(id) { var e = document.getElementById(id); return e ? e.textContent : ''; }
      function start(p) {
        phase = p;
        if (p === 1) {
          htmx.ajax('GET', 'rich', {target: live(), swap: 'outerHTML', source: live()});
        } else if (p === 2) {
          htmx.ajax('GET', 'raw_panel?kind=sibling', {target: live(), swap: 'outerHTML', source: live()});
        } else if (p === 3) {
          htmx.ajax('GET', 'raw_panel?kind=nested', {target: live(), swap: 'outerHTML', source: live()});
        } else if (p === 4) {
          htmx.ajax('GET', 'raw_panel?kind=script_trap', {target: live(), swap: 'outerHTML', source: live()});
        } else if (p === 5) {
          var row = document.getElementById('unwrap-row');
          htmx.ajax('GET', 'row', {target: row, swap: 'outerHTML', source: row});
        } else if (p === 6) {
          var src = document.getElementById('retarget-src');
          htmx.ajax('GET', 'retarget', {target: src, swap: 'innerHTML', source: src});
        }
      }
      window.addEventListener('load', function() {
        var iv = setInterval(function() {
          if (phase === 0 && live() && live().hasAttribute('data-htmxo-live-settled')) {
            start(1);
          } else if (phase === 1 && text('unwrap-live').indexOf('mode=rich') !== -1 &&
                     text('unwrap-oob') === 'oob-1' && window.__richRan === '</div>') {
            document.body.dataset.unwrapRichOob = text('unwrap-oob');
            start(2);
          } else if (phase === 2 && text('unwrap-live').indexOf('mode=sibling') !== -1) {
            document.body.dataset.unwrapSiblingOob = text('unwrap-oob');
            start(3);
          } else if (phase === 3 && text('unwrap-live').indexOf('mode=nested') !== -1) {
            start(4);
          } else if (phase === 4 && text('unwrap-live').indexOf('mode=script-trap') !== -1) {
            start(5);
          } else if (phase === 5 && text('unwrap-row').indexOf('row-updated') !== -1) {
            start(6);
          } else if (phase === 6 && text('retarget-box').indexOf('retargeted-ok') !== -1 &&
                     text('retarget-src').indexOf('src-init') !== -1) {
            clearInterval(iv);
            document.body.dataset.unwrapClean =
              document.querySelectorAll('.treebar-terminal-content, .treebar-terminal').length === 0 ? '1' : '0';
            document.body.dataset.unwrapParses = parses.slice(1).join(',');
            document.body.dataset.unwrapDone = '1';
          }
        }, 50);
      });
    })();
    """))
end

function live_unwrap_rich()
    while live_unwrap_interims[] < 1
        sleep(0.01)
    end
    big = repeat("payload ", _LIVE_PARSE_PAYLOAD ÷ 8 + 1)
    [
        h.section(
            h.p("mode=rich"),
            h.div(h.span("nested")),
            h.script(Raw("window.__richRan = '</div>';")),
            h.style(".unwrap-test{color:inherit}"),
            h.template(h.tr(h.td("tpl"))),
            h.table(h.tbody(h.tr(h.td("cell")))),
            Raw("<svg viewBox=\"0 0 10 10\"><path d=\"M0 0\"/></svg><!-- </div> -->"),
            h.p(big);
            id="unwrap-live", data_htmxo_live="", hx_swap="outerHTML"),
        h.span("oob-1"; id="unwrap-oob", hx_swap_oob="true"),
    ]
end

function live_unwrap_row()
    while live_unwrap_interims[] < 2
        sleep(0.01)
    end
    big = repeat("payload ", _LIVE_PARSE_PAYLOAD ÷ 8 + 1)
    h.tr(h.td("row-updated ", big); id="unwrap-row", data_htmxo_live="", hx_swap="outerHTML")
end

function live_unwrap_retarget()
    while live_unwrap_interims[] < 3
        sleep(0.01)
    end
    big = repeat("payload ", _LIVE_PARSE_PAYLOAD ÷ 8 + 1)
    HTTP.Response(200,
        ["Content-Type" => "text/html",
         "HX-Retarget" => "#retarget-box",
         "HX-Reswap" => "innerHTML"],
        "<p>retargeted-ok</p><p>$big</p>")
end

function live_unwrap_raw_poll(kind::String)
    big = repeat("payload ", _LIVE_PARSE_PAYLOAD ÷ 8 + 1)
    body = if kind == "sibling"
        "<div class=\"treebar-poller-inner treebar-terminal-content\" data-htmxo-auto-terminal=\"\">" *
        "<section id=\"unwrap-live\" data-htmxo-live=\"\" hx-swap=\"outerHTML\"><p>mode=sibling</p><p>$big</p></section>" *
        "</div><span id=\"unwrap-oob\" hx-swap-oob=\"true\">oob-outside</span>"
    elseif kind == "nested"
        "<div class=\"treebar-terminal\"><div class=\"treebar-terminal-content\">" *
        "<section id=\"unwrap-live\" data-htmxo-live=\"\" hx-swap=\"outerHTML\"><p>mode=nested</p><p>$big</p></section>" *
        "</div></div>"
    else
        "<div class=\"treebar-poller-inner treebar-terminal-content\" data-htmxo-auto-terminal=\"\">" *
        "<section id=\"unwrap-live\" data-htmxo-live=\"\" hx-swap=\"outerHTML\"><p>mode=script-trap</p><p>$big</p>" *
        "<script>var z=\"</script foo></div>\";</script></section></div>"
    end
    HTTP.Response(286, ["Content-Type" => "text/html"], body)
end

@htmx struct LiveUnwrapEdgeApp
    __page__(content) =
        htmx(content; hyperscript_version=nothing, feedback=false, compose=false,
             thread=false, overlay=false, extra_head=(live_unwrap_driver(),))
    @get index() = h.div(
        h.section(h.p("mode=init"); id="unwrap-live", data_htmxo_live="", hx_swap="outerHTML"),
        h.span("oob-0"; id="unwrap-oob"),
        h.table(h.tbody(h.tr(h.td("row-init"); id="unwrap-row", data_htmxo_live="", hx_swap="outerHTML"))),
        h.div("retarget-init"; id="retarget-box"),
        h.div("src-init"; id="retarget-src"),
    )
    @get rich() = live_unwrap_rich()
    @get row() = live_unwrap_row()
    @get retarget() = live_unwrap_retarget()
    @direct @get raw_panel(; kind::String="sibling") = h.div(
        h.div("running…"; class="treebar-poller-inner",
              hx_get="raw_poll?kind=$kind&__htmxo_poll=1",
              hx_trigger="every 50ms", hx_target="this", hx_swap="outerHTML");
        class="treebar-poller")
end

# Live-refresh consumer swap gate (snag live-refresh-ter-4ec4fe63): the same
# slow-after-first-render section as above, carrying a content hash, with a
# consumer `htmx:beforeSwap` gate on the page — the KB chat panel's shape. The
# gate skips an answer whose hash matches the live element's and carries the
# element's client-only `data-client` attribute into any other answer. Render
# 2 repeats render 1's hash, so its diverted terminal must be skipped (the
# element, its client state and its JS identity survive); render 3 changes
# the hash, so it lands with the client state carried in.
const live_gate_interims = Ref(0)

reset_live_gate!() = (live_gate_interims[] = 0; nothing)

live_gate_hash(n) = n == 2 ? "h1" : "h$n"

function live_gate_section(n)
    h.section("rows n=$n"; id="live-gate", hx_get="panel?n=$n",
        hx_trigger="every 60s", hx_swap="outerHTML", data_hash=live_gate_hash(n))
end

function live_gate_driver()
    h.script(Raw("""
    (function() {
      function sec() { return document.getElementById('live-gate'); }
      function fire(n) {
        htmx.ajax('GET', 'panel?n=' + n,
          {target: sec(), swap: 'outerHTML', source: sec()});
      }
      function mark(k) { document.body.setAttribute('data-gate-' + k, '1'); }
      window.addEventListener('load', function() {
        var vetoes = 0;
        document.body.addEventListener('htmx:beforeSwap', function(e) {
          var d = e.detail || {}, t = d.target;
          if (!t || t.id !== 'live-gate' || typeof d.serverResponse !== 'string') return;
          var tpl = document.createElement('template');
          tpl.innerHTML = d.serverResponse;
          var root = tpl.content.querySelector('#live-gate');
          if (!root) return;  // an interim poller: the live refresh diverts it
          if (d.htmxoLiveTerminal) mark('terminal');
          if (root.getAttribute('data-hash') === t.getAttribute('data-hash')) {
            d.shouldSwap = false;
            vetoes += 1;
            return;
          }
          if (t.hasAttribute('data-client')) {
            root.setAttribute('data-client', t.getAttribute('data-client'));
            d.serverResponse = tpl.innerHTML;
          }
        });
        fire(1);
        var phase = 2;
        var iv = setInterval(function() {
          var s = sec();
          if (!s) return;
          var text = s.textContent;
          if (phase === 2 && s.hasAttribute('data-htmxo-live-settled') &&
              text.indexOf('rows n=1') !== -1) {
            s.setAttribute('data-client', 'kept');
            s.__gateIdentity = 'original';
            fire(2);
            phase = 3;
          } else if (phase === 3 && vetoes >= 1 &&
                     !s.hasAttribute('data-htmxo-live-busy')) {
            if (s.__gateIdentity === 'original') mark('identity');
            if (text.indexOf('rows n=1') !== -1) mark('text');
            if (s.getAttribute('data-client') === 'kept') mark('client');
            // The reporter emptied and left the page with its refresh.
            var rep = s.__htmxoReporter;
            if (rep && !rep.isConnected && rep.hidden && !rep.firstChild &&
                !document.querySelector('.htmxo-live-reporter')) mark('reporter');
            fire(3);
            phase = 4;
          } else if (phase === 4 && text.indexOf('rows n=3') !== -1) {
            clearInterval(iv);
            if (s.__gateIdentity === undefined) mark('replaced');
            if (vetoes === 1) mark('one-veto');
            mark('done');
          }
        }, 50);
      });
    })();
    """))
end

function live_gate_panel(n)
    if n != 1
        while live_gate_interims[] < n - 1
            sleep(0.01)
        end
    end
    live_gate_section(n)
end

@htmx struct LiveGateApp
    __page__(content) = htmx(content; hyperscript_version=nothing,
        feedback=false, compose=false, thread=false, overlay=false,
        extra_head=(live_gate_driver(),))
    @get index() = live_gate_section(0)
    @get panel(; n::Int=1) = live_gate_panel(n)
end

# `:auto` terminal-unwrap fixtures (snag auto-terminal-do-6d1b5bb4): a page
# whose driver swaps a wrapper>marked-terminal structure in through
# `htmx.ajax` — the same live-DOM preconditions a completion poll leaves (a
# marked node inside a poller wrapper plus `afterSwap`) with none of the
# operation timing. The payload carries a script-run counter (the old
# innerHTML re-parse re-ran it), an `hx-get` button (moved nodes must keep
# htmx behavior), a nested marked terminal (it must unwrap too), and a
# reporter-diverted terminal the unwrap must NOT touch.
const auto_unwrap_pings = Ref(0)

reset_auto_unwrap!() = (auto_unwrap_pings[] = 0; nothing)

function warm_browser_page(url)
    # First-hit route and page-rendering JIT must finish before Chrome starts
    # its virtual clock. The warm request uses a browser's Accept header so
    # it also exercises direct-page async bootstrap. Drivers must still wait
    # for their target: :auto can defer even after this warm-up.
    response = HTTP.get(url; headers=["Accept" => "text/html"], retry=false)
    response.status == 200 || error("Browser warm-up failed: HTTP $(response.status)")
    nothing
end

function auto_unwrap_driver()
    h.script(Raw("""
    (function() {
      window.addEventListener('load', function() {
        var phase = 0;
        // Unbounded phases (the suite norm): under --virtual-time-budget
        // the virtual clock fast-forwards through real-time waits (route
        // JIT on first hit), so a try bound would expire while the ajax
        // is still in flight. A stuck phase leaves its flags absent and
        // the asserts fail on the dumped DOM.
        var iv = setInterval(function() {
          var tgt = document.getElementById('unwrap-target');
          if (!tgt) return;
          // A cold :auto page can still be attaching its index fragment at
          // window.load. A null ajax target defaults to body and destroys
          // the shell, so wait for the actual target before starting.
          if (phase === 0) {
            htmx.ajax('GET', 'terminal', {target: tgt, swap: 'innerHTML'});
            phase = 1;
            return;
          }
          function strays() {
            var bad = [];
            tgt.querySelectorAll('.treebar-poller,.treebar-terminal,.treebar-terminal-content,[data-htmxo-auto-terminal]').forEach(function(n) {
              if (!n.closest('.htmxo-live-reporter')) bad.push(n);
            });
            return bad;
          }
          if (document.getElementById('unwrap-done')) document.body.dataset.unwrapSaw = '1';
          if (phase === 1 && document.getElementById('unwrap-done')) {
            if (strays().length === 0) {
              document.body.dataset.unwrapBare = '1';
              document.getElementById('unwrap-ping').click();
              document.body.dataset.unwrapClicked = '1';
              phase = 2;
            }
          } else if (phase === 2 && document.getElementById('unwrap-pinged')) {
            document.body.dataset.unwrapSawPinged = '1';
            document.body.dataset.unwrapBare = strays().length === 0 ? '1' : '0';
            document.body.dataset.unwrapReporter =
              tgt.querySelector('.htmxo-live-reporter .treebar-poller .treebar-terminal-content') ? '1' : '0';
            document.body.dataset.unwrapPing = '1';
            document.body.dataset.unwrapDone = '1';
            clearInterval(iv);
          }
        }, 50);
      });
    })();
    """))
end

function auto_unwrap_terminal()
    nested = h.div(
        h.div(h.p("nested bare"; id="unwrap-nested-done");
            class="treebar-poller-inner treebar-terminal-content",
            data_htmxo_auto_terminal="");
        class="treebar-poller")
    reporter = h.div(
        h.div(
            h.div(h.p("reporter kept"; id="unwrap-reporter-kept");
                class="treebar-poller-inner treebar-terminal-content",
                data_htmxo_auto_terminal="");
            class="treebar-poller");
        class="htmxo-live-reporter")
    runs_script = h.script(Raw(
        "window.__unwrapRuns=(window.__unwrapRuns||0)+1;" *
        "var c=document.getElementById(\"unwrap-runs\");" *
        "if(c)c.textContent=\"runs:\"+window.__unwrapRuns;"))
    h.div(
        h.p("bare:3 rows"; id="unwrap-done"),
        h.div("row 1"; class="unwrap-row"),
        h.div("row 2"; class="unwrap-row"),
        h.div("row 3"; class="unwrap-row"),
        h.span("runs:0"; id="unwrap-runs"),
        runs_script,
        h.button("ping"; id="unwrap-ping", hx_get="ping",
            hx_target="#unwrap-ping-out", hx_swap="innerHTML"),
        h.span(""; id="unwrap-ping-out"),
        nested, reporter;
        class="treebar-poller-inner treebar-terminal-content",
        data_htmxo_auto_terminal="")
end

@htmx struct AutoUnwrapApp
    __page__(content) = htmx(
        h.main(content; id="unwrap-shell"),
        auto_unwrap_driver(); hyperscript_version=nothing, feedback=false,
        compose=false, overlay=false)
    @get index() = h.div(; id="unwrap-target")
    @get terminal() = h.div(auto_unwrap_terminal(); class="treebar-poller")
    @get ping() = (auto_unwrap_pings[] += 1;
        h.span("pong"; id="unwrap-pinged"))
end

# `:auto` resolution settle fixtures (snag compose-afterswa-9ae50ac9): the
# same `htmx.ajax` wrapper>marked-terminal swap as the unwrap fixtures, but
# the payload carries a `compose_box` and the driver counts body-level
# `afterSwap`/`afterSettle`. The unwrap used to detach the settle nodes, so
# the settle event never reached the document and the box stayed unbound
# (afterSwap yes / afterSettle no / no error).
function compose_settle_driver()
    h.script(Raw("""
    (function() {
      window.addEventListener('load', function() {
        var sawSwap = 0, sawSettle = 0;
        document.body.addEventListener('htmx:afterSwap', function() { sawSwap++; });
        document.body.addEventListener('htmx:afterSettle', function() { sawSettle++; });
        var started = false;
        // Unbounded phases (the suite norm): under --virtual-time-budget
        // the virtual clock fast-forwards through real-time waits (route
        // JIT on first hit), so a try bound would expire while the ajax
        // is still in flight. A stuck phase leaves its flags absent and
        // the asserts fail on the dumped DOM.
        var iv = setInterval(function() {
          var target = document.getElementById('settle-target');
          if (!target) return;
          if (!started) {
            htmx.ajax('GET', 'terminal', {target: target, swap: 'innerHTML'});
            started = true;
            return;
          }
          var box = target.querySelector('.htmxo-compose-textarea');
          if (!box) return;
          var bare = !target.querySelector(
            '.treebar-poller, .treebar-terminal-content');
          if (box.dataset.htmxoTaBound === '1' && bare) {
            document.body.dataset.settleSwaps = String(sawSwap);
            document.body.dataset.settleSettles = String(sawSettle);
            document.body.dataset.settleBound = '1';
            document.body.dataset.settleDone = '1';
            clearInterval(iv);
          }
        }, 50);
      });
    })();
    """))
end

function compose_settle_terminal()
    h.div(
        h.p("settled"; id="settle-done"),
        h.form(
            compose_box("message"; draft_key="settle-draft",
                placeholder="Message…");
            class="htmxo-compose-form");
        class="treebar-poller-inner treebar-terminal-content",
        data_htmxo_auto_terminal="")
end

@htmx struct ComposeSettleApp
    __page__(content) = htmx(
        h.main(content; id="settle-shell"),
        compose_settle_driver(); hyperscript_version=nothing, feedback=false,
        overlay=false)
    @get index() = h.div(; id="settle-target")
    @get terminal() = h.div(compose_settle_terminal(); class="treebar-poller")
end

# Live-refresh event-driven fixtures (snag event-driven-mor-fbd7ee77): a
# MARKED aggregate section with NO periodic trigger — refreshed from
# elsewhere, the roster-table shape — over a render that blocks until its
# own interim poller has been served. The test server counts INITIAL
# interims (non-poll requests whose body points at a `__htmxo_poll` URL);
# each slow render waits for its own count, so slow cycles stay slow with no
# wall-clock timing. Cycle 1 fires from a real button
# (`hx-get`/`hx-target`/`hx-swap`: the requester-carries-style shape);
# cycle 2 fires from `htmx.ajax` with an explicit `swap:` option. An
# UNMARKED control section refreshes the same way and is expected to flash:
# it proves the harness can see the interim the marker diverts.
const event_morph_interims = Ref(0)

reset_event_morph!() = (event_morph_interims[] = 0; nothing)

function event_morph_driver()
    h.script(Raw("""
    (function() {
      function sec() { return document.getElementById('event-morph'); }
      function plainWrap() { return document.getElementById('event-plain-wrap'); }
      function content(el) { return el ? el.textContent : ''; }
      window.addEventListener('load', function() {
        var phase = 1;
        // Latches, read back through the dumped DOM.
        var settledAtLoad = false;
        var held = true;        // marked target kept rows while BUSY, never mounted a poller
        var plainFlashed = false; // control DID mount an interim (the red control)
        var iv = setInterval(function() {
          var s = sec(), pw = plainWrap();
          if (s && s.hasAttribute('data-htmxo-live-settled')) settledAtLoad = true;
          // The marked target must never vanish: divert keeps the node and
          // the morph terminal preserves its id, so any absence is the
          // eviction this marker exists to prevent.
          if (!s) held = false;
          // Sample every tick: while the marked target is mid-refresh it
          // must hold rows and stay poller-free.
          if (s && s.hasAttribute('data-htmxo-live-busy')) {
            if (content(s).indexOf('rows') === -1) held = false;
            if (s.querySelector('.treebar-poller-inner')) held = false;
          }
          // The control morphs its interim in place (no marker, no divert),
          // so the poller-inner appears inside its stable wrapper. The
          // wrapper — not the section id, which the interim morph consumes —
          // is what makes the flash observable.
          if (pw && pw.querySelector('.treebar-poller-inner')) plainFlashed = true;
          if (!s || !pw) return;
          if (phase === 1 && settledAtLoad) {
            document.getElementById('event-btn').click();
            phase = 2;
          } else if (phase === 2 && content(s).indexOf('rows n=1') !== -1) {
            htmx.ajax('GET', 'panel?n=2', {target: s, swap: 'morph:outerHTML', source: s});
            phase = 3;
          } else if (phase === 3 && content(s).indexOf('rows n=2') !== -1) {
            var c = document.getElementById('event-plain');
            htmx.ajax('GET', 'control?n=1', {target: c || pw, swap: 'morph:outerHTML', source: c || pw});
            phase = 4;
          } else if (phase === 4 && content(pw).indexOf('rows n=1') !== -1) {
            clearInterval(iv);
            var b = document.body.dataset;
            b.evSettledAtLoad = settledAtLoad ? '1' : '0';
            b.evHeld = held ? '1' : '0';
            b.evPlainFlashed = plainFlashed ? '1' : '0';
            b.evDone = '1';
          }
        }, 25);
      });
    })();
    """))
end

function event_morph_section(n)
    # The marked target carries NO hx-* at all — exactly the roster-table
    # constraint (an inheritable hx-swap on the wrapper would retarget
    # nested self-polls). The morph extension rides the page wrapper.
    h.section("rows n=$n"; id="event-morph", data_htmxo_live="")
end

function event_plain_section(n)
    h.section("rows n=$n"; id="event-plain")
end

function event_morph_panel(n)
    while event_morph_interims[] < n
        sleep(0.01)
    end
    event_morph_section(n)
end

function event_plain_panel(n)
    while event_morph_interims[] < n + 2
        sleep(0.01)
    end
    event_plain_section(n)
end

@htmx struct LiveEventMorphApp
    __page__(content) = htmx(content; hyperscript_version=nothing,
        feedback=false, compose=false, thread=false, overlay=false,
        extra_head=(h.script(""; src=_LIVE_MORPH_EXT), event_morph_driver()))
    @get index() = h.div(; hx_ext="morph")(
        h.button("refresh"; id="event-btn", type="button",
            hx_get="panel?n=1", hx_target="#event-morph",
            hx_swap="morph:outerHTML", hx_trigger="click"),
        event_morph_section(0),
        h.div(; id="event-plain-wrap")(event_plain_section(0)))
    @get panel(; n::Int=1) = event_morph_panel(n)
    @get control(; n::Int=1) = event_plain_panel(n)
end

# Live-refresh ordering fixtures (snag refreshed-a-data-286f186f): ONE marked
# section refreshed by several requesters with different `view` params — the
# roster-table shape (its ↻ button and an in-table link both refetch the same
# body). Slow views block until the test server has served their own interim
# poller (so they always divert), and the gated ones additionally until the
# driver releases them, so "the older refresh resolves after the newer one"
# holds by construction, with no wall-clock timing. A held view renders at
# once (a direct answer) but the test server holds its RESPONSE until the
# browser releases it — from an `htmx:afterSwap` listener, since headless
# virtual time stands still while a fetch is pending — so an older direct
# answer arrives after a newer one has landed. The driver reads progress and
# releases views through the server's `/__race` hook.
const race_interims = Dict{String,Int}()
const race_released = Set{String}()
const race_done = Set{String}()
const race_sent = Set{String}()
const race_lock = ReentrantLock()

reset_race!() = lock(race_lock) do
    foreach(empty!, (race_interims, race_released, race_done, race_sent))
    nothing
end
race_interim!(view) = lock(() -> (race_interims[view] = get(race_interims, view, 0) + 1), race_lock)
race_release!(view) = lock(() -> push!(race_released, view), race_lock)
race_status() = lock(race_lock) do
    join(("$k=" * join(sort!(collect(s)), ",")
          for (k, s) in (("done", race_done), ("sent", race_sent))), "|")
end
# Hold a held view's response until the browser releases it. The bound only
# turns a driver that never releases into failed asserts instead of a server
# that cannot close.
function race_hold!(view)
    started = time()
    while !lock(() -> view in race_released, race_lock) && time() - started < 30
        sleep(0.01)
    end
    lock(() -> push!(race_sent, view), race_lock)
    nothing
end

const _RACE_SLOW = ("b", "e", "f")
const _RACE_GATED = ("b", "e")
const _RACE_HELD = ("g",)

# Driver helpers shared by the ordering fixtures: the live section `id` and
# the view it shows, the poller a diverted refresh is running in the reporter,
# a click on the `id-<view>` button, and the test server's progress.
function race_driver_prelude(id)
    """
      function sec() { return document.getElementById('$id'); }
      function view() { var m = /view=(\\w)/.exec(sec() ? sec().textContent : ''); return m ? m[1] : ''; }
      // The poller a diverted refresh is running in the reporter, if any.
      function polling() {
        return document.querySelector('.htmxo-live-reporter .treebar-poller-inner[hx-get*="__htmxo_poll"]');
      }
      function click(v) { document.getElementById('$id-' + v).click(); }
      var status = '', asking = false;
      function ask() {
        if (asking) return;
        asking = true;
        fetch('/__race?op=status').then(function(r) { return r.text(); })
          .then(function(t) { status = t; asking = false; });
      }
      // Whether the server lists view `v` under `what` (done / sent).
      function has(what, v) {
        var parts = status.split('|');
        for (var i = 0; i < parts.length; i++) {
          if (parts[i].indexOf(what + '=') === 0)
            return parts[i].slice(what.length + 1).split(',').indexOf(v) !== -1;
        }
        return false;
      }
      function finished(v) { return has('done', v); }
    """
end

function race_driver()
    h.script(Raw("""
    (function() {
    $(race_driver_prelude("race"))
      function token() {
        var p = polling();
        var m = p && /[?&]__htmxo_operation=([^&#]+)/.exec(p.getAttribute('hx-get') || '');
        return m ? m[1] : null;
      }
      // Interim operation tokens per view, as the browser received them.
      var interims = {};
      document.addEventListener('htmx:beforeSwap', function(evt) {
        var d = evt.detail, p = (d.pathInfo && d.pathInfo.finalRequestPath) || '';
        if (p.indexOf('__htmxo_poll') !== -1) return;
        var v = /view=(\\w)/.exec(p), t = /__htmxo_operation=([^&#"]+)/.exec(d.serverResponse || '');
        if (v && t) (interims[v[1]] = interims[v[1]] || []).push(t[1]);
      });
      // Scenario 3's held older answer (g) goes out only once the newer one
      // (h) has landed. Released from the swap itself: no timer runs while
      // g's fetch is pending.
      var gReleased = false;
      document.addEventListener('htmx:afterSwap', function() {
        if (!gReleased && view() === 'h') {
          gReleased = true;
          fetch('/__race?op=release&view=g');
        }
      });
      window.addEventListener('load', function() {
        var phase = 1, wait = 0, tokE = null, b = document.body.dataset;
        // Unbounded phases (the suite norm): a stuck phase leaves its flags
        // absent and the asserts fail on the dumped DOM.
        var iv = setInterval(function() {
          var s = sec();
          if (!s) return;
          ask();
          if (wait > 0) { wait--; return; }
          if (phase === 1 && s.hasAttribute('data-htmxo-live-settled')) {
            click('b'); phase = 2;
          } else if (phase === 2 && polling() && s.hasAttribute('data-htmxo-live-busy')) {
            // Scenario 1: b diverted and is pending; a newer FAST request
            // swaps straight in.
            click('c'); phase = 3;
          } else if (phase === 3 && view() === 'c') {
            fetch('/__race?op=release&view=b'); phase = 4;
          } else if (phase === 4 && finished('b') && !polling()) {
            // b's operation finished after c had landed; give any still
            // running poll loop time to deliver it.
            wait = 12; phase = 5;
          } else if (phase === 5) {
            b.raceFirst = view();
            click('e'); phase = 6;
          } else if (phase === 6 && polling() && (interims.e || []).length >= 1) {
            // Scenario 2: e diverted; the SAME request fires again.
            tokE = token(); click('e'); phase = 7;
          } else if (phase === 7 && (interims.e || []).length >= 2) {
            wait = 12; phase = 8;
          } else if (phase === 8) {
            b.raceRefireKept = token() === tokE ? '1' : '0';
            b.raceRefireDistinct = interims.e[0] !== interims.e[1] ? '1' : '0';
            // A newer, DIFFERENT request that also diverts.
            click('f'); phase = 9;
          } else if (phase === 9 && (interims.f || []).length >= 1) {
            wait = 12; phase = 10;
          } else if (phase === 10) {
            fetch('/__race?op=release&view=e'); phase = 11;
          } else if (phase === 11 && finished('e') && finished('f') && !polling()) {
            wait = 12; phase = 12;
          } else if (phase === 12) {
            b.raceSecond = view();
            // Scenario 3: two direct answers out of order — g is sent first
            // but its response is held; the newer h swaps in, then g arrives.
            click('g'); click('h'); phase = 13;
          } else if (phase === 13 && has('sent', 'g')) {
            wait = 12; phase = 14;
          } else if (phase === 14) {
            b.raceThird = view();
            b.raceBusyLeft = s.hasAttribute('data-htmxo-live-busy') ? '1' : '0';
            b.raceDone = '1';
            clearInterval(iv);
          }
        }, 25);
      });
    })();
    """))
end

race_section(view) = h.section("view=$view"; id="race", data_htmxo_live="")

function race_panel(view; section=race_section)
    if view in _RACE_SLOW
        while lock(() -> get(race_interims, view, 0), race_lock) < 1
            sleep(0.01)
        end
    end
    if view in _RACE_GATED
        while !lock(() -> view in race_released, race_lock)
            sleep(0.01)
        end
    end
    lock(() -> push!(race_done, view), race_lock)
    section(view)
end

@htmx struct LiveRaceApp
    __page__(content) = htmx(content; hyperscript_version=nothing,
        feedback=false, compose=false, thread=false, overlay=false,
        extra_head=(h.script(""; src=_LIVE_MORPH_EXT), race_driver()))
    @get index() = h.div(; hx_ext="morph")(
        (h.button(v; id="race-$v", type="button", hx_get="race?view=$v",
            hx_target="#race", hx_swap="morph:outerHTML")
         for v in ("b", "c", "e", "f", "g", "h"))...,
        race_section("a"))
    @get race(; view::String="a") = race_panel(view)
end

# A consumer gate's skip counts as the newest answer (snag
# newest-wins-igno-42687134): the race section again, carrying a content hash,
# under the KB chat's `htmx:beforeSwap` gate, which skips an answer whose hash
# matches what is shown. A slow refresh (b) diverts; a newer fast answer (c)
# carries the shown hash, so the gate skips it — what is shown IS c's answer —
# and b's older terminal must not land afterwards. The control: a newer answer
# htmx itself does not swap (z, a 204 from the test server) is no consumer
# skip, so the refresh running then (e) still lands. Released through the same
# `/__race` hook, with b and e gated slow views.
veto_section(view) = h.section("view=$view"; id="veto", data_htmxo_live="",
    data_hash=view in ("a", "c") ? "same" : view)

function veto_driver()
    h.script(Raw("""
    (function() {
    $(race_driver_prelude("veto"))
      var skipped = {}, answered = {};
      document.addEventListener('htmx:afterRequest', function(evt) {
        var p = (evt.detail.pathInfo && evt.detail.pathInfo.finalRequestPath) || '';
        var v = /view=(\\w)/.exec(p);
        if (v && p.indexOf('__htmxo_poll') === -1) answered[v[1]] = true;
      });
      window.addEventListener('load', function() {
        // The gate, on the document and registered after the page's scripts,
        // so it runs after every listener of the live refresh.
        document.addEventListener('htmx:beforeSwap', function(e) {
          var d = e.detail || {}, t = d.target;
          if (!t || t.id !== 'veto' || typeof d.serverResponse !== 'string') return;
          var tpl = document.createElement('template');
          tpl.innerHTML = d.serverResponse;
          var root = tpl.content.querySelector('#veto');
          if (!root) return;  // an interim poller: the live refresh diverts it
          if (root.getAttribute('data-hash') === t.getAttribute('data-hash')) {
            d.shouldSwap = false;
            var v = /view=(\\w)/.exec(root.textContent);
            if (v) skipped[v[1]] = true;
          }
        });
        var phase = 1, wait = 0, b = document.body.dataset;
        function quiet(s) { return !polling() && !s.hasAttribute('data-htmxo-live-busy'); }
        // Unbounded phases (the suite norm): a stuck phase leaves its flags
        // absent and the asserts fail on the dumped DOM.
        var iv = setInterval(function() {
          var s = sec();
          if (!s) return;
          ask();
          if (wait > 0) { wait--; return; }
          if (phase === 1 && s.hasAttribute('data-htmxo-live-settled')) {
            click('b'); phase = 2;
          } else if (phase === 2 && polling() && s.hasAttribute('data-htmxo-live-busy')) {
            // b diverted and is pending; a newer fast answer repeats what is
            // shown, and the gate skips it.
            click('c'); phase = 3;
          } else if (phase === 3 && answered.c) {
            b.vetoSkipped = skipped.c ? '1' : '0';
            // c is handled: b's refresh has nothing left to deliver.
            b.vetoFreed = quiet(s) ? '1' : '0';
            fetch('/__race?op=release&view=b'); phase = 4;
          } else if (phase === 4 && finished('b') && !polling()) {
            // b's operation finished; give a still-running poll loop time to
            // deliver it.
            wait = 12; phase = 5;
          } else if (phase === 5) {
            b.vetoFirst = view();
            click('e'); phase = 6;
          } else if (phase === 6 && polling() && s.hasAttribute('data-htmxo-live-busy')) {
            click('z'); phase = 7;
          } else if (phase === 7 && answered.z) {
            // htmx swaps no 204, and no consumer skipped it: e keeps running.
            b.vetoKept = quiet(s) ? '0' : '1';
            fetch('/__race?op=release&view=e'); phase = 8;
          } else if (phase === 8 && finished('e') && !polling()) {
            wait = 12; phase = 9;
          } else if (phase === 9) {
            b.vetoSecond = view();
            b.vetoBusyLeft = s.hasAttribute('data-htmxo-live-busy') ? '1' : '0';
            b.vetoDone = '1';
            clearInterval(iv);
          }
        }, 25);
      });
    })();
    """))
end

@htmx struct LiveVetoApp
    __page__(content) = htmx(content; hyperscript_version=nothing,
        feedback=false, compose=false, thread=false, overlay=false,
        extra_head=(h.script(""; src=_LIVE_MORPH_EXT), veto_driver()))
    @get index() = h.div(; hx_ext="morph")(
        (h.button(v; id="veto-$v", type="button", hx_get="veto?view=$v",
            hx_target="#veto", hx_swap="morph:outerHTML")
         for v in ("b", "c", "e", "z"))...,
        veto_section("a"))
    @get veto(; view::String="a") = race_panel(view; section=veto_section)
end

@htmx struct MultiVerbPolicyApp
    @options mode = (:raw, :json)
    @get exchange(; mode::Symbol=:raw)::MIMEResponse =
        MIMEResponse("text/plain", "get:$(mode)")
    @options count = (1, 2)
    @post exchange(; count::Int=1) =
        h.p("post:$(count)")
end

# Mutation routes deliberately share one property name with a GET. This pins
# freshness to the selected verb declaration: making DynamicObjects' name-wide
# `_never_cache` trait true would also disable the GET cache.
const mutation_verb_runs = Dict{Symbol,Int}()

function reset_mutation_verbs!()
    empty!(mutation_verb_runs)
    nothing
end

function mutation_verb_hit!(verb::Symbol, child)
    runs = get(mutation_verb_runs, verb, 0) + 1
    mutation_verb_runs[verb] = runs
    h.p("$(lowercase(String(verb))):$runs child:$child")
end

@htmx struct MutationVerbApp
    cached_child = begin
        mutation_verb_runs[:CHILD] = get(mutation_verb_runs, :CHILD, 0) + 1
        mutation_verb_runs[:CHILD]
    end
    @get mutation_probe() = mutation_verb_hit!(:GET, cached_child)
    @post mutation_probe() = mutation_verb_hit!(:POST, cached_child)
    @put mutation_probe() = mutation_verb_hit!(:PUT, cached_child)
    @patch mutation_probe() = mutation_verb_hit!(:PATCH, cached_child)
    @delete mutation_probe() = mutation_verb_hit!(:DELETE, cached_child)
end

# One declaration owns its semantic input, route, disk materialization, and
# progress policy. The typed call LHS exercises the route-return annotation
# parser while leaving the annotation visible to DynamicObjects.
@htmx struct StackedSemanticRoute
    __cache_base__ = tempdir()
    @options count = (1, 2, 3)
    @get @mmap @progress model(; count::Int=2)::Vector{Float64} =
        collect(1.0:count)
end

# --- Navigation / reflection-graph fixtures --------------------------------
#
# A three-level mount chain with a computed dependency at the leaf, one node
# whose `__page__` asks for navigation and one whose `__page__` does not. The
# pair is the point: the framework must thread navigation into the first and
# leave the second byte-identical.

@htmx struct NavLeaf
    """The number this leaf reports."""
    value::Int = 7
    doubled = 2 * value
    @get index() = string(doubled)
end

@htmx struct NavSection
    label::String = "sec"
    @include leaf = NavLeaf()
    @get index() = "section $label"
    @post act(; note="") = "acted $note"
end

# `EditorRoutes` is only reachable through a parent supplying `editor` and
# `container_id`, so the mount point's own URL can only be asserted from a real
# mount. A `GitRepo` handle, not a stub: the snag this pins was reproduced on
# real handles and a stub would not exercise `current_content`/`current_version`.
const EDITOR_MOUNT_DIR = mktempdir()

@htmx struct EditorMountRoot
    editor       = GitRepo(EDITOR_MOUNT_DIR).editor("known_issues.md";
                                                    default_content="# Known issues\n")
    container_id = "editor-mount"
    @include editor_routes = EditorRoutes(; rows=4)
    @get index() = h.div(; id=container_id)("editor host")
end

"""An application root used for navigation and reflection tests."""
@htmx struct NavRoot
    @include section = NavSection()
    @include reflect = ReflectionRoutes(; root=NavRoot)
    @include schema = SchemaRoutes(; root=NavRoot)
    __page__(content; navigation=nothing) =
        h.div(h.nav(isnothing(navigation) ? "NONAV" : "NAV:" * navigation.current.path),
              content)
    @get index() = "root"
end

# Generic application-architecture fixture. It deliberately knows nothing
# about any downstream domain package: ordinary DO declarations, a nested
# HTMXO mount, one materialized artifact and the opt-in ReflectionRoutes bundle
# exercise the complete reusable seam.
const ARCHITECTURE_COMPUTES = Ref(0)

"""A reusable nested worker with source and an artifact declaration."""
@htmx struct ArchitectureLeaf
    __cache_base__ = tempdir()
    "The source value used by the worker."
    input::Int = 3
    "An intentionally observable lazy declaration."
    expensive = (ARCHITECTURE_COMPUTES[] += 1; input * 2)
    "Build the worker's durable export."
    @get @mmap artifact()::Vector{Int} = [expensive]
end

"""A generic application root for declaration-graph composition tests."""
@htmx struct ArchitectureRoot
    "The root value remains lazy while reflection and observation run."
    seed::Int = 5
    summary = (ARCHITECTURE_COMPUTES[] += 1; seed + 1)
    @include worker = ArchitectureLeaf()
    "Show the root without evaluating its summary."
    @get index() = string(seed)
end

const ARCHITECTURE_TARGET = ArchitectureRoot()

@htmx struct ArchitectureExplorerHost
    @include architecture = ReflectionRoutes(;
        root=ArchitectureRoot, target=ARCHITECTURE_TARGET)
    __page__(content) = htmx(h.main(class="container-fluid")(content);
                             pico_version="2")
    @get index() = "explorer host"
end

# Same shape, but the page wrapper never declared `navigation`. Nothing may be
# passed to it.
@htmx struct NavPlainRoot
    @include section = NavSection()
    __page__(content) = h.div(h.nav("PLAIN-SHELL"), content)
    @get index() = "plainroot"
end

# A two-level page chain. Both nodes wrap, and each must receive the navigation
# of ITS OWN node — the outer shell sees the root, the inner sees the child —
# rather than one record computed at the leaf and shared up the chain.
@htmx struct NavChainChild
    __page__(content; navigation=nothing) =
        h.section(h.span("INNER:" *
                         (isnothing(navigation) ? "none" : navigation.current.path)),
                  content)
    @get index() = "child-body"
end

@htmx struct NavChainRoot
    @include child = NavChainChild()
    __page__(content; navigation=nothing) =
        h.div(h.span("OUTER:" *
                     (isnothing(navigation) ? "none" : navigation.current.path)),
              content)
    @get index() = "root-body"
end

# A three-level page chain for PARTIAL swaps. Every level tags its own chrome,
# so a response body names exactly which wrappers it carries. The indexed mount
# is the sibling case: `/section/item/a` and `/section/item/b` are the same
# level but different mount prefixes, so switching between them brings new
# chrome even though nothing about the chain's shape changed.

@htmx struct SwapView
    key::String
    __page__(content) = h.div(h.nav("VIEW-CHROME:" * key), content)
    @get index() = "view-body"
    @get detail() = "detail-body"
end

@htmx struct SwapSection
    @include view = SwapView("v")
    @include item(key::String) = SwapView(key)
    __page__(content) = h.section(h.nav("SECTION-CHROME"), content)
    @get index() = "section-body"
end

@htmx struct SwapRoot
    @include section = SwapSection()
    __page__(content) = h.div(h.nav("ROOT-CHROME"), content)
    @get index() = "root-body"
end

# A page wrapper that slurps. It cannot error on an extra keyword, so the
# framework is free to pass navigation through.
@htmx struct NavSlurpRoot
    @include section = NavSection()
    __page__(content; kwargs...) =
        h.div(h.nav(haskey(kwargs, :navigation) ? "SLURP-GOT-NAV" : "SLURP-NONE"), content)
    @get index() = "slurproot"
end

# A wrapper may ask for MORE than one navigation level: the framework reads the
# declared `navigation_depth` default and threads navigation at that depth, so
# a rail can render grandchildren without calling `navigation` itself.
@htmx struct NavDepthGreat
    @get index() = "great-body"
end

@htmx struct NavDepthGrandchild
    @include great = NavDepthGreat()
    @get index() = "grandchild-body"
end

@htmx struct NavDepthChild
    @include grandchild = NavDepthGrandchild()
    __page__(content; navigation=nothing, navigation_depth=2) =
        h.section(h.span("DEPTH2:" * string(length(navigation.descendants)) * ":" *
                         string(isempty(navigation.descendants) ? -1 :
                                length(navigation.descendants[1].children))),
                  content)
    @get index() = "child-body"
end

@htmx struct NavDepthRoot
    @include child = NavDepthChild()
    __page__(content; navigation=nothing) = h.div(content)
    @get index() = "root-body"
end

# One level is still the contract when nothing is declared: the threaded
# navigation lists children whose `children` are always empty.
@htmx struct NavDepth1Child
    @include grandchild = NavDepthGrandchild()
    __page__(content; navigation=nothing) =
        h.section(h.span("DEPTH1:" * string(length(navigation.descendants)) * ":" *
                         string(isempty(navigation.descendants) ? -1 :
                                length(navigation.descendants[1].children))),
                  content)
    @get index() = "child-body"
end

@htmx struct NavDepth1Root
    @include child = NavDepth1Child()
    __page__(content; navigation=nothing) = h.div(content)
    @get index() = "root-body"
end

# A depth that is not a nonnegative Integer refuses loudly instead of
# silently rendering one level.
@htmx struct NavDepthBadChild
    @include grandchild = NavDepthGrandchild()
    __page__(content; navigation=nothing, navigation_depth="two") = content
    @get index() = "child-body"
end

@htmx struct NavDepthBadRoot
    @include child = NavDepthBadChild()
    __page__(content; navigation=nothing) = h.div(content)
    @get index() = "root-body"
end

# --- Resource fixtures ------------------------------------------------------

struct NoteDraft
    title::String
    body::String
end

# A real Base-shaped store, plus a deliberately inert value standing in for the
# stub-backed collections a mock uses. The inert one must survive construction
# and route registration untouched.
struct InertCollection end

# The store lives OUTSIDE the root. Under the default `:request` root scope the
# root is reconstructed per request, so a collection declared as a root property
# is a fresh object on every request and a write in one request is invisible to
# the next. That is root-lifetime semantics, not a `Resource` question — a
# `Resource` is a view over whatever collection it is handed, and it is the
# application's job to hand it one that outlives a request (a module-level
# store, a `RootProvider(...; scope=:session)`, a database handle, a directory).
const NOTE_STORE = Dict{String,NoteDraft}()

_reset_note_store!() = (empty!(NOTE_STORE);
                        NOTE_STORE["a"] = NoteDraft("A", "first"); NOTE_STORE)

@htmx struct ResourceApp
    notes = NOTE_STORE
    @include note = Resource(notes; input=NoteDraft, name="note",
                             policy=ResourcePolicy(; key=context -> context.draft.title))
    @include stub = Resource(InertCollection(); input=NoteDraft, name="stub")
    @get index() = "resource-root"
end


# --- Callable-value page wrapper --------------------------------------------
#
# The concise form an application actually writes: `__page__ = shell(...)`,
# whose VALUE is callable and takes `navigation`. The property itself declares
# no signature, so only the value can answer the question.

struct MockPage
    label::String
end
(page::MockPage)(content; navigation=nothing) =
    string(page.label, "|nav=", isnothing(navigation) ? "none" :
           join([child.name for child in navigation.descendants], ","), "|", content)

struct BluntPage end
(page::BluntPage)(content) = string("blunt|", content)

@htmx struct ValuePageLeaf
    @get index() = "leaf"
end

@htmx struct ValuePageRoot
    __page__ = MockPage("shell")
    @include section = ValuePageLeaf()
    @get index() = "value-root"
end

@htmx struct BluntPageRoot
    __page__ = BluntPage()
    @include section = ValuePageLeaf()
    @get index() = "blunt-root"
end

@htmx struct IndexedMountChild
    key::String
    @get index() = "child $key"
    @get extra() = "extra $key"
end

@htmx struct IndexedMountRoot
    @get index() = "indexed-root"
    @include item(key::String) = IndexedMountChild(key)
end

# An indexed `@include` whose inline body declares exactly ONE route. The
# short-form unwrap discriminates on statement COUNT, so this shape used to be
# mistaken for `@include index(id) = SomeChild(id)`, leaving a bare `@delete`
# macrocall behind for real macro expansion — reported as
# `UndefVarError: @delete not defined`, naming a marker that is not an exported
# macro and pointing nowhere near the include that swallowed it.
@htmx struct SingleRouteIncludeRoot
    @get index() = "single-route-root"
    @include flags = begin
        @get index() = "flags"
        @include index(id::String) = begin
            @delete index() = "deleted $id"
        end
    end
end

# --- Indexed selection by domain candidate ----------------------------------
#
# A node-valued mount and an enum-valued one. A node's `key` is its default
# stable wire identity; no broad Base.string/parse override is required.

abstract type AbstractDomainNode end

struct DomainNode <: AbstractDomainNode
    key::Symbol
    payload::String
end

HTMXObjects.semantic_card(node::DomainNode) = begin
    state = node.key === :model_13 ? :blocked : :available
    SemanticCard(
        "Model $(node.key)",
        SemanticFields(family="test family", execution_source="fixture"),
        SemanticCode(:stan, "response ~ $(node.payload)"),
        SemanticStatus(state; detail="Sampling $(state)"),
    )
end

@enum SelStage draft review final

@htmx struct DomainChild
    node::Any
    @get index() = string("node=", node.key, " payload=", node.payload)
end

@htmx struct StageChild
    stage::Any
    @get index() = string("stage=", stage, "::", typeof(stage))
end

@htmx struct DomainRoot
    catalogue = AbstractDomainNode[DomainNode(:synthetic_depot, "depot"),
                                   DomainNode(:real_survey, "survey")]
    @options(node) = catalogue
    @include dataset(node::AbstractDomainNode) = DomainChild(node)
    # No `@options`: the enum's instances ARE the domain.
    @include compilation(stage::SelStage) = StageChild(stage)
    @include chains(chain::Integer) = StageChild(chain)
    @get index() = "domain-root"
end

@htmx struct DomainParamRoot
    @param source::Symbol = :depot
    @options(source) = (:depot, :survey)
    catalogue = source === :depot ?
        AbstractDomainNode[DomainNode(:synthetic_depot, "depot")] :
        AbstractDomainNode[DomainNode(:real_survey, "survey")]
    @param node::AbstractDomainNode = first(catalogue)
    @options(node) = catalogue
    @get index() = string("node=", node.key, " payload=", node.payload)
end

@htmx struct SemanticNodeRun
    run::Symbol
    @get inspect() = string("run=", run)
end

@htmx struct SemanticNodeParamApp
    catalogue = HTMXObjects.DynamicObjects.option_domain(
        DomainNode(Symbol("model_$(index)"), "payload $(index)") => "Model $(index)"
        for index in 1:13
    )
    @param model::AbstractDomainNode = first(catalogue)
    @options(model) = catalogue
    __page__(content) = h.html(h.body(
        h.nav(h.a("Pipeline"; href=query_url("/pipeline"; model=model))),
        content,
    ))
    @get index() = string("model=", model.key)

    # The whole graph is intentionally not compilable until a run is selected;
    # custom placement of the root operation must remain available regardless.
    @include runs(run::Symbol) = SemanticNodeRun(run)
end

# A page that MOUNTS the card presentation, so a request can observe what the
# response pipeline does to it. Projecting `semantic_card(value)` directly
# proves the node projects; only a route read can prove the PAGE keeps it. The
# hand-rolled panel is the control: it is the kind of leftover markup that made
# a card-free markdown body look non-empty.
@htmx struct SemanticCardPageApp
    catalogue = HTMXObjects.DynamicObjects.option_domain(
        DomainNode(Symbol("model_$(index)"), "payload $(index)") => "Model $(index)"
        for index in 1:3
    )
    @param model::AbstractDomainNode = first(catalogue)
    @options(model) = catalogue
    @get index() = h.div(
        h.section(h.h2("Hand-rolled panel"), h.p("selected=$(model.key)")),
        operation_form(__self__, :index;
                       verb=:GET, navigate=true, presentation=:cards),
    )
end

# A typed computed property whose type is an ordinary Julia type, not a node.
# `paginate::Bool = false` registers with DynamicObjects' analyzer hook, so a
# route walk reading that hook raw would try to descend into `Bool`.

@htmx struct BoolPropRoot
    paginate::Bool = false
    @get index() = string("paginate=", paginate)
end

# Fixture for in-process `dispatch` (snag `in-process-route-ccc2f1cc`):
# distinct route names keep its paths off every other fixture's on the
# shared test router. `dplot` carries a docstring: `render_text` inlines
# undocumented nodes, so only a documented route lets the parenting test
# distinguish attach from miss.
const DPARENT_SEEN = Ref{Any}(nothing)

# Ambient dispatch-parent probes (todo `0ienez7`, companion of Treebars
# `b4c2182`): a slow IP whose compute route bodies nest through a BARE
# `polling_fetchindex` (no `parent=` — the request rides along as
# `req=__req__`, the shape the one-liner already uses). The 0.5 s compute
# lets a concurrent monitor observe the attach mid-flight; `dispatch`
# itself blocks until the body completes, so the monitor, not a gate,
# is what makes the attach observable.
import Treebars
using HTMXObjects: DynamicObjects

DynamicObjects.@dynamicstruct struct _AmbientSlowIP
    __status__ = Treebars.initialize_progress!(:state; description="ambient-ip")
    index(key::String) = begin
        sleep(0.5)
        "computed:$key"
    end
end
const _DAMBIENT_IP_INSTANCE = _AmbientSlowIP()
const _DAMBIENT_IP = getproperty(_DAMBIENT_IP_INSTANCE, :index)

const DAMBIENT_SEEN = Ref{Any}(:unset)
const DNESTED_SEEN = Ref{Any}(:unset)

@htmx struct DispatchProbeApp
    @param tag::String = "untagged"
    "Dispatch probe plot."
    @get dplot(name::String; smooth::Int=1) = h.div("plot:$name:$tag:smooth=$smooth")
    @get dmulti(; ids::Vector{Int}=Int[]) = h.p(join(ids, ","))
    @post dsubmit(; label::String="none") = h.p("submitted:$label")
    @get dboom() = error("boom-dispatch-probe")
    # `dispatch_parent` probe (snag `consume-landed-t-ea068eff`): records
    # the accessor's value so the test can assert identity with the node
    # the `dispatch` caller passed (or `nothing` off `dispatch`).
    @get dparent() = (DPARENT_SEEN[] = dispatch_parent(__req__);
                      h.div("ok"))
    # Ambient dispatch-parent probes: `dambient` nests the bare slow-IP
    # poller; `ddetached` is the explicit-`nothing` control; `dshadow`
    # records what the request carries, then nests an in-process `dispatch`
    # WITHOUT `parent`; `dinner` records the same and runs the bare poller.
    @get dambient(key::String) = Treebars.polling_fetchindex(
        _DAMBIENT_IP, key; sync=true, req=__req__) do rv
        h.div("ambient:$rv")
    end
    @get ddetached(key::String) = Treebars.polling_fetchindex(
        _DAMBIENT_IP, "detached-$key"; sync=true, req=__req__, parent=nothing) do rv
        h.div("detached:$rv")
    end
    @get dshadow(key::String) = begin
        DAMBIENT_SEEN[] = dispatch_parent(__req__)
        r = dispatch(:GET, "/dinner/$key"; headers=["Accept" => "text/markdown"])
        h.div("shadow:$(r.status)")
    end
    @get dinner(key::String) = begin
        DNESTED_SEEN[] = dispatch_parent(__req__)
        Treebars.polling_fetchindex(
            _DAMBIENT_IP, "shadow-$key"; sync=true, req=__req__) do rv
            h.div("inner:$rv")
        end
    end
end

# Request-scoped static export (`dispatch(...; static=)`): query-identified
# figures whose `hx-get` targets another query-identified figure, non-GET
# controls, page chrome with a query link, a gated slow route (forced blocking
# vs the app's default `:auto` poller), and the two finished-response shapes a
# static dispatch refuses. Distinct `sx*` names keep the paths off every other
# fixture's on the shared test router.
const static_gate = Ref{Base.Event}(Base.Event())
reset_static_gate!() = (static_gate[] = Base.Event(); nothing)
release_static_gate!() = notify(static_gate[])

@htmx struct StaticExportApp
    __page__(content) = htmx(
        h.main(h.nav(h.a("home"; href=query_url(__self__/"sxfig"; doc="d", name="home"))),
               content);
        htmx_version=nothing, hyperscript_version=nothing, overlay=false)
    @get sxfig(; doc::String="d", name::String="a") = h.div(
        h.p("figure:$doc:$name"),
        h.div(; hx_get=query_url(__self__/"sxfig"; doc, name="$name-inner"),
              hx_trigger="load"),
        h.button("Rerun"; hx_post=__self__/"sxrun"),
        h.form(h.input(; name="x"); hx_put=__self__/"sxrun"),
        h.a("detail"; href=query_url(__self__/"sxfig"; doc, name="detail"));
        id="sx-$name")
    "Static export slow embed."
    @get sxslow(key::String) = (wait(static_gate[]); h.p("slow:$key"))
    @get sxraw() = HTTP.Response(200, "raw")
    @get sxmime() = MIMEResponse("application/json", "{}")
    @post sxrun() = h.p("ran")
    # A plot-like embed: the geometry address sits in a script's JSON payload,
    # where the static walk cannot see it, beside the same address as a `src`.
    @get sxmap() = h.div(
        h.div(; id="sx-map"),
        h.script(Raw("embed('sx-map', {\"data\":{\"url\":\"" *
                     static_url(__req__, __self__/"sxraster") * "\"}});")),
        h.img(; src=__self__/"sxraster"))
    @direct @get sxraster() = MIMEResponse("application/geo+json",
                                           "{\"type\":\"FeatureCollection\",\"features\":[]}")
end

# `live_thread` fixture: messages 1..n keyed by index, the newest `final_lag`
# kept live, pages of 10. State is module-level (not a memoized property), so
# every `@fresh` route sees the current list.
const LIVE_THREAD = (messages=String[], version=Ref(0))
function reset_live_thread!(n=30)
    empty!(LIVE_THREAD.messages)
    append!(LIVE_THREAD.messages, ["message $i" for i in 1:n])
    LIVE_THREAD.version[] += 1
    nothing
end
_lt_item(i) = string(i) => h.p(class="lt-msg")(LIVE_THREAD.messages[i])
_lt_cursor(lo) = lo > 1 ? string(lo) : nothing
_lt_version() = string(LIVE_THREAD.version[])

@htmx struct LiveThreadApp
    __page__(content) = htmx(content; htmx_version=nothing, hyperscript_version=nothing, overlay=false)

    @fresh @direct @get index() = let n = length(LIVE_THREAD.messages), lo = max(1, n - 9)
        h.div(
            h.style(".lt-msg { margin: 0; padding: 20px 8px; } body { margin: 0; }"),
            live_thread(_lt_item.(lo:n); id="lt", older_url=__self__/"older",
                        tail_url=__self__/"tail", cursor=_lt_cursor(lo), since=string(n),
                        version=_lt_version(), poll="200ms", height="300px"),
            h.script(Raw(get(ENV, "HTMXO_LIVE_THREAD_DRIVER", ""))),
        )
    end
    @fresh @direct @get older(; before::String) = let hi = parse(Int, before) - 1, lo = max(1, hi - 9)
        live_thread_page(_lt_item.(lo:hi); cursor=_lt_cursor(lo))
    end
    @fresh @direct @get tail(; since::String="", v::String="") =
        v == _lt_version() ? live_thread_unchanged() :
            let i = parse(Int, since), n = length(LIVE_THREAD.messages)
                live_thread_tail(_lt_item.(i+1:n); since=string(n), version=_lt_version())
            end
    @post append() = (push!(LIVE_THREAD.messages, "message $(length(LIVE_THREAD.messages) + 1)");
                      LIVE_THREAD.version[] += 1; h.p("ok"))
end

end # @testmodule HTMXOTestFixtures

@testmodule HTMXOBoolRadioFixtures begin
using HTMXObjects

export BoolRadioApp

@htmx struct BoolRadioApp
    @get run(; flag::Bool=false) = string(flag)
end

end # @testmodule HTMXOBoolRadioFixtures

# --- Tests ---

"""
Checks the core HTML conversion contract for nodes, arrays, literal HTML, and
out-of-band swap pairs. These are the values route handlers most commonly
return to the response pipeline.
"""
@testitem "auto - HTML rendering" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    result = auto(h.div("hello"); wrap=identity)
    @test contains(result, "<div>")
    @test contains(result, "hello")
    @test auto("<p>test</p>"; wrap=identity) == "<p>test</p>"
    result = auto([h.p("a"), h.p("b")]; wrap=identity)
    @test contains(result, "<p>a</p>")
    @test contains(result, "<p>b</p>")
    result = auto(h.span("new") => "my-id"; wrap=identity)
    @test contains(result, "id=\"my-id\"")
    @test contains(result, "hx-swap-oob")
    @test contains(result, "new")
end

@testitem "to_response" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    resp = to_response(h.div("hello"))
    @test resp.status == 200
    @test contains(String(resp.body), "<div>")
    @test any(p.first == "Content-Type" && contains(p.second, "text/html")
              for p in resp.headers)
    resp = to_response("<p>test</p>")
    @test resp.status == 200
    @test String(resp.body) == "<p>test</p>"
    resp = to_response([h.p("a"), h.p("b")])
    @test contains(String(resp.body), "<p>a</p>")
    orig = HTTP.Response(201; body="custom")
    @test to_response(orig) === orig
end

@testitem "post_form/get_form children render before the submit button" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    html(node) = sprint(show, MIME"text/html"(), node)
    before(s, a, b) = first(findfirst(a, s)) < first(findfirst(b, s))
    form = post_form("/submit", h.div("FIELD-ONE"), h.div("FIELD-TWO"); label="Go")
    s = html(form)
    @test before(s, "FIELD-ONE", "Go</button>")
    @test before(s, "FIELD-TWO", "Go</button>")
    # The returned form is complete: calling it again appends AFTER the button
    # (generic Node call semantics), it does not insert before it.
    curried = post_form("/submit"; label="Go")(h.div("FIELD-ONE"))
    c = html(curried)
    @test before(c, "Go</button>", "FIELD-ONE")
    g = html(get_form("/q", h.div("Q"); label="Go"))
    @test contains(g, "hx-get=\"/q\"")
    @test before(g, "<div>Q</div>", "Go</button>")
end

@testitem "HTMX request header inspection" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    htmx_req = HTTP.Request("GET", "/",
        ["HX-Request" => "true", "HX-Target" => "#result",
         "HX-Trigger" => "btn", "HX-Current-URL" => "http://localhost/",
         "HX-Boosted" => "true", "HX-Prompt" => "yes"])
    @test is_htmx(htmx_req)
    @test hx_target(htmx_req) == "#result"
    @test hx_trigger(htmx_req) == "btn"
    @test hx_current_url(htmx_req) == "http://localhost/"
    @test hx_boosted(htmx_req)
    @test hx_prompt(htmx_req) == "yes"
    plain_req = HTTP.Request("GET", "/")
    @test !is_htmx(plain_req)
    @test hx_target(plain_req) == ""
    @test !hx_boosted(plain_req)
end

@testitem "hx_response headers" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    base = h.div("content")
    # The value renders when HTMXObjects answers; `to_response` renders it here.
    @test hx_response(base) isa HTMXObjects.HXResponse
    resp = to_response(hx_response(base; trigger="myEvent"))
    @test HTTP.header(resp, "HX-Trigger") == "myEvent"
    resp = to_response(hx_response(base; push_url="/new-path"))
    @test HTTP.header(resp, "HX-Push-Url") == "/new-path"
    resp = to_response(hx_response(base; replace_url="/replaced"))
    @test HTTP.header(resp, "HX-Replace-Url") == "/replaced"
    resp = to_response(hx_response(base; redirect="/other"))
    @test HTTP.header(resp, "HX-Redirect") == "/other"
    resp = to_response(hx_response(base; refresh=true))
    @test HTTP.header(resp, "HX-Refresh") == "true"
    resp = to_response(hx_response(base; retarget="#foo", reswap="outerHTML"))
    @test HTTP.header(resp, "HX-Retarget") == "#foo"
    @test HTTP.header(resp, "HX-Reswap") == "outerHTML"
    @test contains(String(resp.body), "<div>")
    resp0 = to_response(hx_response(base))
    @test !any(startswith(p.first, "HX-") for p in resp0.headers)
end

@testitem "@htmx struct - property access" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    app = TestApp()
    @test app.title == "Test"
    html = repr("text/html", app.index(Verb{:GET}()))
    @test contains(html, "Test")
    html = repr("text/html", app.item(Verb{:GET}(), "foo"))
    @test contains(html, "foo")
    @test Symbol("@get") in DynamicObjects.metafirst(TestApp, :index).macros
    @test !(Symbol("@get") in DynamicObjects.metafirst(TestApp, :title).macros)
end

@testitem "root provider and shared operation runner" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _base_segments, _operation_target, _run_operation

    seen = OperationContext[]
    provider = RootProvider(
        (RootT, context) -> begin
            push!(seen, context)
            RootT(String(context.key); __req__=context.request,
                  __route__=context.route, __prefix__=context.prefix)
        end;
        scope=:session,
        key=req -> HTTP.header(req, "X-Session", "missing"),
    )

    route!(ProviderApp("registered"); root_provider=provider)
    req = HTTP.Request("GET", "/nested/show?count=7", ["X-Session" => "session-a"])
    handler = first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))
    resp = handler(req)
    @test resp.status == 200
    @test contains(String(resp.body), "session-a:7:/nested/show")
    @test only(seen).scope === :session
    @test only(seen).key == "session-a"
    @test only(seen).transport === :http

    bad_req = HTTP.Request("GET", "/nested/show?count=not-an-int",
                           ["X-Session" => "session-a"])
    bad_handler = first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, bad_req))
    @test bad_handler(bad_req).status == 400

    ws_req = HTTP.Request("GET", "/nested/stream/4?suffix=ok", ["X-Session" => "session-b"])
    chain_info = DynamicObjects.metafirst(ProviderApp, :nested)
    NestedT = DynamicObjects._nested_struct_type(ProviderApp, Val(:nested))
    nested_prefix, step = HTMXObjects._nested_prefix_and_step(ProviderApp, :nested, chain_info, "")
    target = _operation_target(provider, ProviderApp, [step], ws_req, "", 0, :websocket)
    operation = _run_operation(target, NestedT, :stream, Verb{:WEBSOCKET}(),
                               ws_req, _base_segments("/nested/stream/{id}", 1), 1)
    @test operation.value(nothing) == "session-b:4:ok:/nested/stream/4"
    @test last(seen).transport === :websocket
    @test nested_prefix == "nested"

    @test_throws ArgumentError RootProvider(identity; scope=:pod)
    @test_throws ArgumentError RootProvider(identity; scope=:job)
end

@testitem "@ws bodies end quietly when the client disconnects" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: _run_websocket
    # What `send` throws once the client has gone away
    gone = HTTP.WebSockets.WebSocketError(HTTP.WebSockets.CloseFrameBody(1006, "websocket is closed"))
    @test _run_websocket((ws, req) -> throw(gone), nothing, nothing) === nothing
    @test _run_websocket((ws, req) -> "done", nothing, nothing) === nothing
    # Any other failure is still a route error
    @test_throws ErrorException _run_websocket((ws, req) -> error("route bug"), nothing, nothing)
end

@testitem "semantic descriptor, generated controls, and domain validation" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    descriptor = semantic_descriptor(SemanticApp)
    @test descriptor.type === SemanticApp
    @test only(descriptor.graph.children).name === :nested
    @test any(property -> property.name === :choices, descriptor.graph.properties)

    route = only(filter(route -> route.owner === SemanticApp &&
                                 route.name === :run && route.verb === :GET,
                        descriptor.routes))
    @test route.property.semantics.pending
    dataset = only(filter(param -> param.name === :dataset, route.params))
    mode = only(filter(param -> param.name === :mode, route.params))
    # Reflection reports the DECLARATION, never its value: `@options` lowers to
    # a lazily computed property, so describing a type runs nothing and the
    # option list is empty here by construction. What the declaration reads is
    # inferred, not authored — `choices` (the property) and `cohort` (the field
    # it is called with) both come from the one `dependson` walk.
    @test dataset.domain.kind === :declared
    @test dataset.domain.options == NamedTuple[]
    @test dataset.domain.cardinality === nothing
    @test dataset.domain.declaration.expression_string == "choices(cohort)"
    @test dataset.domain.declaration.dependencies == [:choices, :cohort]
    @test !dataset.domain.declaration.static
    @test mode.domain.kind === :declared
    @test mode.domain.declaration.static
    @test mode.default === :fast

    # `cohort` is not declared by `run`; the body reads it, so it arrives as a
    # `:context` input carrying the field's own declared domain.
    cohort = only(filter(param -> param.name === :cohort, route.params))
    @test cohort.kind === :context
    @test cohort.domain.kind === :declared

    # The pre-existing reflection API remains byte-shape compatible.
    reflected = only(filter(route -> route.name === :run, HTMXObjects.reflect(SemanticApp)))
    @test keys(reflected) == (:verb, :path, :name, :doc, :params)

    app = SemanticApp(:north)

    # Evaluating the same declarations against an object is the object-level
    # half of the contract, and it is what the generated controls below read.
    @test HTMXObjects.DynamicObjects.static_domain(
        HTMXObjects.DynamicObjects.property_options(app, :mode)).cardinality == 3
    @test [option.value for option in HTMXObjects.DynamicObjects.static_domain(
        HTMXObjects.DynamicObjects.property_options(app, :dataset)).options] == [:n1, :n2]
    @test HTMXObjects.DynamicObjects.property_options(
        HTMXObjects.DynamicObjects.remake(app; cohort=:south), :dataset) == (:s1,)
    html = repr("text/html", operation_form(app, :run; values=(cohort=:north,),
                                             target_id="#semantic-result"))
    @test contains(html, "hx-get=\"/run\"")
    @test contains(html, "hx-target=\"#semantic-result\"")
    @test contains(html, "North 1")
    @test contains(html, "North 2")
    @test contains(html, "disabled=\"true\"")
    @test contains(html, "type=\"number\"")
    @test contains(html, "name=\"count\"")

    # A domain dependency has to be object state, and object state that is
    # REQUIRED has no zero-argument root for the default factory to rebuild per
    # request — so the instance is what gets served. `semantic_app` installs an
    # equivalent provider on its own; here the provider is explicit because this
    # item drives the raw route, not the compiled surface.
    route!(app; root_provider=RootProvider() do _RootT, context
        HTMXObjects.DynamicObjects.remount(app; __req__=context.request,
                                           __route__=context.route)
    end)
    good = HTTP.Request("GET", "/run?dataset=n1&cohort=north&mode=fast&count=2")
    good_handler = first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, good))
    good_response = good_handler(good)
    @test good_response.status == 200
    @test contains(String(good_response.body), "n1:north:fast:2")

    disabled = HTTP.Request("GET", "/run?dataset=n2&cohort=north&mode=fast&count=2")
    disabled_handler = first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, disabled))
    disabled_response = disabled_handler(disabled)
    @test disabled_response.status == 400
    @test contains(String(disabled_response.body), "Bad Request")

    tampered = HTTP.Request("GET", "/run?dataset=n1&cohort=north&mode=turbo&count=2")
    tampered_handler = first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, tampered))
    tampered_response = tampered_handler(tampered)
    @test tampered_response.status == 400
end

@testitem "injected __verb__ input is marked internal, never omitted" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _property_descriptor, reflect
    import HTMXObjects.DynamicObjects

    # A routed property's signature carries the framework-injected
    # `__verb__::Verb{V}`, and DO is deliberately verb-agnostic: it reports
    # every positional arg, so the RAW descriptor lists it as an ordinary
    # positional alongside the operation's own parameters, with an
    # unrestricted domain and nothing saying "internal". That is the shape a
    # generic consumer trips over.
    raw = DynamicObjects.property_descriptor(SemanticApp, :run)
    verb = only(filter(input -> input.name === :__verb__, raw.inputs))
    @test verb.kind === :positional
    @test verb.domain.kind === :unrestricted
    @test !haskey(verb, :internal)
    # …and `internal_input` is the supported filter for it, so a consumer never
    # has to hardcode the name.
    @test internal_input(verb)
    @test [input.name for input in raw.inputs if !internal_input(input)] ==
          [:cohort, :dataset, :mode, :count]

    # Every descriptor HTMXObjects hands back annotates each input instead:
    # marked, never dropped, so the record stays a faithful account of the
    # generated signature.
    marked = _property_descriptor(SemanticApp, :run)
    @test [input.name for input in marked.inputs] == [input.name for input in raw.inputs]
    @test all(input -> haskey(input, :internal), marked.inputs)
    @test [input.name for input in marked.inputs if input.internal] == [:__verb__]

    # The same annotation reaches the public semantic surface, on the graph
    # node's properties and on each route's matching property descriptor.
    descriptor = semantic_descriptor(SemanticApp)
    graph_run = only(filter(property -> property.name === :run,
                            descriptor.graph.properties))
    @test [input.name for input in graph_run.inputs if input.internal] == [:__verb__]
    route = only(filter(route -> route.owner === SemanticApp &&
                                 route.name === :run && route.verb === :GET,
                        descriptor.routes))
    @test [input.name for input in route.property.inputs if input.internal] == [:__verb__]
    # A `:context` input is author-declared state, not framework plumbing.
    cohort = only(filter(input -> input.name === :cohort, route.property.inputs))
    @test cohort.kind === :context
    @test !cohort.internal

    # An UNROUTED property of the same shape has nothing to mark: the injection
    # is what the flag reports, so a plain `@dynamicstruct` operation reads
    # `internal=false` throughout rather than gaining a phantom argument.
    plain = _property_descriptor(SemanticApp, :choices)
    @test [input.name for input in plain.inputs] == [:key]
    @test !only(plain.inputs).internal

    # `internal_input` also reads `property_signature` entries — the records
    # `_reflect_call_params` filters — so an indexed route's path params stay
    # free of the verb, which is the behaviour that was already correct and
    # must remain so after the name check became a predicate.
    stream = only(filter(route -> route.name === :stream, reflect(ProviderApp)))
    @test [param.name for param in stream.params if param.source === :path] == [:id]
    @test all(param -> !internal_input(param), stream.params)
end

@testitem "property descriptors are memoized per type and rebuilt on redefinition" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _property_descriptor, _property_descriptors,
                        _shared_property_descriptors
    import HTMXObjects.DynamicObjects

    @htmx struct DescriptorMemoApp
        "Before the edit."
        @fresh @get descriptor_memo_probe(; n::Int=1) = string("memo:", n)
    end
    route!(DescriptorMemoApp())
    @test dispatch(:GET, "/descriptor_memo_probe?n=1").status == 200

    # Every request reads the one per-type build instead of rebuilding the
    # whole type's descriptors from source metadata (snag
    # `per-request-prop-096b23ad`: 25–40 ms of CPU per tiny fragment).
    shared = _shared_property_descriptors(DescriptorMemoApp)
    for n in 2:4
        response = dispatch(:GET, "/descriptor_memo_probe?n=$n")
        @test response.status == 200
        @test contains(String(response.body), "memo:$n")
    end
    @test _shared_property_descriptors(DescriptorMemoApp) === shared
    let probe = only(filter(descriptor -> descriptor.name === :descriptor_memo_probe,
                            shared))
        @test _property_descriptor(DescriptorMemoApp, :descriptor_memo_probe, :GET) ==
              probe
        @test _property_descriptor(DescriptorMemoApp, :descriptor_memo_probe) == probe

        # The list handed to consumers is a fresh vector, so mutating it cannot
        # corrupt the memo.
        listed = _property_descriptors(DescriptorMemoApp)
        @test listed == shared && listed !== shared
        push!(listed, probe)
        @test length(_shared_property_descriptors(DescriptorMemoApp)) == length(shared)

        # A redefinition — what a Revise edit of the struct does to `meta` — moves
        # the world counter, and the next read describes the new definition.
        @test startswith(probe.description, "Before the edit.")
        edited = Pair[name === :descriptor_memo_probe ?
                          name => merge(info, (; doc="After the edit.")) : name => info
                      for (name, info) in DynamicObjects.meta(DescriptorMemoApp)]
        @eval DynamicObjects.meta(::Type{DescriptorMemoApp}) = $edited
        rebuilt = _property_descriptor(DescriptorMemoApp, :descriptor_memo_probe, :GET)
        @test rebuilt.description == "After the edit."
        @test _shared_property_descriptors(DescriptorMemoApp) !== shared
    end
end

@testitem "semantic app reads one memoized descriptor per type" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _shared_semantic_descriptor, _operation_route
    import HTMXObjects.DynamicObjects

    @htmx struct MemoRow
        number::Int
        "Before the edit."
        @post compile() = h.p("compile:$(number)")
        @get source() = h.p("source:$(number)")
        @post seeded(; seed::Int=1) = h.p("seeded:$(number):$(seed)")
    end
    @htmx struct MemoTable
        @include rows(row::Int) = MemoRow(row)
    end
    root = MemoTable(; __prefix__="/table")
    render(n) = repr("text/html", semantic_app(root.rows(n)))
    # One function body: any top-level method definition — including the
    # closure a top-level comprehension lowers to — moves the world counter and
    # correctly invalidates the memo, so identity is observed without one.
    function memo_probe(root)
        shared = _shared_semantic_descriptor(MemoRow)
        rows = String[]
        for n in 2:4
            push!(rows, render(n))
        end
        same = _shared_semantic_descriptor(MemoRow) === shared
        public = semantic_descriptor(MemoRow)
        route = _operation_route(MemoRow, :seeded, :POST)
        memo_route = only(filter(r -> r.name === :seeded, shared.routes))
        aliased = route.params === memo_route.params
        empty!(route.params)
        (; shared, rows, same, public, aliased, intact=!isempty(memo_route.params),
           still=_shared_semantic_descriptor(MemoRow) === shared)
    end

    # A table of same-type rows compiles each row's operations against ONE
    # descriptor build instead of rebuilding the type's reflection per row and
    # per operation (the dominant cost of a many-row operation table).
    first_row = render(1)
    probe = memo_probe(root)
    @test probe.same && probe.still
    @test all(n -> contains(probe.rows[n - 1], "hx-post=\"/table/rows/$(n)/compile\""), 2:4)
    @test replace(probe.rows[1], "/rows/2/" => "/rows/1/", "726f77732f32" => "726f77732f31",
                  "rows-2" => "rows-1", "value=\"2\"" => "value=\"1\"") == first_row

    # The public descriptor stays caller-owned, and a compiled route handed to a
    # consumer does not alias the memo's parameter list.
    @test probe.public.routes !== probe.shared.routes
    @test probe.public.routes == probe.shared.routes
    @test !probe.aliased
    @test probe.intact

    # A redefinition moves the world counter and the next render describes it.
    @test contains(first_row, ">Run<")
    edited = Pair[name === :compile ? name => merge(info, (; doc="After the edit.")) :
                      name => info
                  for (name, info) in DynamicObjects.meta(MemoRow)]
    @eval DynamicObjects.meta(::Type{MemoRow}) = $edited
    @test _shared_semantic_descriptor(MemoRow) !== probe.shared
    @test startswith(only(r for r in _shared_semantic_descriptor(MemoRow).routes
                          if r.name === :compile).property.description, "After the edit.")
end

@testitem "semantic app compiles one mounted graph without an operation registry" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _is_semantic_root_provider, _operation_context,
                        _root_providers

    app = SemanticAutoApp(; __cache_base__=mktempdir())
    descriptor = semantic_descriptor(app)
    @test [(route.verb, route.path) for route in descriptor.routes] ==
          [(:GET, "/models/fit"), (:POST, "/models/predict")]

    rendered = semantic_app(
        app;
        title="Model operations",
        submit=entry -> entry.name === :fit ? "Fit" : "Predict",
    )
    html = repr("text/html", rendered)
    @test contains(html, "Model operations")
    @test contains(html, "GET /models/fit")
    @test contains(html, "POST /models/predict")
    @test contains(html, "hx-get=\"/models/fit\"")
    @test contains(html, "hx-post=\"/models/predict\"")
    @test contains(html, ">Fit</button>")
    @test contains(html, ">Predict</button>")
    @test !contains(html, "hx-push-url=")
    @test contains(html, "type=\"hidden\" name=\"study\" value=\"alpha\"")
    @test count("class=\"htmxo-semantic-operation\"", html) == 2
    @test count("class=\"htmxo-semantic-operation-result\"", html) == 2
    @test findfirst("GET /models/fit", html) < findfirst("POST /models/predict", html)

    # Rendering the semantic graph is the existing declaration that selects a
    # managed provider. No key callback, Dict, lock, factory, or explicit
    # RootProvider is application code, and a later route! preserves the
    # compiler-selected provider.
    provider = _root_providers[SemanticAutoApp]
    @test _is_semantic_root_provider(provider)
    @test provider.factory.entries[(SemanticAutoApp, "")].value === app
    route!(app)
    @test _root_providers[SemanticAutoApp] === provider
    registered = _operation_context(
        provider, HTTP.Request("GET", "/semantic/models/fit"),
        "/semantic", :http)
    @test registered.prefix == "/semantic"
    @test registered.key == "/semantic"
    forwarded = _operation_context(
        provider,
        HTTP.Request("GET", "/models/fit", ["X-Forwarded-Prefix" => "/p/sbpmx/"]),
        "", :http)
    @test forwarded.prefix == "/p/sbpmx"
    @test forwarded.key == "/p/sbpmx"

    fit = HTTP.Request("GET", "/models/fit?study=alpha&model=full")
    fit_handler = first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, fit))
    fit_response = fit_handler(fit)
    @test fit_response.status == 200
    @test contains(String(fit_response.body), "fit:alpha:full")

    predict = HTTP.Request("POST", "/models/predict",
        ["Content-Type" => "application/x-www-form-urlencoded"],
        "study=alpha&draws=20")
    predict_handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, predict))
    predict_response = predict_handler(predict)
    @test predict_response.status == 200
    @test contains(String(predict_response.body), "predict:alpha:20")
    @test length(provider.factory.entries) == 1
    @test haskey(provider.factory.entries, (SemanticAutoApp, ""))

    # A request-bound graph rendered on the first page is seeded directly;
    # later operation requests remount this rooted source rather than building
    # a parallel application-owned store.
    _root_providers[SemanticAutoApp] = RootProvider()
    seed_req = HTTP.Request("GET", "/", ["X-Forwarded-Prefix" => "/p/seed"])
    seeded_root = SemanticAutoApp(; __req__=seed_req, __prefix__="/p/seed",
                                  __cache_base__=mktempdir())
    semantic_app(seeded_root)
    seeded_provider = _root_providers[SemanticAutoApp]
    @test seeded_provider.factory.entries[(SemanticAutoApp, "/p/seed")].value ===
          seeded_root

    custom = RootProvider((RootT, context) -> RootT(
        ; __req__=context.request, __route__=context.route,
          __prefix__=context.prefix))
    _root_providers[SemanticAutoApp] = custom
    semantic_app(seeded_root)
    @test _root_providers[SemanticAutoApp] === custom

    indexed_error = try
        semantic_app(IndexedSemanticAutoApp())
        nothing
    catch err
        err
    end
    @test indexed_error isa ArgumentError
    @test contains(indexed_error.msg, "Indexed `@include` children need a selected index")

    selected_html = repr("text/html", semantic_app(IndexedSemanticAutoApp().models(:one)))
    @test contains(selected_html, "hx-get=\"/models/one/run\"")
end

@testitem "declared-domain @param is one shared visible semantic control" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    descriptor = semantic_descriptor(SemanticParamApp)
    routes = filter(route -> route.name in (:fit, :predict), descriptor.routes)
    @test length(routes) == 2
    for route in routes
        model = only(filter(param -> param.name === :model, route.params))
        @test model.type === Symbol
        @test !model.required
        @test model.default === :one
        @test model.inherited
        @test model.kind === :context
        @test model.context_scope === :request
        @test model.context_source == (type=SemanticParamApp, property=:model)
        @test model.domain.kind === :declared
    end

    # Transport reflection keeps its established shape while recovering the
    # type/default that the option-aware extractor used to hide from it.
    reflected = only(filter(route -> route.name === :fit,
                            HTMXObjects.reflect(SemanticParamApp)))
    model = only(filter(param -> param.name === :model, reflected.params))
    @test keys(model) == (:name, :source, :type, :required, :default, :doc, :inherited)
    @test model.type === Symbol
    @test model.default === :one

    app = SemanticParamApp()
    html = repr("text/html", semantic_app(app))
    @test count("<legend>model</legend>", html) == 1
    @test count("name=\"model\"", html) == 2
    @test contains(html, "value=\"one\" checked=\"true\"")
    @test contains(html, "value=\"two\"")
    @test !contains(html, "type=\"hidden\" name=\"model\"")
    @test count("hx-include=\"#htmxo-semantic-context-semanticparamapp\"", html) == 2

    # A required option-backed request parameter can render before a request
    # supplies it, and explicit form values still select its visible control.
    required_descriptor = only(semantic_descriptor(SemanticRequiredParamApp).routes)
    required_model = only(filter(param -> param.name === :model,
                                 required_descriptor.params))
    @test required_model.required
    required_html = repr("text/html", semantic_app(SemanticRequiredParamApp()))
    @test count("name=\"model\"", required_html) == 2
    selected_required = repr("text/html", semantic_app(
        SemanticRequiredParamApp(); values=(model=:two,)))
    @test contains(selected_required, "value=\"two\" checked=\"true\"")

    route!(app)
    fit = HTTP.Request("GET", "/workspace/fit?model=two")
    fit_response = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, fit))(fit)
    @test fit_response.status == 200
    @test contains(String(fit_response.body), "fit:two")

    predict = HTTP.Request(
        "POST", "/workspace/predict",
        ["Content-Type" => "application/x-www-form-urlencoded"],
        "model=two",
    )
    predict_response = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, predict))(predict)
    @test predict_response.status == 200
    @test contains(String(predict_response.body), "predict:two")
end

@testitem "zero-config fixed semantic context remakes mounted targets" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _root_providers

    app = ZeroConfigSemanticApp(:north, 50; __cache_base__=mktempdir())
    unrelated = app.unrelated
    descriptor = semantic_descriptor(app)
    predict = only(filter(route -> route.name === :predict, descriptor.routes))

    # The executable route has no declared arguments. Effective fixed-field
    # dependencies are nevertheless first-class semantic context params; the
    # transport-only reflection surface remains unchanged.
    @test getproperty.(predict.params, :name) == [:study, :dose]
    @test all(param -> param.kind === :context, predict.params)
    @test isempty(only(filter(route -> route.name === :predict,
                              HTMXObjects.reflect(ZeroConfigSemanticApp))).params)

    html = repr("text/html", semantic_app(app; title="Zero configuration"))
    @test count("<legend>study</legend>", html) == 1
    @test count("<legend>dose</legend>", html) == 1
    @test count("class=\"htmxo-semantic-context\"", html) == 1
    @test count("hx-include=\"#htmxo-semantic-context-zeroconfigsemanticapp\"",
                html) == 2

    route!(app)
    request = HTTP.Request(
        "POST", "/predict",
        ["Content-Type" => "application/x-www-form-urlencoded"],
        "study=south&dose=100",
    )
    handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, request))
    response = handler(request)
    @test response.status == 200
    @test contains(String(response.body),
                   "predict:south:100:$(objectid(unrelated))")

    provider = _root_providers[ZeroConfigSemanticApp]
    source = provider.factory.entries[(ZeroConfigSemanticApp, "")].value
    @test source === app
    @test source.study === :north
    @test source.dose == 50
    @test source.unrelated === unrelated
    ownership = HTMXObjects.DynamicObjects.materialization_ownership(
        (; scope=:job, key="", retention=(; max_entries=128, ttl=nothing)),
        source,
    )
    @test ownership.state === :active
    @test ownership.scope === :job
    @test ownership.retention == (; max_entries=128, ttl=nothing)

    # The same contract holds for a fixed semantic bundle mounted externally:
    # remake the child selected by the registered chain, keep the retained root
    # as the governed owner, and preserve unrelated child cache identity.
    host = ZeroConfigSemanticHost(; __cache_base__=mktempdir())
    mounted_unrelated = host.models.unrelated
    mounted_html = repr("text/html", semantic_app(host))
    @test count("<legend>study</legend>", mounted_html) == 1
    @test count("<legend>dose</legend>", mounted_html) == 1
    @test count("class=\"htmxo-semantic-context\"", mounted_html) == 1
    @test count("hx-include=\"#htmxo-semantic-context-zeroconfigsemantichost\"",
                mounted_html) == 1

    route!(host)
    mounted_request = HTTP.Request(
        "POST", "/models/predict",
        ["Content-Type" => "application/x-www-form-urlencoded"],
        "study=south&dose=100",
    )
    mounted_handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, mounted_request))
    mounted_response = mounted_handler(mounted_request)
    @test mounted_response.status == 200
    @test contains(String(mounted_response.body),
                   "mounted:south:100:$(objectid(mounted_unrelated))")
    retained_host = _root_providers[ZeroConfigSemanticHost].factory.entries[
        (ZeroConfigSemanticHost, "")].value
    @test retained_host === host
    @test retained_host.models.study === :north
    @test retained_host.models.dose == 50
    @test retained_host.models.unrelated === mounted_unrelated
end

@testitem "mounted semantic operation URLs survive root retention and a stripping proxy" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    root = MountedSemanticRoot()
    @test root.mounted.__prefix__ == "/mounted"
    @test root.mounted.ops.__prefix__ == "/mounted/ops"

    route!(root)
    call(req) = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, req))(req)

    # EVERY request, not only the first. Rendering `semantic_app` installs the
    # managed job-scoped provider, so from the second request on the graph is
    # rebound by `DynamicObjects.remount` — which masks the child's retained
    # `__prefix__` and recomputes it. A prefix baked in at construction time did
    # not survive that, and the generated buttons silently fell back to
    # root-relative URLs that 404.
    for _ in 1:3
        body = String(call(HTTP.Request("GET", "/mounted")).body)
        @test contains(body, "hx-get=\"/mounted/ops/fit\"")
        @test contains(body, "hx-post=\"/mounted/ops/predict\"")
        @test !contains(body, "hx-get=\"/fit\"")
        @test !contains(body, "hx-post=\"/predict\"")
    end

    # A path-stripping reverse proxy moves the whole graph; generated operation
    # URLs move with the hand-written ones.
    forwarded = String(call(HTTP.Request(
        "GET", "/mounted", ["X-Forwarded-Prefix" => "/p/app"])).body)
    @test contains(forwarded, "hx-get=\"/p/app/mounted/ops/fit\"")
    @test contains(forwarded, "hx-post=\"/p/app/mounted/ops/predict\"")

    # The URLs the buttons emit are the routes that actually exist.
    executed = call(HTTP.Request("GET", "/mounted/ops/fit"))
    @test executed.status == 200
    @test contains(String(executed.body), "fit:base")
end

@testitem "generated semantic form context and dependent refresh" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _operation_polling_impl, _run_operation

    app_req = HTTP.Request("GET", "/?fit_key=fit-17")
    app = ContextSemanticApp(; __req__=app_req)
    leaf = app.analysis
    html = repr("text/html", operation_form(
        leaf, :analyze; values=(study=:alpha,), target_id="#analysis",
        submit="Analyze", form_class="semantic-form", navigate=true,
        presentation=:cards))

    # Root context is inferred from the request and carried, never exposed as
    # another generated operation control.
    @test contains(html, "type=\"hidden\" name=\"fit_key\" value=\"fit-17\"")
    @test !contains(html, ">fit key<")
    @test contains(html, "hx-get=\"/analysis/analyze?__htmxo_form=1&amp;")
    @test contains(html, "hx-include=\"closest form\"")
    @test contains(html, "hx-target=\"closest .htmxo-semantic-controls\"")
    @test contains(html, "Alpha 1")
    @test contains(html, "__htmxo_controls=1")
    @test contains(html, "method=\"get\"")
    @test contains(html, "action=\"/analysis/analyze\"")
    @test !contains(html, "hx-push-url=")
    @test !contains(html, "__htmxo_navigate=")
    @test contains(html, "__htmxo_presentation=cards")
    @test contains(html, "class=\"htmxo-semantic-cards\"")
    @test !contains(html, "name=\"__htmxo_")

    # The same query context survives the automatic poll URL. The poll marker
    # is additive; typed operation inputs remain separate from root @params.
    poll_req = HTTP.Request(
        "GET", "/analysis/analyze?fit_key=fit-17&study=alpha&model=a1",
        ["HX-Request" => "true"],
    )
    poll_app = ContextSemanticApp(; __req__=poll_req)
    poll_leaf = poll_app.analysis
    transport = Ref{Any}()
    old_polling = _operation_polling_impl[]
    _operation_polling_impl[] =
        (_render, _started, _ip, _keys, call_kwargs, seen_transport) -> begin
            transport[] = (; call_kwargs, seen_transport)
            h.aside("polling")
        end
    try
        operation = _run_operation(
            (context=nothing, root=poll_app, leaf=poll_leaf),
            typeof(poll_leaf), :analyze, Verb{:GET}(), poll_req, 0, 0;
            operation_policy=OperationPolicy(:auto),
        )
        @test repr("text/html", operation.value) == "<aside>polling</aside>"
        # `study` is node state now, not a declared argument of `analyze`: it is
        # bound as context and the node is remade with it, so only `model`
        # reaches the call.
        @test transport[].call_kwargs == (model=:a1,)
        @test startswith(transport[].seen_transport.poll_url,
            "/analysis/analyze?fit_key=fit-17&study=alpha&model=a1&" *
            "__htmxo_poll=1&__htmxo_operation=")
        @test poll_leaf.fit_key == "fit-17"
    finally
        _operation_polling_impl[] = old_polling
    end

    route!(app; operation_policy=:auto)
    refresh = HTTP.Request(
        "GET",
        "/analysis/analyze?__htmxo_form=1&fit_key=fit-17&study=beta&" *
        "__htmxo_target_id=%23analysis&__htmxo_submit=Analyze&" *
        "__htmxo_form_class=semantic-form&__htmxo_swap=innerHTML&" *
        "__htmxo_radio_max=4&__htmxo_navigate=true&" *
        "__htmxo_presentation=cards",
        ["HX-Request" => "true"],
    )
    refresh_handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, refresh))
    refreshed = refresh_handler(refresh)
    refreshed_html = String(refreshed.body)
    @test refreshed.status == 200
    @test contains(refreshed_html, "Beta 1")
    @test !contains(refreshed_html, "Alpha 1")
    @test contains(refreshed_html, "method=\"get\"")
    @test contains(refreshed_html, "action=\"/analysis/analyze\"")
    @test !contains(refreshed_html, "hx-push-url=")
    @test contains(refreshed_html, "__htmxo_controls=1")
    @test contains(refreshed_html, "__htmxo_presentation=cards")
    @test contains(refreshed_html, "class=\"htmxo-semantic-cards\"")
    @test !contains(refreshed_html, "name=\"__htmxo_")
    @test contains(refreshed_html, "class=\"semantic-form\"")
    @test contains(refreshed_html,
                   "type=\"hidden\" name=\"fit_key\" value=\"fit-17\"")

    good = HTTP.Request(
        "GET", "/analysis/analyze?fit_key=fit-17&study=beta&model=b1")
    good_handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, good))
    good_response = good_handler(good)
    @test good_response.status == 200
    @test contains(String(good_response.body), "fit-17:beta:b1")

    forged = HTTP.Request(
        "GET", "/analysis/analyze?fit_key=fit-17&study=beta&model=a1")
    forged_handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, forged))
    forged_response = forged_handler(forged)
    @test forged_response.status == 400

    raw = HTTP.Request(
        "GET", "/analysis/raw_context?fit_key=fit-17&count=3",
        ["HX-Request" => "true"],
    )
    raw_handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, raw))
    raw_response = raw_handler(raw)
    @test raw_response.status == 200
    @test HTTP.header(raw_response, "Content-Type") == "text/plain"
    @test String(raw_response.body) == "fit-17:3"
end

@testitem "external mounted child preserves enclosing form context" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _param_names

    app = ExternalContextApp(; __req__=HTTP.Request("GET", "/?fit_key=external-fit"))
    child = app.models
    html = repr("text/html", operation_form(child, :analyze; target_id="#external"))
    @test contains(html, "type=\"hidden\" name=\"fit_key\" value=\"external-fit\"")
    @test contains(html, "hx-get=\"/models/analyze\"")
    @test contains(html, "name=\"value\"")

    route!(app)
    structured_req = HTTP.Request("GET", "/models/structured?fit_key=external-fit&value=alt",
                                  ["HX-Request" => "true"])
    structured_handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, structured_req))
    structured_response = structured_handler(structured_req)
    @test structured_response.status == 200
    @test contains(String(structured_response.body), "structured:alt")
    @test contains(String(structured_response.body), "ready")

    # Executing the route is what distinguishes a child that merely *renders*
    # the enclosing context from one that can actually read it. The delegation
    # line on ExternalContextChild is what makes this work.
    @test _param_names(typeof(child)) == (:fit_key,)
    @test child.fit_key == "external-fit"
    @test repr("text/html", child.analyze(Verb{:GET}(); value=:alt)) ==
          "<p>external-fit:alt</p>"
end

@testitem "scoped root providers retain and remount roots" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _ManagedRootFactory, _managed_root_release_handler,
                        _operation_context, _provide_root

    job_key(req) = HTTP.header(req, "X-Job", "default")
    hit(target; job="job-a") = begin
        req = HTTP.Request("GET", target, ["X-Job" => job])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    @test !ismutabletype(JobScopedApp)
    @test RootRetention().max_entries == 128
    @test RootRetention(ttl=60).ttl == 60.0
    @test_throws ArgumentError RootRetention(max_entries=0)
    @test_throws ArgumentError RootRetention(ttl=0)
    @test_throws ArgumentError RootProvider(
        scope=:request, retention=RootRetention())
    @test_throws ArgumentError RootProvider(
        scope=:job, key=job_key, retention=:managed)

    # The custom factory adapter remains available for application/distributed
    # stores that retain their own payload rather than the routed root.
    builds = Ref(0)
    payloads = Dict{Any,String}()
    custom = RootProvider(; scope=:job, key=job_key) do RootT, context
        retained = get!(() -> (builds[] += 1; "payload-$(builds[])"),
                        payloads, context.key)
        RootT(; payload=retained, __req__=context.request, __route__=context.route,
              (isempty(context.prefix) ? (;) : (; __prefix__=context.prefix))...)
    end
    route!(JobScopedApp(); root_provider=custom)

    first_resp = hit("/?fit_key=first-key")
    second_resp = hit("/?fit_key=second-key")
    @test first_resp.status == 200
    @test second_resp.status == 200
    @test contains(String(first_resp.body), "payload-1")
    @test contains(String(second_resp.body), "payload-1")
    @test builds[] == 1
    @test contains(String(first_resp.body),
                   "type=\"hidden\" name=\"fit_key\" value=\"first-key\"")
    @test contains(String(second_resp.body),
                   "type=\"hidden\" name=\"fit_key\" value=\"second-key\"")

    # Managed retention replaces the common application-owned Dict + lock +
    # factory. The stored source root is stable while each request receives a
    # remounted view with current params, route, prefix, and mounted children.
    managed = RootProvider(
        scope=:job,
        key=job_key,
        retention=RootRetention(max_entries=2),
    )
    route!(JobScopedApp(); root_provider=managed)
    managed_first = hit("/?fit_key=managed-first")
    managed_second = hit("/?fit_key=managed-second")
    @test managed_first.status == 200
    @test managed_second.status == 200
    @test contains(String(managed_first.body),
                   "type=\"hidden\" name=\"fit_key\" value=\"managed-first\"")
    @test contains(String(managed_second.body),
                   "type=\"hidden\" name=\"fit_key\" value=\"managed-second\"")

    source_req = HTTP.Request("GET", "/?fit_key=source", ["X-Job" => "job-a"])
    source_context = _operation_context(managed, source_req, "", :http)
    source = managed.factory(JobScopedApp, source_context)
    @test source === managed.factory(JobScopedApp, source_context)
    mounted = _provide_root(managed, JobScopedApp, source_context)
    @test mounted.fit_key == "source"
    @test mounted.__route__ == "/"
    @test contains(repr("text/html", operation_form(mounted.models, :analyze;
                                                    target_id="#managed")),
                   "type=\"hidden\" name=\"fit_key\" value=\"source\"")
    retained_result = mounted.models.structured(Verb{:GET}(); value=:ok)
    next_req = HTTP.Request("GET", "/?fit_key=next", ["X-Job" => "job-a"])
    next_context = _operation_context(managed, next_req, "", :http)
    next_mounted = _provide_root(managed, JobScopedApp, next_context)
    @test next_mounted.fit_key == "next"
    @test next_mounted.models.structured(Verb{:GET}(); value=:ok) === retained_result

    # Custom scoped providers may retain the root itself now too: the same
    # remount seam refreshes it for both :job and :session scopes.
    roots = Dict{Any,JobScopedApp}()
    cached = RootProvider(; scope=:job, key=job_key) do RootT, context
        get!(() -> RootT(), roots, context.key)
    end
    route!(JobScopedApp(); root_provider=cached)
    @test hit("/?fit_key=cached-first").status == 200
    cached_second = hit("/?fit_key=cached-second")
    @test cached_second.status == 200
    @test contains(String(cached_second.body),
                   "type=\"hidden\" name=\"fit_key\" value=\"cached-second\"")

    session_key(req) = HTTP.header(req, "X-Session", "default")
    retained_session = Ref{Any}(nothing)
    session = RootProvider(; scope=:session, key=session_key) do RootT, _context
        isnothing(retained_session[]) && (retained_session[] = RootT())
        retained_session[]
    end
    session_req = HTTP.Request("GET", "/?fit_key=session-key",
                               ["X-Session" => "session-a"])
    session_context = _operation_context(session, session_req, "", :http)
    @test _provide_root(session, JobScopedApp, session_context).fit_key == "session-key"

    # Capacity is LRU and ttl is idle-time based. An injected monotonic clock
    # keeps cleanup tests exact without sleeps.
    tick = Ref(0.0)
    retention_factory = _ManagedRootFactory(
        RootRetention(max_entries=2, ttl=5); clock=() -> tick[])
    bounded = RootProvider(retention_factory; scope=:job, key=job_key)
    retained(job) = begin
        tick[] += 1
        req = HTTP.Request("GET", "/", ["X-Job" => job])
        retention_factory(JobScopedApp,
            _operation_context(bounded, req, "", :http))
    end
    a1 = retained("a")
    b1 = retained("b")
    @test retained("a") === a1
    retained("c")
    @test retained("b") !== b1
    ttl_a = retained("ttl")
    tick[] += 10
    @test retained("ttl") !== ttl_a

    # Managed eviction releases only the provider's reference. The internal
    # framework notification runs after the store lock is released and carries
    # enough identity for DynamicObjects to retire a lease without any
    # application-owned store or GC callback.
    release_tick = Ref(0.0)
    release_factory = _ManagedRootFactory(
        RootRetention(max_entries=1, ttl=5); clock=() -> release_tick[])
    release_provider = RootProvider(release_factory; scope=:job, key=job_key)
    release_events = Any[]
    lock_states = Bool[]
    old_release_handler = _managed_root_release_handler[]
    try
        _managed_root_release_handler[] = event -> begin
            push!(release_events, event)
            push!(lock_states, islocked(release_factory.lock))
        end
        release_root(job) = begin
            req = HTTP.Request("GET", "/", ["X-Job" => job])
            release_factory(JobScopedApp,
                _operation_context(release_provider, req, "", :http))
        end
        released_a = release_root("a")
        release_tick[] = 1
        released_b = release_root("b")
        release_tick[] = 7
        release_root("b")

        @test lock_states == [false, false]
        @test getproperty.(release_events, :reason) == [:lru, :ttl]
        @test getproperty.(release_events, :key) == ["a", "b"]
        @test all(event -> event.root_type === JobScopedApp, release_events)
        @test all(event -> event.scope === :job, release_events)
        @test release_events[1].root === released_a
        @test release_events[2].root === released_b
        @test all(event -> event.retention === release_factory.retention,
                  release_events)
    finally
        _managed_root_release_handler[] = old_release_handler
    end

    # Request-scoped custom providers still fail closed if they omit the
    # current request, since remounting is intentionally scoped-only.
    unbound = RootProvider((RootT, _context) -> RootT())
    unbound_req = HTTP.Request("GET", "/?fit_key=missing")
    unbound_context = _operation_context(unbound, unbound_req, "", :http)
    err = try
        _provide_root(unbound, JobScopedApp, unbound_context)
        nothing
    catch e
        e
    end
    @test err isa ArgumentError
    @test contains(err.msg, "does not carry the current request")
    @test contains(err.msg, "RootRetention")

    stale = RootProvider((RootT, _context) ->
        RootT(; __req__=HTTP.Request("GET", "/?fit_key=stale")))
    @test_throws ArgumentError _provide_root(stale, JobScopedApp, unbound_context)

    # A scoped root DynamicObjects cannot remount is refused with that reason.
    foreign = RootProvider((_RootT, _context) -> Ref(1); scope=:job, key=job_key)
    err = try
        _provide_root(foreign, Base.RefValue{Int},
                      _operation_context(foreign, unbound_req, "", :http))
        nothing
    catch e
        e
    end
    @test err isa ArgumentError
    @test contains(err.msg, "does not carry the current request")
    @test contains(err.msg, "could not remount it: remount:")

end

@testitem "a detached @include child refuses to render a form it cannot fill" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _detached_include_child_params

    # Registration is what records the child→parent link, so route! first.
    route!(ExternalContextApp(; __req__=HTTP.Request("GET", "/?fit_key=live")))
    route!(ParamlessHostApp())

    # Mounted: resolves through __parent__, renders the inherited hidden input.
    mounted = ExternalContextApp(; __req__=HTTP.Request("GET", "/?fit_key=live")).models
    @test isempty(_detached_include_child_params(mounted))
    @test contains(repr("text/html", operation_form(mounted, :analyze; target_id="#m")),
                   "type=\"hidden\" name=\"fit_key\" value=\"live\"")

    # Detached: the exact shape a custom job/session factory produces when it
    # retains the CHILD and injects it into a fresh root. Managed retention
    # keeps/remounts the rooted graph instead. This detached instance must still
    # fail closed rather than silently omit the inherited input.
    orphan = ExternalContextChild()
    @test _detached_include_child_params(orphan) == [:fit_key]
    err = try
        operation_form(orphan, :analyze; target_id="#o")
        nothing
    catch e
        e
    end
    @test err isa ArgumentError
    @test contains(err.msg, "cannot resolve :fit_key")
    @test contains(err.msg, "ExternalContextApp")
    @test contains(err.msg, "no `__parent__`")
    @test contains(err.msg, "not a payload")

    # A child of a param-less parent has no inherited context to lose, so
    # standalone rendering keeps working.
    @test isempty(_detached_include_child_params(ParamlessHostChild()))
    standalone = repr("text/html", operation_form(ParamlessHostChild(), :analyze; target_id="#s"))
    @test contains(standalone, "name=\"value\"")
end

@testitem "operation_form context: inline vs bare external mounted child" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _param_names

    req = HTTP.Request("GET", "/?fit_key=proof")
    form(RootT) = repr("text/html",
                       operation_form(RootT(; __req__=req).models, :probe))

    # `operation_form` resolves enclosing @param context from the runtime
    # __parent__ chain, so both include shapes emit the same hidden context.
    @test contains(form(InlineContextApp),
                   "type=\"hidden\" name=\"fit_key\" value=\"proof\"")
    @test contains(form(BareExternalApp),
                   "type=\"hidden\" name=\"fit_key\" value=\"proof\"")
    @test form(BareExternalApp) == form(InlineContextApp)

    # __parent__/__req__/__prefix__ thread to an external child either way …
    bare = BareExternalApp(; __req__=req).models
    @test bare.__req__ === req
    @test bare.__prefix__ == "/models"

    # … but @param *inheritance* is resolved at macro expansion, so only the
    # inline child owns the property. A bare external child must delegate
    # explicitly (see ExternalContextChild) before its body can read fit_key.
    @test _param_names(typeof(InlineContextApp(; __req__=req).models)) == (:fit_key,)
    @test _param_names(typeof(bare)) == ()
    @test_throws Exception bare.fit_key
end

@testitem "semantic operation execution policy and direct responses" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_operation_polls!, _operation_execution_mode,
        _operation_polling_impl, _operation_ready_terminal_impl,
        _property_descriptor, _run_operation, _resolve_operation_value
    import HTMXObjects.DynamicObjects

    # `:auto` is the default so an ordinary route gets the live progress tree
    # with no `route!(…; operation_policy=…)` registration. It stays conditional
    # (GET + HTMX + a pending-capable descriptor), which the `plain` vs `hx`
    # vs `marked` cases below pin — nothing that was direct becomes a poller
    # by default, and no marker is required to poll.
    @test OperationPolicy().mode === :auto
    @test OperationPolicy().grace_period == 0.25
    @test OperationPolicy(:blocking).mode === :blocking
    @test OperationPolicy(:polling; poll_interval="350ms", keep_progress=false) ==
          OperationPolicy(:polling, "350ms", false)
    @test OperationPolicy(:auto; poll_interval="350ms", keep_progress=false,
                          keep_terminal_tree=true) ==
          OperationPolicy(:auto, "350ms", false, true)
    @test OperationPolicy(:auto; poll_interval="350ms", keep_progress=false,
                          keep_terminal_tree=true, stall_after=30.0,
                          queued_stall_after=120.0) ==
          OperationPolicy(:auto, "350ms", false, true, 30.0, 120.0)
    @test OperationPolicy(:auto; grace_period=0.05).grace_period == 0.05
    @test OperationPolicy(:auto; grace_period=0).grace_period === 0.0
    @test_throws ArgumentError OperationPolicy(:background)
    @test_throws ArgumentError OperationPolicy(:auto; grace_period=-0.1)
    @test_throws ArgumentError OperationPolicy(:auto; grace_period=NaN)
    @test_throws ArgumentError OperationPolicy(:auto; grace_period=Inf)

    html_descriptor = _property_descriptor(PolicyApp, :html)
    raw_descriptor = _property_descriptor(PolicyApp, :raw)
    response_descriptor = _property_descriptor(PolicyApp, :response)
    fresh_descriptor = _property_descriptor(FreshPolicyApp, :html)
    marked_descriptor =
        _property_descriptor(SlowInstrumentedPolicyApp, :instant)
    @test marked_descriptor.semantics.pending
    @test marked_descriptor.semantics.progress_mode === :instrumented
    @test html_descriptor.semantics.pending
    @test fresh_descriptor.semantics.fresh
    @test !fresh_descriptor.semantics.pending
    @test html_descriptor.semantics.progress_mode === :automatic
    plain = HTTP.Request("GET", "/html?count=2")
    hx = HTTP.Request("GET", "/html?count=2", ["HX-Request" => "true"])
    marked_hx = HTTP.Request(
        "GET", "/instant?count=2", ["HX-Request" => "true"])
    @test _operation_execution_mode(OperationPolicy(:auto), html_descriptor,
                                    plain, Verb{:GET}()) === :blocking
    @test _operation_execution_mode(OperationPolicy(:auto), html_descriptor,
                                    hx, Verb{:GET}()) === :polling
    @test _operation_execution_mode(OperationPolicy(:auto), marked_descriptor,
                                    plain, Verb{:GET}()) === :blocking
    @test _operation_execution_mode(OperationPolicy(:auto), marked_descriptor,
                                    marked_hx, Verb{:GET}()) === :polling
    # `@fresh` is cache policy only: a fresh read recomputes per invocation and
    # stays eligible for the background transport exactly like a memoized
    # one. `@direct` (the registration-time `direct` flag) is the per-route
    # transport opt-out — a hand-shaped poller, a structural fragment.
    @test _operation_execution_mode(OperationPolicy(:auto), fresh_descriptor,
                                    hx, Verb{:GET}()) === :polling
    @test _operation_execution_mode(OperationPolicy(:auto), fresh_descriptor,
                                    plain, Verb{:GET}()) === :blocking
    @test _operation_execution_mode(OperationPolicy(:auto), fresh_descriptor,
                                    hx, Verb{:GET}(); direct=true) === :blocking
    @test _operation_execution_mode(OperationPolicy(:polling), html_descriptor,
                                    hx, Verb{:GET}(); direct=true) === :blocking
    # The transport is chosen after content negotiation: a Markdown or
    # `?error` answer cannot carry a poller's continuation, so it is answered
    # inline under every policy, `HX-Request` or not (snag
    # `markdown-negotia-5b39d614`).
    inline_reads = (
        HTTP.Request("GET", "/html?count=2&plain", ["HX-Request" => "true"]),
        HTTP.Request("GET", "/html?count=2&markdown", ["HX-Request" => "true"]),
        HTTP.Request("GET", "/html?count=2",
                     ["HX-Request" => "true", "Accept" => "text/markdown"]),
        HTTP.Request("GET", "/html?count=2",
                     ["HX-Request" => "true", "Accept" => "text/plain"]),
        HTTP.Request("GET", "/html?count=2&error", ["HX-Request" => "true"]),
        HTTP.Request("GET", "/html?count=2&plain"),
    )
    for request in inline_reads,
            policy in (OperationPolicy(:auto), OperationPolicy(:polling))
        @test _operation_execution_mode(policy, html_descriptor, request,
                                        Verb{:GET}()) === :blocking
        @test _operation_execution_mode(policy, html_descriptor, request,
                                        Verb{:GET}(); page_shell=true) === :blocking
    end
    @test _operation_execution_mode(OperationPolicy(:polling), html_descriptor,
                                    plain, Verb{:GET}()) === :polling
    # A read whose answer swaps nowhere (`HTMXO-Swap: none`, which the shell's
    # `mutation_poll_script` sends for an `hx-swap="none"` GET such as the
    # options loader of `choice_list(nv, url)`) has no place for a poller: it
    # is answered inline under every policy, memoized or `@fresh` (snag
    # `choice-list-url-08d37738`). A read naming a swap, or none, polls as
    # before, and the header counts only on an HTMX request.
    swapless_read = HTTP.Request("GET", "/html?count=2",
        ["HX-Request" => "true", "HTMXO-Swap" => "none"])
    swapping_read = HTTP.Request("GET", "/html?count=2",
        ["HX-Request" => "true", "HTMXO-Swap" => "innerHTML"])
    for policy in (OperationPolicy(:auto), OperationPolicy(:polling)),
            descriptor in (html_descriptor, fresh_descriptor)
        @test _operation_execution_mode(policy, descriptor, swapless_read,
                                        Verb{:GET}()) === :blocking
        @test _operation_execution_mode(policy, descriptor, swapless_read,
                                        Verb{:GET}(); page_shell=true) === :blocking
        @test _operation_execution_mode(policy, descriptor, swapping_read,
                                        Verb{:GET}()) === :polling
    end
    @test _operation_execution_mode(OperationPolicy(:polling), html_descriptor,
        HTTP.Request("GET", "/html?count=2", ["HTMXO-Swap" => "none"]),
        Verb{:GET}()) === :polling

    # Neither executor leaks its private `fetch` selector into the route body:
    # the inline one (a non-HTMX request) and the background one (an HTMX
    # request, finished within the grace budget).
    fresh_app = FreshPolicyApp()
    fresh_target = (context=nothing, root=fresh_app, leaf=fresh_app)
    for request in (plain, hx)
        fresh_result = _run_operation(
            fresh_target, FreshPolicyApp, :html, Verb{:GET}(), request, 0, 0;
            operation_policy=OperationPolicy(:auto))
        @test repr("text/html", fresh_result.value) == "<p>fresh:2</p>"
    end

    # The governed executor forwards its kwargs through DynamicObjects'
    # materialization lease, so pin the same reserved-keyword boundary there.
    governed_context = OperationContext(
        hx, "", "/html", :http, :request, nothing)
    governed_target = (context=governed_context, root=fresh_app,
                       leaf=fresh_app, governed=true, retention=nothing)
    for request in (plain, hx)
        governed_result = _run_operation(
            governed_target, FreshPolicyApp, :html, Verb{:GET}(), request, 0, 0;
            operation_policy=OperationPolicy(:auto))
        @test repr("text/html", governed_result.value) == "<p>fresh:2</p>"
    end
    # The pending gate, cell by cell: the `pending` capability alone selects
    # polling — `progress_mode` is descriptive (it shapes the progress tree),
    # never a transport gate — and a descriptor that predates the field polls
    # like any other pending-capable one.
    function pending_mode(pending, progress_mode)
        descriptor = (; output=(; type=Nothing),
            semantics=(; pending, progress_mode))
        _operation_execution_mode(OperationPolicy(:auto), descriptor,
                                  marked_hx, Verb{:GET}())
    end
    @test pending_mode(true, :automatic) === :polling
    @test pending_mode(true, :forwarded) === :polling
    @test pending_mode(true, :instrumented) === :polling
    @test pending_mode(false, :instrumented) === :blocking
    legacy = (; output=(; type=Nothing), semantics=(; pending=true))
    @test _operation_execution_mode(OperationPolicy(:auto), legacy,
                                    marked_hx, Verb{:GET}()) === :polling
    @test _operation_execution_mode(OperationPolicy(:polling), raw_descriptor,
                                    hx, Verb{:GET}()) === :blocking
    @test _operation_execution_mode(OperationPolicy(:polling), response_descriptor,
                                    hx, Verb{:GET}()) === :blocking
    @test _operation_execution_mode(OperationPolicy(:polling), html_descriptor,
                                    hx, Verb{:WEBSOCKET}()) === :blocking

    exchange = filter(route -> route.name === :exchange,
                      semantic_descriptor(MultiVerbPolicyApp).routes)
    get_exchange = only(filter(route -> route.verb === :GET, exchange))
    post_exchange = only(filter(route -> route.verb === :POST, exchange))
    @test get_exchange.property.output.type === MIMEResponse
    @test post_exchange.property.output.type === nothing
    # The descriptor carries the DECLARATION; the option list is an object
    # question and stays empty until something evaluates it.
    @test only(filter(input -> input.name === :mode,
                      get_exchange.property.inputs)).domain.kind === :declared
    @test only(filter(input -> input.name === :count,
                      post_exchange.property.inputs)).domain.kind === :declared
    multi = MultiVerbPolicyApp()
    @test length(HTMXObjects.DynamicObjects.static_domain(
        HTMXObjects.DynamicObjects.property_options(multi, :mode)).options) == 2
    @test length(HTMXObjects.DynamicObjects.static_domain(
        HTMXObjects.DynamicObjects.property_options(multi, :count)).options) == 2
    @test _operation_execution_mode(OperationPolicy(:polling),
                                    get_exchange.property, hx,
                                    Verb{:GET}()) === :blocking
    # A mutation polls through GET resumes of its token, so an HTMX
    # submission whose client declares a swap target (`HTMXO-Swap`, set by
    # `mutation_poll_script`) is eligible. A swap-less submission
    # (`hx-swap="none"`), an undeclared one, and a non-HTMX one (a classic
    # form post, curl) are answered by their own response.
    swapping = HTTP.Request("POST", "/exchange",
                            ["HX-Request" => "true", "HTMXO-Swap" => "outerHTML"])
    swapless = HTTP.Request("POST", "/exchange",
                            ["HX-Request" => "true", "HTMXO-Swap" => "none"])
    @test _operation_execution_mode(OperationPolicy(:polling),
                                    post_exchange.property, swapping,
                                    Verb{:POST}()) === :polling
    @test _operation_execution_mode(OperationPolicy(:auto),
                                    post_exchange.property, swapping,
                                    Verb{:POST}()) === :polling
    for request in (swapless, hx, HTTP.Request("POST", "/exchange"))
        @test _operation_execution_mode(OperationPolicy(:auto),
                                        post_exchange.property, request,
                                        Verb{:POST}()) === :blocking
        @test _operation_execution_mode(OperationPolicy(:polling),
                                        post_exchange.property, request,
                                        Verb{:POST}()) === :blocking
    end
    @test _operation_execution_mode(OperationPolicy(:auto),
                                    post_exchange.property, swapping,
                                    Verb{:POST}(); direct=true) === :blocking
    markdown_swapping = HTTP.Request("POST", "/exchange",
        ["HX-Request" => "true", "HTMXO-Swap" => "outerHTML",
         "Accept" => "text/markdown"])
    for policy in (OperationPolicy(:auto), OperationPolicy(:polling))
        @test _operation_execution_mode(policy, post_exchange.property,
                                        markdown_swapping,
                                        Verb{:POST}()) === :blocking
    end

    app = PolicyApp()
    target = (context=nothing, root=app, leaf=app)
    marked_app = SlowInstrumentedPolicyApp()
    marked_target = (context=nothing, root=marked_app, leaf=marked_app)
    polls = NamedTuple[]
    old_polling = _operation_polling_impl[]
    old_terminal = _operation_ready_terminal_impl[]
    _operation_polling_impl[] =
        (render_result, _started, ip, keys, call_kwargs, transport) -> begin
            push!(polls, (; keys, call_kwargs, transport))
            transport.retain()
            h.aside("polling")
        end
    # Pin the ready-terminal probe to miss: routing (not terminal shape) is
    # under test here, and the instant fixture would otherwise resolve before
    # its follow-up poll on a fast machine. The probe itself is pinned
    # separately against the real extension.
    _operation_ready_terminal_impl[] =
        (_render_result, _started) -> (ready=false, value=nothing)
    try
        # A plain `:auto` route polls like a marked one — the marker-free
        # default (a881161): no annotation buys non-blocking transport.
        plain_operation = _run_operation(target, PolicyApp, :html,
                                         Verb{:GET}(), hx, 0, 0;
                                         operation_policy=OperationPolicy(:auto))
        @test repr("text/html", plain_operation.value) == "<aside>polling</aside>"
        @test length(polls) == 1
        @test only(polls).call_kwargs == (count=2,)
        plain_poll_url = only(polls).transport.poll_url
        @test startswith(plain_poll_url,
            "/html?count=2&__htmxo_poll=1&__htmxo_operation=")
        @test only(polls).transport.label == Long(:html)

        operation = _run_operation(marked_target,
                                   SlowInstrumentedPolicyApp, :instant,
                                   Verb{:GET}(), marked_hx, 0, 0;
                                   operation_policy=OperationPolicy(:auto))
        @test repr("text/html", operation.value) == "<aside>polling</aside>"
        @test length(polls) == 2
        @test polls[2].call_kwargs == (count=2,)
        poll_url = polls[2].transport.poll_url
        @test startswith(poll_url,
            "/instant?count=2&__htmxo_poll=1&__htmxo_operation=")
        @test polls[2].transport.label == Long(:instant)
        @test polls[2].transport.grace_period == 0.25

        custom_grace = _run_operation(marked_target,
                                      SlowInstrumentedPolicyApp, :instant,
                                      Verb{:GET}(), marked_hx, 0, 0;
                                      operation_policy=OperationPolicy(:auto; grace_period=0.05))
        @test repr("text/html", custom_grace.value) == "<aside>polling</aside>"
        @test last(polls).transport.grace_period == 0.05

        poll_request = HTTP.Request(
            "GET", poll_url, ["HX-Request" => "true"])
        polled = _run_operation(marked_target,
                                SlowInstrumentedPolicyApp, :instant,
                                Verb{:GET}(), poll_request, 0, 0;
                                operation_policy=OperationPolicy(:auto))
        @test repr("text/html", polled.value) == "<aside>polling</aside>"
        @test length(polls) == 4
        @test last(polls).call_kwargs == (count=2,)
        @test last(polls).transport.poll_url == poll_url
        @test last(polls).transport.label == Long(:instant)
        @test last(polls).transport.grace_period == 0.0

        # Heal: a poll the registry cannot resume re-executes fresh with the
        # poll request's current args instead of failing — drifted args, a
        # wiped registry (promotion restart), and a missing token alike. Each
        # heal mints a FRESH token (its poll URL carries it); the follow-up on
        # that fresh token then resumes (its URL stays put), which is what
        # keeps a heal from re-healing forever.
        drifted_request = HTTP.Request(
            "GET", replace(poll_url, "count=2" => "count=3"),
            ["HX-Request" => "true"])
        drifted = _run_operation(marked_target,
                                 SlowInstrumentedPolicyApp, :instant,
                                 Verb{:GET}(), drifted_request, 0, 0;
                                 operation_policy=OperationPolicy(:auto))
        @test repr("text/html", drifted.value) == "<aside>polling</aside>"
        healed_url = last(polls).transport.poll_url
        @test healed_url != poll_url
        @test startswith(healed_url,
            "/instant?count=3&__htmxo_poll=1&__htmxo_operation=")
        @test last(polls).call_kwargs == (count=3,)

        healed_followup = HTTP.Request(
            "GET", healed_url, ["HX-Request" => "true"])
        resumed = _run_operation(marked_target,
                                 SlowInstrumentedPolicyApp, :instant,
                                 Verb{:GET}(), healed_followup, 0, 0;
                                 operation_policy=OperationPolicy(:auto))
        @test repr("text/html", resumed.value) == "<aside>polling</aside>"
        @test last(polls).transport.poll_url == healed_url

        # The mismatch healed the requesting route without disturbing the
        # original operation: its own token still resumes.
        original = _run_operation(marked_target,
                                  SlowInstrumentedPolicyApp, :instant,
                                  Verb{:GET}(), poll_request, 0, 0;
                                  operation_policy=OperationPolicy(:auto))
        @test repr("text/html", original.value) == "<aside>polling</aside>"
        @test last(polls).transport.poll_url == poll_url

        _clear_operation_polls!()
        wiped = _run_operation(marked_target,
                               SlowInstrumentedPolicyApp, :instant,
                               Verb{:GET}(), poll_request, 0, 0;
                               operation_policy=OperationPolicy(:auto))
        @test repr("text/html", wiped.value) == "<aside>polling</aside>"
        @test last(polls).transport.poll_url != poll_url
        @test startswith(last(polls).transport.poll_url,
            "/instant?count=2&__htmxo_poll=1&__htmxo_operation=")

        tokenless = HTTP.Request(
            "GET", "/instant?count=2&__htmxo_poll=1", ["HX-Request" => "true"])
        missing = _run_operation(marked_target,
                                 SlowInstrumentedPolicyApp, :instant,
                                 Verb{:GET}(), tokenless, 0, 0;
                                 operation_policy=OperationPolicy(:auto))
        @test repr("text/html", missing.value) == "<aside>polling</aside>"
        @test startswith(last(polls).transport.poll_url,
            "/instant?count=2&__htmxo_poll=1&__htmxo_operation=")

        raw = _run_operation(target, PolicyApp, :raw, Verb{:GET}(),
                             HTTP.Request("GET", "/raw?count=3"), 0, 0;
                             operation_policy=OperationPolicy(:polling))
        @test raw.value isa MIMEResponse
        @test raw.value.content_type == "text/plain"
        @test raw.value.body == "raw:3"

        response = _run_operation(target, PolicyApp, :response, Verb{:GET}(),
                                  HTTP.Request("GET", "/response?count=4"), 0, 0;
                                  operation_policy=OperationPolicy(:polling))
        @test response.value.status == 202
        @test String(response.value.body) == "{\"count\":4}"

        ws = _run_operation(target, PolicyApp, :stream, Verb{:WEBSOCKET}(),
                            HTTP.Request("GET", "/stream?count=5"), 0, 0;
                            operation_policy=OperationPolicy(:polling))
        @test ws.value(nothing) == "ws:5"
        @test length(polls) == 9

        route!(app; operation_policy=:polling)
        raw_req = HTTP.Request("GET", "/raw?count=6", ["HX-Request" => "true"])
        raw_handler = first(HTTP.Handlers.gethandler(
            HTMXObjects.ROUTER, raw_req))
        raw_response = raw_handler(raw_req)
        @test raw_response.status == 200
        @test HTTP.header(raw_response, "Content-Type") == "text/plain"
        @test String(raw_response.body) == "raw:6"

        response_req = HTTP.Request("GET", "/response?count=7",
                                    ["HX-Request" => "true"])
        response_handler = first(HTTP.Handlers.gethandler(
            HTMXObjects.ROUTER, response_req))
        final_response = response_handler(response_req)
        @test final_response.status == 202
        @test HTTP.header(final_response, "Content-Type") == "application/json"
        @test String(final_response.body) == "{\"count\":7}"
        @test length(polls) == 9
    finally
        _operation_polling_impl[] = old_polling
        _operation_ready_terminal_impl[] = old_terminal
        _clear_operation_polls!()
    end

    # A DO handle is control flow, never body content. Treebars' `_polling_resolve`
    # done path is a CATCH-ALL — it hands whatever DO returned straight to
    # `render_result` — so the guard has to live on the `render_result` we pass in.
    # Emulate that seam exactly and assert no DO internals reach the response.
    _operation_polling_impl[] =
        (render_result, started, _ip, _keys, _call_kwargs, _transport) ->
            h.div(string(render_result(started)))
    try
        resolved = _run_operation(marked_target,
                                  SlowInstrumentedPolicyApp, :instant,
                                  Verb{:GET}(), marked_hx, 0, 0;
                                  operation_policy=OperationPolicy(:auto))
        html = repr("text/html", resolved.value)
        @test !contains(html, "Pending")
        @test !contains(html, "ThreadsafeDict")
    finally
        _operation_polling_impl[] = old_polling
    end

    # The funnel itself: an unresolved handle resolves to its value, ordinary
    # values pass through untouched.
    let cache = DynamicObjects.ThreadsafeDict()
        pending = Base.get!(cache, :probe; fetch=identity) do _status
            7
        end
        @test pending isa DynamicObjects.Pending
        @test _resolve_operation_value(pending) == 7
    end
    @test _resolve_operation_value(42) === 42
    @test _resolve_operation_value("plain") == "plain"

    stacked = only(filter(route -> route.name === :model,
                          semantic_descriptor(StackedSemanticRoute).routes))
    @test stacked.path == "/model"
    @test stacked.property.output.type === Vector{Float64}
    @test stacked.property.semantics.mmap
    @test stacked.property.semantics.progress
    @test stacked.property.semantics.pending
    @test only(filter(input -> input.name === :count,
                      stacked.property.inputs)).domain.kind === :declared
    @test length(HTMXObjects.DynamicObjects.static_domain(
        HTMXObjects.DynamicObjects.property_options(
            StackedSemanticRoute(), :count)).options) == 3
end

# Identical mutation submissions are actions, not reads: every POST/PUT/PATCH/
# DELETE request executes its body even when a retained root sees the same verb,
# path, and arguments again. GET remains compute-at-most-once on that same
# property name, proving the policy is declaration/verb scoped rather than a
# DynamicObjects name-wide `@fresh` trait.
@testitem "mutation routes execute fresh while GET remains memoized" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    reset_mutation_verbs!()
    provider = RootProvider(
        scope=:session,
        key=_req -> "mutation-verbs",
        retention=RootRetention(max_entries=1),
    )
    route!(MutationVerbApp(); root_provider=provider,
           operation_policy=OperationPolicy(:blocking))

    function twice(verb)
        first = dispatch(verb, "/mutation_probe")
        second = dispatch(verb, "/mutation_probe")
        @test first.status == 200
        @test second.status == 200
        String(first.body), String(second.body)
    end

    get_first, get_second = twice(:GET)
    @test contains(get_first, "get:1")
    @test contains(get_second, "get:1")
    @test contains(get_first, "child:1")

    for verb in (:POST, :PUT, :PATCH, :DELETE)
        first, second = twice(verb)
        label = lowercase(String(verb))
        @test contains(first, "$label:1")
        @test contains(second, "$label:2")
        @test contains(first, "child:1")
        @test contains(second, "child:1")
    end
    @test mutation_verb_runs[:CHILD] == 1

    routes = filter(route -> route.name === :mutation_probe,
                    semantic_descriptor(MutationVerbApp).routes)
    @test length(routes) == 5
    get_route = only(filter(route -> route.verb === :GET, routes))
    @test !get_route.property.semantics.fresh
    @test get_route.property.semantics.memoized
    @test get_route.property.output.materialization.tier === :automatic
    for route in filter(route -> route.verb !== :GET, routes)
        @test route.property.semantics.fresh
        @test !route.property.semantics.memoized
        @test !route.property.semantics.pending
        @test route.property.output.materialization.tier === :recompute
    end
end

# A stream route's value is a function that holds the route's object. A retained
# root kept it like a page's value, so an app of 1 MiB or more was saved to disk
# with it, or failed to be with a warning (snag sse-route-body-i-8a105203). A body
# that reads the request was never kept, so these bodies do not.
@testitem "stream routes run fresh per connection on a retained root" setup=[HTMXOTestImports] tags=[:unit, :semantic, :sse, :ws] begin
    import HTMXObjects: _operation_target, _registered_root_provider, _run_operation

    @htmx struct StreamFreshApp
        ballast::Vector{Float64}
        subs::KeySubscriptions
        @get feed(; key::Vector{String}=String[]) = h.p("page")
        @sse feed(; key::Vector{String}=String[]) = (; key, subs)
        @ws feed(; key::Vector{String}=String[]) = (; key, subs)
    end

    # What a connection's body returns, called as its handler does.
    function connect(verb, transport)
        req = HTTP.Request("GET", "/feed?key=a&key=b")
        target = _operation_target(_registered_root_provider(StreamFreshApp, RootProvider()),
                                   StreamFreshApp, Symbol[], req, "", 0, transport)
        @test target.governed && target.retention !== nothing
        operation = _run_operation(target, StreamFreshApp, :feed, verb, req, 0, 0)
        operation.value(SSEStream(IOBuffer(), req))
    end

    mktempdir() do dir
        subs = KeySubscriptions()
        app = StreamFreshApp(zeros(2^18), subs; __cache_base__=dir)   # 2 MiB
        route!(app)
        semantic_app(app; select=e -> e.verb === :GET)   # keeps the root across requests
        for (verb, transport) in ((Verb{:SSE}(), :sse), (Verb{:WEBSOCKET}(), :websocket))
            @test_logs min_level=Base.CoreLogging.Warn for _ in 1:2
                got = connect(verb, transport)
                @test got.key == ["a", "b"]
                @test got.subs === subs   # the app's own registry, not a reloaded copy
            end
        end
        @test isempty(readdir(dir))
    end

    # The rule belongs to the verb: a page of the same name is still memoized.
    routes = filter(route -> route.name === :feed, semantic_descriptor(StreamFreshApp).routes)
    @test sort([route.verb for route in routes]) == [:GET, :SSE, :WEBSOCKET]
    for route in routes
        stream = route.verb !== :GET
        @test route.property.semantics.fresh == stream
        @test route.property.semantics.memoized == !stream
        @test route.property.output.materialization.tier === (stream ? :recompute : :automatic)
    end
end

# A route computation may finish quickly by returning ANOTHER compute-at-most-
# once handle. The grace path must keep the whole handle chain inside one grace
# budget; treating the ready outer handle as a terminal value makes
# `_resolve_operation_value` fetch the inner handle and blocks the first HX
# response until the real work finishes.
@testitem "automatic polling grace does not block on a nested pending handle" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _operation_grace_fetch, _resolve_operation_value
    import HTMXObjects.DynamicObjects

    extension = Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt)
    @test extension !== nothing

    gate = Base.Event()
    inner_cache = DynamicObjects.ThreadsafeDict()
    outer_cache = DynamicObjects.ThreadsafeDict()
    inner = Base.get!(inner_cache, :inner; fetch=identity) do _status
        wait(gate)
        7
    end
    outer = Base.get!(outer_cache, :outer; fetch=identity) do _status
        inner
    end
    @test timedwait(() -> isready(outer), 2.0;
                    pollint=0.001) === :ok

    grace_task = @async _operation_grace_fetch(
        _resolve_operation_value, outer, 0.1)
    grace_state = timedwait(() -> istaskdone(grace_task), 0.5;
                           pollint=0.005)
    grace_state === :ok || notify(gate)
    grace = fetch(grace_task)
    @test grace_state === :ok
    @test !grace.ready

    grace_state === :ok && notify(gate)
    @test timedwait(() -> isready(inner), 2.0;
                    pollint=0.001) === :ok
    terminal = _operation_grace_fetch(
        _resolve_operation_value, outer, 0.1)
    @test terminal.ready
    @test terminal.value == 7
end

# A browser navigation has page chrome available before its slow operation does.
# `:auto` therefore spends the grace budget on the initial request and defers
# only past it: the shell returns without waiting for the slow operation, the
# operation starts exactly once, and the load-triggered HX request joins that
# in-flight operation instead of starting a second compute. The proxy prefix
# must survive BOTH generated hops: the initial load URL and every later poll.
@testitem "direct rich pages load async and preserve their external prefix" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_operation_polls!, _operation_page_load,
        _operation_polling_impl

    reset_slow_page!()
    _clear_operation_polls!()
    provider = RootProvider(
        scope=:job,
        key=_req -> "direct-page-unit",
        retention=RootRetention(max_entries=2),
    )
    route!(SlowPagePolicyApp(); root_provider=provider,
           operation_policy=OperationPolicy(:auto; keep_progress=false))
    router = HTMXObjects.ROUTER

    drive(target, headers=Pair{String,String}[]) = begin
        request = HTTP.Request("GET", target, headers, UInt8[])
        handler = first(HTTP.Handlers.gethandler(router, request))
        @test handler !== HTTP.Handlers.default404
        handler(request)
    end

    direct_headers = [
        "Accept" => "text/html,application/xhtml+xml",
        "X-Forwarded-Prefix" => "/p/SbPMX/",
    ]
    # Exclude first-call Julia compilation from the latency assertion. The warm
    # call runs on its own memoization key so the measured call still starts a
    # fresh (gated) operation; release it, let it finish, then reset to pristine.
    warm = drive("/slow?count=0", direct_headers)
    @test warm.status == 200
    @test timedwait(() -> slow_page_runs[] == 1, 5.0;
                    pollint=0.01) === :ok
    release_slow_page!()
    sleep(0.2)
    reset_slow_page!()
    _clear_operation_polls!()
    elapsed = @elapsed direct = drive("/slow?count=4", direct_headers)
    body = String(direct.body)
    @test elapsed < 1.0
    @test direct.status == 200
    @test contains(body, "DIRECT PAGE SHELL")
    @test contains(body, "data-htmxo-operation-load")
    @test contains(body,
        "hx-get=\"/p/SbPMX/slow?count=4&amp;__htmxo_page_load=")
    @test contains(body, "&amp;__htmxo_operation=")
    @test match(r"__htmxo_page_load=[0-9a-f]{32}&amp;__htmxo_operation=[0-9a-f]{64}",
        body) !== nothing
    load_match = match(r"hx-get=\"([^\"]+)\"", body)
    @test load_match !== nothing
    external_load_url = replace(only(load_match.captures), "&amp;" => "&")
    @test !contains(external_load_url, "__htmxo_poll")
    @test contains(body, "hx-trigger=\"load\"")
    @test contains(body, "hx-target=\"this\"")
    @test contains(body, "hx-swap=\"outerHTML\"")
    # Started but not awaited: the response above already returned while the
    # gate is still closed, and the body runs exactly once.
    @test timedwait(() -> slow_page_runs[] == 1, 5.0;
                    pollint=0.01) === :ok

    progress_loader = repr("text/html", _operation_page_load(
        HTTP.Request("GET", "/slow?count=4"), "/p/SbPMX"))
    @test contains(progress_loader,
        "hx-get=\"/p/SbPMX/slow?count=4\"")
    @test !contains(progress_loader, "__htmxo_page_load")

    attached_loader = repr("text/html", _operation_page_load(
        HTTP.Request("GET", "/slow?count=4"), "/p/SbPMX"; poll_token="abc"))
    @test contains(attached_loader,
        "hx-get=\"/p/SbPMX/slow?count=4&amp;__htmxo_operation=abc\"")
    @test !contains(attached_loader, "__htmxo_page_load")
    @test !contains(attached_loader, "__htmxo_poll")

    terminal_loader = repr("text/html", _operation_page_load(
        HTTP.Request("GET", "/slow?count=4"), "/p/SbPMX";
        replace_terminal=true, poll_token="abc"))
    @test contains(terminal_loader, "id=\"htmxo-operation-load-")
    terminal_match = match(r"hx-get=\"([^\"]+)\"", terminal_loader)
    @test terminal_match !== nothing
    @test match(r"^/p/SbPMX/slow\?count=4&amp;__htmxo_page_load=[0-9a-f]{32}&amp;__htmxo_operation=abc$",
        only(terminal_match.captures)) !== nothing

    internal_load_url = replace(external_load_url, "/p/SbPMX" => ""; count=1)

    transports = Any[]
    old_polling = _operation_polling_impl[]
    _operation_polling_impl[] =
        (_render, _started, _ip, _keys, _call_kwargs, transport) -> begin
            push!(transports, transport)
            transport.retain()
            h.aside("polling")
        end
    try
        hx_headers = [
            "Accept" => "text/html",
            "HX-Request" => "true",
            "X-Forwarded-Prefix" => "/p/SbPMX",
        ]
        started = drive(internal_load_url, hx_headers)
        started_body = String(started.body)
        @test contains(started_body, "data-htmxo-operation-runtime")
        @test contains(started_body, "id=\"htmxo-operation-load-")
        @test contains(started_body, "<aside>polling</aside>")
        # The refetch joins the initial request's operation: the body runs
        # exactly once across both hops. A second spawn would increment at
        # body start, immediately, so a short settle proves the negative.
        @test slow_page_runs[] == 1
        sleep(0.3)
        @test slow_page_runs[] == 1
        poll_url = only(transports).poll_url
        @test startswith(poll_url, "/p/SbPMX/slow?count=4&__htmxo_page_load=")
        @test contains(poll_url, "&__htmxo_operation=")
        @test contains(poll_url, "&__htmxo_poll=1")
        @test only(transports).page_load_id !== nothing

        internal_poll_url = replace(poll_url, "/p/SbPMX" => ""; count=1)
        polled = drive(internal_poll_url, hx_headers)
        @test String(polled.body) == "<aside>polling</aside>"
        @test last(transports).poll_url == poll_url
    finally
        release_slow_page!()
        _operation_polling_impl[] = old_polling
        _clear_operation_polls!()
    end
end

# htmx's history restore (`HX-History-Restore-Request`, an XHR sending
# `Accept: */*` and, by default, `HX-Request: true`) replaces the whole body,
# so a slow page route answers it as a direct visit: the shell with its
# load-triggered operation region, never a bare poller that would become the
# whole page (snag history-restore-e9d56a74).
@testitem "a history restore of a slow page route loads like a direct visit" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_operation_polls!, _operation_polling_impl

    reset_slow_page!()
    _clear_operation_polls!()
    route!(SlowPagePolicyApp(); operation_policy=OperationPolicy(:auto; keep_progress=false))
    drive(target, headers) = begin
        request = HTTP.Request("GET", target, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, request))(request)
    end
    old_polling = _operation_polling_impl[]
    _operation_polling_impl[] =
        (_render, _started, _ip, _keys, _call_kwargs, transport) -> begin
            transport.retain()
            h.aside("polling")
        end
    try
        restored = String(drive("/slow?count=5", ["HX-Request" => "true",
            "HX-History-Restore-Request" => "true",
            "HX-Current-URL" => "http://host/slow?count=5"]).body)
        @test contains(restored, "DIRECT PAGE SHELL")
        @test contains(restored, "data-htmxo-operation-load")
        @test contains(restored, "hx-trigger=\"load\"")
        @test !contains(restored, "<aside>polling</aside>")
        # The control: an ordinary swap of the same route polls, bare.
        swapped = String(drive("/slow?count=6", ["HX-Request" => "true",
            "HX-Current-URL" => "http://host/"]).body)
        @test contains(swapped, "<aside>polling</aside>")
        @test !contains(swapped, "DIRECT PAGE SHELL")
    finally
        release_slow_page!()
        _operation_polling_impl[] = old_polling
        _clear_operation_polls!()
    end
end

# A direct visit spends the grace budget before deferring, so an operation
# that finishes within it renders inline in the shell: one response, no blank
# placeholder, no hx-load refetch. Pins the byte shape against the `:blocking`
# workaround — for a fast operation the two must agree exactly.
# A speculative request (htmx's preload extension, `HX-Preloaded: true`) runs
# nothing on a route that did not opt in with `@preload`, and nothing on a
# mutation even if it did: the answer is an uncacheable empty 204.
@testitem "preload requests do no work on unmarked routes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_preloads!, _preload_ops

    reset_preload!()
    _clear_preloads!()
    route!(PreloadApp())
    router = HTMXObjects.ROUTER
    drive(target, headers; method="GET") = begin
        request = HTTP.Request(method, target, headers, UInt8[])
        handler = first(HTTP.Handlers.gethandler(router, request))
        @test handler !== HTTP.Handlers.default404
        handler(request)
    end
    preload = ["HX-Request" => "true", "HX-Preloaded" => "true",
               "HTMXO-Client" => "0"^32]

    r = drive("/plain?n=1", preload)
    @test r.status == 204
    @test HTTP.header(r, "Cache-Control") == "no-store"
    @test isempty(r.body)
    r = drive("/submit", preload; method="POST")
    @test r.status == 204
    # Polls, attaches and form refreshes belong to a live transport, never to
    # a preload — even on a marked route.
    @test drive("/slow?n=9&__htmxo_poll=1", preload).status == 204
    @test drive("/slow?n=9&__htmxo_operation=abc", preload).status == 204
    sleep(0.2)
    @test preload_count(:plain) == 0
    @test preload_count(:submit) == 0
    @test preload_count(:slow) == 0
    @test isempty(_preload_ops)

    # The same request without the preload marker is served as always.
    r = drive("/plain?n=1", ["HX-Request" => "true"])
    @test r.status == 200
    @test contains(String(r.body), "plain:1")
    @test preload_count(:plain) == 1
end

# An operation that finishes within the grace budget answers the preload with
# the fragment itself, reusable by the browser for `PRELOAD_MAX_AGE` seconds —
# but only by the page that preloaded it (`Vary: HTMXO-Client`). The server
# keeps nothing behind: a click that misses the browser cache computes fresh.
@testitem "fast @preload routes answer a browser-reusable fragment" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_preloads!, _preload_ops

    reset_preload!()
    _clear_preloads!()
    route!(PreloadApp())
    router = HTMXObjects.ROUTER
    drive(target, headers) = begin
        request = HTTP.Request("GET", target, headers, UInt8[])
        first(HTTP.Handlers.gethandler(router, request))(request)
    end
    preload = ["HX-Request" => "true", "HX-Preloaded" => "true",
               "HTMXO-Client" => "1"^32]

    # Exclude first-call compilation from the grace budget.
    for n in 100:102
        drive("/fast?n=$(n)", preload)
    end
    sleep(0.2)
    _clear_preloads!()
    reset_preload!()

    r = drive("/fast?n=1", preload)
    @test r.status == 200
    @test contains(String(r.body), "fast:1")
    @test HTTP.header(r, "Cache-Control") == "private, max-age=10"
    @test contains(HTTP.header(r, "Vary"), "HX-Request")
    @test contains(HTTP.header(r, "Vary"), "HTMXO-Client")
    @test preload_count(:fast) == 1
    @test isempty(_preload_ops)

    # The click itself is an ordinary, uncached response.
    click = drive("/fast?n=1", ["HX-Request" => "true", "HTMXO-Client" => "1"^32])
    @test click.status == 200
    @test HTTP.header(click, "Cache-Control", "") == ""

    old = HTMXObjects.PRELOAD_MAX_AGE[]
    try
        HTMXObjects.PRELOAD_MAX_AGE[] = 0
        r = drive("/fast?n=2", preload)
        @test r.status == 200
        @test HTTP.header(r, "Cache-Control", "") == ""
    finally
        HTMXObjects.PRELOAD_MAX_AGE[] = old
    end
end

# A slow operation answers the preload with 204 and keeps running; the click
# from the same page (same `HTMXO-Client`) joins it instead of recomputing on
# its fresh root. Another page — or a preload without a client id — never
# shares it.
@testitem "slow @preload routes prewarm and the click joins" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_preloads!, _preload_ops, _clear_operation_polls!

    reset_preload!()
    _clear_preloads!()
    _clear_operation_polls!()
    route!(PreloadApp())
    router = HTMXObjects.ROUTER
    drive(target, headers) = begin
        request = HTTP.Request("GET", target, headers, UInt8[])
        first(HTTP.Handlers.gethandler(router, request))(request)
    end
    a, b = "a"^32, "b"^32
    preload(client) = ["HX-Request" => "true", "HX-Preloaded" => "true",
                       "HTMXO-Client" => client]
    click(client) = ["HX-Request" => "true", "HTMXO-Client" => client]

    try
        # Exclude first-call compilation from the latency assertion: warm the
        # preload and join paths on their own args with the gate open.
        release_preload!()
        drive("/slow?n=0", preload(a))
        drive("/slow?n=0", click(a))
        drive("/slow?n=-1", preload(a))
        sleep(0.2)
        _clear_preloads!()
        _clear_operation_polls!()
        reset_preload!()

        elapsed = @elapsed r = drive("/slow?n=1", preload(a))
        @test r.status == 204
        @test elapsed < 2.0
        @test timedwait(() -> preload_count(:slow) == 1, 5.0; pollint=0.01) === :ok
        @test length(_preload_ops) == 1

        release_preload!()
        sleep(0.2)
        joined = drive("/slow?n=1", click(a))
        @test joined.status == 200
        @test contains(String(joined.body), "slow:1")
        @test preload_count(:slow) == 1
        @test isempty(_preload_ops)

        # Another page's click starts its own compute; page a's operation
        # stays claimable by page a alone.
        release_preload!()
        reset_preload!()
        @test drive("/slow?n=2", preload(a)).status == 204
        @test timedwait(() -> preload_count(:slow) == 1, 5.0; pollint=0.01) === :ok
        drive("/slow?n=2", click(b))
        @test timedwait(() -> preload_count(:slow) == 2, 5.0; pollint=0.01) === :ok
        @test length(_preload_ops) == 1

        # Without a client id a slow preload still starts, but keeps nothing
        # it could hand on.
        _clear_preloads!()
        @test drive("/slow?n=3", ["HX-Request" => "true", "HX-Preloaded" => "true"]).status == 204
        @test timedwait(() -> preload_count(:slow) == 3, 5.0; pollint=0.01) === :ok
        @test isempty(_preload_ops)
    finally
        release_preload!()
        _clear_preloads!()
        _clear_operation_polls!()
    end
end

# A click that arrives while the preload's operation is still running gets the
# polling transport for THAT operation: its poller carries a token bound to the
# preloaded compute, and the finished poll answers its value — one run total.
@testitem "a click during a running preload polls the preloaded operation" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_preloads!, _preload_ops, _clear_operation_polls!,
        _operation_polling_impl

    reset_preload!()
    _clear_preloads!()
    _clear_operation_polls!()
    route!(PreloadApp(); operation_policy=OperationPolicy(:auto; keep_progress=false))
    router = HTMXObjects.ROUTER
    drive(target, headers) = begin
        request = HTTP.Request("GET", target, headers, UInt8[])
        first(HTTP.Handlers.gethandler(router, request))(request)
    end
    client = "c"^32
    hx = ["HX-Request" => "true", "HTMXO-Client" => client]

    transports = Any[]
    old_polling = _operation_polling_impl[]
    _operation_polling_impl[] =
        (_render, _started, _ip, _keys, _call_kwargs, transport) -> begin
            push!(transports, transport)
            transport.retain()
            h.aside("polling")
        end
    try
        @test drive("/slow?n=4", ["HX-Preloaded" => "true"; hx]).status == 204
        @test timedwait(() -> preload_count(:slow) == 1, 5.0; pollint=0.01) === :ok
        started = drive("/slow?n=4", hx)
        @test String(started.body) == "<aside>polling</aside>"
        sleep(0.3)
        @test preload_count(:slow) == 1
        @test isempty(_preload_ops)
        poll_url = only(transports).poll_url
        @test contains(poll_url, "__htmxo_poll=1")
        @test contains(poll_url, "__htmxo_operation=")

        release_preload!()
        sleep(0.3)
        polled = drive(poll_url, hx)
        @test contains(String(polled.body), "slow:4")
        @test preload_count(:slow) == 1
    finally
        release_preload!()
        _operation_polling_impl[] = old_polling
        _clear_preloads!()
        _clear_operation_polls!()
    end
end

# Under `:blocking` there is no poller to hand over: the click waits for the
# preloaded compute and answers its value, still without a second run.
@testitem "blocking routes join a running preload by waiting for it" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_preloads!, _preload_ops

    reset_preload!()
    _clear_preloads!()
    route!(PreloadApp(); operation_policy=OperationPolicy(:blocking))
    router = HTMXObjects.ROUTER
    drive(target, headers) = begin
        request = HTTP.Request("GET", target, headers, UInt8[])
        first(HTTP.Handlers.gethandler(router, request))(request)
    end
    hx = ["HX-Request" => "true", "HTMXO-Client" => "d"^32]
    try
        @test drive("/slow?n=5", ["HX-Preloaded" => "true"; hx]).status == 204
        @test timedwait(() -> preload_count(:slow) == 1, 5.0; pollint=0.01) === :ok
        pending_click = Threads.@spawn drive("/slow?n=5", hx)
        sleep(0.3)
        @test !istaskdone(pending_click)
        release_preload!()
        clicked = fetch(pending_click)
        @test clicked.status == 200
        @test contains(String(clicked.body), "slow:5")
        @test preload_count(:slow) == 1
        @test isempty(_preload_ops)
    finally
        release_preload!()
        _clear_preloads!()
    end
end

@testitem "fast direct-page operations render inline in a single response" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    route!(FastPagePolicyApp())
    router = HTMXObjects.ROUTER

    drive(target, headers=Pair{String,String}[]) = begin
        request = HTTP.Request("GET", target, headers, UInt8[])
        handler = first(HTTP.Handlers.gethandler(router, request))
        @test handler !== HTTP.Handlers.default404
        handler(request)
    end

    direct_headers = ["Accept" => "text/html,application/xhtml+xml"]
    # Compile the route's compute first: a first call's compile time alone can
    # outlast the grace budget, and how much of it earlier items already
    # paid depends on suite order. The contract under test is the warm one.
    @test drive("/fast", ["HX-Request" => "true"]).status == 200
    direct = drive("/fast", direct_headers)
    body = String(direct.body)
    @test direct.status == 200
    @test contains(body, "FAST PAGE SHELL")
    @test contains(body, "fast content")
    @test !contains(body, "data-htmxo-operation-load")
    @test !contains(body, "hx-trigger=\"load\"")

    route!(FastPagePolicyApp(); operation_policy=OperationPolicy(:blocking))
    blocked = drive("/fast", direct_headers)
    @test blocked.status == 200
    @test String(blocked.body) == body
end

@testitem "mounted direct-page polling completes in a real browser" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_slow_page!()
        _clear_operation_polls!()
        provider = RootProvider(
            scope=:job,
            key=_req -> "direct-page-browser",
            retention=RootRetention(max_entries=2),
        )
        route!(SlowPagePolicyApp(); root_provider=provider,
               operation_policy=OperationPolicy(:auto; keep_progress=false))
        router = HTMXObjects.ROUTER
        prefix = "/p/SbPMX"
        forwarded_targets = String[]
        released = Ref(false)

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do outer
            external_target = String(outer.target)
            path = HTTP.URI(external_target).path
            startswith(path, prefix * "/") || return HTTP.Response(404)
            push!(forwarded_targets, external_target)

            internal_target = external_target[length(prefix) + 1:end]
            headers = Pair{String,String}[
                String(key) => String(value) for (key, value) in outer.headers
                if lowercase(String(key)) != "x-forwarded-prefix"
            ]
            push!(headers, "X-Forwarded-Prefix" => prefix)
            inner = HTTP.Request(String(outer.method), internal_target,
                                 headers, outer.body)
            handler = first(HTTP.Handlers.gethandler(router, inner))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            response = handler(inner)
            body = String(response.body)
            if !released[] && contains(body, "hx-trigger=\"every ")
                released[] = true
                # The poller response is already materialized, so releasing
                # here still guarantees that the browser mounts it before the
                # first terminal poll. A real-time sleep races Chromium's
                # virtual-time budget and can fire only after the dump ends.
                release_slow_page!()
            end
            response
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port$prefix/slow?count=9"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=12000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            @test contains(dom, "data-first-shell=\"1\"")
            @test contains(dom, "data-first-poller=\"1\"")
            @test contains(dom, "data-first-terminal-pause=\"0\"")
            @test contains(dom, "data-first-terminal-poll=\"0\"")
            @test contains(dom, "data-first-terminal-progress=\"0\"")
            @test contains(dom, "data-second-shell=\"1\"")
            @test contains(dom, "data-second-inline-terminal=\"1\"")
            @test contains(dom, "data-terminal=\"1\"")
            @test contains(dom, "data-second-direct-terminal=\"1\"")
            @test !contains(dom, "data-second-poller=\"1\"")
            @test contains(dom, "id=\"slow-page-terminal\"")
            @test contains(dom, "terminal:9")
            @test slow_page_runs[] == 1
            # Four proxied hops under the attach flow: the visit-1 shell, its
            # attach refetch, the terminal poll, and the memoized inline
            # reload (which needs no refetch of its own).
            @test length(forwarded_targets) >= 4
            @test all(target -> startswith(target, prefix * "/slow"),
                      forwarded_targets)
            @test any(target -> contains(target, "__htmxo_poll=1"),
                      forwarded_targets)
        finally
            released[] || release_slow_page!()
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "live_refresh terminal swaps through the target's own style" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    html = repr("text/html", HTMXObjects.live_refresh_script())
    # The diverted terminal must swap through swap-style extensions exactly
    # like the ajax path: without `contextElement` htmx never consults
    # extensions and a `morph:outerHTML` terminal silently falls back to
    # `innerHTML`, nesting the result inside the live target (duplicate
    # ids, double polling, reporter stranded inside).
    @test contains(html, "contextElement")
    # Engine-absent fallback: a `morph:*` terminal keeps the outer/inner
    # distinction via the core style instead of the innerHTML fallback.
    @test contains(html, "morph:innerHTML")
    # `htmx.swap` fires no `htmx:beforeSwap`, so the terminal is offered to
    # the live target's gate first, marked so this script's own listener and
    # the poll-retire listener leave the offer alone.
    @test contains(html, "'htmx:beforeSwap', d)")
    @test contains(html, "htmxoLiveTerminal")
    auto_html = repr("text/html", HTMXObjects.auto_terminal_script())
    @test contains(auto_html, "htmxoLiveTerminal")
    # Both scripts unwrap single-root terminals without a throwaway `<template>`
    # DOM parse + `.innerHTML` round-trip, and never embed a literal end-script
    # tag inside their inline `<script>` body.
    @test contains(html, "function unwrapOpening(")
    @test contains(auto_html, "function unwrapOpening(")
    for rendered in (html, auto_html)
        inner_js = replace(rendered, r"^<script[^>]*>" => "", r"</script>$" => "")
        @test !occursin(r"</script"i, inner_js)
    end
end

@testitem "auto terminal unwrap keeps bare single-run live content" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_auto_unwrap!()
        _clear_operation_polls!()
        route!(AutoUnwrapApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            handler(req)
        end

        try
            warm_browser_page("http://127.0.0.1:$port/")
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=15000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            # Driver control: the full flow (swap, unwrap, ping click,
            # second swap) ran to completion.
            @test contains(dom, "data-unwrap-done=\"1\"")
            @test contains(dom, "id=\"unwrap-shell\"")
            @test contains(dom, "id=\"unwrap-target\"")
            # Bare end state: outer and nested wrappers gone, exactly the
            # route fragment left (the reporter-diverted terminal excluded).
            @test contains(dom, "data-unwrap-bare=\"1\"")
            @test contains(dom, "id=\"unwrap-nested-done\"")
            # Single execution: the payload script ran at insert only. The
            # innerHTML re-parse used to run it a second time (`runs:2`).
            @test contains(dom, ">runs:1<")
            # Moved nodes keep htmx behavior: the ping click swapped.
            @test contains(dom, "data-unwrap-ping=\"1\"")
            @test contains(dom, "id=\"unwrap-pinged\"")
            @test auto_unwrap_pings[] == 1
            # The live-reporter guard held: reporter-diverted terminals
            # stay wrapped.
            @test contains(dom, "data-unwrap-reporter=\"1\"")
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "unwrap resolution settles compose boxes" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        _clear_operation_polls!()
        route!(ComposeSettleApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            handler(req)
        end

        try
            warm_browser_page("http://127.0.0.1:$port/")
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=15000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            # Driver control: the resolution swap ran, the box bound, and the
            # wrapper unwrapped to the bare fragment.
            @test contains(dom, "data-settle-done=\"1\"")
            @test contains(dom, "id=\"settle-shell\"")
            @test contains(dom, "id=\"settle-target\"")
            @test contains(dom, "data-settle-bound=\"1\"")
            @test contains(dom, "id=\"settle-done\"")
            # The unwrap mirrors htmx's settle event onto the moved nodes:
            # body-level listeners saw the resolution settle (pre-fix the
            # settle count was zero — afterSwap yes / afterSettle no).
            m = match(r"data-settle-settles=\"(\d+)\"", dom)
            @test !isnothing(m) && parse(Int, only(m.captures)) >= 1
            s = match(r"data-settle-swaps=\"(\d+)\"", dom)
            @test !isnothing(s) && parse(Int, only(s.captures)) >= 1
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "live-refresh morph:outerHTML terminal morphs in place" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_live_morph!()
        _clear_operation_polls!()
        route!(LiveMorphApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = String(req.target)
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            resp = handler(req)
            body = String(resp.body)
            if startswith(HTTP.URI(target).path, "/panel") &&
                    !contains(target, "__htmxo_poll") &&
                    contains(body, "__htmxo_poll")
                live_morph_interims[] += 1
            end
            resp
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=15000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            # Driver controls: the fast settle plus both slow divert cycles
            # ran to completion.
            @test contains(dom, "data-live-morph-done=\"1\"")
            @test contains(dom, "rows n=3")
            # Exactly one live section: the diverted terminals morphed in
            # place instead of nesting (pre-fix: 2, a duplicate id).
            @test length(collect(eachmatch(r"id=\"live-morph\"", dom))) == 1
            # No reporter left: it was a true sibling of the section while
            # a refresh ran (never stranded inside it), and left the page
            # with the refresh (snag `live-reporter-br-4331f0a6`).
            @test !occursin(r"<(div|tr) class=\"htmxo-live-reporter\"", dom)
            @test contains(dom, "rows n=3</section>")
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "live-refresh morph terminal replaces without the morph engine" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_live_morph!()
        _clear_operation_polls!()
        route!(LiveMorphNoExtApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = String(req.target)
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            resp = handler(req)
            body = String(resp.body)
            if startswith(HTTP.URI(target).path, "/panel") &&
                    !contains(target, "__htmxo_poll") &&
                    contains(body, "__htmxo_poll")
                live_morph_interims[] += 1
            end
            resp
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=15000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            @test contains(dom, "data-live-morph-done=\"1\"")
            @test contains(dom, "rows n=2")
            # No morph engine on the page: the `morph:outerHTML` terminal
            # keeps replace semantics via core `outerHTML` — one section,
            # current content, no nesting.
            @test length(collect(eachmatch(r"id=\"live-morph\"", dom))) == 1
            # No reporter is left, in the section or beside it: each left
            # the page with its refresh, the one beside the replaced node
            # too (snag `live-reporter-br-4331f0a6`).
            sec = match(r"<section id=\"live-morph\".*?</section>"s, dom)
            @test !isnothing(sec)
            @test !contains(sec.match, "htmxo-live-reporter")
            @test !occursin(r"<(div|tr) class=\"htmxo-live-reporter\"", dom)
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "live-refresh terminal passes the target's beforeSwap gate" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_live_gate!()
        _clear_operation_polls!()
        route!(LiveGateApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = String(req.target)
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            resp = handler(req)
            body = String(resp.body)
            if startswith(HTTP.URI(target).path, "/panel") &&
                    !contains(target, "__htmxo_poll") &&
                    contains(body, "__htmxo_poll")
                live_gate_interims[] += 1
            end
            resp
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=15000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            # Both slow refreshes really diverted (an interim poller each).
            @test live_gate_interims[] == 2
            @test contains(dom, "data-gate-done=\"1\"")
            # The gate saw the diverted terminals on the live target itself.
            @test contains(dom, "data-gate-terminal=\"1\"")
            # Render 2 kept render 1's hash: the gate skipped its terminal, so
            # the live element, its client-only state and its JS identity
            # survived, and the reporter was cleared. Before the fix the
            # terminal swapped in regardless and no veto ever happened.
            @test contains(dom, "data-gate-identity=\"1\"")
            @test contains(dom, "data-gate-text=\"1\"")
            @test contains(dom, "data-gate-client=\"1\"")
            @test contains(dom, "data-gate-reporter=\"1\"")
            # Render 3 changed the hash: it swapped in (a new element) and the
            # gate's rewritten response carried the client state into it.
            @test contains(dom, "data-gate-replaced=\"1\"")
            @test contains(dom, "data-gate-one-veto=\"1\"")
            sec = match(r"<section[^>]*id=\"live-gate\"[^>]*>rows n=3</section>", dom)
            @test !isnothing(sec)
            @test !isnothing(sec) && contains(sec.match, "data-client=\"kept\"")
            @test length(collect(eachmatch(r"id=\"live-gate\"", dom))) == 1
            @test !contains(dom, "data-htmxo-live-busy=\"")
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "live_refresh event-driven marker diverts with the request's style" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    html = repr("text/html", HTMXObjects.live_refresh_script())
    # Opt-in marker for event-driven aggregate targets: presence-only, the
    # value is ignored.
    @test contains(html, "data-htmxo-live")
    # The diverted terminal reuses the requesting element's swap style: an
    # ajax `swap:` option or `HX-Reswap` header first, then the requester's
    # `hx-swap` stashed at request start, then the target's own attribute.
    @test contains(html, "htmx:configRequest")
    @test contains(html, "__htmxoSwapStyle")
    @test contains(html, "swapOverride")
    # Marked aggregates stamp settled once they hold non-poller content —
    # server-rendered content diverts from the first refresh, empty
    # placeholders and first-paint pollers stay unstamped until a terminal.
    @test contains(html, "holdsSettledContent")
    # A `none` style swaps nothing — there is no flash to prevent, so the
    # interim is left for htmx to no-op naturally instead of diverting.
    @test contains(html, "=== 'none'")
end

@testitem "live-refresh event-driven marker holds content plus progress" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_event_morph!()
        _clear_operation_polls!()
        route!(LiveEventMorphApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = String(req.target)
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            resp = handler(req)
            body = String(resp.body)
            path = HTTP.URI(target).path
            if (startswith(path, "/panel") || startswith(path, "/control")) &&
                    !contains(target, "__htmxo_poll") &&
                    contains(body, "__htmxo_poll")
                event_morph_interims[] += 1
            end
            resp
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=15000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            # Driver controls: the marked target settled at load, both event
            # cycles (button click, then htmx.ajax) held rows without ever
            # mounting a poller, the unmarked control DID flash (the red
            # control — the harness sees the interim the marker diverts),
            # and everything ran to completion.
            @test contains(dom, "data-ev-done=\"1\"")
            @test contains(dom, "data-ev-settled-at-load=\"1\"")
            @test contains(dom, "data-ev-held=\"1\"")
            @test contains(dom, "data-ev-plain-flashed=\"1\"")
            @test contains(dom, "rows n=2")
            # Exactly one marked section: both diverted terminals morphed in
            # place instead of nesting or evicting.
            @test length(collect(eachmatch(r"id=\"event-morph\"", dom))) == 1
            # No reporter left: the marked section's left the page with its
            # refreshes, and the control (unmarked) minted none.
            @test !occursin(r"<(div|tr) class=\"htmxo-live-reporter\"", dom)
            @test contains(dom, "rows n=2</section>")
            # The cycle completed cleanly: no liveness flag left behind. (The
            # bare name appears in the page's own scripts, so match the
            # attribute form.)
            @test !contains(dom, "data-htmxo-live-busy=\"")
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "live-refresh keeps the newest request's result" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_race!()
        _clear_operation_polls!()
        route!(LiveRaceApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = String(req.target)
            uri = HTTP.URI(target)
            if uri.path == "/__race"
                q = HTTP.queryparams(uri)
                q["op"] == "release" && race_release!(q["view"])
                return HTTP.Response(200, race_status())
            end
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            resp = handler(req)
            if uri.path == "/race" && !contains(target, "__htmxo_poll")
                view = get(HTTP.queryparams(uri), "view", "a")
                contains(String(resp.body), "__htmxo_poll") && race_interim!(view)
                view in _RACE_HELD && race_hold!(view)
            end
            resp
        end

        try
            warm_browser_page("http://127.0.0.1:$port/")
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=20000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            # Driver control: both scenarios ran to completion.
            @test contains(dom, "data-race-done=\"1\"")
            # Scenario 1: a slow refresh (b) diverted to the reporter, then a
            # newer fast request (c) swapped straight in. b's operation
            # finished afterwards; c stays (pre-fix: b's terminal undid it).
            @test contains(dom, "data-race-first=\"c\"")
            # Scenario 2: the same request re-fired while it was pending keeps
            # the running poll loop (a periodic tick or a repeated event must
            # not restart it) — the control shows the re-fire was a distinct
            # operation, so keeping the token is a real check ...
            @test contains(dom, "data-race-refire-distinct=\"1\"")
            @test contains(dom, "data-race-refire-kept=\"1\"")
            # ... while a newer, different request that also diverts takes
            # over: f is shown even though e resolved after it (pre-fix: f's
            # interim was dropped and e's terminal won).
            @test contains(dom, "data-race-second=\"f\"")
            # Scenario 3: two answers that swap straight in, the older one
            # (g) arriving after the newer one (h) had landed: h stays
            # (plain htmx lands them in arrival order).
            @test contains(dom, "data-race-third=\"h\"")
            @test contains(dom, "data-race-busy-left=\"0\"")
            @test length(collect(eachmatch(r"id=\"race\"", dom))) == 1
            # No reporter left beside the section.
            @test !occursin(r"<(div|tr) class=\"htmxo-live-reporter\"", dom)
            @test contains(dom, "view=h</section>")
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "live-refresh counts an answer its gate skips as the newest" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_race!()
        _clear_operation_polls!()
        route!(LiveVetoApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = String(req.target)
            uri = HTTP.URI(target)
            if uri.path == "/__race"
                q = HTTP.queryparams(uri)
                q["op"] == "release" && race_release!(q["view"])
                return HTTP.Response(200, race_status())
            end
            view = get(HTTP.queryparams(uri), "view", "a")
            uri.path == "/veto" && view == "z" && return HTTP.Response(204)
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            resp = handler(req)
            if uri.path == "/veto" && !contains(target, "__htmxo_poll") &&
                    contains(String(resp.body), "__htmxo_poll")
                race_interim!(view)
            end
            resp
        end

        try
            warm_browser_page("http://127.0.0.1:$port/")
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=20000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            # Driver control: both scenarios ran to completion.
            @test contains(dom, "data-veto-done=\"1\"")
            # A slow refresh (b) diverted, then the gate skipped a newer fast
            # answer (c) that repeats what is shown. That stops b at once (no
            # poll loop or busy flag left), and b's terminal never lands once
            # its operation finishes: the element keeps a, which is c's answer
            # as far as the gate is concerned. Pre-fix b kept running and won.
            @test contains(dom, "data-veto-skipped=\"1\"")
            @test contains(dom, "data-veto-freed=\"1\"")
            @test contains(dom, "data-veto-first=\"a\"")
            # Control: a newer answer htmx itself does not swap (a 204) is no
            # gate skip, so the refresh running then (e) keeps going and lands.
            @test contains(dom, "data-veto-kept=\"1\"")
            @test contains(dom, "data-veto-second=\"e\"")
            @test contains(dom, "data-veto-busy-left=\"0\"")
            @test length(collect(eachmatch(r"id=\"veto\"", dom))) == 1
            # No reporter left beside the section.
            @test !occursin(r"<(div|tr) class=\"htmxo-live-reporter\"", dom)
            @test contains(dom, "view=e</section>")
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "live-refresh tells pollers from terminals by the opening tag" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_live_parse!()
        _clear_operation_polls!()
        route!(LiveParseApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = String(req.target)
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            resp = handler(req)
            if startswith(HTTP.URI(target).path, "/panel") &&
                    !contains(target, "__htmxo_poll") &&
                    contains(String(resp.body), "__htmxo_poll")
                live_parse_interims[] += 1
            end
            resp
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=15000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            # Driver controls: all three refreshes landed, the third through
            # the reporter, into one live section.
            @test contains(dom, "data-live-parse-done=\"1\"")
            @test live_parse_interims[] == 1
            @test contains(dom, "rows n=3")
            @test length(collect(eachmatch(r"id=\"live-parse\"", dom))) == 1
            # Whole-answer parses by the page scripts, per refresh: none for
            # the answer that settles the section, none for the one that swaps
            # straight into it, and none for the diverted single-root terminal
            # (before the opening-tag read: 1, 2 and 2; before direct unwrap:
            # 0, 0 and 1).
            @test contains(dom, "data-live-parses=\"0,0,0\"")
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

@testitem "live-refresh unwraps single-root terminals without reparsing and falls back on siblings" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        reset_live_unwrap!()
        _clear_operation_polls!()
        route!(LiveUnwrapEdgeApp(); operation_policy=OperationPolicy(:auto))
        router = HTMXObjects.ROUTER

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = String(req.target)
            uri = HTTP.URI(target)
            path = uri.path
            # Serve `/raw_poll` directly so HTMXObjects' `:auto` poll wrapper
            # does not double-wrap our raw sibling / nested / trap payloads.
            if path == "/raw_poll"
                kind = get(HTTP.queryparams(uri), "kind", "sibling")
                return live_unwrap_raw_poll(kind)
            end
            handler = first(HTTP.Handlers.gethandler(router, req))
            handler === HTTP.Handlers.default404 && return HTTP.Response(404)
            resp = handler(req)
            if (path == "/rich" || path == "/row" || path == "/retarget") &&
                    !contains(target, "__htmxo_poll") &&
                    contains(String(resp.body), "__htmxo_poll")
                live_unwrap_interims[] += 1
            end
            resp
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                warm_browser_page(url)
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=20000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            @test contains(dom, "data-unwrap-done=\"1\"")
            @test contains(dom, "data-unwrap-clean=\"1\"")
            @test live_unwrap_interims[] == 3
            # Phase 1: internal OOB inside `_auto_terminal_node` landed.
            @test contains(dom, "data-unwrap-rich-oob=\"oob-1\"")
            # Phase 2: trailing sibling outside `</div>` fell back to `firstEl`
            # without corrupting HTML or applying the dropped outside sibling.
            @test contains(dom, "data-unwrap-sibling-oob=\"oob-1\"")
            @test contains(dom, "row-updated")
            @test contains(dom, "retargeted-ok")
            # Whole-answer `<template>` parses per phase:
            # 0 (rich + internal OOB), 1 (trailing sibling), 1 (nested wrapper),
            # 1 (malformed `</script foo>`), 0 (`<tbody>` row), 0 (`HX-Retarget`).
            @test contains(dom, "data-unwrap-parses=\"0,1,1,1,0,0\"")
        finally
            close(server)
            _clear_operation_polls!()
        end
    end
end

# Polling transport is only real if the value is started NON-BLOCKINGLY. Every
# other policy test stubs `_operation_polling_impl` and asserts the poller was
# *reached* — which a fully-blocking start also satisfies, because the wrapper
# still runs, just over an already-finished value. So those tests pass whether
# or not the transport does anything, and the regression they miss is total:
# The polling transport starts the operation without blocking the request,
# whatever selected it. Pin the actual contract — what reaches the seam is an
# in-flight handle, not a finished value — once through forced `:polling` and
# once through `:auto` on an instrumented route.
@testitem "polling transport starts the operation without blocking" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _operation_polling_impl, _run_operation
    import HTMXObjects.DynamicObjects

    app = SlowPolicyApp()
    target = (context=nothing, root=app, leaf=app)
    marked_app = SlowInstrumentedPolicyApp()
    marked_target = (context=nothing, root=marked_app, leaf=marked_app)
    starts = Any[]
    old_polling = _operation_polling_impl[]
    _operation_polling_impl[] =
        (render_result, started, _ip, _keys, _call_kwargs, _transport) -> begin
            push!(starts, started)
            h.aside("polling")
        end
    try
        # Warm the path on its own key first — a cold `_run_operation` compiles
        # for seconds, which would swamp the wall-clock assertion below.
        warm = HTTP.Request("GET", "/slow?count=0", ["HX-Request" => "true"])
        _run_operation(target, SlowPolicyApp, :slow, Verb{:GET}(), warm, 0, 0;
                       operation_policy=OperationPolicy(:polling))
        @test only(starts) isa DynamicObjects.Pending

        empty!(starts)
        hx = HTTP.Request("GET", "/slow?count=1", ["HX-Request" => "true"])
        elapsed = @elapsed _run_operation(target, SlowPolicyApp, :slow,
                                          Verb{:GET}(), hx, 0, 0;
                                          operation_policy=OperationPolicy(:polling))
        # The 3s body must NOT have run to completion on the request task.
        @test elapsed < 1.0
        @test only(starts) isa DynamicObjects.Pending

        # `:auto` keeps the same non-blocking start for an instrumented route.
        empty!(starts)
        marked_warm = HTTP.Request(
            "GET", "/slow?count=10", ["HX-Request" => "true"])
        _run_operation(marked_target, SlowInstrumentedPolicyApp, :slow,
                       Verb{:GET}(), marked_warm, 0, 0;
                       operation_policy=OperationPolicy(:auto))
        @test only(starts) isa DynamicObjects.Pending

        empty!(starts)
        marked_hx = HTTP.Request(
            "GET", "/slow?count=11", ["HX-Request" => "true"])
        marked_elapsed = @elapsed _run_operation(
            marked_target, SlowInstrumentedPolicyApp, :slow,
            Verb{:GET}(), marked_hx, 0, 0;
            operation_policy=OperationPolicy(:auto))
        @test marked_elapsed < 1.0
        @test only(starts) isa DynamicObjects.Pending

        # `:blocking` is unchanged: the value is fully computed, never a handle.
        empty!(starts)
        plain = HTTP.Request("GET", "/slow?count=2")
        blocking = _run_operation(target, SlowPolicyApp, :slow, Verb{:GET}(),
                                  plain, 0, 0;
                                  operation_policy=OperationPolicy(:blocking))
        @test isempty(starts)
        @test !(blocking.value isa DynamicObjects.Pending)
        @test repr("text/html", blocking.value) == "<p>slow:2</p>"
    finally
        _operation_polling_impl[] = old_polling
    end
end

# The whole point of the default is that the consumer who writes the LEAST
# config gets the good behaviour. Every other policy test passes an explicit
# `operation_policy=`, so none of them can tell whether an app that declares
# nothing gets `:auto` or `:blocking` — which is exactly the question a
# consumer cannot answer from the code either. Pin it from the registry AND
# through a real route registration, so a future change to `route!`'s kwarg
# default cannot silently put long routes back on the request task — marked
# or not.
@testitem "zero-config apps default to :auto" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _operation_policies, _operation_polling_impl,
        _run_operation
    import HTMXObjects.DynamicObjects

    @test OperationPolicy().mode === :auto

    # `route!` with no `operation_policy` at all — the SbPMX `__init__` shape.
    route!(SlowInstrumentedPolicyApp())
    policy = _operation_policies[SlowInstrumentedPolicyApp]
    @test policy.mode === :auto
    route!(SlowPolicyApp())
    plain_policy = _operation_policies[SlowPolicyApp]
    @test plain_policy.mode === :auto

    app = SlowInstrumentedPolicyApp()
    target = (context=nothing, root=app, leaf=app)
    plain_app = SlowPolicyApp()
    plain_target = (context=nothing, root=plain_app, leaf=plain_app)
    starts = Any[]
    old_polling = _operation_polling_impl[]
    _operation_polling_impl[] =
        (_render, started, _ip, _keys, _call_kwargs, _transport) -> begin
            push!(starts, started)
            h.aside("polling")
        end
    try
        # Warm on its own key: a cold `_run_operation` compiles for seconds,
        # which would swamp the wall-clock assertion below.
        warm = HTTP.Request("GET", "/slow?count=100", ["HX-Request" => "true"])
        _run_operation(target, SlowInstrumentedPolicyApp, :slow,
                       Verb{:GET}(), warm, 0, 0;
                       operation_policy=policy)
        empty!(starts)

        hx = HTTP.Request("GET", "/slow?count=101", ["HX-Request" => "true"])
        elapsed = @elapsed _run_operation(target, SlowInstrumentedPolicyApp,
                                          :slow, Verb{:GET}(), hx, 0, 0;
                                          operation_policy=policy)
        @test elapsed < 1.0
        @test only(starts) isa DynamicObjects.Pending

        # The marker-free default (a881161): an UNMARKED long route stays off
        # the request task too — no annotation required.
        empty!(starts)
        plain_warm = HTTP.Request(
            "GET", "/slow?count=102", ["HX-Request" => "true"])
        _run_operation(plain_target, SlowPolicyApp, :slow,
                       Verb{:GET}(), plain_warm, 0, 0;
                       operation_policy=plain_policy)
        empty!(starts)

        plain_hx = HTTP.Request(
            "GET", "/slow?count=103", ["HX-Request" => "true"])
        plain_elapsed = @elapsed _run_operation(plain_target, SlowPolicyApp,
                                                :slow, Verb{:GET}(), plain_hx,
                                                0, 0;
                                                operation_policy=plain_policy)
        @test plain_elapsed < 1.0
        @test only(starts) isa DynamicObjects.Pending
    finally
        _operation_polling_impl[] = old_polling
    end
end

# `record!` is the one caller that must NOT inherit the `:auto` default: its
# `hx=true` variant synthesizes an HTMX request, so an unforced policy would
# write a Treebars poller to disk instead of the finished fragment. Measured
# before the force was added: `hx/slowrec.html` was a `treebar-poller` div.
@testitem "record! forces blocking transport" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:integration, :server] begin
    import HTMXObjects: _operation_policies

    mktempdir() do dir
        record!(SlowRecordApp(); record_dir=dir, paths=["/", "/slowrec"],
                full=false, hx=true, markdown=false)
        @test _operation_policies[SlowRecordApp].mode === :blocking
        recorded = read(joinpath(dir, "hx", "slowrec.html"), String)
        @test contains(recorded, "<p>finished</p>")
        @test !contains(recorded, "treebar-poller")
    end
end

@testitem "the recording page waits for slow pages and gives the app its own policy back" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:integration, :server] begin
    import HTMXObjects: _operation_policies, OperationPolicy, RecordingState

    mktempdir() do dir
        route!(SlowRecordApp(); operation_policy=OperationPolicy(:auto; poll_interval="700ms"))
        out = joinpath(dir, "recording")
        RecordingState().record(SlowRecordApp, ("/", "/slowrec"), out, "")
        recorded = read(joinpath(out, "hx", "slowrec.html"), String)
        @test contains(recorded, "<p>finished</p>")
        @test !contains(recorded, "treebar-poller")
        live = _operation_policies[SlowRecordApp]
        @test live.mode === :auto && live.poll_interval == "700ms"
    end
end

@testitem ":index -> / routing" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    app = IndexApp()
    info = DynamicObjects.metafirst(IndexApp, :index)
    @test info !== nothing
    @test Symbol("@get") in info.macros
end

@testitem "indexed property with all-default indices" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    app = AllDefaultsApp()
    html = repr("text/html", app.viz(Verb{:GET}(); pn="test"))
    @test contains(html, "Viz: test")
    html = repr("text/html", app.viz(Verb{:GET}(); pn=""))
    @test contains(html, "Viz: all")
end

@testitem "htmx() full-page template" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    page = htmx(h.main("content"))
    html = repr("text/html", page)
    @test contains(html, "htmx.org")
    @test contains(html, "hyperscript.org")
    @test contains(html, "<html")
    @test contains(html, "content")
    @test !contains(html, "@picocss/pico@")
    html_pico = repr("text/html", htmx(h.main(); pico_version="2"))
    @test contains(html_pico, "@picocss/pico@2")
    html_bare = repr("text/html", htmx(h.main(); htmx_version=nothing))
    @test !contains(html_bare, "htmx.org")
    html_extra = repr("text/html", htmx(h.main(); extra_head=(h.style("body{margin:0}"),)))
    @test contains(html_extra, "body{margin:0}")
end

@testitem "htmx() loads the preload extension and its runtime" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    html = repr("text/html", htmx(h.main("content")))
    ext = "https://cdn.jsdelivr.net/npm/htmx-ext-preload@2.1.2/dist/preload.min.js"
    @test contains(html, ext)
    # The extension registers itself on load, so it must come after htmx.
    @test findfirst(ext, html).start > findfirst("htmx.org@2.0.8", html).start
    @test contains(html, "<html hx-ext=\"preload\">")
    @test contains(html, "HTMXO-Client")
    @test contains(repr("text/html", preload_runtime_js()), "htmx:configRequest")
    # A caller-supplied body keeps its own extensions alongside.
    html_body = repr("text/html", htmx(h.main(); body=h.body(; hx_ext="morph")))
    @test contains(html_body, "<body hx-ext=\"morph\">")
    @test contains(html_body, "<html hx-ext=\"preload\">")
    for bare in (htmx(h.main(); preload_version=nothing),
                 htmx(h.main(); htmx_version=nothing))
        bare_html = repr("text/html", bare)
        @test !contains(bare_html, "htmx-ext-preload")
        @test !contains(bare_html, "hx-ext=\"preload\"")
        @test !contains(bare_html, "HTMXO-Client")
    end
    # Request feedback ignores preloads: htmx announces a preload's
    # beforeRequest but never its afterRequest.
    @test contains(repr("text/html", request_feedback_script()), "HX-Preloaded")
    @test contains(repr("text/html", loading_indicator_script()), "HX-Preloaded")
end

@testitem "htmx() vendor mode serves pinned assets same-origin" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    html = repr("text/html", htmx(h.main(); assets=:vendor, pico_version=HTMXObjects._PICO_VERSION))
    @test !contains(html, "https://")
    for f in ("htmx.min.js", "sse.min.js", "ws.min.js", "preload.min.js", "_hyperscript.min.js", "pico.min.css")
        @test contains(html, "/vendor/$f")
    end
    # Extension order survives the mode switch: sse still follows htmx.
    @test findfirst("/vendor/htmx.min.js", html).start < findfirst("/vendor/sse.min.js", html).start
    # A custom mount prefix pairs with vendorfiles("static/vendor").
    custom = repr("text/html", htmx(h.main(); assets="/static/vendor"))
    @test contains(custom, "/static/vendor/htmx.min.js")
    @test !contains(custom, "https://")
    # Skipped libraries stay out in vendor mode too.
    bare = repr("text/html", htmx(h.main(); assets=:vendor, htmx_version=nothing))
    @test !contains(bare, "htmx.min.js")
    @test !contains(bare, "sse.min.js")
    @test !contains(bare, "ws.min.js")
    # The default is untouched: still CDN.
    @test contains(repr("text/html", htmx(h.main())), "https://cdn.jsdelivr.net/npm/htmx.org@")
end

@testitem "htmx() vendor mode fails loudly on wrong versions and modes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    @test_throws ErrorException htmx(h.main(); assets=:vendor, htmx_version="2.0.7")
    @test_throws ErrorException htmx(h.main(); assets=:vendor, ws_version="2.0.3")
    @test_throws ErrorException htmx(h.main(); assets=:bogus)
    # pico_page's floating "2" is not the vendor pin.
    @test_throws ErrorException htmx(h.main(); assets=:vendor, pico_version="2")
    # The error names the pin, so the caller knows what to pass.
    err = try
        htmx(h.main(); assets=:vendor, htmx_version="2.0.7")
        nothing
    catch e
        sprint(showerror, e)
    end
    @test contains(err, HTMXObjects._HTMX_VERSION)
    # An unknown mode fails even when no URL is built.
    @test_throws ErrorException htmx(h.main(); assets=:bogus, htmx_version=nothing,
        sse_version=nothing, hyperscript_version=nothing, preload_version=nothing)
end

@testitem "vendorfiles() serves the pinned library bytes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    vendorfiles()
    for (f, marker) in ("htmx.min.js" => "2.0.8", "sse.min.js" => "sse",
            "ws.min.js" => "ws", "preload.min.js" => "preload", "idiomorph-ext.min.js" => "Idiomorph",
            "_hyperscript.min.js" => "_hyperscript", "pico.min.css" => "Pico")
        r = dispatch(:GET, "/vendor/$f")
        @test r.status == 200
        @test HTTP.header(r, "Content-Type") ==
            (endswith(f, ".css") ? "text/css; charset=utf-8" : "text/javascript; charset=utf-8")
        body = String(r.body)
        @test length(body) > 1000
        @test contains(body, marker)
    end
end

@testitem "copy_vendorfiles + vendor_head build a relocatable bundle head" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    mktempdir() do dir
        out = joinpath(dir, "assets", "vendor")
        # Selected packages only, created dir, load order (not request order).
        written = copy_vendorfiles(out; packages=(:pico, :htmx))
        @test written[1:2] == [joinpath(out, "htmx.min.js"), joinpath(out, "pico.min.css")]
        # Pico's 19 colour builds follow its default build (`pico_color`).
        pico = [joinpath(out, file) for file in first.(HTMXObjects._vendor_files(:pico))]
        @test length(pico) == 20 && written[2:21] == pico
        # The page runtime follows, under `htmxo/` as `vendorfiles` mounts it.
        @test !isempty(written[22:end]) && all(f -> dirname(f) == joinpath(out, "htmxo"), written[22:end])
        @test sort(readdir(out)) == sort(["htmx.min.js", "htmxo", basename.(pico)...])
        # Byte-identical to what `vendorfiles` serves.
        vendorfiles()
        for f in ("htmx.min.js", "pico.min.css", "pico.cyan.min.css", "htmxo/theme.css")
            @test read(joinpath(out, f), String) == String(dispatch(:GET, "/vendor/$f").body)
        end
        # Copies are writable, so a re-copy overwrites in place; the runtime
        # is skipped on request.
        @test copy_vendorfiles(out; packages=["htmx"], runtime=false) == [joinpath(out, "htmx.min.js")]
        # The default copies all ten pins: seven library files and Pico's 19
        # colour builds, KaTeX's stylesheet, script and 60 fonts, PrismJS's
        # core, autoloader and 297 language grammars, and PDF.js's module,
        # worker, 169 character-map files and 16 font files, KaTeX, PrismJS
        # and PDF.js each in its own directory.
        copied = copy_vendorfiles(joinpath(dir, "all"); runtime=false)
        @test length(filter(isfile, copied)) == 7 + 19 + 2 + 60 + 2 + 297 + 2 + 169 + 16
        @test count(f -> dirname(f) == joinpath(dir, "all"), copied) == 7 + 19
        @test_throws ArgumentError copy_vendorfiles(dir; packages=(:jquery,))
    end

    # Head nodes address the copies relative to the page, htmx first.
    head = repr("text/html", h.head(vendor_head("assets/vendor"; packages=(:pico, :sse, :htmx))...))
    @test contains(head, "<script src=\"assets/vendor/htmx.min.js\"></script>")
    @test contains(head, "src=\"assets/vendor/sse.min.js\"")
    @test contains(head, "rel=\"stylesheet\"") && contains(head, "href=\"assets/vendor/pico.min.css\"")
    @test findfirst("htmx.min.js", head).start < findfirst("sse.min.js", head).start
    @test !contains(head, "https://") && !contains(head, "\"/assets")
    # A rooted base matches a `vendorfiles` mount; the default is `vendor/`.
    @test contains(repr("text/html", h.head(vendor_head("/vendor")...)), "src=\"/vendor/htmx.min.js\"")
    @test contains(repr("text/html", h.head(vendor_head()...)), "src=\"vendor/htmx.min.js\"")
    # An extension cannot load without htmx; unknown names fail loudly.
    @test_throws ArgumentError vendor_head(; packages=(:sse,))
    @test_throws ArgumentError vendor_head(; packages=(:htmx, :jquery))

    # The `htmx()` shell takes the same relative prefix.
    page = repr("text/html", htmx(h.main(); assets="assets/vendor",
                                  pico_version=HTMXObjects._PICO_VERSION))
    @test contains(page, "src=\"assets/vendor/htmx.min.js\"")
    @test contains(page, "href=\"assets/vendor/pico.min.css\"")
    @test !contains(page, "https://")
end

@testitem "vendor artifacts stay lazy: install selects none, vendor load selects all of them" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    using Artifacts, TOML
    toml = joinpath(pkgdir(HTMXObjects), "Artifacts.toml")
    meta = TOML.parsefile(toml)
    names = ("htmx", "htmx-ext-sse", "htmx-ext-ws", "htmx-ext-preload", "idiomorph", "hyperscript", "pico", "katex", "prismjs",
             "pdfjs-dist", "workbox-core", "workbox-routing", "workbox-strategies", "workbox-precaching")
    # Every table carries the flag: one unflagged entry downloads at install.
    @test Set(keys(meta)) == Set(names)
    for n in names
        @test get(meta[n], "lazy", false) === true
    end
    # Ordinary installation (what Pkg resolves) fetches nothing; explicit
    # vendor loading resolves the same ones with identical metadata.
    @test isempty(Artifacts.select_downloadable_artifacts(toml))
    explicit = Artifacts.select_downloadable_artifacts(toml; include_lazy=true)
    @test Set(keys(explicit)) == Set(names)
    for n in names
        @test explicit[n]["download"] == meta[n]["download"]
        @test explicit[n]["git-tree-sha1"] == meta[n]["git-tree-sha1"]
    end
end

@testitem "htmx() emits a doctype (standards mode)" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # A page without `<!DOCTYPE html>` renders in quirks mode, which some
    # browser libraries refuse to run in at all (KaTeX's `katex.render` throws
    # "KaTeX doesn't work in quirks mode", and `throwOnError: false` does not
    # suppress it). The doctype must be the very first thing in the bytes.
    page = htmx(h.main("content"))
    @test page isa HTMLDocument
    html = repr("text/html", page)
    @test startswith(html, "<!DOCTYPE html>\n<html")
    @test count("<!DOCTYPE", html) == 1

    # …and it survives the response pipeline, which is what a browser sees.
    body = String(to_response(page).body)
    @test startswith(body, "<!DOCTYPE html>\n<html")

    # Fragments are not documents: an HX swap must NOT carry a doctype.
    @test !contains(String(to_response(h.div("fragment")).body), "<!DOCTYPE")

    # The static-recording walkers must still reach inside the document:
    # `_disable_for_static` strips non-GET hx attributes and
    # `_inject_static_style` appends the disabled-element style to `<head>`.
    with_post = htmx(h.main(h.button("go"; hx_post="/act")))
    @test contains(repr("text/html", with_post), "hx-post=\"/act\"")
    recorded = repr("text/html", HTMXObjects.static_transform(with_post))
    @test startswith(recorded, "<!DOCTYPE html>\n<html")
    @test !contains(recorded, "hx-post=\"/act\"")
    @test contains(recorded, "data-static-disabled")
end

@testitem "save_response" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    mktempdir() do dir
        resp = HTTP.Response(200, ["Content-Type" => "text/html"]; body="<p>hi</p>")
        dest = save_response(dir, "/", resp)
        @test isfile(dest)
        @test endswith(dest, "index.html")
        @test read(dest, String) == "<p>hi</p>"
        dest2 = save_response(dir, "/post/42", resp)
        @test isfile(dest2)
        @test basename(dest2) == "42.html"
        @test basename(dirname(dest2)) == "post"

        bytes = UInt8[0x00, 0x7f, 0xff]
        body = isdefined(HTTP, :BytesBody) ? getproperty(HTTP, :BytesBody)(bytes) : bytes
        binary = HTTP.Response(200, ["Content-Type" => "application/octet-stream"]; body)
        binary_dest = save_response(dir, "/payload", binary; ext=".bin")
        @test read(binary_dest) == bytes
    end
end

"""
Starts a real HTTP server and verifies that live responses are recorded at the
same route-shaped paths used by static output. Tagged `integration`/`server`
because it binds a port and mutates the process-global `HTMXObjects.ROUTER`.
"""
@testitem "recording - end-to-end" setup=[HTMXOTestFixtures, HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    mktempdir() do dir
        app = RecordApp()
        route!(app; record_dir=dir)
        port = free_port()
        serve(; port, async=true)
        try
            r1 = HTTP.get("http://127.0.0.1:$port/")
            @test r1.status == 200
            @test contains(String(r1.body), "Home")
            index_file = joinpath(dir, "index.html")
            @test isfile(index_file)
            @test contains(read(index_file, String), "Home")
            r2 = HTTP.get("http://127.0.0.1:$port/post/42")
            @test r2.status == 200
            @test contains(String(r2.body), "Post 42")
            post_file = joinpath(dir, "post", "42.html")
            @test isfile(post_file)
            @test contains(read(post_file, String), "Post 42")
            r3 = HTTP.get("http://127.0.0.1:$port/post/7")
            @test r3.status == 200
            post_file2 = joinpath(dir, "post", "7.html")
            @test isfile(post_file2)
            @test contains(read(post_file2, String), "Post 7")
        finally
            terminate()
        end
    end
end

@testitem "serve delivers non-200 Vector-body responses" setup=[HTMXOTestFixtures, HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    route!(MediaRangeApp())
    port = free_port()
    serve(; port, async=true)
    try
        # Warm the shared route machinery first: first-request compile takes
        # seconds, which would race the bounded 206 read below.
        warm = HTTP.get("http://127.0.0.1:$port/ping"; retry=false)
        @test warm.status == 200
        r = HTTP.get("http://127.0.0.1:$port/media/k/f";
                     headers=["Range" => "bytes=0-999"], readtimeout=15, retry=false)
        @test r.status == 206
        @test HTTP.header(r, "Content-Range") == "bytes 0-999/5000"
        @test HTTP.header(r, "Accept-Ranges") == "bytes"
        @test r.body == Vector{UInt8}(codeunits("0123456789"^100))
    finally
        terminate()
    end
end

@testitem "serve request pipeline: access log, middleware order, fallback" setup=[HTMXOTestImports] tags=[:unit] begin
    using Logging

    windows_timestamp = HTMXObjects._access_log_timestamp(true)
    @test occursin(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$", windows_timestamp)

    # Default line. An in-process request has no stream, so the peer is "-".
    request = HTTP.Request("GET", "/timed")
    request.context[:t0] = time() - 0.01
    request.context[:response] = HTTP.Response(204)
    io = IOBuffer()
    HTMXObjects._timed_access_log(io, request)
    line = String(take!(io))
    @test contains(line, " - - \"GET /timed HTTP/1.1\" 204 ")
    @test occursin(r" [0-9.]+(μs|ms|s|min)$", line)

    # Caller middleware runs outermost-first inside the access log; the
    # fallback coerces a non-Response value and turns an exception into a 500.
    order = String[]
    tag(name) = handler -> req -> (push!(order, name); handler(req))
    HTTP.register!(HTMXObjects.ROUTER, "GET", "/pipeline-raw", req -> "raw body")
    HTTP.register!(HTMXObjects.ROUTER, "GET", "/pipeline-boom", req -> error("boom"))
    capture(io, req) = print(io, req.target, " ", req.context[:response].status)
    app = HTMXObjects._request_pipeline([tag("a"), tag("b")], capture, nothing)
    logger = TestLogger()
    raw, boom = with_logger(logger) do
        app(HTTP.Request("GET", "/pipeline-raw")), app(HTTP.Request("GET", "/pipeline-boom"))
    end
    @test order == ["a", "b", "a", "b"]
    @test raw.status == 200
    @test String(raw.body) == "raw body"
    @test boom.status == 500
    messages = [string(l.message) for l in logger.logs]
    @test "/pipeline-raw 200" in messages
    @test "/pipeline-boom 500" in messages
    @test any(l -> l.level == Logging.Error && contains(string(l.message), "/pipeline-boom"),
              logger.logs)

    # Keywords that only configured Oxygen are dropped with a warning.
    kept = with_logger(logger) do
        HTMXObjects._drop_oxygen_kwargs(pairs((; docs=false, metrics=true, readtimeout=5)))
    end
    @test kept == (; readtimeout=5)
    @test any(l -> contains(string(l.message), "Ignoring `serve` keyword(s) docs, metrics"),
              logger.logs)
    untouched = pairs((; readtimeout=5))
    @test HTMXObjects._drop_oxygen_kwargs(untouched) === untouched
end

@testitem "record! preserves indexed include paths and rejects collisions" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:integration, :server] begin
    mktempdir() do dir
        record!(IndexedMountRoot(); record_dir=dir,
                paths=["/item/alpha", "/item/beta"],
                full=true, hx=true, markdown=false)

        expected = [
            "item/alpha.html" => "child alpha",
            "item/beta.html" => "child beta",
            "hx/item/alpha.html" => "child alpha",
            "hx/item/beta.html" => "child beta",
        ]
        for (path, body) in expected
            file = joinpath(dir, split(path, '/')...)
            @test isfile(file)
            @test read(file, String) == body
        end
        files = [joinpath(root, file) for (root, _, names) in walkdir(dir) for file in names]
        @test length(files) == length(expected)
    end

    mktempdir() do dir
        # Two queries of one path are two files, each named by its query.
        record!(IndexedMountRoot(); record_dir=dir,
                paths=["/item/same?view=one", "/item/same?view=two"],
                full=true, hx=true, markdown=false)
        for view in ("one", "two")
            @test read(joinpath(dir, "item", "same@view=$view.html"), String) == "child same"
            @test read(joinpath(dir, "hx", "item", "same@view=$view.html"), String) == "child same"
        end
    end

    mktempdir() do dir
        # Distinct addresses that still name one file are refused: a query's
        # `/` is `%2F` in its file's name.
        err = try
            record!(IndexedMountRoot(); record_dir=dir,
                    paths=["/item/same?view=a/b", "/item/same?view=a%2Fb"],
                    full=true, hx=false, markdown=false)
            nothing
        catch caught
            caught
        end
        @test err isa HTMXObjects._RecordDestinationCollision
        message = sprint(showerror, err)
        @test contains(message, "/item/same?view=a/b")
        @test contains(message, "/item/same?view=a%2Fb")
        @test contains(message, "same static destination")
    end
end

@testitem "hx_link helper" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    link = hx_link("/about")
    html = repr("text/html", link)
    @test contains(html, "href=\"/about\"")
    @test contains(html, "hx-get=\"/about\"")
    @test contains(html, "<a")
    link2 = hx_link("/search"; hx_target="#main", class="nav-link")
    html2 = repr("text/html", link2)
    @test contains(html2, "href=\"/search\"")
    @test contains(html2, "hx-get=\"/search\"")
    @test contains(html2, "hx-target=\"#main\"")
    @test contains(html2, "class=\"nav-link\"")
    @test !contains(html, "preload")
    # `true` means hover; a bare `preload="true"` would name an event that
    # never fires.
    @test contains(repr("text/html", hx_link("/a"; preload=true)), "preload=\"mouseover\"")
    @test contains(repr("text/html", hx_link("/a"; preload="mousedown")), "preload=\"mousedown\"")
    @test contains(repr("text/html", hx_link("/a"; preload=:mousedown)), "preload=\"mousedown\"")
    @test !contains(repr("text/html", hx_link("/a"; preload=false)), "preload")
end

@testitem "htmx_or helper" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    fragment = h.p("partial content")
    htmx_req = HTTP.Request("GET", "/", ["HX-Request" => "true"])
    resp = htmx_or(htmx_req, fragment) do
        htmx(h.main(fragment))
    end
    body = String(resp.body)
    @test contains(body, "partial content")
    @test !contains(body, "<html")
    plain_req = HTTP.Request("GET", "/")
    resp2 = htmx_or(plain_req, fragment) do
        htmx(h.main(fragment))
    end
    body2 = String(resp2.body)
    @test contains(body2, "partial content")
    @test contains(body2, "<html")
    @test contains(body2, "htmx.org")
end

@testitem "static_transform" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    btn = h.button("Toggle"; hx_post="/toggle")
    transformed = static_transform(btn)
    html = repr("text/html", transformed)
    @test !contains(html, "hx-post")
    @test contains(html, "data-static-disabled")
    # A recording served from the site root loads the fragment it recorded.
    link = h.a("About"; hx_get="/about")
    transformed_link = static_transform(link)
    html_link = repr("text/html", transformed_link)
    @test contains(html_link, "hx-get=\"/hx/about.html\"")
    @test !contains(html_link, "data-static-disabled")
    del_btn = h.button("Delete"; hx_delete="/item/1")
    transformed_del = static_transform(del_btn)
    html_del = repr("text/html", transformed_del)
    @test contains(html_del, "data-static-disabled")
    @test !contains(html_del, "hx-delete")
    head_node = h.head(h.title("Test"))
    transformed_head = static_transform(head_node)
    html_head = repr("text/html", transformed_head)
    @test contains(html_head, "data-static-disabled")  || contains(html_head, "pointer-events")
    @test contains(html_head, "pointer-events:none")
end

@testitem "@post route verb metadata" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    info = DynamicObjects.metafirst(PostApp, :submit)
    @test info !== nothing
    @test Symbol("@post") in info.macros
    @test !(Symbol("@get") in info.macros)
end

@testitem "type conversion in indexed routes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    app = TypedApp()
    html = repr("text/html", app.typed(Verb{:GET}(), 42))
    @test contains(html, "N=42")
    info = DynamicObjects.metafirst(TypedApp, :typed)
    @test info !== nothing
    @test Symbol("@get") in info.macros
end

@testitem "hx_response with location" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    resp = to_response(hx_response(h.div("content"); location="/new"))
    @test HTTP.header(resp, "HX-Location") == "/new"
    @test contains(String(resp.body), "<div>")
end

@testitem "queryparams - multi-value support" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    req = HTTP.Request("GET", "/search?q=hello&page=1")
    qp = queryparams(req)
    @test qp["q"] == "hello"
    @test qp["page"] == "1"
    req_multi = HTTP.Request("GET", "/filter?tag=a&tag=b&tag=c")
    qp_multi = queryparams(req_multi)
    @test qp_multi["tag"] isa Vector{String}
    @test qp_multi["tag"] == ["a", "b", "c"]
    req_mixed = HTTP.Request("GET", "/x?solo=1&dup=a&dup=b")
    qp_mixed = queryparams(req_mixed)
    @test qp_mixed["solo"] == "1"
    @test qp_mixed["dup"] isa Vector{String}
    @test qp_mixed["dup"] == ["a", "b"]
    req_empty = HTTP.Request("GET", "/nothing")
    qp_empty = queryparams(req_empty)
    @test isempty(qp_empty)
    @test qp_empty isa Dict{String, Union{String, Vector{String}}}
    req_enc = HTTP.Request("GET", "/s?q=hello%20world&name=a%26b")
    qp_enc = queryparams(req_enc)
    @test qp_enc["q"] == "hello world"
    @test qp_enc["name"] == "a&b"
    req_noval = HTTP.Request("GET", "/x?flag")
    qp_noval = queryparams(req_noval)
    @test qp_noval["flag"] == ""
end

@testitem "percent-decoding degrades instead of throwing" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    lenient = HTMXObjects._percent_decode_lenient
    # Well-formed escapes are unchanged, multi-byte UTF-8 included.
    @test lenient("a%20b") == "a b"
    @test lenient("%C3%A9") == "é"
    @test lenient("%c3%a9") == "é"
    @test lenient("%25") == "%"
    @test lenient("plain") == "plain"
    for a in "0123456789abcdefABCDEF", b in "0123456789abcdefABCDEF"
        s = "p%$(a)$(b)q"
        @test lenient(s) == String(HTTP.URIs.unescapeuri(s))
    end
    # A `%` that is not a valid escape is the literal character, not a throw.
    # `unescapeuri` raises on every one of these; for a truncated escape at the
    # end of the string, `EOFError` in older URIs releases, `ArgumentError` since.
    for s in ("%zz", "%2z", "50%off", "x = y % I + 1", "100%", "%", "%2", "%%", "a%")
        @test lenient(s) == s
        @test_throws Union{ArgumentError,EOFError} HTTP.URIs.unescapeuri(s)
    end
    # …and that reaches the parameter sources, so a bare `%` is a value.
    @test queryparams(HTTP.Request("GET", "/s?q=50%&n=1"))["q"] == "50%"
    body = HTTP.Request("POST", "/p", ["Content-Type" => "application/x-www-form-urlencoded"],
                        "code=x %% y&ok=1")
    @test formparams(body)["ok"] == "1"
end

@testitem "path params arrive percent-decoded" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Snag `htmxo-path-param-79355e13`: the sanctioned builder escapes path
    # segments (`__self__ / "detail/$(HTTP.escapeuri(name))"`, htmxo-use §6),
    # so route bodies must receive them decoded.
    @htmx struct PathDecodeApp
        @get echo(name::String) = string("got:", name)
        @get pair(a::String, b::String) = string("got:", a, "|", b)
        @get num(id::Int) = string("got:", id)
        @get bare(name) = string("got:", name)
    end
    route!(PathDecodeApp())
    @test contains(String(dispatch(:GET, "/echo/scan%201.pdf").body), "got:scan 1.pdf")
    @test contains(String(dispatch(:GET, "/pair/a%20b/c%26d").body), "got:a b|c&d")
    @test contains(String(dispatch(:GET, "/num/42").body), "got:42")
    @test contains(String(dispatch(:GET, "/bare/x%25y").body), "got:x%y")
    @test contains(String(dispatch(:GET, "/echo/%C3%A9").body), "got:é")
    # Lenient like query/form: a bare `%` is a value, not a 500 — and `+`
    # stays a plus in paths (no form `+`-to-space here).
    r = dispatch(:GET, "/echo/50%")
    @test r.status == 200
    @test contains(String(r.body), "got:50%")
    @test contains(String(dispatch(:GET, "/echo/a+b").body), "got:a+b")
end

@testitem "indexed @include keys arrive percent-decoded" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Same snag, second chokepoint: indexed mounts resolve through
    # `_chain_steps` / `_resolve_index_arg`, not `_extract_args`.
    route!(IndexedMountRoot())
    r = dispatch(:GET, "/item/a%20b")
    @test r.status == 200
    @test String(r.body) == "child a b"
end

@testitem "operation refresh decodes path values" setup=[HTMXOTestImports] tags=[:unit] begin
    # Same snag, third chokepoint: `_operation_refresh_values` re-extracts
    # path segments for semantic form refreshes.
    route = (params=[(name=:f, type=String, source=:path, required=true, default=nothing)],)
    req = HTTP.Request("GET", "/op/a%20b")
    @test HTMXObjects._operation_refresh_values(req, route, 1, 1).values == Dict(:f => "a b")
end

@testitem "raw POST body never 500s the argument extractor" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # A non-form payload posted to a route that declares a kwarg. Every
    # Content-Type must reach the handler; none may throw out of `_extract_args`
    # (which the response pipeline would surface as a bare 500 blaming URI
    # parsing). `nothing` means the header is absent entirely — curl's
    # `--data-binary` default is urlencoded, and `fetch(url, {body: blob})`
    # sends none at all, so both shapes are real.
    raw = "x = y % I + 1"
    for ct in (nothing, "application/x-www-form-urlencoded", "text/plain",
               "application/octet-stream", "application/json")
        hdrs = ct === nothing ? Pair{String,String}[] : ["Content-Type" => ct]
        for (prop, target) in ((:upload, "/upload"), (:stalecheck, "/stalecheck"))
            req = HTTP.Request("POST", target, hdrs, Vector{UInt8}(raw))
            idx, kw = HTMXObjects._extract_args(RawBodyApp, Val(prop),
                                                HTMXObjects.Verb{:POST}(), req, 1, 0)
            @test isempty(idx)
        end
    end
    # A route declaring no kwargs must not read the body at all — nothing to
    # bind means nothing to parse, whatever the payload is.
    binary = HTTP.Request("POST", "/stalecheck",
        ["Content-Type" => "application/x-www-form-urlencoded"], rand(UInt8, 4096))
    _, kw = HTMXObjects._extract_args(RawBodyApp, Val(:stalecheck),
                                      HTMXObjects.Verb{:POST}(), binary, 1, 0)
    @test isempty(kw)
    @test !isempty(binary.body)  # and the body is still there for the handler
    # A declared kwarg still binds from a real urlencoded body, body over query.
    form = HTTP.Request("POST", "/upload?ext=jl",
        ["Content-Type" => "application/x-www-form-urlencoded"], "ext=csv")
    form_body_before = HTMXObjects._request_body_bytes(form)
    _, kw_form = HTMXObjects._extract_args(RawBodyApp, Val(:upload),
                                           HTMXObjects.Verb{:POST}(), form, 1, 0)
    @test Dict(kw_form)[:ext] == "csv"
    @test HTMXObjects._request_body_bytes(form) == form_body_before
    # …and falls back to the query string when the body is not a form.
    blob = HTTP.Request("POST", "/upload?ext=jl",
        ["Content-Type" => "application/octet-stream"], Vector{UInt8}("ext=csv"))
    _, kw_blob = HTMXObjects._extract_args(RawBodyApp, Val(:upload),
                                           HTMXObjects.Verb{:POST}(), blob, 1, 0)
    @test Dict(kw_blob)[:ext] == "jl"
end

@testitem "nothing default in kwargs route" setup=[HTMXOTestFixtures, HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    route!(NothingDefaultApp())
    port = free_port()
    serve(; port, async=true)
    try
        r = HTTP.get("http://127.0.0.1:$port/filtered")
        body = String(r.body)
        @test contains(body, "filter=nothing")
        @test !contains(body, "filter=:nothing")
        r2 = HTTP.get("http://127.0.0.1:$port/filtered?filter=active")
        body2 = String(r2.body)
        @test contains(body2, "filter=\"active\"") || contains(body2, "filter=&quot;active&quot;")
    finally
        terminate()
    end
end

@testitem "wants_markdown" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    req_md = HTTP.Request("GET", "/", ["Accept" => "text/markdown"])
    @test wants_markdown(req_md)
    req_plain = HTTP.Request("GET", "/", ["Accept" => "text/plain"])
    @test wants_markdown(req_plain)
    req_qp_md = HTTP.Request("GET", "/page?markdown")
    @test wants_markdown(req_qp_md)
    req_qp = HTTP.Request("GET", "/page?plain")
    @test wants_markdown(req_qp)
    req_html = HTTP.Request("GET", "/", ["Accept" => "text/html"])
    @test !wants_markdown(req_html)
    req_none = HTTP.Request("GET", "/")
    @test !wants_markdown(req_none)
end

@testitem "markdown_response" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    resp = markdown_response("# Hello\n\nworld")
    @test resp.status == 200
    @test String(resp.body) == "# Hello\n\nworld"
    @test any(p.first == "Content-Type" && contains(p.second, "text/markdown")
              for p in resp.headers)
end

@testitem "render_table" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    tbl = (; name=["Alice", "Bob", "Charlie"], score=[95, 87, 92])
    node = render_table(tbl)
    html = repr("text/html", node)
    @test contains(html, "<table")
    @test contains(html, "<thead")
    @test contains(html, "<tbody")
    @test contains(html, "Alice")
    @test contains(html, "87")
    @test contains(html, "name")
    @test contains(html, "score")
    @test contains(html, "sortTable")
    @test contains(html, "class=\"u-pointer\"")
    node_ns = render_table(tbl; sortable=false)
    html_ns = repr("text/html", node_ns)
    @test contains(html_ns, "Alice")
    @test !contains(html_ns, "sortTable")
    @test !contains(html_ns, "class=\"u-pointer\"")
    node_cell = render_table(tbl; cell=(v, col, ri) -> col == :score ? "**$(v)**" : string(v))
    html_cell = repr("text/html", node_cell)
    @test contains(html_cell, "**95**")
    @test contains(html_cell, "Alice")
    node_id = render_table(tbl; id="my-table")
    html_id = repr("text/html", node_id)
    @test contains(html_id, "my-table")
    node_kw = render_table(tbl; class="custom", id="t1")
    html_kw = repr("text/html", node_kw)
    @test contains(html_kw, "class=\"custom htmxo-sortable-table\"")
end

@testitem "table overflow containment" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    rows = [h.tr(h.td("a"), h.td("1"))]
    # All three sortable_table shapes wrap the <table> in a .table-wrap
    # scroll container: bare, download-only figure, and captioned figure.
    for node in (sortable_table(["Name", "Score"], rows),
                 sortable_table(["Name", "Score"], rows; download=true),
                 sortable_table(["Name", "Score"], rows;
                                caption=CaptionSpec(; title="T")))
        html = repr("text/html", node)
        iwrap = findfirst("table-wrap", html)
        itable = findfirst("<table", html)
        @test !isnothing(iwrap) && !isnothing(itable) && first(iwrap) < first(itable)
    end
    # render_table delegates, so it inherits the wrapper.
    @test contains(repr("text/html", render_table((name=["a"], score=[1]))), "table-wrap")
    # The wrapper's rule lives in the htmx()-auto-included utility styles:
    # containment for free, no per-page include needed.
    @test contains(repr("text/html", htmxo_utility_styles()), ".table-wrap { overflow-x: auto; }")
    # The caption action row wraps instead of overflowing its column.
    cap_css = repr("text/html", caption_style())
    @test contains(cap_css, ".caption-actions { display: inline-flex; flex-wrap: wrap; gap: 0.25rem; }")
    @test !contains(cap_css, "flex-shrink")
    # The header wraps the actions below the title as one row, and the button
    # sizing sits after the layer closes: Pico's unlayered button rules beat
    # any layered rule. The real-Chrome check is in test/captions.jl.
    @test contains(cap_css, ".caption-header { display: flex; flex-wrap: wrap;")
    @test occursin(r"@layer htmxo \{.*\n\}\n.*\.caption-actions > \.caption-action \{ padding: 0\.1rem 0\.5rem; font-size: 0\.85em; margin: 0; \}"s, cap_css)
end

@testitem "sortable_table_js" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    node = sortable_table_js()
    html = repr("text/html", node)
    @test contains(html, "<script>")
    @test contains(html, "sortTable")
    @test contains(html, "closest")
    # Sort-state read surface: `sortTable` mirrors `data-sort-dir` into the
    # standard `aria-sort` (and clears both from siblings); `htmxoSortState`
    # is the documented accessor consumers spread into `hx-vals`.
    @test contains(html, "function htmxoSortState")
    @test contains(html, "setAttribute('aria-sort'")
    @test contains(html, "removeAttribute('aria-sort')")
    @test contains(html, "thead th[data-sort-dir]")
end

@testitem "sortable_table default_sort" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    rows = [h.tr(h.td("a"), h.td("1"))]
    plain = repr("text/html", sortable_table(["Name", "Score"], rows))
    @test !contains(plain, "data-sort-dir")
    @test !contains(plain, "aria-sort")
    @test !contains(plain, "htmxo-sort-caret")

    # `col => dir`, stamped on exactly one <th>, matching what sortTable sets.
    desc = repr("text/html", sortable_table(["Name", "Score"], rows; default_sort=2 => :desc))
    @test contains(desc, "data-sort-dir=\"desc\"")
    @test contains(desc, "aria-sort=\"descending\"")
    @test contains(desc, "htmxo-sort-caret")
    @test length(collect(eachmatch(r"data-sort-dir", desc))) == 1
    @test length(collect(eachmatch(r"aria-sort", desc))) == 1

    # Bare column (defaults to :asc), and a String header label.
    @test contains(repr("text/html", sortable_table(["Name", "Score"], rows; default_sort=1)),
                   "data-sort-dir=\"asc\"")
    @test contains(repr("text/html", sortable_table(["Name", "Score"], rows; default_sort="Score")),
                   "aria-sort=\"ascending\"")

    # Forwarded through render_table's kwargs..., not leaked as a <table> attr.
    rt = repr("text/html", render_table((name=["a"], score=[1]); default_sort=2 => :desc, download=false))
    @test contains(rt, "data-sort-dir=\"desc\"")
    @test !contains(rt, "default_sort")

    @test_throws ErrorException sortable_table(["A"], rows; default_sort=1 => :sideways)
    @test_throws ErrorException sortable_table(["A"], rows; default_sort=5)
    @test_throws ErrorException sortable_table(["A"], rows; default_sort="Nope")
    @test_throws ErrorException sortable_table(["A"], rows; default_sort=1, sortable=false)
    # Only auto-wired String headers can be stamped.
    @test_throws ErrorException sortable_table([h.th("A")], rows; default_sort=1)
end

@testitem "nested lazy master/detail events stay scoped" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    inner = master_detail_table(["Inner"], [1];
        key=identity,
        master=_ -> (h.td("inner"),),
        detail_url=_ -> "/inner",
        id="inner-table")
    nested = master_detail_table(["Outer"], [1];
        key=_ -> "outer",
        master=_ -> (h.td("outer"),),
        detail=_ -> inner,
        detail_url=_ -> "/outer",
        id="outer-table")
    html = repr("text/html", nested)

    # This is the post-load nesting shape that exposed the regression: the
    # inner lazy slot is a descendant of the still-live outer lazy slot.
    # htmx's `consume` trigger modifier prevents the inner custom event from
    # triggering another request on that ancestor.
    @test length(collect(eachmatch(r"hx-trigger=\"htmxo-md-load consume\"", html))) == 2
    @test !contains(html, "hx-trigger=\"htmxo-md-load\"")
    @test contains(html, "id=\"detail-slot-outer\"")
    @test contains(html, "id=\"detail-slot-1\"")

    open_pair = master_detail_pair("open", (h.td("open"),), nothing, 1;
        initially_open=true, detail_url="/open")
    open_html = repr("text/html", h.div(open_pair...))
    @test contains(open_html, "hx-trigger=\"htmxo-md-load consume, load\"")
end

@testitem "nested lazy master/detail browser requests stay isolated" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        outer_requests = Ref(0)
        inner_requests = Ref(0)
        inner = master_detail_table(["Inner"], [1];
            key=_ -> "inner",
            master=_ -> (h.td("inner"),),
            detail_url=_ -> "/inner",
            id="inner-table")
        outer = master_detail_table(["Outer"], [1];
            key=_ -> "outer",
            master=_ -> (h.td("outer"),),
            detail_url=_ -> "/outer",
            id="outer-table")
        driver = h.script(Raw("""
            document.body.addEventListener('htmx:afterSettle', function(event) {
                if (event.detail.target.id === 'detail-slot-outer' && !window.innerClickStarted) {
                    window.innerClickStarted = true;
                    setTimeout(function() {
                        document.getElementById('row-inner').click();
                    }, 10);
                } else if (event.detail.target.id === 'detail-slot-inner') {
                    document.body.dataset.nestedDone = '1';
                }
            });
            window.addEventListener('load', function() {
                setTimeout(function() {
                    document.getElementById('row-outer').click();
                }, 50);
            });
            """))
        page = repr("text/html", htmx(outer, driver;
            hyperscript_version=nothing,
            feedback=false,
            compose=false,
            overlay=false))
        inner_html = repr("text/html", inner)

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            if path == "/"
                HTTP.Response(200, ["Content-Type" => "text/html"], page)
            elseif path == "/outer"
                outer_requests[] += 1
                HTTP.Response(200, ["Content-Type" => "text/html"], inner_html)
            elseif path == "/inner"
                inner_requests[] += 1
                HTTP.Response(200, ["Content-Type" => "text/html"], "<p id=\"inner-loaded\">loaded</p>")
            else
                HTTP.Response(404)
            end
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            @test contains(dom, "data-nested-done=\"1\"")
            @test contains(dom, "id=\"inner-loaded\"")
            @test outer_requests[] == 1
            @test inner_requests[] == 1
        finally
            close(server)
        end
    end
end

@testitem "lazy master/detail retry handler binds the DOM click event" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    html = repr("text/html", h.div(master_detail_pair("thing", (h.td("thing"),), nothing, 1;
                                                      detail_url="/detail")...))

    # htmx reads `hx-on-<event>` as a DOM event, but `hx-on--<event>` (like the
    # double-colon `hx-on::<event>`) as shorthand for the `htmx:` namespace. The
    # click-to-retry handler is a plain DOM click, so it MUST render with a
    # single hyphen — `hx-on--click` would bind a non-existent `htmx:click`
    # and clicking a failed slot would emit no request at all.
    @test contains(html, "hx-on-click=")
    @test !contains(html, "hx-on--click=")
    # The two request-lifecycle handlers really are `htmx:*` events and keep
    # the double form.
    @test contains(html, "hx-on--before-request=")
    @test contains(html, "hx-on--after-request=")
end

@testitem "lazy master/detail failed slot reloads on click" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        detail_requests = Ref(0)
        tbl = master_detail_table(["Thing"], [1];
            key=_ -> "thing",
            master=_ -> (h.td("thing"),),
            detail_url=_ -> "/detail",
            id="thing-table")
        # Expand once (the first load fails), then click the failed slot exactly
        # as the documented retry contract instructs and wait for the reload.
        driver = h.script(Raw("""
            window.addEventListener('load', function() {
                var slot = document.getElementById('detail-slot-thing');
                setTimeout(function() { document.getElementById('row-thing').click(); }, 50);
                var timer = setInterval(function() {
                    if (slot.dataset.failed === '1' && !window.retryClicked) {
                        window.retryClicked = true;
                        document.body.dataset.failedSeen = '1';
                        slot.click();
                    } else if (window.retryClicked && slot.dataset.loaded === '1') {
                        document.body.dataset.retryDone = '1';
                        clearInterval(timer);
                    }
                }, 25);
            });
            """))
        page = repr("text/html", htmx(tbl, driver;
            hyperscript_version=nothing,
            feedback=false,
            compose=false,
            overlay=false))

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            if path == "/"
                HTTP.Response(200, ["Content-Type" => "text/html"], page)
            elseif path == "/detail"
                detail_requests[] += 1
                detail_requests[] == 1 ? HTTP.Response(500, ["Content-Type" => "text/html"], "boom") :
                    HTTP.Response(200, ["Content-Type" => "text/html"], "<p id=\"detail-loaded\">loaded</p>")
            else
                HTTP.Response(404)
            end
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            # The 500 must set the retry state...
            @test contains(dom, "data-failed-seen=\"1\"")
            # ...and the click on the failed slot must emit a second request
            # whose success clears `data-failed` and sets `data-loaded=1`.
            @test contains(dom, "data-retry-done=\"1\"")
            @test contains(dom, "id=\"detail-loaded\"")
            @test !contains(dom, "data-failed=\"1\"")
            @test detail_requests[] == 2
        finally
            close(server)
        end
    end
end

@testitem "master/detail rows call the shared runtime" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: master_detail_toggle_js

    # Per-row handlers are short calls; the bodies ship once per page.
    @test master_detail_toggle_js("k") ==
        "var show=htmxoMdToggle(this,event,'k');if(show==null)return;"
    @test master_detail_toggle_js("k"; lazy_slot_id="detail-slot-k") ==
        "var show=htmxoMdToggle(this,event,'k',1);if(show==null)return;"
    @test master_detail_toggle_js("k"; lazy_slot_id="elsewhere") ==
        "var show=htmxoMdToggle(this,event,'k','elsewhere');if(show==null)return;"

    html = repr("text/html", h.div(master_detail_pair("thing", (h.td("thing"),), nothing, 1;
                                                      detail_url="/detail")...))
    @test contains(html, "onclick=\"var show=htmxoMdToggle(this,event,&#39;thing&#39;,1);if(show==null)return;\"")
    @test contains(html, "hx-on--before-request=\"htmxoMdBefore(this,event)\"")
    @test contains(html, "hx-on--after-request=\"htmxoMdAfter(this,event)\"")
    @test contains(html, "hx-on-click=\"htmxoMdRetry(this)\"")
    # No handler body is inlined per row any more.
    @test !contains(html, "dataset")
    @test !contains(html, "closest(")

    runtime = repr("text/html", master_detail_js())
    for fn in ("function htmxoMdToggle", "function htmxoMdBefore",
               "function htmxoMdAfter", "function htmxoMdRetry")
        @test contains(runtime, fn)
        # Every page shape that renders master/detail rows defines the runtime.
        @test contains(repr("text/html", htmx(h.p("body"))), fn)
        @test contains(repr("text/html", sortable_table_js()), fn)
    end
    @test contains(runtime, "htmx.trigger(s, 'htmxo-md-load')")
    @test contains(runtime, "if (htmxoRowControl(row, event.target)) return;")
    # The page's moveBefore guard rides along wherever the runtime does, and so
    # does the guard that keeps a re-initialized `load` element from sending its
    # request again (snag `data-htmxo-insta-645ebb35`).
    for page in (runtime, repr("text/html", htmx(h.p("body"))), repr("text/html", sortable_table_js()))
        @test contains(page, "C.prototype.moveBefore = function (node, child)")
        @test contains(page, "window.htmxoLoadOnceGuarded = true;")
    end
end

@testitem "master/detail shared runtime keeps toggle and extension semantics" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import HTMXObjects: master_detail_toggle_js, master_detail_safe_key

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        detail_requests = Ref(0)
        # A caller extension concatenated onto the lazy toggle, exactly as the
        # KB For-You panel does: it must see `show` and must not run for a
        # click on an interactive descendant.
        safe = master_detail_safe_key("a:b")
        ext = "document.body.dataset.ext=(document.body.dataset.ext||'')+(show?'o':'c');"
        onclick = master_detail_toggle_js(safe; lazy_slot_id="detail-slot-$safe") * ext
        rows = Any[
            master_detail_pair("a:b", (h.td(h.button(id="inner-btn")("x")),), nothing, 1;
                               master_attrs=(onclick=onclick,), detail_url="/detail")...,
            master_detail_pair("eager", (h.td("eager"),), h.p("body"), 1)...,
        ]
        driver = h.script(Raw("""
            window.addEventListener('load', function() {
                var row = document.getElementById('row-$safe');
                var slot = document.getElementById('detail-slot-$safe');
                setTimeout(function() {
                    document.getElementById('inner-btn').click();   // ignored
                    row.click();                                     // open + load
                    row.click();                                     // close (in flight)
                    row.click();                                     // open, coalesced
                    document.getElementById('row-eager').click();    // open
                    document.getElementById('row-eager').click();    // close
                    var timer = setInterval(function() {
                        if (slot.dataset.loaded === '1') {
                            document.body.dataset.done = '1';
                            clearInterval(timer);
                        }
                    }, 25);
                }, 50);
            });
            """))
        # Hand-built head: only `sortable_table_js()`, no `htmx()` shell —
        # the documented table companion must carry the runtime on its own.
        page = "<!DOCTYPE html>" * repr("text/html", h.html(
            h.head(h.script(src="https://cdn.jsdelivr.net/npm/htmx.org@2.0.8/dist/htmx.min.js"),
                   sortable_table_js()),
            h.body(sortable_table(["Thing"], rows; id="t"), driver)))

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            if path == "/"
                HTTP.Response(200, ["Content-Type" => "text/html"], page)
            elseif path == "/detail"
                detail_requests[] += 1
                HTTP.Response(200, ["Content-Type" => "text/html"], "<p id=\"detail-loaded\">loaded</p>")
            else
                HTTP.Response(404)
            end
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=5000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            @test contains(dom, "data-done=\"1\"")
            # Button click skipped; three row clicks → open, close, open.
            @test contains(dom, "data-ext=\"oco\"")
            @test contains(dom, "id=\"detail-loaded\"")
            @test detail_requests[] == 1
            m = match(r"<tr[^>]*id=\"row-a--b\"[^>]*>", dom)
            @test !isnothing(m) && contains(m.match, "aria-expanded=\"true\"")
            d = match(r"<tr[^>]*id=\"detail-a--b\"[^>]*>", dom)
            @test !isnothing(d) && !contains(d.match, "hidden")
            e = match(r"<tr[^>]*id=\"row-eager\"[^>]*>", dom)
            @test !isnothing(e) && contains(e.match, "aria-expanded=\"false\"")
            ed = match(r"<tr[^>]*id=\"detail-eager\"[^>]*>", dom)
            @test !isnothing(ed) && contains(ed.match, "hidden")
        finally
            close(server)
        end
    end
end

"""
Documents repeated query/form value conversion: untyped or vector-typed
parameters retain repeated values, while a vector cannot silently collapse
into a scalar parameter.
"""
@testitem "_convert_param with vectors" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    cp = HTMXObjects._convert_param
    v = ["a", "b", "c"]
    @test cp(v, nothing) === v
    @test cp(v, Vector{String}) === v
    @test cp("only", Vector{String}) == ["only"]
    @test cp("", Vector{String}) == [""]
    # refused: a repeated value cannot collapse into a scalar; an
    # `ArgumentError`, so `_convert_submitted` answers it as a 400 caller fault
    @test_throws ArgumentError cp(["first", "second"], String)
    @test_throws ArgumentError cp(["42"], Int)
end

@testitem "_convert_param for Symbol" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    cp = HTMXObjects._convert_param
    @test cp("done", Symbol) === :done
    @test cp("", Symbol) === Symbol("")
end

@testitem "fmt_time" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    @test fmt_time(1.5e-9) == "1.5ns"
    @test fmt_time(4.56e-6) == "4.6μs"
    @test fmt_time(0.0789) == "79.0ms"
    @test fmt_time(1.23) == "1.2s"
    @test fmt_time(90.0) == "1.5min"
    @test fmt_time(7200.0) == "2.0hr"
    @test fmt_time(-0.001) == "-1.0ms"
end

@testitem "script_json is safe inside a script element and stays the same value" setup=[HTMXOTestImports] tags=[:unit] begin
    value = Dict("a" => "</script><!--<script>", "b" => "x\u2028y\u2029z", "c" => [1.5, nothing])
    s = script_json(value)
    @test !contains(s, "<") && !contains(s, "\u2028") && !contains(s, "\u2029")
    parsed = HTMXObjects.JSON.parse(s)
    @test parsed["a"] == value["a"] && parsed["b"] == value["b"] && parsed["c"] == [1.5, nothing]
    @test script_json([1, 2]) == "[1,2]"
end

@testitem "fmt_bytes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    @test fmt_bytes(512) == "512 B"
    @test fmt_bytes(1536) == "1.5 KB"
    @test fmt_bytes(2 * 1024^2) == "2.0 MB"
    @test fmt_bytes(3.5 * 1024^3) == "3.5 GB"
    @test fmt_bytes(1.0 * 1024^4) == "1.0 TB"
    # One decimal below 10, none above, in the unit the rounded number fits.
    @test fmt_bytes.([820 * 1024, 14.6 * 1024^2, 1023 * 1024, 9.96 * 1024]) == ["820 KB", "15 MB", "1023 KB", "10 KB"]
    @test fmt_bytes.([1024^2 - 1, 1023.7, 0, -1536]) == ["1.0 MB", "1.0 KB", "0 B", "-1.5 KB"]
    @test fmt_bytes(1_500_000; texts=table_texts(:de)) == "1,4 MB"
    @test fmt_bytes(1_500_000; texts=semantic_texts(:de), binary=true) == "1,4 MiB"
    @test fmt_bytes(100; binary=true) == "100 B"
end

@testitem "fmt_number" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    @test fmt_number(0) == "0"
    @test fmt_number(42.0) == "42.0"
    @test fmt_number(1500.0) == "1.5K"
    @test fmt_number(2.5e6) == "2.5M"
    @test fmt_number(1e9) == "1.0B"
    @test fmt_number(3.0e12) == "3.0T"
    @test fmt_number(NaN) == "NaN"
    @test fmt_number(Inf) == "∞"
    @test fmt_number(-Inf) == "-∞"
    @test fmt_number(-2500.0) == "-2.5K"
end

@testitem "Long" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    @test Long("study_cohort") == "study cohort"
    @test Long(:hello_world) == "hello world"
    @test Long("single") == "single"
end

@testitem "sinput" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    node = sinput("color", ["red", "green", "blue"]; value="green")
    html = repr("text/html", node)
    @test contains(html, "<label>")
    @test contains(html, "<select")
    @test contains(html, "name=\"color\"")
    @test contains(html, "<option value=\"green\" selected=\"true\">")
    @test !contains(html, "<option value=\"red\" selected")
end

@testitem "soption" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # plain value
    node = soption("apple")
    html = repr("text/html", node)
    @test contains(html, "<option")
    @test contains(html, "apple")
    # Pair: value => label
    node2 = soption("us" => "United States")
    html2 = repr("text/html", node2)
    @test contains(html2, "value=\"us\"")
    @test contains(html2, "United States")
    # selected
    node3 = soption("x"; selected_value="x")
    html3 = repr("text/html", node3)
    @test contains(html3, "selected=\"true\">")
end

@testitem "Bool radio values render and validate" setup=[HTMXOBoolRadioFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP

    # Raw Bool attributes are treated as boolean attributes by the HTML
    # renderer. Form values must be strings so `false` is not omitted.
    @test contains(repr("text/html", soption(false)), "value=\"false\"")
    group_html = repr("text/html", radio_group((; flag=false), (false, true)))
    @test contains(group_html, "name=\"flag\" value=\"false\" checked=\"true\"")
    @test contains(group_html, "name=\"flag\" value=\"true\"")

    app = BoolRadioApp()
    form_html = repr("text/html", operation_form(app, :run))
    @test contains(form_html, "name=\"flag\" value=\"false\" checked=\"true\"")
    @test contains(form_html, "name=\"flag\" value=\"true\"")

    route!(app)
    submitted = HTTP.Request("GET", "/run?flag=false")
    submitted_handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, submitted))
    submitted_response = submitted_handler(submitted)
    @test submitted_response.status == 200
    @test String(submitted_response.body) == "false"

    tampered = HTTP.Request("GET", "/run?flag=on")
    tampered_handler = first(HTTP.Handlers.gethandler(
        HTMXObjects.ROUTER, tampered))
    tampered_response = tampered_handler(tampered)
    @test tampered_response.status == 400
    @test contains(String(tampered_response.body), "Bad Request")
end

@testitem "linput" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    node = linput("email")
    html = repr("text/html", node)
    @test contains(html, "<label>")
    @test contains(html, "<input")
    @test contains(html, "name=\"email\"")
    @test contains(html, "placeholder=\"email\"")
end

@testitem "loading_indicator_script" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    node = loading_indicator_script()
    @test node isa Node
    html = repr("text/html", node)
    @test contains(html, "<script>")
    @test contains(html, "htmx:beforeRequest")
    @test contains(html, "aria-busy")
end

@testitem "tabset" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    node = tabset("Tab A" => h.p("Content A"), "Tab B" => h.p("Content B"))
    html = repr("text/html", node)
    @test contains(html, "Tab A")
    @test contains(html, "Tab B")
    @test contains(html, "Content A")
    @test contains(html, "Content B")
    # first tab active by default
    @test contains(html, "class=\"contrast\"")
    @test contains(html, "class=\"secondary\"")
    # tab panels
    @test contains(html, "tab-panel")
    @test contains(html, "tab-panel u-w-full u-hidden")
    # lazy tabs: a hidden tab's link fetches its panel on the first click only.
    # Never `revealed`: htmx 2 "reveals" a display:none panel at once, which
    # loaded every hidden tab with the page.
    lazy = tabset("Eager" => h.p("here"), "Lazy" => "/api/lazy"; id="ts")
    lhtml = repr("text/html", lazy)
    @test contains(lhtml, "here")           # eager content rendered
    @test !contains(lhtml, "/api/lazy\">")  # URL not rendered as text
    @test !contains(lhtml, "revealed")
    link = match(r"<a[^>]*hx-get=\"/api/lazy\"[^>]*>", lhtml)
    @test link !== nothing
    @test contains(link.match, "hx-target=\"next #ts-tab-2\"")
    @test contains(link.match, "hx-trigger=\"click once\"")
    @test contains(link.match, "hx-swap=\"innerHTML\"")
    @test !contains(link.match, "preload")
    panel = match(r"<div[^>]*id=\"ts-tab-2\"[^>]*>", lhtml)
    @test panel !== nothing
    @test contains(panel.match, "u-hidden")
    @test !contains(panel.match, "hx-get")
    # all-lazy: the initially active panel loads itself once it is visible
    lazy2 = tabset("A" => "/a", "B" => "/b"; id="ts2")
    lhtml2 = repr("text/html", lazy2)
    active = match(r"<div[^>]*id=\"ts2-tab-1\"[^>]*>", lhtml2)
    @test contains(active.match, "hx-get=\"/a\"")
    @test contains(active.match, "hx-trigger=\"intersect once\"")
    @test match(r"<a[^>]*hx-get=\"/a\"", lhtml2) === nothing
    @test contains(lhtml2, "hx-get=\"/b\"")
    # preload: hovering a hidden lazy tab starts its fetch
    lhtml3 = repr("text/html", tabset("A" => h.p("a"), "B" => "/b"; preload=true))
    @test match(r"<a[^>]*hx-get=\"/b\"[^>]*preload=\"mouseover\"", lhtml3) !== nothing
end

@testitem "live_thread rendering and validation" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    node = live_thread(["a" => h.p("one"), "b" => "two"]; older_url="/older", tail_url="/tail",
                       cursor="a", since="a", version=3, poll="2s", id="chat", empty="nothing yet")
    html = repr("text/html", node)
    @test contains(html, "id=\"chat\" class=\"htmxo-thread\" data-htmxo-thread=\"\"")
    @test contains(html, "data-older-url=\"/older\" data-tail-url=\"/tail\"")
    @test contains(html, "data-since=\"a\" data-version=\"3\" data-poll=\"2000\"")
    @test contains(html, "<div class=\"htmxo-thread-older\" data-cursor=\"a\"></div>")
    @test contains(html, "data-empty=\"nothing yet\"")
    @test contains(html, "data-key=\"a\"") && contains(html, "<p>one</p>")
    # the digest follows the content and only the content
    digest(n) = match(r"data-key=\"a\" data-digest=\"([^\"]+)\"", repr("text/html", n))[1]
    @test digest(node) == digest(live_thread(["a" => h.p("one")]))
    @test digest(node) != digest(live_thread(["a" => h.p("one!")]))
    # no older pages: done, no cursor; `poll=nothing` disables polling
    plain = repr("text/html", live_thread(["x" => "x"]; poll=nothing))
    @test contains(plain, "<div class=\"htmxo-thread-older\" data-done=\"true\"></div>")
    @test contains(plain, "data-poll=\"0\"") && !contains(plain, "data-tail-url")
    @test contains(repr("text/html", live_thread(["x" => "x"]; focus=:x, height="40vh")),
                   "data-focus=\"x\" style=\"--htmxo-thread-height: 40vh\"")

    @test repr("text/html", live_thread_page(["p" => "P"]; cursor=7)) ==
        "<div class=\"htmxo-thread-page\" data-cursor=\"7\"><div class=\"htmxo-thread-item\" data-key=\"p\" data-digest=\"$(HTMXObjects._thread_digest("<div>P</div>"))\">P</div></div>"
    @test contains(repr("text/html", live_thread_page([])), "data-done=\"true\"")
    tail = repr("text/html", live_thread_tail(["t" => "T"]; since="t", version="9"))
    @test contains(tail, "class=\"htmxo-thread-tail\" data-since=\"t\" data-version=\"9\">")
    reset = repr("text/html", live_thread_tail([]; since="", version="9", reset=true, cursor="c"))
    @test contains(reset, "data-reset=\"true\" data-cursor=\"c\">")
    @test contains(repr("text/html", live_thread_tail([]; since="", version="9", reset=true)),
                   "data-reset=\"true\" data-done=\"true\"")
    @test live_thread_unchanged().status == 204
    @test live_thread_refresh() == "{\"htmxo:thread-refresh\":{\"bottom\":true}}"
    @test live_thread_refresh("#a \"b\""; bottom=false) ==
        "{\"htmxo:thread-refresh\":{\"bottom\":false,\"target\":\"#a \\\"b\\\"\"}}"

    @test_throws ArgumentError live_thread(["a" => 1, "a" => 2])
    @test_throws ArgumentError live_thread([1, 2])
    @test_throws ArgumentError live_thread([]; poll="soon")
    @test_throws ArgumentError live_thread([]; poll=0)
    @test HTMXObjects._thread_poll_ms("500ms") == 500
    @test HTMXObjects._thread_poll_ms("1.5 s") == 1500
    @test HTMXObjects._thread_poll_ms("1m") == 60_000

    page = repr("text/html", htmx(h.p("x")))
    @test contains(page, "window.htmxoThread") && contains(page, ".htmxo-thread-scroll")
    @test !contains(repr("text/html", htmx(h.p("x"); thread=false)), "window.htmxoThread")
end

@testitem "live_thread routes answer 204 or fragments, never pollers" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    reset_live_thread!(25)
    route!(LiveThreadApp())
    router = HTMXObjects.ROUTER
    function hx(target)
        req = HTTP.Request("GET", target, ["HX-Request" => "true"])
        first(HTTP.Handlers.gethandler(router, req))(req)
    end
    v = string(LIVE_THREAD.version[])
    index = String(hx("/").body)
    @test contains(index, "data-since=\"25\" data-version=\"$v\"")
    @test contains(index, "data-cursor=\"16\"") && contains(index, "data-key=\"25\"")

    unchanged = hx("/tail?since=25&v=$v")
    @test unchanged.status == 204

    push!(LIVE_THREAD.messages, "message 26"); LIVE_THREAD.version[] += 1
    tail = String(hx("/tail?since=24&v=$v").body)
    @test contains(tail, "htmxo-thread-tail\" data-since=\"26\"")
    @test contains(tail, "data-key=\"25\"") && contains(tail, "data-key=\"26\"")
    @test !contains(tail, "data-key=\"24\"") && !contains(tail, "treebar-poller")

    older = String(hx("/older?before=16").body)
    @test contains(older, "data-cursor=\"6\"") && contains(older, "data-key=\"15\"")
    @test !contains(older, "data-key=\"16\"")
    @test contains(String(hx("/older?before=6").body), "data-done=\"true\"")
end

@testitem "live_thread pages, updates and holds the viewport in a real browser" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        # Runs inside the page: scroll to the top (an older page loads above,
        # which without the client's anchoring would push the viewport's first
        # item down by a page), then read from the middle while a message
        # arrives. Results land on <body> for `--dump-dom`.
        driver = raw"""
        (async function () {
          const R = document.body.dataset, wait = ms => new Promise(r => setTimeout(r, ms));
          const until = async f => { for (let i = 0; i < 400 && !f(); i++) await wait(25); return f(); };
          // `data-stage` names the step a cut-off run (virtual-time budget
          // spent before `data-done`) was waiting in.
          R.stage = 'startup';
          const root = document.getElementById('lt');
          await until(() => root.__htmxoThread);
          const sc = root.querySelector('.htmxo-thread-scroll');
          const items = () => [...root.querySelectorAll('.htmxo-thread-item')];
          const dist = () => sc.scrollHeight - sc.scrollTop - sc.clientHeight;
          const off = el => el.getBoundingClientRect().top - sc.getBoundingClientRect().top;
          R.bottom = String(dist() <= 2);
          // A short box prefetches one older page (11-20) on its own at
          // startup. Wait for it to land, not just for "not busy": under load
          // this script can run before that prefetch has even started, and
          // the scroll below would then see the prefetch as its older page.
          R.stage = 'prefetch';
          await until(() => !root.__htmxoThread.olderBusy && items()[0].dataset.key === '11');
          R.keyAtScroll = items()[0].dataset.key;
          // Measure in the same task as the scroll: the next older page can
          // only land after the observer fires, so this is pre-insert.
          R.stage = 'older';
          sc.scrollTop = 0;
          const n0 = items().length, top = items()[0], before = off(top);
          await until(() => items().length > n0);
          R.olderPaged = String(items().length > n0 && items()[0].dataset.key === '1');
          R.olderDrift = String(Math.abs(off(top) - before) <= 1);
          sc.scrollTop = 200; await wait(50);
          const marked = items();
          marked.forEach(e => { e.__m = 1; });
          const reading = items().find(e => off(e) + e.offsetHeight > 0), at = off(reading);
          R.stage = 'tail';
          await fetch('append', { method: 'POST' });
          await until(() => items()[items().length - 1].dataset.key === '31');
          await wait(50);
          R.tailDrift = String(Math.abs(off(reading) - at) <= 1);
          R.pill = root.querySelector('.htmxo-thread-new').textContent;
          R.untouched = String(marked.every(e => e.__m === 1 && e.isConnected));
          R.stage = 'done';
          R.done = 'true';
        })();
        """
        reset_live_thread!(30)
        withenv("HTMXO_LIVE_THREAD_DRIVER" => driver) do
            route!(LiveThreadApp())
            router = HTMXObjects.ROUTER
            socket = listen(Sockets.localhost, 0)
            port = Int(getsockname(socket)[2])
            close(socket)
            # String host: accepted by both HTTP 1.x and 2.x `serve!`.
            server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
                handler = first(HTTP.Handlers.gethandler(router, req))
                handler === HTTP.Handlers.default404 ? HTTP.Response(404) : handler(req)
            end
            try
                dom = mktempdir() do profile
                    cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --window-size=800,600 --virtual-time-budget=30000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`
                    dump_dom(cmd)
                end
                @test contains(dom, "data-done=\"true\"")
                @test contains(dom, "data-bottom=\"true\"")
                @test contains(dom, "data-key-at-scroll=\"11\"")
                @test contains(dom, "data-older-paged=\"true\"")
                @test contains(dom, "data-older-drift=\"true\"")
                @test contains(dom, "data-tail-drift=\"true\"")
                @test contains(dom, "data-pill=\"↓ 1 new\"")
                @test contains(dom, "data-untouched=\"true\"")
            finally
                close(server)
            end
        end
    end
end

@testitem "status_badge" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    node = status_badge(:running)
    html = repr("text/html", node)
    @test contains(html, "Running")
    @test contains(html, "u-text-warning")

    node2 = status_badge(:done)
    html2 = repr("text/html", node2)
    @test contains(html2, "Done")
    @test contains(html2, "u-text-success")

    node3 = status_badge(:failed; label="Error!")
    html3 = repr("text/html", node3)
    @test contains(html3, "Error!")
    @test contains(html3, "u-text-error")

    # unknown state falls back to muted
    node4 = status_badge(:unknown)
    html4 = repr("text/html", node4)
    @test contains(html4, "u-text-muted")

    # remap via `classes=`
    node5 = status_badge(:custom; classes=Dict(:custom => "u-text-accent"))
    html5 = repr("text/html", node5)
    @test contains(html5, "u-text-accent")
end

@testitem "nav_sidebar" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    node = nav_sidebar(["Home" => "/", "About" => "/about"]; prefix="/app")
    html = repr("text/html", node)
    @test contains(html, "<aside>")
    @test contains(html, "<nav ")
    @test contains(html, "href=\"/app/\"")
    @test contains(html, "href=\"/app/about\"")
    @test contains(html, "hx-get=\"/app/\"")
    @test contains(html, "hx-push-url=\"/app/about\"")
    @test contains(html, "hx-target=\"#content\"")

    # tuple form
    node2 = nav_sidebar(("X" => "/x",))
    html2 = repr("text/html", node2)
    @test contains(html2, "href=\"/x\"")
    @test !contains(html, "preload")

    # preload on the nav components
    @test contains(repr("text/html", nav_sidebar(["A" => "/a"]; preload=true)),
                   "preload=\"mouseover\"")
    @test contains(repr("text/html", htmx_tabset(["A" => "/a"]; preload="mousedown")),
                   "preload=\"mousedown\"")
    @test !contains(repr("text/html", htmx_tabset(["A" => "/a"])), "preload")
    crumbs = [("Home", "/", "/"), ("Here", nothing, nothing)]
    @test contains(repr("text/html", htmxo_breadcrumb(crumbs; preload=true)),
                   "preload=\"mouseover\"")
    @test !contains(repr("text/html", htmxo_breadcrumb(crumbs)), "preload")
end

@testitem "nav_sidebar marks the page being read" setup=[HTMXOTestImports] tags=[:unit] begin
    items = ["Home" => "/", "Fits" => "/fit", "New fit" => "/fit/new", "About" => "/about"]
    function marked(route; prefix="", mount=nothing)
        meta = (; HTMXObjects._NO_PAGE_META..., route, prefix=mount)
        s = HTMXObjects._with_page_meta(() -> repr("text/html", nav_sidebar(items; prefix)), meta)
        links = [(m[1], m[2]) for m in eachmatch(r"<a ([^>]*)>([^<]*)</a>", s)]
        current = [label for (attrs, label) in links if contains(attrs, "aria-current=\"page\"")]
        @test current == [label for (attrs, label) in links if contains(attrs, "class=\"contrast\"")]
        @test count(((attrs, _),) -> contains(attrs, "class=\"secondary\""), links) == length(links) - length(current)
        current
    end
    @test marked("/fit") == ["Fits"]
    @test marked("/fit?model=a") == ["Fits"]
    @test marked("/fit/new") == ["New fit"]
    @test marked("/fit/12/draws") == ["Fits"]
    @test marked("/") == ["Home"]
    @test marked("/other") == [] && marked(nothing) == []
    @test marked("/p/app/fit"; prefix="/p/app", mount="/p/app") == ["Fits"]
    @test marked("/p/app/other"; prefix="/p/app", mount="/p/app") == []
end

"""
Exercises the complete `@param` precedence chain: struct defaults, query
values, explicit constructor overrides, and generated route metadata.
"""
@testitem "@param — basic" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Defaults when request has nothing
    req = HTTP.Request("GET", "/")
    app = ParamApp(; __req__=req)
    @test app.vessels == ["Tablet-20"]
    @test app.n_bootstrap == "10"
    @test app.note == "default-note"

    # Typed vector param with repeated key
    req = HTTP.Request("GET", "/?vessels=A&vessels=B&n_bootstrap=42")
    app = ParamApp(; __req__=req)
    @test app.vessels == ["A", "B"]
    @test app.n_bootstrap == "42"
    @test app.note == "default-note"

    # Single value promoted to vector for Vector{String} type
    req = HTTP.Request("GET", "/?vessels=solo")
    app = ParamApp(; __req__=req)
    @test app.vessels == ["solo"]
end

@testitem "@param — inline child inherits params" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    req = HTTP.Request("GET", "/?vessels=X&vessels=Y&n_bootstrap=5")
    app = ParamApp(; __req__=req)
    @test app.child.vessels == ["X", "Y"]
    @test app.child.n_bootstrap == "5"
end

@testitem "@param — block form" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    req = HTTP.Request("GET", "/?a=42&b=hello")
    app = ParamBlockApp(; __req__=req)
    @test app.a == 42
    @test app.b == "hello"

    req = HTTP.Request("GET", "/")
    app = ParamBlockApp(; __req__=req)
    @test app.a == 1
    @test app.b == "x"
end

# Both used to drop such a line without a word: the property did not exist.
@testitem "@param and @header — a documented block line declares, an unreadable one is refused" tags=[:unit] begin
    using HTMXObjects, HTTP
    @htmx struct DocumentedBlockApp
        @param begin
            "How many rows the table shows."
            rows::Int = 10
            order = "name"
        end
        @header begin
            "Who asks."
            x_agent::String = "nobody"
        end
        @get index() = "$rows $order $x_agent"
    end
    app = DocumentedBlockApp(; __req__=HTTP.Request("GET", "/?rows=3", ["X-Agent" => "a"]))
    @test (app.rows, app.order, app.x_agent) == (3, "name", "a")
    @test HTMXObjects._param_names(DocumentedBlockApp) == (:rows, :order)
    doc(name) = string(HTMXObjects.DynamicObjects.metafirst(DocumentedBlockApp, name).doc)
    @test occursin("How many rows the table shows.", doc(:rows))
    @test occursin("Who asks.", doc(:x_agent))
    @test_throws "`@param` cannot read `x[1] = 2`" HTMXObjects._convert_params!(
        Meta.parse("struct A; @param x[1] = 2; end"))
    @test_throws "`@header` cannot read `(a, b::Int)`" HTMXObjects._convert_headers!(
        Meta.parse("struct A; @header a, b::Int; end"))
end

@testitem "@param — required throws on miss" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    req = HTTP.Request("GET", "/")
    app = ParamRequiredApp(; __req__=req)
    err = try
        app.fit_key
        nothing
    catch caught
        caught
    end
    @test err isa PropertyComputationError
    @test unwrap_error(err) isa HTMXObjects.MissingRequiredParam

    req = HTTP.Request("GET", "/?fit_key=abc")
    app = ParamRequiredApp(; __req__=req)
    @test app.fit_key == "abc"
end

@testitem "@param — POST reads formdata" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    req = HTTP.Request("POST", "/submit",
        ["Content-Type" => "application/x-www-form-urlencoded"],
        "name=bob")
    app = ParamPostApp(; __req__=req)
    @test app.name == "bob"

    req = HTTP.Request("POST", "/submit",
        ["Content-Type" => "application/x-www-form-urlencoded"], "")
    app = ParamPostApp(; __req__=req)
    @test app.name == "anon"
end

@testitem "@include ExternalStruct emits _nested_struct_type" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Regression: `@include sub = MountSubRoutes()` (call form, not begin-block)
    # must still emit `_nested_struct_type(MountRootApp, Val(:sub)) = MountSubRoutes`
    # so `_register_routes` recognizes the nested struct and mounts its routes.
    # _convert_include_to_struct! strips the @include wrapper for call forms;
    # _find_include_externals must run BEFORE that conversion.
    @test HTMXObjects._nested_struct_type(MountRootApp, Val(:sub)) === MountSubRoutes
    @test HTMXObjects._nested_struct_type(AppDataApp, Val(:sub)) === MountSubRoutes
    @test HTMXObjects._nested_struct_type(PrefixDefaultApp, Val(:sub)) === MountSubRoutes
end

@testitem "_param_names emission" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    @test HTMXObjects._param_names(ParamApp) == (:vessels, :n_bootstrap, :note)
    # Inline child inherits parent's param names
    child_type = HTMXObjects._nested_struct_type(ParamApp, Val(:child))
    @test HTMXObjects._param_names(child_type) == (:vessels, :n_bootstrap, :note)
    # Structs without any @param get the default empty tuple
    @test HTMXObjects._param_names(TestApp) == ()
end

@testitem "query_url(path, obj)" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Only params actually present in the request are emitted
    req = HTTP.Request("GET", "/?vessels=A&vessels=B")
    app = ParamApp(; __req__=req)
    url = query_url("/plot", app)
    @test contains(url, "vessels=A")
    @test contains(url, "vessels=B")
    @test !contains(url, "n_bootstrap")
    @test !contains(url, "note")

    # Nothing present → bare path
    req = HTTP.Request("GET", "/")
    app = ParamApp(; __req__=req)
    @test query_url("/plot", app) == "/plot"

    # Overrides always win, even when absent from request
    req = HTTP.Request("GET", "/")
    app = ParamApp(; __req__=req)
    url = query_url("/plot", app; note="forced")
    @test contains(url, "note=forced")

    # Override replaces a present value
    req = HTTP.Request("GET", "/?n_bootstrap=10")
    app = ParamApp(; __req__=req)
    url = query_url("/plot", app; n_bootstrap="99")
    @test contains(url, "n_bootstrap=99")
    @test !contains(url, "n_bootstrap=10")
end

@testitem "__self__/\"path\" mount-prefix operator" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Default construction: no parent, no prefix
    app = MountRootApp()
    @test app / "foo" == "/foo"
    @test app.sub / "bar" == "/sub/bar"  # @include desugar still appends "/sub"

    # Threaded prefix: as the route handler constructs it
    rooted = MountRootApp(; __prefix__="/proxy/8000")
    @test rooted / "foo" == "/proxy/8000/foo"
    @test rooted / "/leading" == "/proxy/8000/leading"
    @test rooted.sub / "bar" == "/proxy/8000/sub/bar"
    # Route bodies see the qualified path via __self__
    @test contains(repr("text/html", rooted.index(Verb{:GET}())), "/proxy/8000/foo")
    @test contains(repr("text/html", rooted.sub.show(Verb{:GET}())), "/proxy/8000/sub/x")
end

@testitem "__appdata__ injection via __parent__ chain" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Default: no appdata → __appdata__ is nothing
    app0 = AppDataApp()
    @test app0.__appdata__ === nothing
    @test app0.sub.__appdata__ === nothing
    @test contains(repr("text/html", app0.index(Verb{:GET}())), "nothing")

    # Construct with appdata: child sees it via __parent__ chain
    appdata = (; counter=Ref(42), label="hello")
    app = AppDataApp(; __appdata__=appdata)
    @test app.__appdata__ === appdata
    @test app.sub.__appdata__ === appdata
    @test app.sub.__parent__ === app
end

@testitem "__prefix__ struct-body default survives route!() with no prefix kwarg" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Direct construction: default obviously applies.
    app = PrefixDefaultApp()
    @test app.__prefix__ == "/baked-in"
    @test app / "foo" == "/baked-in/foo"
    @test app.sub / "bar" == "/baked-in/sub/bar"

    # After route!() with no prefix=, the struct's own default must survive
    # request-time construction. Mimic the handler's call shape:
    rebuilt = PrefixDefaultApp(; __req__=nothing)   # NO __prefix__ kwarg
    @test rebuilt.__prefix__ == "/baked-in"
    @test rebuilt / "foo" == "/baked-in/foo"
    @test rebuilt.sub / "bar" == "/baked-in/sub/bar"

    # An explicit prefix= still wins over the struct default.
    overridden = PrefixDefaultApp(; __prefix__="/override")
    @test overridden / "foo" == "/override/foo"
    @test overridden.sub / "bar" == "/override/sub/bar"
end

@testitem "__appdata__ singleton via struct-body default" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # The conventional pattern: struct sets `__appdata__ = SOME_CONST` so
    # every constructed instance (including those built per-request by route
    # handlers) sees the singleton, with no `appdata` kwarg on `route!`.
    app = AppDataSingletonApp()
    @test app.__appdata__ === _SINGLETON_APPDATA
    @test app.sub.__appdata__ === _SINGLETON_APPDATA
    @test contains(repr("text/html", app.index(Verb{:GET}())), "singleton")
end

@testitem "@query_url" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # bare symbol
    @test (@query_url index) == "/"
    @test (@query_url fit) == "/fit"
    # kwargs only
    @test (@query_url fit(; dataset="foo", model="bar")) == "/fit?dataset=foo&model=bar"
    # positional args
    @test (@query_url item(42)) == "/item/42"
    @test (@query_url item("hello")) == "/item/hello"
    # positional + kwargs
    @test (@query_url item(42; format="json")) == "/item/42?format=json"
    # variable interpolation
    let id = 99, ds = "mydata"
        @test (@query_url item(id)) == "/item/99"
        @test (@query_url fit(; dataset=ds)) == "/fit?dataset=mydata"
    end
end

"""
Verifies that typed `@header` fields bind case-insensitive HTTP headers and
fall back to declared defaults when a request omits them.
"""
@testitem "@header kwarg binding" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    req_with = HTTP.Request("GET", "/probe",
        ["X-Test-Agent" => "bot42", "X-Count" => "7"])
    req_without = HTTP.Request("GET", "/probe")

    app_with = HeaderApp(; __req__=req_with)
    @test app_with.x_test_agent == "bot42"
    @test app_with.x_count == 7

    app_without = HeaderApp(; __req__=req_without)
    @test app_without.x_test_agent == ""
    @test app_without.x_count == 0
end

"""
Proves that the web catalog discovers TestItems metadata without importing the
test package, including adjacent Markdown documentation and stable source keys.
"""
@testitem "documented test item discovery" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :test_ui] begin
    mktempdir() do project
        mkpath(joinpath(project, "test"))
        write(joinpath(project, "Project.toml"), "name = \"CatalogFixture\"\n")
        write(joinpath(project, "test", "items.jl"), """
        \"\"\"
        Explains the **documented contract**.

        Longer details remain Markdown.
        \"\"\"
        @testitem \"documented contract\" tags=[:unit, :documented] begin
            @test true
        end

        @testitem \"plain contract\" begin
            @test true
        end
        """)

        catalog = discover_test_items(project)
        @test isempty(catalog.errors)
        @test length(catalog.items) == 2
        documented = only(filter(item -> item.name == "documented contract", catalog.items))
        @test documented.key == "test/items.jl::documented contract"
        @test documented.file == "test/items.jl"
        @test documented.tags == [:unit, :documented]
        @test contains(documented.description, "**documented contract**")
        @test length(documented.id) == 16

        html = repr("text/html", test_list(project))
        @test contains(html, "documented contract")
        @test contains(html, "Longer details remain Markdown")
        @test contains(html, "#documented")
        @test contains(html, "/run_tag/documented")
    end
end

@testitem "test catalog parse errors stay in the UI" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :test_ui] begin
    mktempdir() do project
        write(joinpath(project, "broken.jl"), "function definitely_broken(\n")
        catalog = discover_test_items(project)
        @test isempty(catalog.items)
        @test length(catalog.errors) == 1
        html = repr("text/html", test_list(project))
        @test contains(html, "Catalog errors")
        @test contains(html, "broken.jl")
    end
end

"""
Pins the direct-run fallback's static contract without spawning a child: the
sandbox-failure signatures it matches, the `test/` environment shape that
enables it, and the two child commands sharing selection args and load path.
"""
@testitem "test sandbox fallback detection" setup=[HTMXOTestImports] tags=[:unit, :test_ui] begin
    import HTMXObjects: _test_command, _test_direct_command, _test_direct_available,
        _test_load_path, _test_sandbox_failure

    @test _test_sandbox_failure("ERROR: can not merge projects")
    @test _test_sandbox_failure("ERROR: expected package `Bar [942b4d92]` to be registered")
    @test !_test_sandbox_failure("Test Failed at runtests.jl:3\n  Expression: false")
    @test !_test_sandbox_failure("ERROR: LoadError: UndefVarError: `foo` not defined")
    @test !_test_sandbox_failure("")

    mktempdir() do project
        @test !_test_direct_available(project)
        mkpath(joinpath(project, "test"))
        write(joinpath(project, "test", "Project.toml"), "[deps]\n")
        @test !_test_direct_available(project)
        write(joinpath(project, "test", "runtests.jl"), "@test true\n")
        @test _test_direct_available(project)

        selection = ["test/items.jl::pass", "test/items.jl::spaced name"]
        direct = string(_test_direct_command(project, selection))
        @test contains(direct, "--project=$(joinpath(project, "test"))")
        @test contains(direct, joinpath(project, "test", "runtests.jl"))
        @test contains(direct, "--htmxo-test=test/items.jl::pass")
        @test contains(direct, "--htmxo-test=test/items.jl::spaced name")

        sandboxed = string(_test_command(project, selection))
        @test contains(sandboxed, "Pkg.test")
        @test contains(sandboxed, "--htmxo-test=test/items.jl::pass")
        @test contains(sandboxed, "--htmxo-test=test/items.jl::spaced name")

        hermetic = "JULIA_LOAD_PATH=$(_test_load_path(Sys.iswindows()))"
        @test hermetic in _test_direct_command(project, selection).env
        @test hermetic in _test_command(project, selection).env
    end
end

"""
Mounts `TestRoutes` through the normal `@include` registrar and drives both a
catalog GET and a rejected selective POST through the in-process HTTP router.

`TestUIHost` declares no `operation_policy`, so it runs on the zero-config
`:auto` default — and scanning the catalog takes longer than the grace period.
An HTMX GET therefore answers with a poller and the content arrives on a
subsequent poll. Following that round trip is the point: it proves the default
transport actually *delivers*, not merely that it engages.
"""
@testitem "web-included test routes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:integration, :test_ui] begin
    route!(TestUIHost())
    router = HTMXObjects.ROUTER

    function drive(target)
        request = HTTP.Request("GET", target, ["HX-Request" => "true"], UInt8[])
        handler = first(HTTP.Handlers.gethandler(router, request))
        @test handler !== HTTP.Handlers.default404
        response = handler(request)
        body = String(response.body)
        # A poll's last answer carries the stop-polling status 286.
        @test response.status == (contains(target, "__htmxo_poll=1") &&
            !contains(body, "hx-trigger=\"every ") ? 286 : 200)
        body
    end

    # Either the catalog scan beat the grace period, or we get a poller whose
    # own `hx-get` settles to the same content. Bounded so a genuinely stuck
    # operation fails the test instead of hanging it.
    function settle()
        body = drive("/tests")
        for _ in 1:100
            contains(body, "hx-trigger=\"every ") || return body
            found = match(Regex("hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\""),
                          body)
            @test !isnothing(found)
            poll_target = replace(only(found.captures), "&amp;" => "&")
            @test startswith(poll_target,
                "/tests?__htmxo_poll=1&__htmxo_operation=")
            sleep(0.05)
            body = drive(poll_target)
        end
        body
    end

    get_body = settle()
    @test !contains(get_body, "hx-trigger=\"every ")
    @test contains(get_body, "documented test item discovery")
    @test contains(get_body, "Run selected")
    @test contains(get_body, "/tests/run_tag/unit")

    post_request = HTTP.Request("POST", "/tests/run/not-a-catalog-id",
        ["HX-Request" => "true"], UInt8[])
    post_handler = first(HTTP.Handlers.gethandler(router, post_request))
    @test post_handler !== HTTP.Handlers.default404
    post_response = post_handler(post_request)
    @test post_response.status == 200
    # The submission is a mutation: when its catalog scan outlives the grace
    # period it is answered by a poller whose GET resumes that one submission
    # (never a re-run of it) until it settles to the same content.
    function settle_post(body)
        for _ in 1:100
            contains(body, "hx-trigger=\"every ") || return body
            found = match(Regex("hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\""),
                          body)
            @test !isnothing(found)
            poll_target = replace(only(found.captures), "&amp;" => "&")
            @test startswith(poll_target, "/tests/run/not-a-catalog-id?")
            @test contains(poll_target, "__htmxo_verb=POST")
            sleep(0.05)
            body = drive(poll_target)
        end
        body
    end
    @test contains(settle_post(String(post_response.body)),
                   "Unknown test selection")
end

"""
Exercises the isolated runner as the web UI uses it: a checked subset can
produce and safely render output, a failing child cannot take down the host,
and child-process side effects remain explicit rather than mutating host state.
"""
@testitem "isolated web test jobs" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:integration, :test_ui] begin
    mktempdir() do project
        mkpath(joinpath(project, "src"))
        mkpath(joinpath(project, "test"))
        write(joinpath(project, "Project.toml"), """
        name = "HTMXOTestJobFixture"
        uuid = "9726e4dc-e091-4eb3-85fa-a7f7d0ae98c4"
        version = "0.1.0"

        [extras]
        Test = "8dfed614-e22c-5e08-85e1-65c5234f0b40"

        [targets]
        test = ["Test"]
        """)
        write(joinpath(project, "src", "HTMXOTestJobFixture.jl"),
            "module HTMXOTestJobFixture\nend\n")
        write(joinpath(project, "test", "items.jl"), """
        \"\"\"A passing fixture with output.\"\"\"
        @testitem "pass" tags=[:fixture] begin end
        @testitem "mutate" tags=[:fixture] begin end
        @testitem "fail" tags=[:fixture] begin end
        """)
        write(joinpath(project, "test", "runtests.jl"), """
        using Test
        prefix = "--htmxo-test="
        selectors = [arg[length(prefix) + 1:end] for arg in ARGS if startswith(arg, prefix)]
        isempty(selectors) && error("fixture requires an exact selection")
        for selector in selectors
            name = split(selector, "::"; limit=2)[2]
            println("fixture output <unsafe> for ", name)
            @testset "fixture selection" begin
                if name == "pass"
                    @test true
                elseif name == "mutate"
                    write(joinpath(@__DIR__, "..", "child-marker.txt"), "child process")
                    @test true
                elseif name == "fail"
                    @test false
                else
                    error("unknown fixture selection: " * name)
                end
            end
        end
        """)

        catalog = discover_test_items(project)
        @test isempty(catalog.errors)
        @test length(catalog.items) == 3
        by_name = Dict(item.name => item for item in catalog.items)
        @test HTMXObjects._test_load_path(false) == "@:@stdlib"
        @test HTMXObjects._test_load_path(true) == "@;@stdlib"

        function await_job(count; timeout=60.0)
            deadline = time() + timeout
            while time() < deadline
                jobs = HTMXObjects._test_job_snapshot(project)
                if length(jobs) >= count && !(jobs[1].status in (:queued, :running))
                    return jobs[1]
                end
                sleep(0.05)
            end
            error("timed out waiting for isolated test job")
        end

        test_run_batch!(project, [by_name["pass"].id, by_name["mutate"].id])
        passing = await_job(1)
        @test passing.status == :passed
        @test passing.exitcode == 0
        @test isfile(joinpath(project, "child-marker.txt"))
        @test contains(HTMXObjects._read_test_log(passing), "fixture output <unsafe>")

        rendered = repr("text/html", test_list(project))
        @test contains(rendered, "fixture output &lt;unsafe&gt;")
        @test !contains(rendered, "fixture output <unsafe>")

        complete_marker = "complete-output-begins-here"
        bounded_log = joinpath(project, "bounded-output.log")
        write(bounded_log, complete_marker * "\n" * repeat("x", HTMXObjects._TEST_LOG_LIMIT + 1))
        bounded_job = HTMXObjects.TestRunJob("bounded-fixture", String[], ["bounded"], :passed,
            time(), time(), time(), 0, bounded_log, nothing, "")
        store = HTMXObjects._test_store(project)
        lock(store.lock)
        try
            pushfirst!(store.jobs, bounded_job)
        finally
            unlock(store.lock)
        end
        preview = repr("text/html", HTMXObjects._test_job_view(bounded_job; prefix="/tests"))
        @test !contains(preview, complete_marker)
        @test contains(preview, "Open complete output")
        @test contains(preview, "/tests/output/bounded-fixture")
        complete = repr("text/html", test_output(project, bounded_job.id; prefix="/tests"))
        @test contains(complete, complete_marker)

        test_run!(project, by_name["fail"].id)
        failing = await_job(2)
        @test failing.status == :failed
        @test failing.exitcode != 0
        @test contains(HTMXObjects._read_test_log(failing), "Test Failed")
        @test contains(repr("text/html", test_list(project)), "failed")

        before_unknown = length(HTMXObjects._test_job_snapshot(project))
        unknown = repr("text/html", test_run!(project, "not-a-catalog-id"))
        @test contains(unknown, "Unknown test selection")
        @test length(HTMXObjects._test_job_snapshot(project)) == before_unknown

        bad_log = joinpath(project, "missing", "log.txt")
        error_job = HTMXObjects.TestRunJob("error-fixture", String[], String[], :queued,
            time(), nothing, nothing, nothing, bad_log, nothing, "")
        error_store = HTMXObjects.TestRunStore(ReentrantLock(), [error_job])
        HTMXObjects._execute_test_job!(error_store, project, error_job)
        @test error_job.status == :error
        @test !isempty(error_job.error)

        test_clear_cache!(project)
        @test isempty(HTMXObjects._test_job_snapshot(project))
    end
end

"""
Exercises the direct-run fallback as the web UI uses it: a package with a
standalone developed `test/` environment trips the `Pkg.test` sandbox setup
on Julia 1.10 ("can not merge projects") and the same selection then runs to
a genuine result through `--project=test`. The trip/fallback coupling holds
on every Julia: where the sandbox works, neither marker appears.
"""
@testitem "direct test fallback on sandbox failure" setup=[HTMXOTestImports] tags=[:integration, :test_ui] begin
    mktempdir() do project
        mkpath(joinpath(project, "src"))
        mkpath(joinpath(project, "test"))
        fixture_uuid = "fe05dfe9-3163-4720-8767-13851b0a4c8f"
        write(joinpath(project, "Project.toml"), """
        name = "HTMXOFallbackFixture"
        uuid = "$fixture_uuid"
        version = "0.1.0"
        """)
        write(joinpath(project, "src", "HTMXOFallbackFixture.jl"),
            "module HTMXOFallbackFixture\nend\n")
        write(joinpath(project, "test", "Project.toml"), """
        [deps]
        HTMXOFallbackFixture = "$fixture_uuid"
        Test = "8dfed614-e22c-5e08-85e1-65c5234f0b40"
        """)
        write(joinpath(project, "test", "items.jl"), """
        @testitem "pass" tags=[:fixture] begin end
        @testitem "fail" tags=[:fixture] begin end
        """)
        write(joinpath(project, "test", "runtests.jl"), """
        using Test
        prefix = "--htmxo-test="
        selectors = [arg[length(prefix) + 1:end] for arg in ARGS if startswith(arg, prefix)]
        isempty(selectors) && error("fixture requires an exact selection")
        for selector in selectors
            name = split(selector, "::"; limit=2)[2]
            println("fallback fixture ran ", name)
            @testset "fixture selection" begin
                if name == "pass"
                    @test true
                elseif name == "fail"
                    @test false
                else
                    error("unknown fixture selection: " * name)
                end
            end
        end
        """)

        setup_expr = "using Pkg; Pkg.develop(path=$(repr(project))); Pkg.instantiate()"
        # Explicit load path: the setup child inherits this process's sandbox
        # `JULIA_LOAD_PATH`, which has no `@stdlib` entry for `using Pkg`.
        setup_cmd = addenv(addenv(`$(Base.julia_cmd()) --startup-file=no --history-file=no --project=$(joinpath(project, "test")) -e $setup_expr`, "JULIA_LOAD_PATH" => HTMXObjects._test_load_path(Sys.iswindows())), "JULIA_PKG_OFFLINE" => "true")
        setup_io = IOBuffer()
        setup_proc = run(pipeline(ignorestatus(setup_cmd); stdout=setup_io, stderr=setup_io))
        setup_proc.exitcode == 0 ||
            @info "fallback fixture setup failed" output = String(take!(setup_io))
        @test setup_proc.exitcode == 0
        @test isfile(joinpath(project, "test", "Manifest.toml"))

        catalog = discover_test_items(project)
        @test isempty(catalog.errors)
        @test length(catalog.items) == 2
        by_name = Dict(item.name => item for item in catalog.items)

        function await_job(count; timeout=120.0)
            deadline = time() + timeout
            while time() < deadline
                jobs = HTMXObjects._test_job_snapshot(project)
                if length(jobs) >= count && !(jobs[1].status in (:queued, :running))
                    return jobs[1]
                end
                sleep(0.05)
            end
            error("timed out waiting for fallback test job")
        end

        function tripped_and_fell_back(log_text)
            tripped = contains(log_text, "can not merge projects") ||
                contains(log_text, "to be registered")
            fell_back = contains(log_text, "retrying directly")
            @test tripped == fell_back
        end

        test_run!(project, by_name["pass"].id)
        passing = await_job(1)
        @test passing.status == :passed
        @test passing.exitcode == 0
        pass_log = HTMXObjects._read_test_log(passing)
        tripped_and_fell_back(pass_log)
        @test contains(pass_log, "fallback fixture ran pass")

        test_run!(project, by_name["fail"].id)
        failing = await_job(2)
        @test failing.status == :failed
        @test failing.exitcode != 0
        fail_log = HTMXObjects._read_test_log(failing)
        tripped_and_fell_back(fail_log)
        @test contains(fail_log, "Test Failed")

        test_clear_cache!(project)
        @test isempty(HTMXObjects._test_job_snapshot(project))
    end
end

"""
A route returning ordinary structured data (a `NamedTuple` of results) must
render in HTML/HX mode, not raise `MethodError: no method matching
show(::IO, ::MIME"text/html", ::NamedTuple)` and degrade into a recorded
error article. Regression for the semantic-app snag: `?plain` markdown mode
already rendered any value, so the HTML side was the asymmetry.
"""
@testitem "generic_html - structured results render in HTML/HX mode" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: generic_html, to_response, _html_value

    # The reported shape: a plain NamedTuple result.
    body = String(to_response((accepted=3, rejected=1, note="ok")).body)
    @test contains(body, "<dl>")
    @test contains(body, "accepted")
    @test contains(body, "3")
    @test contains(body, "note")
    @test contains(body, "ok")

    # Dicts take the same mapping shape.
    @test contains(repr("text/html", generic_html(Dict(:a => 1))), "<dl>")

    # Equal-length vector columns render as a table instead.
    tbl = repr("text/html", generic_html((name=["a", "b"], score=[1, 2])))
    @test contains(tbl, "<table>")
    @test contains(tbl, "<th>name</th>")
    @test contains(tbl, "<td>b</td>")

    # Scalars, `nothing`, and multi-line values all have a representation.
    @test contains(repr("text/html", generic_html(42)), "42")
    @test generic_html(nothing) == ""
    # A matrix is a first-class grid shape, not the multi-line text fallback.
    @test contains(repr("text/html", generic_html([1 2; 3 4])), "<table>")
    # Values with no dedicated shape still take the multi-line `<pre>` fallback
    # — including arrays of three or more dimensions, which are out of scope.
    @test contains(repr("text/html", generic_html(zeros(2, 2, 2))), "<pre>")

    # Values are escaped — data must never reach the client as trusted HTML.
    escaped = String(to_response((danger="<script>x</script>",)).body)
    @test !contains(escaped, "<script>")
    @test contains(escaped, "&lt;script&gt;")

    # Existing behavior is untouched: Nodes, top-level strings, array
    # fragments, and OOB-swap Pairs all still pass straight through.
    @test _html_value(h.p("hi")) isa HTMXObjects.Node
    @test _html_value("<b>raw</b>") == "<b>raw</b>"
    @test String(to_response([h.p("a"), h.p("b")]).body) == "<p>a</p>\n<p>b</p>"
    @test contains(String(to_response(h.p("x") => "slot").body), "hx-swap-oob")
end

"""
End-to-end counterpart: a live `@get` returning a `NamedTuple` must answer an
HX request with the result itself — status 200 *and* the data — rather than
200 with an error article and an `X-HTMXO-Error-Id` header.
"""
@testitem "generic_html - live @get returning a NamedTuple" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    @htmx struct StructuredResultApp
        __page__(content) = h.html(h.body(content))
        @get summary() = (accepted=3, rejected=1)
    end
    route!(StructuredResultApp())
    port = free_port()
    serve(; port, async=true)
    try
        r = HTTP.get("http://127.0.0.1:$port/summary";
                     headers=["HX-Request" => "true"], status_exception=false)
        @test r.status == 200
        @test HTTP.header(r, "X-HTMXO-Error-Id", "") == ""
        body = String(r.body)
        @test contains(body, "<dl>")
        @test contains(body, "accepted")
        @test !contains(body, "Something went wrong")

        # Full-page navigation renders the same structure inside `__page__`,
        # not `show(::MIME"text/plain")` text.
        page = String(HTTP.get("http://127.0.0.1:$port/summary").body)
        @test contains(page, "<html><body><dl>")
        @test contains(page, "accepted")

        # `?plain` markdown mode is untouched.
        md = String(HTTP.get("http://127.0.0.1:$port/summary?plain=1").body)
        @test contains(md, "accepted = 3")
    finally
        terminate()
    end
end

"""
A route returning a `Matrix` must render as a grid. The generic normalizer
treats arrays element-wise, which for a 2-D array flattened the cells into
column-major order with the shape gone — a `Matrix{Float64}` result reached
the client as an unlabelled, mis-ordered run of numbers. Regression for the
semantic-app matrix snag.
"""
@testitem "generic_html - matrices render as grids, not flattened" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: generic_html, to_response, _html_value

    # The reported shape: a materialized numeric grid.
    body = String(to_response([1.0 2.0 3.0; 4.0 5.0 6.0]).body)
    @test contains(body, "<table>")
    # Row-major reading order, one `tr` per matrix row — the flattening bug
    # emitted 1.0, 4.0, 2.0, … instead.
    @test contains(body, "<tr><td>1.0</td><td>2.0</td><td>3.0</td></tr>")
    @test contains(body, "<tr><td>4.0</td><td>5.0</td><td>6.0</td></tr>")

    # Cell values are escaped, exactly like every other generic shape.
    escaped = String(to_response(["<script>x" "b"; "c" "d"]).body)
    @test !contains(escaped, "<script>")
    @test contains(escaped, "&lt;script&gt;")

    # A matrix holding renderable values keeps the element-wise fragment
    # behavior — this only adds rendering where there was none.
    @test String(to_response([h.p("a") h.p("b")]).body) == "<p>a</p>\n<p>b</p>"

    # Vectors are unchanged: still an element-wise fragment.
    @test String(to_response([1.0, 2.0]).body) == "<span>1.0</span>\n<span>2.0</span>"

    # Degenerate shapes have a representation rather than raising.
    @test contains(repr("text/html", generic_html(zeros(0, 0))), "<table>")
    @test contains(repr("text/html", generic_html(reshape([7.0], 1, 1))), "<td>7.0</td>")
end

"""
End-to-end counterpart: a live `@get` returning a `Matrix{Float64}` must
answer an HX request with the grid itself — status 200 *and* the data — not
200 with an error article and an `X-HTMXO-Error-Id` header, which is how the
`MethodError` from `repr("text/html", ::Float64)` surfaced to the reporter.
"""
@testitem "generic_html - live @get returning a Matrix" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    @htmx struct MatrixResultApp
        __page__(content) = h.html(h.body(content))
        @get prediction_grid() = [1.0 2.0; 3.0 4.0]
    end
    route!(MatrixResultApp())
    port = free_port()
    serve(; port, async=true)
    try
        r = HTTP.get("http://127.0.0.1:$port/prediction_grid";
                     headers=["HX-Request" => "true"], status_exception=false)
        @test r.status == 200
        @test HTTP.header(r, "X-HTMXO-Error-Id", "") == ""
        body = String(r.body)
        @test contains(body, "<tr><td>1.0</td><td>2.0</td></tr>")
        @test contains(body, "<tr><td>3.0</td><td>4.0</td></tr>")
        @test !contains(body, "Something went wrong")

        # Full-page navigation renders the same grid inside `__page__`.
        page = String(HTTP.get("http://127.0.0.1:$port/prediction_grid").body)
        @test contains(page, "<html><body><table>")

        # `?plain` markdown mode is untouched.
        md = String(HTTP.get("http://127.0.0.1:$port/prediction_grid?plain=1").body)
        @test !isempty(md)
    finally
        terminate()
    end
end

# --- Navigation and the semantic reflection graph ---------------------------

@testitem "navigation reports current node, ancestors and configurable descendants" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: navigation

    route!(NavRoot())
    nav = navigation(NavRoot())

    # The root is its own current node and has no ancestors.
    @test nav.current.path == "/"
    @test nav.current.name === :NavRoot
    @test isempty(nav.ancestors)

    # Descendants stop at `depth`, which is what makes the scope configurable
    # rather than "the whole tree, always".
    section = only(filter(child -> child.name === :section, nav.descendants))
    @test section.path == "/section"
    @test isempty(section.children)
    @test :leaf in [c.name for c in only(filter(
        child -> child.name === :section,
        navigation(NavRoot(); depth=2).descendants)).children]

    # Routes are reported per node and are mount-resolved, not root-relative.
    @test any(route -> route.verb === :POST && route.path == "/section/act", section.routes)
    @test any(route -> route.verb === :GET && route.path == "/", nav.current.routes)

    # A framework-supplied bundle is distinguishable from application nodes.
    @test only(filter(c -> c.name === :reflect, nav.descendants)).origin === :framework
    @test section.origin === :declared

    # Labels are derived, docs are not invented.
    @test section.label == "Section"
    @test nav.request.mode === :none
end

@testitem "navigation is threaded through page wrappers only when asked for" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path, headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    # `__page__(content; navigation=nothing)` receives it.
    route!(NavRoot())
    full = drive("/")
    @test full.status == 200
    @test contains(String(full.body), "NAV:/")
    @test contains(String(full.body), "root")

    # HTMX and markdown requests never apply a page wrapper, so chrome is
    # stripped exactly as before this feature existed.
    @test !contains(String(drive("/", ["HX-Request" => "true"]).body), "NAV:")
    @test !contains(String(drive("/", ["Accept" => "text/markdown"]).body), "NAV:")

    # A wrapper that never declared `navigation` is called with one argument.
    route!(NavPlainRoot())
    plain = drive("/")
    @test plain.status == 200
    @test contains(String(plain.body), "PLAIN-SHELL")
    @test contains(String(plain.body), "plainroot")

    # A slurping wrapper cannot error on an extra keyword, so it is passed.
    route!(NavSlurpRoot())
    slurp = drive("/")
    @test slurp.status == 200
    @test contains(String(slurp.body), "SLURP-GOT-NAV")
end

@testitem "recursively nested page wrappers each receive their own node" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path, headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    route!(NavChainRoot())

    # Both wrappers in the chain run, innermost first, and neither sees the
    # other's navigation: the outer shell reports the root, the inner reports
    # the child. A single record computed at the leaf would print the same path
    # twice, so the two distinct paths are the real assertion here.
    nested = drive("/child")
    @test nested.status == 200
    body = String(nested.body)
    @test contains(body, "OUTER:/")
    @test contains(body, "INNER:/child")
    @test contains(body, "child-body")
    @test !contains(body, "INNER:/\"") && !contains(body, "OUTER:/child")

    # The root's own request still nests exactly one wrapper.
    root_body = String(drive("/").body)
    @test contains(root_body, "OUTER:/")
    @test contains(root_body, "root-body")
    @test !contains(root_body, "INNER:")

    # A swap that cannot say where it came from still gets a bare fragment, and
    # markdown never carries chrome at all.
    @test !contains(String(drive("/child", ["HX-Request" => "true"]).body), "OUTER:")
    @test !contains(String(drive("/child", ["HX-Request" => "true"]).body), "INNER:")
    @test !contains(String(drive("/child", ["Accept" => "text/markdown"]).body), "OUTER:")
end

@testitem "a page wrapper declares how deep its threaded navigation goes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path) = begin
        req = HTTP.Request("GET", path, ["Host" => "x"], UInt8[])
        String(first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req).body)
    end

    # depth=2 on the child wrapper: descendants[1] is the grandchild and its
    # `children` carry the great-grandchild — unreachable at the default depth.
    route!(NavDepthRoot())
    body = drive("/child")
    @test contains(body, "DEPTH2:1:1")

    # The default is still one level: the grandchild's children are empty.
    route!(NavDepth1Root())
    @test contains(drive("/child"), "DEPTH1:1:0")

    # A non-Integer depth refuses loudly — a misspelled depth that silently
    # rendered one level is the failure mode the `?__chrome__=` override already
    # refuses to tolerate.
    route!(NavDepthBadRoot())
    @test_throws ArgumentError drive("/child")
end

@testitem "a partial swap carries the chrome below the swap target" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path, headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end
    swap(path, from) = String(drive(path, ["HX-Request" => "true",
                                           "HX-Current-URL" => from]).body)

    route!(SwapRoot())

    # A direct visit is unchanged: every level of the chain wraps, innermost
    # first. This is the reference the partial cases are measured against.
    direct = String(drive("/section/view/detail").body)
    @test contains(direct, "ROOT-CHROME") && contains(direct, "SECTION-CHROME") &&
          contains(direct, "VIEW-CHROME:v") && contains(direct, "detail-body")

    # THE FIX. Swapping from the section into one of its views: the root and
    # section shells are on screen already, so re-sending them would duplicate
    # chrome — but the view's own nav is NOT, and sending the bare fragment is
    # what left the user one level in with nothing further to click.
    from_section = swap("/section/view/detail", "http://host/section")
    @test contains(from_section, "VIEW-CHROME:v")
    @test !contains(from_section, "SECTION-CHROME")
    @test !contains(from_section, "ROOT-CHROME")
    @test contains(from_section, "detail-body")

    # Deeper in, the view's chrome is on screen too, so the swap is bare — the
    # endpoint the old behaviour got right, reached by the same rule.
    within_view = swap("/section/view/detail", "http://host/section/view")
    @test !contains(within_view, "CHROME")
    @test contains(within_view, "detail-body")

    # From the root, two levels are new and both are sent.
    from_root = swap("/section/view/detail", "http://host/")
    @test contains(from_root, "SECTION-CHROME") && contains(from_root, "VIEW-CHROME:v")
    @test !contains(from_root, "ROOT-CHROME")

    # Sibling switch under an indexed mount: same level, different mount prefix,
    # so the incoming item's chrome is new. A prefix comparison that stopped at
    # the level rather than the path would wrongly call this already-on-screen.
    sibling = swap("/section/item/b/detail", "http://host/section/item/a")
    @test contains(sibling, "VIEW-CHROME:b")
    @test !contains(sibling, "SECTION-CHROME")
    # …while staying inside one item is bare, and the key it reports is its own.
    @test !contains(swap("/section/item/a/detail", "http://host/section/item/a"), "CHROME")

    # `/section` must not be read as covering `/sectionless` — the comparison is
    # segment-wise, not `startswith`.
    sectionless = swap("/section/view/detail", "http://host/sectionless")
    @test contains(sectionless, "SECTION-CHROME") && !contains(sectionless, "ROOT-CHROME")
    @test !HTMXObjects._path_covers("/section", "/sectionless")
    @test HTMXObjects._path_covers("/section", "/section/view")
    @test HTMXObjects._path_covers("", "/anything")
    # An encoded segment is the same segment, whichever side carries the escape.
    @test HTMXObjects._path_covers("/item/a b", "/item/a%20b/detail")

    # No `HX-Current-URL` (a hand-rolled fetch) — position unknown, so bare.
    @test !contains(String(drive("/section/view/detail",
                                 ["HX-Request" => "true"]).body), "CHROME")

    # The root's own shell is a whole document, so it is never injected into a
    # swap — not even from a location this chain does not cover.
    @test !contains(swap("/section/view/detail", "http://host/elsewhere/deep"),
                    "ROOT-CHROME")

    # The explicit overrides, both directions.
    @test !contains(String(drive("/section/view/detail?__chrome__=none").body), "CHROME")
    forced = swap("/section/view/detail?__chrome__=full", "http://host/section/view")
    @test contains(forced, "ROOT-CHROME") && contains(forced, "SECTION-CHROME") &&
          contains(forced, "VIEW-CHROME:v")

    # A misspelled override is an error, not a silent fallback.
    @test drive("/section/view/detail?__chrome__=partial").status >= 400
end

# Back/Forward to an address htmx holds no `sessionStorage` snapshot of: htmx
# 2.0.8's `loadHistoryFromServer` GETs it with `HX-History-Restore-Request:
# true` (plus `HX-Request: true` under its default
# `historyRestoreAsHxRequest`), `HX-Current-URL` already naming that address,
# and swaps the answer into `<body>`. It is a page load, not a swap from inside
# the page: answered as a bare fragment, the page lost its whole `__page__`
# chrome on Back (snag history-restore-e9d56a74, RegionExplorer zoom links).
@testitem "a history restore is answered as the page at its address" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    using Logging
    import HTMXObjects: h
    drive(path, headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end
    restore_headers(path; hx) = vcat(hx ? ["HX-Request" => "true"] : Pair{String,String}[],
        ["HX-History-Restore-Request" => "true", "HX-Current-URL" => "http://host" * path])
    restore(path; hx=true) = drive(path, restore_headers(path; hx))

    # Every level of a nested chain, byte-identical to a direct visit, with or
    # without `HX-Request` — and the root's own route (a one-object chain).
    route!(SwapRoot())
    for path in ("/section/view/detail", "/")
        direct = String(drive(path).body)
        @test contains(direct, "ROOT-CHROME")
        for hx in (true, false)
            answer = restore(path; hx)
            @test answer.status == 200
            @test String(answer.body) == direct
        end
    end
    # The control: the same address as an ordinary swap from itself is bare.
    @test !contains(String(drive("/section/view/detail", ["HX-Request" => "true",
        "HX-Current-URL" => "http://host/section/view/detail"]).body), "CHROME")

    # Page wrappers that take navigation get their own node's, as on a direct visit.
    route!(NavChainRoot())
    @test String(restore("/child").body) == String(drive("/child").body)
    @test contains(String(restore("/child").body), "INNER:/child")

    # `htmx_or` answers the page too.
    or(headers) = String(htmx_or(() -> h.main("PAGE"), HTTP.Request("GET", "/", headers, UInt8[]),
                                 h.p("FRAGMENT")).body)
    @test contains(or(["HX-Request" => "true"]), "FRAGMENT")
    @test contains(or(restore_headers("/"; hx=true)), "PAGE")
    @test contains(or(restore_headers("/"; hx=false)), "PAGE")

    # A route error answers the error article inside the page's chrome, and
    # keeps 200 with its error id: htmx swaps only a 2xx/3xx restore, so an
    # error status would leave the previous page under the new address.
    # `:blocking` answers inline; under `:auto` the restore is a page load
    # like a direct browser visit (the shell, its region loading the route).
    @htmx struct RestoreErrorApp
        __page__(content) = h.div(h.nav("RESTORE-CHROME"), content)
        @get restore_boom() = error("restore fault")
        @get index() = "restore-home"
    end
    quiet(f) = with_logger(f, NullLogger())
    route!(RestoreErrorApp())
    deferred = String(quiet(() -> restore("/restore_boom")).body)
    @test contains(deferred, "RESTORE-CHROME") && contains(deferred, "data-htmxo-operation-load")
    route!(RestoreErrorApp(); operation_policy=OperationPolicy(:blocking))
    for hx in (true, false)
        failed = quiet(() -> restore("/restore_boom"; hx))
        @test failed.status == 200
        @test !isempty(HTTP.header(failed, "X-HTMXO-Error-Id", ""))
        @test contains(String(failed.body), "RESTORE-CHROME")
        @test contains(String(failed.body), "aria-invalid=\"true\"")
    end
    # The controls: a swap's error is bare, a direct visit's keeps its status.
    swap_failed = quiet(() -> drive("/restore_boom", ["HX-Request" => "true",
        "HX-Current-URL" => "http://host/"]))
    @test swap_failed.status == 200 && !contains(String(swap_failed.body), "RESTORE-CHROME")
    @test quiet(() -> drive("/restore_boom")).status == 500

    # The runtime ledger counts it as a page load.
    kind(headers) = HTMXObjects._runtime_request_kind(HTTP.Request("GET", "/", headers, UInt8[]))
    @test kind(restore_headers("/"; hx=true)) === :page
    @test kind(["HX-Request" => "true"]) === :htmx
end

@testitem "the semantic graph carries containment, dependency and route edges" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    graph = semantic_descriptor(NavRoot).graph

    # Containment: mount edges, with paths from the registrar's own pair.
    @test graph.path == "/"
    section = only(filter(child -> child.name === :section, graph.children))
    leaf = only(filter(child -> child.name === :leaf, section.children))
    @test section.path == "/section"
    @test leaf.path == "/section/leaf"

    # Routes belong to the node that declares them, at their mounted path.
    @test any(route -> route.verb === :GET && route.path == "/section/leaf", leaf.routes)
    @test any(route -> route.verb === :POST && route.path == "/section/act", section.routes)

    # A declared computation dependency — the edge a route table cannot show.
    doubled = only(filter(p -> p.name === :doubled, leaf.properties))
    @test :value in doubled.dependencies

    # Human labels and docs, carried not invented.
    @test leaf.label == "Leaf"
    @test only(filter(p -> p.name === :value, leaf.properties)).description ==
          "The number this leaf reports."

    # Every node has the same shape, root included.
    for node in (graph, section, leaf)
        @test haskey(node, :properties) && haskey(node, :children) &&
              haskey(node, :routes) && haskey(node, :resources) &&
              haskey(node, :selection) && haskey(node, :indexed)
    end

    # The flat transport view is unchanged by any of this.
    reflected = only(filter(route -> route.name === :act, HTMXObjects.reflect(NavRoot)))
    @test keys(reflected) == (:verb, :path, :name, :doc, :params)
end

@testitem "ReflectionRoutes serves a human-readable graph without disturbing /schema" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path, headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    route!(NavRoot())

    # Human-readable: structure and semantics, not a route dump.
    reflect_response = drive("/reflect")
    @test reflect_response.status == 200
    body = String(reflect_response.body)
    @test contains(body, "Leaf")               # node label
    @test contains(body, "/section/leaf")      # mount-resolved path
    @test contains(body, "doubled")            # a property, not a route
    @test contains(body, "The number this leaf reports.")

    # Same graph as JSON for tooling.
    graph_response = drive("/reflect/graph")
    @test graph_response.status == 200
    @test contains(String(graph_response.body), "\"children\"")

    # /schema keeps serving a route index, not the semantic graph.
    schema_response = drive("/schema")
    @test schema_response.status == 200
    schema_body = String(schema_response.body)
    @test contains(schema_body, "\"verb\"")
    @test contains(schema_body, "\"params\"")
    @test !contains(schema_body, "\"children\"")
end

@testitem "openapi() renders routes, docs, params, and bodies" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    doc = openapi(OpenAPIWidgets; title="Widgets", version="2.0.0")
    @test doc.openapi == "3.1.0"
    @test doc.info == (title="Widgets", version="2.0.0")
    @test !haskey(doc, :servers)
    # Every HTTP route is present; the `@ws` route has no OpenAPI operation.
    @test sort!(collect(keys(doc.paths))) ==
        ["/search", "/status", "/widget", "/widget/{id}", "/widgets"]
    @test !any(contains(string(path), "live") for path in keys(doc.paths))

    list_op = doc.paths["/widgets"]["get"]
    @test list_op.operationId == "widgets"
    @test list_op.summary == "List all widgets."
    token = only(filter(p -> p.name == "token", list_op.parameters))
    @test (token.in, token.required, token.schema) ==
        ("query", false, (type="string", default="anon"))

    # `widget` names two operations on two paths: each takes its path's id,
    # since OpenAPI requires operationIds to be unique in the document.
    get_op = doc.paths["/widget/{id}"]["get"]
    @test get_op.operationId == "widget_id"
    @test get_op.summary == "Fetch one widget."
    # The body is just the summary once `# Arguments` is stripped — omitted.
    @test !haskey(get_op, :description)
    id_param = only(filter(p -> p.name == "id", get_op.parameters))
    @test (id_param.in, id_param.required) == ("path", true)
    @test id_param.schema == (type="integer", description="the widget id")

    post_op = doc.paths["/widget"]["post"]
    @test post_op.operationId == "widget"
    @test post_op.summary == "Create a widget."
    # POST params ride the form body, not the query string.
    @test !haskey(post_op, :parameters)
    form_schema = post_op.requestBody.content["application/x-www-form-urlencoded"].schema
    @test form_schema.properties["name"] == (type="string", default="w")
    @test form_schema.properties["token"] == (type="string", default="anon")

    # One path, two same-named routes: the operationIds disambiguate by method.
    @test doc.paths["/status"]["get"].operationId == "status_get"
    @test doc.paths["/status"]["post"].operationId == "status_post"
    @test doc.paths["/status"]["post"].requestBody.content[
        "application/x-www-form-urlencoded"].schema.properties["level"] ==
        (type="integer", default=1)

    search_op = doc.paths["/search"]["get"]
    @test !haskey(search_op, :summary)
    by_name = Dict(p.name => p for p in search_op.parameters)
    @test by_name["limit"].schema == (type="integer", default=10)
    @test by_name["exact"].schema == (type="boolean", default=false)
    @test by_name["score"].schema == (type="number", default=0.0)
    @test by_name["q"].schema == (type="string", default="")

    # Title falls back to the app type; servers appear only when given.
    @test openapi(OpenAPIWidgets).info.title == string(OpenAPIWidgets)
    served = openapi(OpenAPIWidgets; servers=["https://api.example.com"])
    @test served.servers == [(url="https://api.example.com",)]

    # Across mounts, every mount's `index` and any other shared name take their
    # path's id; a unique name keeps its own.
    mounted = openapi(OpenAPIRoot)
    ids = [op.operationId for ops in values(mounted.paths) for op in values(ops)]
    @test allunique(ids)
    @test mounted.paths["/openapi"]["get"].operationId == "openapi"
    @test mounted.paths["/docs"]["get"].operationId == "docs"
    @test mounted.paths["/api/widgets"]["get"].operationId == "widgets"
    @test mounted.paths["/api/status"]["post"].operationId == "api_status_post"
    @test HTMXObjects._openapi_path_id("/") == "index"
    @test HTMXObjects._openapi_path_id("/ap3/stunden/{kenn}") == "ap3_stunden_kenn"
end

@testitem "OpenAPIRoutes serves the OpenAPI document as JSON" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    drive(path, headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    route!(OpenAPIRoot())

    response = drive("/openapi")
    @test response.status == 200
    @test contains(HTTP.header(response, "Content-Type"), "application/json")
    body = String(response.body)
    @test contains(body, "\"openapi\":\"3.1.0\"")
    @test contains(body, "\"title\":\"Widgets\"")
    @test contains(body, "\"operationId\":\"api_widget\"")
    @test contains(body, "/widget/{id}")
    @test contains(body, "requestBody")

    # Sibling routes under the same root are undisturbed.
    widgets_response = drive("/api/widgets")
    @test widgets_response.status == 200
    @test contains(String(widgets_response.body), "all")
end

@testitem "SwaggerRoutes serves a pinned viewer against the OpenAPI document" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    drive(path, headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    route!(OpenAPIRoot())

    response = drive("/docs")
    @test response.status == 200
    @test contains(HTTP.header(response, "Content-Type"), "text/html")
    body = String(response.body)
    # A standalone viewer page — no page shell wrapped around it.
    @test startswith(body, "<!DOCTYPE html>")
    @test contains(body, "<title>Widgets docs</title>")
    # Assets come from the `swagger-ui-dist` browser package; the
    # `swagger-ui` module package 404s at these paths (blank viewer).
    @test contains(body, "https://cdn.jsdelivr.net/npm/swagger-ui-dist@5.7.2/swagger-ui-bundle.js")
    @test contains(body, "https://cdn.jsdelivr.net/npm/swagger-ui-dist@5.7.2/swagger-ui.css")
    @test !contains(body, "/swagger-ui@")
    @test contains(body, "SwaggerUIBundle")
    # `cdn_base` re-points both assets at a mirror with the same layout.
    mirrored = HTMXObjects._swagger_html(; title="t", spec_url="/openapi",
        swagger_version="5.7.2", cdn_base="https://mirror.example/npm/")
    @test contains(mirrored, "\"https://mirror.example/npm/swagger-ui-dist@5.7.2/swagger-ui-bundle.js\"")
    @test contains(mirrored, "\"https://mirror.example/npm/swagger-ui-dist@5.7.2/swagger-ui.css\"")
    # Initialized against the companion document route.
    @test contains(body, "\"/openapi\"")

    # Sane out-of-the-box mount: standard spec address, pinned release.
    @test SwaggerRoutes().spec_url == "/openapi"
    @test SwaggerRoutes().swagger_version == "5.7.2"
end

@testitem "serve answers /docs, WebSocket and static-file routes" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    using Logging

    @htmx struct ServeDocsChild
        @get index() = h.h1("fixture docs page")
    end
    @htmx struct ServeApp
        @include docs = ServeDocsChild()
        @ws echo(; suffix::String="") = for msg in __ws__
            HTTP.WebSockets.send(__ws__, String(msg) * suffix)
        end
    end
    route!(ServeApp())
    dir = mktempdir()
    write(joinpath(dir, "site.css"), "body{}")
    mkpath(joinpath(dir, "sub"))
    write(joinpath(dir, "sub", "index.html"), "<p>index</p>")
    staticfiles(dir, "serve-static")
    dynamicfiles(dir, "/serve-dynamic")

    port = free_port()
    base = "http://127.0.0.1:$port"
    logger = TestLogger()
    with_logger(logger) do
        # `docs` only configured Oxygen: warned about and ignored.
        serve(; port, async=true, docs=false)
    end
    try
        # Nothing sits in front of the router, so a `/docs` mount answers.
        r = HTTP.get("$base/docs"; retry=false, readtimeout=20)
        @test r.status == 200
        @test contains(String(r.body), "fixture docs page")

        r = HTTP.get("$base/serve-static/site.css"; retry=false, readtimeout=20)
        @test String(r.body) == "body{}"
        @test HTTP.header(r, "Content-Type") == "text/css; charset=utf-8"
        r = HTTP.get("$base/serve-static/sub"; retry=false, readtimeout=20)
        @test String(r.body) == "<p>index</p>"
        write(joinpath(dir, "site.css"), "body{color:red}")
        r = HTTP.get("$base/serve-dynamic/site.css"; retry=false, readtimeout=20)
        @test String(r.body) == "body{color:red}"
        r = HTTP.get("$base/serve-static/site.css"; retry=false, readtimeout=20)
        @test String(r.body) == "body{}"

        # A plain GET on a WebSocket route is told to upgrade (and must not
        # hang the client: HTTP 1.x never chunks a response carrying `Upgrade`).
        r = HTTP.get("$base/echo"; retry=false, readtimeout=20, status_exception=false)
        @test r.status == 426
        received = String[]
        HTTP.WebSockets.open("ws://127.0.0.1:$port/echo?suffix=!") do ws
            HTTP.WebSockets.send(ws, "ping")
            push!(received, String(HTTP.WebSockets.receive(ws)))
        end
        @test received == ["ping!"]
        # The server keeps serving after the upgraded connection closes.
        @test HTTP.get("$base/docs"; retry=false, readtimeout=20).status == 200
    finally
        terminate()
    end
    @test HTMXObjects._SERVER[] === nothing
    # The runtime ledger records the finished session as an upgrade, not as a
    # failed request.
    @test any(r -> r.kind === :websocket && startswith(r.target, "/echo") &&
                   r.status == 101 && isempty(r.error),
              runtime_snapshot().history)
    messages = [string(l.message) for l in logger.logs]
    @test any(m -> contains(m, "Ignoring `serve` keyword(s) docs"), messages)
    @test any(m -> occursin(r"127\.0\.0\.1:\d+ - \"GET /docs HTTP/1\.1\" 200 ", m), messages)
    @test any(m -> occursin(r"\"GET /echo\?suffix=! HTTP/1\.1\" 101 ", m), messages)
end

@testitem "serve check_origin validates the original WebSocket upgrade request" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server, :ws] begin
    using Sockets

    @htmx struct OriginPolicyApp
        @ws echo() = for msg in __ws__
            HTTP.WebSockets.send(__ws__, msg)
        end
    end
    route!(OriginPolicyApp())
    port = free_port()
    serve(; port, async=true, access_log=nothing,
        check_origin=(request, origin) ->
            origin == "https://app.example.com" &&
            HTTP.header(request, "Host") == "app.example.com")

    # A raw handshake preserves the public Host while connecting to loopback,
    # just as a TLS-terminating proxy does. Read only the response head: a 101
    # deliberately keeps the connection open until the client closes it.
    function handshake(; origin=nothing, host="app.example.com")
        socket = connect(ip"127.0.0.1", port)
        try
            headers = [
                "GET /echo HTTP/1.1",
                "Host: $host",
                "Connection: Upgrade",
                "Upgrade: websocket",
                "Sec-WebSocket-Version: 13",
                "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
            ]
            origin === nothing || push!(headers, "Origin: $origin")
            write(socket, join(headers, "\r\n") * "\r\n\r\n")
            return first(split(String(readuntil(socket, "\r\n\r\n")), "\r\n"))
        finally
            close(socket)
        end
    end

    try
        @test startswith(handshake(origin="https://app.example.com"), "HTTP/1.1 101")
        @test startswith(handshake(origin="https://other.example.com"), "HTTP/1.1 403")
        @test startswith(handshake(origin="http://app.example.com"), "HTTP/1.1 403")
        @test startswith(handshake(origin="https://app.example.com", host="other.example.com"), "HTTP/1.1 403")
        @test startswith(handshake(), "HTTP/1.1 403")
    finally
        terminate()
    end

    # HTTP.jl 2's default compares Origin with the backend's plain TCP
    # scheme. The custom policy above is what permits the public HTTPS origin.
    if pkgversion(HTTP) >= v"2"
        port = free_port()
        serve(; port, async=true, access_log=nothing)
        try
            @test startswith(handshake(origin="https://app.example.com"), "HTTP/1.1 403")
        finally
            terminate()
        end
    end
end

@testitem "application architecture composes declarations, routes, contributions and observations" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    ARCHITECTURE_COMPUTES[] = 0

    base = DynamicObjects.declaration_graph(ArchitectureRoot)
    external_id = "fixture:domain:posterior-summary"
    contribution = (
        namespace="fixture-domain",
        nodes=[(
            id=external_id,
            kind=:domain,
            label="Posterior summary domain descriptor — full unabridged label",
            metadata=(
                documentation="A generic external contribution used by the fixture.",
                full_code="describe(root) = posterior_summary(root)",
            ),
        )],
        edges=[(
            id="fixture:edge:root-describes-posterior-summary",
            kind=:describes,
            from=base.root,
            to=external_id,
            metadata=(; role=:domain_descriptor),
        )],
    )

    descriptor = application_descriptor(ArchitectureRoot;
                                        contributions=(contribution,))
    @test ARCHITECTURE_COMPUTES[] == 0
    @test descriptor.schema == "htmxobjects.application-descriptor/v1"
    @test descriptor.declaration_schema == "dynamicobjects.declaration-graph/v1"
    @test descriptor == application_descriptor(ArchitectureRoot;
                                               contributions=(contribution,))

    node_ids = [node.id for node in descriptor.nodes]
    edge_ids = [edge.id for edge in descriptor.edges]
    @test length(node_ids) == length(unique(node_ids))
    @test length(edge_ids) == length(unique(edge_ids))
    @test isempty(intersect(Set(node_ids), Set(edge_ids)))
    @test all(edge -> edge.from in node_ids && edge.to in node_ids,
              descriptor.edges)

    node_kinds = Set(node.kind for node in descriptor.nodes)
    edge_kinds = Set(edge.kind for edge in descriptor.edges)
    @test all(kind -> kind in node_kinds,
              (:type, :property, :mount, :route, :artifact, :domain))
    @test all(kind -> kind in edge_kinds,
              (:contains, :depends_on, :describes, :mounts, :serves,
               :reads, :produces))

    external = only(filter(node -> node.id == external_id, descriptor.nodes))
    @test external.fragment == "fixture-domain"
    @test external.label ==
          "Posterior summary domain descriptor — full unabridged label"

    summary_id = DynamicObjects.declaration_node_id(
        base, ArchitectureRoot, :summary)
    summary = only(filter(node -> node.id == summary_id, descriptor.nodes))
    @test summary.metadata.name === :summary
    @test contains(string(summary.metadata.source), "ARCHITECTURE_COMPUTES")

    artifact = only(filter(node -> node.kind === :artifact, descriptor.nodes))
    @test artifact.metadata.name === :artifact
    @test any(edge -> edge.kind === :produces && edge.to == artifact.id,
              descriptor.edges)
    artifact_route = only(filter(node -> node.kind === :route &&
                                          node.metadata.name === :artifact,
                                 descriptor.nodes))
    @test any(edge -> edge.kind === :reads && edge.from == artifact_route.id,
              descriptor.edges)

    overlay = application_observations(ARCHITECTURE_TARGET, descriptor)
    @test ARCHITECTURE_COMPUTES[] == 0
    @test overlay.schema == "htmxobjects.application-observations/v1"
    @test overlay.graph == descriptor.root
    @test any(record -> record.node == summary_id, overlay.observations)

    route_html = repr("text/html", application_explorer_view(
        descriptor; selected=artifact_route.id, base="/architecture"))
    expected_deep_link = query_url("/architecture";
                                   selected=artifact_route.id) *
                         "#architecture-inspector"
    @test contains(route_html, expected_deep_link)
    @test contains(route_html, "aria-current=\"true\"")
    @test contains(route_html, "Map, Inspector, Reference")
    @test contains(route_html, "role=\"search\"")
    @test contains(route_html, artifact_route.label)
    @test !contains(route_html, "style=\"")

    external_html = repr("text/html", application_explorer_view(
        descriptor; selected=external_id, query="posterior",
        overlay, base="/architecture", live=true))
    @test contains(external_html, external.label)
    @test contains(external_html, "describe(root) = posterior_summary(root)")
    @test contains(external_html, "q=posterior")

    drive(path) = begin
        req = HTTP.Request("GET", path, Pair{String,String}[], UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end
    route!(ArchitectureExplorerHost())

    page = drive("/architecture")
    @test page.status == 200
    @test contains(String(page.body), "Application architecture")
    descriptor_response = drive("/architecture/descriptor")
    @test descriptor_response.status == 200
    @test contains(String(descriptor_response.body),
                   "\"schema\":\"htmxobjects.application-descriptor/v1\"")
    observation_response = drive("/architecture/observations")
    @test observation_response.status == 200
    @test contains(String(observation_response.body),
                   "\"schema\":\"htmxobjects.application-observations/v1\"")
    live_page = drive(query_url("/architecture"; selected=summary_id, live=true))
    @test live_page.status == 200
    @test contains(String(live_page.body), "Live observation")
    @test ARCHITECTURE_COMPUTES[] == 0
end

@testitem "Resource mounts a Base-shaped collection surface" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(verb, path, body="") = begin
        req = HTTP.Request(verb, path, ["Content-Type" => "application/x-www-form-urlencoded"],
                           Vector{UInt8}(body))
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    _reset_note_store!()
    route!(ResourceApp())

    # The collection half registers at the URL the `:index` collapse rule
    # dictates, for both verbs, with no second routing scheme.
    paths = [(route.verb, route.path) for route in HTMXObjects.reflect(ResourceApp)]
    @test (:GET, "/note") in paths
    @test (:POST, "/note") in paths

    @test drive("GET", "/note").status == 200

    # Create goes through the policy's key derivation and lands in the store the
    # mount was handed — asserted on `NOTE_STORE`, not on a root instance: the
    # default root scope rebuilds the root per request, so no root instance is
    # the one the handler ran against.
    @test drive("POST", "/note", "title=B&body=second").status == 200
    @test haskey(NOTE_STORE, "B")
    @test NOTE_STORE["B"].body == "second"
end

@testitem "Resource never forces its collection during construction or registration" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: resource_descriptor

    # `InertCollection` supports none of `keys`/`haskey`/`getindex`. Building the
    # app and registering its routes must not touch it — several real mounts are
    # backed by an unresolved stub, and describing a route surface is not a
    # reason to make one exist.
    _reset_note_store!()
    app = ResourceApp()
    route!(app)
    @test_throws MethodError keys(InertCollection())

    # Reflection probes rather than forces: it reports `nothing` for the facts a
    # non-store cannot answer, instead of throwing or inventing them.
    descriptor = resource_descriptor(app.stub)
    @test descriptor.inspectable === false
    @test descriptor.count === nothing
    @test descriptor.key_type === nothing
    @test descriptor.input === NoteDraft
    # `fields` carries the type alongside the name — a form builder needs both.
    @test (name=:title, type=String) in descriptor.fields

    # The same descriptor over a real store does answer.
    live = resource_descriptor(app.note)
    @test live.inspectable === true
    @test live.count == 1
    @test live.key_type === String

    # The stub-backed mount still registers its collection surface.
    paths = [(route.verb, route.path) for route in HTMXObjects.reflect(ResourceApp)]
    @test (:GET, "/stub") in paths
    @test (:POST, "/stub") in paths
end

@testitem "Resource item routes register for a call-form indexed mount" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    _reset_note_store!()
    route!(ResourceApp())
    paths = [(route.verb, route.path) for route in HTMXObjects.reflect(ResourceApp)]
    for verb in (:GET, :PUT, :PATCH, :DELETE)
        @test (verb, "/note/{key}") in paths
    end

    drive(verb, path, body="") = begin
        req = HTTP.Request(verb, path, ["Content-Type" => "application/x-www-form-urlencoded"],
                           Vector{UInt8}(body))
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    # The item half addresses the same store the collection half writes to.
    @test drive("GET", "/note/a").status == 200
    @test drive("PATCH", "/note/a", "body=edited").status == 200
    @test NOTE_STORE["a"].body == "edited"
    @test NOTE_STORE["a"].title == "A"      # PATCH merges, it does not replace.
    @test drive("DELETE", "/note/a").status == 200
    @test !haskey(NOTE_STORE, "a")
    @test drive("GET", "/note/a").status == 404
end

@testitem "a callable page-wrapper VALUE receives navigation" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path) = begin
        req = HTTP.Request("GET", path, Pair{String,String}[], UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    # `__page__ = MockPage(...)` declares no signature of its own — the value is
    # what takes `navigation`. Reading the empty property signature as a refusal
    # is what previously rendered a literal `nothing` in place of the chrome.
    route!(ValuePageRoot())
    body = String(drive("/").body)
    @test contains(body, "shell|")
    @test contains(body, "value-root")
    # Navigation actually arrived, and carries this node's descendants.
    @test contains(body, "nav=section")
    @test !contains(body, "nav=none")
    @test !contains(body, "nothing")

    # A callable value that does NOT accept the keyword is still called without
    # it, rather than throwing on every full-page response.
    route!(BluntPageRoot())
    blunt = String(drive("/").body)
    @test contains(blunt, "blunt|")
    @test contains(blunt, "blunt-root")
end

@testitem "an indexed @include registers its child's routes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    # `@include mount(idx) = Child(idx)` is a short-form function definition, so
    # the parser wraps its body in a block. Missing that unwrap made every
    # indexed mount invisible to route registration — silently: the struct
    # compiled, and only the child's routes went missing.
    paths = [(route.verb, route.path) for route in HTMXObjects.reflect(IndexedMountRoot)]
    @test (:GET, "/") in paths
    @test (:GET, "/item/{key}") in paths
    @test (:GET, "/item/{key}/extra") in paths

    route!(IndexedMountRoot())
    req = HTTP.Request("GET", "/item/abc", Pair{String,String}[], UInt8[])
    response = first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    @test response.status == 200
    @test contains(String(response.body), "abc")
end

@testitem "route walking compiles one child-type lookup for every property name" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Route walking asks `_child_struct_type` for the mounted type behind every
    # property that is not a route. Keyed on `Val{name}`, that lookup compiled
    # once per property name in every fresh process: 317 times for the
    # KnowledgeBase's routes (snag htmxobjects-chil-c0ea405d).
    import DynamicObjects
    roots = [TestApp, IndexApp, ParamApp, MountRootApp, AppDataApp, SemanticApp,
             NavRoot, ArchitectureRoot, ResourceApp, IndexedMountRoot,
             SingleRouteIncludeRoot, DomainRoot, EditorMountRoot, OpenAPIRoot]
    verbs = keys(HTMXObjects._http_verbs)
    asked = Set{Symbol}()
    for T in roots, (name, info) in DynamicObjects.meta(T)
        DynamicObjects.isfixed(info) || any(in(verbs), info.macros) ||
            push!(asked, name)
    end
    for T in roots
        HTMXObjects._walk_route_meta(T, (_...) -> nothing, (_...) -> nothing)
    end
    # Control: the walk asked about many distinct names, so a per-name
    # specialization would show here as one compiled method per name.
    @test length(asked) >= 10
    # What remains are argument-type widenings (`Any`, `Type`, `DataType`, and
    # `UnionAll` for a parametric root), none of them per name or per routed
    # type: the suite routes dozens of types before this item runs.
    compiled = [mi.specTypes for m in methods(HTMXObjects._child_struct_type)
                for mi in Base.specializations(m)]
    @test all(sig -> sig.parameters[end] === Symbol, compiled)
    @test length(compiled) <= 4

    # The lookup still finds a mounted child and nothing behind a plain value.
    @test HTMXObjects._child_struct_type(IndexedMountRoot, :item) === IndexedMountChild
    @test HTMXObjects._child_struct_type(IndexedMountRoot, :index) === nothing
end

@testitem "an indexed @include declaring one route is a sub-router, not a mount" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    # The short-form unwrap reads a one-statement block as the parser's
    # wrapping. That is right for `@include item(key) = Child(key)` and wrong
    # for a sub-router whose whole body is one route: unwrapping left a bare
    # `@delete` macrocall as the rhs, which is neither `:block` nor `:call`, so
    # the `@include` reached real macro expansion and Julia reported
    # `UndefVarError: @delete not defined`. The verbs are `@htmx`-consumed
    # markers, never exported macros, so that error named a symbol that is not
    # meant to survive the transform — the export contract was never the fault.
    paths = [(route.verb, route.path) for route in HTMXObjects.reflect(SingleRouteIncludeRoot)]
    @test (:GET, "/") in paths
    @test (:GET, "/flags") in paths
    @test (:DELETE, "/flags/{id}") in paths

    route!(SingleRouteIncludeRoot())
    req = HTTP.Request("DELETE", "/flags/abc", Pair{String,String}[], UInt8[])
    response = first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    @test response.status == 200
    @test contains(String(response.body), "deleted abc")
end

@testitem "an indexed mount selects the domain candidate, not its label" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path) = begin
        req = HTTP.Request("GET", path, Pair{String,String}[], UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    route!(DomainRoot())

    # A declared object domain: the segment matches a candidate's serialized
    # identity, and the CANDIDATE ITSELF reaches the child — `payload` is only
    # reachable from the node, never from the string.
    response = drive("/dataset/synthetic_depot")
    @test response.status == 200
    body = String(response.body)
    @test contains(body, "node=synthetic_depot")
    @test contains(body, "payload=depot")

    @test contains(String(drive("/dataset/real_survey").body), "payload=survey")

    # An inferred enum domain needs no declaration, and the child receives the
    # enum instance rather than a parsed name.
    stage = String(drive("/compilation/review").body)
    @test contains(stage, "stage=review")
    @test contains(stage, "SelStage")

    # A value outside a closed domain is rejected, not parsed into existence,
    # and the rejection is the caller's fault: a 400 naming the admissible keys.
    rejected = drive("/dataset/no_such_node")
    @test rejected.status == 400
    @test contains(String(rejected.body),
                   "allowed values: &quot;synthetic_depot&quot;, &quot;real_survey&quot;")
    @test drive("/compilation/no_such_stage").status == 400

    # A scalar mount with no domain keeps the ordinary parse path.
    @test contains(String(drive("/chains/3").body), "stage=3")
end

@testitem "semantic cards project across HTML HXML Markdown and text" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    card = SemanticCard(
        "Rich model",
        SemanticFields(family="survival", execution_source="cohort"),
        SemanticCode(:stan, "response <~> alpha + beta"),
        SemanticStatus(:available; detail="Sampling ready"),
    )

    @test semantic_card(card) === card

    html = repr("text/html", card)
    @test startswith(html,
        "<article class=\"htmxo-semantic-card-body\"><header><strong>Rich model</strong></header>")
    @test contains(html, "<dt>family</dt><dd>survival</dd>")
    @test contains(html, "<dt>execution_source</dt><dd>cohort</dd>")
    @test contains(html,
        "<pre><code class=\"language-stan\">response &lt;~&gt; alpha + beta</code></pre>")
    @test contains(html, "✓\u00a0available")
    @test contains(html, "Sampling ready")

    markdown = repr("text/markdown", card)
    @test startswith(markdown, "### Rich model\n\n")
    @test contains(markdown, "- **family:** survival")
    @test contains(markdown, "```stan\nresponse <~> alpha + beta\n```")
    @test contains(markdown, "✓ **available** — Sampling ready")

    hxml = repr("application/vnd.hyperview+xml", card)
    @test startswith(hxml,
        "<view style=\"article htmxo-semantic-card-body\">")
    @test contains(hxml, "Rich model")
    @test contains(hxml, "response &lt;~&gt; alpha + beta")
    @test contains(hxml, "Sampling ready")

    plain = repr("text/plain", card)
    @test startswith(plain, "Rich model\n\n")
    @test contains(plain, "family: survival")
    @test contains(plain, "response <~> alpha + beta")
    @test contains(plain, "[available] Sampling ready")
end

@testitem "every semantic element projects into all four formats" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    elements = Any[
        SemanticProse("**bold**"),
        SemanticFields(; a=1),
        SemanticTable((x=[1, 2], y=["a", "b"])),
        SemanticPlot("PLOTLAYER"),
        SemanticMetric("AUC", 12.5; unit="ng·h/mL"),
        SemanticStatus(:ok),
        SemanticUnavailable("no draws at this level"),
        SemanticLink("home", "/"),
        SemanticAction("run", "/run"),
        SemanticArtifact("f.csv", "text/csv"; target="/dl"),
        SemanticCode(:julia, "x = 1"),
        SemanticSection("S", SemanticMetric("a", 1)),
        SemanticCard("C", SemanticMetric("a", 1)),
        SemanticGroup(SemanticMetric("a", 1)),
        SemanticDisclosure("more", SemanticMetric("a", 1)),
        SemanticAlternatives("default", "alt" => "other"),
    ]
    @test length(elements) == 16
    @test all(e -> e isa SemanticNode, elements)

    for element in elements,
        mime in ("text/html", "application/vnd.hyperview+xml",
                 "text/markdown", "text/plain")
        projection = repr(mime, element)
        @test !isempty(projection)
        # A missing method would fall back to the struct repr.
        @test !contains(projection, "Semantic" * "Node")
    end
end

@testitem "semantic markdown is a peer projection, not a translation of the HTML" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # A metric keeps its unit and a status its state, instead of being recovered
    # from a `<span class="badge">`.
    @test repr("text/markdown", SemanticMetric("AUC", 12.5; unit="ng·h/mL")) ==
        "**AUC:** 12.5 ng·h/mL"
    @test repr("text/plain", SemanticMetric("AUC", 12.5; unit="ng·h/mL")) ==
        "AUC: 12.5 ng·h/mL"
    @test repr("text/markdown", SemanticMetric("n", 3)) == "**n:** 3"
    @test repr("text/markdown", SemanticLink("home", "/x")) == "[home](/x)"
    @test repr("text/markdown", SemanticStatus(:fail; detail="boom")) ==
        "✗ **fail** — boom"

    # A declined computation is NOT a state, so it keeps its own element. The
    # marker survives into every peer: without it the text formats would be
    # byte-identical to a `SemanticProse` of the same string, which is exactly
    # the meaning-burial the vocabulary exists to prevent.
    declined = SemanticUnavailable("no draws at this level")
    @test repr("text/markdown", declined) ==
        "∅ **unavailable** — no draws at this level"
    @test repr("text/plain", declined) == "[unavailable] no draws at this level"
    @test repr("text/markdown", declined) !=
        repr("text/markdown", SemanticProse("no draws at this level"))
    # It is a BLOCK that replaces content, not an inline annotation, and it
    # carries a framework-owned class an app can style without a call-site hook.
    @test contains(repr("text/html", declined), "<p")
    @test contains(repr("text/html", declined), "htmxo-semantic-unavailable")
    @test contains(repr("text/html", declined), "no draws at this level")
    # No status is asserted anywhere — that is the whole point of the element.
    @test !contains(repr("text/html", declined), "data-status")
    # An empty reason emits no dangling separator, matching the status detail.
    @test repr("text/markdown", SemanticUnavailable("")) == "∅ **unavailable**"
    @test repr("text/plain", SemanticUnavailable("")) == "[unavailable]"

    # An action degrades to a plain link: no other format can express an
    # in-place swap, and the target is the honest remainder of the meaning.
    action = SemanticAction("run", "/r")
    @test repr("text/markdown", action) == "[run](/r)"
    @test !contains(repr("text/markdown", action), "hx-get")
    @test contains(repr("text/html", action), "hx-get")

    # Prose is Markdown at the source; only the HTML peer renders it, and that
    # rendering escapes inline markup.
    @test repr("text/markdown", SemanticProse("**b**")) == "**b**"
    @test contains(repr("text/html", SemanticProse("**b**")), "<strong>b</strong>")
    @test contains(repr("text/html", SemanticProse("<script>alert(1)</script>")),
        "&lt;script&gt;")
    @test !contains(repr("text/html", SemanticProse("<script>alert(1)</script>")),
        "<script>")
    # HXML has no place for rendered HTML, so prose projects as plain text.
    @test !contains(repr("application/vnd.hyperview+xml", SemanticProse("**b**")),
        "<strong>")

    # An artifact with no target addresses itself by name.
    @test contains(repr("text/markdown",
        SemanticArtifact("f.csv", "text/csv"; target="/dl")), "(/dl)")
    @test contains(repr("text/markdown", SemanticArtifact("f.csv", "text/csv")),
        "(f.csv)")
    @test contains(repr("text/markdown", SemanticArtifact("f.csv", "text/csv")),
        "(CSV)")

    # A plot owns no markup — every format is its layer's own projection.
    @test repr("text/markdown", SemanticPlot("LAYER")) == "LAYER"
    @test repr("text/plain", SemanticPlot("LAYER")) == "LAYER"
end

@testitem "a SemanticArtifact names its label, format and size in every peer" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    xlsx = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    table = SemanticArtifact("vs_2025.xlsx", xlsx; target="/datei/vs_2025.xlsx", size=1_468_006)
    @test repr("text/markdown", table) == "[vs_2025.xlsx](/datei/vs_2025.xlsx) (XLSX, 1.4 MB)"
    @test repr("text/plain", table) == "vs_2025.xlsx [XLSX, 1.4 MB] (/datei/vs_2025.xlsx)"
    html = repr("text/html", table)
    @test startswith(html, "<a ")
    @test contains(html, "class=\"htmxo-semantic-artifact\"")
    @test contains(html, "href=\"/datei/vs_2025.xlsx\"")
    @test contains(html, "download=\"vs_2025.xlsx\"")
    @test contains(html, "type=\"$xlsx\"")
    @test contains(html, "<small>XLSX · 1.4 MB</small>")
    # The icon is decoration: hidden from assistive technology, drawn in the
    # text colour, and no emoji.
    @test contains(html, "<svg") && contains(html, "aria-hidden=\"true\"")
    @test contains(html, "stroke=\"currentColor\"")
    @test !contains(html, "⬇")
    # Without a label the name is the text, so no tooltip repeats it.
    @test !contains(html, "title=")
    # A page without the Pico bridge still separates the parts with spaces.
    @test contains(html, "</svg> vs_2025.xlsx <small>")

    # A label replaces the name as the text; the name stays the saved file name
    # and becomes the tooltip.
    report = SemanticArtifact("bericht_ap2.pdf", "application/pdf";
        target="/bericht_ap2.pdf", label="Bericht als PDF", size=839_680)
    @test repr("text/markdown", report) == "[Bericht als PDF](/bericht_ap2.pdf) (PDF, 820 KB)"
    @test repr("text/plain", report) == "Bericht als PDF [PDF, 820 KB] (/bericht_ap2.pdf)"
    html = repr("text/html", report)
    @test contains(html, "</svg> Bericht als PDF <small>PDF · 820 KB</small>")
    @test contains(html, "download=\"bericht_ap2.pdf\"")
    @test contains(html, "title=\"bericht_ap2.pdf\"")

    # The size's decimal mark follows `texts`.
    de = SemanticArtifact("vs_2025.xlsx", xlsx; target="/x", size=1_468_006, texts=semantic_texts(:de))
    @test repr("text/markdown", de) == "[vs_2025.xlsx](/x) (XLSX, 1,4 MB)"
    @test contains(repr("text/html", de), "<small>XLSX · 1,4 MB</small>")
    @test semantic_texts(:de).decimal == table_texts(:de).decimal == ","
    @test semantic_texts().decimal == table_texts().decimal == "."

    # Sizes are written short: bytes below a KB, one decimal below 10.
    size_of(n) = repr("text/plain", SemanticArtifact("a.bin", "application/octet-stream"; size=n))
    @test size_of(0) == "a.bin [BIN, 0 B]"
    @test size_of(1023) == "a.bin [BIN, 1023 B]"
    @test size_of(1024) == "a.bin [BIN, 1.0 KB]"
    @test size_of(10 * 1024) == "a.bin [BIN, 10 KB]"
    @test size_of(10 * 1024 - 30) == "a.bin [BIN, 10 KB]"
    @test size_of(5 * 1024^3) == "a.bin [BIN, 5.0 GB]"
    @test size_of(3 * 1024^5) == "a.bin [BIN, 3072 TB]"

    # A payload the artifact holds has the size of its bytes; `size=` wins.
    @test repr("text/plain", SemanticArtifact("t.csv", "text/csv", "x,y\n1,2\n")) == "t.csv [CSV, 8 B]"
    @test repr("text/plain", SemanticArtifact("t.csv", "text/csv", "ä")) == "t.csv [CSV, 2 B]"
    @test repr("text/plain", SemanticArtifact("b.zip", "application/zip", zeros(UInt8, 2048))) ==
        "b.zip [ZIP, 2.0 KB]"
    @test repr("text/plain", SemanticArtifact("t.csv", "text/csv", "x"; size=4096)) == "t.csv [CSV, 4.0 KB]"
    @test SemanticArtifact("t.csv", "text/csv", :not_bytes).size === nothing

    # A name without an extension has no format: the text peers name the MIME
    # type instead, and HTML keeps it in `type` only.
    plain_file = SemanticArtifact("README", "text/plain"; target="/r", size=100)
    @test repr("text/markdown", plain_file) == "[README](/r) (`text/plain`, 100 B)"
    @test repr("text/plain", plain_file) == "README [text/plain, 100 B] (/r)"
    @test contains(repr("text/html", plain_file), "<small>100 B</small>")
    @test repr("text/markdown", SemanticArtifact("README", "text/plain"; target="/r")) ==
        "[README](/r) (`text/plain`)"
    @test !contains(repr("text/html", SemanticArtifact("README", "text/plain"; target="/r")), "<small")
    @test !contains(repr("text/html", SemanticArtifact(".env", "text/plain"; target="/e")), "<small")

    # HXML reads the link as text with its facts; the icon draws nothing there.
    hxml = repr("application/vnd.hyperview+xml", report)
    @test contains(hxml, "Bericht als PDF") && contains(hxml, "PDF · 820 KB")
    @test !contains(hxml, "<svg") && !contains(hxml, "<path")

    @test_throws ArgumentError SemanticArtifact("a.csv", "text/csv"; size=-1)
    @test_throws ArgumentError SemanticArtifact("a.csv", "text/csv"; size=1.5)
end

@testitem "a declined computation's marker word follows texts=semantic_texts(locale)" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    formats = ("text/html", "application/vnd.hyperview+xml", "text/markdown", "text/plain")

    # The default is English, byte-identical to the element before `texts=`.
    declined = SemanticUnavailable("no draws at this level")
    @test repr("text/html", declined) == "<p class=\"htmxo-semantic-unavailable\">" *
        "<strong>∅ unavailable</strong><small> — no draws at this level</small></p>"
    @test repr("application/vnd.hyperview+xml", declined) ==
        "<text style=\"p htmxo-semantic-unavailable\"><text style=\"strong\">∅ unavailable</text>" *
        "<text style=\"small\"> — no draws at this level</text></text>"
    @test all(repr(m, declined) == repr(m, SemanticUnavailable(
        "no draws at this level"; texts=semantic_texts(:en))) for m in formats)
    @test semantic_texts() == semantic_texts(:en) == SemanticTexts("unavailable", ".", "Line", "Lines", "marked")

    # A German page states the refusal in German in every peer format; the
    # framework-owned class keeps its name, it is a styling hook, not text.
    reason = "Die Auswertung war beim Export noch nicht berechnet."
    de = SemanticUnavailable(reason; texts=semantic_texts(:de))
    @test repr("text/markdown", de) == "∅ **nicht verfügbar** — $reason"
    @test repr("text/plain", de) == "[nicht verfügbar] $reason"
    @test repr("text/html", de) == "<p class=\"htmxo-semantic-unavailable\">" *
        "<strong>∅ nicht verfügbar</strong><small> — $reason</small></p>"
    @test contains(repr("application/vnd.hyperview+xml", de), "∅ nicht verfügbar")
    @test !any(contains(repr(m, de), "∅ unavailable") ||
               contains(repr(m, de), "**unavailable**") ||
               contains(repr(m, de), "[unavailable]") for m in formats)
    @test repr("text/markdown", SemanticUnavailable(""; texts=semantic_texts(:de))) ==
        "∅ **nicht verfügbar**"
    @test repr("text/plain", SemanticUnavailable(""; texts=semantic_texts(:de))) ==
        "[nicht verfügbar]"
    # Still not a prose run of the same string: the marker carries the meaning.
    @test repr("text/markdown", de) != repr("text/markdown", SemanticProse(reason))

    # An app's own word replaces the built-in one.
    own = SemanticUnavailable(reason; texts=semantic_texts(:de; unavailable="entfällt"))
    @test repr("text/markdown", own) == "∅ **entfällt** — $reason"
    @test contains(repr("text/html", own), "<strong>∅ entfällt</strong>")

    # Unknown locales and text names, and placeholders, fail loudly.
    @test_throws ArgumentError semantic_texts(:fr)
    @test_throws ArgumentError semantic_texts(:de; unavalable="x")
    @test_throws ArgumentError semantic_texts(:de; unavailable="{reason} fehlt")
    # refused: a table's texts hold no marker word for the vocabulary — each
    # texts struct belongs to the words its own renderer writes.
    @test_throws TypeError SemanticUnavailable(reason; texts=table_texts(:de))
end

@testitem "a status keeps its state and glyph and shows the app's own label=" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    formats = ("text/html", "application/vnd.hyperview+xml", "text/markdown", "text/plain")

    # Without `label=` the word is the state's name, byte-identical to before.
    @test repr("text/html", SemanticStatus(:warn; detail="3 Ortsteile")) ==
        "<span class=\"htmxo-semantic-status\" data-status=\"warn\">" *
        "<strong>!\u00a0warn</strong><small> 3 Ortsteile</small></span>"
    @test repr("text/markdown", SemanticStatus(:fail; detail="boom")) == "✗ **fail** — boom"
    @test repr("text/plain", SemanticStatus(:ok)) == "[ok]"
    @test all(repr(m, SemanticStatus(:recorded)) ==
              repr(m, SemanticStatus(:recorded; label="recorded")) for m in formats)

    # A German page names a recognised state in its own words: the state keeps
    # the glyph and `data-status`, the label is the word in every peer format.
    status = SemanticStatus(:warn; label="im Projekt zu klären", detail="3 Ortsteile")
    @test status.state === :warn
    @test repr("text/html", status) ==
        "<span class=\"htmxo-semantic-status\" data-status=\"warn\">" *
        "<strong>!\u00a0im Projekt zu klären</strong><small> 3 Ortsteile</small></span>"
    hxml = repr("application/vnd.hyperview+xml", status)
    @test contains(hxml, "!\u00a0im Projekt zu klären") && !contains(hxml, "!\u00a0warn")
    @test repr("text/markdown", status) == "! **im Projekt zu klären** — 3 Ortsteile"
    @test repr("text/plain", status) == "[im Projekt zu klären] 3 Ortsteile"
    # Two outcomes on one glyph still read differently.
    @test repr("text/markdown", SemanticStatus(:ok; label="unauffällig")) == "✓ **unauffällig**"
    @test repr("text/markdown", SemanticStatus(:available; label="im Modell behandelt")) ==
        "✓ **im Modell behandelt**"

    # The label survives generated form chrome and a table cell.
    page = h.div(h.form(h.input(; type="text", name="q"), status, h.button("Go")))
    markdown = HTMXObjects.to_markdown_string(page)
    @test contains(markdown, "! **im Projekt zu klären** — 3 Ortsteile")
    @test !contains(markdown, "**warn**") && !contains(markdown, "<form")
    checks = [(; id="a", name="Pendler", status=SemanticStatus(:ok; label="unauffällig")),
              (; id="b", name="Betriebe", status=SemanticStatus(:warn; label="im Projekt zu klären"))]
    table = repr("text/markdown", master_detail_table(["Prüfung", "Stand"], checks;
        key=x -> x.id, master=x -> (h.td(x.name), h.td(x.status)), detail=x -> h.p(x.id)))
    @test contains(table, "✓ **unauffällig**")
    @test contains(table, "! **im Projekt zu klären**")
    @test !contains(table, "**ok**") && !contains(table, "**warn**")

    # refused: plain text shows no glyph, so a blank label would leave the
    # status saying nothing there; the vocabulary's meaning survives into every
    # peer format (docs/src/api.md, "The semantic element vocabulary").
    @test_throws ArgumentError SemanticStatus(:ok; label="")
    @test_throws ArgumentError SemanticStatus(:ok; label="  ")
end

@testitem "SemanticTable is gated by Tables.istable, never duck-typed" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    table = SemanticTable((x=[1, 2], y=["a", "b"]))
    @test contains(repr("text/markdown", table), "| x | y |")
    @test contains(repr("text/markdown", table), "| 1 | a |")
    @test contains(repr("text/html", table), "<table")
    @test contains(repr("text/plain", table), "x\ty")
    # Sorting and download are interactive chrome, not a semantic projection.
    @test !contains(repr("text/html", table), "htmxoSort")

    # A NamedTuple of SCALARS is not a table. Duck-typing on `propertynames`
    # would render it as a spurious one-row table; `Tables.istable` does not.
    for non_table in (SemanticTable((a=1, b=2)), SemanticTable(42),
                      SemanticTable("hi"), SemanticTable([1, 2, 3]))
        @test !contains(repr("text/markdown", non_table), "| --- |")
    end
    @test repr("text/markdown", SemanticTable("hi")) == "hi"
end

@testitem "SemanticTable markdown keeps each row one line with its columns" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # GFM splits a cell at every unescaped `|`, code spans included, and a
    # newline ends the row: a shell command or a multi-line value added a
    # column or broke the row in two. Cells and headers now escape `|` and fold
    # line breaks into `<br>`, the rule HTMX.jl applies to an `h.table`.
    table = SemanticTable((; Job=["b47", "c12"],
        var"a|b"=["git status --short | head -3", "line one\nline two"]))
    md = repr("text/markdown", table)
    @test md == "| Job | a\\|b |\n| --- | --- |\n" *
        "| b47 | git status --short \\| head -3 |\n| c12 | line one<br>line two |\n"
    unescaped_pipes(line) = count(_ -> true, eachmatch(r"(?<!\\)\|", line))
    @test all(==(3), map(unescaped_pipes, split(chomp(md), '\n')))
end

@testitem "semantic containers splat a narrowed child vector" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # `collect` and comprehensions NARROW, so these arrive as
    # `Vector{SemanticMetric}`. Against a `Vector{Any}` arm that misses and the
    # varargs arm silently wraps the whole vector as ONE child.
    narrowed = collect(SemanticMetric("m", index) for index in 1:2)
    @test narrowed isa Vector{SemanticMetric}
    @test length(SemanticGroup(narrowed).children) == 2
    @test length(SemanticSection("t", narrowed).children) == 2
    @test length(SemanticCard("t", narrowed).children) == 2
    @test length(SemanticDisclosure("s", narrowed).children) == 2

    # A single non-vector child must not hit a converting constructor.
    @test length(SemanticGroup(SemanticMetric("m", 1)).children) == 1
    @test length(SemanticSection("t", SemanticMetric("m", 1)).children) == 1
    @test length(SemanticCard("t", SemanticMetric("m", 1)).children) == 1
    @test length(SemanticDisclosure("s", SemanticMetric("m", 1)).children) == 1
    @test isempty(SemanticGroup().children)

    # Non-String labels convert rather than erroring.
    @test SemanticLink(:home, "/").label == "home"
    @test SemanticAction(:run, "/run").label == "run"
end

@testitem "a semantic group lays out as an even grid, and only in HTML" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # The reporting measurement, inverted. `.htmxo-semantic-group` used to have
    # NO rule at all, so a group was an unstyled block and its children stacked
    # — the one element in the vocabulary whose HTML peer rendered as nothing,
    # because it is the one whose meaning no HTML element carries.
    css = repr("text/html", HTMXObjects.htmxo_utility_styles())
    @test contains(css, ".htmxo-semantic-group {")
    @test contains(css, ".htmxo-semantic-group > * {")
    # As many equal columns as fit, not a fixed column count: a narrow viewport
    # stacks with no media query and nothing passed at the call site, and a
    # short last row keeps the column width (snag semanticgroup-la-391da51c;
    # the browser measurement is in test/semantic_group.jl).
    @test contains(css, "grid-template-columns: repeat(auto-fit, minmax(min(var(--htmxo-semantic-group-min, 20rem), 100%), 1fr));")
    @test contains(css, "align-items: stretch;")
    @test contains(css, ".htmxo-semantic-group > details { align-self: start; }")
    @test !contains(css, "flex: 1 1 var(--htmxo-semantic-group-min")
    # Both knobs are CSS variables with defaults, so an app retunes the run in
    # its own scoped stylesheet instead of inline (`htmxo-semantic-styling` §1).
    @test contains(css, "var(--htmxo-semantic-group-gap, 1rem)")
    @test contains(css, "var(--htmxo-semantic-group-min, 20rem)")

    # The HTML peer still emits the hook the rule keys off.
    group = SemanticGroup(SemanticMetric("a", 1), SemanticMetric("b", 2))
    @test contains(repr("text/html", group), "htmxo-semantic-group")

    # Layout is an HTML-only affordance, exactly as collapsing is for a
    # disclosure. The peer projections are untouched — a group is still its
    # children in sequence, so a `?markdown` read is unchanged by this rule.
    @test repr("text/markdown", group) == "**a:** 1\n\n**b:** 2"
    @test repr("text/plain", group) == "a: 1\n\nb: 2"
end

@testitem "a semantic metric separates label from value, and only in HTML" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # The reporting measurement, inverted. `.htmxo-semantic-metric` had NO rule,
    # and the HTML peer emits a `span` next to a `strong` — adjacent inline
    # elements with no separation of their own — so this rendered `draws4000`.
    # Same root cause as the group above: an element whose meaning no single
    # HTML element carries falls to markup that renders as nothing on its own.
    css = repr("text/html", HTMXObjects.htmxo_utility_styles())
    @test contains(css, ".htmxo-semantic-metric {")
    @test contains(css, "var(--htmxo-semantic-metric-gap, 0.4rem)")

    metric = SemanticMetric("draws", 4000)
    html = repr("text/html", metric)

    # The hooks the rule keys off, and the label/value split it depends on.
    @test contains(html, "htmxo-semantic-metric")
    @test contains(html, "htmxo-semantic-metric-label")
    @test contains(html, "htmxo-semantic-metric-value")

    # The separator is the GAP, not a colon in the markup: the label and value
    # stay independently styleable, and a consumer scraping the HTML gets the
    # value without a punctuation strip. This is what makes the HTML peer a PEER
    # of the text ones rather than a copy of them.
    @test !contains(html, "draws:")
    @test contains(html, ">draws<")
    @test contains(html, ">4000<")

    # The text peers are untouched — they carry their own separator, and this
    # rule is an HTML-only affordance.
    @test repr("text/markdown", metric) == "**draws:** 4000"
    @test repr("text/plain", metric) == "draws: 4000"

    # The unit arm still rides along on the value, not the label.
    @test repr("text/plain", SemanticMetric("dose", 5; unit="mg")) == "dose: 5 mg"
    @test contains(repr("text/html", SemanticMetric("dose", 5; unit="mg")), ">5 mg<")
end

@testitem "hx triggers show generic in-flight state while pollers stay quiet" setup=[HTMXOTestImports] tags=[:unit] begin
    # The reporting measurement, inverted. htmx adds `htmx-request` to the
    # triggering element for the whole request (core `requestClass` — no
    # HTMXObjects JS involved), but nothing keyed off it, so a click on a
    # plain [hx-get]/[hx-post] control read as "did nothing" until the swap
    # landed. The utility block now carries the in-flight counterpart of
    # its generic cursor:pointer rule.
    css = repr("text/html", HTMXObjects.htmxo_utility_styles())

    # The resting rule still stands beneath the in-flight one.
    @test contains(css, "[hx-get], [hx-post], [hx-put], [hx-patch], [hx-delete] { cursor: pointer; }")

    # All five verbs carry the in-flight rule, each excluding the requests the
    # page sends by itself — pollers (`every`), lazy `load` fragments,
    # `revealed` and `intersect` — the same exclusion the `request_feedback`
    # script applies, so neither a polling region nor a lazy placeholder dims
    # (snag lazy-load-succes-a0c68d63). A part showing that it is being
    # replaced (`.htmxo-loading`) takes request feedback's dim instead (snag
    # change-a-view-th-bb4362e2).
    for verb in ("get", "post", "put", "patch", "delete")
        @test contains(css, "[hx-$(verb)]:not([hx-trigger*=\"every\"], [hx-trigger^=\"load\"], " *
            "[hx-trigger*=\"revealed\"], [hx-trigger*=\"intersect\"], .htmxo-loading).htmx-request")
    end
    @test contains(css, "cursor: progress")
    # Plain literals, no theme variables: the rule must hold on hand-built
    # shells that skip `htmxo_theme()` (a failed var() would invalidate the
    # whole declaration).
    @test contains(css, "opacity: 0.7")

    # Placement pin: the in-flight rule must sit OUTSIDE `@layer htmxo`
    # while the resting rule stays inside it. Pico styles `<button>`
    # unlayered, and an unlayered declaration beats every layered one
    # regardless of specificity — inside the layer the in-flight cursor
    # never applies on buttons (the opacity does, Pico sets none).
    layer_start = findfirst("@layer htmxo {", css)
    @test !isnothing(layer_start)
    layer_close = let depth = 0, found = 0
        for i in eachindex(css)
            i < first(layer_start) && continue
            if css[i] == '{'
                depth += 1
            elseif css[i] == '}'
                depth -= 1
                if depth == 0
                    found = i
                    break
                end
            end
        end
        found
    end
    @test layer_close > 0
    inflight_at = findfirst("[hx-get]:not([hx-trigger", css)
    @test !isnothing(inflight_at) && first(inflight_at) > layer_close
    resting_at = findfirst("[hx-get], [hx-post]", css)
    @test !isnothing(resting_at) && first(resting_at) < layer_close
    @test count(==('{'), css) == count(==('}'), css)

    # The `request_feedback` pulse honors reduced-motion: the animation
    # stops, the static outline stays.
    feedback_css = repr("text/html", HTMXObjects.request_feedback_style())
    @test contains(feedback_css, "prefers-reduced-motion")
    @test contains(feedback_css, "animation: none")
end

@testitem "semantic anchors become ids and are absent when unset" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    @test contains(repr("text/html", SemanticCard("T", "x"; anchor="c1")), "id=\"c1\"")
    @test contains(repr("text/html", SemanticSection("T", "x"; anchor="s1")), "id=\"s1\"")
    @test contains(repr("text/html", SemanticCode(:julia, "x"; anchor="k1")), "id=\"k1\"")

    # An unaddressed element emits no attribute at all, not `id=""`.
    for element in (SemanticCard("T", "x"), SemanticSection("T", "x"),
                    SemanticCode(:julia, "x"))
        @test !contains(repr("text/html", element), "id=\"\"")
    end

    # The four that shipped before `anchor` keep their existing call forms.
    @test SemanticCard("T", "x").anchor == ""
    @test SemanticCode(:julia, "x = 1").anchor == ""
    @test SemanticCode("julia", "x = 1").language === :julia
end

@testitem "a SemanticCode language is one word, given first" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    md(x) = HTMXObjects.to_markdown_string(x)
    # refused: source text given first rendered silently as the Markdown
    # fence's info string, the language as the code (dev §1, never silently
    # produce false output; snag followed-htmxo-u-f1d20b08)
    @test_throws ArgumentError SemanticCode("model { y ~ normal(mu, sigma); }", "stan")
    @test_throws ArgumentError SemanticCode("mu ~ 1 + z\nlog(sigma) ~ 1", :julia)
    @test md(SemanticCode(:stan, "y ~ normal(mu, sigma);")) == "```stan\ny ~ normal(mu, sigma);\n```"
    @test md(SemanticCode("julia-repl", "julia> 1")) == "```julia-repl\njulia> 1\n```"
end

@testitem "chrome stripping keeps every semantic container and its anchor" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    strip_chrome = HTMXObjects._strip_md_chrome

    stripped_card = strip_chrome(
        SemanticCard("T", h.form(h.input(; type="text")), "keepme"; anchor="a1"))
    @test stripped_card isa SemanticCard
    @test stripped_card.anchor == "a1"
    @test !contains(repr("text/markdown", stripped_card), "<form")
    @test contains(repr("text/markdown", stripped_card), "keepme")

    stripped_section = strip_chrome(
        SemanticSection("T", h.form(h.input()), "keepme"; anchor="s1"))
    @test stripped_section isa SemanticSection
    @test stripped_section.anchor == "s1"
    @test !contains(repr("text/markdown", stripped_section), "<form")
    @test contains(repr("text/markdown", stripped_section), "keepme")

    for container in (SemanticGroup(h.form(h.input()), "keepme"),
                      SemanticDisclosure("s", h.form(h.input()), "keepme"),
                      SemanticAlternatives("keepme", "alt" => h.form(h.input())))
        stripped = strip_chrome(container)
        @test stripped isa typeof(container)
        @test !contains(repr("text/markdown", stripped), "<form")
        @test contains(repr("text/markdown", stripped), "keepme")
    end

    # `_rescue_semantic!` dispatches on the abstract type, so every element is
    # rescued out of a dropped chrome subtree, not just the ones with a method.
    for element in (SemanticMetric("a", 1), SemanticStatus(:ok),
                    SemanticUnavailable("declined"),
                    SemanticLink("l", "/"), SemanticSection("S", "body"),
                    SemanticGroup("body"), SemanticDisclosure("d", "body"),
                    SemanticAlternatives("body"), SemanticProse("p"))
        rescued = Any[]
        HTMXObjects._rescue_semantic!(rescued, h.form(h.div(element)))
        @test length(rescued) == 1
    end
end

@testitem "a page mounting semantic elements inside a form keeps them in markdown" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # The node-level projections above prove an element PROJECTS. This proves a
    # whole page KEEPS it once the elements sit inside generated form chrome.
    page = h.div(
        h.h1("Report"),
        h.form(
            h.input(; type="text", name="q"),
            SemanticCard("Fit",
                SemanticMetric("AUC", 12.5; unit="ng·h/mL"),
                SemanticStatus(:ok; detail="converged")),
            SemanticSection("Detail", SemanticTable((x=[1], y=["a"]))),
            SemanticProse("path data_path, see https://keep.example/r."),
            SemanticAlternatives("alt-keep", "other" => "alt-drop"),
            h.button("Go"),
        ),
    )

    markdown = HTMXObjects.to_markdown_string(page)
    @test contains(markdown, "Report")
    @test contains(markdown, "AUC") && contains(markdown, "ng·h/mL")
    @test contains(markdown, "converged")
    @test contains(markdown, "| x | y |")
    @test contains(markdown, "data_path")
    @test contains(markdown, "https://keep.example/r")
    @test contains(markdown, "alt-keep")
    @test !contains(markdown, "alt-drop")
    @test !contains(markdown, "<form")
    @test !contains(markdown, "<input")
    @test !contains(markdown, "<button")
end

@testitem "a block semantic element is its own paragraph among siblings in markdown" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # HTMX.jl splices a non-Node child into the running line unless it
    # declares `HTMX.markdown_block`, so semantic elements in a layout `div`
    # ran together in every Markdown read.
    import CommonMark
    md = HTMXObjects.to_markdown_string
    metric(label, value) = SemanticMetric(label, value)

    # The reported facts bar, text on either side, a returned vector, and a
    # group, whose last member text after it used to join.
    @test md(h.div(; class="facts")(metric("A", "1"), metric("B", "2"))) ==
        "**A:** 1\n\n**B:** 2"
    @test md(h.div("lead text", metric("A", "1"))) == "lead text\n\n**A:** 1"
    @test md(h.div(metric("A", "1"), "after")) == "**A:** 1\n\nafter"
    @test md([metric("A", "1"), metric("B", "2")]) == "**A:** 1\n\n**B:** 2"
    @test md(h.div(SemanticGroup(metric("A", "1"), metric("B", "2")), "after")) ==
        "**A:** 1\n\n**B:** 2\n\nafter"
    # The element itself is the block, so HTMX.jl's own serializer delimits
    # it too: a direct `repr`, which skips `to_markdown_string`, reads the same.
    @test repr("text/markdown", h.div(metric("A", "1"), metric("B", "2"))) ==
        "**A:** 1\n\n**B:** 2"
    @test repr("text/markdown", [metric("A", "1"), metric("B", "2")]) ==
        "**A:** 1\n\n**B:** 2"
    @test HTMXObjects.HTMX.markdown_block(metric("A", "1"))
    @test !HTMXObjects.HTMX.markdown_block(SemanticStatus(:ok))
    # Plain `div` siblings are paragraphs as well, and a list item holding a
    # block stays a tight list.
    @test md(h.div(h.div("one"), h.div("two"))) == "one\n\ntwo"
    @test md(h.ul(h.li(metric("A", "1")), h.li(metric("B", "2")))) == "- **A:** 1\n- **B:** 2\n"

    # Not just spacing: run together, a closing fence followed by text on its
    # line leaves the fence open, a card's heading lands mid-line, and a table
    # right after a fields list continues the list. Parsed back, each block
    # is its own.
    html(text) = CommonMark.html(HTMXObjects.markdown_parser()(text))
    code = md(h.div(SemanticCode("julia", "x = 1"), metric("A", "1")))
    @test code == "```julia\nx = 1\n```\n\n**A:** 1"
    @test html(code) == "<pre><code class=\"language-julia\">x = 1\n</code></pre>\n" *
        "<p><strong>A:</strong> 1</p>\n"
    cards = md(h.div(SemanticCard("T1", metric("A", "1")), SemanticCard("T2", metric("B", "2"))))
    @test cards == "### T1\n\n**A:** 1\n\n### T2\n\n**B:** 2"
    @test contains(html(cards), "<h3 id=\"t2\"><a href=\"#t2\" class=\"anchor\"></a>T2</h3>")
    fields_table = html(md(h.div(SemanticFields(a=1), SemanticTable((x=[1, 2], y=[3, 4])))))
    @test contains(fields_table, "</ul>\n<table>")

    # A status, link, action or artifact is inline in HTML and stays in its line.
    @test md(h.p("state: ", SemanticStatus(:ok; detail="fine"), " done")) ==
        "state: ✓ **ok** — fine done\n\n"
    @test md(h.p("see ", SemanticLink("docs", "/docs"), " now")) == "see [docs](/docs) now\n\n"
    # A table cell is one line: its blocks fold into `<br>` like any cell's.
    @test contains(md(h.table(h.tr(h.th("k")), h.tr(h.td(metric("A", "1"), metric("B", "2"))))),
        "| **A:** 1<br>**B:** 2 |")
    # A lone element keeps its standalone projection.
    @test md(metric("A", "1")) == "**A:** 1"

    # A semantic container inside a Node is chrome-stripped too, as it already
    # was at the top level: the form inside the group no longer leaks.
    leaked = md(h.div(SemanticGroup(h.form(h.textarea("SECRET")), "keep")))
    @test !contains(leaked, "SECRET")
    @test contains(leaked, "keep")
    # Cards rescued out of a form are blocks between the text around the form.
    @test md(h.div("lead", h.form(h.input(), SemanticCard("T1", "d1"),
        SemanticCard("T2", "d2")), "tail")) == "lead\n\n### T1\n\nd1\n\n### T2\n\nd2\n\ntail"
    # So are inline ones: out of the form, they no longer share its line.
    @test md(h.div("lead", h.form(SemanticStatus(:ok), SemanticAction("Go", "/go")), "tail")) ==
        "lead\n\n✓ **ok**\n\n[Go](/go)\n\ntail"
end

@testitem "a nested section opens the next heading level in every peer" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    import CommonMark
    md = HTMXObjects.to_markdown_string
    html(value) = repr("text/html", value)
    outline(markdown) = [m.captures[1] for m in eachmatch(r"<(h\d)\b[^>]*>",
        CommonMark.html(HTMXObjects.markdown_parser()(markdown)))]

    # A synthetic nested section: the sub-section is one level below its
    # parent in every peer, not its sibling.
    sample_section = SemanticSection("AP 2: Modell", SemanticProse("…"),
        SemanticSection("Im Prototyp", SemanticProse("Bayes-Regression")); anchor="sample-ap-2")
    @test md(sample_section) == "## AP 2: Modell {#sample-ap-2}\n\n…\n\n### Im Prototyp\n\nBayes-Regression"
    @test contains(html(sample_section), "<h2>AP 2: Modell</h2>")
    @test contains(html(sample_section), "<h3>Im Prototyp</h3>")
    @test contains(repr("application/vnd.hyperview+xml", sample_section),
        "<text style=\"h3\">Im Prototyp</text>")

    # Unnested, a section and the cards it holds read as before.
    @test md(SemanticSection("S", SemanticCard("C", "c"))) == "## S\n\n### C\n\nc"
    @test md(SemanticCard("C", "c")) == "### C\n\nc"
    @test contains(html(SemanticSection("S", "s")), "<h2>S</h2>")

    # Markup between a section and the one it holds keeps the level, and so
    # does generated form chrome on a page.
    through = SemanticSection("Outer", h.div(SemanticSection("Inner", "x")))
    @test contains(html(through), "<h3>Inner</h3>")
    @test md(through) == "## Outer\n\n### Inner\n\nx"
    @test outline(md(h.div(h.h1("R"),
        h.form(h.input(), SemanticSection("A", SemanticSection("B", "b")))))) ==
        ["h1", "h2", "h3"]

    # A card's Markdown title is a heading one below the section holding it,
    # and its content continues below that. In HTML the card title is no
    # heading, so a section inside a card keeps the level around the card.
    deep = SemanticSection("A", SemanticSection("B", SemanticCard("C", SemanticSection("D", "d"))))
    @test md(deep) == "## A\n\n### B\n\n#### C\n\n##### D\n\nd"
    @test contains(html(deep), "<h3>B</h3>") && contains(html(deep), "<h4>D</h4>")
    @test md(SemanticCard("K", SemanticSection("S", "s"))) == "### K\n\n#### S\n\ns"
    @test contains(html(SemanticCard("K", SemanticSection("S", "s"))), "<h2>S</h2>")

    # Six levels at most: a deeper section keeps the sixth.
    nested = foldr((title, inner) -> SemanticSection(title, inner), string.(1:7); init="x")
    @test outline(md(nested)) == ["h2", "h3", "h4", "h5", "h6", "h6", "h6"]
    @test count("<h6>", html(nested)) == 3 && !contains(html(nested), "<h7")

    # A static export builds the inner section at its level too.
    @test contains(html(static_transform(through, StaticExport())), "<h3>Inner</h3>")

    # The level is scoped to the render, also when a child fails to render.
    struct FailingChild end
    Base.show(::IO, ::MIME"text/html", ::FailingChild) = error("boom")
    @test_throws ErrorException html(SemanticSection("S", SemanticSection("T", FailingChild())))
    @test contains(html(SemanticSection("S", "s")), "<h2>S</h2>")
end

@testitem "a section's level= fixes where it opens in every peer" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # A page made of one section has its title as the page's h1 (snag
    # `serving-verkehrs-a871a8f7`: a glossary page had an h2 and no h1).
    md = HTMXObjects.to_markdown_string
    html(value) = repr("text/html", value)
    hxml(value) = repr("application/vnd.hyperview+xml", value)

    page = SemanticSection("Glossar", SemanticSection("Raum", "r"), SemanticSection("Daten", "d");
                           anchor="g", level=1)
    @test page.level == 1
    @test md(page) == "# Glossar {#g}\n\n## Raum\n\nr\n\n## Daten\n\nd"
    @test contains(html(page), "<h1>Glossar</h1>") && contains(html(page), "<h2>Raum</h2>")
    @test !contains(html(page), "<h3>")
    @test contains(hxml(page), "<text style=\"h1\">Glossar</text>")
    @test contains(hxml(page), "<text style=\"h2\">Raum</text>")
    @test contains(html(static_transform(page, StaticExport())), "<h2>Daten</h2>")
    # The Markdown projection of a route keeps the level through its chrome stripping.
    @test HTMXObjects._strip_md_chrome(page).level == 1
    # Markup in between keeps the level below the section.
    @test contains(html(SemanticSection("P", h.div(SemanticSection("S", "s")); level=1)), "<h2>S</h2>")

    # A card directly inside it is one level below in Markdown; outside any
    # section a card stays at `###`, below the page's `##` headings.
    @test md(SemanticSection("P", SemanticCard("C", "c"); level=1)) == "# P\n\n## C\n\nc"
    @test md(SemanticCard("C", "c")) == "### C\n\nc"

    # The level holds wherever the section is placed; its sections follow from it.
    @test md(SemanticSection("A", SemanticSection("B", SemanticSection("C", "c"); level=4))) ==
        "## A\n\n#### B\n\n##### C\n\nc"
    # Left out, the level follows the nesting as before.
    @test SemanticSection("S", "s").level === nothing
    @test md(SemanticSection("S", SemanticSection("T", "t"))) == "## S\n\n### T\n\nt"

    # refused: HTML and Markdown have six heading levels, so no other level exists
    @test_throws ArgumentError SemanticSection("S", "s"; level=0)
    @test_throws ArgumentError SemanticSection("S", "s"; level=7)
    @test_throws ArgumentError SemanticSection("S", ["s"]; level="1")
end

@testitem "render_markdown renders CommonMark and links bare URLs by default" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # Intra-word underscores stay verbatim — the stdlib parser deleted them.
    html = repr("text/html",
        render_markdown("load data_path and x_y_z."; rules=MarkdownRule[]))
    @test contains(html, "data_path") && contains(html, "x_y_z")
    @test !contains(html, "<em>")

    # The default registry links a bare URL even though CommonMark splits the
    # run at `_` and `&`; sentence punctuation stays outside the link.
    linked = repr("text/html", render_markdown("see https://x.example/a_b?c=1&d=2."))
    @test contains(linked, "<a href=\"https://x.example/a_b?c=1&amp;d=2\">")
    @test contains(linked, "</a>.")
    @test !contains(linked, ">.</a>")

    # Balanced parens stay in the URL; an unmatched closer does not.
    paren = repr("text/html",
        render_markdown("(see https://x.example/a_(b)) and https://y.example/c)."))
    @test contains(paren, "href=\"https://x.example/a_(b)\"")
    @test contains(paren, "href=\"https://y.example/c\"")

    # No rules, no linking.
    plain = repr("text/html",
        render_markdown("see https://x.example/y."; rules=MarkdownRule[]))
    @test !contains(plain, "<a")
    @test contains(plain, "https://x.example/y")

    # Basic inline/block structure survives the walk.
    rich = repr("text/html",
        render_markdown("# T\n\n**b** and *i* with `c`."; rules=MarkdownRule[]))
    @test contains(rich, "<h1 id=\"t\">T</h1>")
    @test contains(rich, "<strong>b</strong>")
    @test contains(rich, "<em>i</em>")
    @test contains(rich, "<code>c</code>")
end

@testitem "render_markdown rules skip links, code spans and fences" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # An author's own link never gains a nested rule link.
    authored = repr("text/html", render_markdown("[ours](https://ours.example/a_b)"))
    @test contains(authored, "<a href=\"https://ours.example/a_b\">ours</a>")
    @test count("<a ", authored) == 1

    # Code spans and fences stay byte-literal under the URL rule.
    @test contains(repr("text/html", render_markdown("`https://code.example/x`")),
        "<code>https://code.example/x</code>")
    fenced = repr("text/html", render_markdown("```\nhttps://fence.example\n```\n"))
    @test !contains(fenced, "<a")
    @test contains(fenced, "https://fence.example")

    # ... but the same URL in prose links.
    mixed = repr("text/html", render_markdown("`lit` and https://prose.example/z."))
    @test contains(mixed, "<code>lit</code>")
    @test contains(mixed, "<a href=\"https://prose.example/z\">")
end

@testitem "render_markdown custom rules compose with earliest-match-wins" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    ticket = MarkdownRule(r"#(\d+)",
        (m, ctx) -> h.a("#$(m.captures[1])"; href="/t/$(m.captures[1])"))

    # A single rule (not just a vector) is accepted.
    single = repr("text/html", render_markdown("fix #12"; rules=ticket))
    @test contains(single, "<a href=\"/t/12\">#12</a>")

    # Context scopes the whole render and accumulates across matches.
    ctx = Dict{String,Any}()
    counting = MarkdownRule(r"#(\d+)",
        (m, ctx) -> (ctx["seen"] = get(ctx, "seen", 0) + 1;
            h.a("#$(m.captures[1])"; href="/t/$(m.captures[1])")))
    repr("text/html", render_markdown("#1 and #2"; rules=[counting], context=ctx))
    @test ctx["seen"] == 2

    # Earliest match wins across rules, regardless of vector order ...
    first_rule = MarkdownRule(r"a+", (m, ctx) -> "FIRST")
    second_rule = MarkdownRule(r"b+", (m, ctx) -> "SECOND")
    ordered = repr("text/html", render_markdown("xxbbaa"; rules=[first_rule, second_rule]))
    @test contains(ordered, "xxSECONDFIRST")

    # ... and ties go to the earliest rule.
    one = MarkdownRule(r"a", (m, ctx) -> "1")
    two = MarkdownRule(r"a", (m, ctx) -> "2")
    @test contains(repr("text/html", render_markdown("a"; rules=[one, two])), ">1<")

    # `nothing` leaves the text; an overlapping later match still fires.
    skipper = MarkdownRule(r"ab", (m, ctx) -> nothing)
    taker = MarkdownRule(r"bc", (m, ctx) -> h.strong("bc"))
    overlap = repr("text/html", render_markdown("abc"; rules=[skipper, taker]))
    @test contains(overlap, "a<strong>bc</strong>")

    # A zero-width pattern never fires and never hangs the scan.
    empty = MarkdownRule(r"x*", (m, ctx) -> "Q")
    @test contains(repr("text/html", render_markdown("ab"; rules=[empty])), ">ab<")
end

@testitem "render_markdown blocks honor tight lists, tables, tasks and fences" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    # Tight lists carry no `<p>`; loose lists do.
    tight = repr("text/html", render_markdown("- a\n- b\n"; rules=MarkdownRule[]))
    @test contains(tight, "<ul><li>a</li><li>b</li></ul>")
    loose = repr("text/html", render_markdown("- a\n\n- b\n"; rules=MarkdownRule[]))
    @test contains(loose, "<li><p>a</p></li>")
    ordered = repr("text/html", render_markdown("1. a\n2. b\n"; rules=MarkdownRule[]))
    @test contains(ordered, "<ol>")

    # GFM pipe tables with alignment.
    table = repr("text/html",
        render_markdown("| a | b |\n|:--|--:|\n| 1 | 2 |\n"; rules=MarkdownRule[]))
    @test contains(table, "<thead>")
    # The header is its column's sort button and keeps its alignment
    # (test/markdown_tables.jl).
    @test contains(table, "<th style=\"text-align: left\" onclick=\"if(window.sortTable)sortTable(0,this)\" class=\"u-pointer\"><button type=\"button\" class=\"htmxo-sort-control\"")
    @test contains(table, ">a</button></th>")
    @test contains(table, "<td style=\"text-align: right\">2</td>")

    # Task glyphs, not form inputs.
    tasks = repr("text/html",
        render_markdown("- [x] done\n- [ ] todo\n"; rules=MarkdownRule[]))
    @test contains(tasks, "☑ ")
    @test contains(tasks, "☐ ")
    @test !contains(tasks, "<input")

    # Fences stay literal and keep a language class; strikethrough renders.
    code = repr("text/html",
        render_markdown("```julia\nf(x)\n```\n\n~~gone~~"; rules=MarkdownRule[]))
    @test contains(code, "<code class=\"language-julia\">")
    @test contains(code, "f(x)")
    @test contains(code, "<del>gone</del>")

    # Raw HTML never injects: inline stays escaped text, blocks show as source.
    inline = repr("text/html",
        render_markdown("a <b>bold</b> c"; rules=MarkdownRule[]))
    @test contains(inline, "&lt;b&gt;")
    @test !contains(inline, "<b>bold")
    block = repr("text/html", render_markdown("<script>alert(1)</script>"))
    @test contains(block, "&lt;script&gt;")
    @test !contains(block, "<script>")

    # Link titles and image alts survive.
    link = repr("text/html",
        render_markdown("[t](/u \"ti\") ![al](/i.png)"; rules=MarkdownRule[]))
    @test contains(link, "title=\"ti\"")
    @test contains(link, "alt=\"al\"")
end

@testitem "SemanticProse renders CommonMark with URL linking" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    prose = SemanticProse("load data_path, see https://docs.example/a_b.")
    html = repr("text/html", prose)
    @test contains(html, "htmxo-semantic-prose")
    @test contains(html, "data_path")
    @test !contains(html, "<em>")
    @test contains(html, "<a href=\"https://docs.example/a_b\">")

    # Markdown, plain and HXML peers are unchanged: source, verbatim.
    @test repr("text/markdown", SemanticProse("**b**")) == "**b**"
    @test repr("text/plain", SemanticProse("**b**")) == "**b**"
    @test !contains(
        repr("application/vnd.hyperview+xml", SemanticProse("**b**")), "<strong>")

    # Rule-built nodes project back faithfully through the pipeline.
    faithful = HTMXObjects.to_markdown_string(render_markdown("see https://m.example/y."))
    @test contains(faithful, "[https://m.example/y](https://m.example/y)")
end

@testitem "SemanticLink external leaves the app with safe attrs and a glyph" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    external = SemanticLink("gh", "https://github.com/x"; external=true)
    html = repr("text/html", external)
    @test contains(html, "target=\"_blank\"")
    @test contains(html, "rel=\"noopener\"")
    @test contains(html, "gh ↗</a>")
    @test contains(html, "htmxo-semantic-link")

    # The exit marker survives into the text peers.
    @test repr("text/markdown", external) == "[gh ↗](https://github.com/x)"
    @test repr("text/plain", external) == "gh ↗ (https://github.com/x)"

    # Internal links are byte-unchanged: no target, no glyph, no rel.
    internal = SemanticLink("home", "/")
    internal_html = repr("text/html", internal)
    @test !contains(internal_html, "target=")
    @test !contains(internal_html, "rel=")
    @test !contains(internal_html, "↗")
    @test repr("text/markdown", internal) == "[home](/)"
    @test repr("text/plain", internal) == "home (/)"
end

@testitem "SemanticLink code=true keeps identifier labels as code" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    external = SemanticLink("main", "https://github.com/x/tree/main"; external=true, code=true)
    html = repr("text/html", external)
    @test contains(html, "<code>main</code> ↗</a>")
    @test contains(html, "target=\"_blank\"")
    @test contains(html, "rel=\"noopener\"")
    @test contains(html, "htmxo-semantic-link")

    # Markdown keeps the code span; the glyph stays outside it.
    @test repr("text/markdown", external) == "[`main` ↗](https://github.com/x/tree/main)"

    # Plain text has no code spans: the peer is unchanged.
    @test repr("text/plain", external) == "main ↗ (https://github.com/x/tree/main)"

    # HXML carries the code styling through the shared HTML node.
    @test contains(repr("application/vnd.hyperview+xml", external),
        "<text style=\"code\">main</text>")

    # Internal code links: code styling, no exit marker.
    internal = SemanticLink("v1.2.3", "/tags"; code=true)
    internal_html = repr("text/html", internal)
    @test contains(internal_html, "<code>v1.2.3</code></a>")
    @test !contains(internal_html, "↗")
    @test repr("text/markdown", internal) == "[`v1.2.3`](/tags)"
    @test repr("text/plain", internal) == "v1.2.3 (/tags)"

    # A backtick in the label cannot break the span.
    tricky = SemanticLink("a`b", "/x"; code=true)
    @test repr("text/markdown", tricky) == "[``a`b``](/x)"

    # Default is unchanged: plain-text label, no code element.
    plain = SemanticLink("home", "/")
    @test !contains(repr("text/html", plain), "<code>")
    @test repr("text/markdown", plain) == "[home](/)"
end

@testitem "SemanticAlternatives shows the default, collapses the rest" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    alt = SemanticAlternatives("verbatim-src", "preview" => "rendered-out")

    # HTML: default direct, each alternative in a native details/summary —
    # switching with no client JavaScript.
    html = repr("text/html", alt)
    @test contains(html, "htmxo-semantic-alternatives")
    @test contains(html, "verbatim-src")
    @test contains(html, "<details")
    @test contains(html, "<summary>preview</summary>")
    @test contains(html, "rendered-out")

    # Text and HXML peers are the default view alone.
    @test repr("text/markdown", alt) == "verbatim-src"
    @test repr("text/plain", alt) == "verbatim-src"
    hxml = repr("application/vnd.hyperview+xml", alt)
    @test contains(hxml, "verbatim-src")
    @test !contains(hxml, "rendered-out")

    # A single view renders with no details chrome.
    solo = repr("text/html", SemanticAlternatives("only"))
    @test contains(solo, "only")
    @test !contains(solo, "<details")

    # Fail-closed shapes: empty call and bare (unlabelled) later views.
    @test_throws ArgumentError SemanticAlternatives()
    @test_throws ArgumentError SemanticAlternatives("a", "bare")
    @test_throws ArgumentError SemanticAlternatives(["a", "bare"])

    # Chrome stripping recurses: a form alternative drops, the default stays.
    stripped = HTMXObjects._strip_md_chrome(
        SemanticAlternatives("keepme", "alt" => h.form(h.input())))
    @test stripped isa SemanticAlternatives
    @test repr("text/markdown", stripped) == "keepme"
end

@testitem "markdown_node overrides apply at depth, stock falls through" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    using CommonMark

    struct BareRenderer <: MarkdownRenderer end
    struct CodeRenderer <: MarkdownRenderer end
    HTMXObjects.markdown_node(::CodeRenderer, ::CommonMark.Code, n, rules, context) =
        h.span(n.literal; class="custom-code")

    rich = "# T\n\nLoad `data_path`.\n\n- [x] done\n- item `c2`\n\n> quoted `c3`\n\n| a |\n|---|\n| `c4` |\n"

    # A subtype with no overrides renders byte-identically to stock.
    stock = repr("text/html", render_markdown(rich; rules=MarkdownRule[]))
    @test repr("text/html",
        render_markdown(rich; rules=MarkdownRule[], renderer=BareRenderer())) == stock

    # One override applies at every depth; everything else stays stock.
    ov = repr("text/html",
        render_markdown(rich; rules=MarkdownRule[], renderer=CodeRenderer()))
    @test contains(ov, "<span class=\"custom-code\">data_path</span>")
    @test contains(ov, "<span class=\"custom-code\">c2</span>")
    @test contains(ov, "<span class=\"custom-code\">c3</span>")
    @test contains(ov, "<span class=\"custom-code\">c4</span>")
    @test !contains(ov, "<code>")
    @test contains(ov, "<h1 id=\"t\">T</h1>")
    @test contains(ov, "☑ ")
    @test contains(ov, "<thead>")
end

@testitem "markdown_text_run overrides see runs inside links" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    using CommonMark

    # An override replaces the stock run behavior per branch: in-link runs get
    # custom mention nodes (never a nested link); plain runs delegate
    # explicitly to the stock path so rules still apply.
    struct MentionRenderer <: MarkdownRenderer end
    function _strong_mentions(s::AbstractString)
        parts = Any[]
        pos = firstindex(s)
        for m in eachmatch(r"@\w+", s)
            m.offset > pos && push!(parts, s[pos:prevind(s, m.offset)])
            push!(parts, h.strong(String(m.match)))
            pos = m.offset + ncodeunits(m.match)
        end
        pos <= lastindex(s) && push!(parts, s[pos:end])
        length(parts) == 1 ? String(parts[1]) : h.span(parts...)
    end
    function HTMXObjects.markdown_text_run(::MentionRenderer, s::AbstractString,
                                           in_link::Bool, rules, context)
        in_link ? _strong_mentions(s) : markdown_text_run(
            DefaultMarkdownRenderer(), s, false, rules, context)
    end

    html = repr("text/html", render_markdown(
        "[hi @bob](https://x.example) and @ann, see https://y.example/z.";
        renderer=MentionRenderer()))
    @test contains(html, "<strong>@bob</strong>")
    @test contains(html, "@ann")
    @test !contains(html, "<strong>@ann</strong>")
    @test count("<a ", html) == 2
    @test contains(html, "<a href=\"https://y.example/z\">")
end

@testitem "render_markdown AST entry and parser_rules extend the walk" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    using CommonMark

    struct AtRule end
    function _parse_at(p::CommonMark.InlineParser, block::CommonMark.Node)
        m = match(r"^@@(.*?)@@", p)
        isnothing(m) && return false
        CommonMark.consume(p, m)
        child = CommonMark.Node(CommonMark.Code())
        child.literal = String(m.captures[1])
        CommonMark.append_child(block, child)
        return true
    end
    CommonMark.inline_rule(::AtRule) = CommonMark.Rule(_parse_at, 0.5, "@")

    # The AST entry renders what the text entry renders.
    src = "Load `data_path`, see https://s.example/a."
    via_text = repr("text/html", render_markdown(src))
    @test repr("text/html", render_markdown(markdown_parser()(src))) == via_text

    # The stock parser carries the GFM trio.
    @test contains(repr("text/html",
        render_markdown(markdown_parser()("| a |\n|---|\n| 1 |\n"))), "<thead>")

    # A custom rule parses end to end — and only when registered.
    @test contains(repr("text/html", render_markdown("say @@hi@@ ok";
        rules=MarkdownRule[], parser_rules=[AtRule()])), "<code>hi</code>")
    @test contains(repr("text/html",
        render_markdown("say @@hi@@ ok"; rules=MarkdownRule[])), "@@hi@@")

    # Overrides apply to parser-rule-produced nodes too.
    struct CodeRenderer2 <: MarkdownRenderer end
    HTMXObjects.markdown_node(::CodeRenderer2, ::CommonMark.Code, n, rules, context) =
        h.span(n.literal; class="custom-code")
    @test contains(repr("text/html", render_markdown("say @@hi@@ ok";
        rules=MarkdownRule[], parser_rules=[AtRule()], renderer=CodeRenderer2())),
        "<span class=\"custom-code\">hi</span>")
end

@testitem "decorated_link stays plain until its entry lands" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    attrs = e -> (; data_state=e.state, title=e.title)

    # No entry, no metadata: a plain anchor with the base class.
    plain = repr("text/html",
        decorated_link("r#1", "/i/1", nothing; class="app-ref", attrs=attrs))
    @test contains(plain, "<a href=\"/i/1\" class=\"app-ref\">r#1</a>")
    @test !contains(plain, "data-state")

    # A known entry merges its attrs in.
    entry = (; state="open", title="T")
    rich = repr("text/html",
        decorated_link("r#1", "/i/1", entry; class="app-ref", attrs=attrs))
    @test contains(rich, "data-state=\"open\"")
    @test contains(rich, "title=\"T\"")

    # An attrs closure may decline per entry with nothing.
    @test !contains(repr("text/html", decorated_link(
        "r#1", "/i/1", entry; class="app-ref", attrs=e -> nothing)), "data-state")

    # Anything else from attrs is an ArgumentError, not a confusing splat.
    @test_throws ArgumentError decorated_link(
        "r", "/u", entry; class="c", attrs=e -> "nope")

    # ?plain carries the stable link alone, decorated or not.
    @test HTMXObjects.to_markdown_string(decorated_link(
        "r#1", "/i/1", entry; class="c", attrs=attrs)) == "[r#1](/i/1)"
end

@testitem "decorated_link base attrs span the unknown/known gap" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    url = "https://github.com/o/r/issues/7"
    base = (; title=url, target="_blank", rel="noopener")
    attrs = e -> (; data_state=e.state, title="$(e.state): $(e.title)\n$url")

    # Unknown entry: base renders, so the full URL and target/rel survive first paint.
    plain = repr("text/html", decorated_link(
        "o/r#7", url, nothing; class="gh-ref", attrs=attrs, base=base))
    @test contains(plain, "title=\"$(url)\"")
    @test contains(plain, "target=\"_blank\"")
    @test contains(plain, "rel=\"noopener\"")
    @test !contains(plain, "data-state")

    # Known entry: base persists, and the entry's title wins the collision.
    entry = (; state="open", title="T")
    rich = repr("text/html", decorated_link(
        "o/r#7", url, entry; class="gh-ref", attrs=attrs, base=base))
    @test contains(rich, "data-state=\"open\"")
    @test contains(rich, "title=\"open: T\n$(url)\"")
    @test contains(rich, "target=\"_blank\"")

    # An attrs closure that declines still leaves base standing.
    declined = repr("text/html", decorated_link(
        "o/r#7", url, entry; class="gh-ref", attrs=e -> nothing, base=base))
    @test contains(declined, "title=\"$(url)\"")
    @test !contains(declined, "data-state")

    # ?plain still carries the stable link alone.
    @test HTMXObjects.to_markdown_string(decorated_link(
        "o/r#7", url, entry; class="c", attrs=attrs, base=base)) == "[o/r#7]($(url))"
end

@testitem "deferred decoration decorates once its batch lands" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    using DynamicObjects

    # Poll `f` until true (DynamicObjects' own background_cache.jl idiom):
    # errors loudly on timeout instead of asserting a bare false.
    function _await_landed(f; timeout=15.0)
        t0 = time()
        while true
            f() && return true
            time() - t0 > timeout &&
                error("timed out waiting for the decoration batch")
            sleep(0.005)
        end
    end

    # The builder records the keys of every call.
    built = String[]
    built_lock = ReentrantLock()
    cache = BackgroundCache{String,Any}(
        keys -> begin
            lock(() -> append!(built, keys), built_lock)
            Dict(k => (; state="open", title="Title $k") for k in keys)
        end; batch=50, ttl=600.0, unbuilt=nothing)
    rule = MarkdownRule(r"(\w+)#(\d+)", (m, ctx) -> begin
        key = "$(m.captures[1])#$(m.captures[2])"
        decorated_link(m.match, "/items/$(m.captures[2])", cache[key];
            class="app-ref", attrs=e -> (; data_state=e.state, title=e.title))
    end)
    src = "see repo#12 and repo#34"

    # First paint never waits: misses read unbuilt and kick one drain.
    @test !contains(
        repr("text/html", render_markdown(src; rules=[rule])), "data-state")

    # Both refs decorate once their batch lands, each key built exactly once.
    # `batch=50` bounds a call; it does not promise that misses read one after
    # another share it — with several threads the drain can claim the first
    # before the second arrives — so the test counts keys, not calls.
    _await_landed() do
        html = repr("text/html", render_markdown(src; rules=[rule]))
        contains(html, "Title repo#12") && contains(html, "Title repo#34")
    end
    @test sort(lock(() -> copy(built), built_lock)) == ["repo#12", "repo#34"]
    landed = repr("text/html", render_markdown(src; rules=[rule]))
    @test contains(landed, "data-state=\"open\"")
    @test contains(landed, "Title repo#12")

    # A failed batch keeps links plain; the next render retries and recovers.
    tries = Ref(0)
    flaky = BackgroundCache{String,Any}(
        keys -> begin
            tries[] += 1
            tries[] == 1 && error("boom")
            Dict(k => (; state="closed", title="Was $k") for k in keys)
        end; batch=50, ttl=600.0, unbuilt=nothing,
        backoff_base=0.0, backoff_max=0.01)
    flaky_rule = MarkdownRule(r"(\w+)#(\d+)", (m, ctx) -> begin
        key = "$(m.captures[1])#$(m.captures[2])"
        decorated_link(m.match, "/items/$(m.captures[2])", flaky[key];
            class="app-ref", attrs=e -> (; data_state=e.state, title=e.title))
    end)
    @test !contains(repr("text/html",
        render_markdown("see w#9"; rules=[flaky_rule])), "data-state")
    _await_landed() do
        contains(repr("text/html",
            render_markdown("see w#9"; rules=[flaky_rule])), "Was w#9")
    end
    @test tries[] == 2
end

@testitem "keyed subscriptions push refreshes to live streams only" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    subs = KeySubscriptions()
    bufa, bufb, bufc = IOBuffer(), IOBuffer(), IOBuffer()
    sa = SSEStream(bufa, HTTP.Request("GET", "/events"))
    sb = SSEStream(bufb, HTTP.Request("GET", "/events"))
    sc = SSEStream(bufc, HTTP.Request("GET", "/events"))

    @test subscribe_key!(subs, sa, "a#1") == "a#1"
    @test subscribe_key!(subs, sb, "a#1") == "a#1"
    @test subscribe_key!(subs, sc, "b#2") == "b#2"
    # The same stream twice is still one subscription.
    subscribe_key!(subs, sa, "a#1")

    @test invalidate_key!(subs, "a#1") == 2
    @test String(take!(bufa)) == "event: refresh-a#1\ndata: a#1\n\n"
    @test String(take!(bufb)) == "event: refresh-a#1\ndata: a#1\n\n"
    @test isempty(take!(bufc))
    @test invalidate_key!(subs, "nobody") == 0

    # A departed client is pruned: once every stream of a key is gone, the
    # key itself leaves the registry.
    close(sb)
    @test invalidate_key!(subs, "a#1") == 1
    @test String(take!(bufa)) == "event: refresh-a#1\ndata: a#1\n\n"
    @test isempty(take!(bufb))
    close(sa)
    @test invalidate_key!(subs, "a#1") == 0
    @test !haskey(subs.streams, "a#1")
    @test haskey(subs.streams, "b#2")

    @test unsubscribe_key!(subs, sc, "b#2")
    @test !unsubscribe_key!(subs, sc, "b#2")
    @test !unsubscribe_key!(subs, sc, "nobody")
    @test isempty(subs.streams)

    # Non-string keys ride `string`, and `event` is a prefix now.
    other = KeySubscriptions()
    bufo = IOBuffer()
    so = SSEStream(bufo, HTTP.Request("GET", "/events"))
    @test subscribe_key!(other, so, :k) == "k"
    @test invalidate_key!(other, "k") == 1
    @test String(take!(bufo)) == "event: refresh-k\ndata: k\n\n"
    @test invalidate_key!(other, "k"; event="tick") == 1
    @test String(take!(bufo)) == "event: tick-k\ndata: k\n\n"

    # Keys that would split an `hx-trigger` are escaped identically on the
    # push side (the fragment side asserts the same spelling below).
    @test subscribe_key!(other, so, "a,b [c]") == "a,b [c]"
    @test invalidate_key!(other, "a,b [c]") == 1
    @test String(take!(bufo)) == "event: refresh-a%2Cb%20%5Bc%5D\ndata: a,b [c]\n\n"

    @test_throws ArgumentError subscribe_key!(subs, sa, "")
    @test_throws ArgumentError invalidate_key!(subs, "")
    @test_throws ArgumentError invalidate_key!(subs, "a#1"; event="two words")
    @test_throws ArgumentError invalidate_key!(subs, "a#1"; event="")
end

@testitem "serve_key_feed! unsubscribes when its client leaves" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    subs = KeySubscriptions()
    sse = SSEStream(IOBuffer(), HTTP.Request("GET", "/events"))
    task = @async serve_key_feed!(sse, subs, "k#7"; poll=0.005)
    t0 = time()
    while !haskey(subs.streams, "k#7")
        time() - t0 > 15 && error("serve_key_feed! never subscribed")
        sleep(0.005)
    end
    @test invalidate_key!(subs, "k#7") == 1
    close(sse)
    @test fetch(task) === nothing
    @test isempty(subs.streams)
    @test_throws ArgumentError serve_key_feed!(sse, subs, "")
    @test_throws ArgumentError serve_key_feed!(sse, subs, "k"; poll=-1)
end

@testitem "serve_key_feed! multiplexes many keys onto one stream" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    subs = KeySubscriptions()
    buf = IOBuffer()
    sse = SSEStream(buf, HTTP.Request("GET", "/events"))
    task = @async serve_key_feed!(sse, subs, ["a#1", "b#2", "a#1"]; poll=0.005)
    t0 = time()
    while !(haskey(subs.streams, "a#1") && haskey(subs.streams, "b#2"))
        time() - t0 > 15 && error("serve_key_feed! never subscribed")
        sleep(0.005)
    end
    # One stream, subscribed twice over: each key's push reaches it, with
    # its own event name, and the duplicate subscription is one entry.
    @test length(subs.streams["a#1"]) == 1
    @test invalidate_key!(subs, "a#1") == 1
    @test String(take!(buf)) == "event: refresh-a#1\ndata: a#1\n\n"
    @test invalidate_key!(subs, "b#2") == 1
    @test String(take!(buf)) == "event: refresh-b#2\ndata: b#2\n\n"
    close(sse)
    @test fetch(task) === nothing
    @test isempty(subs.streams)
    @test_throws ArgumentError serve_key_feed!(sse, subs, String[])
    @test_throws ArgumentError serve_key_feed!(sse, subs, ["ok", ""])
    @test_throws ArgumentError serve_key_feed!(sse, subs, ["k"]; poll=-1)
end

@testitem "live_fragment subscribes and re-fetches through one div" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    node = live_fragment("gh:o/r#12", h.span("state: open");
        fragment_url="/card?key=gh%3Ao%2Fr%2312",
        events_url="/events?key=gh%3Ao%2Fr%2312")
    html = repr("text/html", node)
    @test contains(html, "hx-ext=\"sse\"")
    @test contains(html, "sse-connect=\"/events?key=gh%3Ao%2Fr%2312\"")
    @test contains(html, "hx-get=\"/card?key=gh%3Ao%2Fr%2312\"")
    @test contains(html, "hx-trigger=\"sse:refresh-gh:o/r#12\"")
    @test contains(html, "hx-swap=\"outerHTML\"")
    @test contains(html, "data-key=\"gh:o/r#12\"")
    @test contains(html, "<span>state: open</span>")
    @test !contains(html, "class=")
    @test !contains(html, " id=")

    custom = repr("text/html", live_fragment("k", "x";
        fragment_url="/f", events_url="/e", event="tick",
        swap="innerHTML", id="frag", class="card"))
    @test contains(custom, "hx-trigger=\"sse:tick-k\"")
    @test contains(custom, "hx-swap=\"innerHTML\"")
    @test contains(custom, "id=\"frag\"")
    @test contains(custom, "class=\"card\"")

    # Without `events_url` the fragment opens no stream of its own: it
    # keeps the keyed trigger and listens to an ancestor `live_region`.
    shared = repr("text/html", live_fragment("gh:o/r#12", h.span("state: open");
        fragment_url="/card?key=gh%3Ao%2Fr%2312"))
    @test contains(shared, "hx-ext=\"sse\"")
    @test !contains(shared, "sse-connect=")
    @test contains(shared, "hx-trigger=\"sse:refresh-gh:o/r#12\"")
    @test contains(shared, "data-key=\"gh:o/r#12\"")

    # Trigger-unsafe keys escape the same way the push frame does.
    escaped = repr("text/html", live_fragment("a,b [c]", "x"; fragment_url="/f"))
    @test contains(escaped, "hx-trigger=\"sse:refresh-a%2Cb%20%5Bc%5D\"")
    @test contains(escaped, "data-key=\"a,b [c]\"")

    @test contains(HTMXObjects.to_markdown_string(node), "state: open")

    @test_throws ArgumentError live_fragment("", "x";
        fragment_url="/f", events_url="/e")
    @test_throws ArgumentError live_fragment("k", "x";
        fragment_url="/f", events_url="/e", event="a b")
end

@testitem "live_region hosts many fragments on one stream" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    keys = ["gh:o/r#$i" for i in 1:22]
    frags = [live_fragment(k, "row $k"; fragment_url="/row?key=$k") for k in keys]
    html = repr("text/html", live_region("/events?key=a&key=b", frags...))
    # The snag's page shape: 22 fragments, exactly one stream.
    @test count("sse-connect=", html) == 1
    @test count("hx-trigger=\"sse:refresh-gh:o/r#", html) == 22
    @test count("data-key=\"gh:o/r#", html) == 22

    custom = repr("text/html", live_region("/e", "x"; id="panel", class="rows"))
    @test contains(custom, "id=\"panel\"")
    @test contains(custom, "class=\"rows\"")
    @test !contains(custom, "hx-get=")
    @test !contains(custom, "hx-trigger=")

    @test contains(HTMXObjects.to_markdown_string(
        live_region("/e", live_fragment("k", "body"; fragment_url="/f"))), "body")

    @test_throws ArgumentError live_region("")
end

@testitem "live_region discover mode renders a script-managed region" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    frags = [live_fragment(k, "row $k"; fragment_url="/row?key=$k") for k in ["a#1", "b#2"]]
    html = repr("text/html", live_region("/key_events", frags...; discover=true))
    # The runtime owns the connection: the base url carries no keys, and no
    # static `sse-connect` is emitted for the sse extension to open.
    @test contains(html, "data-htmxo-live-discover=\"\"")
    @test contains(html, "data-htmxo-live-base=\"/key_events\"")
    @test !contains(html, "sse-connect=")
    # The region div itself opts out of the sse extension (the fragments
    # keep their own `hx-ext`, which is inert without an `sse-connect`).
    m = match(r"<div[^>]*>", html)
    @test !isnothing(m) && !contains(m.match, "hx-ext=")
    @test count("data-key=\"", html) == 2
    @test count("hx-trigger=\"sse:refresh-", html) == 2

    custom = repr("text/html", live_region("/e", "x"; id="panel", class="rows", discover=true))
    @test contains(custom, "id=\"panel\"")
    @test contains(custom, "class=\"rows\"")
    @test contains(custom, "data-htmxo-live-discover=\"\"")

    # The default stays the static shape: still one stream, no marker.
    static = repr("text/html", live_region("/events?key=a", frags...))
    @test contains(static, "sse-connect=\"/events?key=a\"")
    @test !contains(static, "data-htmxo-live-discover")

    @test contains(HTMXObjects.to_markdown_string(
        live_region("/e", live_fragment("k", "body"; fragment_url="/f"); discover=true)), "body")

    @test_throws ArgumentError live_region("", "x"; discover=true)
end

@testitem "live_region_script ships the discover runtime" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    runtime = repr("text/html", live_region_script())
    @test startswith(runtime, "<script>")
    # Identity + idempotency: included twice, initialized once.
    @test contains(runtime, "window.htmxoLiveRegion")
    @test contains(runtime, "if (window.htmxoLiveRegion) return;")
    # Region discovery and key collection.
    @test contains(runtime, "data-htmxo-live-discover")
    @test contains(runtime, "data-htmxo-live-base")
    @test contains(runtime, "MutationObserver")
    @test contains(runtime, "htmx:afterSettle")
    # One reconnecting stream per region, keys as repeated params.
    @test contains(runtime, "EventSource")
    @test contains(runtime, "searchParams")
    # Dispatch through the fragment's own sse trigger (the static shape's call).
    @test contains(runtime, "htmx.trigger(f, 'sse:' + name, evt)")
    @test contains(runtime, "resync")

    # The shell carries the runtime, so discover regions work out of the box.
    @test contains(repr("text/html", htmx(h.p("body"))), "htmxoLiveRegion")
end

@testitem "keyed feed pushes refresh frames over a live stream" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server, :semantic] begin
    using Sockets

    const PUSH_SUBS = KeySubscriptions()

    @htmx struct KeyFeedApp
        @sse key_events(; key::Vector{String}=String[]) =
            serve_key_feed!(__sse__, PUSH_SUBS, key; poll=0.02)
        @get card(; key::String="") = live_fragment(key, h.span("body $key");
            fragment_url="/card?key=$(HTTP.URIs.escapeuri(key))",
            events_url="/key_events?key=$(HTTP.URIs.escapeuri(key))")
    end

    route!(KeyFeedApp())
    port = free_port()
    heartbeat = HTMXObjects._SSE_HEARTBEAT_SECONDS[]
    HTMXObjects._SSE_HEARTBEAT_SECONDS[] = 0.05
    serve(; port, async=true)
    try
        # The fragment route renders the subscribing div.
        r = HTTP.get("http://127.0.0.1:$port/card?key=a%231";
            status_exception=false, retry=false, readtimeout=60)
        @test r.status == 200
        card = String(r.body)
        @test contains(card, "sse-connect=\"/key_events?key=a%231\"")
        @test contains(card, "hx-trigger=\"sse:refresh-a#1\"")

        # A feed with no keys ends in the documented error stream (`done`,
        # never a silent no-op feed) and subscribes nothing.
        r = HTTP.get("http://127.0.0.1:$port/key_events";
            status_exception=false, retry=false, readtimeout=60)
        @test contains(HTTP.header(r, "Content-Type", ""), "text/event-stream")
        @test contains(String(r.body), "event: done")
        @test isempty(PUSH_SUBS.streams)

        # A connected client receives the pushed refresh frame.
        sock = Sockets.connect("127.0.0.1", port)
        write(sock, "GET /key_events?key=a%231 HTTP/1.1\r\nHost: localhost\r\n\r\n")
        @test contains(String(readavailable(sock)), "text/event-stream")
        t0 = time()
        while !haskey(PUSH_SUBS.streams, "a#1")
            time() - t0 > 15 && error("key feed never subscribed")
            sleep(0.005)
        end
        @test invalidate_key!(PUSH_SUBS, "a#1") == 1
        t0 = time()
        got = ""
        while !contains(got, "event: refresh-a#1")
            time() - t0 > 15 &&
                error("refresh frame never arrived: $(repr(got))")
            sleep(0.005)
            got *= String(readavailable(sock))
        end
        @test contains(got, "data: a#1")

        # Leaving unsubscribes the stream.
        close(sock)
        t0 = time()
        while haskey(PUSH_SUBS.streams, "a#1")
            time() - t0 > 15 && error("key feed never unsubscribed")
            sleep(0.01)
        end

        # One stream, two keys: each invalidation arrives under its own
        # event name, and the other key hears nothing.
        multi = Sockets.connect("127.0.0.1", port)
        write(multi, "GET /key_events?key=a%231&key=b%232 HTTP/1.1\r\nHost: localhost\r\n\r\n")
        @test contains(String(readavailable(multi)), "text/event-stream")
        t0 = time()
        while !(haskey(PUSH_SUBS.streams, "a#1") && haskey(PUSH_SUBS.streams, "b#2"))
            time() - t0 > 15 && error("multiplexed feed never subscribed")
            sleep(0.005)
        end
        @test invalidate_key!(PUSH_SUBS, "a#1") == 1
        t0 = time()
        mgot = ""
        while !contains(mgot, "event: refresh-a#1")
            time() - t0 > 15 &&
                error("multiplexed refresh frame never arrived: $(repr(mgot))")
            sleep(0.005)
            mgot *= String(readavailable(multi))
        end
        # Several heartbeats prove the stream is live and drained; the
        # other key's event must still be absent.
        sleep(0.3)
        mgot *= String(readavailable(multi))
        @test !contains(mgot, "refresh-b#2")
        @test invalidate_key!(PUSH_SUBS, "b#2") == 1
        t0 = time()
        while !contains(mgot, "event: refresh-b#2")
            time() - t0 > 15 &&
                error("second multiplexed frame never arrived: $(repr(mgot))")
            sleep(0.005)
            mgot *= String(readavailable(multi))
        end
        close(multi)
        t0 = time()
        while !isempty(PUSH_SUBS.streams)
            time() - t0 > 15 && error("multiplexed feed never unsubscribed")
            sleep(0.01)
        end
    finally
        HTMXObjects._SSE_HEARTBEAT_SECONDS[] = heartbeat
        terminate()
    end
end

@testitem "keyed feed accepts a reconnect re-subscription" setup=[HTMXOTestImports] tags=[:integration, :server, :semantic] begin
    using Sockets

    const RESUB_SUBS = KeySubscriptions()

    @htmx struct ResubApp
        @sse key_events(; key::Vector{String}=String[]) =
            serve_key_feed!(__sse__, RESUB_SUBS, key; poll=0.02)
    end

    route!(ResubApp())
    socket = listen(Sockets.localhost, 0)
    port = Int(getsockname(socket)[2])
    close(socket)
    heartbeat = HTMXObjects._SSE_HEARTBEAT_SECONDS[]
    HTMXObjects._SSE_HEARTBEAT_SECONDS[] = 0.05
    serve(; port, async=true)
    try
        open_feed(target) = begin
            sock = Sockets.connect("127.0.0.1", port)
            write(sock, "GET $target HTTP/1.1\r\nHost: localhost\r\n\r\n")
            @test contains(String(readavailable(sock)), "text/event-stream")
            sock
        end
        await(cond, what) = begin
            t0 = time()
            while !cond()
                time() - t0 > 15 && error(what)
                sleep(0.005)
            end
        end

        # The discover runtime's reconnect shape: stream 1 holds {a}; the key
        # set grows to {a, b}, so stream 2 subscribes the union before
        # stream 1's server task notices the disconnect.
        s1 = open_feed("/key_events?key=a%231")
        await(() -> haskey(RESUB_SUBS.streams, "a#1"), "first feed never subscribed")
        s2 = open_feed("/key_events?key=a%231&key=b%232")
        await(() -> haskey(RESUB_SUBS.streams, "b#2"), "reconnect never subscribed")

        # Transient overlap: both streams hear `a` until stream 1 is gone.
        @test length(RESUB_SUBS.streams["a#1"]) == 2
        @test invalidate_key!(RESUB_SUBS, "a#1") == 2
        got1, got2 = "", ""
        await(() -> (got1 *= String(readavailable(s1)); contains(got1, "event: refresh-a#1")),
            "first stream missed the overlapped push")
        await(() -> (got2 *= String(readavailable(s2)); contains(got2, "event: refresh-a#1")),
            "reconnect missed the overlapped push")

        # Stream 1 leaves; the server prunes it and the reconnect keeps both keys.
        close(s1)
        await(() -> length(get(RESUB_SUBS.streams, "a#1", [])) == 1,
            "dropped stream never unsubscribed")
        @test invalidate_key!(RESUB_SUBS, "b#2") == 1
        await(() -> (got2 *= String(readavailable(s2)); contains(got2, "event: refresh-b#2")),
            "reconnect missed its new key")
        close(s2)
        await(() -> isempty(RESUB_SUBS.streams), "reconnect never unsubscribed")
    finally
        HTMXObjects._SSE_HEARTBEAT_SECONDS[] = heartbeat
        terminate()
    end
end

@testitem "discover region subscribes a late-swapped fragment" setup=[HTMXOTestImports] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        discover_subs = KeySubscriptions()
        discover_revs = Dict{String,Int}()
        discover_feeds = Vector{String}[]
        discover_card_hits = Dict{String,Int}()
        discover_steps = String[]

        @htmx struct DiscoverBrowserApp
            @get index() = begin
                # Each step beacons its fragment text (or TIMEOUT), so a
                # failing run names every step that never refreshed. A
                # fragment is bumped only once htmx has processed it
                # (`htmx-added` is cleared as its triggers attach): a push
                # before that is lost on either region shape.
                driver = h.script(Raw("""
                    window.addEventListener('load', async function() {
                        // Resolves the predicate's value, or null after 5 s so
                        // one missed refresh cannot hide the steps after it.
                        function until(pred) {
                            var t0 = Date.now();
                            return new Promise(function(resolve) {
                                var t = setInterval(function() {
                                    var v = pred();
                                    if (v || Date.now() - t0 > 5000) { clearInterval(t); resolve(v || null); }
                                }, 25);
                            });
                        }
                        function ready(sel, text) {
                            return until(function() {
                                var el = document.querySelector(sel);
                                return el && !el.classList.contains('htmx-added') &&
                                    el.textContent.indexOf(text) >= 0 && el;
                            });
                        }
                        function bump(key) { return fetch('/bump?key=' + encodeURIComponent(key)); }
                        function step(name, el) {
                            var text = el ? el.textContent : 'TIMEOUT';
                            return fetch('/beacon?text=' + encodeURIComponent(name + ': ' + text));
                        }
                        await until(function() { return window.htmxoLiveRegion; });
                        // A late fragment with a NEW key: the region reconnects on the union.
                        document.getElementById('add-card').click();
                        await ready('[data-key="b#2"]', 'rev 0');
                        await bump('b#2');
                        await step('late', await ready('[data-key="b#2"]', 'rev 1'));
                        // Its outerHTML refresh is a NEW element with the same key.
                        await bump('b#2');
                        await step('again', await ready('[data-key="b#2"]', 'rev 2'));
                        // A late fragment whose key the stream already carries,
                        // through a load-triggered placeholder like a modal body.
                        document.getElementById('add-twin').click();
                        await ready('.twin', 'rev 0');
                        await bump('a#1');
                        await step('twin', await ready('.twin', 'rev 1'));
                        await step('card', await ready('.card[data-key="a#1"]', 'rev 1'));
                        await fetch('/beacon?text=done');
                    });
                    """))
                # Hand-built head: only the runtime, no `htmx()` shell — the
                # documented custom-head include must carry discover on its own.
                HTMLDocument(h.html(
                    h.head(
                        h.script(src="https://cdn.jsdelivr.net/npm/htmx.org@2.0.8/dist/htmx.min.js"),
                        h.script(src="https://cdn.jsdelivr.net/npm/htmx-ext-sse@2.2.4/dist/sse.min.js"),
                        live_region_script()),
                    h.body(
                        live_region("/events",
                            live_fragment("a#1", h.span("body a#1 rev 0");
                                fragment_url="/card?key=a%231", class="card");
                            id="discover-region", discover=true),
                        h.button("add card"; id="add-card",
                            hx_get=query_url(__self__/"card"; key="b#2"),
                            hx_target="#discover-region",
                            hx_swap="beforeend"),
                        h.button("add twin"; id="add-twin",
                            hx_get=query_url(__self__/"twin_slot"),
                            hx_target="#discover-region",
                            hx_swap="beforeend"),
                        driver)))
            end
            @get card(; key::String="") = begin
                discover_card_hits[key] = get(discover_card_hits, key, 0) + 1
                live_fragment(key, h.span("body $key rev $(get(discover_revs, key, 0))");
                    fragment_url="/card?key=$(HTTP.URIs.escapeuri(key))", class="card")
            end
            @get twin_slot() = h.div(; hx_get=query_url(__self__/"twin"; key="a#1"),
                hx_trigger="load", hx_swap="outerHTML")
            @get twin(; key::String="") = live_fragment(key,
                h.span("twin $key rev $(get(discover_revs, key, 0))");
                fragment_url="/twin?key=$(HTTP.URIs.escapeuri(key))", class="twin")
            @sse events(; key::Vector{String}=String[]) = begin
                push!(discover_feeds, sort!(copy(key)))
                serve_key_feed!(__sse__, discover_subs, key; poll=0.02)
            end
            # The bump waits for the subscription, so the push under test
            # cannot slip into the reconnect gap — the runtime resyncs on a
            # debounce, and the test would otherwise race it.
            @get bump(; key::String="") = begin
                t0 = time()
                while !haskey(discover_subs.streams, key)
                    time() - t0 > 10 && error("discover feed never subscribed $key")
                    sleep(0.02)
                end
                discover_revs[key] = get(discover_revs, key, 0) + 1
                invalidate_key!(discover_subs, key)
                "bumped $key"
            end
            # The driver beacons each refreshed fragment's text back: the
            # progress signal and the DOM proof in one request.
            @get beacon(; text::String="") = begin
                push!(discover_steps, text)
                "ok"
            end
        end

        route!(DiscoverBrowserApp())
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        heartbeat = HTMXObjects._SSE_HEARTBEAT_SECONDS[]
        HTMXObjects._SSE_HEARTBEAT_SECONDS[] = 0.05
        serve(; port, async=true)
        try
            # Pre-warm the page route so chrome's load stays fast.
            warm = HTTP.get("http://127.0.0.1:$port/";
                status_exception=false, retry=false, readtimeout=60)
            @test warm.status == 200
            # No `--virtual-time-budget`: virtual time freezes while a
            # stream is open, so the budget never expires. Wall clock +
            # driver beacon instead; chrome dies on the beacon or the
            # deadline below.
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    t0 = time()
                    while !("done" in discover_steps) && time() - t0 < 60
                        sleep(0.1)
                    end
                finally
                    # Chrome may have exited on its own; a dead-process
                    # kill is a no-op.
                    if process_running(proc)
                        try kill(proc) catch _ end
                    end
                end
            end
            # Every fragment refreshed to the pushed revision: a late card on a
            # new key (reconnect), the same card again after its own swap, and
            # a late fragment on a key the stream already carried, beside the
            # original fragment on that key.
            @test discover_steps == ["late: body b#2 rev 1", "again: body b#2 rev 2",
                "twin: twin a#1 rev 1", "card: body a#1 rev 1", "done"]
            # The runtime opened one stream per key set, not one per card.
            @test !isempty(discover_feeds) && discover_feeds[1] == ["a#1"]
            @test any(==(["a#1", "b#2"]), discover_feeds)
            # The late card rendered once on swap and re-fetched on each push.
            @test get(discover_card_hits, "b#2", 0) == 3
        finally
            HTMXObjects._SSE_HEARTBEAT_SECONDS[] = heartbeat
            terminate()
        end
    end
end

@testitem "discover region reopens a refused stream with backoff" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        refused_subs = KeySubscriptions()
        refused_revs = Dict{String,Int}()
        refused_steps = String[]
        # A gateway in front of the app: the next `refuse[]` stream connects
        # get `503` (a negative count refuses every one), as while the app
        # restarts. Every connect is recorded with its time and status; probes
        # pass through to the app, which answers them `204`.
        refuse = Ref(2)
        connects = Tuple{Float64,Int}[]
        probes = Int[]
        loads = Ref(0)
        feed = Ref{Any}(nothing)
        gateway = handler -> function (req)
            path = HTTP.URI(req.target).path
            path == "/" && (loads[] += 1)
            path == "/rr_events" || return handler(req)
            if !isempty(HTTP.header(req, "X-HTMXO-Probe", ""))
                response = handler(req)
                push!(probes, response.status)
                return response
            end
            if refuse[] != 0
                refuse[] > 0 && (refuse[] -= 1)
                push!(connects, (time(), 503))
                return HTTP.Response(503, "restarting")
            end
            push!(connects, (time(), 200))
            handler(req)
        end

        @htmx struct RefusedDiscoverApp
            @get index() = begin
                driver = h.script(Raw("""
                    window.addEventListener('load', async function() {
                        function until(pred) {
                            var t0 = Date.now();
                            return new Promise(function(resolve) {
                                var t = setInterval(function() {
                                    var v = pred();
                                    if (v || Date.now() - t0 > 15000) { clearInterval(t); resolve(v || null); }
                                }, 25);
                            });
                        }
                        function ready(text) {
                            return until(function() {
                                var el = document.querySelector('.card');
                                return el && !el.classList.contains('htmx-added') &&
                                    el.textContent.indexOf(text) >= 0 && el;
                            });
                        }
                        function step(name, el) {
                            var text = el ? el.textContent : 'TIMEOUT';
                            return fetch('/rr_beacon?text=' + encodeURIComponent(name + ': ' + text));
                        }
                        async function refusals() {
                            return parseInt(await (await fetch('/rr_refusals')).text(), 10);
                        }
                        await until(function() { return window.htmxoLiveRegion; });
                        // The first two connects are refused: the region reopens
                        // by itself, and a push then reaches the fragment.
                        await fetch('/rr_bump?key=a%231');
                        await step('reopened', await ready('rev 1'));
                        // The open stream drops as in a restart, and the
                        // browser's own reconnect is refused.
                        await fetch('/rr_drop?n=1');
                        await fetch('/rr_bump?key=a%231');
                        await step('dropped', await ready('rev 2'));
                        // Every connect is refused; removing the region while
                        // its retry is pending ends the retries. Three
                        // refusals came before; the fourth is this drop's.
                        await fetch('/rr_drop?n=-1');
                        var t0 = Date.now();
                        while (await refusals() < 4 && Date.now() - t0 < 15000)
                            await new Promise(function(r) { setTimeout(r, 25); });
                        document.getElementById('region').remove();
                        await fetch('/rr_beacon?text=removed');
                    });
                    """))
                htmx(h.main(live_region("/rr_events",
                        live_fragment("a#1", h.span("a#1 rev 0");
                            fragment_url="/rr_card?key=a%231", class="card");
                        id="region", discover=true)),
                    driver; assets=:vendor, hyperscript_version=nothing,
                    preload_version=nothing, compose=false, thread=false)
            end
            @get rr_card(; key::String="") = live_fragment(key,
                h.span("$key rev $(get(refused_revs, key, 0))");
                fragment_url="/rr_card?key=$(HTTP.URIs.escapeuri(key))", class="card")
            @sse rr_events(; key::Vector{String}=String[]) = begin
                feed[] = __sse__
                serve_key_feed!(__sse__, refused_subs, key; poll=0.02)
            end
            # Waits for the subscription, so the push under test cannot slip
            # into a reconnect gap.
            @get rr_bump(; key::String="") = begin
                t0 = time()
                while !haskey(refused_subs.streams, key)
                    time() - t0 > 20 && error("discover feed never resubscribed $key")
                    sleep(0.02)
                end
                refused_revs[key] = get(refused_revs, key, 0) + 1
                invalidate_key!(refused_subs, key)
                "bumped $key"
            end
            # Ends the open stream from the server and refuses the next `n`
            # connects; returns once the old feed has unsubscribed.
            @get rr_drop(; n::Int=1) = begin
                refuse[] = n
                close(feed[])
                t0 = time()
                while haskey(refused_subs.streams, "a#1")
                    time() - t0 > 10 && error("discover feed never unsubscribed")
                    sleep(0.02)
                end
                "dropped"
            end
            @get rr_refusals() = string(count(c -> c[2] == 503, connects))
            @get rr_beacon(; text::String="") = (push!(refused_steps, text); "ok")
        end

        vendorfiles()
        route!(RefusedDiscoverApp())
        port = free_port()
        heartbeat = HTMXObjects._SSE_HEARTBEAT_SECONDS[]
        HTMXObjects._SSE_HEARTBEAT_SECONDS[] = 0.05
        serve(; port, async=true, middleware=[gateway])
        try
            @test HTTP.get("http://127.0.0.1:$port/";
                status_exception=false, retry=false, readtimeout=60).status == 200
            loads[] = 0
            removed_at = Ref(NaN)
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/`
                proc = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    t0 = time()
                    while !("removed" in refused_steps) && time() - t0 < 90
                        sleep(0.05)
                    end
                    removed_at[] = time()
                    # Longer than any retry pending at the removal (≤ 1 s).
                    sleep(3)
                finally
                    process_exited(proc) || kill(proc)
                    wait(proc)
                end
            end
            @test refused_steps == ["reopened: a#1 rev 1", "dropped: a#1 rev 2", "removed"]
            statuses = last.(connects)
            times = first.(connects)
            @test length(statuses) >= 6
            if length(statuses) >= 6
                # Two refusals, then the reopen; one refusal after the drop,
                # then the reopen; then refusals until the region was removed.
                @test statuses[1:5] == [503, 503, 200, 503, 200]
                @test all(==(503), statuses[6:end])
                # Backoff doubles across consecutive refusals (500 ms, 1 s) ...
                @test times[2] - times[1] >= 0.4
                @test times[3] - times[2] >= 0.9
                # ... and restarts at 500 ms once a stream has opened (a count
                # kept across the open would wait 2 s).
                @test 0.4 <= times[5] - times[4] < 1.5
            end
            # No connect after the region was removed.
            @test all(<(removed_at[] + 0.3), times)
            # The probe reached the app and got 204, so the page never reloaded.
            @test !isempty(probes) && all(==(204), probes)
            @test loads[] == 1
        finally
            HTMXObjects._SSE_HEARTBEAT_SECONDS[] = heartbeat
            terminate()
        end
    end
end

@testitem "a mounted semantic card survives the response pipeline" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path; headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    route!(SemanticCardPageApp())

    html = String(drive("/").body)
    @test count("type=\"radio\" name=\"model\"", html) == 3
    @test count("<article class=\"htmxo-semantic-card-body\">", html) == 3

    # The cards sit INSIDE the generated `<form>`, and markdown drops chrome
    # subtrees. A semantic node is exempt, so the facts still arrive — this is
    # the assertion `repr(mime, semantic_card(value))` cannot make.
    markdown_response = drive("/?markdown")
    @test contains(HTTP.header(markdown_response, "Content-Type", ""), "text/markdown")
    markdown = String(markdown_response.body)
    @test contains(markdown, "### Model model_1")
    @test contains(markdown, "### Model model_3")
    @test count("- **family:** test family", markdown) == 3
    # The semantic TREE is projected, so a code fence keeps its language and a
    # status keeps its state rather than being recovered from emitted markup.
    @test contains(markdown, "```stan\nresponse ~ payload 1\n```")
    @test contains(markdown, "✓ **available** — Sampling available")
    @test contains(markdown, "! **blocked**") == false
    # Consecutive cards stay separate blocks.
    @test !contains(markdown, "Sampling available### Model model_2")
    # The control itself is still chrome, and still dropped.
    @test !contains(markdown, "type=\"radio\"")
    @test !contains(markdown, "<input")
    @test !contains(markdown, "<form")
    # The hand-rolled control panel is not what is carrying this body.
    @test contains(markdown, "Hand-rolled panel")

    # `?plain` reaches the same markdown projection.
    @test contains(String(drive("/?plain").body), "### Model model_1")

    # HXML is a NODE projection with no negotiated arm in the response
    # pipeline: the route answers with its ordinary HTML page. Asserting this
    # keeps the documented surface honest rather than implying reachability.
    hxml_request = drive("/"; headers=["Accept" => "application/vnd.hyperview+xml"])
    @test contains(HTTP.header(hxml_request, "Content-Type", ""), "text/html")
    @test contains(String(hxml_request.body), "type=\"radio\"")
    @test startswith(
        repr("application/vnd.hyperview+xml",
             semantic_card(DomainNode(:model_1, "payload 1"))),
        "<view style=\"article htmxo-semantic-card-body\">")
end

@testitem "a node-valued @param resolves through its live option domain" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path) = begin
        req = HTTP.Request("GET", path, Pair{String,String}[], UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    route!(DomainParamRoot())

    node = DomainNode(:real_survey, "survey")
    @test HTMXObjects.option_wire_value(node) === :real_survey
    @test query_url("/next"; node) == "/next?node=real_survey"
    option_html = repr("text/html", soption("Survey"; value=node))
    @test contains(option_html, "value=\"real_survey\"")
    @test !contains(option_html, "DomainNode")

    # The same wire identity reaches the generated shared control when the
    # declared domain belongs to an `@param`, not an operation argument.
    semantic_html = repr("text/html", semantic_app(DomainParamRoot()))
    @test contains(semantic_html, "name=\"node\" value=\"synthetic_depot\"")
    @test !contains(semantic_html, "value=\"Main.")

    # Production may deliberately place one operation from a graph whose
    # indexed descendants are not selected yet. The standalone renderer owns
    # one local context group; it needs no application-supplied selector.
    custom_app = SemanticNodeParamApp()
    custom_html = repr("text/html", operation_form(custom_app, :index))
    @test count("class=\"htmxo-semantic-context\"", custom_html) == 1
    @test count("class=\"htmxo-choice-list\"", custom_html) == 1
    @test count("type=\"radio\" name=\"model\"", custom_html) == 13
    @test count("name=\"model\"", custom_html) == 13
    @test contains(custom_html, "value=\"model_1\"")
    @test contains(custom_html, "value=\"model_13\"")
    @test contains(custom_html, ">Model 1</span>")
    @test contains(custom_html, ">Model 13</span>")
    @test !contains(custom_html, ">model_1</span>")
    @test !contains(custom_html, "type=\"hidden\" name=\"model\"")
    @test !contains(custom_html, "hx-include=")
    @test !contains(custom_html, "hx-push-url=")

    # Rich choices are an explicit presentation policy. The option value owns
    # one semantic article through its text/html renderer; the framework keeps
    # the concise OptionRecord label as the exact accessible radio name and
    # owns all native choice state.
    cards_html = repr("text/html", operation_form(
        custom_app, :index; presentation=:cards))
    @test count("type=\"radio\" name=\"model\"", cards_html) == 13
    @test count("class=\"htmxo-semantic-card\"", cards_html) == 13
    @test count("<article class=\"htmxo-semantic-card-body\">", cards_html) == 13
    @test !contains(cards_html, "<select")
    @test contains(cards_html, "aria-label=\"Model 1\"")
    @test contains(cards_html, "aria-label=\"Model 13\"")
    @test contains(cards_html, "<header><strong>Model model_1</strong></header>")
    @test contains(cards_html,
                   "<pre><code class=\"language-stan\">response ~ payload 13</code></pre>")
    @test contains(cards_html, "!\u00a0blocked")
    @test contains(cards_html, "Sampling blocked")
    @test occursin(
        r"<div class=\"htmxo-semantic-card\" data-rich=\"true\"><input id=\"([^\"]+)\"[^>]+aria-label=\"Model 1\"[^>]*><label for=\"\1\"[^>]*>.*?</label><article class=\"htmxo-semantic-card-body\">"s,
        cards_html,
    )
    @test !contains(cards_html, " style=")
    @test all(!contains(label.match, "<article>") for label in
              eachmatch(r"<label[^>]*>.*?</label>"s, cards_html))

    selected_model = last(collect(custom_app.catalogue))
    selected_cards = repr("text/html", operation_form(
        custom_app, :index; values=(model=selected_model,), navigate=true,
        presentation=:cards))
    @test occursin(
        r"<input[^>]+value=\"model_13\"[^>]+checked=\"true\"",
        selected_cards,
    )
    @test contains(selected_cards, "method=\"get\"")
    @test contains(selected_cards, "action=\"/\"")
    @test !contains(selected_cards, "hx-get=")

    # Values without a rich renderer retain useful concise fallback content;
    # help and disabled metadata remain owned by the generated native input.
    fallback_cards = repr("text/html", operation_form(
        SemanticApp(:north), :run; presentation=:cards))
    @test contains(fallback_cards, "class=\"htmxo-semantic-card\" data-rich=\"false\"")
    @test contains(fallback_cards, "<span>Safe</span></label>")
    @test contains(fallback_cards, "aria-label=\"Safe\"")
    @test contains(fallback_cards, "title=\"Full checks\"")
    @test occursin(
        r"<input[^>]+value=\"unsafe\"[^>]+disabled=\"true\"",
        fallback_cards,
    )
    @test_throws ArgumentError operation_form(
        custom_app, :index; presentation=:tiles)

    navigating_html = repr("text/html", operation_form(
        custom_app, :index; navigate=true))
    @test count("class=\"htmxo-semantic-context\"", navigating_html) == 1
    @test count("type=\"radio\" name=\"model\"", navigating_html) == 13
    @test contains(navigating_html, ">Model 1</span>")
    @test contains(navigating_html, "value=\"model_13\"")
    @test contains(navigating_html, "method=\"get\"")
    @test contains(navigating_html, "action=\"/\"")
    @test !contains(navigating_html, "hx-get=")
    @test !contains(navigating_html, "hx-push-url=")
    @test !contains(navigating_html, "__htmxo_")
    @test !contains(navigating_html, "type=\"hidden\" name=\"model\"")

    custom_history_html = repr("text/html", operation_form(
        custom_app, :index; hx_push_url="/chosen-model"))
    @test contains(custom_history_html, "hx-push-url=\"/chosen-model\"")
    @test contains(custom_history_html, "hx-get=\"/\"")
    @test_throws ArgumentError operation_form(
        SemanticApp(:north).nested, :execute; verb=:POST, navigate=true)
    @test_throws ArgumentError operation_form(
        custom_app, :index; navigate=true, hx_push_url="/history-only")
    @test_throws ArgumentError operation_form(
        custom_app, :index; navigate=true, context_selector="#external")
    @test_throws ArgumentError operation_form(
        custom_app, :index; navigate=true, shared_context=(:model,))
    @test_throws ArgumentError semantic_app(custom_app)

    response = drive("/?source=survey&node=real_survey")
    @test response.status == 200
    body = String(response.body)
    @test contains(body, "node=real_survey")
    @test contains(body, "payload=survey")

    # A value submitted from an older rendering does not fall through to an
    # impossible `parse(AbstractDomainNode, ...)`; it remains a bad request.
    stale = drive("/?source=depot&node=real_survey")
    @test stale.status == 400
    @test contains(String(stale.body), "Bad Request")
end

@testitem "rich semantic card surface selects its native radio in a browser" setup=[HTMXOTestFixtures, HTMXOTestImports, ChromeDump] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error(
            "HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        cards = operation_form(SemanticNodeParamApp(), :index;
                               presentation=:cards, navigate=true)
        driver = h.script(Raw("""
            window.addEventListener('load', function() {
                var card = document.querySelectorAll('.htmxo-semantic-card')[12];
                var input = card.querySelector(':scope > input[type="radio"]');
                var heading = card.querySelector(':scope > article header');
                heading.scrollIntoView({block: 'center'});
                var rect = heading.getBoundingClientRect();
                var target = document.elementFromPoint(
                    rect.left + rect.width / 2,
                    rect.top + rect.height / 2
                );
                document.body.dataset.cardHitTarget = target.tagName.toLowerCase();
                target.click();
                document.body.dataset.cardChecked = input.checked ? 'true' : 'false';
                document.body.dataset.cardValue = input.value;
            });
            """))
        page = repr("text/html", htmx(cards, driver;
            htmx_version=nothing,
            hyperscript_version=nothing,
            pico_version=nothing,
            feedback=false,
            compose=false,
            overlay=false,
        ))

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # String-host `serve!`: the `Sockets.localhost` spelling has no
        # method under HTTP 2.x.
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            HTTP.URI(req.target).path == "/" || return HTTP.Response(404)
            HTTP.Response(200, ["Content-Type" => "text/html"], page)
        end

        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=2000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            @test contains(dom, "data-card-hit-target=\"label\"")
            @test contains(dom, "data-card-checked=\"true\"")
            @test contains(dom, "data-card-value=\"model_13\"")
        finally
            close(server)
        end
    end
end

@testitem "native operation navigation rebuilds the selected page shell" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    drive(path; headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers, UInt8[])
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    app = SemanticNodeParamApp(; __prefix__="/model")
    form_html = repr("text/html", operation_form(app, :index; navigate=true))
    @test contains(form_html, "method=\"get\"")
    @test occursin(r"action=\"/model/?\"", form_html)
    @test !contains(form_html, "hx-get=")
    @test !contains(form_html, "hx-push-url=")

    route!(app; prefix="/model")
    selected = drive("/model?model=model_2")
    @test selected.status == 200
    selected_html = String(selected.body)
    @test contains(selected_html, "model=model_2")
    @test contains(selected_html, "Pipeline")
    @test contains(selected_html, "href=\"/pipeline?model=model_2\"")

    # An HTMX request returns only the operation fragment. Native form
    # submission deliberately omits HX-Request so the selected request reaches
    # __page__ and rebuilds shell links from the selected model.
    fragment = drive("/model?model=model_2";
                     headers=["HX-Request" => "true"])
    @test fragment.status == 200
    @test contains(String(fragment.body), "model=model_2")
    @test !contains(String(fragment.body), "Pipeline")
end

@testitem "a typed computed property is not a mount, and its domain is proven" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: semantic_descriptor, semantic_graph_view

    # The guard: `paginate::Bool = false` is a property, not a child to descend
    # into. Registering it as a mount would put `Bool`'s (nonexistent) routes
    # under `/paginate`.
    paths = [route.path for route in HTMXObjects.reflect(BoolPropRoot)]
    @test paths == ["/"]
    @test !any(path -> contains(path, "paginate"), paths)

    graph = semantic_descriptor(BoolPropRoot).graph
    @test isempty(graph.children)

    # It still appears as a PROPERTY, with a domain DynamicObjects proved
    # rather than one anybody declared — a real two-option control, not
    # "unrestricted".
    descriptor = only(filter(p -> p.name === :paginate, graph.properties))
    domain = get(descriptor, :domain, nothing)
    @test !isnothing(domain)
    @test domain.kind === :static
    # Options are RECORDS, not bare values: each carries the value plus the
    # label a control renders. Both halves matter — the value is what selects,
    # the label is what a human reads.
    @test Set(option.value for option in domain.options) == Set([false, true])
    @test Set(option.label for option in domain.options) == Set(["false", "true"])

    rendered = repr("text/html", semantic_graph_view(BoolPropRoot))
    @test contains(rendered, "paginate")
    @test contains(rendered, "static")
end

# ── Default operation status roots ───────────────────────────────────────────
# An ordinary `@get` route whose body reads a slow nested DynamicObjects indexed
# property. There is no progress marker here: DynamicObjects supplies the
# structural status roots, while OperationPolicy(:auto) supplies the default
# non-blocking operation transport. Ordinary Julia calls, helpers, and loops
# remain ordinary and are not implicitly rewritten.
@testmodule HTMXOPropertyScopedFixtures begin
using HTMXObjects

export PropertyScopedRoute, PropertyScopedFastRoute, PropertyScopedFailRoute,
    PropertyScopedLabelRoute, property_gate, property_label_gate,
    progress_descendants

# The leaf blocks on this until the test releases it, so "the request came back
# with the work still in flight" is asserted deterministically rather than by
# racing a `sleep` against JIT compilation. Only the gated item touches it —
# the other items use routes that never wait, so items stay independent even
# when TestItemRunner runs them in one process.
const property_gate = Ref(Base.Event())

@htmx struct PropertyScopedDeep
    "Deep leaf work"
    deep(k) = (wait(property_gate[]); 10k)
end

@htmx struct PropertyScopedMiddle
    @include deep_child = PropertyScopedDeep()
    "Middle work"
    middle(k) = deep_child.deep(k) + 1
end

@htmx struct PropertyScopedRoute
    @include mid = PropertyScopedMiddle()
    "Slow page"
    @get slow(k::Int) = h.p(string(mid.middle(k)))
end

const property_label_gate = Ref(Base.Event())

@htmx struct PropertyScopedLabelRoute
    "Transpiling prepared example"
    @get index() = (wait(property_label_gate[]); h.p("done"))
end

# Same shape, no gate: used where the test needs the work to finish.
@htmx struct PropertyScopedFastDeep
    "Deep leaf work"
    deep(k) = 10k
end

@htmx struct PropertyScopedFastMiddle
    @include deep_child = PropertyScopedFastDeep()
    "Middle work"
    middle(k) = deep_child.deep(k) + 1
end

@htmx struct PropertyScopedFastRoute
    @include mid = PropertyScopedFastMiddle()
    "Slow page"
    @get slow(k::Int) = h.p(string(mid.middle(k)))
end

@htmx struct PropertyScopedFailRoute
    "Failing leaf"
    boom(k) = error("nested boom $k")
    "Failing page"
    @get bad(k::Int) = h.p(string(boom(k)))
end

function progress_descendants(node, acc=String[])
    for child in node.children
        push!(acc, child.impl.description)
        progress_descendants(child, acc)
    end
    acc
end
end # @testmodule HTMXOPropertyScopedFixtures

@testmodule HTMXOPollIdentityFixtures begin
using HTMXObjects

export PollIdentityRoute, reset_poll_identity!, poll_identity_count,
    release_poll_identity!

const poll_identity_lock = ReentrantLock()
const poll_identity_gates = Base.Event[]

function reset_poll_identity!()
    lock(poll_identity_lock)
    try
        empty!(poll_identity_gates)
    finally
        unlock(poll_identity_lock)
    end
end

poll_identity_count() = lock(poll_identity_lock) do
    length(poll_identity_gates)
end

function release_poll_identity!(index)
    gate = lock(poll_identity_lock) do
        poll_identity_gates[index]
    end
    notify(gate)
end

function poll_identity_work(id)
    gate, sequence = lock(poll_identity_lock) do
        gate = Base.Event()
        push!(poll_identity_gates, gate)
        gate, length(poll_identity_gates)
    end
    wait(gate)
    h.p("poll:$id:$sequence")
end

@htmx struct PollIdentityRoute
    @get poll_identity(id::Int) = poll_identity_work(id)
end
end # @testmodule HTMXOPollIdentityFixtures

@testitem "polling operation identity survives fresh roots and stays bounded" setup=[HTMXOPollIdentityFixtures, HTMXOTestImports] tags=[:integration, :semantic] begin
    import HTMXObjects: _OperationPollEntry, _OPERATION_POLL_LIMIT,
        _OPERATION_POLL_TTL, _clear_operation_polls!,
        _new_operation_poll_token, _operation_poll_now, _operation_poll_snapshot,
        _retain_operation_poll!

    function drive(target; session="session-a")
        request = HTTP.Request("GET", target,
            ["HX-Request" => "true", "X-Session" => session], UInt8[])
        handler = first(HTTP.Handlers.gethandler(
            HTMXObjects.ROUTER, request))
        @test handler !== HTTP.Handlers.default404
        response = handler(request)
        body = String(response.body)
        # A poll's last answer carries the stop-polling status 286.
        @test response.status == (contains(target, "__htmxo_poll=1") &&
            !contains(body, "hx-trigger=\"every ") ? 286 : 200)
        body
    end

    running(body) = contains(body, "hx-trigger=\"every ")
    function poll_url(body)
        found = match(Regex("hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\""),
                      body)
        @test !isnothing(found)
        replace(only(found.captures), "&amp;" => "&")
    end
    function poll_token(target)
        found = match(r"__htmxo_operation=([^&]+)", target)
        @test !isnothing(found)
        only(found.captures)
    end
    function settle(target; session="session-a")
        body = drive(target; session)
        for _ in 1:100
            running(body) || return body
            sleep(0.05)
            body = drive(target; session)
        end
        body
    end

    _clear_operation_polls!()
    reset_poll_identity!()
    try
        # A session key is part of the retained operation's identity, while the
        # opaque token keeps two same-route, same-argument runs independent.
        provider = RootProvider(
            scope=:session,
            key=req -> HTTP.header(req, "X-Session", ""),
        )
        route!(PollIdentityRoute(); root_provider=provider)

        first_body = drive("/poll_identity/7")
        second_body = drive("/poll_identity/7")
        @test running(first_body)
        @test running(second_body)
        first_url = poll_url(first_body)
        second_url = poll_url(second_body)
        @test first_url != second_url
        first_token = poll_token(first_url)
        second_token = poll_token(second_url)
        @test occursin(r"^[0-9a-f]{64}$", first_token)
        @test occursin(r"^[0-9a-f]{64}$", second_token)

        # Each bearer capability comes directly from OS randomness. A
        # process-wide nonce plus a visible counter would share this prefix and
        # let the first client enumerate every later operation.
        sample = [_new_operation_poll_token() for _ in 1:32]
        @test length(unique(sample)) == length(sample)
        @test all(token -> occursin(r"^[0-9a-f]{64}$", token), sample)
        @test length(unique(first(token, 32) for token in sample)) ==
              length(sample)
        @test timedwait(() -> poll_identity_count() == 2, 10.0;
                        pollint=0.01) === :ok
        @test length(_operation_poll_snapshot()) == 2

        # A token is a resumption hint, not a capability by itself. Route
        # arguments and provider scope/key are checked before the retained IP
        # is resumed — and a poll that cannot resume heals by re-executing
        # fresh with the poll request's current args instead of failing.
        wrong_arg = replace(first_url, "/poll_identity/7?" => "/poll_identity/8?")
        healed_arg_body = drive(wrong_arg)
        @test running(healed_arg_body)
        healed_arg_url = poll_url(healed_arg_body)
        @test poll_token(healed_arg_url) != first_token
        @test startswith(healed_arg_url, "/poll_identity/8?")
        healed_session_body = drive(first_url; session="session-b")
        @test running(healed_session_body)
        healed_session_url = poll_url(healed_session_body)
        @test poll_token(healed_session_url) != first_token
        # The heals spawn asynchronously: the poller returns before the fresh
        # computes start, so wait for the spawns like the initial pair above.
        @test timedwait(() -> poll_identity_count() == 4, 10.0;
                        pollint=0.01) === :ok
        @test length(_operation_poll_snapshot()) == 4
        # The mismatches healed their own routes; the original operation is
        # untouched and still resumes on its own token.
        @test running(drive(first_url))

        release_poll_identity!(1)
        first_done = settle(first_url)
        @test !running(first_done)
        @test contains(first_done, "poll:7:1")
        @test length(_operation_poll_snapshot()) == 3
        @test running(drive(second_url))

        release_poll_identity!(2)
        second_done = settle(second_url)
        @test !running(second_done)
        @test contains(second_done, "poll:7:2")
        @test length(_operation_poll_snapshot()) == 2

        # The heals converge: each settles on its own fresh token, computing
        # with the CURRENT args (id=8, not the creation id=7).
        release_poll_identity!(3)
        healed_arg_done = settle(healed_arg_url)
        @test !running(healed_arg_done)
        @test contains(healed_arg_done, "poll:8:3")
        @test length(_operation_poll_snapshot()) == 1
        release_poll_identity!(4)
        healed_session_done = settle(healed_session_url; session="session-b")
        @test !running(healed_session_done)
        @test contains(healed_session_done, "poll:7:4")
        @test isempty(_operation_poll_snapshot())

        # An abandoned operation expires even if its producer is still alive —
        # and a poll past that expiry heals instead of failing.
        reset_poll_identity!()
        abandoned = drive("/poll_identity/9")
        abandoned_url = poll_url(abandoned)
        @test timedwait(() -> poll_identity_count() == 1, 10.0;
                        pollint=0.01) === :ok
        future = _operation_poll_now() + _OPERATION_POLL_TTL + 1
        @test isempty(_operation_poll_snapshot(; now=future))
        expired_body = drive(abandoned_url)
        @test running(expired_body)
        expired_url = poll_url(expired_body)
        @test poll_token(expired_url) != poll_token(abandoned_url)
        @test timedwait(() -> poll_identity_count() == 2, 10.0;
                        pollint=0.01) === :ok
        release_poll_identity!(1)
        release_poll_identity!(2)
        expired_done = settle(expired_url)
        @test !running(expired_done)
        @test contains(expired_done, "poll:9:2")
        @test isempty(_operation_poll_snapshot())

        # Capacity is liveness-aware: >256 active entries are retained without
        # evicting live work, while stale entries idle past the active grace
        # are evicted once above the soft limit (see also
        # test/operation_poll_capacity.jl).
        _clear_operation_polls!()
        now = _operation_poll_now()
        request = HTTP.Request("GET", "/capacity")
        for index in 1:(_OPERATION_POLL_LIMIT + 1)
            token = "capacity-$index"
            touched = now + index / 1000
            entry = _OperationPollEntry(
                token, (; index), nothing, (), (;), nothing, nothing,
                request, touched, touched)
            _retain_operation_poll!(entry; now=touched)
        end
        retained = _operation_poll_snapshot(; now=now + 1.0)
        @test length(retained) == _OPERATION_POLL_LIMIT + 1
        @test haskey(retained, "capacity-1")
        @test haskey(retained, "capacity-$(_OPERATION_POLL_LIMIT + 1)")
        # Once the oldest entries have gone idle past the active grace, a newer
        # entry evicts them back down to the soft limit.
        stale_now = now + HTMXObjects._OPERATION_POLL_IDLE_EVICT + 1.0
        extra = _OperationPollEntry(
            "capacity-stale-trigger", (; index=0), nothing, (), (;),
            nothing, nothing, request, stale_now, stale_now)
        _retain_operation_poll!(extra; now=stale_now)
        retained_after = _operation_poll_snapshot(; now=stale_now)
        @test length(retained_after) == _OPERATION_POLL_LIMIT
        @test !haskey(retained_after, "capacity-1")
        @test !haskey(retained_after, "capacity-2")
        @test haskey(retained_after, "capacity-stale-trigger")
    finally
        for index in 1:poll_identity_count()
            try
                release_poll_identity!(index)
            catch
            end
        end
        _clear_operation_polls!()
    end
end

# A poll that finds its operation already resolved answers the terminal
# WITHOUT the Treebars wrapper/kept-progress: an auto-poll terminal is an
# ordinary fragment, not an inspection surface. The probe never waits — it
# follows ready Pending chains and answers unresolved for anything else,
# including failures (which keep the normal `safely` + article + open-tree
# render). Pin both halves: the extension shape (result + dual-class swap
# node, no chrome) and the core fallback (bare value, no Treebars at all).
@testitem "ready-terminal probe answers resolved polls chrome-free" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _operation_ready_terminal_fallback
    import HTMXObjects.DynamicObjects

    extension = Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt)
    @test extension !== nothing
    render = value -> h.p("done:$value")

    cache = DynamicObjects.ThreadsafeDict()
    value = Base.get!(cache, :fast; fetch=identity) do _status
        7
    end
    @test value isa DynamicObjects.Pending
    @test timedwait(() -> isready(value), 5.0; pollint=0.001) === :ok

    terminal = extension._operation_ready_terminal(render, value)
    @test terminal.ready
    terminal_html = repr("text/html", terminal.value)
    @test contains(terminal_html, "done:7")
    # The terminal answers BOTH swap contracts on ONE node: the trigger-less
    # `.treebar-poller-inner` is what every deployed poller hx-select matches
    # (the live select has no terminal-content branch, so the bare marker
    # swapped EMPTY), while `.treebar-terminal-content` keys the client
    # finalizer. The wrapper, kept tree, transport, and Pause are all gone.
    # `data-htmxo-auto-terminal` marks the node for the shell's
    # `auto_terminal_script` unwrap, so the caller's target ends with the
    # bare fragment (a wrapper div cannot parent structural children).
    @test startswith(terminal_html,
        "<div class=\"treebar-poller-inner treebar-terminal-content\" data-htmxo-auto-terminal=\"\">")
    @test length(findall("treebar-terminal", terminal_html)) == 1
    @test length(findall("treebar-poller-inner", terminal_html)) == 1
    @test contains(terminal_html, "treebar-terminal-content")
    @test !contains(terminal_html, "<details")
    @test !contains(terminal_html, "treebar-pause")
    @test !contains(terminal_html, "hx-trigger")

    bare = _operation_ready_terminal_fallback(render, value)
    @test bare.ready
    bare_html = repr("text/html", bare.value)
    @test bare_html == "<p>done:7</p>"

    # A route may finish by returning another Pending: the probe follows the
    # ready chain instead of rendering the inner handle.
    inner_cache = DynamicObjects.ThreadsafeDict()
    outer_cache = DynamicObjects.ThreadsafeDict()
    inner = Base.get!(inner_cache, :inner; fetch=identity) do _status
        8
    end
    outer = Base.get!(outer_cache, :outer; fetch=identity) do _status
        inner
    end
    @test timedwait(() -> isready(inner) && isready(outer), 5.0;
                    pollint=0.001) === :ok
    nested = extension._operation_ready_terminal(render, outer)
    @test nested.ready
    @test contains(repr("text/html", nested.value), "done:8")

    # Unresolved stays unresolved — the poller keeps polling.
    gate = Base.Event()
    gated = Base.get!(cache, :gated; fetch=identity) do _status
        wait(gate)
        9
    end
    try
        @test !extension._operation_ready_terminal(render, gated).ready
        @test !_operation_ready_terminal_fallback(render, gated).ready
    finally
        notify(gate)
    end
    @test timedwait(() -> isready(gated), 5.0; pollint=0.001) === :ok
    @test extension._operation_ready_terminal(render, gated).ready

    # Failed stays unresolved too: a failure is not a value-terminal, and the
    # normal path renders it with the error article and open tree. A failed
    # compute never lands a value, so `isready` stays false — wait for the
    # delivery by fetching (bounded, in a task), which rethrows.
    failed = Base.get!(cache, :bad; fetch=identity) do _status
        error("probe failure fixture")
    end
    fetch_task = @async try
        fetch(failed)
        :value
    catch
        :threw
    end
    @test timedwait(() -> istaskdone(fetch_task), 5.0; pollint=0.001) === :ok
    @test fetch(fetch_task) === :threw
    @test !extension._operation_ready_terminal(render, failed).ready
    @test !_operation_ready_terminal_fallback(render, failed).ready
end

# A poll that crosses the completion boundary INSIDE the Treebars call — its
# fetch re-reads the cache after the grace check — must still settle to
# `:auto`'s bare terminal, not Treebars' done terminal with its kept tree.
# The fake IP below answers a canned (value, status), so the boundary is
# deterministic: `started` (what the settle re-probes) and the IP (what
# Treebars fetches) are independent handles.
@testitem "auto terminal settle closes the completion race" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects.DynamicObjects
    import Treebars

    extension = Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt)
    @test extension !== nothing

    struct FakeSettleIP
        value::Any
        status::Any
    end
    # The read a poll makes of its operation.
    DynamicObjects.fetchindex(cb::Function, ip::FakeSettleIP, ::DynamicObjects.PropertyCall) =
        cb(ip.value, ip.status)

    node = Treebars.initialize_progress!(:state; description="settle-probe")
    Treebars.finalize_progress!(node)
    fake = FakeSettleIP(7, node)
    render = value -> h.p("done:$value")

    cache = DynamicObjects.ThreadsafeDict()
    resolved = Base.get!(cache, :settle_resolved; fetch=identity) do _status
        7
    end
    @test timedwait(() -> isready(resolved), 5.0; pollint=0.001) === :ok
    gate = Base.Event()
    running = Base.get!(cache, :settle_running; fetch=identity) do _status
        wait(gate)
        9
    end
    @test !isready(running)

    polling = HTMXObjects._operation_polling_impl[]
    drive(started; keep_progress=true, keep_terminal_tree=false,
            settle_bare=false, replace_page_load=false,
            page_load_id=nothing) = polling(render, started, fake, (),
        NamedTuple(),
        (poll_url="/poll?__htmxo_poll=1", label=nothing,
         poll_interval="200ms", keep_progress, keep_terminal_tree,
         settle_bare, page_load_id, replace_page_load, error_obj=nothing,
         req=nothing, grace_period=0.0, retain=() -> nothing,
         cleanup=() -> nothing))
    try
        # Resolved inside the Treebars call: resume settles to the marked
        # bare terminal, not Treebars' done terminal with its kept tree.
        settled = drive(resolved)
        settled_html = repr("text/html", settled)
        @test contains(settled_html, "done:7")
        @test contains(settled_html, "data-htmxo-auto-terminal")
        @test !contains(settled_html, "treebar-frozen")
        @test !contains(settled_html, "<details")

        # An initial request has no live poller: the same boundary settles
        # to the bare value, exactly what the grace fast path gives.
        bare = drive(resolved; settle_bare=true)
        @test repr("text/html", bare) == "<p>done:7</p>"

        # Still running: Treebars' answer passes through untouched — the
        # re-probe only upgrades genuine completions.
        live = drive(running)
        live_html = repr("text/html", live)
        @test contains(live_html, "done:7")
        @test contains(live_html, "treebar-frozen")
        @test !contains(live_html, "data-htmxo-auto-terminal")

        # `keep_terminal_tree` keeps the finished tree: no settle, Treebars'
        # done terminal (result + collapsed frozen tree) answers instead.
        kept = drive(resolved; keep_terminal_tree=true)
        kept_html = repr("text/html", kept)
        @test contains(kept_html, "done:7")
        @test contains(kept_html, "treebar-frozen")
        @test !contains(kept_html, "data-htmxo-auto-terminal")

        # Direct-page OOB replacement renders its own terminal shape: the
        # settle stays out even when the operation already resolved.
        oob = drive(resolved; replace_page_load=true,
            page_load_id="htmxo-operation-load-deadbeef")
        oob_html = repr("text/html", oob)
        @test contains(oob_html, "htmxo-operation-terminal")
        @test !contains(oob_html, "data-htmxo-auto-terminal")
    finally
        notify(gate)
    end
end

# The pre-probe is shared by resume and heal, so one matrix pins both: it
# answers the bare terminal for resolved operations, misses running and
# failed ones (Treebars renders those), and stands down for direct-page OOB
# replacement and for `keep_terminal_tree` (Treebars' done terminal keeps
# the tree there instead).
@testitem "operation pre-probe honors the terminal-tree flag" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _OperationPollEntry, _execute_operation_resume,
        _operation_polling_impl, _operation_ready_probe,
        _operation_treebars_keep
    import HTMXObjects.DynamicObjects

    # Effective Treebars retention: the flag wins outright.
    @test _operation_treebars_keep(OperationPolicy(:auto)) === true
    @test _operation_treebars_keep(
        OperationPolicy(:auto; keep_progress=false)) === false
    @test _operation_treebars_keep(
        OperationPolicy(:auto; keep_terminal_tree=true)) === true
    @test _operation_treebars_keep(OperationPolicy(
        :auto; keep_progress=false, keep_terminal_tree=true)) === true

    # Constructor shapes: kwarg default, 4-arg positional, 3-arg back-compat.
    @test OperationPolicy().keep_terminal_tree === false
    @test OperationPolicy(
        :polling; poll_interval="350ms", keep_progress=false) ==
          OperationPolicy(:polling, "350ms", false)
    @test OperationPolicy(:auto, "200ms", true, true) ==
          OperationPolicy(:auto; keep_terminal_tree=true)

    cache = DynamicObjects.ThreadsafeDict()
    resolved = Base.get!(cache, :flag_resolved; fetch=identity) do _status
        7
    end
    @test timedwait(() -> isready(resolved), 5.0; pollint=0.001) === :ok
    gate = Base.Event()
    running = Base.get!(cache, :flag_running; fetch=identity) do _status
        wait(gate)
        9
    end
    failed = Base.get!(cache, :flag_failed; fetch=identity) do _status
        error("flag failure fixture")
    end
    fetch_task = @async try
        fetch(failed)
        :value
    catch
        :threw
    end
    @test timedwait(() -> istaskdone(fetch_task), 5.0; pollint=0.001) === :ok
    @test fetch(fetch_task) === :threw

    render = value -> h.p("done:$value")
    @test _operation_ready_probe(OperationPolicy(:auto), render, resolved;
        replace_page_load=false).ready
    @test !_operation_ready_probe(OperationPolicy(:auto), render, running;
        replace_page_load=false).ready
    @test !_operation_ready_probe(OperationPolicy(:auto), render, failed;
        replace_page_load=false).ready
    @test !_operation_ready_probe(OperationPolicy(:auto), render, resolved;
        replace_page_load=true).ready
    @test !_operation_ready_probe(
        OperationPolicy(:auto; keep_terminal_tree=true), render, resolved;
        replace_page_load=false).ready

    # Through the resume path with the Treebars seam stubbed: the flag skips
    # the probe and takes the Treebars branch; failures pass through to it.
    req = HTTP.Request("GET",
        "/html?count=2&__htmxo_poll=1&__htmxo_operation=tok",
        ["HX-Request" => "true"], UInt8[])
    descriptor = (description="",)
    mkentry(started) = _OperationPollEntry("tok", :sig, nothing, (),
        NamedTuple(), started, nothing, req, 0.0, 0.0)
    sentinel = h.aside("stub-poller")
    calls = Ref(0)
    old_polling = _operation_polling_impl[]
    _operation_polling_impl[] =
        (_render, _started, _ip, _keys, _kwargs, _transport) -> begin
            calls[] += 1
            sentinel
        end
    try
        plain = OperationPolicy(:auto)
        keep = OperationPolicy(:auto; keep_terminal_tree=true)

        answered = _execute_operation_resume(plain, descriptor, nothing,
            :html, nothing, (), (), req, "", "tok", mkentry(resolved))
        @test calls[] == 0
        answered_html = repr("text/html", answered)
        @test contains(answered_html, "data-htmxo-auto-terminal")
        @test contains(answered_html, ">7</div>")

        kept = _execute_operation_resume(keep, descriptor, nothing,
            :html, nothing, (), (), req, "", "tok", mkentry(resolved))
        @test calls[] == 1
        @test kept === sentinel

        miss = _execute_operation_resume(plain, descriptor, nothing,
            :html, nothing, (), (), req, "", "tok", mkentry(failed))
        @test calls[] == 2
        @test miss === sentinel

        live = _execute_operation_resume(plain, descriptor, nothing,
            :html, nothing, (), (), req, "", "tok", mkentry(running))
        @test calls[] == 3
        @test live === sentinel
    finally
        _operation_polling_impl[] = old_polling
        notify(gate)
    end
end

# `htmx()` shells carry the Treebars stylesheet + script while the extension
# is loaded, so pollers render quietly and terminalize with no per-app wiring
# (a manual `extra_head` install alongside stays harmless but redundant). The
# flag opts a shell out; without Treebars the seam is empty and shells are
# unchanged.
@testitem "htmx page shells auto-install Treebars assets" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _polling_page_assets, _polling_page_assets_impl

    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing

    shell = repr("text/html", htmx(h.p("body")))
    @test contains(shell, ".treebar-poller")
    @test contains(shell, "terminalizePoller")
    @test contains(shell, "__htmxoAutoTerminal")
    # Mutations declare their swap so a slow one can be answered by a poller.
    @test contains(shell, "__htmxoMutationPolls")
    @test contains(shell, "HTMXO-Swap")

    opted_out = repr("text/html", htmx(h.p("body"); treebars_assets=false))
    @test !contains(opted_out, ".treebar-poller")
    @test !contains(opted_out, "terminalizePoller")
    @test !contains(opted_out, "__htmxoAutoTerminal")
    @test !contains(opted_out, "__htmxoMutationPolls")

    titled = repr("text/html",
        htmx(h.p("body"); extra_head=(h.title("App"),)))
    @test first(findfirst(".treebar-poller", titled)) <
        first(findfirst("<title>App</title>", titled))

    old_assets = _polling_page_assets_impl[]
    _polling_page_assets_impl[] = nothing
    try
        @test isempty(_polling_page_assets())
        bare = repr("text/html", htmx(h.p("body")))
        @test !contains(bare, ".treebar-poller")
        @test !contains(bare, "terminalizePoller")
        @test !contains(bare, "__htmxoAutoTerminal")
    finally
        _polling_page_assets_impl[] = old_assets
    end
    @test !isempty(_polling_page_assets())
end

# The `:auto` terminal unwrap moves the marked node's live children out of
# the wrapper instead of round-tripping through `innerHTML` plus a second
# `htmx.swap` — which re-parsed, re-cleaned, and re-initialized the whole
# subtree (and re-ran its scripts) on every completion (snag
# auto-terminal-do-6d1b5bb4).
@testitem "auto terminal unwrap moves live nodes, never re-swaps" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    script = repr("text/html", HTMXObjects.auto_terminal_script())
    @test contains(script, "__htmxoAutoTerminal")
    @test contains(script, "insertBefore(el.firstChild, p)")
    @test contains(script, "removeChild(p)")
    # htmx initializes swapped content in its settle phase — after
    # `afterSwap` — through tasks captured on the inserted top-level nodes,
    # which would otherwise only see the detached husk. The unwrap mirrors
    # that per-node step explicitly.
    @test contains(script, "htmx.process(m)")
    @test contains(script, "htmx:load")
    @test !contains(script, "el.innerHTML")
    @test !contains(script, "htmx.swap(p, content")
end

# The unwrap detaches htmx's settle nodes (the poller wrapper) inside
# `afterSwap`, so htmx's own `afterSettle` lands on the detached husk and
# never reaches document-level listeners — afterSwap yes / afterSettle no /
# no error — and every body-level settle consumer silently misses `:auto`
# resolutions (snag compose-afterswa-9ae50ac9). The script mirrors the settle
# event on the moved nodes with the swap's own detail.
@testitem "auto terminal unwrap mirrors afterSettle onto moved nodes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    script = repr("text/html", HTMXObjects.auto_terminal_script())
    @test contains(script, "function unwrapOne(el, detail)")
    @test contains(script, "window.htmx.trigger(n, 'htmx:afterSettle', dd)")
    # The trigger writes `detail.elt` per dispatch; the original object is
    # shared with later afterSwap listeners, so the mirror copies it.
    @test contains(script, "for (var k in detail) { dd[k] = detail[k]; }")
    # The mirror rides the unwrap path only — ordinary swaps still settle
    # through htmx itself, so no swap settles twice.
    @test contains(script, "unwrapOne(d.elt, d)")
    @test contains(script, "unwrapOne(n, d)")
end

# Compose boxes arriving with a swap that never settles stayed dead: the
# rebind listened on `afterSettle` only (snag compose-afterswa-9ae50ac9).
# The script rebinds on swap too; the rebind is idempotent per element via
# dataset flags, so the settle pass is a no-op for already-bound boxes.
@testitem "compose boxes rebind on afterSwap as well as afterSettle" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    script = repr("text/html", HTMXObjects.compose_box_script())
    @test contains(script, "addEventListener('htmx:afterSwap'")
    @test contains(script, "addEventListener('htmx:afterSettle'")
    @test contains(script, "window.htmxoComposeRebind")
    @test contains(script, "htmxoTaBound")
    box = repr("text/html", HTMXObjects.compose_box("message"; draft_key="k"))
    @test contains(box, "htmxo-compose-textarea")
    @test contains(box, "data-draft-key=\"k\"")
end

@testitem "automatic polling renders a documented operation label once" setup=[HTMXOPropertyScopedFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_operation_polls!, _run_operation, Verb

    property_label_gate[] = Base.Event()
    app = PropertyScopedLabelRoute()
    target = (context=nothing, root=app, leaf=app)
    hx = HTTP.Request("GET", "/", ["HX-Request" => "true"])

    try
        initial = _run_operation(target, PropertyScopedLabelRoute, :index,
                                 Verb{:GET}(), hx, 0, 0)
        initial_html = repr("text/html", initial.value)
        @test contains(initial_html, "treebar-poller")
        @test length(findall("Transpiling prepared example", initial_html)) == 1
        @test !contains(initial_html, "index — running")

        poll_match = match(r"hx-get=\"([^\"]+)\"", initial_html)
        @test !isnothing(poll_match)
        poll_url = replace(only(poll_match.captures), "&amp;" => "&")
        polled = _run_operation(
            target, PropertyScopedLabelRoute, :index, Verb{:GET}(),
            HTTP.Request("GET", poll_url, ["HX-Request" => "true"]), 0, 0)
        polled_html = repr("text/html", polled.value)
        @test length(findall("Transpiling prepared example", polled_html)) == 1
        @test !contains(polled_html, "index — running")
    finally
        notify(property_label_gate[])
        _clear_operation_polls!()
    end
end

@testitem "default operation roots — ordinary properties stay uninstrumented" setup=[HTMXOPropertyScopedFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _run_operation, _operation_polling_impl, Verb
    import HTMXObjects.DynamicObjects
    const TBNode = DynamicObjects.Treebars.ProgressNode

    ordinary = Dict(DynamicObjects.meta(PropertyScopedRoute))
    @test !haskey(ordinary, :__progress__)
    @test !any(m -> m in (Symbol("@progress"), Symbol("@PROGRESS"),
                          Symbol("@dynamic_progress")),
               get(ordinary[:slow], :macros, Set{Symbol}()))
    @htmx struct ExplicitProgressFixture
        @get @progress run() = h.p("ok")
    end
    explicit = Dict(DynamicObjects.meta(ExplicitProgressFixture))
    @test Symbol("@progress") in get(explicit[:run], :macros, Set{Symbol}())

    app = PropertyScopedRoute()
    target = (context=nothing, root=app, leaf=app)
    hx = HTTP.Request("GET", "/slow/2", ["HX-Request" => "true"])

    property_gate[] = Base.Event()         # closed: the leaf cannot finish yet
    seen = Ref{Any}(nothing)
    old = _operation_polling_impl[]
    _operation_polling_impl[] =
        (render_result, started, ip, keys, call_kwargs, transport) -> begin
            seen[] = (; started, keys, transport)
            h.aside("polling")
        end
    node = try
        # No `operation_policy=` kwarg anywhere — this is the DEFAULT path.
        operation = _run_operation(target, PropertyScopedRoute, :slow, Verb{:GET}(),
                                   hx, 1, 1)
        @test repr("text/html", operation.value) == "<aside>polling</aside>"
        # The request returned while the leaf is still parked on the gate, so an
        # in-flight handle — not a finished value — reached the polling seam.
        # A fully blocking start would satisfy "the poller was reached" too,
        # which is exactly the trap this assertion exists to close.
        @test seen[].started isa DynamicObjects.Pending
        @test startswith(seen[].transport.poll_url,
                         "/slow/2?__htmxo_poll=1&__htmxo_operation=")
        @test isnothing(seen[].transport.label)
        DynamicObjects.getstatus(app.slow, seen[].keys...)
    finally
        _operation_polling_impl[] = old
    end

    # The operation has a structural root, and DynamicObjects nests the reads
    # its body writes under it while they compute: `mid.middle(k)` shows as
    # "Middle work", and the `deep_child.deep(k)` read in that body as "Deep
    # leaf work" under it, parked on the closed gate. HTMXObjects adds nothing.
    @test node isa TBNode
    @test node.impl.description == "Slow page"
    @test timedwait(() -> progress_descendants(node) == ["Middle work", "Deep leaf work"],
                    10.0) === :ok

    # The final value still arrives once the leaf is released, and the
    # finished reads have left the operation's node.
    notify(property_gate[])
    @test repr("text/html", app.slow(Verb{:GET}(), 2)) == "<p>21</p>"
    @test progress_descendants(node) == String[]
end

@testitem "automatic progress — property-scoped direct requests and failures stay visible" setup=[HTMXOPropertyScopedFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _run_operation, Verb
    import HTMXObjects.DynamicObjects
    const TBNode = DynamicObjects.Treebars.ProgressNode

    # `:auto` is the default, but it stays conditional: a non-HTMX request (a
    # browser hard load, `?plain`, curl, an API client) still gets the finished
    # value in one response rather than a poller.
    @test OperationPolicy().mode === :auto

    app = PropertyScopedFastRoute()
    target = (context=nothing, root=app, leaf=app)
    direct = _run_operation(target, PropertyScopedFastRoute, :slow, Verb{:GET}(),
                            HTTP.Request("GET", "/slow/3"), 1, 1)
    @test repr("text/html", direct.value) == "<p>31</p>"
    @test !(direct.value isa DynamicObjects.Pending)

    # A nested failure still surfaces through the normal operation error path,
    # and the failed `boom(k)` read stays under the body that read it.
    bad_app = PropertyScopedFailRoute()
    @test_throws DynamicObjects.PropertyComputationError bad_app.bad(Verb{:GET}(), 1)
    bad_node = DynamicObjects.getstatus(bad_app.bad, Verb{:GET}(), 1)
    @test bad_node isa TBNode
    @test progress_descendants(bad_node) == ["Failing leaf"]
end

@testitem "EditorRoutes serves its own mount point" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    drive(path; headers=Pair{String,String}[]) = begin
        req = HTTP.Request("GET", path, headers)
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end

    route!(EditorMountRoot())

    # The `:index` collapse rule puts `@get index()` on the include's own
    # prefix, so the bundle registers the mount point alongside its siblings.
    paths = [(route.verb, route.path) for route in HTMXObjects.reflect(EditorMountRoot)]
    @test (:GET, "/editor_routes") in paths
    @test (:GET, "/editor_routes/form") in paths
    @test (:GET, "/editor_routes/history") in paths

    # All three serve. Before the fix the mount point ALONE 404'd with a 0-byte
    # body while `form`/`history` beside it served 200, so a crawler following
    # every link the component emits hit exactly one dead end (snag
    # `editorroutes-adv`). Asserting the siblings too keeps this a regression
    # test for the mount point specifically, not for routing in general.
    for path in ("/editor_routes", "/editor_routes/form", "/editor_routes/history")
        response = drive(path)
        @test response.status == 200
        @test !isempty(response.body)
    end

    # And it is the EDITOR surface, not a placeholder: identical to `form`.
    # Compared as HTMX fragments so page chrome — which may legitimately differ
    # by request path — cannot mask a difference in the surface itself.
    fragment(path) = String(drive(path; headers=["HX-Request" => "true"]).body)
    @test fragment("/editor_routes") == fragment("/editor_routes/form")
    @test occursin("Known issues", fragment("/editor_routes"))
end

@testitem "EditorRoutes refuses a parent whose page is another struct's" setup=[HTMXOTestImports] tags=[:unit] begin
    # `config` has the page with the editor as its index. `template` has none:
    # its Save would answer the overview into the editor's place, and its
    # Cancel would ask for an address without a route.
    @htmx struct EditorParents
        repo = GitRepo(mktempdir())
        @get index() = h.p("overview")
        @include config = begin
            editor = repo.editor("config.md"; default_content="# Config\n")
            container_id = "config-editor"
            @include editor_routes = EditorRoutes()
            @get index() = h.div(; id=container_id)("config page")
        end
        @include template = begin
            editor = repo.editor("template.md"; default_content="# Template\n")
            container_id = "template-editor"
            @include editor_routes = EditorRoutes()
        end
    end
    route!(EditorParents())
    # Blocking: on a slow runner the first request outlasts the grace period.
    ask(path) = dispatch(:GET, path; headers=["HX-Request" => "true"], operation_policy=:blocking)
    form = ask("/config/editor_routes/form")
    @test form.status == 200 && contains(String(form.body), "# Config")
    # Cancel's address is the page.
    @test contains(String(ask("/config").body), "config page")
    failure = try
        HTMXObjects._check_editor_page(EditorParents().template); nothing
    catch err
        sprint(showerror, err)
    end
    @test failure !== nothing && contains(failure, "@get index()") && contains(failure, "/template")
    @test HTTP.header(ask("/template/editor_routes/form"), "X-HTMXO-Error-Id") != ""
end

@testitem "GitRepo editor versions() lists that file's own revisions" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: GitRepo

    dir = mktempdir()
    # A handle per read, as `EditorRoutes` and the docs use it
    # (`GitRepo(path).editor(relpath)`).
    ed(rel) = GitRepo(dir).editor(rel; default_content="")
    save(rel, content) = begin
        handle = ed(rel)
        status, value = handle.write!(content; version=handle.current_version())
        @test status === :ok
        value                      # the commit sha this save created
    end

    # Interleaved saves across three paths at two depths. The interleaving is
    # what separates "this file's history" from "the repository's history":
    # with a single file the two are indistinguishable, which is why the bug
    # this pins survived a single-file round-trip check (snag `editorroutes-the`).
    s1 = save("s/scratch.md", "S1")
    s2 = save("s/scratch.md", "S2")
    a1 = save("s/alpha.md",   "A1")
    k1 = save("known.md",     "K1")
    a2 = save("s/alpha.md",   "A2")
    k2 = save("known.md",     "K2")

    # Each handle reports ITS OWN commits, newest first — not the repository
    # HEAD, and not a neighbouring file's commit.
    for (rel, shas, contents) in (("s/alpha.md",   [a2, a1], ["A2", "A1"]),
                                  ("s/scratch.md", [s2, s1], ["S2", "S1"]),
                                  ("known.md",     [k2, k1], ["K2", "K1"]))
        handle = ed(rel)
        revs = handle.versions()
        @test [v.sha for v in revs] == shas
        @test all(v -> v.message == "edit " * rel, revs)
        @test [handle.read_version(v.sha) for v in revs] == contents
        @test first(revs).blob_sha == handle.current_version()
        @test handle.current_content() == first(contents)
    end

    # A path that was never committed has no history, and neither does a repo
    # with no commits at all.
    @test isempty(ed("never-saved.md").versions())
    @test isempty(GitRepo(mktempdir()).editor("x.md").versions())
end

@testitem "GitRepo held handle sees commits made after its first read" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: GitRepo

    # ONE editor handle held across commits, as a server-side store does — not
    # the fresh-handle-per-read shape the item above uses. Every read below
    # goes through this same handle, including the pre-commit ones.
    dir = mktempdir()
    ed = GitRepo(dir).editor("notes.md"; default_content="# notes\n")

    # First reads on the unborn repo: empty history, empty version.
    @test isempty(ed.versions())
    @test ed.current_version() == ""
    @test ed.current_content() == "# notes\n"

    # Commit through the SAME handle.
    status, sha = ed.update!(c -> c * "hello\n"; message="first")
    @test status === :ok

    # The same handle sees the new commit: reads recompute on every call and
    # are not memoized on first read (snag `hold-one-gitrepo-a9b4d2eb`).
    # Before the fix, `versions()` stayed `[]` and `current_version()` stayed
    # `""` forever while a fresh `GitRepo(dir)` handle saw the commit.
    revs = ed.versions()
    @test length(revs) == 1
    @test first(revs).sha == sha
    @test ed.current_version() == first(revs).blob_sha
    @test ed.current_content() == "# notes\nhello\n"

    # A repeat identical write! is a real optimistic-concurrency conflict, not
    # a replayed :ok: mutations execute on every call, never from cache.
    seed = GitRepo(mktempdir()).editor("f.md")
    @test first(seed.write!("hello"; version="")) === :ok
    conflicted, current = seed.write!("hello"; version="")
    @test conflicted === :conflict
    @test current == seed.current_version()

    # `read_blob` with a mutable revspec tracks HEAD through the same handle.
    r3 = GitRepo(mktempdir())
    ed3 = r3.editor("g.md"; default_content="")
    ed3.write!("v1"; version="")
    @test r3.read_blob("HEAD:g.md") == "v1"
    ed3.write!("v2"; version=ed3.current_version())
    @test r3.read_blob("HEAD:g.md") == "v2"
end

@testitem "GitRepo commits carry the time they were made" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: GitRepo
    import LibGit2

    # Every commit of one `GitRepo` used to carry the author and committer
    # time of its FIRST commit: the signature was memoized, and
    # `LibGit2.Signature(name, email)` stamps the time it is built (snag
    # `gitrepo-editor-c-710f9834`: an app's audit-trail commits were dated
    # 42 minutes early). Git times have one-second resolution, hence the sleeps.
    dir = mktempdir()
    repo = GitRepo(dir)
    commit_times(sha) = begin
        r = LibGit2.GitRepo(dir)
        try
            c = LibGit2.GitCommit(r, sha)
            try
                (LibGit2.author(c).time, LibGit2.committer(c).time)
            finally
                close(c)
            end
        finally
            close(r)
        end
    end
    before1 = floor(Int, time())
    _, sha1 = repo.editor("a.md").update!(_ -> "one"; message="first")
    sleep(1.1)
    before2 = floor(Int, time())
    _, sha2 = repo.editor("a.md").update!(_ -> "two"; message="second")
    sleep(1.1)
    before3 = floor(Int, time())
    _, sha3 = repo.editor("b.md").write!("three"; version="", message="third")
    for (sha, before) in ((sha1, before1), (sha2, before2), (sha3, before3))
        author_t, committer_t = commit_times(sha)
        @test author_t >= before
        @test committer_t >= before
    end
    @test first(commit_times(sha2)) > first(commit_times(sha1))
    @test first(commit_times(sha3)) > first(commit_times(sha2))
end

@testitem "GitRepo editor writes never expose a partial file to a plain reader" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: GitRepo

    # A store reads its files with plain `read`/`YAML.load_file` while another
    # request writes them through the editor. The writes used to truncate and
    # rewrite in place, so such a reader saw a cut-off document (snag
    # `gitrepo-editor-w-0ed7cd16`: a 360 KB YAML record ended mid-scalar).
    dir = mktempdir()
    ed = GitRepo(dir).editor("docs/record.yml")
    abs = joinpath(dir, "docs", "record.yml")
    contents = ["key: \"" * repeat(c, 200_000) * "\"\n" for c in ("a", "b", "c")]
    @test first(ed.update!(_ -> contents[1]; message="seed")) === :ok
    # No temp file is left beside the record.
    @test readdir(dirname(abs)) == ["record.yml"]

    # The file is REPLACED, not rewritten: a reader that opened it before a
    # write still reads the complete old content, and the next open reads the
    # complete new content. A rewrite in place shows the held reader the new
    # bytes, or a prefix of them. (Windows refuses to replace a file while a
    # handle holds it open, so this check is POSIX-only.)
    if !Sys.iswindows()
        old = open(abs)
        try
            @test first(ed.update!(_ -> contents[2]; message="update!")) === :ok
            @test read(old, String) == contents[1]
        finally
            close(old)
        end
        @test read(abs, String) == contents[2]
        old = open(abs)
        try
            @test first(ed.write!(contents[3]; version=ed.current_version(),
                                  message="write!")) === :ok
            @test read(old, String) == contents[2]
        finally
            close(old)
        end
        @test read(abs, String) == contents[3]

        # A replaced file keeps its permission bits.
        chmod(abs, 0o640)
        ed.update!(_ -> contents[1])
        @test filemode(abs) & 0o777 == 0o640
    end
    @test readdir(dirname(abs)) == ["record.yml"]
    @test length(ed.versions()) == (Sys.iswindows() ? 1 : 4)

    # Concurrent plain readers during a stream of writes see only complete
    # contents. Needs a second thread: on one, no reader runs mid-write.
    if Threads.nthreads() > 1
        ok = Set(contents)
        stop = Threads.Atomic{Bool}(false)
        reads = Threads.Atomic{Int}(0)
        torn = Threads.Atomic{Int}(0)
        readers = [Threads.@spawn begin
            while !stop[]
                s = read(abs, String)
                Threads.atomic_add!(reads, 1)
                s in ok || Threads.atomic_add!(torn, 1)
            end
        end for _ in 1:2]
        try
            for i in 1:60
                c = contents[mod1(i, 3)]
                isodd(i) ? ed.update!(_ -> c; message="u$i") :
                           ed.write!(c; version=ed.current_version(), message="w$i")
            end
        finally
            stop[] = true
            foreach(wait, readers)
        end
        @test reads[] > 0
        @test torn[] == 0
    end

    # A replacement that fails propagates and removes its temp file.
    blocked = joinpath(dir, "blocked")
    mkpath(joinpath(blocked, "inner"))
    @test_throws Exception HTMXObjects._replace_file!(blocked, "x")
    @test isdir(joinpath(blocked, "inner"))
    @test !any(endswith(".tmp"), readdir(dir))
end

@testitem "warmup - exported in-process reflect inventory" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # `reflect` is used unqualified here: this item proves the export.
    inv = reflect(WarmupSelectApp)
    @test length(inv) == 4
    @test Set(r.name for r in inv) == Set([:status, :submit, :foryou, :index])
    byname = Dict(r.name => r for r in inv)
    @test byname[:status].path == "/status" && byname[:status].verb == :GET
    @test byname[:submit].path == "/submit" && byname[:submit].verb == :POST
    @test byname[:foryou].path == "/agents/foryou"
    @test byname[:index].path == "/agents/{id}"
    @test all(r -> keys(r) == (:verb, :path, :name, :doc, :params), inv)
    # Instance form reflects the same inventory without constructing anything.
    @test reflect(WarmupSelectApp()) == inv
end

@testitem "warmup - select_routes combinator" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    inv = reflect(WarmupSelectApp)
    @test length(select_routes(inv)) == length(inv)
    @test Set(r.name for r in select_routes(inv; verb=:GET)) ==
        Set([:status, :foryou, :index])
    @test length(select_routes(inv; verb="post")) == 1
    @test Set(r.path for r in select_routes(inv; prefix="/agents")) ==
        Set(["/agents/foryou", "/agents/{id}"])
    @test [r.name for r in select_routes(inv; names=:status)] == [:status]
    @test length(select_routes(inv; names=[:status, :submit])) == 2
    @test [r.name for r in select_routes(inv; pattern=r"foryou")] == [:foryou]
    # Filters combine with AND.
    @test Set(r.name for r in select_routes(inv; verb=:GET, prefix="/agents")) ==
        Set([:foryou, :index])
    @test isempty(select_routes(inv; prefix="/nope"))
    # Pure: the input inventory is untouched.
    @test length(inv) == 4
    # The Type convenience reflects first.
    @test length(select_routes(WarmupSelectApp; verb=:POST)) == 1
    # Non-descriptors are rejected, not silently dropped.
    @test_throws ArgumentError select_routes(["/agents"]; verb=:GET)
end

@testitem "warmup - precompile resolves URLs and never executes" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    # Exact segments beat {param}: only the literal route resolves.
    exact = precompile_routes!(WarmupSelectApp, ["/agents/foryou"])
    @test length(exact) == 1
    @test exact[1].name === :foryou && exact[1].path == "/agents/foryou"
    # A param-shaped URL resolves to the indexed route; query strings strip.
    param = precompile_routes!(WarmupSelectApp, ["/agents/7?x=1"])
    @test length(param) == 1 && param[1].path == "/agents/{id}"
    # Names and patterns resolve across verbs and prefixes.
    mixed = precompile_routes!(WarmupSelectApp, [:submit, r"^/status"])
    @test Set(r.name for r in mixed) == Set([:submit, :status])
    # The canary app is never served: precompile must compile, not run.
    @test _WARMUP_PRECOMPILE_CALLS[] == 0
    results = precompile_routes!(WarmupPrecompileApp)
    @test length(results) == 2
    @test length(reflect(WarmupPrecompileApp)) == 2
    @test all(r -> r.precompiled, results)
    @test _WARMUP_PRECOMPILE_CALLS[] == 0
    # Instance root resolves the same inventory.
    @test length(precompile_routes!(WarmupPrecompileApp())) == 2
    # Zero-match entries fail loudly instead of warming nothing.
    @test_throws ArgumentError precompile_routes!(WarmupSelectApp, ["/nope"])
    @test_throws ArgumentError precompile_routes!(WarmupSelectApp, [:nosuch])
    @test_throws ArgumentError precompile_routes!(WarmupSelectApp, [r"^/zzz/"])
end

@testitem "warmup - prewarm validates live routes, POST opt-in" setup=[HTMXOTestFixtures, HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    route!(WarmupLiveApp())
    port = free_port()
    serve(; port, async=true)
    try
        base = "http://127.0.0.1:$port"
        # One shared collection drives both halves: precompile it, then warm it.
        coll = select_routes(WarmupLiveApp)
        precompile_routes!(WarmupLiveApp, coll)
        defaulted = prewarm_routes!(base, coll)
        @test length(defaulted) == 3
        @test length(coll) == 3
        hits = filter(r -> r.status !== nothing, defaulted)
        @test all(r -> r.status == 200 && r.error === nothing, hits)
        @test all(r -> r.verb === :GET, hits)
        # The POST route is skipped without opt-in, and says so.
        skipped = filter(r -> r.status === nothing, defaulted)
        @test length(skipped) == 1 && skipped[1].verb === :POST
        @test occursin("include_post", skipped[1].error)
        # Explicit opt-in requests it for real.
        opted = prewarm_routes!(base, coll; include_post=true)
        @test all(r -> r.status == 200, opted)
        # Concrete URLs work verbatim (the promoter hand-list shape).
        concrete = prewarm_routes!(base, ["/", "/item/7"])
        @test all(r -> r.status == 200, concrete)
        # The Type form resolves shorthands against the inventory.
        typed = prewarm_routes!(WarmupLiveApp, base, [:submit]; include_post=true)
        @test length(typed) == 1 && typed[1].status == 200
    finally
        terminate()
    end
end

@testitem "OperationPolicy grace_period controls inline vs polling cutoff" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    using Treebars
    import HTMXObjects: _clear_operation_polls!

    gate = Ref(Base.Event())
    @htmx struct GracePolicyApp
        @fresh @get timed(; delay::Float64=0.0) = (delay > 0 && sleep(delay); h.p("timed:$delay"))
        @fresh @get gated() = (wait(gate[]); h.p("gated-done"))
    end

    _clear_operation_polls!()
    hx = ["HX-Request" => "true"]
    # Warm first-call compilation so timing reflects runtime execution only. An
    # operation in the background has code of its own, which compiles on another
    # thread than this one: the grace period runs on meanwhile.
    route!(GracePolicyApp(); operation_policy=:blocking)
    @test String(dispatch(:GET, "/timed?delay=0.0"; headers=hx).body) == "<p>timed:0.0</p>"
    route!(GracePolicyApp(); operation_policy=OperationPolicy(:auto; grace_period=60.0))
    @test String(dispatch(:GET, "/timed?delay=0.01"; headers=hx).body) == "<p>timed:0.01</p>"

    # A 0.12 s operation crosses a 0.03 s grace (answers poller), but answers
    # inline under the default 0.25 s grace — and wakes promptly instead of
    # waiting out a coarse poll interval.
    route!(GracePolicyApp(); operation_policy=OperationPolicy(:auto; grace_period=0.03))
    polled = String(dispatch(:GET, "/timed?delay=0.12"; headers=hx).body)
    @test contains(polled, "__htmxo_poll=1")

    route!(GracePolicyApp(); operation_policy=OperationPolicy(:auto))
    inline = String(dispatch(:GET, "/timed?delay=0.12"; headers=hx).body)
    @test inline == "<p>timed:0.12</p>"

    # A large grace_period still answers promptly when the operation finishes early.
    route!(GracePolicyApp(); operation_policy=OperationPolicy(:auto; grace_period=2.0))
    elapsed = @elapsed fast = String(dispatch(:GET, "/timed?delay=0.02"; headers=hx).body)
    @test fast == "<p>timed:0.02</p>"
    @test elapsed < 0.5

    # grace_period=0 defers immediately without waiting.
    gate[] = Base.Event()
    route!(GracePolicyApp(); operation_policy=OperationPolicy(:auto; grace_period=0.0))
    try
        zero_elapsed = @elapsed zero_resp = String(dispatch(:GET, "/gated"; headers=hx).body)
        @test contains(zero_resp, "__htmxo_poll=1")
        @test zero_elapsed < 0.5
    finally
        notify(gate[])
        _clear_operation_polls!()
    end
end

@testitem "warmup - prewarm token removes the grace period" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: _operation_grace_period, _operation_prewarm_token
    request(headers...) = HTTP.Request("GET", "/", collect(Pair{String,String}, headers))
    policy = OperationPolicy()
    @test _operation_grace_period(policy, request()) == 0.25
    token = _operation_prewarm_token()
    @test occursin(r"^[0-9a-f]{32}$", token)
    @test _operation_prewarm_token() == token
    # Only this process's token defers: any other value is an ordinary request.
    @test _operation_grace_period(policy, request("HTMXO-Prewarm" => token)) == 0.0
    @test _operation_grace_period(policy, request("HTMXO-Prewarm" => "0"^32)) == 0.25
    @test _operation_grace_period(policy, request("HTMXO-Prewarm" => "")) == 0.25
    custom = OperationPolicy(:auto; grace_period=0.5)
    @test _operation_grace_period(custom, request()) == 0.5
    @test _operation_grace_period(custom, request("HTMXO-Prewarm" => token)) == 0.0
end

@testitem "warmup - prewarm drives deferred operation transports" setup=[HTMXOTestFixtures, HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    route!(WarmupOperationApp())
    port = free_port()
    serve(; port, async=true)
    try
        base = "http://127.0.0.1:$port"
        # With several threads, the first deferred answer of a cold process
        # compiles for longer than a short operation runs, so it may settle at
        # once: warm the code, then assert on the second run.
        prewarm_routes!(WarmupOperationApp, base; operations=true, include_post=true)
        rows = prewarm_routes!(WarmupOperationApp, base; operations=true,
                               browser=false, include_post=true)
        # A deferred answer ends with its poll's stop-polling status 286.
        @test all(r -> r.status in (200, 286) && r.error === nothing, rows)
        by = Dict((r.name, r.transport) => r for r in rows)
        @test Set(keys(by)) == Set([
            (:read, :plain), (:read, :htmx), (:read, :page),
            (:slow, :plain), (:slow, :htmx), (:slow, :page),
            (:submit, :plain), (:submit, :htmx),
            (:direct, :plain), (:direct, :htmx), (:direct, :page)])
        @test all(n -> by[(n, :plain)].requests == 1, (:read, :slow, :submit, :direct))
        # Each transport runs twice; a deferred answer adds at least one
        # follow-up (placeholder or poll) to each run.
        @test by[(:slow, :page)].requests >= 4
        @test by[(:slow, :htmx)].requests >= 4
        @test by[(:submit, :htmx)].requests >= 4
        @test by[(:read, :page)].requests >= 2
        @test by[(:read, :htmx)].requests >= 2
        # On one thread — a precompile worker — no operation can finish before
        # its answer is assembled: every eligible route defers however fast.
        if Threads.nthreads(:default) + Threads.nthreads(:interactive) == 1
            @test by[(:read, :page)].requests >= 4
            @test by[(:read, :htmx)].requests >= 4
        end
        # `@direct` answers at once on every transport.
        @test by[(:direct, :htmx)].requests == 2
        @test by[(:direct, :page)].requests == 2
        # The default rows keep their shape.
        plain = prewarm_routes!(WarmupOperationApp, base, [:read])
        @test keys(only(plain)) == (:verb, :path, :name, :url, :status, :error)
    finally
        terminate()
    end
end

@testitem "dispatch serves registered routes in-process" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: Verb
    route!(DispatchProbeApp())

    # Markdown negotiation via header and via ?plain; path, @param, and
    # query-kwarg extraction all flow through the real pipeline.
    md = dispatch(:GET, "/dplot/q?tag=t1&smooth=3"; headers=["Accept" => "text/markdown"])
    @test md.status == 200
    @test contains(String(md.body), "plot:q:t1:smooth=3")
    plain = dispatch("get", "/dplot/p?plain=1")
    @test plain.status == 200
    @test contains(String(plain.body), "plot:p:untagged:smooth=1")
    html = dispatch(Verb{:GET}(), "/dplot/h")
    @test html.status == 200
    @test contains(String(html.body), "<div>plot:h:untagged:smooth=1</div>")

    # Repeated query keys bind a Vector; POST bodies bind from urlencoded form.
    multi = dispatch(:GET, "/dmulti?ids=1&ids=2")
    @test multi.status == 200
    @test contains(String(multi.body), "1,2")
    posted = dispatch(:POST, "/dsubmit";
                      headers=Dict("Content-Type" => "application/x-www-form-urlencoded"),
                      body="label=hi")
    @test posted.status == 200
    @test contains(String(posted.body), "submitted:hi")

    # Header/body spellings: NamedTuple headers, absolute URL origin strip.
    nt = dispatch(:GET, "/dplot/n"; headers=(Accept="text/markdown",))
    @test nt.status == 200 && contains(String(nt.body), "plot:n:")
    abs_url = dispatch(:GET, "http://127.0.0.1:1/dplot/a?tag=t9#frag")
    @test abs_url.status == 200 && contains(String(abs_url.body), "plot:a:t9:")

    # Misses return the router's own responses; they never throw.
    @test dispatch(:GET, "/dispatch-missing").status == 404
    @test dispatch(:POST, "/dplot/x").status == 405

    # Malformed calls fail loudly at construction, before touching the router.
    @test_throws ArgumentError dispatch(:GET, "   ")
    @test_throws ArgumentError dispatch([:GET], "/dplot/x")
    @test_throws ArgumentError dispatch(:POST, "/dsubmit"; body=42)
    @test_throws ArgumentError dispatch(:GET, "/dplot/x"; headers=["Accept"])

    # Error parity: 500 + error-log uid header + log file on disk.
    err = dispatch(:GET, "/dboom"; headers=["Accept" => "text/markdown"])
    @test err.status == 500
    uid = HTTP.header(err, "X-HTMXO-Error-Id", "")
    @test !isempty(uid)
    @test isfile(joinpath(HTMXObjects.ERROR_DIR[], "$uid.log"))
    @test contains(String(err.body), uid)
end

@testitem "dispatch parents progress under caller node" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    import Treebars
    import HTMXObjects: Verb, _attach_parent_progress!, _clear_operation_polls!
    route!(DispatchProbeApp())

    # The inner compute hangs under the caller's node instead of rooting
    # its own tree: the documented route description renders nested.
    Treebars.with_progress(:state; description="pdf-assembly") do parent
        resp = dispatch(:GET, "/dplot/emb?tag=t2";
                        headers=["Accept" => "text/markdown"], parent=parent)
        @test resp.status == 200
        @test contains(Treebars.render_text(parent), "Dispatch probe plot.")
    end

    # Control: without a parent the caller's tree stays bare.
    Treebars.with_progress(:state; description="control") do parent
        resp = dispatch(:GET, "/dplot/ctl"; headers=["Accept" => "text/markdown"])
        @test resp.status == 200
        @test !contains(Treebars.render_text(parent), "Dispatch probe plot.")
    end

    # Spawned (polling-mode) executions attach their operation node too.
    route!(DispatchProbeApp(); operation_policy=OperationPolicy(:polling))
    try
        Treebars.with_progress(:state; description="poll-parent") do parent
            resp = dispatch(:GET, "/dplot/pol"; parent=parent)
            @test resp.status == 200
            @test contains(Treebars.render_text(parent), "Dispatch probe plot.")
        end
    finally
        _clear_operation_polls!()
    end

    # No attachable node (a key never computed — the uncached-`@fresh`
    # shape): warn rather than silently returning an unparented response.
    app = DispatchProbeApp()
    Treebars.with_progress(:state; description="warn-parent") do parent
        @test_logs (:warn, r"no attachable progress node") _attach_parent_progress!(
            parent, app, :dplot, Verb{:GET}(), ["never-computed-xyz"], [])
    end
end

@testitem "dispatch_parent exposes the dispatch caller node" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    import Treebars
    route!(DispatchProbeApp())

    # The accessor hands the route body the exact node the `dispatch`
    # caller passed — the value a nested `polling_fetchindex` forwards
    # as `parent=` (snag `consume-landed-t-ea068eff`).
    Treebars.with_progress(:state; description="accessor") do parent
        resp = dispatch(:GET, "/dparent"; parent=parent)
        @test resp.status == 200
        @test DPARENT_SEEN[] === parent
    end

    # Off `dispatch` (and on a parentless `dispatch`) there is no key,
    # so the accessor is `nothing` — the poller's default, a no-op.
    resp = dispatch(:GET, "/dparent")
    @test resp.status == 200
    @test DPARENT_SEEN[] === nothing
end

@testitem "dispatch binds the ambient dispatch parent for nested pollers" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    import Treebars
    route!(DispatchProbeApp())

    # Core seam contract, independent of the loaded Treebars generation:
    # dispatch ALWAYS routes the request through the seam, even parentless
    # (the unconditional bind is what lets a nested parentless dispatch
    # shadow an outer scope).
    seen = Ref{Any}(:unset)
    old = HTMXObjects._with_dispatch_parent_impl[]
    HTMXObjects._with_dispatch_parent_impl[] = (f, node) -> (seen[] = node; f())
    try
        dispatch(:GET, "/dplot/seam")
        @test seen[] === nothing
        node = Treebars.initialize_progress!(:state; description="seam-node")
        dispatch(:GET, "/dplot/seam2"; parent=node)
        @test seen[] === node
    finally
        HTMXObjects._with_dispatch_parent_impl[] = old
    end

    # The extension swaps the passthrough for Treebars' binder — on the
    # generations that have it (the CI pin predates the protocol, so this
    # half is exercised by the overlay run, not every suite run).
    if isdefined(Treebars, :with_dispatch_parent)
        @test HTMXObjects._with_dispatch_parent_impl[] === Treebars.with_dispatch_parent
    end

    if !isdefined(Treebars, :current_dispatch_parent)
        @info "ambient dispatch-parent full-loop probe skipped: loaded Treebars predates current_dispatch_parent"
    else
        Treebars.with_progress(:state; description="ambient") do parent
            # The installed seam binds Treebars' ambient reader for the
            # dispatch extent (same-task resolution — what a Julia 1.11+
            # spawned body inherits through ScopedValues).
            @test Treebars.current_dispatch_parent() === nothing
            marker = Treebars.initialize_progress!(:state; description="marker")
            @test HTMXObjects._with_dispatch_parent_impl[](
                () -> Treebars.current_dispatch_parent(), marker) === marker
            @test Treebars.current_dispatch_parent() === nothing
        end

        # Full-loop probe: the route body nests a BARE `polling_fetchindex`
        # (no `parent=`; the request rides along as `req=__req__`, the
        # spelling the one-liner already uses). Mid-flight — inside the
        # IP's 0.5 s compute, which the fetchindex callback entry precedes —
        # its live substatus must hang under the dispatch caller: one child
        # more than the explicit-`parent=nothing` control, whose route
        # otherwise behaves identically. `dispatch` blocks until the body
        # completes, so both legs run under a concurrent monitor.
        warm = dispatch(:GET, "/dambient/warm";
                        headers=["Accept" => "text/markdown"])
        @test warm.status == 200

        Treebars.with_progress(:state; description="ambient") do parent
            Treebars.with_progress(:state; description="detached") do control
                r1 = Ref{Any}(nothing)
                t1 = @async r1[] = dispatch(:GET, "/dambient/probe";
                                            headers=["Accept" => "text/markdown"],
                                            parent=parent)
                sleep(0.25)                      # inside the 0.5 s compute
                attached = length(parent.children)
                r2 = Ref{Any}(nothing)
                t2 = @async r2[] = dispatch(:GET, "/ddetached/probe";
                                            headers=["Accept" => "text/markdown"],
                                            parent=control)
                sleep(0.25)                      # inside its 0.5 s compute
                detached = length(control.children)
                wait(t1)
                wait(t2)
                @test r1[].status == 200
                @test r2[].status == 200
                @test attached == detached + 1
            end
        end

        # The probe compute's value: cached now, so a plain dispatch serves
        # it directly.
        value = dispatch(:GET, "/dambient/probe";
                         headers=["Accept" => "text/markdown"])
        @test value.status == 200
        @test contains(String(value.body), "ambient:computed:probe")

        # Nothing-shadow through the request leg: the OUTER dispatch stashes
        # `parent` on its request and the outer route body reads it; the
        # nested parentless `dispatch` runs on a FRESH request with no stash,
        # so the inner route and its bare poller stay detached from the
        # outer job's tree.
        warmshadow = dispatch(:GET, "/dshadow/warm")
        @test warmshadow.status == 200
        @test DAMBIENT_SEEN[] === nothing
        @test DNESTED_SEEN[] === nothing

        Treebars.with_progress(:state; description="outer") do outer
            resp = dispatch(:GET, "/dshadow/probe"; parent=outer)
            @test resp.status == 200
            @test DAMBIENT_SEEN[] === outer
            @test DNESTED_SEEN[] === nothing
        end
    end
end

@testitem "static_transform with a StaticExport spec" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    frag = h.div(
        h.div(; hx_get="/fig?doc=a&name=b", hx_trigger="load"),
        h.div(; hx_get="/fig?doc=a&name=unmapped"),
        h.a("plain"; href="/about"),
        h.img(; src="/asset?id=1"),
        h.button("Run"; hx_post="/run"),
        h.form(h.input(; name="q"); hx_delete="/item/1"),
        h.p("keep"))
    urlmap = url -> url == "/fig?doc=a&name=b" ? "embeds/fig-b.html" :
                    url == "/asset?id=1" ? "assets/1.png" : nothing

    # `:disable`: mapped targets verbatim (relative ones too), everything
    # unmapped exactly as recording treats it.
    html = repr("text/html", static_transform(frag, StaticExport(; url_map=urlmap)))
    @test contains(html, "hx-get=\"embeds/fig-b.html\"")
    @test !contains(html, "name=unmapped")
    @test contains(html, "src=\"assets/1.png\"")
    @test contains(html, "href=\"/about\"")
    @test !contains(html, "hx-post") && !contains(html, "hx-delete")
    @test count("data-static-disabled", html) == 3   # unmapped query, button, form

    # `:remove`: no non-GET attribute and no greyed element survives; mapped
    # and plain content stays.
    removed = repr("text/html",
        static_transform(frag, StaticExport(; url_map=urlmap, controls=:remove)))
    for attr in ("hx-post", "hx-put", "hx-patch", "hx-delete", "disabled")
        @test !contains(removed, attr)
    end
    @test contains(removed, "hx-get=\"embeds/fig-b.html\"")
    @test contains(removed, "keep") && contains(removed, "assets/1.png")
    @test !contains(removed, "Run") && !contains(removed, "name=\"q\"")
    # A value that is itself a removed control is an empty fragment.
    gone = to_response(static_transform(h.button("x"; hx_post="/p"),
                                        StaticExport(; controls=:remove)))
    @test isempty(String(gone.body))

    # The dimming style is injected only where something is dimmed.
    page = h.html(h.head(h.title("t")), h.body(h.button("x"; hx_post="/p")))
    @test contains(repr("text/html", static_transform(page, StaticExport())),
                   "pointer-events:none")
    @test !contains(repr("text/html",
        static_transform(page, StaticExport(; controls=:remove))), "pointer-events")

    # `record_base` keeps the recording prefixing for unmapped rooted addresses.
    based = repr("text/html", static_transform(h.a("x"; href="/a", hx_get="/b"),
                                               StaticExport(; record_base="/site")))
    @test contains(based, "href=\"/site/a\"") && contains(based, "hx-get=\"/site/hx/b\"")

    # The spec form never reads `route!`'s recording registry; the keyword
    # (recording) form still does.
    push!(HTMXObjects._static_kwargs_paths, "/sxkwroute")
    try
        kw = h.div(; hx_get="/sxkwroute")
        @test contains(repr("text/html", static_transform(kw, StaticExport())),
                       "hx-get=\"/sxkwroute\"")
        @test contains(repr("text/html", static_transform(kw)), "data-static-disabled")
    finally
        delete!(HTMXObjects._static_kwargs_paths, "/sxkwroute")
    end

    # Contract violations fail loudly.
    @test_throws ArgumentError StaticExport(; controls=:hide)
    @test_throws ArgumentError static_transform(h.div(; hx_get="/x"),
                                                StaticExport(; url_map=_ -> 42))
end

@testitem "a recording's hx-get names the fragment file it recorded" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: h
    # Lazy tabs in a recorded page load the fragments `record!` wrote, as a
    # plain static server (`python -m http.server`) resolves their addresses:
    # decoded, with no `.html` added. Before, they kept the live address or
    # gained only `<record_base>/hx/`, which only a host serving `/x` as
    # `x.html` answered (snag record-lazy-tab-81f10ec0).
    @htmx struct LazyTabsRecording
        @get index() = tabset("Moretti" => "/arm/moretti2021", "Two words" => "/arm/a%20b",
                              "Home" => "/")
        @get arm(id) = h.p("arm ", id)
    end
    paths = ["/", "/arm/moretti2021", "/arm/a%20b"]
    for (record_base, prefix) in (("", ""), ("/", ""), ("/b", "/b"), (".", "."))
        mktempdir() do dir
            record!(LazyTabsRecording(); record_dir=dir, record_base, paths, markdown=false)
            page = read(joinpath(dir, "index.html"), String)
            gets = [String(m[1]) for m in eachmatch(r"hx-get=\"([^\"]*)\"", page)]
            @test sort(gets) == sort(prefix .* ["/hx/arm/moretti2021.html", "/hx/arm/a%2520b.html",
                                                "/hx/index.html"])
            for url in gets
                file = joinpath(dir, HTTP.URIs.unescapeuri(chopprefix(url, prefix * "/")))
                @test isfile(file)
            end
            # The file is named by the requested path, the route reads it decoded.
            @test occursin("arm a b", read(joinpath(dir, "hx", "arm", "a%20b.html"), String))
        end
    end
end

@testitem "static export walks html_only content" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: h, to_markdown_string
    # `html_only` content is HTML like any other subtree: its controls are
    # disabled or removed and its addresses rewritten. It keeps its empty
    # Markdown projection.
    frag = h.div(html_only(h.button("Delete"; hx_post="/delete")),
                 html_only(h.nav(h.a("Doc"; href="/doc"), h.div(; hx_get="/fig"))),
                 h.p("keep"))
    based = static_transform(frag; record_base="/b")
    html = repr("text/html", based)
    @test !contains(html, "hx-post") && count("data-static-disabled", html) == 1
    @test contains(html, "href=\"/b/doc\"") && contains(html, "hx-get=\"/b/hx/fig.html\"")
    @test to_markdown_string(based) == to_markdown_string(frag)
    removed = repr("text/html", static_transform(frag, StaticExport(; controls=:remove)))
    @test !contains(removed, "Delete") && !contains(removed, "disabled")
    @test contains(removed, "href=\"/doc\"") && contains(removed, "keep")
    gone = static_transform(html_only(h.button("x"; hx_post="/p")), StaticExport(; controls=:remove))
    @test isempty(String(to_response(gone).body))

    # The table helpers put live controls inside `html_only`: a regroupable
    # table's Group by control when it regroups through the server (here lazy
    # groups through a kwargs route), the selection bar, and a grouped-header
    # table whole.
    rows = [(; id="p$i", party) for (i, party) in enumerate(["Acme", "Bakery", "Acme"])]
    regroupable(group_by; server=true) = master_detail_table(["Party"], rows; key=r -> r.id,
        master=r -> (h.td(r.party),), detail=r -> h.p(r.id),
        groupings=["none" => nothing, "party" => r -> r.party], group_by,
        (server ? (; group_by_url="/hotable", group_rows_url=(k, ms) -> "/horows?key=$k") : (;))...,
        searchable=true, selectable="tx")
    page() = h.div(html_only(h.button("Delete"; hx_post="/hodrop")),
        sortable_table(["Name", "Action", "Link"],
            [h.tr(h.td("a"), h.td(h.button("Drop"; hx_post="/hodrop")), h.td(h.a("Doc"; href="/hodoc")))];
            header_groups=["Row" => 2:3]))
    @htmx struct HtmlOnlyRecording
        @get hopage() = page()
        @get hotable(; group_by::Vector{String}=["party"]) = regroupable(group_by)
        @get hobrowser() = regroupable("party"; server=false)
        @get homaster() = master_detail_table(["Party"], rows; key=r -> r.id,
            master=r -> (h.td(r.party),), detail=r -> h.p(r.id),
            groupings=["none" => nothing, "party" => r -> r.party], group_by=["party"],
            group_by_url="/hotable", group_master=(k, ms) -> (h.td(h.strong(last(HTMXObjects.group_path(k)))),))
    end
    mktempdir() do dir
        record!(HtmlOnlyRecording(); record_dir=dir, record_base="/b",
                paths=["/hopage", "/hotable", "/hobrowser", "/homaster"], hx=false, markdown=false)
        recorded = read(joinpath(dir, "hopage.html"), String)
        @test contains(repr("text/html", page()), "hx-post=\"/hodrop\"")
        @test !contains(recorded, "hx-post")
        @test count("data-static-disabled", recorded) == 2
        @test contains(recorded, "href=\"/b/hodoc\"")
        table = read(joinpath(dir, "hotable.html"), String)
        @test occursin(r"<span class=\"htmxo-group-pills\"[^>]* hx-get=\"/hotable\"", repr("text/html", regroupable(["party"])))
        @test occursin(r"<span class=\"htmxo-group-pills\"[^>]* data-static-disabled=\"true\" disabled=\"true\"", table)
        @test !contains(table, "hx-get=\"/hotable\"")
        # A table the browser regroups keeps its control: no request to strip.
        live_pills(page) = occursin(r"<span class=\"htmxo-group-pills\"(?![^>]*data-static-disabled)[^>]*>", page) &&
            contains(page, "onclick=\"htmxoGroupToggle(this)\"")
        browser = read(joinpath(dir, "hobrowser.html"), String)
        @test live_pills(browser)
        # So does one whose `group_master` rows come from the server: only the
        # hidden element that asks for them loses its request.
        master = read(joinpath(dir, "homaster.html"), String)
        @test live_pills(master) &&
            occursin(r"<span hidden=\"true\" data-htmxo-group-refresh=\"\"[^>]* data-static-disabled=\"true\"", master) &&
            !contains(master, "hx-get=\"/hotable\"")
    end
end

@testitem "static export walks semantic elements" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: h
    # A semantic element is walked as its HTML peer: a link's `href`
    # (`external=true` too), an action's `hx-get`, prose links and everything a
    # semantic container holds follow the rules of a hand-built element.
    seen = String[]
    target(url) = (push!(seen, url);
        startswith(url, "/api/") ? replace(url[2:end], r"[/?=]" => "-") * ".json" : nothing)
    frag = h.div(
        h.p("Example: ", SemanticLink("Open", "/api/a"; external=true)),
        SemanticLink("Inside", "/api/b"),
        SemanticAction("Run", "/api/c?x=1"),
        SemanticCard("Card", h.a("nested"; href="/api/d"), SemanticProse("see [prose](/api/e)")),
        SemanticLink("Elsewhere", "https://example.org/f"; external=true))
    mapped = repr("text/html", static_transform(frag, StaticExport(; url_map=target)))
    @test seen == ["/api/a", "/api/b", "/api/c?x=1", "/api/c?x=1", "/api/d", "/api/e",
                   "https://example.org/f"]
    @test contains(mapped, "<a href=\"api-a.json\" target=\"_blank\" rel=\"noopener\"")
    @test contains(mapped, "<a href=\"api-b.json\" class=\"htmxo-semantic-link\"")
    @test contains(mapped, "<a href=\"api-c-x-1.json\" hx-get=\"api-c-x-1.json\"")
    @test contains(mapped, "href=\"api-d.json\"") && contains(mapped, "href=\"api-e.json\"")
    @test contains(mapped, "<a href=\"https://example.org/f\" target=\"_blank\"")
    # Unmapped, the default rules apply: rooted addresses gain `record_base`
    # and an action whose request a static server cannot answer is disabled
    # or removed.
    based = repr("text/html", static_transform(frag; record_base="/b"))
    @test contains(based, "href=\"/b/api/a\"") && contains(based, "href=\"/b/api/b\"")
    @test occursin(r"class=\"htmxo-semantic-action\" data-static-disabled=\"true\"", based)
    @test !contains(based, "hx-get")
    removed = repr("text/html", static_transform(frag, StaticExport(; controls=:remove)))
    @test !contains(removed, "Run") && contains(removed, "Inside")
    # A semantic value a route returns whole is walked too; a plot owns no
    # markup and passes through.
    @test contains(repr("text/html", static_transform(SemanticLink("x", "/api/g"),
                                                      StaticExport(; url_map=target))),
                   "href=\"api-g.json\"")
    plot = SemanticPlot(:layer)
    @test static_transform(plot, StaticExport(; url_map=target)) === plot
end

@testitem "dispatch static= returns a mapped static response" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    route!(StaticExportApp())
    hx = ["HX-Request" => "true"]
    embed(url) = startswith(url, "/sxfig?") ?
        "embeds/" * HTTP.URIs.queryparams(HTTP.URI(url))["name"] * ".html" : nothing
    spec = StaticExport(; url_map=embed, controls=:remove)

    # A query-identified fragment whose `hx-get` targets another
    # query-identified fragment, and that target exported in turn: both come
    # back rewritten to their mapped, relative targets.
    outer = dispatch(:GET, "/sxfig?doc=d&name=a"; headers=hx, static=spec)
    @test outer.status == 200
    ob = String(outer.body)
    @test contains(ob, "figure:d:a")
    @test contains(ob, "hx-get=\"embeds/a-inner.html\"")
    @test contains(ob, "href=\"embeds/detail.html\"")
    inner = dispatch(:GET, "/sxfig?doc=d&name=a-inner"; headers=hx, static=spec)
    @test inner.status == 200
    ib = String(inner.body)
    @test contains(ib, "figure:d:a-inner")
    @test contains(ib, "hx-get=\"embeds/a-inner-inner.html\"")
    for b in (ob, ib), attr in ("hx-post", "hx-put", "hx-patch", "hx-delete", "disabled")
        @test !contains(b, attr)
    end
    @test !contains(ob, "<html")

    # Default controls grey out instead; a full-page export rewrites the
    # `__page__` chrome too and carries the dimming style.
    page = dispatch(:GET, "/sxfig?doc=d&name=p"; static=StaticExport(; url_map=embed))
    @test page.status == 200
    pb = String(page.body)
    @test startswith(pb, "<!DOCTYPE html>")
    @test contains(pb, "href=\"embeds/home.html\"")
    @test contains(pb, "data-static-disabled")
    @test contains(pb, "pointer-events:none")

    # Markdown stays markdown.
    md = dispatch(:GET, "/sxfig?doc=d&name=m"; headers=["Accept" => "text/markdown"],
                  static=spec)
    @test md.status == 200 && contains(String(md.body), "figure:d:m")

    # The same request without `static=` is untouched.
    live = String(dispatch(:GET, "/sxfig?doc=d&name=a"; headers=hx).body)
    @test contains(live, "hx-post=\"/sxrun\"")
    @test contains(live, "hx-get=\"/sxfig?name=a-inner")
    @test !contains(live, "embeds/")

    # A finished response has no value to transform: refused at the call.
    @test_throws StaticExportRefused dispatch(:GET, "/sxraw"; static=spec)
    @test_throws StaticExportRefused dispatch(:GET, "/sxmime"; static=spec)
    @test String(dispatch(:GET, "/sxraw").body) == "raw"
    @test_throws ArgumentError dispatch(:GET, "/sxfig"; static=:yes)
end

@testitem "static_url maps an address inside a payload like an src" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    route!(StaticExportApp())
    hx = ["HX-Request" => "true"]
    seen = String[]
    raster(url) = (push!(seen, url); url == "/sxraster" ? "data/raster.geojson" : nothing)

    # The address inside the script takes the `url_map` target, exactly as the
    # `src` beside it does, and the map saw it, so an exporter that follows
    # every mapped address writes the geometry too.
    exported = String(dispatch(:GET, "/sxmap"; headers=hx,
                               static=StaticExport(; url_map=raster, controls=:remove)).body)
    @test contains(exported, "{\"data\":{\"url\":\"data/raster.geojson\"}}")
    @test contains(exported, "src=\"data/raster.geojson\"")
    @test !contains(exported, "/sxraster")
    @test count(==("/sxraster"), seen) == 2
    @test String(dispatch(:GET, "/sxraster").body) == "{\"type\":\"FeatureCollection\",\"features\":[]}"

    # An unmapped address takes the default rule, as an `src` does.
    based = String(dispatch(:GET, "/sxmap"; headers=hx,
                            static=StaticExport(; record_base="/site")).body)
    @test contains(based, "{\"data\":{\"url\":\"/site/sxraster\"}}")
    @test contains(based, "src=\"/site/sxraster\"")

    # Every other request keeps the live address.
    live = String(dispatch(:GET, "/sxmap"; headers=hx).body)
    @test contains(live, "{\"data\":{\"url\":\"/sxraster\"}}")
    @test static_url(HTTP.Request("GET", "/"), "/sxraster") == "/sxraster"

    # refused: `url_map` returns a String or nothing (StaticExport docstring),
    # here as for the attributes the walk rewrites.
    req = HTTP.Request("GET", "/sxmap")
    req.context[:htmxo_static_export] = StaticExport(; url_map=_ -> 42)
    @test_throws ArgumentError static_url(req, "/sxraster")
end

@testitem "static dispatch is request-scoped under concurrent requests" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit] begin
    import Treebars
    import HTMXObjects: _operation_policies, _registered_types, _static_kwargs_paths,
        _clear_operation_polls!
    route!(StaticExportApp())
    reset_static_gate!()
    hx = ["HX-Request" => "true"]
    policy_before = _operation_policies[StaticExportApp]
    registered_before = _registered_types[StaticExportApp]
    kwargs_before = copy(_static_kwargs_paths)
    try
        Treebars.with_progress(:state; description="static-export-job") do parent
            # The static export blocks inside its route body on the gate...
            exported = Ref{Any}(nothing)
            t = @async exported[] = dispatch(:GET, "/sxslow/s1"; headers=hx,
                                             parent=parent,
                                             static=StaticExport(; controls=:remove))
            sleep(0.5)
            @test !istaskdone(t)

            # ...while ordinary requests keep the app's `:auto` transport and
            # their live markup.
            ordinary = String(dispatch(:GET, "/sxslow/o1"; headers=hx).body)
            @test contains(ordinary, "treebar-poller")
            @test !contains(ordinary, "slow:o1")
            live = String(dispatch(:GET, "/sxfig?doc=d&name=c"; headers=hx).body)
            @test contains(live, "hx-post=\"/sxrun\"")
            @test !contains(live, "disabled")
            @test !istaskdone(t)

            release_static_gate!()
            wait(t)
            body = String(exported[].body)
            @test exported[].status == 200
            @test contains(body, "slow:s1")
            @test !contains(body, "treebar-poller")
            # `parent=` nests the forced-blocking execution under the caller.
            @test contains(Treebars.render_text(parent), "Static export slow embed.")
        end
        @test _operation_policies[StaticExportApp] == policy_before
        @test _operation_policies[StaticExportApp].mode === :auto
        @test _registered_types[StaticExportApp] == registered_before
        @test _static_kwargs_paths == kwargs_before
    finally
        release_static_gate!()
        _clear_operation_polls!()
    end
end

@testitem "dispatch matches loopback bytes" setup=[HTMXOTestFixtures, HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server] begin
    route!(DispatchProbeApp())
    port = free_port()
    serve(; port, async=true)
    base = "http://127.0.0.1:$port"
    try
        cases = [
            (:GET, "/dplot/q?tag=t1&smooth=3", ["Accept" => "text/markdown"], nothing),
            (:GET, "/dplot/h", [], nothing),
            (:POST, "/dsubmit", ["Content-Type" => "application/x-www-form-urlencoded"], "label=hi"),
            (:GET, "/dispatch-missing", [], nothing),
        ]
        for (m, url, hdrs, body) in cases
            # Compile in-process first so the loopback leg never races JIT.
            compiled = body === nothing ? dispatch(m, url; headers=hdrs) :
                dispatch(m, url; headers=hdrs, body=body)
            loop = m === :GET ?
                HTTP.get(base * url; headers=hdrs, status_exception=false, retry=false) :
                HTTP.post(base * url; headers=hdrs, body=something(body, ""),
                          status_exception=false, retry=false)
            @test loop.status == compiled.status
            # Content compare, not wrapper compare: HTTP 1.x normalizes
            # response bodies to bytes at construction while HTTP 2.x keeps
            # the handler's String (and uses EmptyBody for empty), so a raw
            # `==` on `.body` fails cross-version on identical bytes.
            @test String(loop.body) == String(compiled.body)
        end
        # Error parity: same status, and each leg records its own uid-bearing log.
        el = HTTP.get(base * "/dboom"; headers=["Accept" => "text/markdown"],
                      status_exception=false, retry=false)
        ed = dispatch(:GET, "/dboom"; headers=["Accept" => "text/markdown"])
        @test el.status == 500 && ed.status == 500
        ul = HTTP.header(el, "X-HTMXO-Error-Id", "")
        ud = HTTP.header(ed, "X-HTMXO-Error-Id", "")
        @test !isempty(ul) && !isempty(ud) && ul != ud
    finally
        terminate()
    end
end

# A documented route's auto poller carries no separate header label: the
# progress root already shows the docstring SUMMARY — `# Arguments` is curl
# documentation, not a status line (snag `auto-poller-node-11e7c2a6`) — and
# passing the summary as the label would render it three times (badge,
# interim header, root: snag `multi-line-docst-8388ba6a`). The same summary
# feeds the semantic operation title.
@testitem "auto poller labels documented routes with the docstring summary" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _docstring_summary, _operation_poll_label,
        _operation_polling_impl, _property_descriptor, _run_operation,
        _semantic_operation_title

    @htmx struct DocumentedPollApp
        """Rollup with waiting rows and a padded parked tail.

        # Arguments
        - `show`: `active` (default) or `all`.
        """
        @get rollup(; show="active") = h.p("rollup:$show")
        """# Titled route

        Body text here.
        """
        @get titled() = h.p("titled")
        @get bare_route() = h.p("bare")
    end

    # Unit: the summary is the first usable line, never the arguments section.
    doc = "Rollup with waiting rows and a padded parked tail.\n\n# Arguments\n- `show`: `active` (default) or `all`.\n"
    @test _docstring_summary(doc) ==
        "Rollup with waiting rows and a padded parked tail."
    @test _docstring_summary("\n\n  First after blanks.\n\n# Arguments\n") ==
        "First after blanks."
    @test _docstring_summary("# Titled route\n\nBody") == "Titled route"
    @test _docstring_summary("## Deep") == "Deep"
    @test _docstring_summary("#1 priority") == "#1 priority"
    @test _docstring_summary("") === nothing
    @test _docstring_summary("   \n  ") === nothing
    @test _docstring_summary(nothing) === nothing
    # Every documented route — single-line or multi-line — takes the one-copy
    # `label=nothing` promotion: the root already shows the summary, so a
    # separate label would repeat it (snag `multi-line-docst-8388ba6a`).
    @test _operation_poll_label((; description=doc), :rollup) === nothing
    @test _operation_poll_label(
        (; description="Transpiling prepared example"), :index) === nothing
    @test _operation_poll_label(
        (; description="Slow page\n"), :slow) === nothing
    @test _operation_poll_label((; description=""), :rollup) == Long(:rollup)
    @test _operation_poll_label((; description="   \n  "), :rollup) ==
        Long(:rollup)
    @test _operation_poll_label(NamedTuple(), :rollup) == Long(:rollup)

    # Real descriptors: the docstring reaches the descriptor whole (control),
    # and the transported label is `nothing` — the root carries the summary.
    rollup_descriptor = _property_descriptor(DocumentedPollApp, :rollup, :GET)
    @test contains(rollup_descriptor.description, "# Arguments")
    @test _operation_poll_label(rollup_descriptor, :rollup) === nothing
    titled_descriptor = _property_descriptor(DocumentedPollApp, :titled, :GET)
    @test _operation_poll_label(titled_descriptor, :titled) === nothing
    bare_descriptor =
        _property_descriptor(DocumentedPollApp, :bare_route, :GET)
    @test _operation_poll_label(bare_descriptor, :bare_route) ==
        Long(:bare_route)

    # Transport: an `:auto` HTMX request carries `label=nothing` to the
    # poller — the summary rides on the progress root, not the transport.
    app = DocumentedPollApp()
    target = (context=nothing, root=app, leaf=app)
    seen = Ref{Any}()
    old_polling = _operation_polling_impl[]
    _operation_polling_impl[] =
        (_render, _started, _ip, _keys, _call_kwargs, transport) -> begin
            seen[] = transport
            h.aside("polling")
        end
    try
        hx = HTTP.Request("GET", "/rollup?show=all", ["HX-Request" => "true"])
        operation = _run_operation(target, DocumentedPollApp, :rollup,
                                   Verb{:GET}(), hx, 0, 0;
                                   operation_policy=OperationPolicy(:auto))
        @test repr("text/html", operation.value) == "<aside>polling</aside>"
        @test seen[].label === nothing
    finally
        _operation_polling_impl[] = old_polling
    end

    # The semantic operation title shares the summary (one helper, one rule).
    @test _semantic_operation_title((; name=:rollup, doc)) ==
        "Rollup with waiting rows and a padded parked tail."
    @test _semantic_operation_title(
        (; name=:titled, doc="# Titled route\n\nBody")) == "Titled route"
    @test _semantic_operation_title((; name=:bare_route, doc=nothing)) ==
        Long(:bare_route)
end

# End to end: a slow documented route's live auto poller shows its docstring
# summary ONCE — the progress root carries it, so there is no badge label or
# interim header repeating it — and the full docstring stays out of the status
# line (snag `multi-line-docst-8388ba6a`).
@testitem "auto poller header shows the docstring summary while running" setup=[HTMXOTestFixtures, HTMXOTestImports] tags=[:unit, :semantic] begin
    import HTMXObjects: _clear_operation_polls!
    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing

    # The leaf blocks on this until the test releases it, so the initial
    # fragment and the follow-up poll both observe the operation in flight.
    const slow_multiline_gate = Ref(Base.Event())

    @htmx struct SlowDocumentedPollApp
        """Slow rollup with waiting rows and a padded parked tail.

        # Arguments
        - `show`: `active` (default) or `all`.
        """
        @get slow_rollup(; show="active") =
            (wait(slow_multiline_gate[]); h.p("slow:$show"))
    end

    route!(SlowDocumentedPollApp())
    router = HTMXObjects.ROUTER
    function get_body(target)
        req = HTTP.Request("GET", target, ["HX-Request" => "true"])
        String(first(HTTP.Handlers.gethandler(router, req))(req).body)
    end
    try
        html = get_body("/slow_rollup?show=all")
        @test contains(html, "treebar-poller-inner")
        @test contains(html, "treebar-header")
        # No badge label, no interim header: the root carries the one copy.
        @test !contains(html, "treebar-badge-label")
        @test !contains(html, "— running")
        @test length(findall(
            "Slow rollup with waiting rows and a padded parked tail.",
            html)) == 1
        @test !contains(html, "# Arguments")

        poll_match = match(r"hx-get=\"([^\"]+)\"", html)
        @test !isnothing(poll_match)
        poll_url = replace(only(poll_match.captures), "&amp;" => "&")
        polled = get_body(poll_url)
        @test length(findall(
            "Slow rollup with waiting rows and a padded parked tail.",
            polled)) == 1
        @test !contains(polled, "# Arguments")
    finally
        notify(slow_multiline_gate[])
        _clear_operation_polls!()
    end
end

# --- Server-sent events (`@sse`) ---------------------------------------------

@testitem "SSE frames split data lines and validate fields" setup=[HTMXOTestImports] tags=[:unit, :sse] begin
    import HTMXObjects: _sse_frame
    @test _sse_frame("a") == "data: a\n\n"
    # Every line becomes its own `data:` line, whatever the line ending.
    @test _sse_frame("a\nb\r\nc\rd") == "data: a\ndata: b\ndata: c\ndata: d\n\n"
    # An empty payload still carries a `data:` line, or the browser would not
    # dispatch the event at all.
    @test _sse_frame(""; event="close") == "event: close\ndata: \n\n"
    @test _sse_frame("x"; event="done", id=7, retry=1000) ==
        "event: done\nid: 7\nretry: 1000\ndata: x\n\n"
    @test_throws ArgumentError _sse_frame("x"; event="a\nb")
    @test_throws ArgumentError _sse_frame("x"; id="1\r")
    @test_throws ArgumentError _sse_frame("x"; retry=0)
end

@testitem "SSEStream sends rendered frames and reports disconnects" setup=[HTMXOTestImports] tags=[:unit, :sse] begin
    struct _GoneIO <: IO end
    Base.unsafe_write(::_GoneIO, ::Ptr{UInt8}, ::UInt) = throw(Base.IOError("gone", 0))

    buf = IOBuffer()
    req = HTTP.Request("GET", "/feed", ["Last-Event-ID" => "9"])
    sse = SSEStream(buf, req)
    @test isopen(sse)
    @test HTTP.WebSockets.send(sse, h.p("a\nb"); event="tick", id="1")
    @test String(take!(buf)) == "event: tick\nid: 1\ndata: <p>a\ndata: b</p>\n\n"
    @test HTTP.WebSockets.send(sse, "plain")
    @test String(take!(buf)) == "data: plain\n\n"
    @test last_event_id(sse) == "9"
    @test last_event_id(SSEStream(IOBuffer(), HTTP.Request("GET", "/"))) === nothing

    close(sse)
    @test !isopen(sse)
    @test HTTP.WebSockets.send(sse, "late") == false
    @test isempty(take!(buf))

    # A failed write means the client left: `send` answers `false`, the handle
    # closes, and raw writes keep failing.
    gone = SSEStream(_GoneIO(), req)
    @test HTTP.WebSockets.send(gone, "x") == false
    @test !isopen(gone)
    @test_throws Base.IOError write(gone, "x")
end

@testitem "@sse routes register as GET streams outside HTTP-only tooling" setup=[HTMXOTestImports] tags=[:unit, :sse] begin
    import HTMXObjects: _prewarm_descriptor, _sse_frame

    @htmx struct SSEToolingApp
        "A widget feed."
        @sse feed(id::Int; q::String="") = "feed $id $q"
        @get page() = h.p("page")
    end
    route!(SSEToolingApp())

    route = only(filter(r -> r.name === :feed, reflect(SSEToolingApp)))
    @test route.verb === :SSE
    @test route.path == "/feed/{id}"
    @test [p.name for p in route.params if p.source === :path] == [:id]
    @test [p.name for p in route.params if p.source === :query] == [:q]

    router = HTMXObjects.ROUTER
    req = HTTP.Request("GET", "/feed/1")
    @test first(HTTP.Handlers.gethandler(router, req)) !== HTTP.Handlers.default404

    # OpenAPI, prewarm, and generated forms are HTTP request/response tools.
    @test collect(keys(openapi(SSEToolingApp).paths)) == ["/page"]
    skipped = _prewarm_descriptor("http://127.0.0.1:1", route, true, 1.0)
    @test skipped.status === nothing
    @test contains(skipped.error, "sse skipped")
    @test_throws ArgumentError operation_form(SSEToolingApp(), route)

    # In-process dispatch has no connection to stream on.
    resp = dispatch(:GET, "/feed/1")
    @test resp.status == 500
    @test HTTP.header(resp, "X-HTMXO-Error-Id", "") != ""
end

@testitem "htmx() loads the SSE extension that sse_region needs" setup=[HTMXOTestImports] tags=[:unit, :sse] begin
    html = repr("text/html", htmx(h.main()))
    @test contains(html, "htmx-ext-sse@2.2.4/dist/sse.min.js")
    @test first(findfirst("htmx.org@", html)) < first(findfirst("htmx-ext-sse@", html))
    @test !contains(repr("text/html", htmx(h.main(); sse_version=nothing)), "htmx-ext-sse")
    # An extension must follow htmx itself; without the shell's htmx it stays out.
    @test !contains(repr("text/html", htmx(h.main(); htmx_version=nothing)), "htmx-ext-sse")

    region = repr("text/html", sse_region("/feed?q=1", h.p("waiting")))
    @test contains(region, "hx-ext=\"sse\"")
    @test contains(region, "sse-connect=\"/feed?q=1\"")
    @test contains(region, "sse-close=\"close\"")
    @test contains(region, "sse-swap=\"message,done\"")
    @test contains(region, "<p>waiting</p>")
    @test contains(repr("text/html", sse_region("/f"; swap="beforeend", events="tick")),
                   "sse-swap=\"tick\" hx-swap=\"beforeend\"")
end

@testitem "htmx() loads the ws extension that @ws routes need" setup=[HTMXOTestImports] tags=[:unit, :ws] begin
    html = repr("text/html", htmx(h.main()))
    @test contains(html, "htmx-ext-ws@2.0.4/dist/ws.min.js")
    @test first(findfirst("htmx.org@", html)) < first(findfirst("htmx-ext-ws@", html))
    @test !contains(repr("text/html", htmx(h.main(); ws_version=nothing)), "htmx-ext-ws")
    # An extension must follow htmx itself; without the shell's htmx it stays out.
    @test !contains(repr("text/html", htmx(h.main(); htmx_version=nothing)), "htmx-ext-ws")
end

@testitem "@sse streams events, final values, and errors end to end" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:integration, :server, :sse] begin
    using Sockets
    using HTTP.WebSockets: send

    const SSE_FOREVER_EXITED = Ref(false)

    @htmx struct SSEServeApp
        @sse ticks(; n::Int=2) = begin
            for i in 1:n
                send(__sse__, h.p("tick $i\nsecond line"); id=string(i))
            end
            h.div("finished $n")
        end
        @sse boom() = begin
            send(__sse__, "before")
            error("kaboom")
        end
        @sse resume() = "resumed after $(something(last_event_id(__sse__), "none"))"
        @sse quiet() = (sleep(0.4); "late")
        @sse forever() = begin
            while isopen(__sse__)
                send(__sse__, "beat")
                sleep(0.02)
            end
            SSE_FOREVER_EXITED[] = true
            nothing
        end
    end

    # Keep-alive comments (`: …`) can interleave with any stream; the event
    # sequence is what the assertions below pin down.
    frames(body) = filter(f -> !isempty(f) && !startswith(f, ":"), split(body, "\n\n"))
    function stream(path, headers=Pair{String,String}[])
        r = HTTP.get("http://127.0.0.1:$port$path", headers;
                     status_exception=false, retry=false, readtimeout=60)
        r, String(r.body)
    end

    route!(SSEServeApp())
    port = free_port()
    heartbeat = HTMXObjects._SSE_HEARTBEAT_SECONDS[]
    serve(; port, async=true)
    try
        r, body = stream("/ticks?n=2")
        @test r.status == 200
        @test startswith(HTTP.header(r, "Content-Type", ""), "text/event-stream")
        @test HTTP.header(r, "Cache-Control", "") == "no-cache"
        @test frames(body) == [
            "id: 1\ndata: <p>tick 1\ndata: second line</p>",
            "id: 2\ndata: <p>tick 2\ndata: second line</p>",
            "event: done\ndata: <div>finished 2</div>",
            "event: close\ndata: ",
        ]

        # A failing body still ends the stream: the recorded error article is
        # the final `done` value, and `close` stops the browser reconnecting.
        r, body = stream("/boom")
        @test r.status == 200
        got = frames(body)
        @test got[1] == "data: before"
        @test startswith(got[2], "event: done\ndata: <article aria-invalid=\"true\">")
        @test got[3] == "event: close\ndata: "

        # Arguments are validated before the stream starts: a bad request is
        # an ordinary error response (which also stops EventSource retries),
        # and an unparseable value is the caller's fault: a recorded 400.
        r, body = stream("/ticks?n=many")
        @test r.status == 400
        @test !startswith(HTTP.header(r, "Content-Type", ""), "text/event-stream")
        @test HTTP.header(r, "X-HTMXO-Error-Id", "") != ""

        _, body = stream("/resume", ["Last-Event-ID" => "41"])
        @test frames(body)[1] == "event: done\ndata: resumed after 41"

        HTMXObjects._SSE_HEARTBEAT_SECONDS[] = 0.05
        _, body = stream("/quiet")
        @test contains(body, ": keepalive\n\n")
        @test "event: done\ndata: late" in frames(body)
        HTMXObjects._SSE_HEARTBEAT_SECONDS[] = heartbeat

        # A client that leaves ends an open-ended body at its next write.
        sock = Sockets.connect("127.0.0.1", port)
        write(sock, "GET /forever HTTP/1.1\r\nHost: localhost\r\n\r\n")
        @test contains(String(readavailable(sock)), "text/event-stream")
        close(sock)
        @test timedwait(() -> SSE_FOREVER_EXITED[], 10) === :ok
    finally
        HTMXObjects._SSE_HEARTBEAT_SECONDS[] = heartbeat
        terminate()
    end
end

# The runtime ledger is server-agnostic: `track_requests` wraps any
# `HTTP.Request -> HTTP.Response` handler, so these drive it with plain
# functions and never start a server.
@testitem "track_requests records in-flight and finished requests" setup=[HTMXOTestImports] tags=[:unit] begin
    import HTMXObjects: _request_pipeline, _runtime_redact_target

    tracker = RuntimeTracker(; history_limit=3)
    gate = Base.Event()
    entered = Base.Event()
    handler = function (req)
        if req.target == "/slow"
            notify(entered)
            wait(gate)
        end
        req.target == "/boom" && error("handler exploded")
        HTTP.Response(req.target == "/missing" ? 404 : 200, "ok")
    end
    app = track_requests(handler; tracker)

    # In flight: visible with a growing age, absent from the history.
    slow = Threads.@spawn app(HTTP.Request("GET", "/slow"))
    wait(entered)
    live = runtime_snapshot(tracker)
    @test [r.target for r in live.inflight] == ["/slow"]
    @test only(live.inflight).running
    @test isempty(live.history)
    notify(gate)
    @test fetch(slow).status == 200

    # Finished: status, kind and handling time; a throwing handler still
    # leaves a 500 record behind and the exception propagates unchanged.
    app(HTTP.Request("GET", "/missing", ["HX-Request" => "true"]))
    @test_throws ErrorException app(HTTP.Request("GET", "/boom"))
    snap = runtime_snapshot(tracker)
    @test isempty(snap.inflight)
    @test [r.target for r in snap.history] == ["/boom", "/missing", "/slow"]
    boom, missing, slow_row = snap.history
    @test boom.status == 500
    @test contains(boom.error, "handler exploded")
    @test missing.status == 404 && missing.kind === :htmx
    @test HTMXObjects._runtime_request_kind(HTTP.Request("GET", "/feed",
        ["Accept" => "text/event-stream"])) === :sse
    @test slow_row.status == 200 && slow_row.kind === :page
    @test slow_row.duration > 0 && !slow_row.running
    @test all(r -> r.mode === :none && r.route == "" && r.job == 0, snap.history)

    # Bounded history, oldest dropped first.
    app(HTTP.Request("GET", "/fourth"))
    @test [r.target for r in runtime_snapshot(tracker).history] ==
          ["/fourth", "/boom", "/missing"]
    configure_runtime!(tracker; history_limit=1)
    @test [r.target for r in runtime_snapshot(tracker).history] == ["/fourth"]

    # Per-route stats group by method + path when no route pattern matched.
    configure_runtime!(tracker; history_limit=10)
    app(HTTP.Request("GET", "/fourth"))
    stats = runtime_snapshot(tracker).routes
    @test only(stats).route == "GET /fourth"
    @test only(stats).count == 2
    @test only(stats).errors == 0

    # Operation and page-load tokens are bearer capabilities: their values,
    # and credential-looking parameters, never reach the ledger.
    @test _runtime_redact_target(
        "/r?__htmxo_operation=abc&x=1&api_key=k&__htmxo_poll=1&Session_Id=s") ==
        "/r?__htmxo_operation=…&x=1&api_key=…&__htmxo_poll=1&Session_Id=…"
    @test _runtime_redact_target("/plain") == "/plain"
    app(HTTP.Request("GET", "/fourth?__htmxo_page_load=secret&page=2"))
    newest = first(runtime_snapshot(tracker).history)
    @test newest.target == "/fourth?__htmxo_page_load=…&page=2"
    @test newest.path == "/fourth"

    # Follow-up polls are counted on their job, not kept in the history,
    # unless the tracker asks for them.
    app(HTTP.Request("GET", "/fourth?__htmxo_poll=1"))
    @test first(runtime_snapshot(tracker).history).target != "/fourth?__htmxo_poll=1"
    configure_runtime!(tracker; record_polls=true)
    app(HTTP.Request("GET", "/fourth?__htmxo_poll=1"))
    @test first(runtime_snapshot(tracker).history).kind === :poll

    # Disabled trackers pass requests straight through.
    configure_runtime!(tracker; enabled=false)
    before = runtime_snapshot(tracker).process.total_requests
    @test app(HTTP.Request("GET", "/fourth")).status == 200
    @test runtime_snapshot(tracker).process.total_requests == before

    clear_runtime_history!(tracker)
    @test isempty(runtime_snapshot(tracker).history)

    # A ledger failure is logged and swallowed: bookkeeping never takes a
    # request down with it.
    @test (@test_logs (:warn, r"runtime tracking failed") match_mode=:any HTMXObjects._runtime_guarded(
        () -> error("ledger broke"), "probe")) === nothing

    # `serve`'s pipeline installs the tracker outside any caller middleware,
    # which therefore already sees the live request record.
    HTTP.register!(HTMXObjects.ROUTER, "GET", "/via-serve", req -> HTTP.Response(204))
    tracked_before_caller = Ref(false)
    existing(handler) = function (req)
        tracked_before_caller[] = haskey(req.context, HTMXObjects._RUNTIME_REQUEST_KEY)
        handler(req)
    end
    wrapped = _request_pipeline([existing], nothing, nothing, tracker)
    configure_runtime!(tracker; enabled=true)
    @test wrapped(HTTP.Request("GET", "/via-serve")).status == 204
    @test tracked_before_caller[]
    @test first(runtime_snapshot(tracker).history).target == "/via-serve"
end

@testitem "runtime jobs follow long-running operations" setup=[HTMXOTestImports] tags=[:integration, :semantic] begin
    import Treebars
    import HTMXObjects: _clear_operation_polls!
    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing

    const runtime_job_gate = Ref(Base.Event())
    const runtime_fail_gate = Ref(Base.Event())
    const runtime_job_tracker = RuntimeTracker()

    @htmx struct RuntimeJobApp
        "Crunch the numbers"
        @queued @get runtime_crunch(n::Int) = (wait(runtime_job_gate[]); h.p("crunched:$n"))
        @queued @get runtime_doomed() = (wait(runtime_fail_gate[]); error("doomed job"))
        @get runtime_quick() = h.p("quick")
        @include runtime_dash = RuntimeRoutes(; tracker=runtime_job_tracker)
    end

    route!(RuntimeJobApp())
    router = HTMXObjects.ROUTER
    app = track_requests(router; tracker=runtime_job_tracker)
    function drive(target; hx=true, method="GET")
        headers = hx ? ["HX-Request" => "true"] : Pair{String,String}[]
        app(HTTP.Request(method, target, headers, UInt8[]))
    end
    poll_url(body) = replace(only(match(
        r"hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\"", body).captures), "&amp;" => "&")
    snapshot() = runtime_snapshot(runtime_job_tracker)

    _clear_operation_polls!()
    try
        # A route that outlives the grace period becomes one running job,
        # linked to the request that started it.
        started = drive("/runtime_crunch/7")
        @test started.status == 200
        body = String(started.body)
        snap = snapshot()
        job = only(snap.running)
        @test job.label == "Crunch the numbers"
        @test job.state === :running
        @test job.route == "GET /runtime_crunch/{n}"
        @test job.target == "/runtime_crunch/7"
        @test job.requests == 1 && job.polls == 0
        request = only(r for r in snap.history if r.path == "/runtime_crunch/7")
        @test request.job == job.id
        @test request.mode === :polling
        @test request.route == "GET /runtime_crunch/{n}"

        # Follow-up polls count against the job and stay out of the history.
        url = poll_url(body)
        @test contains(url, "__htmxo_operation=")
        drive(url); drive(url)
        snap = snapshot()
        @test only(snap.running).polls == 2
        @test count(r -> r.path == "/runtime_crunch/7", snap.history) == 1
        @test !any(r -> contains(r.target, only(match(
            r"__htmxo_operation=([^&]+)", url).captures)), snap.history)

        # The dashboard shows the running job, hides its own requests, and
        # renders inline (it is `@fresh`: never queued behind the jobs).
        dash = drive("/runtime_dash"; hx=false)
        @test dash.status == 200
        html = String(dash.body)
        @test contains(html, "Running jobs")
        @test contains(html, "Crunch the numbers")
        @test contains(html, "hx-trigger=\"every 2s\"")
        @test contains(html, "/runtime_dash/panel")
        @test !contains(html, "__htmxo_operation=" * only(match(
            r"__htmxo_operation=([^&]+)", url).captures))
        paused = String(drive("/runtime_dash/panel?live=false").body)
        @test contains(paused, "Resume")
        @test !contains(paused, "hx-trigger")
        json = drive("/runtime_dash/snapshot")
        @test HTTP.header(json, "Content-Type") == "application/json"
        @test contains(String(json.body), "\"label\":\"Crunch the numbers\"")
        @test !any(r -> startswith(r.path, "/runtime_dash"), snapshot().history)

        # Releasing the work finishes the job with its wall time.
        notify(runtime_job_gate[])
        @test timedwait(() -> isempty(snapshot().running), 10.0;
                        pollint=0.01) === :ok
        done = only(snapshot().finished)
        @test done.state === :done
        @test done.duration > 0
        @test done.polls == 2
        @test isempty(done.error)

        # A failing job is recorded as failed with the error's summary.
        String(drive("/runtime_doomed").body)
        @test length(snapshot().running) == 1
        notify(runtime_fail_gate[])
        @test timedwait(() -> isempty(snapshot().running), 10.0;
                        pollint=0.01) === :ok
        failed = first(snapshot().finished)
        @test failed.state === :failed
        @test contains(failed.error, "doomed job")
        failed_html = String(drive("/runtime_dash/panel").body)
        @test contains(failed_html, "doomed job")

        # Every tracked HTMXObjects request carries its route pattern and
        # the transport the operation layer chose.
        drive("/runtime_quick")
        quick = first(r for r in snapshot().history if r.path == "/runtime_quick")
        @test quick.route == "GET /runtime_quick"
        @test quick.mode === :polling

        # Clearing forgets finished work only.
        drive("/runtime_dash/clear"; method="POST")
        @test isempty(snapshot().history)
        @test isempty(snapshot().finished)
    finally
        notify(runtime_job_gate[])
        notify(runtime_fail_gate[])
        _clear_operation_polls!()
    end
end

# The `track_job=false` the operation layer passes to
# `Treebars.polling_fetchindex` is only understood by Treebars
# generations carrying the job-tracking hook (`8bde866`, where it
# arrived together with `htmx_render_board`): older Treebars forwards
# the unknown kwarg into `fetchindex`, where the route's strict
# `iscached` rejects it and poisons every later poll (snag
# track-job-forwar-44464e91). Pin both branches of the guard.
@testitem "operation Treebars kwargs track jobs only on hook-capable Treebars" setup=[HTMXOTestImports] tags=[:unit, :semantic] begin
    import Treebars

    extension = Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt)
    @test extension !== nothing

    transport = (poll_url="/poll", label=nothing, poll_interval="200ms",
                 keep_progress=true, error_obj=nothing, req=nothing)
    hooked = extension._operation_treebars_kwargs(transport, true)
    @test hooked[:track_job] === false
    @test hooked[:poll_url] == "/poll"
    unhooked = extension._operation_treebars_kwargs(transport, false)
    @test !haskey(unhooked, :track_job)
    @test unhooked[:poll_url] == "/poll"
    # The probe agrees with the loaded Treebars generation on both sides
    # of the hook: it is the board binding, not a version number.
    @test extension._treebars_tracks_jobs() ==
        isdefined(Treebars, :htmx_render_board)
end

# A grace-crossing `:auto` operation must keep answering running
# pollers until it resolves — through the REAL Treebars extension, on
# Treebars generations both with and without the job-tracking hook.
# Before the `track_job` guard, an old Treebars turned the first
# mid-flight poll terminal: the unknown kwarg leaked into `fetchindex`,
# the route's strict `iscached` threw, and the recorded failure made
# every later poll render the failure article (snag
# track-job-forwar-44464e91). The job assertions pin the other half:
# the operation registers exactly once however the hook answers.
@testitem "mid-flight polls stay live until a grace-crossing operation resolves" setup=[HTMXOTestImports] tags=[:integration, :semantic] begin
    import Treebars
    import HTMXObjects: _clear_operation_polls!
    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing

    const midflight_gate = Ref(Base.Event())
    const midflight_tracker = RuntimeTracker()

    @htmx struct MidflightApp
        "Crunch the numbers"
        @queued @get midflight_slow(; n::Int=0) = (wait(midflight_gate[]); h.p("midflight:$n"))
    end

    route!(MidflightApp())
    router = HTMXObjects.ROUTER
    app = track_requests(router; tracker=midflight_tracker)
    function drive(target; hx=true, method="GET")
        headers = hx ? ["HX-Request" => "true"] : Pair{String,String}[]
        app(HTTP.Request(method, target, headers, UInt8[]))
    end
    poll_url(body) = replace(only(match(
        r"hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\"", body).captures), "&amp;" => "&")
    snapshot() = runtime_snapshot(midflight_tracker)

    _clear_operation_polls!()
    try
        started = drive("/midflight_slow?n=1")
        @test started.status == 200
        url = poll_url(String(started.body))
        # One job from the operation layer's own retain — the Treebars
        # hook must not register it a second time where it exists.
        job = only(snapshot().running)
        @test job.polls == 0

        # Mid-flight polls keep answering running pollers, never the
        # terminal failure article. The sleep is the tripwire's arm, not
        # timing slack: without a yield, a single-threaded runner never
        # schedules the pre-fix duplicate compute before these polls, so
        # its recorded failure would not exist yet to catch. The gate
        # keeps the operation itself mid-flight across the sleep.
        sleep(0.5)
        first = drive(url)
        @test first.status == 200
        first_body = String(first.body)
        @test contains(first_body, "__htmxo_poll")
        # Terminal MARKUP — the running poller's own `hx-select` names
        # `.treebar-terminal-content`, so the bare substring is not the
        # discriminator; the failure article's `class="treebar-terminal…"`
        # is.
        @test !contains(first_body, "class=\"treebar-terminal")
        second = drive(url)
        @test contains(String(second.body), "__htmxo_poll")
        @test only(snapshot().running).polls == 2

        # Releasing the work resolves the operation to its fragment.
        notify(midflight_gate[])
        @test timedwait(() -> isempty(snapshot().running), 10.0;
                        pollint=0.01) === :ok
        done = drive(url)
        @test contains(String(done.body), "midflight:1")
    finally
        notify(midflight_gate[])
        _clear_operation_polls!()
    end
end

# Every operation execution is a job from its start, whatever transport it
# takes: it shows once it outlives the grace period (with its progress tree read
# from DynamicObjects while it runs inline) and is forgotten if it is faster.
@testitem "blocking operations are runtime jobs too" setup=[HTMXOTestImports] tags=[:integration, :semantic] begin
    import Treebars
    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing

    const blocking_gate = Ref(Base.Event())
    const blocking_tracker = RuntimeTracker()

    @htmx struct BlockingJobApp
        "Save the upload"
        @queued @post blocking_save(n::Int) = (wait(blocking_gate[]); h.p("saved:$n"))
        "Fresh crunch"
        @queued @fresh @direct @get blocking_fresh() = (wait(blocking_gate[]); h.p("fresh"))
        "Raw response"
        @queued @get blocking_raw()::HTTP.Response = (wait(blocking_gate[]); HTTP.Response(200, "raw"))
        "Plain crunch"
        @queued @get blocking_plain(n::Int) = (wait(blocking_gate[]); h.p("plain:$n"))
        "Doomed save"
        @queued @post blocking_doomed() = (sleep(0.3); error("disk full"))
        @queued @post blocking_quick() = h.p("quick")
    end
    @htmx struct BlockingPolicyJobApp
        "Policy crunch"
        @queued @get blocking_policy() = (wait(blocking_gate[]); h.p("policy"))
    end

    route!(BlockingJobApp())
    route!(BlockingPolicyJobApp(); operation_policy=OperationPolicy(:blocking))
    router = HTMXObjects.ROUTER
    app = track_requests(router; tracker=blocking_tracker)
    drive(target; method="GET", hx=false) = app(HTTP.Request(method, target,
        hx ? ["HX-Request" => "true"] : Pair{String,String}[], UInt8[]))
    running() = runtime_jobs(blocking_tracker)
    labels(rows) = sort!([r.label for r in rows])

    try
        # Compile the quick route first: a first call's compile time alone can
        # outlast the grace period.
        drive("/blocking_quick"; method="POST")
        clear_runtime_history!(blocking_tracker)

        # Non-HTMX POST/`@direct`/declared HTTP.Response/plain non-HTMX
        # GET/:blocking policy: none of them polls, all of them answer inline
        # — and all of them are jobs while they run.
        tasks = [
            Threads.@spawn(drive("/blocking_save/1"; method="POST")),
            Threads.@spawn(drive("/blocking_fresh"; hx=true)),
            Threads.@spawn(drive("/blocking_raw"; hx=true)),
            Threads.@spawn(drive("/blocking_plain/2")),
            Threads.@spawn(drive("/blocking_policy"; hx=true)),
        ]
        @test timedwait(() -> length(running()) == 5, 20.0; pollint=0.02) === :ok
        rows = running()
        @test labels(rows) == ["Fresh crunch", "Plain crunch", "Policy crunch",
                               "Raw response", "Save the upload"]
        @test all(r -> r.state === :running && r.duration >= 0.1, rows)
        save = only(r for r in rows if r.label == "Save the upload")
        @test save.route == "POST /blocking_save/{n}"
        @test save.target == "/blocking_save/1"
        @test save.scope === :request
        # A cached route's tree is read from DynamicObjects while it runs
        # inline — once DynamicObjects has registered it, which can lag the
        # job becoming visible on a slow runner.
        plain_row() = only(r for r in running() if r.label == "Plain crunch")
        @test timedwait(() -> plain_row().progress isa Treebars.ProgressNode, 10.0;
                        pollint=0.02) === :ok
        # The in-flight request links to its job.
        inflight = runtime_snapshot(blocking_tracker).inflight
        @test only(r for r in inflight if r.path == "/blocking_save/1").job == save.id
        @test length(runtime_snapshot(blocking_tracker).running) == 5

        notify(blocking_gate[])
        @test all(t -> fetch(t).status == 200, tasks)
        @test isempty(running())
        done = runtime_jobs(blocking_tracker; states=(:done, :failed))
        @test labels(done) == ["Fresh crunch", "Plain crunch", "Policy crunch",
                               "Raw response", "Save the upload"]
        @test all(r -> r.state === :done && r.duration >= 0.1, done)
        @test only(r for r in done if r.label == "Plain crunch").progress isa Treebars.ProgressNode
        @test only(r for r in runtime_snapshot(blocking_tracker).history
                   if r.path == "/blocking_plain/2").job > 0

        # A failing slow execution is a failed job with the error's summary.
        drive("/blocking_doomed"; method="POST")
        failed = only(runtime_jobs(blocking_tracker; states=:failed))
        @test failed.label == "Doomed save"
        @test contains(failed.error, "disk full")

        # Faster than the grace period: a request, not a job.
        before = runtime_snapshot(blocking_tracker).process.total_jobs
        drive("/blocking_quick"; method="POST")
        @test runtime_snapshot(blocking_tracker).process.total_jobs == before
        @test only(r for r in runtime_snapshot(blocking_tracker).history
                   if r.path == "/blocking_quick").job == 0
        @test length(runtime_jobs(blocking_tracker; states=(:done, :failed))) == 6

        # `states`, `filter` and `recent` narrow the rows.
        @test length(runtime_jobs(blocking_tracker; states=(:done,),
                                  filter=r -> startswith(r.route, "POST"))) == 1
        @test isempty(runtime_jobs(blocking_tracker; states=(:done, :failed), recent=0))
        @test_throws ArgumentError runtime_jobs(blocking_tracker; states=(:paused,))
    finally
        notify(blocking_gate[])
    end
end

# Work HTMXObjects did not start is a job too: a hand-rolled Treebars poller
# reports its compute through `track_job!`, and apps can call it directly.
@testitem "hand-rolled pollers and track_job! are runtime jobs" setup=[HTMXOTestImports] tags=[:integration, :semantic] begin
    import Treebars
    using HTMXObjects: DynamicObjects

    const hand_gate = Ref(Base.Event())
    const hand_tracker = RuntimeTracker()

    DynamicObjects.@dynamicstruct struct HandRolledIP
        __status__ = Treebars.initialize_progress!(:state; description="hand-rolled")
        fit(key::String) = (wait(hand_gate[]); "fit:$key")
    end
    const hand_ip = getproperty(HandRolledIP(), :fit)

    @htmx struct HandRolledJobApp
        @fresh @direct @get hand_fit(key::String) = Treebars.polling_fetchindex(
                hand_ip, key; poll_url="/hand_fit/$key", label="Hand-rolled fit",
                req=__req__) do rv
            h.p(rv)
        end
    end
    route!(HandRolledJobApp())
    router = HTMXObjects.ROUTER
    app = track_requests(router; tracker=hand_tracker)
    drive(target) = app(HTTP.Request("GET", target, ["HX-Request" => "true"], UInt8[]))
    running() = runtime_jobs(hand_tracker)

    # Hand-rolled job reporting lives in Treebars' `polling_fetchindex`
    # (`track_job`, which arrived together with `htmx_render_board`): below
    # that generation the poller renders but reports no job (snag
    # full-tag-semanti-d1d3b646).
    hooked = isdefined(Treebars, :htmx_render_board)

    try
        body = String(drive("/hand_fit/a").body)
        @test contains(body, "treebar-poller-inner")
        if !hooked
            # The poller renders; without the hook nothing reports the job.
            @test isempty(running())
            notify(hand_gate[])
        else
            @test timedwait(() -> length(running()) == 1, 10.0; pollint=0.02) === :ok
            job = only(running())
            @test job.label == "Hand-rolled fit"
            @test job.route == "GET /hand_fit/{key}"
            @test job.target == "/hand_fit/a"
            @test job.progress isa Treebars.ProgressNode
            @test job.polls == 0
            # The poller's follow-up requests are polls on the same job.
            drive("/hand_fit/a"); drive("/hand_fit/a")
            @test only(running()).polls == 2
            @test all(r -> r.job == job.id, [r for r in runtime_snapshot(hand_tracker).history
                                             if r.target == "/hand_fit/a"])
            notify(hand_gate[])
            @test timedwait(() -> isempty(running()), 10.0; pollint=0.02) === :ok
            @test only(r for r in runtime_jobs(hand_tracker; states=:done)
                       if r.label == "Hand-rolled fit").id == job.id
        end
    finally
        notify(hand_gate[])
    end

    # Direct use: a task an app spawned, reported without any request.
    warm = Threads.@spawn (sleep(0.3); 42)
    id = track_job!(warm; label="Warm-up", tracker=hand_tracker)
    @test id > 0
    @test track_job!(warm; tracker=hand_tracker) == id   # same work: a poll
    @test timedwait(() -> any(r -> r.id == id,
        runtime_jobs(hand_tracker; states=:done)), 10.0; pollint=0.02) === :ok
    warmed = only(r for r in runtime_jobs(hand_tracker; states=:done) if r.id == id)
    @test warmed.label == "Warm-up"
    @test warmed.polls == 1
    @test warmed.scope === :none
    @test warmed.route == "" && warmed.target == ""

    broken = Threads.@spawn (sleep(0.2); error("warm-up broke"))
    broken_id = track_job!(broken; label="Broken warm-up", tracker=hand_tracker)
    @test timedwait(() -> any(r -> r.id == broken_id,
        runtime_jobs(hand_tracker; states=:failed)), 10.0; pollint=0.02) === :ok
    @test contains(only(runtime_jobs(hand_tracker; states=:failed)).error, "warm-up broke")

    # Nothing to track, or tracking off: no job, and never an error.
    @test track_job!(nothing; tracker=hand_tracker) == 0
    configure_runtime!(hand_tracker; enabled=false)
    @test track_job!(Threads.@spawn(1); tracker=hand_tracker) == 0
    configure_runtime!(hand_tracker; enabled=true)
end

# Per-session boards: `jobs_board(; mine=req)` shows the jobs started under the
# requesting session's root-provider scope and key, never another session's.
@testitem "jobs_board(; mine=req) shows only the requesting session's jobs" setup=[HTMXOTestImports] tags=[:integration, :semantic] begin
    import Treebars

    const session_gate = Ref(Base.Event())
    const session_tracker = RuntimeTracker()

    @htmx struct SessionJobsApp
        "Session crunch"
        @queued @get session_crunch(n::Int) = (wait(session_gate[]); h.p("crunched:$n"))
        @fresh @direct @get my_jobs() = jobs_board(; mine=__req__, poll_url="/my_jobs",
                                           id="my-jobs")
    end
    @htmx struct RequestScopedJobsApp
        "Request crunch"
        @queued @get request_crunch() = (wait(session_gate[]); h.p("crunched"))
        @fresh @direct @get request_jobs() = jobs_board(; mine=__req__, id="request-jobs")
    end
    session_key(req) = HTTP.header(req, "X-Session", "anonymous")
    route!(SessionJobsApp(); root_provider=RootProvider(scope=:session,
        key=session_key, retention=RootRetention()))
    route!(RequestScopedJobsApp())
    router = HTMXObjects.ROUTER
    app = track_requests(router; tracker=session_tracker)
    drive(target, session="anonymous") = app(HTTP.Request("GET", target,
        ["HX-Request" => "true", "X-Session" => session], UInt8[]))
    board(session) = String(drive("/my_jobs", session).body)

    # Board markup is Treebars' `htmx_render_board` where the loaded
    # generation has it, else the plain-list fallback (snag
    # full-tag-semanti-d1d3b646).
    hooked = isdefined(Treebars, :htmx_render_board)

    try
        drive("/session_crunch/1", "alice")
        drive("/session_crunch/2", "bob")
        drive("/request_crunch")
        rows = runtime_jobs(session_tracker)
        @test length(rows) == 3
        alice = only(r for r in rows if r.target == "/session_crunch/1")
        bob = only(r for r in rows if r.target == "/session_crunch/2")
        request_job = only(r for r in rows if r.target == "/request_crunch")
        @test alice.scope === :session && bob.scope === :session
        @test request_job.scope === :request
        # The provider key never reaches a row, not even as its digest.
        @test !hasproperty(alice, :session)
        @test !contains(HTMXObjects._schema_json(runtime_snapshot(session_tracker)),
                        "alice")

        alice_board = board("alice")
        if hooked
            @test contains(alice_board, "class=\"treebar-board\" id=\"my-jobs\"")
            @test contains(alice_board, "data-treebar-key=\"$(alice.id)\"")
            @test !contains(alice_board, "data-treebar-key=\"$(bob.id)\"")
            @test !contains(alice_board, "data-treebar-key=\"$(request_job.id)\"")
        else
            # The plain-list fallback: same session filter, `data-htmxo-job`
            # keys and rendered targets instead of treebar keys.
            @test contains(alice_board, "<section id=\"my-jobs\" class=\"htmxo-jobs\"")
            @test contains(alice_board, "data-htmxo-job=\"$(alice.id)\"")
            @test !contains(alice_board, "data-htmxo-job=\"$(bob.id)\"")
            @test !contains(alice_board, "data-htmxo-job=\"$(request_job.id)\"")
            @test contains(alice_board, "<code>/session_crunch/1</code>")
            @test !contains(alice_board, "<code>/session_crunch/2</code>")
        end
        @test contains(alice_board, "hx-get=\"/my_jobs\"")
        bob_board = board("bob")
        if hooked
            @test contains(bob_board, "data-treebar-key=\"$(bob.id)\"")
            @test !contains(bob_board, "data-treebar-key=\"$(alice.id)\"")
        else
            @test contains(bob_board, "data-htmxo-job=\"$(bob.id)\"")
            @test !contains(bob_board, "data-htmxo-job=\"$(alice.id)\"")
        end
        # A session with no jobs sees an empty board.
        carol_board = board("carol")
        @test !contains(carol_board, "treebar-board-item")
        @test contains(carol_board, "No running jobs.")
        # Request scope: every request is its own session, so nothing matches.
        @test !contains(String(drive("/request_jobs").body), "treebar-board-item")

        # The global view is an explicit opt-in.
        @test_throws ArgumentError jobs_board(; tracker=session_tracker)
        everyone = repr("text/html", jobs_board(; all=true, tracker=session_tracker))
        key_attr = hooked ? "data-treebar-key" : "data-htmxo-job"
        @test all(r -> contains(everyone, "$key_attr=\"$(r.id)\""), rows)
        # The same filter on the data API.
        alice_req = HTTP.Request("GET", "/", ["X-Session" => "alice"])
        HTMXObjects._runtime_note_session!(alice_req,
            OperationContext(alice_req, "", "/", :http, :session, "alice"))
        @test [r.id for r in runtime_jobs(session_tracker; mine=alice_req)] == [alice.id]
    finally
        notify(session_gate[])
    end
end

# The dashboard's job lists are Treebars boards that poll their own `@fresh`
# route; the rest of the dashboard refreshes around them.
@testitem "RuntimeRoutes serves job boards" setup=[HTMXOTestImports] tags=[:integration, :semantic] begin
    import Treebars
    import HTMXObjects: _runtime_new_job!, _runtime_result_url,
                        _jobs_board_fallback

    const board_gate = Ref(Base.Event())
    const board_tracker = RuntimeTracker()

    @htmx struct RuntimeBoardApp
        "Board crunch"
        @queued @get board_crunch(n::Int) = (wait(board_gate[]); h.p("crunched:$n"))
        "Board doomed"
        @queued @get board_doomed() = (sleep(0.3); error("board doomed"))
        @include board_dash = RuntimeRoutes(; tracker=board_tracker)
    end
    route!(RuntimeBoardApp())
    router = HTMXObjects.ROUTER
    app = track_requests(router; tracker=board_tracker)
    drive(target; hx=true) = app(HTTP.Request("GET", target,
        hx ? ["HX-Request" => "true"] : Pair{String,String}[], UInt8[]))

    # Board markup is Treebars' `htmx_render_board` where the loaded
    # generation has it, else the plain-list fallback (snag
    # full-tag-semanti-d1d3b646).
    hooked = isdefined(Treebars, :htmx_render_board)

    try
        drive("/board_crunch/1")
        drive("/board_doomed")
        @test timedwait(() -> !isempty(runtime_jobs(board_tracker; states=:failed)),
                        10.0; pollint=0.02) === :ok
        running = only(runtime_jobs(board_tracker))
        @test running.updated_at >= running.started_at
        @test running.result_url == "/board_crunch/1"

        # Result actions preserve the public proxy prefix, but are omitted for
        # non-GET work and any target whose credentials had to be redacted.
        proxied = HTTP.Request("GET", "/board_crunch/2",
            ["X-Forwarded-Prefix" => "/p/demo"], UInt8[])
        @test _runtime_result_url(nothing, proxied) == "/p/demo/board_crunch/2"
        @test _runtime_result_url(nothing,
            HTTP.Request("GET", "/board_crunch/2?api_key=secret")) == ""
        @test _runtime_result_url(nothing,
            HTTP.Request("POST", "/board_crunch/2")) == ""

        # The running board: a self-polling fragment, keyed by job id.
        fragment = String(drive("/board_dash/jobs").body)
        if hooked
            @test contains(fragment, "class=\"treebar-board\" id=\"htmxo-runtime-jobs\"")
            @test contains(fragment, "data-treebar-key=\"$(running.id)\" data-treebar-state=\"running\"")
            @test contains(fragment, "class=\"treebar-board-poll\" hx-get=\"/board_dash/jobs?limit=100&amp;state=running\" hx-trigger=\"every 1s\"")
            @test contains(fragment, "treebar-board-pause")
            @test contains(fragment, "<details class=\"treebar-board-tree\">")
            @test contains(fragment, "<span class=\"treebar-board-meta-key\">job</span> #$(running.id)")
        else
            # The plain-list fallback: same jobs and self-poll, no trees.
            @test contains(fragment, "<section id=\"htmxo-runtime-jobs\" class=\"htmxo-jobs\"")
            @test contains(fragment, "data-htmxo-job=\"$(running.id)\"")
            @test contains(fragment, "hx-get=\"/board_dash/jobs?limit=100&amp;state=running\" hx-trigger=\"every 1s\" hx-swap=\"outerHTML\"")
            @test contains(fragment, "job #$(running.id)")
        end
        @test contains(fragment, "Board crunch")
        @test contains(fragment, "started")
        @test contains(fragment, "updated")
        @test contains(fragment, "callers")
        @test contains(fragment, "href=\"/board_dash/job/$(running.id)?live=false\"")
        @test contains(fragment, ">Inspect</a>")
        @test contains(fragment, "href=\"/board_dash/job/$(running.id)\"")
        @test contains(fragment, ">Watch</a>")
        @test contains(fragment, "href=\"/board_crunch/1\">Result</a>")

        # Inspect is a fixed view; Watch is the same ledger row with a
        # lightweight single-job fragment polling underneath it.
        inspected = String(drive("/board_dash/job/$(running.id)?live=false"; hx=false).body)
        @test contains(inspected, "Job #$(running.id)")
        @test contains(inspected, "fixed snapshot")
        @test contains(inspected, "id=\"htmxo-runtime-job-$(running.id)\"")
        @test !contains(inspected, "hx-get=\"/board_dash/job_board/$(running.id)\"")
        watched = String(drive("/board_dash/job/$(running.id)"; hx=false).body)
        @test contains(watched, "Watching the authoritative runtime record")
        @test contains(watched, "hx-get=\"/board_dash/job_board/$(running.id)\"")
        single = String(drive("/board_dash/job_board/$(running.id)").body)
        @test contains(single, "id=\"htmxo-runtime-job-$(running.id)\"")
        @test contains(single, "Board crunch")
        missing = String(drive("/board_dash/job/999999?live=false"; hx=false).body)
        @test contains(missing, "Job #999999 is no longer retained.")

        # A just-finished job stays listed with its outcome for `recent`
        # seconds, so the board shows it before it leaves.
        recent = repr("text/html", jobs_board(; all=true, tracker=board_tracker, recent=600))
        @test contains(recent, hooked ? "data-treebar-state=\"failed\"" : "failed after")
        @test contains(recent, "board doomed")
        @test !contains(repr("text/html", jobs_board(; all=true, tracker=board_tracker,
                                                     recent=0)), "board doomed")

        # The finished board: history, newest first, polling at the refresh rate.
        finished = String(drive("/board_dash/jobs?state=finished&limit=5").body)
        @test contains(finished, "id=\"htmxo-runtime-finished\"")
        @test contains(finished, "hx-trigger=\"every 2s\"")
        @test contains(finished, "Board doomed")
        @test !contains(finished, "data-treebar-state=\"running\"")
        bogus = drive("/board_dash/jobs?state=bogus")
        @test bogus.status >= 400 || contains(String(bogus.body), "aria-invalid")

        # The dashboard embeds both boards outside its refreshing regions and
        # no longer needs a script to keep trees open.
        dash = String(drive("/board_dash"; hx=false).body)
        @test contains(dash, "id=\"htmxo-runtime-jobs\"")
        @test contains(dash, "id=\"htmxo-runtime-finished\"")
        @test contains(dash, "id=\"htmxo-runtime-summary\" hx-get=")
        @test contains(dash, "id=\"htmxo-runtime-panel\" hx-get=")
        @test contains(dash, "hx-select=\"#htmxo-runtime-panel\"")
        @test !contains(dash, "data-runtime-details")
        @test !contains(dash, "hx-get=\"/board_dash/panel?limit=100\" hx-trigger=\"every 2s\" hx-swap=\"outerHTML\"")
        still = String(drive("/board_dash/panel?live=false").body)
        @test !contains(still, "hx-trigger")
        @test !contains(still, "treebar-board-poll")
        # None of the dashboard's own requests is recorded.
        @test !any(r -> startswith(r.path, "/board_dash"), runtime_snapshot(board_tracker).history)
        @test isempty(runtime_jobs(board_tracker; filter=r -> startswith(r.route, "GET /board_dash")))

        # A queued job renders dim, with its queue position.
        lock(board_tracker.lock) do
            job = _runtime_new_job!(board_tracker, "Waiting job", nothing, nothing;
                                    scope=:none, session=UInt(0), now_ns=time_ns() - UInt(10^9))
            job.started_ns = time_ns() - UInt(10^9)
            job.state = :queued
            job.position = 2
        end
        queued = String(drive("/board_dash/jobs").body)
        if hooked
            @test contains(queued, "data-treebar-state=\"queued\"")
            @test contains(queued, "queued · #2")
            @test contains(queued, "1 running · 1 queued")
        else
            # The fallback lists queue positions per item and renders no
            # running/queued summary line.
            @test contains(queued, "</strong> — queued")
            @test contains(queued, "position 2")
            @test !contains(queued, "running ·")
        end
    finally
        notify(board_gate[])
    end

    # Without Treebars, a board is a plain list replaced on each poll.
    plain = repr("text/html", _jobs_board_fallback(
        [(; key=1, label="Plain job", state=:running, elapsed_ms=1500, node=nothing,
            meta=["route" => "GET /x", "position" => 3])];
        id="plain-jobs", empty="None.", poll_url="/jobs", poll_interval="1s"))
    @test contains(plain, "<section id=\"plain-jobs\" class=\"htmxo-jobs\" hx-get=\"/jobs\" hx-trigger=\"every 1s\" hx-swap=\"outerHTML\">")
    @test contains(plain, "<strong>Plain job</strong> — running for")
    @test contains(plain, "route GET /x")
    @test contains(repr("text/html", _jobs_board_fallback([]; id="e", empty="None.",
        poll_url=nothing, poll_interval="1s")), "None.")
end

# The acceptance run for the dashboard's job board, in headless Chrome: jobs
# arrive without resetting an expanded tree, a released one shows its outcome
# and leaves alone, durations tick, and Pause freezes the board. The page's
# driver starts and releases gated jobs through the test server and writes what
# it saw into #board-result, which `--dump-dom` returns.
@testitem "runtime dashboard board updates in place in a real browser" setup=[HTMXOTestImports, ChromeDump] tags=[:browser, :integration] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using Sockets
        import Treebars
        import HTMXObjects: _clear_operation_polls!

        chrome = Sys.which("google-chrome")
        isnothing(chrome) && (chrome = Sys.which("chromium"))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")

        const dash_gates = Dict(n => Base.Event() for n in 1:4)
        const dash_tracker = RuntimeTracker()
        dash_driver() = h.script(Raw(raw"""
        window.addEventListener('load', function(){
          var board = function(){ return document.getElementById('htmxo-runtime-jobs'); };
          if (!board()) return;
          var r = {};
          var item = function(n){
            var its = board().querySelectorAll('.treebar-board-item');
            for (var i = 0; i < its.length; i++){
              var c = its[i].querySelector('code');
              if (c && c.textContent === '/dash_crunch/' + n) return its[i];
            }
            return null;
          };
          var dur = function(n){ return item(n).querySelector('.treebar-board-duration').textContent; };
          var start = function(n){ fetch('/dash_crunch/' + n, {headers: {'HX-Request': 'true'}}); };
          var release = function(n){ fetch('/__ctl/release/' + n); };
          var waitFor = function(cond, then){
            var t = setInterval(function(){ if (cond()){ clearInterval(t); then(); } }, 50);
          };
          var done = function(){
            var out = document.createElement('pre');
            out.id = 'board-result';
            out.textContent = Object.keys(r).map(function(k){ return k + '=' + r[k]; }).join(';');
            document.body.appendChild(out);
          };
          start(1);
          waitFor(function(){ return item(1) && item(1).querySelector('details'); }, function(){
            item(1)._mark = 1;
            item(1).querySelector('details').open = true;
            start(2); start(3);
            waitFor(function(){ return item(2) && item(3); }, function(){
              r.three = board().querySelectorAll('.treebar-board-item').length;
              r.same = item(1)._mark === 1 ? 1 : 0;
              r.open = item(1).querySelector('details').open ? 1 : 0;
              r.t0 = dur(1);
              setTimeout(function(){
                r.t1 = dur(1);
                release(2);
                waitFor(function(){ return item(2) && item(2).dataset.treebarState === 'done'; }, function(){
                  r.done2 = dur(2);
                  waitFor(function(){ return !item(2); }, function(){
                    r.others = item(1) && item(3) ? 1 : 0;
                    r.kept = item(1)._mark === 1 && item(1).querySelector('details').open ? 1 : 0;
                    board().querySelector('.treebar-board-pause').click();
                    setTimeout(function(){
                      r.p0 = dur(1);
                      start(4);
                      setTimeout(function(){
                        r.p1 = dur(1);
                        r.paused4 = item(4) ? 1 : 0;
                        board().querySelector('.treebar-board-pause').click();
                        waitFor(function(){ return item(4); }, function(){ r.resumed4 = 1; done(); });
                      }, 2500);
                    }, 300);
                  });
                });
              }, 450);
            });
          });
        });
        """))
        @htmx struct DashboardBrowserApp
            __page__(content) = htmx(content, dash_driver(); hyperscript_version=nothing,
                                     feedback=false)
            "Dashboard crunch"
            @queued @get dash_crunch(n::Int) = (wait(dash_gates[n]); h.p("crunched:$n"))
            @include runtime = RuntimeRoutes(; tracker=dash_tracker)
        end
        route!(DashboardBrowserApp())
        router = HTMXObjects.ROUTER
        app = track_requests(router; tracker=dash_tracker)
        _clear_operation_polls!()

        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        # The board keeps a finished job listed for `recent` (3 s) of server time,
        # but Chrome's virtual clock skips ahead whenever no fetch is pending: a
        # warm board poll answers in milliseconds, so 30 virtual 1 s polls used
        # to fit in under a second of real time and job 2 could never leave.
        # Delaying each board poll keeps virtual time from outrunning the
        # server's; the driver then finishes by about poll 16 of 30.
        board_poll_delay = 0.25
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            if startswith(path, "/__ctl/release/")
                notify(dash_gates[parse(Int, last(split(path, '/')))])
                return HTTP.Response(200, "released")
            end
            startswith(path, "/runtime/jobs") && sleep(board_poll_delay)
            app(req)
        end
        try
            dom = mktempdir() do profile
                url = "http://127.0.0.1:$port/runtime"
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=30000 --dump-dom --user-data-dir=$profile $url`
                dump_dom(cmd)
            end
            m = match(r"<pre id=\"board-result\">([^<]*)</pre>", dom)
            @test m !== nothing
            r = Dict(String(first(split(kv, '='; limit=2))) => String(last(split(kv, '='; limit=2)))
                     for kv in split(m === nothing ? "" : m.captures[1], ';') if occursin('=', kv))
            @test get(r, "three", "") == "3"            # three gated jobs, three items
            @test get(r, "same", "") == "1"             # …the first item's wrapper kept
            @test get(r, "open", "") == "1"             # …with its tree still expanded
            @test get(r, "t0", "a") != get(r, "t1", "a")  # durations tick
            @test contains(get(r, "done2", ""), "done")  # the released job shows its outcome
            @test get(r, "others", "") == "1"           # …and leaves alone
            @test get(r, "kept", "") == "1"
            @test get(r, "p0", "a") == get(r, "p1", "b")  # Pause freezes the clocks
            @test get(r, "paused4", "") == "0"          # …and the list
            @test get(r, "resumed4", "") == "1"         # Resume catches up
        finally
            foreach(notify, values(dash_gates))
            close(server)
            _clear_operation_polls!()
        end
    end
end

# `configure_job_queue!` puts `@queued` computes behind a bounded FIFO
# (DynamicObjects' `Deferred`): the rest are queued jobs with a position, move
# up as earlier ones finish, and are abandoned once nobody watches them.
@testitem "configure_job_queue! queues background jobs and abandons unwatched ones" setup=[HTMXOTestImports] tags=[:integration, :semantic] begin
    import Treebars
    import HTMXObjects: _clear_operation_polls!, _operation_background_fetch,
        _operation_start

    const queue_gates = Dict(n => Base.Event() for n in 1:4)
    const queue_tracker = RuntimeTracker()

    @htmx struct QueuedJobsApp
        "Queued crunch"
        @queued @get queued_crunch(n::Int) = (wait(queue_gates[n]); h.p("crunched:$n"))
    end
    route!(QueuedJobsApp())
    router = HTMXObjects.ROUTER
    app = track_requests(router; tracker=queue_tracker)
    drive(target) = app(HTTP.Request("GET", target, ["HX-Request" => "true"], UInt8[]))
    all_states = (:queued, :running, :done, :failed)
    jobs_for(n) = [r for r in runtime_jobs(queue_tracker; states=all_states)
                   if r.target == "/queued_crunch/$n"]
    latest(n) = last(jobs_for(n))

    # Board markup is Treebars' `htmx_render_board` where the loaded
    # generation has it, else the plain-list fallback (snag
    # full-tag-semanti-d1d3b646).
    hooked = isdefined(Treebars, :htmx_render_board)

    @test_throws ArgumentError configure_job_queue!(; max_running=-1)
    @test_throws ArgumentError configure_job_queue!(; abandon_after=0)
    # Off by default: background computes start at once — a `@queued` one
    # through DynamicObjects' own `:default` spawn.
    @test configure_job_queue!().max_running == 0
    @test _operation_background_fetch(
        _operation_start(HTTP.Request("GET", "/"), true)) === identity

    _clear_operation_polls!()
    try
        settings = configure_job_queue!(; max_running=1, abandon_after=60)
        @test settings.max_running == 1 && settings.abandon_after == 60.0

        for n in 1:3
            @test contains(String(drive("/queued_crunch/$n").body), "treebar-poller-inner")
        end
        # The first compute leaves the queue as soon as a worker picks it up.
        @test timedwait(() -> length(runtime_jobs(queue_tracker)) == 3 &&
                        latest(1).state === :running, 10.0; pollint=0.02) === :ok
        @test latest(2).state === :queued && latest(2).position == 1
        @test latest(3).state === :queued && latest(3).position == 2
        @test length(runtime_jobs(queue_tracker; states=:queued)) == 2
        @test length(runtime_jobs(queue_tracker; states=:running)) == 1
        @test configure_job_queue!().queued == 2
        snap = runtime_snapshot(queue_tracker)
        @test count(r -> r.state === :queued, snap.running) == 2
        board = repr("text/html", jobs_board(; all=true, tracker=queue_tracker))
        if hooked
            @test contains(board, "1 running · 2 queued")
            @test contains(board, "queued · #1")
            @test contains(board, "queued · #2")
        else
            # The fallback lists queue positions per item and renders no
            # running/queued summary line.
            @test contains(board, "<section id=\"htmxo-jobs\" class=\"htmxo-jobs\"")
            @test contains(board, "position 1")
            @test contains(board, "position 2")
        end

        # Finishing the running job starts the next one; the rest move up. (The
        # worker starts job 2 before job 1's watcher has necessarily stamped
        # its outcome, so wait for both.)
        notify(queue_gates[1])
        @test timedwait(() -> latest(2).state === :running && latest(1).state === :done,
                        10.0; pollint=0.02) === :ok
        @test latest(3).state === :queued && latest(3).position == 1

        # Nobody polls job 3: once unwatched for `abandon_after` it is
        # abandoned, never run, and recorded as failed.
        configure_job_queue!(; abandon_after=0.2)
        @test timedwait(() -> latest(3).state === :failed, 10.0; pollint=0.02) === :ok
        @test contains(latest(3).error, "abandoned")
        @test configure_job_queue!().queued == 0

        # The next request for it starts afresh, queued behind job 2.
        configure_job_queue!(; abandon_after=60)
        drive("/queued_crunch/3")
        @test timedwait(() -> length(jobs_for(3)) == 2 && latest(3).state === :queued,
                        10.0; pollint=0.02) === :ok
        # Switching the queue off starts whatever is still waiting.
        configure_job_queue!(; max_running=0)
        @test timedwait(() -> latest(3).state === :running, 10.0; pollint=0.02) === :ok
        notify(queue_gates[2]); notify(queue_gates[3])
        @test timedwait(() -> isempty(runtime_jobs(queue_tracker)), 10.0;
                        pollint=0.02) === :ok
        @test latest(3).state === :done
    finally
        configure_job_queue!(; max_running=0, abandon_after=60)
        foreach(notify, values(queue_gates))
        _clear_operation_polls!()
    end
end

@testitem "the htmx shell opts into the KB overlay and Ask scripts independently" tags=[:unit] begin
    using HTMXObjects

    # Standalone pages must not fetch KB-only scripts (snag load-a-standalon-9a910f0f).
    default_shell = repr("text/html", htmx(h.p("hello")))
    @test !contains(default_shell, "/overlay/bar.js")
    @test !contains(default_shell, "/overlay/ask.js")
    @test contains(default_shell, "<!DOCTYPE html>")

    bar_only = repr("text/html", htmx(h.p("hello"); overlay=true))
    @test contains(bar_only, "/overlay/bar.js")
    @test !contains(bar_only, "/overlay/ask.js")

    for overlay in (false, true), scripts in (:blocking, :after_paint)
        body = h.main(h.div(; data_kb_ask="one"), h.div(; data_kb_ask="two"))
        page = repr("text/html", htmx(body; kb_ask=true, overlay, scripts))
        @test contains(page, "/overlay/bar.js") == overlay
        @test count("data-kb-ask=", page) == 2
        @test count("/overlay/ask.js", page) == 1
        head = match(r"<head>(.*)</head>"s, page)[1]
        tag = only(eachmatch(r"<script[^>]*src=\"/overlay/ask\.js\"[^>]*>", head))
        @test contains(tag.match, "defer")
    end

    # End to end: a dispatched standalone page carries no overlay fetch.
    @htmx struct OverlayDefaultApp
        __page__(content) = htmx(content)
        @get overlay_probe() = h.p("hello")
    end
    route!(OverlayDefaultApp())
    page = dispatch(:GET, "/overlay_probe")
    @test page.status == 200
    body = String(page.body)
    @test !contains(body, "/overlay/bar.js")
    @test !contains(body, "/overlay/ask.js")
end
