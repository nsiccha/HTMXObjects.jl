using TestItemRunner

@testmodule ExecutionFixtures begin
    using HTMXObjects
    export CompileBench, make_bench, compile_sum, test_caller, policy

    # Only the small arithmetic grammar below reaches Julia's lowerer.
    function compile_sum(source, limits, output, diagnostics)
        expr = Meta.parse(source)
        if !Meta.isexpr(expr, :call, 3) || expr.args[1] !== :(+) ||
                !all(arg -> arg isa Int, expr.args[2:3])
            print(diagnostics, "expected two integer literals separated by +")
            return ExecutionResult(:failed)
        end
        code = Meta.lower(@__MODULE__, expr)
        print(output, "lowered")
        ExecutionResult(value=code.args[1], usage=(; syntax_nodes=4))
    end

    # The test route stands in for middleware that resolves a caller. The
    # workload takes the same trusted context through the non-HTTP operation.
    test_caller(req) = HTTP.header(req, "Authorization", "") == "Bearer fixture" ? :trusted : :public
    policy() = CapabilityPolicy(==(:trusted))
    @htmx struct CompileBench
        compiler::Executor
        permissions::CapabilityPolicy
        limits::ResourceEnvelope
        example::ApplicationWorkload
        refused::ApplicationWorkload = ApplicationWorkload(:compile_model, "2 + 3"; expected_status=:refused)
        unrelated = error("workload discovery computed an unrelated property")
        @fresh compile_model(source; context) = execute(compiler, source;
            capability=permissions, envelope=limits, context)
        @fresh availability(caller) = execution_availability(compiler; capability=permissions,
            envelope=limits, context=caller)
        @post compile(; source::String) = let result = compile_model(source; context=test_caller(__req__))
            HTTP.Response(result.status === :refused ? 403 : result.status === :ok ? 200 : 422,
                          string(result.status))
        end
    end
    make_bench() = CompileBench(Executor(compile_sum), policy(), ResourceEnvelope(input_bytes=64),
        ApplicationWorkload(:compile_model, "2 + 3"; check=result -> result.value isa Core.CodeInfo))
end

@testitem "a compile workload uses the same graph property as its route" setup=[ExecutionFixtures] tags=[:unit, :semantic] begin
    bench = make_bench()
    desc = application_descriptor(CompileBench)
    node(name) = only(n for n in desc.nodes if n.kind === :property && n.metadata.name === name).id
    dependencies = [edge.to for edge in desc.edges if edge.kind === :depends_on && edge.from == node(:compile_model)]
    @test all(name -> node(name) in dependencies, (:compiler, :permissions, :limits))
    @test application_workloads(bench) == (; example=bench.example, refused=bench.refused)
    route = only(semantic_descriptor(CompileBench).routes)
    @test isempty(intersect([p.name for p in route.params], [:compiler, :permissions, :limits]))
    for (caller, label) in ((:trusted, "available"), (:public, "refused"))
        page = semantic_app(bench; submit=entry -> string(entry.object.availability(caller)),
            submit_attrs=entry -> (; disabled=entry.object.availability(caller) !== :available))
        @test occursin(label, repr("text/html", page))
    end
    @test bench.availability(:trusted) === :available
    @test bench.availability(:public) === :refused
    workload = application_workloads(bench).example
    @test run_workload(bench, workload; context=:trusted).stdout == "lowered"
    @test bench.compile_model("2 + 3"; context=:public).status === :refused
    @test_throws ErrorException run_workload(bench, workload; context=:public)
    @test_throws ErrorException run_workload(bench,
        ApplicationWorkload(:compile_model, "2 + 3"; check=_ -> false); context=:trusted)
    @test run_workload(bench, ApplicationWorkload(:compile_model, "x"; expected_status=:failed);
                        context=:trusted).stderr == "expected two integer literals separated by +"
    @test run_workload(bench, application_workloads(bench).refused; context=:readonly).status === :refused

    route!(bench; prefix="/compile-contract", operation_policy=:blocking)
    headers = ["Content-Type" => "application/x-www-form-urlencoded"]
    url = "/compile-contract/compile"
    @test dispatch(:POST, url; headers, body="source=2%20%2B%203&context=trusted").status == 403
    allowed = [headers; "Authorization" => "Bearer fixture"]
    response = dispatch(:POST, url; headers=allowed, body="source=2%20%2B%203")
    @test (response.status, String(response.body)) == (200, "ok")
    @test dispatch(:POST, url; headers=allowed, body="source=x").status == 422
