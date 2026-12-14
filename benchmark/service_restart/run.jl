# Time a generated slice from a one-line edit to a verified changed response.
#
#   julia --startup-file=no --project=WORK/env run.jl --work WORK --slice Slice30k \
#       [--reps 3] [--variants image,source,...] [--image-threads N] [--out results.jsonl]
#
# WORK is what setup.jl prepared (WORK/gen holds the generated packages, WORK/env
# develops them). This process is the long-lived *control* service: it loads
# the slice once (as today's ServiceRuntime requires), serves the `:control`
# role, whose public routes forward to the `:front` peer, and switches that
# peer with `switch_service_peer!` to each newly started candidate.
#
# For every variant and repetition it:
#   1. edits one line of the slice (`src/marker.jl`) and, where the variant
#      builds, rebuilds only the slice's image (`Base.compilecache` in a fresh
#      julia, dependencies unchanged and already compiled);
#   2. starts a candidate process (server.jl) and reads its phase stamps:
#      process start, dependency load, slice load, runtime construction,
#      startup warm-up, bind;
#   3. sends the representative routes to the candidate directly, twice each
#      (first-request latency, then warm latency), plus one form post;
#   4. switches the control service's `:front` peer to the candidate
#      (`switch_service_peer!` with a ready check), then asks the control
#      service for `/probe` and checks it carries the edited marker and the
#      candidate's pid (the verified changed response);
#   5. drains and stops the previous front process.
# Variants are interleaved (rotated per repetition) inside one process, so
# their ratios are comparable under the same host load. Every sample is kept
# in the JSON-lines output with the host load at the time.
using HTMXObjects
const HTTP = HTMXObjects.HTTP
const JSON = HTMXObjects.JSON
using Sockets

struct Variant
    name::String
    options::String      # a `Base.Experimental.@compiler_options` line for the slice module, or ""
    build::Symbol        # :image, :noimage, :none (load from source), :reuse (this repetition's :image build)
    workload::Symbol     # precompile workload in the image: :none, :routes, :requests
    image_threads::Int   # JULIA_IMAGE_THREADS for the build; 0 = all granted CPUs
    flags::Vector{String}
    warm::Symbol         # startup warm-up: :none, :routes, :requests
    mode::Symbol         # :image, :source, :standby
end

const VARIANTS = [
    Variant("image", "", :image, :none, 0, ["-t1,1"], :none, :image),
    Variant("startup_routes", "", :reuse, :none, 0, ["-t1,1"], :routes, :image),
    Variant("startup_requests", "", :reuse, :none, 0, ["-t1,1"], :requests, :image),
    Variant("standby", "", :reuse, :none, 0, ["-t1,1"], :none, :standby),
    Variant("compile_min", "", :reuse, :none, 0, ["-t1,1", "--compile=min"], :none, :image),
    Variant("standby_compile_min", "", :reuse, :none, 0, ["-t1,1", "--compile=min"], :none, :standby),
    Variant("threads4", "", :reuse, :none, 0, ["-t4,1"], :none, :image),
    Variant("image_threads1", "", :image, :none, 1, ["-t1,1"], :none, :image),
    Variant("workload_routes", "", :image, :routes, 0, ["-t1,1"], :none, :image),
    Variant("workload_requests", "", :image, :requests, 0, ["-t1,1"], :none, :image),
    Variant("no_pkgimages", "", :noimage, :none, 0, ["-t1,1", "--pkgimages=no"], :none, :image),
    Variant("source", "", :none, :none, 0, ["-t1,1"], :none, :source),
    Variant("source_compile_min", "", :none, :none, 0, ["-t1,1", "--compile=min"], :none, :source),
    # Per-module compiler options: only the slice's own code is affected.
    Variant("module_compile_min", "Base.Experimental.@compiler_options compile=min infer=false",
        :image, :none, 0, ["-t1,1"], :none, :image),
    Variant("module_optimize0", "Base.Experimental.@compiler_options optimize=0",
        :image, :none, 0, ["-t1,1"], :none, :image),
    # Julia 1.11+ only: Julia 1.10 accepts only --compiled-modules={yes|no}.
    (VERSION >= v"1.11" ?
        [Variant("compiled_existing", "", :reuse, :none, 0,
            ["-t1,1", "--compiled-modules=existing"], :none, :image)] : Variant[])...,
]

