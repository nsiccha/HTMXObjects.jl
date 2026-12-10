using TestItemRunner

@testmodule DispatchStreamFixtures begin
using HTMXObjects, HTTP
export StreamApp, current_response, source, response, pull!, finish!, drain, seen_audiences

const current_response = Ref{Any}()
@htmx struct StreamApp
    @fresh @direct @get dispatch_stream() = current_response[]
end

mutable struct ProbeIO{R,C} <: IO
    read_cb::R
    close_cb::C
end
Base.bytesavailable(::ProbeIO) = typemax(Int)
Base.readbytes!(io::ProbeIO, dst::Vector{UInt8}, n::Integer=length(dst)) = io.read_cb(dst)
Base.close(io::ProbeIO) = io.close_cb()

const seen_audiences = Symbol[]
function source(chunks; fail_read=nothing, fail_close=nothing, render=false)
    chunks = [Vector{UInt8}(c) for c in chunks]
    calls, closes, cursor, offset = Ref(0), Ref(0), Ref(1), Ref(1)
    sizes = Int[]
    read_cb = dst -> begin
        calls[] += 1
        push!(sizes, length(dst))
        push!(seen_audiences, HTMXObjects._ambient_audience())
        fail_read === nothing || throw(fail_read)
        if render && calls[] == 1
            push!(chunks, Vector{UInt8}(codeunits(repr("text/html",
                private("SECRET"; public="PUBLIC")))))
        end
        cursor[] > length(chunks) && return 0
        chunk = chunks[cursor[]]
        n = min(length(dst), length(chunk) - offset[] + 1)
        copyto!(dst, 1, chunk, offset[], n)
        offset[] += n
        if offset[] > length(chunk)
            cursor[] += 1
            offset[] = 1
        end
        n
    end
    close_cb = () -> begin
        closes[] += 1
        push!(seen_audiences, HTMXObjects._ambient_audience())
        fail_close === nothing || throw(fail_close)
        nothing
    end
    body = isdefined(HTTP, :CallbackBody) ? HTTP.CallbackBody(read_cb, close_cb) : ProbeIO(read_cb, close_cb)
    (; body, calls, closes, sizes)
end

function response(probe; audience=nothing)
    current_response[] = HTTP.Response(206, ["Content-Type" => "application/octet-stream",
        "X-Stream" => "kept", "Set-Cookie" => "a=1", "Set-Cookie" => "b=2"]; body=probe.body)
    dispatch(:GET, "/dispatch_stream"; audience)
end
pull!(body::IO, dst) = readbytes!(body, dst, length(dst); all=false)
finish!(body::IO) = close(body)
@static if isdefined(HTTP, :AbstractBody)
    pull!(body::HTTP.AbstractBody, dst) = HTTP.body_read!(body, dst)
    finish!(body::HTTP.AbstractBody) = HTTP.body_close!(body)
end
function drain(body, size=7)
    output = UInt8[]
    dst = zeros(UInt8, size)
    while true
        n = pull!(body, dst)
        n == 0 && break
        append!(output, view(dst, 1:n))
    end
    output
end
end

@testitem "dispatch streams lazily and preserves response metadata" setup=[DispatchStreamFixtures] tags=[:unit] begin
    using HTMXObjects, HTTP
    route!(StreamApp())
    probe = source([b"frame"])
    answer = response(probe)
    original = current_response[]
    @test answer !== original
    @test answer.body !== original.body
    @test probe.calls[] == probe.closes[] == 0
    @test answer.status == 206
    @test collect(answer.headers) == collect(original.headers)
    @test answer.headers !== original.headers
    if isdefined(HTTP, :CallbackBody)
        @test answer.body isa HTTP.CallbackBody
        original.reason = "partial fixture"
        original.request_url = "http://example.test/stream"
        original.redirect_count = 2
        original.previous = HTTP.Response(301)
        original.content_length = 5
        original.proto_minor = 0
        original.close = true
        HTTP.setheader(original.trailers, "X-Trailer" => "retained")
    end
    # A second dispatch must not mutate the retained raw response either.
    answer = dispatch(:GET, "/dispatch_stream")
    for field in fieldnames(typeof(original))
        field === :body && continue
        expected, actual = getfield(original, field), getfield(answer, field)
        @test actual == expected
        field in (:headers, :trailers) && @test actual !== expected
    end
    dst = fill(0xaa, 16)
    @test pull!(answer.body, dst) == 5
    @test dst[1:5] == b"frame"
    @test probe.calls[] == 1 # no read-ahead for a safe frame
    finish!(answer.body)
    finish!(answer.body)
    @test probe.closes[] == 1
    @test pull!(answer.body, dst) == 0
    @test probe.calls[] == 1

    unopened = source([b"unused"])
    body = response(unopened).body
    @test pull!(body, UInt8[]) == 0
    finish!(body)
    @test unopened.calls[] == 0
    @test unopened.closes[] == 1
end

