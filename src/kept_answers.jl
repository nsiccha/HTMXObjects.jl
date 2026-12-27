# --- Kept parts: `send_ahead(content; keep=true)` ------------------------------
#
# A kept part is the beginning of its route's answer; what the route returns
# follows it. Every route method an `@htmx` struct declares for an HTTP verb
# runs inside `_keeping_parts` (`_wrap_route_answers!` wraps the method
# DynamicObjects lowered), which collects the parts its computation keeps and
# returns them with the value as a `_KeptAnswer`. A memoized route therefore
# keeps its parts with its value. A Markdown read on a live connection
# (`_kept_stream_request`) gets each part the moment it is kept, through a
# `_KeptStream` the route handler opens; every other read renders the kept
# answer whole.

"""
The value of a route that kept parts: the parts, in the order they were kept,
followed by the value the route returned. It is a vector of them, so the HTML
answer, the error filter, static export and the glossary treat it like any
returned vector. A Markdown read writes each part and then the returned
value's own answer as blocks (`_kept_markdown_response`), as the streamed
answer writes them.
"""
struct _KeptAnswer <: AbstractVector{Any}
    parts::Vector{Any}
    value::Any
end
Base.size(k::_KeptAnswer) = (length(k.parts) + 1,)
Base.IndexStyle(::Type{_KeptAnswer}) = IndexLinear()
function Base.getindex(k::_KeptAnswer, i::Int)
    @boundscheck checkbounds(k, i)
    i <= length(k.parts) ? k.parts[i] : k.value
end
_in_place(k::_KeptAnswer) = _KeptAnswer(Any[_in_place(part) for part in k.parts], _in_place(k.value))

# The live Markdown answer of one request while its route runs. The response
# starts with the first part (`_start_kept_response!`); the route handler ends
# it (`_finish_kept_stream`) or cuts it (`_cut_kept_stream`).
mutable struct _KeptStream
    const request::HTTP.Request
    const lock::ReentrantLock
    # The route computation that writes here (`_keeping_parts`); a nested
    # route's computation keeps its parts in its own value.
    claimed::Bool
    # The `@sse` writer: each write is flushed, through one compressed stream
    # when the client admits zstd or gzip. `nothing` until the first part.
    writer::Union{Nothing,SSEStream}
    # Parts of the answer handled so far, in order.
    sent::Int
    # Trailing newlines of the text written so far (at most 2), -1 before any.
    newlines::Int
end
_KeptStream(req::HTTP.Request) = _KeptStream(req, ReentrantLock(), false, nothing, 0, -1)

_kept_started(s::_KeptStream) = @lock s.lock s.writer !== nothing

# The parts one route computation keeps.
mutable struct _KeptParts
    const lock::ReentrantLock
    const parts::Vector{Any}
    # Where a part also goes the moment it is kept: this request's live
    # stream, the requesting process's (`:requester`, in a worker), or nowhere.
    const stream::Union{Nothing,Symbol,_KeptStream}
    done::Bool
end

# The parts list of the route computation running here: a `_KeptParts`, or
# `:requester` in a worker computing for a route that runs in the requesting
# process (`carry_to_worker!` in `__init__`).
const _KEPT_PARTS = ScopedValues.ScopedValue{Union{Nothing,Symbol,_KeptParts}}(nothing)
# The live stream the route being materialized may write to
# (`_execute_materialization`), `:requester` in a worker computing that route.
const _KEPT_STREAM = ScopedValues.ScopedValue{Union{Nothing,Symbol,_KeptStream}}(nothing)

# Across the process boundary, a parts list or a stream is the requester's.
_wire_kept(::Nothing) = nothing
_wire_kept(_) = :requester

const _KEPT_OUTSIDE_ROUTE =
    "send_ahead(content; keep=true) keeps a part of a route's answer, so it must " *
    "run inside a route computation (`@get`, `@post`, `@put`, `@patch` or " *
    "`@delete` in an `@htmx` struct): the route body, a helper or property it " *
    "computes, or a task it spawns and waits for. `@sse` and `@ws` routes write " *
    "their own streams."
