module HTMXObjectsTreebarsExt

# Treebars-aware recording. Sets HTMXObjects's recording shim Refs at
# `__init__` time so the canonical `RecordingState` / `RecordingRoutes`
# (in HTMXObjects core) get live progress instead of the synchronous
# fallback. Refs (vs same-signature method overwriting) keep us inside
# Julia's precompile rules.

import HTMXObjects
import HTTP
import Treebars

function _operation_ready_terminal(render_result, started)
    value = started
    while value isa HTMXObjects._OperationHandle
        isready(value) || return (ready=false, value=nothing)
        try
            value = fetch(value)
        catch
            # A failed operation is not a value-terminal: answer unresolved
            # so the normal path renders it (`safely` + failure article +
            # open tree).
            return (ready=false, value=nothing)
        end
    end
    terminal = render_result(value)
    # An operation answered with a finalized response (`HTTP.Response`,
    # `MIMEResponse`) its route did not declare — `hx_response`, a
    # `dispatch`ed sub-request — keeps its headers on the poll response,
    # with its body inside the same terminal node.
    finalized = HTMXObjects._finalized_response(terminal)
    finalized === nothing ||
        return (ready=true, value=HTMXObjects._operation_finalized_terminal(finalized))
    # The dual-class, marked terminal node the shell unwraps to the bare
    # route fragment, in an element that can parent it (core
    # `_auto_terminal_node`).
    (ready=true, value=HTMXObjects._auto_terminal_node(terminal))
end

# `track_job` (the job-ledger hook `polling_fetchindex` reports through)
# and `htmx_render_board` (keyed boards) arrived in the SAME Treebars
# commit (`8bde866`), and the board binding is a core stub — present as
# soon as Treebars loads. So the board binding doubles as the hook
# probe: only a Treebars that declares the kwarg gets it. Older
# Treebars forwards unknown kwargs into `fetchindex`, where the
# route's strict `iscached` rejects `track_job` with a MethodError —
# recorded under a poisoned cache key, so every later poll of the
# operation renders the failure article instead (snag
# track-job-forwar-44464e91). Probe the core binding, never the
# extension method's kwargs: at `__init__` time Treebars' own
# extension may not be loaded yet, and its `kwargs...` slurp would
# accept the probe syntactically anyway.
_treebars_tracks_jobs() = isdefined(Treebars, :htmx_render_board)

# Treebars renders a failed operation's terminal itself: it records the error
# through `HTMXObjects.safely`, which hands the recorded error to
# `_invoke_error_handler` with the `error_obj` given to `polling_fetchindex`.
# This stand-in for the route's error context reports that error to the
# transport (`_operation_failed`), so the terminal's answer carries its uid,
# then renders exactly what the route's own context renders. `bare` says that
# the app shows this error as its message alone (`__show_refusal_details__`).
struct _OperationErrorContext
    obj::Any
    transport::Any
    bare::Base.RefValue{Bool}
end
_OperationErrorContext(obj, transport) = _OperationErrorContext(obj, transport, Ref(false))

function HTMXObjects._invoke_error_handler(ctx::_OperationErrorContext, err,
        uid, path)
    HTMXObjects._operation_failed(ctx.transport, err, uid)
    ctx.bare[] = HTMXObjects._hides_refusal_details(ctx.obj, err)
    HTMXObjects._operation_failure_content(ctx.transport,
        HTMXObjects._invoke_error_handler(ctx.obj, err, uid, path))
end
HTMXObjects._error_texts(ctx::_OperationErrorContext) = HTMXObjects._error_texts(ctx.obj)

# A failed operation's terminal without the progress Treebars keeps beside the
# error article: the tree is a child of Treebars' own terminal elements, so what
# the article holds is left alone.
_without_kept_progress(content) = content
function _without_kept_progress(node::HTMXObjects.Node)
    _has_class_prefix(node, "treebar-terminal") || return node
    children = Any[_without_kept_progress(child) for child in HTMXObjects.HTMX.children(node)
                   if !_has_class_prefix(child, "treebar-frozen")]
    HTMXObjects.Node(HTMXObjects.HTMX.tag(node), copy(HTMXObjects.HTMX.attrs(node)), children)