end

@testitem "execution admission enforces measurements and adapter guarantees" tags=[:unit] begin
    invoked = Ref(0)
    measured = Symbol[]
    function measure(input, ::Val{dimension}) where {dimension}
        push!(measured, dimension)
        dimension === :syntax_nodes ? 4 : dimension === :input_lines ? 1 : ncodeunits(input)
    end
    worker = Executor(; measure) do input, limits, output, diagnostic
        invoked[] += 1
        ExecutionResult(value=input)
    end
    capability = CapabilityPolicy(==(:trusted))
    call(limits) = execute(worker, "2 + 3"; context=:trusted, capability, envelope=limits)
    @test call(ResourceEnvelope(input_bytes=1, syntax_nodes=2)).status === :refused
    @test measured == [:input_bytes]
    empty!(measured)
    @test call(ResourceEnvelope(input_bytes=5, input_lines=1, syntax_nodes=3)).status === :refused
    @test measured == [:input_bytes, :input_lines, :syntax_nodes]
    @test all(limit -> call(limit).status === :unavailable,
              (ResourceEnvelope(wall_seconds=1), ResourceEnvelope(memory_bytes=1024), ResourceEnvelope(tasks=1)))
    @test invoked[] == 0
    @test call(ResourceEnvelope(syntax_nodes=4)).value == "2 + 3"
    @test invoked[] == 1
    @test execution_availability(worker; context=:public, capability) === :refused
    for state in (:unavailable, :saturated)
        cap = CapabilityPolicy(Returns(true); availability=Returns(state))
        @test execute(worker, ""; context=nothing, capability=cap).status === state
    end
    unlimited = Executor((args...) -> ExecutionResult())
    @test execute(unlimited, "x"; context=:trusted, capability, envelope=ResourceEnvelope(syntax_nodes=3)).status === :unavailable
    @test_throws ArgumentError Executor(identity; hard_limits=(:unknown,))
    @test_throws ArgumentError Executor(identity; concurrency=0)
    @test_throws ArgumentError ResourceEnvelope(wall_seconds=NaN)
    @test_throws ArgumentError ResourceEnvelope(stderr_bytes=-1)
    @test_throws ArgumentError ApplicationWorkload(:compile; kwargs=(; context=:trusted))
end

@testitem "execution results bound diagnostics and preserve adapter failure causes" tags=[:unit] begin
    cap = CapabilityPolicy(Returns(true))
    call(f; kw...) = execute(Executor(f), nothing; capability=cap, context=nothing, envelope=ResourceEnvelope(; kw...))
    written = Int[]
    limit = call(; stdout_bytes=3) do x, l, out, err
        push!(written, write(out, "αααα"))
        ExecutionResult(value="discard")
    end
    @test only(written) == 4
    @test (limit.status, limit.stdout, limit.value) == (:output_limit, "α", nothing)
    bytes = call(; stderr_bytes=2) do x, l, out, err
        write(err, UInt8[0xff, 0x41])
        ExecutionResult()
    end
    @test (bytes.stderr, bytes.stderr_truncated) == ("?A", false)
    @test bytes.stderr_raw == UInt8[0xff, 0x41]
    @test limit.stdout_raw == UInt8[0xce, 0xb1, 0xce]
    failed = call((args...) -> error("compile failed"); stderr_bytes=7)
    @test (failed.status, failed.stderr) == (:failed, "compile")
    @test failed.stderr_truncated && !failed.stdout_truncated
    @test limit.stdout_truncated && !limit.stderr_truncated
    for (reply, status) in ((ExecutionResult(exit_code=2), :failed),
                             (ExecutionResult(signal=15), :signaled),
                             (ExecutionResult(:timeout; signal=9), :timeout))
        result = call((args...) -> reply)
        @test (result.status, result.exit_code, result.signal) == (status, reply.exit_code, reply.signal)
    end
    @test_throws InterruptException call((args...) -> throw(InterruptException()))
    @test_throws ArgumentError call((args...) -> "invalid adapter result")
end