const _KEPT_AFTER_ANSWER =
    "send_ahead(content; keep=true) was called after its route had answered: a " *
    "kept part belongs before the value the route returns. Wait for the task " *
    "that keeps it before returning."
const _KEPT_FINALIZED =
    "a route that keeps parts with send_ahead(content; keep=true) must return " *
    "content to follow them (a Node, a string, a vector of them, ...), not a " *
    "finished response (`HTTP.Response`, `MIMEResponse`, `FileResponse`, " *
    "`HXResponse`, `JSONResponse`)."

# The body of every HTTP-verb route method (`_wrap_route_answers!`).
# Specialize on the route closure and bind scoped values inline so
# `Base.precompile` on `compute_property` reaches the route body instead
# of stopping at `ScopedValues.with`'s `@nospecialize` barrier.
@inline function _keeping_parts(body::F) where {F}
    outer = _KEPT_STREAM[]
    stream = outer isa _KeptStream ? _claim_kept_stream!(outer) : outer
    sink = _KeptParts(ReentrantLock(), Any[], stream, false)
    value = try
        ScopedValues.@with _KEPT_PARTS => sink _KEPT_STREAM => nothing body()
    finally
        # A part kept from now on has no answer to go to.
        @lock sink.lock sink.done = true
    end
    isempty(sink.parts) ? value : _KeptAnswer(sink.parts, value)
end

# As a route method calls it, with the route's object, name and verb: the
# computation has run to its end, which is recorded before DynamicObjects makes
# the value visible to anyone.
@inline function _keeping_parts(body::F, self, name::Symbol, verb) where {F}
    value = _keeping_parts(body)
    _route_ran!(_route_key(self, name, verb))
    value
end

_claim_kept_stream!(s::_KeptStream) =
    @lock s.lock (s.claimed ? nothing : (s.claimed = true; s))

# `send_ahead(content; keep=true)`.
function _keep_part(content)
    sink = _KEPT_PARTS[]
    if sink isa _KeptParts
        _add_kept_part!(sink, content)
    elseif sink === :requester
        DynamicObjects.send_to_requester(:htmxo_kept_part, (content, false))
    else
        throw(ArgumentError(_KEPT_OUTSIDE_ROUTE))
    end
    # A browser read's poller shows a kept part like any part sent ahead.
    _send_ahead_content(content)
    nothing
end

function _add_kept_part!(sink::_KeptParts, content)
    @lock sink.lock begin
        sink.done && throw(ArgumentError(_KEPT_AFTER_ANSWER))
        stream = sink.stream
        # Rendered before the part is kept: a part that cannot be rendered
        # fails the route instead of leaving a gap in the streamed answer.
        text = stream isa _KeptStream ? _kept_part_markdown(stream.request, content) : nothing
        push!(sink.parts, content)
        if stream isa _KeptStream
            _write_kept_block!(stream, text)
        elseif stream === :requester
            DynamicObjects.send_to_requester(:htmxo_kept_part, (content, true))
        end
    end
    nothing
end

# The handler for `:htmxo_kept_part` requester messages (registered in
# `__init__`), run in the requesting process in its scope. A part the route
# computation in the worker keeps (`held`) is already in that computation's
# value, and only goes to the live stream; any other part joins the parts of
# the route computing here.
function _receive_kept_part!((content, held)::Tuple{Any,Bool})
    if held
        stream = _KEPT_STREAM[]
        stream isa _KeptStream &&
            _write_kept_block!(stream, _kept_part_markdown(stream.request, content))
    else
        sink = _KEPT_PARTS[]
        sink isa _KeptParts || throw(ArgumentError(_KEPT_OUTSIDE_ROUTE))
        _add_kept_part!(sink, content)
    end
    nothing
end

