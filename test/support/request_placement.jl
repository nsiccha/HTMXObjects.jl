# Included by serve_parallel.jl's multi-thread child, after the thread-1
# controls. Keep the listener/client work off the interactive pool in the
# held-thread regression: it tests HTMXObjects' placement, independently of
# HTTP.jl's own connection-task placement before our handler is entered.
using Test, Logging, ScopedValues

const PLACEMENT_ARRIVALS = Channel{Int}(Inf)
const PLACEMENT_GATE = Ref(Base.Event())
notify(PLACEMENT_GATE[])

@htmx struct QueuePlacementApp
    @fresh @direct @get arrived() = begin
        put!(PLACEMENT_ARRIVALS, Threads.threadid())
        wait(PLACEMENT_GATE[])
        HTTP.Response(200, string(Threads.threadid()))
    end
end
route!(QueuePlacementApp(); prefix="/placement", operation_policy=:blocking)

function placement_hold(stop, started, tid)
    started[tid][] = true
    deadline = time_ns() + UInt64(60_000_000_000)
    while !stop[tid][] && time_ns() < deadline
        GC.safepoint()
    end
    nothing
end

# Fixture-only pinning also models an unrelated task holding an idle
# dispatcher's thread, rather than only a holder started by the dispatcher.
function placement_pin(f, tid)
    task = Task(f)
    task.sticky = true
    Threads._spawn_set_thrpool(task, :interactive)
    @assert ccall(:jl_set_task_tid, Cint, (Any, Cint), task, tid - 1) == 1
    schedule(task)
end