@testitem "public streams reject private markers at every chunk boundary" setup=[DispatchStreamFixtures] tags=[:unit] begin
    using HTMXObjects
    route!(StreamApp())
    marker = Vector{UInt8}(codeunits("<!--htmxo-private-->"))
    for split in 1:length(marker)-1, readsize in (1, 4, 64)
        probe = source([b"safe|", marker[1:split], [marker[split+1:end]; b"SECRET"]])
        body = response(probe).body
        output = UInt8[]
        dst = fill(0xaa, readsize)
        err = try
            while true
                fill!(dst, 0xaa)
                n = pull!(body, dst)
                n == 0 && break
                append!(output, view(dst, 1:n))
            end
            nothing
        catch e
            e
        end
        @test err isa PrivateContentEscaped
        @test occursin("GET /dispatch_stream", sprint(showerror, err))
        @test output == b"safe|"
        @test dst == fill(0xaa, readsize) # rejection never writes unchecked bytes
        @test probe.closes[] == 1
        finish!(body)
        @test probe.closes[] == 1
        @test pull!(body, dst) == 0
        @test maximum(probe.sizes) <= readsize
    end
    # A marker entirely within a binary chunk must also be rejected.
    probe = source([[0xff, 0x00]; marker; b"SECRET"] |> x -> [x])
    @test_throws PrivateContentEscaped drain(response(probe).body, 64)
    @test probe.closes[] == 1
end

@testitem "stream checking preserves binary data and incomplete marker prefixes" setup=[DispatchStreamFixtures] tags=[:unit] begin
    using HTMXObjects
    route!(StreamApp())
    marker = Vector{UInt8}(codeunits("<!--htmxo-private-->"))
    for prefix in 0:length(marker)-1, readsize in (1, 5, 64)
        data = [UInt8[0x00, 0xff, 0x80]; b"<<!--htmxo-priX"; marker[1:prefix]]
        probe = source([UInt8[b] for b in data])
        body = response(probe).body
        @test drain(body, readsize) == data
        @test probe.closes[] == 1
        finish!(body)
        @test probe.closes[] == 1
    end
    # Bounded demand even when the producer has far more data available.
    probe = source([fill(UInt8('x'), 1024 * 1024)])
    body = response(probe).body
    dst = zeros(UInt8, 3)
    for _ in 1:1000
        @test pull!(body, dst) == 3
    end
    @test probe.calls[] == 1000
    @test maximum(probe.sizes) == 3
    finish!(body)
end

@testitem "deferred stream reads and closes keep the dispatch audience" setup=[DispatchStreamFixtures] tags=[:unit] begin
    using HTMXObjects
    route!(StreamApp())
    for chosen in (:public, :private), explicit in (false, true)
        empty!(seen_audiences)
        probe = source([]; render=true)
        answer = with_audience(chosen) do
            response(probe; audience=explicit ? chosen : nothing)
        end
        @test isempty(seen_audiences)
        other = chosen === :public ? :private : :public
        data = with_audience(other) do
            fetch(Threads.@spawn drain(answer.body))
        end
        @test all(==(chosen), seen_audiences)
        @test !isempty(seen_audiences)
        @test probe.closes[] == 1
        if chosen === :public
            @test occursin("PUBLIC", String(copy(data)))
            @test !occursin("SECRET", String(copy(data)))
        else
            @test occursin("SECRET", String(copy(data)))
            @test occursin("<!--htmxo-private-->", String(copy(data)))
        end
    end
end

@testitem "stream errors release their source and retain failure context" setup=[DispatchStreamFixtures] tags=[:unit] begin
    using HTMXObjects
    route!(StreamApp())
    failure = ErrorException("source read failed")
    for close_failure in (nothing, ErrorException("source close failed"))
        probe = source([]; fail_read=failure, fail_close=close_failure)
        body = response(probe).body
        err = try pull!(body, zeros(UInt8, 16)); nothing catch e; e end
        if close_failure === nothing
            @test err === failure
        else
            @test err isa CompositeException
            @test err.exceptions == [failure, close_failure]
        end
        @test probe.closes[] == 1
        finish!(body)
        @test probe.closes[] == 1
        @test pull!(body, zeros(UInt8, 16)) == 0
    end
    probe = source([]; fail_close=failure)
    body = response(probe).body
    @test_throws ErrorException pull!(body, zeros(UInt8, 4))
    finish!(body)
    @test probe.closes[] == 1
end

@testitem "HTTP 1 IO streams support ordinary Julia reads" setup=[DispatchStreamFixtures] tags=[:unit] begin
    using HTMXObjects, HTTP
    if !isdefined(HTTP, :CallbackBody)
        route!(StreamApp())
        current_response[] = HTTP.Response(200; body=IOBuffer("abc<!--htmxo-pri"))
        body = dispatch(:GET, "/dispatch_stream").body
        @test !eof(body)
        @test read(body, UInt8) == UInt8('a')
        @test read(body, 2) == b"bc"
        @test read(body, String) == "<!--htmxo-pri"
        @test eof(body)
        @test !isopen(body)
        @test_throws EOFError read(body, UInt8)
        close(body)
    end
end
