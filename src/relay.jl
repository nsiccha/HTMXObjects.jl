# Sending a request on to another server, and its answer back as it arrives.
# `relay_request` does it for one handler, `ServiceFront` for a whole application.

const _RELAY_HOP_HEADERS = Set(["connection", "keep-alive", "proxy-authenticate",
    "proxy-authorization", "te", "trailer", "transfer-encoding", "upgrade", "content-length",
    "expect"])
const _RELAY_WEBSOCKET_HEADERS = Set(["sec-websocket-key", "sec-websocket-version",
    "sec-websocket-extensions", "sec-websocket-protocol", "sec-websocket-accept"])
const _RELAY_RESPONSE_HOP_HEADERS = Set(["connection", "keep-alive", "proxy-authenticate",
    "te", "transfer-encoding", "upgrade"])

# The headers `Connection` names: they are about this connection too.
_relay_listed(message) =
    Set(lowercase(strip(s)) for s in split(HTTP.header(message, "Connection", ""), ',') if !isempty(strip(s)))

_relay_client_ip(::Nothing) = nothing
function _relay_client_ip(stream)
    addr = try
        HTTP.peeraddr(stream)
    catch
        nothing
    end
    addr === nothing && return nothing
    text = string(addr)
    i = findlast(':', text)
    host = i === nothing ? text : text[1:prevind(text, i)]
    strip(host, ['[', ']'])
end

# The request's end-to-end headers, with the client's address appended to
# `X-Forwarded-For`. `defaults` adds the other `X-Forwarded-` headers it lacks.
function _relay_headers(stream, req; websocket::Bool=false, defaults::Bool=true, drop=())
    drop = union(_RELAY_HOP_HEADERS, _relay_listed(req), drop)
    websocket && union!(drop, _RELAY_WEBSOCKET_HEADERS)
    headers = Pair{String,String}[]
    forwarded_for = String[]
    for (k, v) in req.headers
        name = lowercase(k)
        if name == "x-forwarded-for"
            push!(forwarded_for, String(v))
        elseif !(name in drop)
            push!(headers, String(k) => String(v))
        end
    end
    ip = _relay_client_ip(stream)
    ip === nothing || push!(forwarded_for, ip)
    isempty(forwarded_for) || push!(headers, "X-Forwarded-For" => join(forwarded_for, ", "))
    if defaults
        isempty(HTTP.header(req, "X-Forwarded-Proto", "")) && push!(headers, "X-Forwarded-Proto" => "http")
        host = HTTP.header(req, "Host", "")
        isempty(HTTP.header(req, "X-Forwarded-Host", "")) && !isempty(host) &&
            push!(headers, "X-Forwarded-Host" => String(host))
    end
    headers
end

# The end-to-end headers of `response`. `Upgrade` is about one connection too, but a
# 426 has to name the protocol to ask again with (RFC 9110, 15.5.22), and `Connection`
# to list that header (7.8), whatever the other server's `Connection` said.
function _relay_response_headers(response)
    drop = union(_RELAY_RESPONSE_HOP_HEADERS, _relay_listed(response))
    asks = response.status == 426 && HTTP.hasheader(response, "Upgrade")
    asks && delete!(drop, "upgrade")
    headers = Pair{String,String}[String(k) => String(v) for (k, v) in response.headers if !(lowercase(k) in drop)]
    asks && push!(headers, "Connection" => "Upgrade")
    headers
end

# The status and end-to-end headers of `response`, on the client's stream.
function _relay_head!(stream, response)
    HTTP.setstatus(stream, response.status)
    append!(stream.response.headers, _relay_response_headers(response))
    nothing
end

# Send one request on. `on_head(response)` runs when the status and headers are
# there, before the body goes to `sink`. Nothing is retried, followed, decoded
# or remembered on the way: that is for the two ends. HTTP.jl gives a 101 back like an
# answer. Nothing here asked for another protocol and nothing would speak it, so the
# client must not be told that its connection has changed to one. By then HTTP.jl has
# put the connection behind back among the idle ones, where the next request would take it.
_relay_send(on_head, method, url, headers, body; client, context, sink, connect_timeout) =
    HTTP.request(method, url, headers, body; client, context, response_stream=sink,
        trace=function (event)
            event isa HTTP.ResponseHeadEvent || return nothing
            if event.response.status == 101
                HTTP.close_idle_connections!(client)
                throw(HTTP.ProtocolError("the server switched protocols unasked"))
            end
            on_head(event.response)
        end,
        status_exception=false, retry=false, redirect=false, decompress=false,
        cookies=false, connect_timeout)