function parse_args(args)
    opts = Dict{String,String}("reps" => "3", "image-threads" => get(ENV, "KB_COMPUTE_CPUS", "4"),
        "variants" => join([v.name for v in VARIANTS], ","), "out" => "results.jsonl")
    i = 1
    while i <= length(args)
        startswith(args[i], "--") || error("unexpected argument $(args[i])")
        opts[args[i][3:end]] = args[i + 1]
        i += 2
    end
    haskey(opts, "work") && haskey(opts, "slice") || error("--work and --slice are required")
    opts
end

const OPTS = parse_args(ARGS)
const WORK = abspath(OPTS["work"])
const ENVDIR = joinpath(WORK, "env")
const SLICE = OPTS["slice"]
const SRC = joinpath(WORK, "gen", SLICE)
const REPS = parse(Int, OPTS["reps"])
const IMAGE_THREADS = parse(Int, OPTS["image-threads"])
const SELECTED = [v for v in VARIANTS if v.name in split(OPTS["variants"], ",")]
const OUT = abspath(OPTS["out"])
const TOKEN = "bench-" * string(rand(UInt64); base=36)
const JULIA = joinpath(Sys.BINDIR, Base.julia_exename())
const SERVER = joinpath(@__DIR__, "server.jl")
const RUNDIR = mktempdir(WORK; prefix="run-")

loadavg() = strip(read("/proc/loadavg", String))

function say(msg...)
    println(stdout, "[", round(time() - T0; digits=1), "s] ", msg...)
    flush(stdout)
end
const T0 = time()

# Never hand out a port twice in one run: a pre-started standby holds its port
# number before it binds.
const NEXT_PORT = Ref(20000 + rand(0:20000))
function free_port()
    port, server = Sockets.listenany(Sockets.localhost, NEXT_PORT[])
    close(server)
    NEXT_PORT[] = Int(port) + 1
    Int(port)
end

set_marker!(rev) = write(joinpath(SRC, "src", "marker.jl"), "probe_marker() = \"$rev\"\n")
set_workload!(w, options="") = write(joinpath(SRC, "src", "workload.jl"),
    "const WORKLOAD = :$w\n" * (isempty(options) ? "" : options * "\n"))

"Rebuild only the slice's image in a fresh julia; wall seconds."
function build!(v::Variant)
    threads = v.image_threads == 0 ? IMAGE_THREADS : v.image_threads
    flags = v.build === :noimage ? ["--pkgimages=no"] : String[]
    code = "t = time(); Base.compilecache(Base.identify_package(\"$SLICE\")); " *
           "println(\"BUILD_INNER \", time() - t)"
    cmd = addenv(`$JULIA --startup-file=no $flags --project=$ENVDIR -e $code`,
        "JULIA_IMAGE_THREADS" => string(threads))
    out = IOBuffer()
    t = time()
    ok = success(pipeline(cmd; stdout=out, stderr=out))
    wall = time() - t
    text = String(take!(out))
    ok || error("build failed for $(v.name):\n$text")
    m = match(r"BUILD_INNER ([0-9.]+)", text)
    (; wall, inner=m === nothing ? NaN : parse(Float64, m[1]), threads)
end

mutable struct Server
    proc::Base.Process
    dir::String
    port::Int
    origin::String
    launched::Float64
end

function start_server(v::Variant; mode=v.mode)
    dir = mktempdir(RUNDIR)
    port = free_port()
    args = [SLICE, string(port), dir, string(v.warm), string(mode)]
    mode === :source && push!(args, SRC)
    launched = time()
    cmd = addenv(`$JULIA --startup-file=no $(v.flags) --project=$ENVDIR $SERVER $args`,
        "HTMXO_SERVICE_TOKEN" => TOKEN, "BENCH_LAUNCHED_AT" => string(launched),
        "OPENBLAS_NUM_THREADS" => "1")
    logfile = open(joinpath(dir, "server.log"), "w")
    proc = run(pipeline(cmd; stdout=logfile, stderr=logfile); wait=false)
    close(logfile)
    Server(proc, dir, port, "http://127.0.0.1:$port", launched)
end

function await_file(s::Server, name; timeout=1800)
    path = joinpath(s.dir, name)
    t = time()
    while !isfile(path)
        process_exited(s.proc) && error("server exited before $name:\n" *
            read(joinpath(s.dir, "server.log"), String))
        time() - t > timeout && error("no $name after $(timeout) s")
        sleep(0.002)
    end
    JSON.parse(read(path, String))
end

function stop_server!(s::Server; timeout=20)
    process_exited(s.proc) && return
    touch(joinpath(s.dir, "exit"))
    t = time()
    while !process_exited(s.proc) && time() - t < timeout
        sleep(0.05)
    end
    process_exited(s.proc) || kill(s.proc)  # the PID this process launched
    wait(s.proc)
