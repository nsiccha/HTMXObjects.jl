using TestItemRunner

@testitem "runtime job handles deduplicate only while their work is tracked" tags=[:unit] begin
    using HTMXObjects

    tracker = RuntimeTracker(; job_history_limit=1)
    gate = Base.Event()
    work = Threads.@spawn (wait(gate); 42)
    try
        # Concurrent reports of one computation all refer to one job.
        reports = [Threads.@spawn track_job!(work; tracker) for _ in 1:8]
        ids = fetch.(reports)
        id = first(ids)
        @test id > 0 && all(==(id), ids)
        @test runtime_snapshot(tracker).process.total_jobs == 1
        notify(gate)
        @test fetch(work) == 42
        @test timedwait(() -> !isempty(runtime_jobs(tracker; states=:done)),
                        10.0; pollint=0.01) === :ok
        finished = only(runtime_jobs(tracker; states=:done))
        @test finished.id == id && finished.polls == 7

        # Finished history is not the active-computation index. Reporting the
        # same handle after completion creates a new job, even while the old
        # row remains in history, and the bounded history keeps the newest one.
        next_id = track_job!(work; tracker)
        @test next_id > id
        @test timedwait(() -> any(r -> r.id == next_id,
                            runtime_jobs(tracker; states=:done)),
                        10.0; pollint=0.01) === :ok
        @test only(runtime_jobs(tracker; states=:done)).polls == 0
        @test runtime_snapshot(tracker).process.total_jobs == 2
        clear_runtime_history!(tracker)
        @test isempty(runtime_jobs(tracker; states=(:done, :failed)))
        # Completion must release the handle's index entry, independently of
        # whether finished rows are retained or later cleared.
        @test lock(() -> isempty(tracker.by_handle), tracker.lock)
    finally
        notify(gate)
        wait(work)
    end
end
