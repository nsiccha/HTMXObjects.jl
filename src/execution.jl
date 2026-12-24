"""
    ResourceEnvelope(; input_bytes, input_lines, syntax_nodes, wall_seconds,
                       memory_bytes, tasks, stdout_bytes=65536, stderr_bytes=65536)

Limits for one operation. An omitted input or host limit is unrestricted.
Diagnostics always have byte limits. An executor must explicitly support each
requested wall-time, memory and task limit before it can accept the call.
"""
struct ResourceEnvelope
    input_bytes::Union{Nothing,Int}
    input_lines::Union{Nothing,Int}
    syntax_nodes::Union{Nothing,Int}
    wall_seconds::Union{Nothing,Float64}
    memory_bytes::Union{Nothing,Int}
    tasks::Union{Nothing,Int}
    stdout_bytes::Int
    stderr_bytes::Int

    function ResourceEnvelope(; input_bytes=nothing, input_lines=nothing, syntax_nodes=nothing,
            wall_seconds=nothing, memory_bytes=nothing, tasks=nothing,
            stdout_bytes::Integer=65536, stderr_bytes::Integer=65536)
        for (name, limit) in pairs((; input_bytes, input_lines, syntax_nodes, memory_bytes, tasks))
            isnothing(limit) || (limit isa Integer && 0 <= limit <= typemax(Int)) ||
                throw(ArgumentError("$name must be a nonnegative integer or nothing"))
        end
        for (name, limit) in pairs((; stdout_bytes, stderr_bytes))
            0 <= limit < typemax(Int) || throw(ArgumentError("$name is outside the supported byte range"))
        end
        wall = isnothing(wall_seconds) ? nothing : Float64(wall_seconds)
        isnothing(wall) || (isfinite(wall) && wall > 0) ||
            throw(ArgumentError("wall_seconds must be finite and positive"))
        new(input_bytes, input_lines, syntax_nodes, wall, memory_bytes, tasks, stdout_bytes, stderr_bytes)
    end
end

"""
    CapabilityPolicy(authorize; availability=context -> :available)

An operation's permission and readiness checks. `authorize(context)::Bool`
uses context supplied by the application. `availability(context)` reports
`:available`, `:saturated` or `:unavailable` for an authorized caller.
"""
struct CapabilityPolicy{A,R}
    authorize::A
    availability::R
end
CapabilityPolicy(authorize; availability=Returns(:available)) = CapabilityPolicy(authorize, availability)

const _EXECUTION_STATUSES = (:ok, :refused, :saturated, :unavailable, :timeout,
                             :output_limit, :failed, :signaled)
const _EXECUTION_HOST_LIMITS = (:wall_seconds, :memory_bytes, :tasks)

"""
    ExecutionResult(status=:ok; value=nothing, exit_code=nothing, signal=nothing, usage=(;), stdout="", stderr="")

An adapter's outcome. A signal or nonzero exit classifies an otherwise successful
outcome as `:signaled` or `:failed`. An explicit cause such as `:timeout` takes
precedence. Only success carries a value. After [`execute`](@ref), `stdout` and
`stderr` hold bounded, valid display text (invalid characters become `?`).
`stdout_raw` and `stderr_raw` hold owned byte vectors of the same diagnostics,
bounded by the envelope before text repair; a byte limit may split a character.
Validate these bytes when an application requires a particular encoding.
`stdout_truncated` and `stderr_truncated` identify overflow, and `elapsed` is
the elapsed time in seconds.
"""
struct ExecutionResult{T,U}
    status::Symbol
    value::T
    exit_code::Union{Int,Nothing}
    signal::Union{Int,Nothing}
    usage::U
    stdout::String
    stderr::String
    stdout_truncated::Bool
    stderr_truncated::Bool
    elapsed::Float64
    stdout_raw::Vector{UInt8}
    stderr_raw::Vector{UInt8}
end

# Preserve the original positional constructors. Adapter text supplies its own
# raw bytes, including invalid UTF-8; execute combines these with stream output.
function ExecutionResult(status, value, exit_code, signal, usage, stdout, stderr,
        stdout_truncated, stderr_truncated, elapsed)
    ExecutionResult(status, value, exit_code, signal, usage, stdout, stderr,
        stdout_truncated, stderr_truncated, elapsed,
        Vector{UInt8}(codeunits(stdout)), Vector{UInt8}(codeunits(stderr)))