@testitem "execution diagnostics preserve owned bytes before display repair" tags=[:unit] begin
    cap = CapabilityPolicy(Returns(true))
    call(f; kw...) = execute(Executor(f), nothing; capability=cap, context=nothing,
        envelope=ResourceEnvelope(; kw...))
    # Existing keyword and positional constructors retain their raw suffixes.
    invalid = String(UInt8[0xff])
    keyword = ExecutionResult(stdout="α", stderr=invalid)
    positional = ExecutionResult(:ok, nothing, nothing, nothing, (;), "α", invalid, false, false, 0.0)
    typed = ExecutionResult{Nothing,NamedTuple{(),Tuple{}}}(
        :ok, nothing, nothing, nothing, (;), "α", invalid, false, false, 0)
    for reply in (keyword, positional, typed)
        @test reply.stdout_raw == codeunits("α")
        @test reply.stderr_raw == UInt8[0xff]
        result = call((args...) -> reply; stdout_bytes=2, stderr_bytes=1)
        @test (result.status, result.stdout, result.stderr) == (:ok, "α", "?")
        @test result.stdout_raw == reply.stdout_raw && result.stdout_raw !== reply.stdout_raw
        @test result.stderr_raw == reply.stderr_raw && result.stderr_raw !== reply.stderr_raw
        result.stderr_raw[1] = 0x41
        @test reply.stderr_raw == UInt8[0xff]
    end

    # Joining a stream prefix and returned suffix must precede validation.
    suffix = ExecutionResult(stdout=String(UInt8[0xb1]), stderr="?")
    joined = call(; stdout_bytes=2, stderr_bytes=2) do input, envelope, out, err
        write(out, UInt8[0xce])
        write(err, UInt8[0xff])
        suffix
    end
    @test (joined.status, joined.stdout, joined.stderr) == (:ok, "α", "??")
    @test joined.stdout_raw == codeunits("α")
    @test joined.stderr_raw == UInt8[0xff, 0x3f]
    @test !isvalid(String(copy(joined.stderr_raw)))
    suffix.stderr_raw[1] = 0x41
    @test joined.stderr_raw == UInt8[0xff, 0x3f]
    nested = call((args...) -> joined)
    @test (nested.stdout, nested.stderr, nested.stderr_raw) == ("α", "??", UInt8[0xff, 0x3f])

    # Exact prefixes remain lossless even when the display drops half a character.
    for budget in 0:7
        result = call((args...) -> ExecutionResult(value=:kept, stderr="α🙂"); stderr_bytes=budget)
        @test result.stderr_raw == collect(codeunits("α🙂"))[1:min(budget, 6)]
        @test result.stderr_truncated == (budget < 6)
        @test result.status === (budget < 6 ? :output_limit : :ok)
        @test result.value === (budget < 6 ? nothing : :kept)
        @test isvalid(result.stderr) && sizeof(result.stderr) <= budget
    end
    failed = call(; stdout_bytes=1, stderr_bytes=0) do input, envelope, out, err
        write(out, UInt8[0xff, 0x41])
        ExecutionResult(:timeout; exit_code=7, signal=9, stderr=invalid)
    end
    @test (failed.status, failed.exit_code, failed.signal, failed.value) == (:timeout, 7, 9, nothing)
    @test failed.stdout_raw == UInt8[0xff] && isempty(failed.stderr_raw)
    @test failed.stdout_truncated && failed.stderr_truncated
end

@testitem "capacity is shared during execution and released on failure" tags=[:unit] begin
    started = Channel{Nothing}(1)
    resume = Channel{Nothing}(1)
    ex = Executor() do input, limits, output, diagnostic
        input === :check && return ExecutionResult(value=:done)
        put!(started, nothing)
        take!(resume)
        error("failed after admission")
    end
    kw = (; capability=CapabilityPolicy(Returns(true)), context=nothing)
    active = @async execute(ex, :block; kw...)
    try
        take!(started)
        @test execution_availability(ex; kw...) === :saturated
        @test execute(ex, :check; kw...).status === :saturated
    finally
        put!(resume, nothing)
    end
    @test fetch(active).status === :failed
    @test execution_availability(ex; kw...) === :available
    @test execute(ex, :check; kw...).value === :done
end

