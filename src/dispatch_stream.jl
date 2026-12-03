# Raw streaming responses have no bytes to validate at dispatch time. Keep
# this adapter out of _check_public: recordings still require a finite body.
mutable struct _DispatchStream{B} <: IO
    source::B
    audience::Symbol
    what::String
    pending::Vector{UInt8}
    ready::Int
    ended::Bool
    closed::Bool
    source_closed::Bool
end

_DispatchStream(source, audience, what) =
    _DispatchStream(source, audience, what, UInt8[], 0, false, false, false)

_dispatch_source_read!(source::IO, dst) =
    readbytes!(source, dst, min(length(dst), max(1, bytesavailable(source))))
_dispatch_source_close!(source::IO) = close(source)

function _dispatch_close_source!(stream::_DispatchStream)
    stream.source_closed && return nothing
    stream.source_closed = true
    _with_audience(() -> _dispatch_source_close!(stream.source), stream.audience)
    nothing
end

function Base.close(stream::_DispatchStream)
    stream.closed = true
    empty!(stream.pending)
    stream.ready = 0
    _dispatch_close_source!(stream)
end

Base.isopen(stream::_DispatchStream) = !stream.closed
Base.isreadable(stream::_DispatchStream) = isopen(stream)
Base.iswritable(::_DispatchStream) = false
Base.bytesavailable(stream::_DispatchStream) = stream.ready

# Only a suffix that could begin the fixed opening marker needs withholding.
# Scan bytes, not text: raw responses may contain arbitrary binary data.
function _dispatch_safe_length(bytes)
    marker = codeunits(_PRIVATE_OPEN)
    for n in min(length(bytes), length(marker) - 1):-1:1
        view(bytes, length(bytes) - n + 1:length(bytes)) == view(marker, 1:n) &&
            return length(bytes) - n
    end
    length(bytes)
end

function _dispatch_stream_read!(stream::_DispatchStream, dst::AbstractVector{UInt8})
    (stream.closed || isempty(dst)) && return 0
    try
        while stream.ready == 0 && !stream.ended
            # Never pass the caller's buffer to unvalidated source code: even
            # a throwing read must not leave a private marker in that buffer.
            chunk = Vector{UInt8}(undef, min(length(dst), 64 * 1024))
            n = _with_audience(stream.audience) do
                _dispatch_source_read!(stream.source, chunk)
            end
            0 <= n <= length(chunk) || throw(ArgumentError("stream read returned an invalid byte count: $n"))
            if n == 0
                stream.ended = true
                _dispatch_close_source!(stream)
                stream.ready = length(stream.pending)
            else
                bytes = vcat(stream.pending, view(chunk, 1:n))
                if stream.audience === :public
                    _check_public(bytes, stream.what)
                    stream.ready = _dispatch_safe_length(bytes)
                else
                    stream.ready = length(bytes)
                end
                stream.pending = bytes
            end
        end
        n = min(length(dst), stream.ready)
        copyto!(dst, 1, stream.pending, 1, n)
        # A normal read retains at most marker-length-minus-one bytes. Copy
        # the small tail so a large caller buffer is not retained by the body.
        stream.pending = stream.pending[n + 1:end]
        stream.ready -= n
        stream.ended && isempty(stream.pending) && (stream.closed = true)
        n
    catch err
        try
            close(stream)
        catch cleanup_err
            throw(CompositeException(Any[err, cleanup_err]))
        end
        rethrow()
    end
end

function Base.readbytes!(stream::_DispatchStream, dst::AbstractVector{UInt8},
        nb::Integer=length(dst); all::Bool=true)
    nb < 0 && throw(ArgumentError("number of bytes to read must be nonnegative"))
    Base.require_one_based_indexing(dst)
    original_length = length(dst)
    total = 0
    while total < nb
        if total == length(dst)
            resize!(dst, total + min(nb - total, max(1, total)))
        end
        n = _dispatch_stream_read!(stream, view(dst, total + 1:min(nb, length(dst))))
        total += n
        (!all || n == 0) && break
    end
    length(dst) > original_length && resize!(dst, max(original_length, total))
    total
end

function Base.unsafe_read(stream::_DispatchStream, ptr::Ptr{UInt8}, n::UInt)
    dst = unsafe_wrap(Vector{UInt8}, ptr, Int(n))
    readbytes!(stream, dst) == n || throw(EOFError())
    nothing
end

function Base.read(stream::_DispatchStream, ::Type{UInt8})
    byte = Vector{UInt8}(undef, 1)
    _dispatch_stream_read!(stream, byte) == 1 || throw(EOFError())
    only(byte)
end

function Base.eof(stream::_DispatchStream)
    stream.ready > 0 && return false
    stream.closed && return true
    byte = Vector{UInt8}(undef, 1)
    _dispatch_stream_read!(stream, byte) == 0 && return true
    # IO's eof may block to look ahead. Put the checked byte back for read.
    pushfirst!(stream.pending, only(byte))
    stream.ready += 1
    stream.closed = false
    false
end

function Base.readavailable(stream::_DispatchStream)
    bytes = Vector{UInt8}(undef, max(1, stream.ready))
    resize!(bytes, _dispatch_stream_read!(stream, bytes))
end

_dispatch_stream_body(body, audience, what) = nothing
_dispatch_stream_body(body::IO, audience, what) = _DispatchStream(body, audience, what)

@static if isdefined(HTTP, :AbstractBody)
    _dispatch_source_read!(body::HTTP.AbstractBody, dst) = HTTP.body_read!(body, dst)
    _dispatch_source_close!(body::HTTP.AbstractBody) = HTTP.body_close!(body)
    function _dispatch_stream_body(body::HTTP.AbstractBody, audience, what)
        stream = _DispatchStream(body, audience, what)
        HTTP.CallbackBody(dst -> _dispatch_stream_read!(stream, dst), () -> close(stream))
    end
    _dispatch_stream_body(::HTTP.BytesBody, audience, what) = nothing
    _dispatch_stream_body(::HTTP.EmptyBody, audience, what) = nothing
end

# Reconstruct the response with its new body and independent header collections.
# The field constructor retains all metadata on both supported HTTP majors,
# including HTTP 2's trailers and redirect history, without copying the stream.
function _dispatch_response_with_body(response::HTTP.Response, body)
    values = map(fieldnames(typeof(response))) do name
        name === :body && return body
        value = getfield(response, name)
        name in (:headers, :trailers) ? copy(value) : value
    end
    HTTP.Response(values...)
end

function _dispatch_response(response::HTTP.Response, audience, what)
    body = _dispatch_stream_body(response.body, audience, what)
    body === nothing && return audience === :public ? _check_public(response, what) : response
    _dispatch_response_with_body(response, body)
end
