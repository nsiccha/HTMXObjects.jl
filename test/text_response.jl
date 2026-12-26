using TestItemRunner

@testitem "text_response carries the text, its type and its length in bytes" tags=[:unit] begin
    using HTMXObjects, HTTP

    bytes(answer) = Vector{UInt8}(HTMXObjects._message_body_bytes(answer))
    named(answer, name) = [String(v) for (k, v) in answer.headers if lowercase(k) == name]
    for text in ("", "done\n", "Größe: 3 µm 😀\n", "\xff\xfe cut", SubString("a Größe", 3))
        answer = text_response(200, text)
        @test answer isa HTTP.Response && answer.status == 200
        @test bytes(answer) == codeunits(String(text))
        @test named(answer, "content-length") == [string(ncodeunits(text))]
        @test named(answer, "content-type") == ["text/plain; charset=utf-8"]
        @test isempty(named(answer, "transfer-encoding"))
    end
    @test named(text_response(200, "é"), "content-length") == ["2"]
    for status in (201, 302, 404, 503)
        @test text_response(status, "x").status == status
    end
end

@testitem "text_response adds the caller's headers and refuses those the text decides" tags=[:unit] begin
    using HTMXObjects, HTTP

    named(answer, name) = [String(v) for (k, v) in answer.headers if lowercase(k) == name]
    for headers in (["Retry-After" => "60"], ("Retry-After" => 60,), Dict("Retry-After" => "60"),
                    "Retry-After" => "60")
        answer = text_response(503, "later\n"; headers)
        @test answer.status == 503
        @test named(answer, "retry-after") == ["60"]
        @test named(answer, "content-length") == ["6"]
    end
    cookies = text_response(200, ""; headers=["Set-Cookie" => "a=1", "Set-Cookie" => "b=2"])
    @test named(cookies, "set-cookie") == ["a=1", "b=2"]

    # A second length, another framing or another type would contradict the text.
    for name in ("Content-Length", "content-length", "Transfer-Encoding", "Content-Type")
        @test_throws ArgumentError text_response(200, "x"; headers=[name => "1"])
        @test_throws ArgumentError text_response(200, "x"; headers=name => "1")
    end
    # RFC 9110, sections 6.4.1 and 8.6: these answers have no body, and a 1xx or
    # 204 answer must not carry a length.
    for status in (100, 101, 204, 304)
        @test_throws ArgumentError text_response(status, "")
    end

    # `FileResponse` reads its headers the same way.
    file = to_response(FileResponse("a.csv", "1\n"; headers="Cache-Control" => "no-store"))
    @test named(file, "cache-control") == ["no-store"] && length(file.headers) == 3
end

@testitem "a route's text_response is its final answer" tags=[:unit] begin
    using HTMXObjects, HTTP

    @htmx struct TextAnswers
        __page__(body) = h.html(h.body(h.main(body)))
        @get state(id::Int) = id == 1 ? text_response(200, "läuft\n") :
            text_response(202, "Job $id waits.\n"; headers="X-Job" => id)
    end
    route!(TextAnswers(); operation_policy=:blocking)
    for (query, accept) in (("", "text/html"), ("?plain", "*/*"), ("", "text/markdown"))
        answer = dispatch(:GET, "/state/1" * query; headers=["Accept" => accept])
        @test answer.status == 200 && String(answer.body) == "läuft\n"
        @test HTTP.header(answer, "Content-Length") == "7"
        @test HTTP.header(answer, "Content-Type") == "text/plain; charset=utf-8"
    end
    waiting = dispatch(:GET, "/state/2")
    @test waiting.status == 202 && String(waiting.body) == "Job 2 waits.\n"
    @test HTTP.header(waiting, "X-Job") == "2"

    # The package's own plain-text answers are built the same way.
    moved = redirect_to(HTTP.Request("GET", "/old"), "/größe")
    @test HTTP.header(moved, "Content-Length") == string(ncodeunits("Moved to /größe\n"))
end

@testitem "a text_response goes out with one length and unchunked, whatever serves it" tags=[:unit] begin
    using HTMXObjects, HTTP, Sockets

    texts = Dict("/empty" => "", "/multibyte" => "Größe 😀\n")
    port, probe = listenany(ip"127.0.0.1", 41000)
    close(probe)
    # A bare HTTP.jl server: `serve` would add the length by itself.
    server = HTTP.serve!("127.0.0.1", Int(port); verbose=false) do req
        text_response(200, texts[req.target]; headers="X-Kind" => "text")
    end
    try
        for (target, text) in texts
            raw = let socket = connect("127.0.0.1", port)
                write(socket, "GET $target HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
                read(socket, String)
            end
            head, body = split(raw, "\r\n\r\n"; limit=2)
            @test body == text
            @test count(line -> startswith(lowercase(line), "content-length:"), split(head, "\r\n")) == 1
            @test occursin(Regex("content-length: *$(ncodeunits(text))(\r\n|\$)", "i"), head)
            @test !occursin(r"transfer-encoding"i, head)
            @test occursin(r"x-kind: *text"i, head)
        end
    finally
        close(server)
    end
end