end

function ExecutionResult{T,U}(status, value, exit_code, signal, usage, stdout, stderr,
        stdout_truncated, stderr_truncated, elapsed) where {T,U}
    ExecutionResult{T,U}(status, value, exit_code, signal, usage, stdout, stderr,
        stdout_truncated, stderr_truncated, elapsed,
        Vector{UInt8}(codeunits(stdout)), Vector{UInt8}(codeunits(stderr)))
end

function ExecutionResult(status::Symbol=:ok; value=nothing, exit_code::Union{Int,Nothing}=nothing,
        signal::Union{Int,Nothing}=nothing, usage::NamedTuple=(;), stdout::String="", stderr::String="")
    status in _EXECUTION_STATUSES || throw(ArgumentError("unknown execution status $status"))
    if status === :ok
        if !iszero(something(signal, 0))
            status = :signaled
        elseif !iszero(something(exit_code, 0))
            status = :failed
        end
    end
    ExecutionResult(status, status === :ok ? value : nothing, exit_code, signal, usage, stdout, stderr, false, false, 0.0)
end

_execution_measure(input, dimension) = nothing
_execution_measure(source::AbstractString, ::Val{:input_bytes}) = sizeof(source)
_execution_measure(source::AbstractString, ::Val{:input_lines}) = count(==('\n'), source) + 1

"""
    Executor(adapter; concurrency=1, hard_limits=(), measure=...)

A process-local, shareable admission limit and adapter. Pass the same executor
as a fixed field to mounts that share capacity. Additional calls return
`:saturated` immediately. Use `@queued` for work that should wait its turn.

`adapter(input, envelope, stdout, stderr)` writes diagnostics to the supplied
bounded streams and returns an [`ExecutionResult`](@ref). The adapter owns its
process and any cleanup. Advertise only the `hard_limits` it enforces during
execution (`:wall_seconds`, `:memory_bytes`, `:tasks`). The default fits an
in-process callback. A host that shares capacity across processes enforces its
own admission as well.

`measure(input, Val(dimension))` returns a nonnegative integer or `nothing`
when unsupported. Only requested dimensions are measured, bytes before lines
before syntax nodes. By default text supplies its byte and line counts. Supply
an application measurement for other inputs or a syntax budget.
"""
struct Executor{A,M}
    adapter::A
    measure::M
    hard_limits::Tuple
    concurrency::Int
    lock::ReentrantLock
    running::Base.RefValue{Int}
end

function Executor(adapter; concurrency::Int=1, hard_limits=(), measure=_execution_measure)
    concurrency > 0 || throw(ArgumentError("concurrency must be positive"))
    limits = Tuple(hard_limits)
    all(in(_EXECUTION_HOST_LIMITS), limits) || throw(ArgumentError("unknown hard limit in $limits"))
    Executor(adapter, measure, limits, concurrency, ReentrantLock(), Ref(0))
end

function _execution_admission(executor, capability, envelope, context, reserve)
    capability.authorize(context)::Bool || return :refused
    ready = capability.availability(context)
    ready in (:available, :saturated, :unavailable) ||
        throw(ArgumentError("unknown execution availability $(repr(ready))"))
    ready === :available || return ready
    for name in _EXECUTION_HOST_LIMITS
        !isnothing(getproperty(envelope, name)) && !(name in executor.hard_limits) && return :unavailable
    end
    lock(executor.lock) do
        executor.running[] < executor.concurrency || return :saturated
        reserve && (executor.running[] += 1)
        :available
    end
end

"""
    execution_availability(executor; capability, context, envelope=ResourceEnvelope())

Read the current access, adapter support and capacity for a mounted operation
without executing it. A subsequent call to [`execute`](@ref) checks again and
reserves its slot atomically.
"""
function execution_availability(executor::Executor; capability::CapabilityPolicy, context,
        envelope::ResourceEnvelope=ResourceEnvelope())
    _execution_admission(executor, capability, envelope, context, false)
end

