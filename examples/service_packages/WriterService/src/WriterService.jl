"""
The writer service: it alone owns the ordered stream, appends to it and serves
its totals to peers.
"""
module WriterService

using HTMXObjects
using PrecompileTools: @compile_workload
using SharedCore: STREAM

"An ordered stream owned by exactly one process."
struct OrderedStream
    lock::ReentrantLock
    values::Vector{Float64}
end
OrderedStream() = OrderedStream(ReentrantLock(), Float64[])

@htmx struct Writer
    @state stream = OrderedStream()
    @fresh @get status() = JSONResponse((; service="writer", pid=getpid()))
    @post append(; sequence::Int, value::Float64) = lock(stream.lock) do
        sequence == length(stream.values) + 1 ||
            throw(CallerFault(409, "Expected sequence $(length(stream.values) + 1)"))
        push!(stream.values, value)
        JSONResponse((; sequence, value))
    end
    @fresh @get assess() = lock(stream.lock) do
        JSONResponse((; sequence=length(stream.values), total=sum(stream.values; init=0.0)))
    end
end

"This service's interface: written to a file at deploy time, composed by every peer."
manifest() = service_manifest(Writer; name=:writer, routes=[:status, :append],
    internal=[:assess], owns=[STREAM], resources=[STREAM => [:append, :assess]])

# Compiles every route's handler and argument parser; no route body runs.
@compile_workload precompile_service(Writer, manifest())

end