# Run `f`, and call `left()` once if the client closes its connection meanwhile.
# HTTP.jl notices that of an HTTP/1 client only when it writes to it, so a server
# that is silent, as an event stream mostly is, would be read forever. Short
# answers never ask. A TLS client's close is not seen here, nor any on Windows, where
# `_relay_client_left` would need another system call.
function _relay_watching(f, stream, left; after::Real=1.0, every::Real=0.5)
    conn = stream === nothing ? nothing : HTTP._server_stream_transport_conn(stream)
    conn isa HTTP.TCP.Conn && !Sys.iswindows() || return f()
    lk, ended = ReentrantLock(), Ref(false)
    timer = Timer(after; interval=every) do _
        gone = lock(lk) do
            !ended[] && _relay_client_left(conn) && (ended[] = true)
        end
        gone && left()
    end
    try
        f()
    finally
        # The descriptor may belong to another connection once this one ends.
        lock(() -> (ended[] = true), lk)
        close(timer)
    end
end

# Looks for the end of the client's side without taking a byte from it. The
# descriptor does not block (`HTTP.TCP.rawfd`).
function _relay_client_left(conn)
    isopen(conn) || return true
    fd = try
        HTTP.TCP.rawfd(conn)
    catch
        return true   # closed meanwhile
    end
    byte = Ref{UInt8}(0)
    n = GC.@preserve conn ccall(:recv, Cssize_t, (RawFD, Ref{UInt8}, Csize_t, Cint), fd, byte, 1, 0x02)   # MSG_PEEK
    n == 0 || (n < 0 && Base.Libc.errno() in (Base.Libc.ECONNRESET, Base.Libc.ENOTCONN, Base.Libc.EBADF))
end

# Whether HTTP.jl failed to write to the client, which then has left.
_relay_unwritable(stream) = stream !== nothing && stream.io_error !== nothing

# Leave the client's answer as it is: neither HTTP.jl nor a caller writes to it
# again, not even the end of the body, and the connection closes.
function _relay_cut!(stream)
    stream.response.close = true
    @atomic :release stream.write_closed = true
    nothing
end

# Thrown by a route whose relayed answer broke off after its headers. As with
# `_KeptStreamCut`, HTTP.jl then leaves the body unterminated.
struct _RelayBroken <: Exception
    origin::String
    cause::Any
end
Base.showerror(io::IO, e::_RelayBroken) = print(io, "the answer relayed from ", e.origin,
    " broke off after its headers: ", sprint(showerror, e.cause))

const _RELAY_RESERVED_CLOSE = Dict(1005 => 1000, 1006 => 1001, 1015 => 1001)

# Relay one direction's messages, then close the other side with the code
# this side closed with; whatever ends the relay, the other side is closed.
function _relay_frames(from, to; on_message=() -> nothing)
    body = nothing
    try
        for message in from
            on_message()
            HTTP.WebSockets.send(to, message)
        end
        body = from.closebody
    catch err
        if err isa HTTP.WebSockets.WebSocketError
            body = err.message
        elseif !_service_transport_error(err)
            rethrow()
        end
    finally
        code = body === nothing ? 1001 : get(_RELAY_RESERVED_CLOSE, body.code, body.code)
        reason = body === nothing ? "" : body.reason
        HTTP.WebSockets.isclosed(to) || try
            close(to, HTTP.WebSockets.CloseFrameBody(code, reason))
        catch
        end
    end
    nothing
end

# The other server's WebSocket, offered the client's subprotocols.
function _relay_open_websocket(url, req, headers; connect_timeout)
    protocols = String[strip(p) for p in split(HTTP.header(req, "Sec-WebSocket-Protocol", ""), ',')
                       if !isempty(strip(p))]
    HTTP.WebSockets.open(replace(url, r"^http" => "ws"); headers, subprotocols=protocols, redirect=false,
        cookies=false, connect_timeout, suppress_close_error=true)
end

# Upgrade the client with the subprotocol the other server chose, and relay
# frames until either side ends. `opened(client)` returns what to run then. The
# other server has checked the `Origin`, which it was sent.
function _relay_websocket(opened, stream, backend; on_message=() -> nothing)
    subprotocol = backend.subprotocol
    try
        HTTP.WebSockets.upgrade(stream; check_origin=(_, _) -> true,
                subprotocols=subprotocol === nothing ? String[] : [subprotocol]) do client
            ended = opened(client)
            try
                up = errormonitor(@async _relay_frames(client, backend))
                _relay_frames(backend, client; on_message)
                wait(up)
            finally
                ended()
            end
        end
    finally
        # The client's handshake failed.
        HTTP.WebSockets.isclosed(backend) || close(backend)
    end
    nothing