end

function timed_request(method, url; headers=Pair{String,String}[], body="")
    t = time()
    r = HTTP.request(method, url, headers, body; readtimeout=1800, retry=false,
        status_exception=false, redirect=false)
    (; status=Int(r.status), seconds=time() - t, bytes=length(r.body), body=String(r.body))
end

function first_requests(s::Server, M)
    out = NamedTuple[]
    for path in Base.invokelatest(() -> M.BENCH_REPRESENTATIVE)
        for round in 1:2
            r = timed_request("GET", s.origin * path)
            push!(out, (; path, round, r.status, r.seconds, r.bytes))
        end
    end
    posts = Base.invokelatest(() -> M.BENCH_POSTS)
    if !isempty(posts)
        for round in 1:2
            r = timed_request("POST", s.origin * first(posts);
                headers=["Content-Type" => "application/x-www-form-urlencoded"],
                body="title=bench&status=open&score=3")
            push!(out, (; path=first(posts), round, r.status, r.seconds, r.bytes))
        end
    end
    bad = filter(r -> r.status != 200, out)
    isempty(bad) || error("candidate answered $(bad)")
    out
end

phase(stamps, a, b) = stamps[b] - stamps[a]

function record_error(v::Variant, rep, rev, err)
    msg = sprint(showerror, err, catch_backtrace())
    say("  ERROR $(v.name) rep $rep: ", first(msg, 2000))
    open(io -> println(io, JSON.json((; kind="error", slice=SLICE, variant=v.name, rep, rev,
        error=first(msg, 20000), load=loadavg(), at=time()))), OUT, "a")
end