end
_has_class_prefix(_content, _prefix) = false
_has_class_prefix(node::HTMXObjects.Node, prefix) =
    startswith(string(get(HTMXObjects.HTMX.attrs(node), :class, "")), prefix)

# The values `__progress_texts__` accepts (core `_page_meta_of`): one
# `TreebarTexts`, or a tuple with one per language. Two for one language would
# leave the choice to their order, so they fail the route like any other value.
HTMXObjects._page_progress_texts_value(obj, texts::Treebars.TreebarTexts) = texts
function HTMXObjects._page_progress_texts_value(obj,
        texts::Tuple{Treebars.TreebarTexts,Vararg{Treebars.TreebarTexts}})
    locales = map(t -> t.locale, texts)
    allunique(locales) || HTMXObjects._page_declaration_error(obj, :__progress_texts__,
        "a tuple with one `treebar_texts(…)` per language", locales)
    texts
end

# What Treebars gets to poll: an operation without its route's types. Treebars
# compiles the way to a poller (the call, its callback, the render) for the types
# of the property and of the running handle it is given. Given a route's own, it
# compiled all of that again for every route's first poller, which a route whose
# body is compiling waits for. Given these, once for all routes.
struct _PolledOperation
    prop::Any
    keys::Tuple
    call_kwargs::NamedTuple
    job_label::String
    req::Any
end
struct _PolledHandle
    handle::Any
end
Base.isready(polled::_PolledHandle) = isready(polled.handle)::Bool
Base.fetch(polled::_PolledHandle) = fetch(polled.handle)

# This read starts the computation afresh if the job queue dropped it, so it
# runs as the page's own start did (`HTMXObjects._polled_queue_scope`). `force`
# is Treebars' own option, which no operation sets.
HTMXObjects.DynamicObjects.fetchindex(f, polled::_PolledOperation; force=false) =
    HTMXObjects._polled_queue_scope(
        HTMXObjects._UntypedCall(_read_polled, (f, polled)),
        polled.job_label, polled.req)
_read_polled(@nospecialize(f), polled::_PolledOperation) =
    _fetch_polled(HTMXObjects._UntypedCall(_polled_answer, (f,)), polled.prop, polled)
# A `PropertyCall` keeps the route's parameters apart from the read's options: a
# parameter named `force`, taken for the option, started the computation again on
# every poll (snag queued-route-key-947fd2e5).
Base.@nospecializeinfer _fetch_polled(answer, @nospecialize(prop), polled::_PolledOperation) =
    HTMXObjects.DynamicObjects.fetchindex(answer, prop,
        HTMXObjects.DynamicObjects.PropertyCall(polled.keys...; polled.call_kwargs...))
_fetch_polled(answer, op::HTMXObjects._FreshOperation, ::_PolledOperation) =
    HTMXObjects.DynamicObjects.fetchindex(answer, op)
HTMXObjects.DynamicObjects.getstatus(polled::_PolledOperation) =
    HTMXObjects.DynamicObjects.getstatus(polled.prop, polled.keys...;
                                         polled.call_kwargs...)
_polled_answer(@nospecialize(f), @nospecialize(value), @nospecialize(status)) =
    HTMXObjects._leave_queue_scope(HTMXObjects._UntypedCall(f,
        (value isa HTMXObjects._OperationHandle ? _PolledHandle(value) : value, status)))

function _operation_treebars_kwargs(transport, treebars_tracks_jobs::Bool)
    kwargs = (
        poll_url=transport.poll_url,
        label=transport.label,
        poll_interval=transport.poll_interval,
        keep_progress=transport.keep_progress,
        error_obj=_OperationErrorContext(transport.error_obj, transport),
        req=transport.req,
    )
    # The operation layer records this job itself (`retain`), so a
    # hook-capable Treebars must not track it again — but only such a
    # Treebars understands `track_job` (see `_treebars_tracks_jobs`).
    treebars_tracks_jobs ? merge(kwargs, (; track_job=false)) : kwargs
end