@testitem "a host adapter compiles a model in a child and enforces its deadline" setup=[ExecutionFixtures] tags=[:integration, :execution] begin
    # The child only compiles this trusted kernel, specialized to the literal
    # scale read from the model. It never evaluates submitted Julia syntax.
    worker = raw"""
        gaussian(y, mu, ::Val{S}) where S = -0.5 * ((y - mu) / S)^2
        source = read(stdin, String)
        model = match(r"^y ~ normal\(mu, ([1-9][0-9]?)\)$", source)
        if isnothing(model)
            print(stderr, "expected a normal model with a positive literal scale")
            exit(65)
        end
        scale = Val(parse(Int, only(model.captures)))
        precompile(gaussian, (Float64, Float64, typeof(scale))) || exit(1)
        print(gaussian(3.0, 1.0, scale))
    """
    function host_adapter(source, envelope, output, diagnostics)
        cmd = `$(Base.julia_cmd()) --startup-file=no -t1 -e $worker`
        outpipe, errpipe = Pipe(), Pipe()
        child = run(pipeline(cmd; stdin=IOBuffer(source), stdout=outpipe, stderr=errpipe); wait=false)
        close(outpipe.in)
        close(errpipe.in)
        timeout = false
        @sync begin
            @async try
                write(output, outpipe)
            finally
                close(outpipe)
                closewrite(output)
            end
            @async try
                write(diagnostics, errpipe)
            finally
                close(errpipe)
                closewrite(diagnostics)
            end
            try
                timeout = timedwait(() -> process_exited(child), envelope.wall_seconds; pollint=0.01) === :timed_out
            finally
                process_exited(child) || kill(child, Base.SIGKILL)
                wait(child)
            end
        end
        ExecutionResult(timeout ? :timeout : :ok; exit_code=Int(child.exitcode), signal=Int(child.termsignal))
    end
    ex = Executor(host_adapter; hard_limits=(:wall_seconds,))
    smoke = ApplicationWorkload(:compile_model, "y ~ normal(mu, 2)"; check=r -> r.stdout == "-0.5")
    bench = CompileBench(ex, policy(), ResourceEnvelope(wall_seconds=40, input_bytes=128), smoke)
    fixture = application_workloads(bench).example
    @test run_workload(bench, fixture; context=:trusted).exit_code == 0
    warmed = Ref(false)
    prewarm_workload!(bench; routes=Symbol[], operations=false) do _
        warmed[] = run_workload(bench, fixture; context=:trusted).status === :ok
    end
    @test warmed[]
    bad = ApplicationWorkload(:compile_model, "invalid"; expected_status=:failed)
    failed = run_workload(bench, bad; context=:trusted)
    @test failed.exit_code == 65
    @test occursin("expected a normal model", failed.stderr)
    noisy = CompileBench(ex, policy(), ResourceEnvelope(wall_seconds=40, stdout_bytes=2), smoke)
    clipped = run_workload(noisy, ApplicationWorkload(:compile_model, "y ~ normal(mu, 2)";
        expected_status=:output_limit); context=:trusted)
    @test clipped.stdout == "-0"
    impatient = CompileBench(ex, policy(), ResourceEnvelope(wall_seconds=0.001), smoke)
    timed = run_workload(impatient, ApplicationWorkload(:compile_model, "y ~ normal(mu, 2)";
        expected_status=:timeout); context=:trusted)
    @test timed.status === :timeout
    @test execution_availability(ex; capability=policy(), context=:trusted) === :available
end

@testmodule CommandFixtures begin
    using HTMXObjects
    export child, everyone, run_command, released

    # A harmless child: a fresh Julia process that runs one trusted line.
    child(code, args...) = `$(Base.julia_cmd()) --startup-file=no --history-file=no -t1 -e $code $args`
    const everyone = CapabilityPolicy(Returns(true))
    run_command(executor, cmd, input=UInt8[]; response_bytes=1024, success_codes=(0,), limits...) =
        execute(executor, BoundedCommand(cmd, input; response_bytes, success_codes);
            capability=everyone, context=nothing, envelope=ResourceEnvelope(; limits...))
    released(executor) = execution_availability(executor; capability=everyone, context=nothing) === :available
end

@testitem "a command request states its limits before a child exists" tags=[:unit] begin
    @test_throws ArgumentError BoundedCommand(`true`, UInt8[]; response_bytes=-1)
    @test_throws ArgumentError BoundedCommand(`true`, UInt8[]; response_bytes=1, success_codes=())
    @test_throws ArgumentError command_executor(concurrency=0)
    command = BoundedCommand(`compile --check`, zeros(UInt8, 5); response_bytes=3, success_codes=[0, 1])
    @test command.success_codes === (0, 1)
    # Megabytes of application input do not belong in a log line.
    @test repr(command) == "BoundedCommand(`compile --check`, 5 input bytes; response_bytes=3, success_codes=(0, 1))"
    @test command_executor(concurrency=3).concurrency == 3
    @test command_executor().hard_limits == (:wall_seconds,)