# A part's Markdown block: rendered as a returned value is (`_resolve_response`).
_kept_part_markdown(req::HTTP.Request, part) =
    to_markdown_string(_glossary_answer(_built_answer(req, part)))

function _checked_kept(k::_KeptAnswer)
    _finalized_response(k.value) === nothing || throw(ArgumentError(_KEPT_FINALIZED))
    k
end
_as_declared(::Type{<:JSONResponse}, ::_KeptAnswer) = throw(ArgumentError(_KEPT_FINALIZED))

# --- Markdown blocks -------------------------------------------------------------

# Blocks are joined by exactly one blank line, whatever newlines a block ends
# with; an empty block adds nothing. `newlines` counts the trailing newlines of
# what is written so far (at most 2), -1 before anything. Returns the text to
# write and the count after it. The streamed and the buffered answer both
# write through this, so they hold the same bytes.
function _md_block(newlines::Int, text::AbstractString)
    isempty(text) && return ("", newlines)
    gap = newlines < 0 ? "" : "\n"^(2 - newlines)
    (string(gap, text), _md_trailing_newlines(text, newlines))
end

function _md_trailing_newlines(text::AbstractString, before::Int)
    n = 0
    for c in Iterators.reverse(text)
        c == '\n' || break
        n += 1
    end
    min(2, n == ncodeunits(text) ? max(before, 0) + n : n)
end

# The text of an answer the kept parts precede.
function _kept_answer_text(answer::HTTP.Response)
    bytes = _buffered_bytes(answer.body)
    bytes === nothing && throw(ArgumentError(
        "the answer that follows kept parts must be held in memory, not a $(typeof(answer.body))"))
    String(copy(bytes))
end

# A Markdown read of a kept answer, whole: each part, then the returned value's
# own answer (`answer_for`), as blocks. An error answer for the value keeps its
# status and is the answer.
function _kept_markdown_response(answer_for, req::HTTP.Request, k::_KeptAnswer)
    answer = answer_for(k.value)
    answer.status == 200 || return answer
    io = IOBuffer()
    newlines = -1
    for part in k.parts
        block, newlines = _md_block(newlines, _kept_part_markdown(req, part))
        print(io, block)
    end
    block, _ = _md_block(newlines, _kept_answer_text(answer))
    print(io, block)
    markdown_response(String(take!(io)))
end

function _kept_markdown_answer(answer_for, req::HTTP.Request, k::_KeptAnswer,
        record_dir, save_path)
    _record_public(record_dir, save_path, k) do
        recorded = _kept_markdown_response(answer_for, req, k)
        recorded.status == 200 &&
            _save_recording(record_dir, "/md" * save_path, recorded; ext=".md")
    end
    _kept_markdown_response(answer_for, req, k)
end

# A Markdown read writes the kept answer as blocks; a numbered document's
# result and an `?error` read render it as the vector it is.
_kept_markdown_read(req::HTTP.Request) =
    wants_markdown(req) && !wants_errors(req) &&
    !(get(req.context, :htmxo_result_numbers, nothing) isa _NumberingFrom)

# --- The streamed answer -----------------------------------------------------------

# A request whose answer streams the parts its route keeps: a Markdown read on
# a live connection (`_stream_handler`), not a HEAD or a static export.
_kept_stream_request(req::HTTP.Request) =
    haskey(req.context, :stream) && req.method != "HEAD" &&
    _kept_markdown_read(req) && isnothing(static_export(req))

# Opened by the route handler before its operation runs; a recording route
# answers whole, since its recording is that answer.
function _open_kept_stream!(req::HTTP.Request, record_dir)
    (record_dir === nothing && _kept_stream_request(req)) || return nothing
    req.context[:htmxo_kept_stream] = _KeptStream(req)
end

function _kept_stream_of(@nospecialize(target))
    req = get(target, :request, nothing)
    req isa HTTP.Request || return nothing
    get(req.context, :htmxo_kept_stream, nothing)
end

