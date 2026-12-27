using TestItems

# A server that says exactly what a test makes it say, and notices when the
# connection it answers on is closed. `answer(socket, head)` gets each request's
# head as text. `stop()` also ends the answers still going on.
@testmodule HTMXOTestRawServer begin
using Sockets
export raw_server, ask_raw, soon

function raw_server(answer)
    port, listener = listenany(Sockets.localhost, 20000)
    sockets = TCPSocket[]
    task = @async while isopen(listener)
        socket = try
            accept(listener)
        catch
            break
        end
        push!(sockets, socket)
        errormonitor(@async try
            head = readuntil(socket, "\r\n\r\n")
            isempty(head) || answer(socket, head)
        catch err
            err isa Base.IOError || rethrow()
        finally
            close(socket)
        end)
    end
    stop() = (close(listener); foreach(close, sockets))
    (; origin="http://127.0.0.1:$(Int(port))", stop)
end

# A client whose connection the test holds, up to the end of the answer's head. It
# ends after a while by itself, so an answer that never comes fails a test. A first
# request can take 45 s to compile on GitHub's macOS machines.
function ask_raw(port, target)
    socket = connect(Sockets.localhost, port)
    Timer(_ -> close(socket), 120)
    write(socket, "GET $target HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
    socket, readuntil(socket, "\r\n\r\n")
end

soon(f; seconds=15) = timedwait(f, seconds; pollint=0.02) === :ok
end

@testitem "relay_request sends a request on and its answer back as they are" setup=[HTMXOTestImports, HTMXOTestPorts, HTMXOTestRawServer] tags=[:unit, :server] begin
    if pkgversion(HTTP) < v"2"
        @test_throws "requires HTTP.jl 2" relay_request(HTTP.Request("GET", "/"), "http://127.0.0.1:1")
    else
    seen = Channel{Any}(8)
    download = rand(UInt8, 3_000_000)
    behind = HTTP.serve!("127.0.0.1", free_port()) do req
        put!(seen, (; req.method, req.target, headers=copy(req.headers), body=String(copy(req.body))))
        startswith(req.target, "/download") && return HTTP.Response(200, ["Content-Encoding" => "br"], download)
        startswith(req.target, "/moved") && return HTTP.Response(302, ["Location" => "/home"])
        startswith(req.target, "/page") && return HTTP.Response(200, ["Content-Type" => "text/html", "X-Kept" => "1"], "<b>over there</b>")
        HTTP.Response(418, ["Set-Cookie" => "a=1; Expires=Wed, 21 Oct 2037 07:28:00 GMT", "Set-Cookie" => "b=2",
            "Connection" => "X-Hop", "X-Hop" => "no", "X-End" => "yes"], "teapot")
    end
    origin = "http://127.0.0.1:$(HTTP.port(behind))"
    @htmx struct RelayApp
        @get home() = "home"
        @get wrong() = relay_request(__req__, "http://127.0.0.1:1")   # never asked
    end
    HTMXObjects.route_handler!("*", "/plain/**", req -> relay_request(req, origin;
        target=chopprefix(req.target, "/plain"), headers=["X-Forwarded-Prefix" => "/plain", "Authorization" => nothing]))
    HTMXObjects.route_handler!("GET", "/changed/**", req -> relay_request(req, origin;
        target=chopprefix(req.target, "/changed"), forwarded_defaults=false, on_head=function (response)
            response.status == 302 && HTTP.setheader(response, "Location" => "/changed" * HTTP.header(response, "Location"))
            response.status == 200 ? bytes -> replace(String(bytes), "there" => "here") : nothing
        end))
    port = free_port()
    route!(RelayApp())
    server = serve(; port, async=true, access_log=nothing)
    ask(method, target, headers=[], body=UInt8[]) = HTTP.request(method, "http://127.0.0.1:$port$target", headers, body;
        retry=false, redirect=false, decompress=false, status_exception=false, cookies=false, request_timeout=120)
    try
        answer = ask("PUT", "/plain/a%2Fb?x=1&y=%20", ["Authorization" => "secret", "Cookie" => "s=1", "TE" => "trailers",
            "X-Forwarded-For" => "10.1.1.1", "Content-Type" => "text/plain"], "the body")
        got = take!(seen)
        sent(name) = [String(v) for (k, v) in got.headers if lowercase(k) == lowercase(name)]
        @test (got.method, got.target, got.body) == ("PUT", "/a%2Fb?x=1&y=%20", "the body")
        @test (sent("Cookie"), sent("Authorization"), sent("TE")) == (["s=1"], String[], String[])
        @test sent("X-Forwarded-For") == ["10.1.1.1, 127.0.0.1"]
        @test sent("X-Forwarded-Proto") == ["http"] && sent("X-Forwarded-Host") == ["127.0.0.1:$port"]
        @test sent("X-Forwarded-Prefix") == ["/plain"]

        @test answer.status == 418 && String(answer.body) == "teapot"
        @test [String(v) for (k, v) in answer.headers if k == "Set-Cookie"] ==
            ["a=1; Expires=Wed, 21 Oct 2037 07:28:00 GMT", "b=2"]
        @test HTTP.header(answer, "X-End") == "yes" && !HTTP.hasheader(answer, "X-Hop")

        file = ask("GET", "/plain/download")
        take!(seen)
        @test file.body == download && HTTP.header(file, "Content-Encoding") == "br"
        @test HTTP.header(file, "Content-Length") == string(length(download))
        head = ask("HEAD", "/plain/page")
        @test take!(seen).method == "HEAD"
        @test head.status == 200 && isempty(head.body) && HTTP.header(head, "X-Kept") == "1"

        moved = ask("GET", "/changed/moved")
        @test moved.status == 302 && HTTP.header(moved, "Location") == "/changed/home"
        got = (take!(seen); page = ask("GET", "/changed/page"); take!(seen))
        @test String(page.body) == "<b>over here</b>" && HTTP.header(page, "X-Kept") == "1"
        @test !any(h -> lowercase(first(h)) == "x-forwarded-proto", got.headers)

        # A route's own body cannot relay: it says so and sends nothing.
        refused = ask("GET", "/wrong")
        @test refused.status == 500 && !isready(seen)
        @test_throws "origin is an address" relay_request(HTTP.Request("GET", "/"), origin * "/path")
        @test_throws "starts with a slash" relay_request(HTTP.Request("GET", "/"), origin; target="path")
    finally
        close(server)
        close(behind)
        HTMXObjects._SERVER[] = nothing
    end
    end
end

@testitem "relay_request passes events on at once and hangs up when the reader leaves" setup=[HTMXOTestImports, HTMXOTestPorts, HTMXOTestRawServer] tags=[:unit, :server] begin
    if pkgversion(HTTP) < v"2"
        @test_skip "relay_request requires HTTP.jl 2"
    else
    next, hung_up = Channel{Nothing}(1), Threads.Atomic{Int}(0)
    events = raw_server() do socket, head
        write(socket, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n")
        if occursin("/events", head)
            write(socket, "b\r\ndata: one\n\n\r\n")
            take!(next)
            write(socket, "b\r\ndata: two\n\n\r\n0\r\n\r\n")
        end
        # Silent from here on, until the other side closes.
        occursin("/silent", head) && eof(socket) && Threads.atomic_add!(hung_up, 1)
    end
    broken = raw_server() do socket, head
        write(socket, "HTTP/1.1 200 OK\r\n" * (occursin("/short", head) ? "Content-Length: 100\r\n\r\nten bytes." :
            "Transfer-Encoding: chunked\r\n\r\n5\r\nfive.\r\n"))
    end
    # An answer that ends with its connection, as an old server sends it.
    unmeasured = raw_server((socket, head) -> write(socket, "HTTP/1.0 200 OK\r\n\r\nto the end"))
    gone = raw_server((socket, head) -> nothing)
    @htmx struct RelayEvents
        @get home() = "home"
    end
    failures = Channel{Any}(4)
    for (name, origin) in ("live" => events.origin, "broken" => broken.origin, "gone" => gone.origin, "unmeasured" => unmeasured.origin,
                           "closed" => "http://127.0.0.1:$(free_port())")
        HTMXObjects.route_handler!("*", "/$name/**", req -> relay_request(req, origin; target=chopprefix(req.target, "/$name")))
    end
    HTMXObjects.route_handler!("GET", "/told", req -> relay_request(req, gone.origin;
        on_failure=(err, sent) -> (put!(failures, sent); HTTP.Response(503, "later"))))
    port = free_port()
    route!(RelayEvents())
    server = serve(; port, async=true, access_log=nothing)
    ask(target) = HTTP.request("GET", "http://127.0.0.1:$port$target";
        retry=false, status_exception=false, request_timeout=120)
    try
        # The first event is there while the server behind still holds the second.
        client, head = ask_raw(port, "/live/events")
        @test occursin("text/event-stream", head)
        @test endswith(readuntil(client, "\n\n"), "data: one")
        put!(next, nothing)
        @test endswith(readuntil(client, "\n\n"), "data: two")
        close(client)

        # A reader who leaves a silent stream ends it for the server behind too, except
        # on Windows (`_relay_watching`).
        client, head = ask_raw(port, "/live/silent")
        @test startswith(head, "HTTP/1.1 200")
        sleep(1.5)
        @test hung_up[] == 0
        close(client)
        @test soon(() -> hung_up[] == 1) skip=Sys.iswindows()

        @test String(ask("/unmeasured/x").body) == "to the end"
        # An answer that breaks off breaks off here as well; one of which nothing had
        # gone out yet is an error.
        @test_throws "unexpected EOF" ask("/broken/x")
        @test ask("/broken/short").status == 500
        # No answer at all: the reader is told whether the request was sent.
        unsent = ask("/closed/x")
        @test unsent.status == 502 && occursin("was not sent", String(unsent.body))
        sent = ask("/gone/x")
        @test sent.status == 502 && occursin("may have taken effect", String(sent.body))
        @test ask("/told").status == 503 && take!(failures)
        @test ask("/home").status == 200
    finally
        foreach(s -> s.stop(), (events, broken, unmeasured, gone))
        close(server)
        HTMXObjects._SERVER[] = nothing
    end
    end
end

@testitem "relay_request relays a WebSocket with its subprotocol, close code and refusal" setup=[HTMXOTestImports, HTMXOTestPorts] tags=[:unit, :server] begin
    if pkgversion(HTTP) < v"2"
        @test_skip "relay_request requires HTTP.jl 2"
    else
    ended = Channel{Any}(1)
    behind = HTTP.listen!("127.0.0.1", free_port()) do stream
        if stream.message.target == "/closed"
            HTTP.setstatus(stream, 403)
            HTTP.setheader(stream, "Content-Type" => "text/plain")
            HTTP.startwrite(stream)
            write(stream, "members only")
            return
        end
        HTTP.WebSockets.upgrade(stream; check_origin=(_, _) -> true, subprotocols=["chat"]) do ws
            try
                for message in ws
                    message == "bye" && return close(ws, HTTP.WebSockets.CloseFrameBody(4001, "done here"))
                    HTTP.WebSockets.send(ws, message isa String ? "echo:" * message : reverse(message))
                end
            catch err
                err isa HTTP.WebSockets.WebSocketError || rethrow()
                put!(ended, err.message.code)
            end
        end
    end
    origin = "http://127.0.0.1:$(HTTP.port(behind))"
    @htmx struct RelaySockets
        @get home() = "home"
    end
    HTMXObjects.route_handler!("GET", "/socket/**", req -> relay_request(req, origin; target=chopprefix(req.target, "/socket")))
    port = free_port()
    route!(RelaySockets())
    server = serve(; port, async=true, access_log=nothing)
    session(f, path) = HTTP.WebSockets.open(f, "ws://127.0.0.1:$port/socket$path"; subprotocols=["other", "chat"],
        suppress_close_error=true)
    try
        closing = Ref{Any}(nothing)
        session("/room") do ws
            @test ws.subprotocol == "chat"
            HTTP.WebSockets.send(ws, "hello")
            @test HTTP.WebSockets.receive(ws) == "echo:hello"
            HTTP.WebSockets.send(ws, UInt8[1, 2, 3])
            @test HTTP.WebSockets.receive(ws) == UInt8[3, 2, 1]
            HTTP.WebSockets.send(ws, "bye")
            # A code other than 1000 ends the loop with an error.
            @test_throws HTTP.WebSockets.WebSocketError foreach(identity, ws)
            closing[] = ws.closebody
        end
        @test (closing[].code, closing[].reason) == (4001, "done here")
        session("/room") do ws
            close(ws, HTTP.WebSockets.CloseFrameBody(4002, "leaving"))
        end
        @test timedwait(() -> isready(ended), 15; pollint=0.02) === :ok && take!(ended) == 4002

        upgrade = ["Connection" => "Upgrade", "Upgrade" => "websocket",
            "Sec-WebSocket-Version" => "13", "Sec-WebSocket-Key" => "dGhlIHNhbXBsZSBub25jZQ=="]
        refused = HTTP.request("GET", "http://127.0.0.1:$port/socket/closed", upgrade;
            retry=false, status_exception=false, request_timeout=120)
        @test refused.status == 403 && String(refused.body) == "members only"
    finally
        close(server)
        close(behind)
        HTMXObjects._SERVER[] = nothing
    end
    end
end

@testitem "relay_request keeps the Upgrade of a 426 and never passes on a 101" setup=[HTMXOTestImports, HTMXOTestPorts, HTMXOTestRawServer] tags=[:unit, :server] begin
    if pkgversion(HTTP) < v"2"
        @test_skip "relay_request requires HTTP.jl 2"
    else
    hung_up = Threads.Atomic{Int}(0)
    behind = raw_server() do socket, head
        if occursin("/switch", head)
            write(socket, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n")
            eof(socket) && Threads.atomic_add!(hung_up, 1)
        else
            # `/listed` names the header in `Connection`, as the standard asks; `/bare` does not.
            status = occursin("/ok", head) ? "200 OK" : "426 Upgrade Required"
            listed = occursin("/bare", head) ? "" : "Connection: Upgrade, X-Hop\r\nX-Hop: no\r\n"
            write(socket, "HTTP/1.1 $status\r\n$(listed)Upgrade: websocket\r\nKeep-Alive: timeout=5\r\n" *
                "X-End: yes\r\nContent-Length: 5\r\n\r\nbody\n")
        end
    end
    @htmx struct RelayUpgrades
        @get home() = "home"
    end
    failures = Channel{Any}(8)
    for (name, more) in ("stream" => (;), "whole" => (; on_head=_ -> identity),
                         "told" => (; on_failure=(err, sent) -> (put!(failures, sent); HTTP.Response(503, "later"))))
        HTMXObjects.route_handler!("*", "/$name/**", req -> relay_request(req, behind.origin;
            target=chopprefix(req.target, "/$name"), more...))
    end
    port = free_port()
    route!(RelayUpgrades())
    server = serve(; port, async=true, access_log=nothing)
    ask(target, headers=[]; method="GET") = HTTP.request(method, "http://127.0.0.1:$port$target", headers;
        retry=false, status_exception=false, request_timeout=120)
    named(answer, name) = [String(v) for (k, v) in answer.headers if lowercase(k) == name]
    try
        for path in ("stream", "whole"), kind in ("listed", "bare")
            answer = ask("/$path/$kind")
            @test answer.status == 426 && String(answer.body) == "body\n"
            @test named(answer, "upgrade") == ["websocket"] && named(answer, "connection") == ["Upgrade"]
            @test named(answer, "x-end") == ["yes"] && named(answer, "content-length") == ["5"]
            @test isempty(named(answer, "x-hop")) && isempty(named(answer, "keep-alive"))
            # Any other answer still loses it.
            other = ask("/$path/ok")
            @test other.status == 200 && String(other.body) == "body\n" && isempty(named(other, "upgrade"))
        end
        # A client that asked for a WebSocket and is refused one learns the same.
        refused = ask("/stream/listed", ["Connection" => "Upgrade", "Upgrade" => "websocket",
            "Sec-WebSocket-Version" => "13", "Sec-WebSocket-Key" => "dGhlIHNhbXBsZSBub25jZQ=="])
        @test refused.status == 426 && named(refused, "upgrade") == ["websocket"]
        # The connection stays open for the client's next request.
        client, head = ask_raw(port, "/stream/listed")
        @test startswith(head, "HTTP/1.1 426") && String(read(client, 5)) == "body\n"
        write(client, "GET /home HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
        @test startswith(readuntil(client, "\r\n\r\n"), "HTTP/1.1 200")
        close(client)

        # A 101 is an error for the client, and the connection behind is closed.
        for (i, (path, method)) in enumerate((("stream", "GET"), ("whole", "GET"), ("stream", "POST"), ("stream", "HEAD")))
            answer = ask("/$path/switch"; method)
            @test answer.status == 502 && isempty(named(answer, "upgrade"))
            method == "HEAD" || @test occursin("cannot be passed on", String(answer.body))
            @test soon(() -> hung_up[] == i)
        end
        @test ask("/told/switch").status == 503 && take!(failures)
        @test ask("/home").status == 200
    finally
        behind.stop()
        close(server)
        HTMXObjects._SERVER[] = nothing
    end
    end
end