end

@testitem "a bounded command returns raw response bytes and the child's actual exit" setup=[CommandFixtures] tags=[:integration, :execution] begin
    ex = command_executor()
    input = collect(0x00:0xff)  # every byte value, most of them invalid as text
    sent = copy(input)
    echo = run_command(ex, child("write(stdout, read(stdin)); write(stderr, UInt8[0xff, 0x41])"), input)
    @test (echo.status, echo.exit_code, echo.signal) == (:ok, 0, nothing)
    @test echo.value == sent
    @test input == sent && echo.value !== input
    @test (echo.stdout, echo.stderr, echo.stderr_truncated) == ("", "?A", false)
    @test isempty(echo.stdout_raw) && echo.stderr_raw == UInt8[0xff, 0x41]
    @test echo.usage == (; stdout_bytes=256, stderr_bytes=2)

    report(code; kw...) = run_command(ex,
        child("print(\"report\"); print(stderr, \"detail\"); exit(parse(Int, ARGS[1]))", string(code)); kw...)
    failed = report(3)
    @test (failed.status, failed.exit_code, failed.signal, failed.value) == (:failed, 3, nothing, nothing)
    @test (failed.stdout, failed.stderr) == ("report", "detail")
    @test (failed.stdout_raw, failed.stderr_raw) == (codeunits("report"), codeunits("detail"))
    # A compiler that exits with 1 after reporting diagnostics has answered.
    diagnosed = report(1; success_codes=(0, 1))
    @test (diagnosed.status, diagnosed.exit_code, diagnosed.stderr) == (:ok, 1, "detail")
    @test diagnosed.value == codeunits("report")
    @test report(2; success_codes=(0, 1)).status === :failed
    if Sys.isunix()
        killed = run_command(ex, child("ccall(:kill, Cint, (Cint, Cint), getpid(), 9)"))
        @test (killed.status, killed.exit_code, killed.signal, killed.value) == (:signaled, nothing, 9, nothing)
    end

    # One child exits without reading four megabytes of input. Another closes
    # both output streams and exits later.
    unread = @test_logs run_command(ex, child("exit(0)"), zeros(UInt8, 4 * 1024^2))
    @test (unread.status, unread.value) == (:ok, UInt8[])
    closed = run_command(ex, child("close(stdout); close(stderr); sleep(0.2); exit(7)"))
    @test (closed.status, closed.exit_code, closed.usage) == (:failed, 7, (; stdout_bytes=0, stderr_bytes=0))

    absent = run_command(ex, `htmxo-test-no-such-program`)
    @test (absent.status, absent.exit_code, absent.signal) == (:failed, nothing, nothing)
    @test occursin("htmxo-test-no-such-program", absent.stderr)
    @test execute(ex, "not a command"; capability=everyone, context=nothing).status === :failed
    @test released(ex)
end

@testitem "bounded command diagnostics distinguish invalid UTF-8 from literal question marks" setup=[CommandFixtures] tags=[:integration, :execution] begin
    ex = command_executor()
    emit(bytes; code=0, kw...) = run_command(ex, child(
        "write(stdout, \"report\"); write(stderr, parse.(UInt8, split(ARGS[1], ','))); exit(parse(Int, ARGS[2]))",
        join(bytes, ','), string(code)); kw...)
    invalid = emit(UInt8[0xff]; stderr_bytes=1)
    literal = emit(UInt8[0x3f]; stderr_bytes=1)
    valid = emit(collect(codeunits("α🙂")); stderr_bytes=6)
    @test (invalid.status, literal.status, valid.status) == (:ok, :ok, :ok)
    @test invalid.stderr == literal.stderr == "?"
    @test invalid.usage == literal.usage == (; stdout_bytes=6, stderr_bytes=1)
    @test invalid.stderr_raw == UInt8[0xff] && literal.stderr_raw == UInt8[0x3f]
    @test !isvalid(String(vcat(invalid.value, invalid.stderr_raw)))
    @test isvalid(String(vcat(literal.value, literal.stderr_raw)))
    @test String(vcat(valid.value, valid.stderr_raw)) == "reportα🙂"
    # The validation above owns its concatenation, leaving both inputs intact.
    @test invalid.value == codeunits("report") && invalid.stderr_raw == UInt8[0xff]
    diagnosed = emit(UInt8[0xff]; code=1, success_codes=(0, 1))
    @test (diagnosed.status, diagnosed.exit_code, diagnosed.stderr_raw) == (:ok, 1, UInt8[0xff])
    failed = emit(UInt8[0xff]; code=3)
    @test (failed.status, failed.exit_code, failed.stderr_raw) == (:failed, 3, UInt8[0xff])
    @test failed.stdout_raw == codeunits("report") && isnothing(failed.value)
    clipped = emit(collect(codeunits("α🙂")); stderr_bytes=3)
    @test (clipped.status, clipped.value, clipped.stderr_truncated) == (:output_limit, nothing, true)
    @test clipped.stderr_raw == UInt8[0xce, 0xb1, 0xf0]
    @test isvalid(clipped.stderr) && sizeof(clipped.stderr) <= 3
    @test released(ex)