# The status and headers go out with the first part, as `@sse` sends them.
function _start_kept_response!(s::_KeptStream)
    s.writer === nothing || return true
    stream = s.request.context[:stream]
    try
        HTTP.setheader(stream, "Content-Type" => _MARKDOWN_CONTENT_TYPE)
        coding = _sse_coding!(stream, s.request)
        _sse_http1() && HTTP.setheader(stream, "Connection" => "close")
        _stamp_stream_head!(stream, s.request)
        HTTP.startwrite(stream)
        _answered!()
        s.writer = SSEStream(stream, s.request; coding)
        true
    catch err
        # The client left before the first byte. The route still finishes,
        # and the handler answers the way it answers any request.
        @debug "Streamed answer: the client left before it started" exception=(err, catch_backtrace())
        false
    end
end

# Write one block; `part` counts it as one of the answer's parts.
function _write_kept_block!(s::_KeptStream, text::AbstractString; part::Bool=true)
    @lock s.lock begin
        part && (s.sent += 1)
        _start_kept_response!(s) || return nothing
        isopen(s.writer) || return nothing
        block, newlines = _md_block(s.newlines, text)
        isempty(block) && return nothing
        try
            write(s.writer, block)
            s.newlines = newlines
        catch err
            # The client left. The route still finishes (a memoized value
            # stays for the next reader); nothing more is written.
            @debug "Streamed answer: the client left" exception=(err, catch_backtrace())
        end
    end
    nothing
end

# After the route returned `val`: the parts not streamed yet (a memoized
# value's), then the returned value's own answer, and the end of the response.
function _finish_kept_stream(s::_KeptStream, val, answer_for)
    parts, value = val isa _KeptAnswer ? (_checked_kept(val).parts, val.value) : (Any[], val)
    for i in (@lock s.lock s.sent)+1:length(parts)
        _write_kept_block!(s, _kept_part_markdown(s.request, parts[i]))
    end
    answer = answer_for(value)
    answer.status == 200 || return _cut_kept_stream(s, answer)
    _write_kept_block!(s, _kept_answer_text(answer); part=false)
    @lock s.lock begin
        close(s.writer)
        _end_sse_compression!(s.writer)
        _end_sse_response(s.request.context[:stream])
    end
    # The response is written; HTTP.jl ignores this one (as for `@sse`).
    HTTP.Response(200)
end

"""
Thrown by a route handler whose streamed answer failed after its first part
(`_cut_kept_stream`). It passes every middleware up to HTTP.jl, which then
closes the connection without the terminating chunk, so the reader can tell
the answer is incomplete.
"""
struct _KeptStreamCut <: Exception
    uid::String
end

Base.showerror(io::IO, e::_KeptStreamCut) = print(io,
    "the streamed answer failed after its first part",
    isempty(e.uid) ? "" : " (error $(e.uid) in the error log)",
    "; its failure was written as the last block, and the response is left ",
    "without its terminating chunk so the reader can tell it is incomplete")

# A failure after the first part: `answer`, the failure's recorded error answer,
# is written as the last block, and the response is cut.
function _cut_kept_stream(s::_KeptStream, answer::HTTP.Response)
    text = something(_buffered_bytes(answer.body), UInt8[])
    _write_kept_block!(s, String(copy(text)); part=false)
    reached = @lock s.lock begin
        alive = isopen(s.writer)
        close(s.writer)
        # No end of the compressed stream either: a decoder reports it truncated.
        _end_sse_compression!(s.writer; finish=false)
        alive
    end
    # A reader who has left needs no signal; the failure is recorded.
    reached || return HTTP.Response(200)
    throw(_KeptStreamCut(HTTP.header(answer, "X-HTMXO-Error-Id", "")))
end

# The route handler's error answer, or the cut of its started stream.
function _kept_failure(req::HTTP.Request, response::HTTP.Response)
    s = get(req.context, :htmxo_kept_stream, nothing)
    s isa _KeptStream && _kept_started(s) || return response
    _cut_kept_stream(s, response)
end