end

# End a relayed WebSocket from outside: both sides are told to connect again.
function _relay_going_away(client, backend, reason)
    for ws in (client, backend)
        HTTP.WebSockets.isclosed(ws) || try
            close(ws, HTTP.WebSockets.CloseFrameBody(1001, reason))
        catch
        end
    end
end

# Whether a failed request never left: its connection was not made.
_relay_not_sent(err) = err isa HTTP.ConnectError || err isa HTTP.DNSError ||
    (err isa HTTP.TimeoutError && err.operation in ("connect", "tls_handshake")) ||
    (err isa HTTP.RequestRetryError && _relay_not_sent(err.err))

_relay_websocket_status(err) = let m = match(r"status (\d{3})", sprint(showerror, err))
    m === nothing ? nothing : parse(Int, m.captures[1])
end

# --- One handler's request -----------------------------------------------------

# Where the answer's body goes: to the client, or whole into a buffer.
mutable struct _RelaySink <: IO
    io::Any
end
Base.unsafe_write(sink::_RelaySink, p::Ptr{UInt8}, n::UInt) = unsafe_write(sink.io, p, n)
Base.write(sink::_RelaySink, x::UInt8) = write(sink, UInt8[x])
Base.isopen(sink::_RelaySink) = isopen(sink.io)

# Set on the request of an `@htmx` route, whose answer is not the body's to write.
const _RELAY_ROUTE_KEY = :htmxo_route

const _RELAY_CLIENT = Ref{Any}(nothing)
const _RELAY_CLIENT_LOCK = ReentrantLock()
_relay_client() = lock(_RELAY_CLIENT_LOCK) do
    @something _RELAY_CLIENT[] (_RELAY_CLIENT[] = HTTP.Client(;
        transport=HTTP.Transport(; proxy=nothing), cookiejar=nothing))
end

_relay_failed(err, sent::Bool) = text_response(502,
    err isa HTTP.ProtocolError ? "The server behind this address gave an answer that cannot be passed on. The request may have taken effect.\n" :
        sent ? "The server behind this address ended the connection before it answered. The request may have taken effect.\n" :
        "The server behind this address could not be reached. The request was not sent.\n";
    headers="Cache-Control" => "no-store")