end

@testitem "a bounded command keeps exact byte limits while reading both streams" setup=[CommandFixtures] tags=[:integration, :execution] begin
    ex = command_executor()
    # Standard error is written first, so a parent that read one stream at a
    # time would leave the child blocked on a full pipe.
    emit(out, err; kw...) = run_command(ex, child(
        "out, err = parse.(Int, ARGS); write(stderr, fill(0x65, err)); write(stdout, fill(0x78, out))",
        string(out), string(err)); wall_seconds=120, kw...)
    fits = emit(4096, 300; response_bytes=4096, stderr_bytes=300)
    @test fits.status === :ok
    @test fits.value == fill(0x78, 4096) && fits.stderr == "e"^300
    @test !fits.stdout_truncated && !fits.stderr_truncated
    long_response = emit(4096, 300; response_bytes=4095, stderr_bytes=300)
    @test (long_response.status, long_response.value, long_response.exit_code) == (:output_limit, nothing, 0)
    @test long_response.stdout_truncated && !long_response.stderr_truncated
    @test long_response.stdout == "x"^4095
    long_errors = emit(4096, 300; response_bytes=4096, stderr_bytes=299)
    @test (long_errors.status, long_errors.value) == (:output_limit, nothing)
    @test long_errors.stderr == "e"^299
    @test long_errors.stderr_truncated && !long_errors.stdout_truncated

    megabytes = 8 * 1024^2
    flood = emit(megabytes, megabytes; response_bytes=1024, stderr_bytes=512, stdout_bytes=64)
    @test (flood.status, flood.value, flood.exit_code) == (:output_limit, nothing, 0)
    @test flood.usage == (; stdout_bytes=megabytes, stderr_bytes=megabytes)
    @test (flood.stdout, flood.stderr) == ("x"^64, "e"^512)
    @test flood.stdout_raw == fill(0x78, 64) && flood.stderr_raw == fill(0x65, 512)
    @test flood.stdout_truncated && flood.stderr_truncated

    silent = emit(0, 0; response_bytes=0, stderr_bytes=0)
    @test (silent.status, silent.value, silent.stderr) == (:ok, UInt8[], "")
    @test emit(1, 0; response_bytes=0).status === :output_limit
    @test released(ex)
end