function _execution_input_status(executor, input, envelope)
    for dimension in (:input_bytes, :input_lines, :syntax_nodes)
        limit = getproperty(envelope, dimension)
        isnothing(limit) && continue
        measured = executor.measure(input, Val(dimension))
        isnothing(measured) && return (:unavailable, "No input measurement for $dimension")
        measured isa Integer && measured >= 0 ||
            throw(ArgumentError("invalid measurement for $dimension: $(repr(measured))"))
        measured <= limit || return (:refused, "Input exceeds $dimension limit ($limit)")
    end
    (:available, "")
end

# Keep complete text characters within the byte budget, even if a stream filled
# partway through a multibyte sequence. The extra byte detects overflow.
_diagnostic_buffer(limit) = IOBuffer(UInt8[]; write=true, maxsize=limit + 1)

function _execution_text(buffer, suffix, limit)
    # A child process may have closed the supplied write side after draining
    # its pipe. Take ownership of those bytes before appending adapter text.
    bytes = take!(buffer)
    if !isempty(suffix) && length(bytes) <= limit
        combined = IOBuffer(bytes; write=true, append=true, maxsize=limit + 1)
        write(combined, suffix)
        bytes = take!(combined)
    end
    overflow = length(bytes) > limit
    # Copy the exact bounded prefix before String takes ownership of bytes.
    # Keep the lookahead byte for the existing complete-character display.
    raw = bytes[1:min(length(bytes), limit)]
    text = String(bytes)
    isvalid(text) && !overflow && return (text, raw, false)
    output = IOBuffer()
    for char in text
        char = isvalid(char) ? char : '?'
        position(output) + ncodeunits(char) <= limit || break
        print(output, char)
    end
    (String(take!(output)), raw, overflow)
end

"""
    execute(executor, input; capability, context, envelope=ResourceEnvelope())

Check permission, capacity and input limits on the actual call, then run the
adapter. Diagnostic overflow returns `:output_limit` and discards the value.
Measurement and adapter exceptions return `:failed` with bounded diagnostics. Interrupts
propagate. The slot is released for every outcome.
"""
function execute(executor::Executor, input; capability::CapabilityPolicy, context,
        envelope::ResourceEnvelope=ResourceEnvelope())
    ready = _execution_admission(executor, capability, envelope, context, true)
    ready === :available || return ExecutionResult(ready)
    try
        start = time_ns()
        output = _diagnostic_buffer(envelope.stdout_bytes)
        errors = _diagnostic_buffer(envelope.stderr_bytes)
        result = try
            status, message = _execution_input_status(executor, input, envelope)
            if status === :available
                executor.adapter(input, envelope, output, errors)
            else
                print(errors, message)
                ExecutionResult(status)
            end
        catch e
            e isa InterruptException && rethrow()
            diagnostic = _diagnostic_buffer(envelope.stderr_bytes)
            showerror(diagnostic, e)
            ExecutionResult(:failed; stderr=String(take!(diagnostic)))
        end
        result isa ExecutionResult || throw(ArgumentError("execution adapter must return ExecutionResult"))
        stdout, stdout_raw, clipped_out = _execution_text(output, result.stdout_raw, envelope.stdout_bytes)
        stderr, stderr_raw, clipped_err = _execution_text(errors, result.stderr_raw, envelope.stderr_bytes)
        elapsed = (time_ns() - start) / 1e9
        status = result.status
        stdout_truncated = result.stdout_truncated || clipped_out
        stderr_truncated = result.stderr_truncated || clipped_err
        if status === :ok
            if stdout_truncated || stderr_truncated
                status = :output_limit
            elseif !isnothing(envelope.wall_seconds) && elapsed > envelope.wall_seconds
                status = :timeout
            end
        end
        ExecutionResult(status, status === :ok ? result.value : nothing, result.exit_code,
            result.signal, result.usage, stdout, stderr, stdout_truncated, stderr_truncated,
            elapsed, stdout_raw, stderr_raw)
    finally
        lock(executor.lock) do
            executor.running[] -= 1
        end
    end
end