function main()
    say("julia ", VERSION, " slice ", SLICE, " reps ", REPS, " image threads ", IMAGE_THREADS,
        " threads ", Threads.nthreads(), " host ", gethostname(), " load ", loadavg())
    say("variants ", join([v.name for v in SELECTED], ","))
    baseline = Variant("baseline", "", :image, :none, 0, ["-t1,1"], :none, :image)
    set_marker!("rev-0")
    set_workload!(:none)
    b0 = build!(baseline)
    say("initial build ", round(b0.wall; digits=1), " s")
    # A julia that does nothing: the fixed cost inside every process start.
    t = time(); run(`$JULIA --startup-file=no -e nothing`); julia_noop = time() - t
    @eval using $(Symbol(SLICE))
    M = getfield(Main, Symbol(SLICE))
    front = start_server(baseline)
    ready0 = await_file(front, "ready.json")
    say("initial front ready ", round(time() - front.launched; digits=1), " s")
    control = Base.invokelatest(M.runtime, :control; token=TOKEN,
        endpoints=Dict(:front => front.origin))
    control_port = free_port()
    control_server = serve(control; port=control_port, async=true, parallel=:interactive,
        runtime_tracking=false, access_log=nothing, operation_log=nothing)
    control_origin = "http://127.0.0.1:$control_port"
    probe = timed_request("GET", control_origin * "/probe")
    probe.status == 200 || error("control probe answered $(probe.status): $(probe.body)")
    say("control up; probe ", probe.body)
    ready_check(c) = c(:GET, "/probe").status == 200
    # Compile the control's switch path once (switching to the same front).
    first_switch = @timed switch_service_peer!(control, :front, front.origin; ready=ready_check)
    say("control warm switch ", first_switch.value.status, " ", round(first_switch.time; digits=2), " s")
    open(OUT, "a") do io
        println(io, JSON.json((; kind="setup", slice=SLICE, julia=string(VERSION),
            host=gethostname(), cpus=IMAGE_THREADS, initial_build=b0, julia_noop,
            initial_ready=ready0, first_switch_s=first_switch.time, load=loadavg(), at=time())))
    end

    # Group the runtime-only variants with the image build they reuse.
    builders = [v for v in SELECTED if v.build !== :reuse]
    reusers = [v for v in SELECTED if v.build === :reuse]
    any(v -> v.name == "image", builders) || isempty(reusers) ||
        error("runtime-only variants need the `image` variant")
    serial = 0
    for rep in 1:REPS
        order = circshift(builders, rep - 1)
        for bv in order
            group = bv.name == "image" ? [bv; circshift(reusers, rep - 1)] : [bv]
            standbys = Dict{String,Server}()
            for sv in group
                sv.mode === :standby || continue
                s = start_server(sv; mode=:standby)
                await_file(s, "standby.json")
                standbys[sv.name] = s
            end
            serial += 1
            rev = "rev-$rep-$serial-$(bv.name)"
            set_workload!(bv.workload, bv.options)
            set_marker!(rev)
            t_edit = time()
            build = try
                bv.build in (:image, :noimage) ? build!(bv) : (; wall=0.0, inner=0.0, threads=0)
            catch err
                record_error(bv, rep, rev, err)
                for s in values(standbys)
                    stop_server!(s)
                end
                continue
            end
            t_built = time()
            say("rep $rep $(bv.name) build ", round(build.wall; digits=1), " s (load ", loadavg(), ")")
            for v in group
                load_before = loadavg()
                cand = nothing
                try
                    cand = if v.mode === :standby
                        s = standbys[v.name]
                        s.launched = time()
                        write(joinpath(s.dir, "go"), string(s.launched))
                        s
                    else
                        start_server(v)
                    end
                    ready = await_file(cand, "ready.json")
                    t_ready = time()
                    reqs = first_requests(cand, M)
                    t_reqs = time()
                    touch(joinpath(cand.dir, "stats"))
                    stats = await_file(cand, "stats.json")
                    rm(joinpath(cand.dir, "stats.json"))
                    t_sw = time()
                    sw = switch_service_peer!(control, :front, cand.origin; ready=ready_check,
                        candidate_generation=ready["generation"])
                    t_switched = time()
                    sw.status === :ok || error("switch refused: $(sw.status)")
                    # The same switch again, now that the candidate has answered it once.
                    t_sw2 = time()
                    sw2 = switch_service_peer!(control, :front, cand.origin; ready=ready_check,
                        candidate_generation=ready["generation"])
                    switch_warm = time() - t_sw2
                    sw2.status === :ok || error("second switch refused: $(sw2.status)")
                    verified = timed_request("GET", control_origin * "/probe")
                    answer = JSON.parse(verified.body)
                    (answer["marker"] == rev && answer["pid"] == ready["pid"]) ||
                        error("control answered $(verified.body); expected $rev from pid $(ready["pid"])")
                    t_verified = time()
                    drained = drain_service_peer!(control, :front; generation=sw.previous, timeout=30) &&
                        drain_service_peer!(control, :front; generation=sw2.previous, timeout=30)
                    old = front
                    front = cand
                    stop_server!(old)
                    st = ready["stamps"]
                    cs = ready["compile"]
                    origin = v.mode === :standby ? "go" : "script"
                    rec = (; kind="sample", slice=SLICE, variant=v.name, rep, rev, flags=v.flags,
                        build_variant=bv.name, build_wall=build.wall, build_inner=build.inner,
                        image_threads=build.threads,
                        process_start=v.mode === :standby ? 0.0 : st["script"] - ready["launched"],
                        deps_load=v.mode === :standby ? 0.0 : phase(st, "script", "deps"),
                        slice_load=phase(st, v.mode === :standby ? "go" : "deps", "slice"),
                        runtime=phase(st, "slice", "runtime"), warm=phase(st, "runtime", "warm"),
                        bind=phase(st, "warm", "bound"),
                        launch_to_ready=t_ready - cand.launched,
                        slice_load_compile=cs["slice"] - cs[v.mode === :standby ? "go" : "deps"],
                        warm_compile=cs["warm"] - cs["runtime"],
                        requests=reqs, requests_compile=stats["compile_s"] - cs["bound"],
                        first_requests_total=t_reqs - t_ready,
                        switch=t_switched - t_sw, switch_warm, verify=t_verified - t_switched - switch_warm, drained,
                        edit_to_verified=build.wall + (t_verified - cand.launched - switch_warm),
                        edit_to_verified_no_warmup_requests=build.wall + (t_ready - cand.launched) +
                            (t_verified - t_sw - switch_warm),
                        rss_bytes=stats["rss_bytes"], load_before, load_after=loadavg(), at=time())
                    open(io -> println(io, JSON.json(rec)), OUT, "a")
                    say("  $(v.name): ready ", round(rec.launch_to_ready; digits=1), " s (slice ",
                        round(rec.slice_load; digits=1), ", warm ", round(rec.warm; digits=1),
                        "), first page ", round(reqs[1].seconds; digits=2), " s, switch ",
                        round(rec.switch; digits=3), " s, edit→verified ",
                        round(rec.edit_to_verified; digits=1), " s")
                catch err
                    record_error(v, rep, rev, err)
                    cand === nothing || cand === front || stop_server!(cand)
                end
            end
        end
    end
    stop_server!(front)
    close(control_server)
    say("done; results in ", OUT)
end

main()