@testitem "a bounded command stops at its deadline, on cancellation and at capacity" setup=[CommandFixtures] tags=[:integration, :execution] begin
    ex = command_executor(concurrency=2)
    late = run_command(ex, child("sleep(120)"); wall_seconds=1)
    @test (late.status, late.value) == (:timeout, nothing)
    @test late.elapsed < 60
    if Sys.isunix()
        # This child ignores the first signal, so only the second one ends it.
        stubborn = run_command(ex, `sh -c 'trap "" TERM; echo started >&2; exec sleep 120'`; wall_seconds=2)
        @test (stubborn.status, stubborn.exit_code, stubborn.signal) == (:timeout, nothing, 9)
        @test stubborn.stderr == "started\n"
        @test stubborn.elapsed < 60
        # This child exits at once while a process it started keeps both
        # streams open for longer than the test waits.
        held = run_command(ex, `sh -c 'sleep 30 & exit 0'`; wall_seconds=1)
        @test (held.status, held.exit_code, held.signal) == (:timeout, 0, nothing)
        @test held.elapsed < 20
    end
    @test released(ex)

    mktempdir() do dir
        function start(name)
            marker = joinpath(dir, name)
            task = @async run_command(ex, child("write(ARGS[1], string(getpid())); sleep(120)", marker))
            pid() = isfile(marker) ? tryparse(Int, read(marker, String)) : nothing
            @test timedwait(() -> !isnothing(pid()), 120; pollint=0.02) === :ok
            task, pid()
        end
        function cancel(task)
            schedule(task, InterruptException(); error=true)
            try
                fetch(task)
            catch failure
                failure
            end
        end
        gone(pid) = ccall(:kill, Cint, (Cint, Cint), pid, 0) == -1
        (first_run, first_pid), (second_run, second_pid) = start("first"), start("second")
        @test !released(ex)
        @test run_command(ex, child("exit(0)")).status === :saturated
        failure = cancel(first_run)
        @test failure isa TaskFailedException && failure.task.exception isa InterruptException
        Sys.isunix() && @test gone(first_pid) && !gone(second_pid)
        # The cancelled call's slot runs a command while the other child continues.
        @test released(ex)
        @test run_command(ex, child("print(1)")).value == codeunits("1")
        @test !istaskdone(second_run)
        @test cancel(second_run) isa TaskFailedException
        Sys.isunix() && @test gone(second_pid)
        @test released(ex)
    end
end

@testitem "a command started as a group leader is stopped with what it started" setup=[CommandFixtures] tags=[:integration, :execution] begin
    if Sys.isunix()
        ex = command_executor()
        running(pid) = ccall(:kill, Cint, (Cint, Cint), pid, 0) == 0
        ended(pid) = timedwait(() -> !running(pid), 10; pollint=0.05) === :ok
        # The leader ends at the first signal, before a child that ignores it.
        script = `sh -c '(trap "" TERM; exec sleep 60) & echo $! >&2; wait'`
        grouped = run_command(ex, Cmd(script; detach=true); wall_seconds=1)
        @test grouped.status === :timeout && grouped.elapsed < 20
        @test ended(parse(Int, grouped.stderr))
        # Without `detach` only the leader is stopped, as before.
        alone = run_command(ex, script; wall_seconds=1)
        left = parse(Int, alone.stderr)
        @test alone.status === :timeout && running(left)
        ccall(:kill, Cint, (Cint, Cint), left, Base.SIGKILL)
        # A group leader that finishes keeps its answer.
        @test run_command(ex, Cmd(`sh -c 'printf done'`; detach=true); wall_seconds=60).value == codeunits("done")
        @test released(ex)
    end
end

@testitem "the command executor claims only the limit it enforces" setup=[CommandFixtures] tags=[:integration, :execution] begin
    ex = command_executor()
    mktempdir() do dir
        marker = joinpath(dir, "ran")
        cmd = child("touch(ARGS[1])", marker)
        for limits in ((; memory_bytes=2^30), (; tasks=1))
            @test run_command(ex, cmd; limits...).status === :unavailable
        end
        refused = run_command(ex, cmd, zeros(UInt8, 4); input_bytes=3)
        @test (refused.status, refused.stderr) == (:refused, "Input exceeds input_bytes limit (3)")
        @test run_command(ex, cmd, zeros(UInt8, 4); input_lines=1).status === :unavailable
        @test !isfile(marker)
        # The same command starts once its limits are ones the executor supports.
        @test run_command(ex, cmd, zeros(UInt8, 3); input_bytes=3, wall_seconds=120).status === :ok
        @test isfile(marker)
    end
    @test released(ex)
end

@testitem "a service's child that ignores the request to stop is ended" tags=[:integration, :execution] begin
    if Sys.isunix()
        stubborn = `sh -c 'trap "" TERM; echo started; exec sleep 20'`
        dir = mktempdir()
        started = time()
        @test HTMXObjects._service_run_logged(stubborn, joinpath(dir, "build.log"), 1.0) === nothing
        @test time() - started < 12
        @test read(joinpath(dir, "build.log"), String) == "started\n"
        # The same for a child that never announces its address.
        log = joinpath(dir, "start.log")
        process = open(io -> run(pipeline(stubborn; stdout=io); wait=false), log, "w")
        started = time()
        @test_throws ServiceLaunchError HTMXObjects._service_await_announcement(
            (; process, announce=joinpath(dir, "announced"), log), 1.0)
        @test time() - started < 12 && process_exited(process)
        process_exited(process) || kill(process, Base.SIGKILL)
    end
end
