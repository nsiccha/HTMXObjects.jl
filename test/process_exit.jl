using TestItemRunner

# Julia reports a process a signal killed with `exitcode` 0 and keeps the signal
# in `termsignal`, so a killed test run read as passed.
@testitem "a process a signal killed is not reported as a success" tags=[:unit, :test_ui] begin
    using HTMXObjects

    if Sys.iswindows()
        @test_skip false # No POSIX signals.
    else
        mktempdir() do project
            julia(code) = `$(Base.julia_cmd()) --startup-file=no --compile=min -e $code`
            kill_itself = julia("ccall(:kill, Cint, (Cint, Cint), getpid(), $(Base.SIGKILL)); sleep(60)")
            killed = 128 + Base.SIGKILL

            # A service build or start says so in its error.
            log = joinpath(project, "run.log")
            @test HTMXObjects._service_run_logged(kill_itself, log, 60) == killed
            @test HTMXObjects._service_run_logged(julia("exit(3)"), log, 60) == 3
            @test HTMXObjects._service_run_logged(julia("nothing"), log, 60) == 0
            spawned = (; process=run(ignorestatus(kill_itself)), announce=joinpath(project, "none.json"), log)
            failure = try
                HTMXObjects._service_await_announcement(spawned, 5)
            catch err
                err
            end
            @test failure isa ServiceLaunchError
            @test occursin("exited with code $killed", sprint(showerror, failure))

            # A run of the test page that is killed has failed.
            write(joinpath(project, "Project.toml"), "name = \"Killed\"\n")
            job = HTMXObjects.TestRunJob("killed", String[], ["killed"], :queued, time(), nothing,
                nothing, nothing, joinpath(project, "job.log"), nothing, "")
            store = HTMXObjects.TestRunStore(ReentrantLock(), [job])
            running = @async HTMXObjects._execute_test_job!(store, project, job)
            @test timedwait(() -> job.process !== nothing, 60; pollint=0.005) === :ok
            kill(job.process, Base.SIGKILL)
            @test timedwait(() -> istaskdone(running), 60) === :ok
            @test (job.status, job.exitcode) == (:failed, killed)
            @test contains(repr("text/html", HTMXObjects._test_job_view(job)), "exit $killed")
        end
    end
end