"""
    BoundedCommand(cmd, input; response_bytes, success_codes=(0,))

One run of a trusted command for [`command_executor`](@ref). The child reads
`input` on its standard input. At most `response_bytes` of its standard output
are kept; they are the value of a successful [`ExecutionResult`](@ref).
`success_codes` lists the exit codes that count as success, for example
`(0, 1)` for a compiler that exits with 1 after reporting diagnostics.

Take the command and its arguments from application configuration, never from
a request. `input` remains the caller's: it is read and not changed.
"""
struct BoundedCommand
    cmd::Cmd
    input::Vector{UInt8}
    response_bytes::Int
    success_codes::Tuple{Vararg{Int}}

    function BoundedCommand(cmd::Cmd, input::Vector{UInt8}; response_bytes::Integer, success_codes=(0,))
        0 <= response_bytes <= typemax(Int) ||
            throw(ArgumentError("response_bytes is outside the supported byte range"))
        codes = Tuple(Int(code) for code in success_codes)
        isempty(codes) && throw(ArgumentError("success_codes must name at least one exit code"))
        new(cmd, input, response_bytes, codes)
    end
end

# The input can be megabytes of application data; show its size instead.
Base.show(io::IO, command::BoundedCommand) = print(io, "BoundedCommand(", command.cmd, ", ",
    length(command.input), " input bytes; response_bytes=", command.response_bytes,
    ", success_codes=", command.success_codes, ")")

_execution_measure(command::BoundedCommand, ::Val{:input_bytes}) = length(command.input)

# Seconds between asking a child to stop and forcing it, and the time its
# streams then have to end.
const _COMMAND_STOP_SECONDS = 1.0

# A child may exit, or close its input, before reading all of it. Its exit
# status then describes the outcome.
function _feed_command(input::Pipe, bytes)
    try
        isempty(bytes) || write(input, bytes)
    catch e
        e isa Base.IOError || rethrow()
    finally
        close(input.in)
    end
    nothing
end

# Keep the first `limit` bytes of a child's stream and read the rest, so the
# child never blocks on a full pipe. Returns the number of bytes read.
function _drain_command_stream(stream::Pipe, kept, limit)
    chunk = Vector{UInt8}(undef, 8192)
    total = 0
    while (n = readbytes!(stream, chunk)) > 0
        keep = min(n, max(limit - total, 0))
        keep > 0 && write(kept, view(chunk, 1:keep))
        total += n
    end
    total
end

# A worker's failure is reported where its result is fetched.
function _settle_command_worker(task::Task)
    try
        wait(task)
    catch e
        e isa TaskFailedException || rethrow()
    end
    nothing
end

# Ask the child to stop, force it after `seconds`, and wait until it has ended.
# A launcher has the interval between the two signals to remove what it started.
# The programs a group's leader started get the same two signals, also when the
# leader ends before them.
function _stop_command(process; seconds=_COMMAND_STOP_SECONDS)
    group = _command_group(process)
    process_running(process) || return nothing
    send(signal) = (kill(process, signal); _signal_group(group, signal))
    send(Base.SIGTERM)
    force = Timer(_ -> send(Base.SIGKILL), seconds)
    try
        wait(process)
        isnothing(group) || timedwait(() -> !_signal_group(group, 0), seconds; pollint=0.05)
    finally
        close(force)
        _signal_group(group, Base.SIGKILL)
    end
    nothing
end

# A command built with `detach=true` leads a process group of its own (not on
# Windows), named by its process id; `nothing` for any other, or one that ended.
function _command_group(process)
    (Sys.iswindows() || iszero(process.cmd.flags & Base.UV_PROCESS_DETACHED)) && return nothing
    try
        Int(getpid(process))
    catch e
        e isa Base.IOError || rethrow()
        nothing
    end
end

# Whether a program of the group was there to receive `signal` (0 only asks).
_signal_group(::Nothing, signal) = false
_signal_group(group::Int, signal) = iszero(ccall(:kill, Cint, (Cint, Cint), -group, signal))

# An ended process's exit code as a shell reports it: 128 plus the signal for one
# a signal killed. Julia puts that signal in a field of its own and leaves
# `exitcode` at 0, so `exitcode` alone reads a killed process as a success.
_process_exit_code(process) = iszero(process.termsignal) ? Int(process.exitcode) :
    128 + Int(process.termsignal)

