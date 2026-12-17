module ServiceExample

using HTMXObjects
import JSON
import Random
import HTTP

"An ordered stream owned by exactly one process."
mutable struct OrderedStream
    lock::ReentrantLock
    values::Vector{Float64}
end
OrderedStream() = OrderedStream(ReentrantLock(), Float64[])

# How many `appends` markers the reader's event subscriber has seen; it counts
# each one before the reader's feeds get it (see server.jl).
const APPENDS_SEEN = Threads.Atomic{Int}(0)
const REFRESHES = Threads.Atomic{Int}(0)

# A test gate: mark `marker` in `gate_dir`, then wait for its `release` file.
function hold_gate(gate_dir, marker)
    isempty(gate_dir) && error("holding needs gate_dir")
    write(joinpath(gate_dir, marker), string(getpid()))
    timedwait(() -> isfile(joinpath(gate_dir, "release")), 30; pollint=0.02) === :ok ||
        error("gate was not released")
    nothing
end

@htmx struct Application
    own_stream::Bool
    gate_dir::String
    @state stream = own_stream ? OrderedStream() : nothing
    @state identity = Random.randstring(24)
    cached_identity = Random.randstring(24)
    @param scale::Float64 = 2.0
    calibration(value::Float64) = value * 1.5

    @fresh @get status() = JSONResponse((; pid=getpid(), identity, cached_identity))
    @fresh @get notices() = JSONResponse((; markers=APPENDS_SEEN[], refreshes=REFRESHES[]))
    @fresh @get overlap(; x::Float64=2) = JSONResponse((; value=calibration(x)))
    @post append(; sequence::Int, value::Float64) = lock(stream.lock) do
        sequence == length(stream.values) + 1 ||
            throw(CallerFault(409, "Expected sequence $(length(stream.values) + 1)"))
        push!(stream.values, value)
        # Wake whoever follows the stream. The reader owns this channel, so the
        # writer queues the marker for it; `whole` delivers it itself.
        publish_event!(:appends, "stream:$sequence")
        JSONResponse((; sequence, value))
    end
    @fresh @get assess() = lock(stream.lock) do
        JSONResponse((; sequence=length(stream.values), total=sum(stream.values)))
    end
    @fresh @get forecast() = begin
        response = dispatch(:GET, "/assess"; headers=["Accept" => "application/json"])
        response.status == 200 || return response
        assessment = JSON.parse(String(response.body))
        JSONResponse((; sequence=assessment["sequence"],
                        forecast=calibration(Float64(assessment["total"])) * scale,
                        actor=HTTP.header(__req__, "X-Actor", "")))
    end
    @fresh @get held() = begin
        hold_gate(gate_dir, "entered")
        JSONResponse((; pid=getpid(), identity))
    end
    # Streams the reader serves itself: forecast progress as events, a socket
    # answering each sent value calibrated, and a note whose body may stream.
    @sse progress(; steps::Int=3, hold::Bool=false) = begin
        for step in 1:steps
            HTTP.WebSockets.send(__sse__, "step $step of $steps")
            step == 1 && hold && hold_gate(gate_dir, "streaming")
        end
        "done"
    end
    # "ready" once the feed is open, then the `appends` channel's markers, each
    # with the subscriber's count at the time it went out. It waits at most a
    # second at a time, so a drain ends it.
    @sse appended(; count::Int=1) = begin
        feed = event_feed(:appends)
        try
            HTTP.WebSockets.send(__sse__, "ready")
            sent = 0
            while sent < count && isopen(__sse__)
                batch = take_events!(feed; timeout=1)
                batch === nothing && break
                for marker in batch
                    HTTP.WebSockets.send(__sse__, "$marker after $(APPENDS_SEEN[])")
                    sent += 1
                end
            end
        finally
            close(feed)
        end
        "done"
    end
    @ws calibrated() = for message in __ws__
        HTTP.WebSockets.send(__ws__, string(calibration(parse(Float64, String(message)))))
    end
    @post note(; text::String="", hold::Bool=false) = begin
        hold && hold_gate(gate_dir, "noting")
        JSONResponse((; bytes=ncodeunits(text), pid=getpid(),
                        forwarded_for=HTTP.header(__req__, "X-Forwarded-For", "")))
    end
    @post compile_only(; value::Int) = error("compile-only body must never execute")
    @get omitted() = "not extracted"
end

function plan(; colocated=false)
    slices = if colocated
        [ServiceSlice(:whole; routes=[:status, :overlap, :append, :forecast, :held, :progress,
                :appended, :calibrated, :note],
            internal=[:assess], compile=[:forecast, :assess, :compile_only], owns=[:stream, :appends])]
    else
        [ServiceSlice(:writer; routes=[:status, :overlap, :append, :notices], internal=[:assess],
             owns=[:stream], subscribes=[:appends]),
         ServiceSlice(:reader; routes=[:status, :overlap, :forecast, :held, :progress,
                 :appended, :calibrated, :note],
             forwards=[:assess => :writer], compile=[:forecast, :assess, :compile_only],
             owns=[:appends])]
    end
    # `appends` is an event channel: its owner serves the stream that relays it.
    service_plan(Application, slices;
        resources=[:stream => [:append, :assess], :appends => [:appended]])
end

function runtime(name; writer_url="", reader_url="", token, gate_dir="")
    selected = plan(; colocated=name === :whole)
    app = Application(service_owns(selected, name, :stream), gate_dir)
    provider = RootProvider(; scope=:job, key=req -> "example",
                            retention=RootRetention(; max_entries=1))
    policy = next -> req -> begin
        # The runtime has already authenticated this reserved peer request.
        # A batch can combine many writes and has no individual browser actor.
        HTTP.URI(req.target).path == "/__htmxobjects/services/events" && return next(req)
        HTTP.header(req, "X-Actor", "") == "demo" || return HTTP.Response(401)
        next(req)
    end
    endpoints = Dict{Symbol,String}()
    isempty(writer_url) || (endpoints[:writer] = writer_url)
    isempty(reader_url) || (endpoints[:reader] = reader_url)
    ServiceRuntime(selected, name, app; endpoints, token,
        contract="ordered-stream/v1", root_provider=provider, middleware=[policy],
        identity_headers=["X-Actor", "X-Request-ID"], request_timeout=300)
end

end