@testset "pending requests are claimed by threads that can start them" begin
    tids = HTMXObjects._REQUEST_THREADS
    @test tids == [2, 3, 4]
    dispatchers = copy(HTMXObjects._REQUEST_DISPATCHERS)
    @test length(dispatchers) == length(tids)

    # Give one dispatcher a fixed backlog. The first request stays runnable
    # when it yields. It must get a turn while the next request is still
    # available to other threads, even if it then holds this one.
    queue = HTMXObjects._RequestQueue(2)
    first_request = Task() do
        yield()
        !isempty(queue.requests)
    end
    next_request = Task(() -> istaskdone(first_request))
    put!(queue, first_request)
    put!(queue, next_request)
    close(queue)
    probe_tid = first(tids)
    wait(placement_pin(() -> HTMXObjects._dispatch_requests(queue, probe_tid), probe_tid))
    @test fetch(first_request)
    @test fetch(next_request)

    # A Task keeps its creator's dynamic context, even when a long-lived
    # dispatcher starts it. Nested operations can wait for their own children.
    scope = ScopedValue(:outside)
    logger = SimpleLogger(IOBuffer())
    contextual = with(scope => :request) do
        ScopedValues.with_logger(logger) do
            HTMXObjects._spawn_placed(:interactive) do
                before = Threads.threadid()
                sleep(0.01)
                nested = fetch(HTMXObjects._spawn_operation(() -> 42, :interactive))
                (scope[], ScopedValues.current_logger(), before, Threads.threadid(), nested)
            end
        end
    end
    @test timedwait(() -> istaskdone(contextual), 10) === :ok
    context = fetch(contextual)
    @test context[1:2] == (:request, logger)
    @test context[3] == context[4] && context[3] in tids
    @test context[5] == 42

    # Handler failures, including cancellation exceptions, belong to their
    # request Task. They must not kill its dispatcher or the next request.
    for exception in (ErrorException("placement test"), InterruptException())
        failed = HTMXObjects._spawn_placed(() -> throw(exception), :interactive)
        @test timedwait(() -> istaskdone(failed), 10) === :ok
        @test_throws TaskFailedException fetch(failed)
        @test failed.exception === exception
        @test fetch(HTMXObjects._spawn_placed(() -> :alive, :interactive)) === :alive
    end

    # Long-lived, yielding requests remain open while a CPU-bound one
    # holds one thread. All later HTTP handlers must start elsewhere, even
    # though their own gates keep the unfinished-task counts high.
    polls_release = Base.Event()
    polls_started = Threads.Atomic{Int}(0)
    polls = [HTMXObjects._spawn_placed(:interactive) do
        Threads.atomic_add!(polls_started, 1)
        wait(polls_release)
        Threads.threadid()
    end for _ in 1:24]
    @test timedwait(() -> polls_started[] == length(polls), 10) === :ok

    inner = HTMXObjects._spawning_stream_handler(
        HTMXObjects._stream_handler(HTMXObjects._request_pipeline([], nothing, nothing)),
        :interactive)
    server = HTTP.listen!(stream -> wait(Threads.@spawn :default inner(stream)),
                          "127.0.0.1", 0; listenany=true)
    url = "http://127.0.0.1:$(HTTP.port(server))/placement/arrived"
    get_response() = HTTP.get(url; retry=false, readtimeout=30)
    held = Threads.Atomic{Int}(0)
    stop = [Threads.Atomic{Bool}(false) for _ in 1:4]
    started = [Threads.Atomic{Bool}(false) for _ in 1:4]
    holder = nothing
    clients = Task[]
    try
        # Compile and exercise the real HTTP pipeline before holding a thread.
        @test fetch(Threads.@spawn :default get_response()).status == 200
        take!(PLACEMENT_ARRIVALS)
        PLACEMENT_GATE[] = Base.Event()
        holder = HTMXObjects._spawn_placed(:interactive) do
            tid = Threads.threadid()
            held[] = tid
            placement_hold(stop, started, tid)
        end
        @test timedwait(() -> held[] != 0 && started[held[]][], 10) === :ok
        clients = [Threads.@spawn :default get_response() for _ in 1:24]
        arrivals = Int[]
        all_arrived = timedwait(() -> begin
            while isready(PLACEMENT_ARRIVALS)
                push!(arrivals, take!(PLACEMENT_ARRIVALS))
            end
            length(arrivals) == length(clients)
        end, 10)
        @test all_arrived === :ok
        @test length(arrivals) == 24
        @test held[] ∉ arrivals && all(tid -> tid in tids, arrivals)
        @test !istaskdone(holder)
        notify(PLACEMENT_GATE[])
        @test timedwait(() -> all(istaskdone, clients), 10) === :ok
        if all(istaskdone, clients)
            @test all(task -> fetch(task).status == 200, clients)
        end
    finally
        foreach(flag -> flag[] = true, stop)
        notify(polls_release)
        notify(PLACEMENT_GATE[])
        holder === nothing || wait(holder)
        foreach(wait, polls)
        foreach(wait, clients)
        close(server)
    end

    # No ready thread: work stays pending. Releasing ONE thread lets that one
    # start all pending work, even though the other dispatchers were notified
    # too. There is no task preassigned to either still-held thread.
    stop = [Threads.Atomic{Bool}(false) for _ in 1:4]
    started = [Threads.Atomic{Bool}(false) for _ in 1:4]
    blockers = [placement_pin(() -> placement_hold(stop, started, tid), tid) for tid in tids]
    pending = Task[]
    try
        @test timedwait(() -> all(started[tid][] for tid in tids), 10) === :ok
        pending = [HTMXObjects._spawn_placed(() -> Threads.threadid(), :interactive) for _ in 1:24]
        sleep(0.1)
        @test all(task -> !istaskstarted(task), pending)
        stop[3][] = true
        @test timedwait(() -> all(istaskdone, pending), 10) === :ok
        if all(istaskdone, pending)
            @test all(task -> fetch(task) == 3, pending)
        end
    finally
        foreach(flag -> flag[] = true, stop)
        foreach(wait, blockers)
        foreach(wait, pending)
    end

    # serve/terminate and request failures have not multiplied or killed the
    # process's dispatchers. Reinitialization closes their old queue cleanly.
    @test HTMXObjects._REQUEST_DISPATCHERS == dispatchers
    @test all(task -> !istaskdone(task), dispatchers)
    HTMXObjects._init_request_threads!()
    @test timedwait(() -> all(istaskdone, dispatchers), 10) === :ok
    @test all(task -> !istaskfailed(task), dispatchers)
    @test fetch(HTMXObjects._spawn_placed(() -> Threads.threadid(), :interactive)) in tids
end
report("queue_placement", [1])