"""
    relay_request(req, origin; target=req.target, headers=(), on_head=nothing,
                  on_failure=nothing, connect_timeout=10, forwarded_defaults=true)

Answer a raw handler's request with the answer another server gives to it, as it
arrives.

`origin` is that server's address, `target` the path and query to ask it for:

    route_handler!("*", "/part/**", req ->
        relay_request(req, "http://127.0.0.1:8123"; target=chopprefix(req.target, "/part")))

A handler given to [`ServiceRuntime`](@ref) does the same, and returns what this returns.
An `@get` or `@post` route cannot relay: it answers with a value of its own.

The method, the end-to-end headers and the body go out as the client sent them,
with the client's address appended to `X-Forwarded-For`; `forwarded_defaults` adds
`X-Forwarded-Proto` and `X-Forwarded-Host` when absent. The status, the headers (each
`Set-Cookie` on its own) and the body come back unchanged and unbuffered, so event
streams and large downloads flow. Only an answer that is neither sent in chunks nor
says its length, but ends with its connection, is passed on in pieces of 64 KB. A
WebSocket upgrade is relayed frame by frame,
with its subprotocol and close code; when the other server refuses it, the client
gets that refusal. A 426 keeps its `Upgrade` header, which names the protocol to ask
for. When an HTTP/1 client leaves, the connection to the other
server closes too, also while that server is silent. On Windows, and for a client
connected by TLS, it closes only once that server sends something more.

- `headers`: pairs that replace the request's headers of the same name, such as
  `["Host" => "127.0.0.1:8123", "X-Forwarded-Prefix" => "/part"]`; `nothing` as a
  value leaves the header out.
- `on_head(response)` runs before anything goes to the client and may change
  `response.headers`, for example a redirect's `Location` or a cookie's path. It
  returns `nothing`, or a function of the body's bytes: the body is then read whole,
  and what the function returns is sent instead. The bytes are compressed when
  the answer is; `headers=["Accept-Encoding" => "identity"]` asks for plain ones.
- `on_failure(err, sent)` returns the answer when the other server gave none that can be
  passed on; a 101 to a request that asked for no upgrade is such a case. `sent` is
  `false` when it certainly got nothing, so the request can be sent again. By
  default the answer is a 502 that says which.

An answer that breaks off after its headers breaks off for the client too, or is a
500 if nothing of it had gone out yet. Nothing is retried. For a whole application of several services use [`ServiceFront`](@ref),
which relays in the same way. Requires HTTP.jl 2.
"""
function relay_request(req::HTTP.Request, origin::AbstractString; target::AbstractString=req.target, headers=(),
        on_head=nothing, on_failure=nothing, connect_timeout::Real=10, forwarded_defaults::Bool=true)
    pkgversion(HTTP) >= v"2" || throw(ArgumentError("relay_request requires HTTP.jl 2"))
    occursin(r"^https?://[^/?#]+$", origin) ||
        throw(ArgumentError("relay_request: origin is an address such as \"http://127.0.0.1:8123\", got $(repr(origin))"))
    haskey(req.context, _RELAY_ROUTE_KEY) && throw(ArgumentError(
        "relay_request answers the request of a raw handler (route_handler!), not of an @get or @post route"))
    startswith(target, '/') || throw(ArgumentError("relay_request: target starts with a slash, got $(repr(target))"))
    failed = something(on_failure, _relay_failed)
    stream = get(req.context, :stream, nothing)
    url = string(origin, target)
    function outgoing(; websocket=false)
        own = _relay_headers(stream, req; websocket, defaults=forwarded_defaults,
            drop=Set(lowercase(String(first(h))) for h in headers))
        append!(own, String(k) => String(v) for (k, v) in headers if v !== nothing)
    end
    if stream !== nothing && HTTP.WebSockets.isupgrade(req)
        backend = try
            _relay_open_websocket(url, req, outgoing(; websocket=true); connect_timeout)
        catch err
            _service_transport_error(err) || rethrow()
            _relay_websocket_status(err) === nothing && return failed(err, !_relay_not_sent(err))
            nothing   # refused: asked again below, it answers why
        end
        if backend !== nothing
            _answered!()
            try
                _relay_websocket(stream, backend) do client
                    owner = _stream_owner(req)
                    owner === nothing && return () -> nothing
                    id = _stream_session_open!(owner, () -> _relay_going_away(client, backend, "Service draining"))
                    () -> _stream_session_close!(owner, id)
                end
            catch err
                # The connection is no longer HTTP: nothing can be answered on it.
                _service_transport_error(err) || @error "Relaying a WebSocket failed" target=url exception=(err, catch_backtrace())
            end
            throw(_WebSocketClosed())
        end
    end
    body = _request_body_bytes(req)
    context = HTTP.RequestContext()
    sink = _RelaySink(something(stream, IOBuffer()))
    whole = stream === nothing ? identity : nothing
    started = left = ended = false
    session = 0
    head_response = nothing
    function head(response)
        head_response = response   # with what `on_head` changes
        change = on_head === nothing ? nothing : on_head(response)
        change === nothing || (whole = change)
        if whole === nothing
            _relay_head!(stream, response)
            _stamp_stream_head!(stream, req)
            HTTP.startwrite(stream)
            started = true
            _answered!()
            owner = _stream_owner(req)
            if owner !== nothing && startswith(lowercase(HTTP.header(response, "Content-Type", "")), "text/event-stream")
                # A draining runtime ends an event stream, as it does an `@sse` route's.
                session = _stream_session_open!(owner, () -> (ended = true; HTTP.cancel!(context; message="draining")))
            end
        else
            sink.io = IOBuffer()
        end
        nothing
    end
    status = try
        leave() = (left = true; HTTP.cancel!(context; message="the client left"))
        response = _relay_watching(stream, leave) do
            _relay_send(head, req.method, url, push!(outgoing(), "Connection" => "close"),
                isempty(body) ? nothing : body; client=_relay_client(), context, sink, connect_timeout)
        end
        if whole === nothing
            isempty(response.trailers) || !isempty(HTTP.header(stream.response, "Content-Length", "")) ||
                HTTP.addtrailer(stream, response.trailers)
            HTTP.closewrite(stream)
        end
        response.status
    catch err
        if left || _relay_unwritable(stream)
            _relay_cut!(stream)
            return HTTP.Response(499, ["Connection" => "close"])
        end
        _service_transport_error(err) || rethrow()
        ended && return HTTP.Response(200)
        started && throw(_RelayBroken(origin, err))
        return failed(err, !_relay_not_sent(err))
    finally
        session == 0 || _stream_session_close!(_stream_owner(req), session)
    end
    whole === nothing && return HTTP.Response(status)   # written: HTTP.jl ignores this one
    kept = filter!(h -> lowercase(first(h)) != "content-length", _relay_response_headers(head_response))
    HTTP.Response(status, kept, whole(take!(sink.io)))
end