# Run `command` to its end: the ended process, and all it wrote to its output
# and to its error stream.
#
# `run(pipeline(command; stdout=IOBuffer()))` can lose the output on Julia 1.10.
# There it returns once the program has ended, and the task that copies the
# output into the buffer may not have run yet, so the buffer of a program that
# succeeded is empty. A pipe read to its end has no such gap.
function _command_output(command; stdin=devnull)
    output, errors = Pipe(), Pipe()
    try
        process = run(pipeline(ignorestatus(command); stdin, stdout=output, stderr=errors); wait=false)
        # The parent's copies of the program's pipe ends would keep its streams open.
        close(output.in)
        close(errors.in)
        # Both at once: a program whose error stream is full would wait forever.
        reported = @async read(errors, String)
        written = read(output, String)
        wait(process)
        (; process, output=written, errors=fetch(reported))
    finally
        close(output)
        close(errors)
    end
end

_run_command(input, envelope, output, diagnostics) =
    throw(ArgumentError("command_executor runs BoundedCommand inputs, got $(typeof(input))"))

function _run_command(command::BoundedCommand, envelope::ResourceEnvelope, output, diagnostics)
    pipes = (Pipe(), Pipe(), Pipe())
    try
        input, response, errors = pipes
        process = run(pipeline(ignorestatus(command.cmd); stdin=input, stdout=response, stderr=errors);
            wait=false)
        _supervise_command(process, command, envelope, input, response, errors, output, diagnostics)
    finally
        foreach(close, pipes)
    end
end

function _supervise_command(process, command, envelope, input, response, errors, output, diagnostics)
    kept, done = IOBuffer(), Base.Event()
    workers = Task[]
    deadline = nothing
    timed_out = false
    try
        feeder = Threads.@spawn _feed_command(input, command.input)
        reader = Threads.@spawn _drain_command_stream(response, kept, command.response_bytes)
        error_reader = Threads.@spawn _drain_command_stream(errors, diagnostics, envelope.stderr_bytes + 1)
        finished = Threads.@spawn begin
            wait(process)
            _settle_command_worker(reader)
            _settle_command_worker(error_reader)
            notify(done)
        end
        append!(workers, (feeder, reader, error_reader, finished))
        # The parent's copies of the child's pipe ends would keep its streams open.
        close(input.out)
        close(response.in)
        close(errors.in)
        isnothing(envelope.wall_seconds) || (deadline = Timer(_ -> notify(done), envelope.wall_seconds))
        # The command is complete when the child has exited and both streams
        # have ended. Anything less at the deadline is a timeout.
        wait(done)
        timed_out = !(process_exited(process) && istaskdone(reader) && istaskdone(error_reader))
    finally
        isnothing(deadline) || close(deadline)
        _stop_command(process)
        close(input)
        # Output written before the child stopped is still read. A stream that
        # another process holds open is abandoned.
        abandon = Timer(_ -> (close(response); close(errors)), _COMMAND_STOP_SECONDS)
        try
            foreach(_settle_command_worker, workers)
        finally
            close(abandon)
        end
    end
    feeder, reader, error_reader = workers
    wait(feeder)
    written, reported = fetch(reader), fetch(error_reader)
    exit_code, signal = Int(process.exitcode), Int(process.termsignal)
    truncated = written > command.response_bytes
    status = timed_out ? :timeout : !iszero(signal) ? :signaled :
        !(exit_code in command.success_codes) ? :failed : truncated ? :output_limit : :ok
    bytes = take!(kept)
    # A response is returned only as a successful value. Otherwise it is diagnostic text.
    status === :ok || write(output, bytes)
    ExecutionResult(status, status === :ok ? bytes : nothing, iszero(signal) ? exit_code : nothing,
        iszero(signal) ? nothing : signal, (; stdout_bytes=written, stderr_bytes=reported), "", "",
        truncated, false, 0.0)
end