# The framework-generated auto poll URL already holds the operation's captured
# arguments, so a poll sends nothing else. `hx-params="none"` keeps ancestor
# hx-vals, hx-include, and form fields out of the request. htmx still EVALUATES
# every ancestor `hx-vals`/`hx-vars` before filtering, and a `js:` value that
# reads its triggering event throws on a timer-fired poll, which has none, so
# that poll is never sent (snag a-slow-route-ins-cd926595). `unset` ends htmx's
# value walk at the element that carries it (htmx 2.0.0 on). The attributes sit
# on the polling element, not on the wrapper: a kept terminal tree keeps the
# wrapper around the result, whose own controls must still send their values.
# Hand-shaped Treebars pollers retain their normal inheritance, including their
# current-arguments recovery behavior.
const _ISOLATED_REQUEST = (hx_params="none", hx_vals="unset", hx_vars="unset")

# A poll is no request of the element its poller stands in. Under an inherited
# `hx-sync="this:replace"`, as a `semantic_app` tab's result has, htmx aborts
# what that element has in flight before it announces the next poll: every
# 200 ms tick ended a poll still out, so no answer slower than a tick ever
# arrived, and a tick also ended the element's own request for changed inputs
# (snag followed-operati-5ddd99c5). `unset` gives the polling element its own
# request lock. `Run again` (`_operation_stalled_response`) is a request for
# the element's content and keeps the inherited rule.
const _ISOLATED_POLL = (; _ISOLATED_REQUEST..., hx_sync="unset")

# The polling element of a poller `serve` renders while it answers operation
# streams also carries `data-htmxo-operation-stream`, which tells the page's
# runtime to follow its operation on the page's stream
# (`HTMXObjects.operation_stream_script`). It also carries the parts the
# operation sent ahead that the page has not applied yet (`carriers`,
# `HTMXObjects._sent_ahead_carriers`): every poll and pushed answer replaces
# the polling element, so they arrive with each answer, and the page lands
# each part once.
# Since 0.1.5 Treebars offers pushed answers to htmx:beforeSwap, including a
# paused answer on resume. Only that contract can deliver to a live reporter.
const _STREAM_MODE = Base.pkgversion(Treebars) >= v"0.1.5" ? "live" : ""

function _isolate_polling_inner(poller, stream::Bool=false, carriers=())
    HTMX = HTMXObjects.HTMX
    children = copy(HTMX.children(poller))
    inner = findfirst(_polling_inner, children)
    inner === nothing && error(
        "Treebars' running poller has no `.treebar-poller-inner` child to isolate")
    children[inner] = stream ?
        children[inner](carriers...; _ISOLATED_POLL...,
                        data_htmxo_operation_stream=_STREAM_MODE) :
        children[inner](carriers...; _ISOLATED_POLL...)
    HTMXObjects.Node(HTMX.tag(poller), HTMX.attrs(poller), children)
end

_polling_inner(child::HTMXObjects.Node) =
    get(HTMXObjects.HTMX.attrs(child), :class, nothing) == "treebar-poller-inner"
_polling_inner(_child) = false

# A stalled operation's poll answers `OperationStalled` through the route error
# pipeline (error log, hooks, `X-HTMXO-Error-Id`), inside the terminal shape
# Treebars gives a failed operation, so the live poller selects it, stops and
# terminalizes: the failure, the open progress tree of what was still running,
# and — for a read — a Run again button that replaces this terminal content with
# a fresh request of the operation (it targets the content node it sits in, so
# it works whether or not the page runs Treebars' client finalizer; its request
# is isolated like a poll, since its URL holds the captured arguments). The
# registry entry goes: nothing polls it again.
function _operation_stalled_response(stall, ip, keys, call_kwargs, transport)
    HTMXObjects._operation_ended(transport, :stalled)
    transport.cleanup()
    status = try
        HTMXObjects.getstatus(ip, keys...; call_kwargs...)
    catch err
        @debug "HTMXObjects: no progress status for a stalled operation" exception=(err, catch_backtrace())
        nothing
    end
    texts = HTMXObjects._error_texts(transport.error_obj)
    tree = isnothing(status) ? "" :
        HTMXObjects.h.details(class="treebar-frozen", open=true)(
            HTMXObjects.h.summary(texts.progress),
            Treebars.htmx_render(status; scoped=true))
    rerun = stall.error.rerun_url === nothing ? "" :
        HTMXObjects.h.p(HTMXObjects.h.button(texts.run_again; type="button",
            class="htmxo-operation-rerun", hx_get=stall.error.rerun_url,
            hx_target="closest .treebar-terminal-content",
            hx_swap="outerHTML",
            _ISOLATED_REQUEST...))
    HTMXObjects._route_error_response(stall.req, stall.error, backtrace();
        error_obj=transport.error_obj,
        wrap=failure -> HTMXObjects.h.div(class="treebar-terminal")(
            HTMXObjects.h.div(class="treebar-terminal-content")(failure, tree,
                                                                rerun)))