"""
    command_executor(; concurrency=1)

An [`Executor`](@ref) that runs each [`BoundedCommand`](@ref) as a child
process. Mounts that hold the same executor share its `concurrency` slots.

`execute` returns the kept standard output as raw bytes in `value` when the
exit code is one of the command's `success_codes`, with that code in
`exit_code`. Every other outcome has no value: `:failed` for another exit
code, `:signaled` with the terminating `signal`, `:output_limit` when the
response or standard error exceeded its byte limit, and `:timeout`.
Standard error, and the standard output of an unsuccessful child, are bounded
diagnostics: `stdout`/`stderr` are display text, `stdout_raw`/`stderr_raw` preserve
their bytes. Successful standard output lives only in `value`. `usage` holds
`stdout_bytes` and `stderr_bytes`, the bytes read from the child.

Both streams are read to their end while the child runs, so the child never
blocks on a full pipe and memory stays within the limits. The envelope's
`wall_seconds` is the one hard limit this executor enforces. A command is
complete when the child has exited and both streams have ended. At the
deadline, or when the calling task is interrupted, the child receives
`SIGTERM` and one second later `SIGKILL` (on Windows it is terminated at
once); a stream that another process still holds open is abandoned a second
after that.

Only the started process is signaled, unless the command was built with
`Cmd(cmd; detach=true)`: then it leads a process group (not on Windows), and the
programs it started get the same signals. The executor does not limit memory or
tasks and does not isolate the child, so an envelope that requests
`memory_bytes` or `tasks` is `:unavailable`. A sandbox or resource-limiting
launcher belongs in the command. The envelope's `input_bytes` limit applies to
the command's input.
"""
command_executor(; concurrency::Int=1) =
    Executor(_run_command; concurrency, hard_limits=(:wall_seconds,))

"""
    ApplicationWorkload(operation, args...; kwargs=(;), expected_status=:ok, check=Returns(true))

One representative call to an indexed graph property, with its expected status
and optional predicate on the result. Declare it as a fixed field or a scalar
property typed as `ApplicationWorkload` on the object that owns the operation.
The invoking tool supplies caller context.
"""
struct ApplicationWorkload{A,K,C}
    operation::Symbol
    args::A
    kwargs::K
    expected_status::Symbol
    check::C
    function ApplicationWorkload(operation::Symbol, args...; kwargs::NamedTuple=(;),
            expected_status::Symbol=:ok, check=Returns(true))
        expected_status in _EXECUTION_STATUSES || throw(ArgumentError("unknown workload status $expected_status"))
        haskey(kwargs, :context) && throw(ArgumentError("workload context is supplied by its caller"))
        new{typeof(args),typeof(kwargs),typeof(check)}(operation, args, kwargs, expected_status, check)
    end
end

"""
    application_workloads(object)

Read this mount's fixed workload values and scalar properties explicitly
typed as `ApplicationWorkload`. Discovery uses the existing declaration
descriptors and evaluates only the selected workload properties. Call on a
mounted child to read its examples.
"""
function application_workloads(object)
    workloads = Pair{Symbol,ApplicationWorkload}[]
    for property in _shared_property_descriptors(typeof(object))
        property.indexed && continue
        T = property.output.type
        declared = T isa Type && T <: ApplicationWorkload
        stored = property.fixed && getfield(object, property.name) isa ApplicationWorkload
        if declared || stored
            push!(workloads, property.name => getproperty(object, property.name))
        end
    end
    (; workloads...)
end

"""
    run_workload(object, workload; context)

Call the declared graph property on this object with the supplied caller
context. Return its result after checking status and predicate. A mismatch
throws so that build, canary and acceptance drivers observe a failure.
"""
function run_workload(object, workload::ApplicationWorkload; context)
    operation = getproperty(object, workload.operation)
    result = operation(workload.args...; workload.kwargs..., context)
    result isa ExecutionResult || throw(ArgumentError("workload $(workload.operation) must return ExecutionResult"))
    result.status === workload.expected_status || error(
        "Workload $(workload.operation) expected $(workload.expected_status), got $(result.status): $(result.stderr)")
    workload.check(result)::Bool || error("Workload $(workload.operation) failed its result check")
    result
end

# Fixed protocol values are server-owned configuration. Keep their graph edges
# in reflection while excluding them from generated forms and request binding.
function _execution_configuration(input)
    T = get(input, :type, nothing)
    T isa Type && T <: Union{Executor,CapabilityPolicy,ResourceEnvelope,ApplicationWorkload}
end