end

function _operation_render_result(render_result, value, transport)
    rendered = render_result(value)
    transport.replace_page_load || return rendered

    terminal = HTMXObjects.h.div(
        HTMXObjects._in_place(rendered);
        id=transport.page_load_id,
        class="htmxo-operation-terminal",
        data_htmxo_operation_terminal="",
        hx_swap_oob="outerHTML",
    )
    # Treebars' running fragment selects its own inner region from every poll
    # response. Keep that selector satisfied while the nested OOB fragment
    # replaces HTMXObjects' stable direct-page wrapper as a whole, removing the
    # now-terminal poller and its Pause control.
    HTMXObjects.h.div(terminal; class="treebar-poller-inner")
end

# Answers a polled request or a poll (`HTMXObjects._operation_polling`): the
# value within the grace period, else a poller or, later, the final answer.
Base.@nospecializeinfer function _poll_operation(@nospecialize(render_result),
        @nospecialize(started), @nospecialize(ip), @nospecialize(keys),
        @nospecialize(call_kwargs), @nospecialize(transport))
    fast = HTMXObjects._operation_grace_fetch(
        value -> _operation_render_result(render_result, value, transport),
        started, transport.grace_period)
    fast.ready && return fast.value
    finalized_terminal = Ref{Union{Nothing,HTTP.Response}}(nothing)
    render_operation_result = value -> begin
        rendered = _operation_render_result(render_result, value, transport)
        transport.keep_terminal_tree || return rendered
        finalized = HTMXObjects._finalized_response(rendered)
        finalized === nothing && return HTMXObjects._out_of_band(rendered)
        # Treebars renders a kept terminal as HTML. Give it the
        # finalized body, then attach the response headers to the
        # whole terminal after Treebars has built its frozen tree.
        finalized_terminal[] = finalized
        HTMXObjects.Raw(HTMXObjects._operation_terminal_body(finalized))
    end
    # Only retain operations that actually cross the grace boundary and
    # emit a poller. Fast values and test seams that replace this
    # extension never occupy the bounded operation registry.
    transport.retain()
    kwargs = _operation_treebars_kwargs(transport, _treebars_tracks_jobs())
    responded = try
        Treebars.polling_fetchindex(render_operation_result,
            _PolledOperation(ip, keys, call_kwargs,
                             get(transport, :job_label, ""), transport.req); kwargs...)
    catch
        # keep_progress=true renders failures internally; propagated
        # failures (including keep_progress=false) have no future poll.
        HTMXObjects._operation_ended(transport, :failed)
        transport.cleanup()
        rethrow()
    end
    # Completion-boundary settle: the operation may have resolved
    # inside the Treebars call above — its fetch re-reads the cache
    # after this closure's grace check. Without this re-probe that
    # poll renders Treebars' done terminal, kept tree and all,
    # instead of `:auto`'s bare terminal, so "resolved polls answer
    # bare" would hold only outside a microsecond race. Re-probing is
    # race-free in the other direction: a still-running operation
    # keeps its running poller and settles on a later poll, and a
    # failed one never probes ready, so Treebars' failure rendering
    # (recorded error + open tree) passes through untouched. Skipped
    # for direct-page OOB replacement (which renders its own terminal
    # shape) and for `keep_terminal_tree` (whose resolutions render
    # Treebars' done terminal by design). An initial request has no
    # live poller, so it settles to the bare value — the same answer
    # the grace fast path would have given — while resume/heal settle
    # to the marked terminal their live poller selects.
    if !transport.replace_page_load && !transport.keep_terminal_tree
        settled = transport.settle_bare ?
            HTMXObjects._operation_ready_terminal_fallback(
                render_operation_result, started) :
            HTMXObjects._operation_ready_terminal(
                render_operation_result, started)
        settled.ready && return settled.value
    end
    if finalized_terminal[] !== nothing
        # An answer its headers send elsewhere (`HX-Retarget`, …)
        # retires the poller instead of replacing it, so there is no
        # place for a kept tree: answer the bare terminal.
        HTMXObjects._operation_redirects_swap(finalized_terminal[]) &&
            return HTMXObjects._operation_finalized_terminal(
                finalized_terminal[])
        html = HTMXObjects.to_response(responded)
        return HTTP.Response(200,
            HTMXObjects._operation_terminal_headers(finalized_terminal[]);
            body=HTMXObjects._message_body_bytes(html))
    end
    # Past its stall bound, an operation that would still answer the
    # running poller answers `OperationStalled` instead.
    stall = get(transport, :stalled, nothing)
    stall !== nothing && HTMXObjects._operation_running_answer(responded) &&
        return _operation_stalled_response(stall, ip, keys,
                                           call_kwargs, transport)
    # Any other answer that is not the running poller ends the
    # operation. A result rendered through `render_operation_result`
    # has already recorded it; what Treebars rendered without a value
    # is its failure terminal.
    if !HTMXObjects._operation_running_answer(responded)
        HTMXObjects._operation_ended(transport, :failed)
        return kwargs.error_obj.bare[] ? _without_kept_progress(responded) : responded
    end
    _isolate_polling_inner(responded, get(transport, :stream, false),
                           get(transport, :sent_ahead, () -> ())())
end

function __init__()
    HTMXObjects._recording_progress_init_impl[] =
        () -> Treebars.initialize_progress!(:state; description="Recording")

    HTMXObjects._recording_progress_phase_impl[] =
        (parent, description) -> Treebars.prepare_progress!(parent; description)

    HTMXObjects._recording_run_phase_impl[] =
        (f, phase) -> Treebars.with_prepared_progress(f, phase)

    HTMXObjects._recording_polling_impl[] =
        (args...; kwargs...) -> Treebars.polling_fetchindex(args...; kwargs...)

    HTMXObjects._progress_attach_impl[] =
        (parent, node) -> Treebars.add_child!(parent, node)

    # A background fresh operation's own progress root: a detached, bare
    # node (empty description, so it renders no header row of its own). The
    # invocation runs through DynamicObjects' `maybeprogress!`, which opens
    # the route's documented substatus beneath it — the same labelled node a
    # memoized operation's poller renders. That call ends only its own node, so
    # the operation ends this one (`HTMXObjects._run_fresh_operation`).
    HTMXObjects._fresh_operation_root_impl[] =
        () -> Treebars.initialize_progress!(:state; description="")
    HTMXObjects._finish_operation_root_impl[] = Treebars.finalize_progress!
    HTMXObjects._fail_operation_root_impl[] = Treebars.fail_progress!

    # Ambient dispatch-parent protocol (companion of Treebars `b4c2182`):
    # route bodies nesting a bare `polling_fetchindex` resolve the caller
    # node through `parent=:auto`. Guarded so the extension still loads
    # against Treebars generations that predate the protocol — the base
    # seam's passthrough stays installed and nothing binds.
    isdefined(Treebars, :with_dispatch_parent) &&
        (HTMXObjects._with_dispatch_parent_impl[] = Treebars.with_dispatch_parent)

    HTMXObjects._operation_polling_impl[] = _poll_operation

    # Tests replace the transport above; what a rehearsal compiles is this one.
    HTMXObjects._operation_rehearsal_impl[] = _poll_operation

    # Job boards (`jobs_board`, the runtime dashboard): a keyed Treebars board,
    # reconciled in place on the client. Guarded like the dispatch-parent
    # protocol: an older Treebars keeps `jobs_board`'s plain-list fallback.
    isdefined(Treebars, :htmx_render_board) &&
        (HTMXObjects._jobs_board_render_impl[] =
            (entries; kwargs...) -> Treebars.htmx_render_board(entries; kwargs...))

    HTMXObjects._operation_ready_terminal_impl[] = _operation_ready_terminal
    HTMXObjects._polling_page_assets_impl[] =
        () -> (Treebars.htmx_treebar_styles(), Treebars.htmx_treebar_script())
end

end # module
