# Replacing one service's process. A launched candidate announces its origin,
# generation and contract; it is warmed and checked, takes over every caller
# and then the service's background tasks, and the old process drains and
# exits. Each step up to the task handover rolls back; after it, the old
# process's drain and exit are reported but never undone.

const _SERVICE_ANNOUNCE_ENV = "HTMXO_SERVICE_ANNOUNCE"
# "wait" when the launched process is a replacement candidate, whose tasks
# start only at the handover.
const _SERVICE_TASKS_ENV = "HTMXO_SERVICE_TASKS"
# Where `precompile_service` reports what a build took from the stored list.
const _SERVICE_BUILD_REPORT_ENV = "HTMXO_SERVICE_BUILD_REPORT"
const _SERVICE_LAUNCH_SCHEMA = "htmxobjects.service-launch/v1"

mutable struct _ServiceControl
    tasks::Any
    exit::Channel{Tuple{Float64,Float64}}
    exiting::Bool
    # What the process this one replaced had compiled, for the next build.
    inherited::Vector{String}
end
_ServiceControl(tasks) = _ServiceControl(tasks, Channel{Tuple{Float64,Float64}}(1), false, String[])

_service_form(req) =
    Dict(String(k) => String(v) for (k, v) in HTTP.URIs.queryparams(String(copy(req.body))))

_service_request_identity(service::ServiceRuntime, req) = Pair{String,String}[
    h => String(HTTP.header(req, h)) for h in service.identity_headers if !isempty(HTTP.header(req, h, ""))]

function _service_control(service::ServiceRuntime, req)
    control = lock(() -> service.control, service.lock)
    control === nothing && return _service_text_response(404,
        "Service $(service.name) takes no control requests; serve it with run_service.\n")
    form = _service_form(req)
    action = get(form, "action", "")
    required = action in ("peer", "drain_peer") ? ("peer",) :
        action in ("switch_peer", "check_peer") ? ("peer", "origin") :
        action == "inherit_methods" ? ("list",) : ()
    missing = [k for k in required if isempty(get(form, k, ""))]
    isempty(missing) || return _service_text_response(400,
        string("Missing form field", length(missing) == 1 ? " " : "s ", join(missing, ", "), ".\n"))
    try
        if action == "start_tasks"
            control.tasks === nothing && return _service_text_response(409,
                "Service $(service.name) was run without task implementations.\n")
            started = start_service_tasks!(service, control.tasks)
            _service_json((; started, tasks=_service_task_records(service)))
        elseif action == "stop_tasks"
            stopped = stop_service_tasks!(service; timeout=_front_number(form, "timeout", 30.0))
            _service_json((; stopped, tasks=_service_task_records(service)))
        elseif action == "peer"
            _service_json(service_peer(service, form["peer"]))
        elseif action == "switch_peer"
            _service_json(switch_service_peer!(service, form["peer"], form["origin"];
                headers=_service_request_identity(service, req),
                expected_generation=_front_text(form, "expected_generation"),
                expected_origin=_front_text(form, "expected_origin"),
                candidate_generation=_front_text(form, "candidate_generation"),
                timeout=_front_number(form, "timeout", service.request_timeout),
                drain_timeout=haskey(form, "drain_timeout") ? _front_number(form, "drain_timeout", 30.0) : nothing))
        elseif action == "check_peer"
            _service_json(_check_routes(service, form["peer"], form["origin"];
                headers=_service_request_identity(service, req),
                timeout=_front_number(form, "timeout", service.request_timeout)))
        elseif action == "drain_peer"
            drained = drain_service_peer!(service, form["peer"];
                generation=_front_text(form, "generation"), timeout=_front_number(form, "timeout", 30.0))
            _service_json((; peer=form["peer"], drained))
        elseif action in ("methods", "inherit_methods")
            methods = _service_methods(service)
            methods === nothing && return _service_text_response(409,
                "Service $(service.name)'s package keeps no list of methods.\n")
            # Parsing a long trace or list must not hold a request thread.
            if action == "methods"
                inherited = lock(() -> copy(control.inherited), service.lock)
                answer = fetch(Threads.@spawn :default _methods_answer(methods, _service_trace();
                    start=_SERVICE_TRACE_START[], inherited))
                _service_json((; package=_service_package_name(service), answer...))
            else
                taken = fetch(Threads.@spawn :default _methods_translate(form["list"], methods.sites))
                lock(() -> union!(control.inherited, (s.text for s in taken.statements)), service.lock)
                _service_json((; inherited=length(taken.statements)))
            end
        elseif action == "exit"
            timeout = _front_number(form, "timeout", 30.0)
            grace = _front_number(form, "stream_grace", min(5.0, timeout))
            isfinite(timeout) && timeout >= 0 && isfinite(grace) && 0 <= grace <= timeout ||
                return _service_text_response(400, "timeout and stream_grace must satisfy 0 <= stream_grace <= timeout.\n")
            lock(service.lock) do
                control.exiting || put!(control.exit, (timeout, grace))
                control.exiting = true
            end
            HTTP.Response(202, ["Content-Type" => "application/json"], JSON.json((; exiting=true)))
        else
            _service_text_response(400, "Unknown control action $(repr(action)).\n")
        end
    catch err
        err isa ArgumentError || rethrow()
        _service_text_response(409, err.msg * "\n")
    end
end

_service_write_json(path, value) = _replace_file!(path, JSON.json(value))

# The package that declares the service's root, as its manifest names it.
_service_package_name(service::ServiceRuntime) =
    String(first(eachsplit(_service_slice(service.plan, service.name).root, '.')))

# What `precompile_service` left in the package's image, or `nothing`.
function _service_methods(service::ServiceRuntime)
    package, binding = _service_package_name(service), _service_methods_binding(service.name)
    for m in Base.loaded_modules_array()
        string(nameof(m)) == package && isdefined(m, binding) || continue
        methods = getglobal(m, binding)
        methods isa _ServiceMethods && return methods
    end
    nothing
end

# Where the service's own methods start in that file: `service_quick_start.jl`
# compiles others before it.
const _SERVICE_TRACE_START = Ref(0)

# The file `--trace-compile` of this process writes to, or "".
function _service_trace()
    path = Base.JLOptions().trace_compile
    path == C_NULL ? "" : unsafe_string(path)
end

"""
    run_service(runtime; tasks=nothing, start_tasks=nothing, host="127.0.0.1", port=0,
                drain_timeout=30, stream_grace=min(5, drain_timeout), task_timeout=30,
                kwargs...) -> NamedTuple

Serve `runtime` in this process until a control request asks it to exit; then
drain it ([`drain_service!`](@ref)), stop its tasks and close the listener.
This is the body of a service process's script, and the process a
[`ServiceLaunch`](@ref) starts must call it.

- `port=0` binds an ephemeral port. Under [`launch_service`](@ref) the process
  then announces its origin, generation, contract and manifest to its
  launcher; otherwise the origin is logged.
- `tasks` are the slice's task implementations, as for
  [`start_service_tasks!`](@ref). They start once the port is bound, except in
  a replacement candidate [`replace_service!`](@ref) launched: it waits to be
  told, after the replaced process has stopped them. `start_tasks` overrides
  this.
- Authenticated control requests (the deployment token and contract, and the
  identity headers the runtime's middleware needs) start and stop the tasks,
  read, switch and drain a peer (as [`switch_service_peer!`](@ref) and
  [`drain_service_peer!`](@ref) do), answer the methods a replacement should be
  built with or add those of the process this one replaced, and request the
  exit, whose `timeout` and `stream_grace` replace `drain_timeout` and
  `stream_grace`.
  [`replace_service!`](@ref) and [`RemoteRuntime`](@ref) send them.

Other keywords go to [`serve`](@ref). Returns the origin and whether the drain
and the task stop completed.
"""
function run_service(service::ServiceRuntime; tasks=nothing, start_tasks::Union{Nothing,Bool}=nothing,
        host::AbstractString="127.0.0.1", port::Integer=0,
        announce::AbstractString=get(ENV, _SERVICE_ANNOUNCE_ENV, ""),
        task_mode::AbstractString=get(ENV, _SERVICE_TASKS_ENV, "start"),
        drain_timeout::Real=30, stream_grace::Real=min(5, drain_timeout), task_timeout::Real=30,
        kwargs...)
    entered = time()
    isfinite(drain_timeout) && drain_timeout >= 0 || throw(ArgumentError("drain_timeout must be finite and nonnegative"))
    isfinite(stream_grace) && 0 <= stream_grace <= drain_timeout ||
        throw(ArgumentError("stream_grace must be between 0 and drain_timeout"))
    isfinite(task_timeout) && task_timeout >= 0 || throw(ArgumentError("task_timeout must be finite and nonnegative"))
    launched = !isempty(announce)
    task_mode in ("start", "wait") || throw(ArgumentError("$_SERVICE_TASKS_ENV must be start or wait, not $(repr(task_mode))"))
    start_tasks === nothing && (start_tasks = task_mode == "start" && tasks !== nothing)
    start_tasks && tasks === nothing && throw(ArgumentError("start_tasks=true needs the task implementations"))
    tasks === nothing || _service_task_implementations(service, tasks)
    control = _ServiceControl(tasks)
    lock(service.lock) do
        service.control === nothing || throw(ArgumentError("this runtime is already run by run_service"))
        service.control = control
    end
    server = try
        serve(service; host, port, async=true, kwargs...)
    catch
        lock(() -> (service.control = nothing), service.lock)
        rethrow()
    end
    drained = tasks_stopped = false
    origin = string("http://", occursin(':', host) ? "[$host]" : host, ":", HTTP.port(server))
    try
        start_tasks && start_service_tasks!(service, tasks)
        record = (; schema=_SERVICE_LAUNCH_SCHEMA, service=string(service.name), origin,
            generation=service.generation, contract=service.contract,
            manifest=_service_slice(service.plan, service.name).manifest.contract,
            pid=getpid(), entered_at=entered, bound_at=time(),
            methods=(methods = _service_methods(service)) === nothing ? nothing : methods.counts)
        launched && _service_write_json(announce, record)
        @info "Service $(service.name) on $origin" generation=service.generation
        flush(stderr)
        timeout, grace = take!(control.exit)
        drained = drain_service!(service; timeout, stream_grace=grace)
        tasks_stopped = stop_service_tasks!(service; timeout=task_timeout)
    finally
        close(server)
        lock(() -> (service.control = nothing), service.lock)
    end
    (; origin, drained, tasks_stopped)
end

"""
    ServiceLaunch(project, entry, role; args=[], env=Dict(), julia_args=``,
                  julia=Base.julia_cmd(), build=true, record=true, dir=nothing)

How to start one service process: `julia --project=project julia_args entry role args...`,
with `env` added to this process's environment. `entry` builds the
service's runtime and calls [`run_service`](@ref), which binds an ephemeral
port and announces the process to its launcher. `build=true` precompiles the
project in a separate process first, so its time is measured apart from the
start. `julia_args` are Julia options for both, such as `--threads=2,1` or
`--compile=min`. Logs and announcements go to `dir` (by default a new
temporary directory that is kept, since the process may outlive its launcher).

With `record=true` the process writes each method it compiles to a file in
`dir` (Julia's `--trace-compile`; [`LaunchedService`](@ref) names it as
`trace`). [`replace_service!`](@ref) builds the next process's package with
those methods if the package calls [`precompile_service`](@ref). A
`--trace-compile` in `julia_args` is used instead.

[`launch_service`](@ref) starts one; [`replace_service!`](@ref) starts one as
the candidate that replaces a running process.
"""
struct ServiceLaunch
    project::String
    entry::String
    role::String
    args::Vector{String}
    env::Vector{Pair{String,String}}
    julia_args::Cmd
    julia::Cmd
    build::Bool
    record::Bool
    dir::Union{Nothing,String}
end

function ServiceLaunch(project, entry, role; args=String[], env=Dict{String,String}(),
        julia_args::Cmd=``, julia::Cmd=Base.julia_cmd(), build::Bool=true,
        record::Bool=true, dir=nothing)
    project = abspath(String(project))
    entry = abspath(String(entry))
    ispath(project) || throw(ArgumentError("project $project does not exist"))
    isfile(entry) || throw(ArgumentError("entry script $entry does not exist"))
    pairs = Pair{String,String}[String(k) => String(v) for (k, v) in env]
    for name in (_SERVICE_ANNOUNCE_ENV, _SERVICE_TASKS_ENV, _SERVICE_BUILD_REPORT_ENV)
        any(p -> first(p) == name, pairs) && throw(ArgumentError("$name is set by the launch"))
    end
    ServiceLaunch(project, entry, string(role), String[string(a) for a in args], pairs,
        julia_args, julia, build, record, dir === nothing ? nothing : abspath(String(dir)))
end

function Base.show(io::IO, launch::ServiceLaunch)
    print(io, "ServiceLaunch(", repr(launch.project), ", ", repr(launch.entry), ", ",
        repr(launch.role), ")")
end

"""
    ServiceLaunchError

A [`launch_service`](@ref) that failed: `phase` (`:build`, `:start` or
`:bind`), a message, and the log of the failed process, if any.
"""
struct ServiceLaunchError <: Exception
    phase::Symbol
    msg::String
    log::Union{Nothing,String}
end

function _service_log_tail(log; lines::Integer=20)
    (log === nothing || !isfile(log)) && return ""
    text = split(read(log, String), '\n'; keepempty=false)
    join(text[max(1, end - lines + 1):end], '\n')
end

function Base.showerror(io::IO, err::ServiceLaunchError)
    print(io, "ServiceLaunchError at ", err.phase, ": ", err.msg)
    tail = _service_log_tail(err.log)
    isempty(tail) || print(io, "\nLast lines of ", err.log, ":\n", tail)
end

"""
    LaunchedService

A service process [`launch_service`](@ref) started: `service`, `origin`,
`generation`, `contract`, `manifest` (its manifest's contract hash), `pid`,
`process`, `log`, `timings` (seconds of `build`, `start` and `bind`; `build`
is `nothing` when skipped), `trace` (the file it writes the methods it compiles
to, or `nothing`) and `methods` (how many methods its package was built with
from the stored list, or `nothing`: see [`precompile_service`](@ref)).
[`stop_service!`](@ref) stops it.
"""
struct LaunchedService
    service::Symbol
    origin::String
    generation::String
    contract::String
    manifest::String
    pid::Int
    process::Base.Process
    log::String
    timings::NamedTuple{(:build, :start, :bind),Tuple{Union{Nothing,Float64},Float64,Float64}}
    trace::Union{Nothing,String}
    methods::Union{Nothing,_MethodCounts}
end

Base.show(io::IO, s::LaunchedService) = print(io, "LaunchedService(", repr(s.service), " at ",
    s.origin, ", generation ", s.generation, ", pid ", s.pid, ")")

# Processes this process launched, by origin, so a later replacement waits
# for its exit rather than polling a port.
const _SERVICE_LAUNCHED = Dict{String,Base.Process}()
const _SERVICE_LAUNCHED_LOCK = ReentrantLock()

# Kept after this process exits: a launched process may outlive its launcher.
_service_launch_dir(launch::ServiceLaunch) =
    launch.dir === nothing ? mktempdir(; prefix="htmxo-service-", cleanup=false) : mkpath(launch.dir)

function _service_launch_cmd(launch::ServiceLaunch, tail::Cmd)
    addenv(`$(launch.julia) --startup-file=no --project=$(launch.project) $(launch.julia_args) $tail`,
        launch.env...)
end

# Run `cmd` with its output in `log`; its exit code, or `nothing` when it was
# killed at `timeout`.
function _service_run_logged(cmd, log, timeout)
    process = open(io -> run(pipeline(cmd; stdout=io, stderr=io); wait=false), log, "w")
    if timedwait(() -> process_exited(process), timeout; pollint=0.05) !== :ok
        kill(process)
        wait(process)
        return nothing
    end
    _process_exit_code(process)
end

# Build the launch's project. `methods` is the old process's answer, whose list
# the build stores in the service's package first (`service_build.jl`).
function _service_build(launch::ServiceLaunch, dir, timeout; methods=nothing)
    stem = joinpath(dir, string(launch.role, "-build-", Random.randstring(8)))
    log, report = stem * ".log", stem * ".json"
    args = [report]
    if methods !== nothing
        write(stem * ".methods.jl", methods.list)
        append!(args, [methods.package, methods.service, stem * ".methods.jl",
            methods.changed ? "" : methods.source])
    end
    cmd = addenv(_service_launch_cmd(launch, `$(joinpath(@__DIR__, "service_build.jl")) $args`),
        _SERVICE_BUILD_REPORT_ENV => report)
    code = _service_run_logged(cmd, log, timeout)
    code == 0 || throw(ServiceLaunchError(:build, code === nothing ?
        "precompiling $(launch.project) took longer than $(timeout) s" :
        "precompiling $(launch.project) exited with code $code", log))
    log
end

function _service_spawn(launch::ServiceLaunch, dir; candidate::Bool=false, standby=nothing)
    stamp = Random.randstring(8)
    announce = joinpath(dir, string(launch.role, "-", stamp, ".json"))
    log = joinpath(dir, string(launch.role, "-", stamp, ".log"))
    before = ``
    if standby !== nothing
        open(announce * ".preload", "w") do io
            println(io, standby.idle_timeout)
            foreach(line -> println(io, line), standby.config)
        end
        before = `-L $(joinpath(@__DIR__, standby.script))`
    end
    trace = nothing
    if launch.record && !any(startswith("--trace-compile"), launch.julia_args.exec)
        trace = joinpath(dir, string(launch.role, "-", stamp, ".trace.jl"))
        before = `$before --trace-compile=$trace`
    end
    cmd = addenv(_service_launch_cmd(launch, `$before $(launch.entry) $(launch.role) $(launch.args)`),
        _SERVICE_ANNOUNCE_ENV => announce, _SERVICE_TASKS_ENV => candidate ? "wait" : "start")
    process = try
        open(io -> run(pipeline(cmd; stdout=io, stderr=io); wait=false), log, "w")
    catch err
        err isa Base.IOError || rethrow()
        throw(ServiceLaunchError(:start, sprint(showerror, err), log))
    end
    (; process, announce, log, trace, spawned_at=time())
end

"""
    ServiceStandby(launch::ServiceLaunch; preload=[], timeout=600, idle_timeout=600)

Start Julia and load HTMXObjects and the shared packages named in `preload`
before editing a service. Leave the service package out of `preload` and its
dependencies so the entry script can load the edited version. Preparation
waits up to `timeout` seconds. The child then waits up to `idle_timeout`
seconds for activation without binding a port or starting service tasks.

Pass the handle once as `launch` to [`replace_service!`](@ref). At `start`,
after any build, the child checks the project and shared sources for changes
and runs the original entry script. Prepare a new standby if those inputs
change. Call `close(standby)` in a `finally` block to stop an unused process,
including after an early failure. Closing an activated handle does nothing.
"""
mutable struct ServiceStandby
    launch::ServiceLaunch
    spawned::NamedTuple
    prepare::Float64
    lock::ReentrantLock
    used::Bool
end

Base.show(io::IO, standby::ServiceStandby) = print(io, "ServiceStandby(", standby.launch, ")")

_service_standby_times(timeout, idle_timeout) =
    for (name, value) in (("timeout", timeout), ("idle_timeout", idle_timeout))
        isfinite(Float64(value)) && Float64(value) > 0 ||
            throw(ArgumentError("$name must be finite and positive"))
    end

function ServiceStandby(launch::ServiceLaunch; preload=[], timeout::Real=600, idle_timeout::Real=600)
    _service_standby_times(timeout, idle_timeout)
    preload isa Union{Symbol,AbstractString} && throw(ArgumentError("preload must list package names"))
    packages = String[string(p) for p in preload]
    all(Base.isidentifier, packages) || throw(ArgumentError("preload must list package names"))
    _service_standby(launch, "service_standby.jl", packages, timeout, idle_timeout)
end

# Start `launch` with `script` loaded before its entry script, and wait until
# that says it is ready or exits.
function _service_standby(launch, script, config, timeout, idle_timeout)
    # Keep the build command paired with the arguments and environment
    # passed to this child, even if the original launch is edited later.
    spec = deepcopy(launch)
    started = time()
    spawned = _service_spawn(spec, _service_launch_dir(spec); candidate=true,
        standby=(; script, config, idle_timeout=Float64(idle_timeout)))
    try
        ready = spawned.announce * ".ready"
        timedwait(() -> isfile(ready) || process_exited(spawned.process), timeout; pollint=0.02)
        isfile(ready) || isfile(spawned.announce * ".quick") || throw(ServiceLaunchError(:start,
            process_exited(spawned.process) ? "the standby exited before preparation finished" :
            "preparing the standby took longer than $timeout s", spawned.log))
        ServiceStandby(spec, spawned, time() - started, ReentrantLock(), false)
    catch
        process_exited(spawned.process) || kill(spawned.process)
        wait(spawned.process)
        rethrow()
    end
end

function Base.close(standby::ServiceStandby)
    lock(standby.lock) do
        standby.used && return
        process = standby.spawned.process
        process_exited(process) || kill(process)
        wait(process)
        standby.used = true
    end
    nothing
end

function _service_activate(standby::ServiceStandby)
    lock(standby.lock) do
        spawned = standby.spawned
        standby.used && throw(ServiceLaunchError(:start, "the standby was already used or closed", nothing))
        process_exited(spawned.process) && throw(ServiceLaunchError(:start,
            "the standby expired or exited before activation", spawned.log))
        touch(spawned.announce * ".activate")
        standby.used = true
        # Split the child's start/bind clock at activation, excluding idle time.
        (; spawned..., spawned_at=time())
    end
end

"""
    ServiceQuickStart(launch::ServiceLaunch, package; built=nothing, timeout=600, idle_timeout=600)

Prepare a process that serves an edited `package` without building it: Julia
loads the image the package already has, then the functions that changed since,
and waits up to `idle_timeout` seconds. Pass the handle once as `launch` to
[`replace_service!`](@ref), which skips `build` and runs the entry script.

    quick = ServiceQuickStart(launch, :ReaderService)
    receipt = replace_service!(front, :reader; launch=isempty(quick.refused) ? quick : launch)

`changes` lists what was loaded. `refused` lists the reasons why only a full
build will do; the process has then exited. The source the image was built from
is compared with the package's present source, which may be in another
directory: `built` names the one the image was built in.

Changed and added functions are loaded, and added constants and types.
Everything else is refused: a changed or removed route or property, constant,
type or macro, a removed method (also one that an edit to a function's
arguments removes), a changed import or other expression, a new method for
another module's function, and other versions of the packages it depends on. A
changed function is refused too if it ran while the image was built, for example
to compute a constant, or if `__init__` can reach it by name. The package must
call [`precompile_service`](@ref), which records what ran.

An error while the changes are loaded throws a [`ServiceLaunchError`](@ref), and
nothing was replaced. The receipt's `quick` says that the process runs changed
functions on an earlier build: replace it again with `launch` for the full build.
Call `close(quick)` in a `finally` block to stop an unused process.
"""
struct ServiceQuickStart
    standby::ServiceStandby
    package::String
    changes::Vector{String}
    refused::Vector{String}
end

Base.show(io::IO, quick::ServiceQuickStart) = print(io, "ServiceQuickStart(", quick.standby.launch, ", ",
    repr(quick.package), "; ", isempty(quick.refused) ? "$(length(quick.changes)) changes" : "refused", ")")
Base.close(quick::ServiceQuickStart) = close(quick.standby)

function ServiceQuickStart(launch::ServiceLaunch, package::Union{Symbol,AbstractString}; built=nothing,
        timeout::Real=600, idle_timeout::Real=600)
    _service_standby_times(timeout, idle_timeout)
    package = String(package)
    Base.isidentifier(package) || throw(ArgumentError("package must be a package's name"))
    built = built === nothing ? "" : abspath(String(built))
    standby = _service_standby(launch, "service_quick_start.jl", [package, built], timeout, idle_timeout)
    changes, refused = String[], String[]
    for line in eachline(standby.spawned.announce * ".quick")
        kind, text = split(line, ' '; limit=2)
        push!(kind == "change" ? changes : refused, unescape_string(text))
    end
    isempty(refused) || close(standby)
    ServiceQuickStart(standby, package, changes, refused)
end

const _SERVICE_ANNOUNCEMENT_KEYS = ("schema", "service", "origin", "generation", "contract",
    "manifest", "pid", "entered_at", "bound_at")

function _service_await_announcement(spawned, timeout)
    timedwait(() -> isfile(spawned.announce) || process_exited(spawned.process), timeout;
        pollint=0.02)
    if isfile(spawned.announce)
        record = JSON.parse(read(spawned.announce, String))
        record isa AbstractDict && all(k -> haskey(record, k), _SERVICE_ANNOUNCEMENT_KEYS) &&
            record["schema"] == _SERVICE_LAUNCH_SCHEMA || begin
                kill(spawned.process)
                throw(ServiceLaunchError(:bind, "the announcement $(spawned.announce) is not a service launch record", spawned.log))
            end
        return record
    end
    process_exited(spawned.process) && throw(ServiceLaunchError(:bind,
        "the process exited with code $(_process_exit_code(spawned.process)) before announcing its origin", spawned.log))
    kill(spawned.process)
    throw(ServiceLaunchError(:bind, "the process announced no origin within $(timeout) s", spawned.log))
end

function _service_launched(spawned, record, build)
    detected = time()
    entered = Float64(record["entered_at"])
    origin = _service_origin(record["service"], record["origin"])
    lock(() -> (_SERVICE_LAUNCHED[origin] = spawned.process), _SERVICE_LAUNCHED_LOCK)
    LaunchedService(Symbol(record["service"]), origin, String(record["generation"]),
        String(record["contract"]), String(record["manifest"]), Int(record["pid"]),
        spawned.process, spawned.log,
        (; build, start=max(0.0, entered - spawned.spawned_at), bind=max(0.0, detected - entered)),
        spawned.trace, _service_announced_methods(get(record, "methods", nothing)))
end

_service_announced_methods(::Nothing) = nothing
_service_announced_methods(counts) =
    _MethodCounts(Tuple(Int(counts[string(k)]) for k in fieldnames(_MethodCounts)))

"""
    launch_service(launch::ServiceLaunch; timeout=600) -> LaunchedService

Start the process `launch` describes, precompiling its project first when
`launch.build`, and wait at most `timeout` seconds in all for it to announce
its origin. The process starts its tasks, if [`run_service`](@ref) was given
them. A failure throws a [`ServiceLaunchError`](@ref) naming the phase
and the log; a process that announced nothing in time is killed.
"""
function launch_service(launch::ServiceLaunch; timeout::Real=600)
    isfinite(timeout) && timeout > 0 || throw(ArgumentError("timeout must be finite and positive"))
    started = time()
    dir = _service_launch_dir(launch)
    build = nothing
    if launch.build
        _service_build(launch, dir, timeout)
        build = time() - started
    end
    spawned = _service_spawn(launch, dir)
    record = _service_await_announcement(spawned, max(1.0, timeout - (time() - started)))
    _service_launched(spawned, record, build)
end

# The process this replacement talks to: the service it replaces, the
# deployment credentials, the identity headers for the services' middleware,
# and the per-request timeout. It is also the owner of observation reads and
# of the candidate a `ready` callback probes.
struct _ReplaceContext
    name::Symbol
    token::String
    contract::String
    headers::Vector{Pair{String,String}}
    timeout::Float64
end

_service_credentials(ctx::_ReplaceContext, peer) = (ctx.token, ctx.contract, string(peer))
_service_identity_headers(::_ReplaceContext) = String[]

_service_http_timeouts(timeout) = pkgversion(HTTP) >= v"2" ?
    (; request_timeout=Float64(timeout), connect_timeout=min(10, ceil(Int, timeout))) :
    (; readtimeout=ceil(Int, timeout), connect_timeout=min(10, ceil(Int, timeout)))

function (candidate::_ServicePeerCandidate{_ReplaceContext})(req::HTTP.Request; timeout::Real=candidate.timeout)
    isfinite(timeout) && timeout > 0 || throw(ArgumentError("timeout must be finite and positive"))
    headers = Pair{String,String}[String(k) => String(v) for (k, v) in req.headers]
    for (k, v) in candidate.headers
        any(h -> lowercase(first(h)) == lowercase(k), headers) || push!(headers, k => v)
    end
    response = HTTP.request(req.method, candidate.origin * req.target, headers, req.body;
        status_exception=false, retry=false, redirect=false, decompress=false, cookies=false,
        _service_http_timeouts(timeout)...)
    HTTP.header(response, "X-HTMXO-Service-Generation", "") == candidate.generation ||
        return _service_text_response(502, "Service $(candidate.peer) generation mismatch.\n")
    response
end

# One authenticated request from this replacement: `status` and the parsed
# JSON or text body, or `unreachable` when no connection was made.
function _replace_request(ctx::_ReplaceContext, method, url, fields=nothing; timeout=ctx.timeout,
        caller=true)
    headers = copy(ctx.headers)
    append!(headers, ["X-HTMXO-Service-Token" => ctx.token, "X-HTMXO-Service-Contract" => ctx.contract])
    caller && append!(headers, ["X-HTMXO-Service-Caller" => string(ctx.name),
        "X-HTMXO-Service-Audience" => "private"])
    body = UInt8[]
    if fields !== nothing
        push!(headers, "Content-Type" => "application/x-www-form-urlencoded")
        body = Vector{UInt8}(HTTP.URIs.escapeuri([String(k) => String(v) for (k, v) in fields]))
    end
    response = try
        HTTP.request(method, url, headers, body; status_exception=false, retry=false,
            redirect=false, _service_http_timeouts(timeout)...)
    catch err
        # A reset counts as reached: the process may still be running.
        _service_transport_error(err) || rethrow()
        return (; status=nothing, value=nothing, unreachable=err isa HTTP.ConnectError,
            message=sprint(showerror, err))
    end
    text = String(response.body)
    value = startswith(HTTP.header(response, "Content-Type", ""), "application/json") ?
        (try JSON.parse(text) catch err; err isa ArgumentError || rethrow(); nothing end) : nothing
    (; status=response.status, value, unreachable=false, message=strip(text))
end

_replace_control(ctx, origin, fields; timeout=ctx.timeout) =
    _replace_request(ctx, "POST", origin * _SERVICE_CONTROL_PATH, fields; timeout)

# The methods the next build should compile, from the process it replaces: a
# `list` for the package it runs, `changed` when it says more than the list its
# own image was built from. `nothing` when the process gives none.
function _replace_methods(ctx, origin)
    r = _replace_control(ctx, origin, ["action" => "methods"]; timeout=max(60.0, ctx.timeout))
    r.status == 200 && r.value isa AbstractDict || return nothing
    (; package=String(r.value["package"]), service=string(ctx.name), changed=r.value["changed"] === true,
        source=String(r.value["source"]), statements=Int(r.value["statements"]), list=String(r.value["list"]))
end

# Without a build nothing has read the old process's list: the new process keeps
# it, and answers it to the next build with its own.
function _replace_hand_methods(ctx, old_origin, origin)
    methods = _replace_methods(ctx, old_origin)
    methods === nothing && return :unavailable
    r = _replace_control(ctx, origin, ["action" => "inherit_methods", "list" => methods.list];
        timeout=max(60.0, ctx.timeout))
    r.status == 200 ? :kept : :unavailable
end

_replace_refused(r) = r.status === nothing ? r.message : string("HTTP ", r.status, ": ", r.message)

"""
    RemoteFront(origin; path="/__htmxobjects/front")

A [`ServiceFront`](@ref) in another process, as a target of
[`replace_service!`](@ref): its target is read, switched and drained through
the routes [`mount_front_admin!`](@ref) mounts at `path`.
"""
struct RemoteFront
    origin::String
    path::String
end
RemoteFront(origin; path="/__htmxobjects/front") =
    RemoteFront(_service_origin(:front, origin), _front_literal_path(path))

"""
    RemoteRuntime(origin)

A [`ServiceRuntime`](@ref) in another process, as a target of
[`replace_service!`](@ref): its peer is read, switched and drained through the
control requests a process run by [`run_service`](@ref) answers.
"""
struct RemoteRuntime
    origin::String
end
RemoteRuntime(origin::AbstractString) = RemoteRuntime(_service_origin(:runtime, String(origin)))

const _ReplaceTarget = Union{ServiceFront,ServiceRuntime,RemoteFront,RemoteRuntime}

_replace_label(t::ServiceFront) = "front $(t.id)"
_replace_label(t::ServiceRuntime) = "runtime $(t.name)"
_replace_label(t::RemoteFront) = "front at $(t.origin)"
_replace_label(t::RemoteRuntime) = "runtime at $(t.origin)"

struct _ReplaceFailure <: Exception
    phase::Symbol
    msg::String
end

function _replace_current(t::ServiceFront, ctx)
    snapshot = front_target(t, ctx.name)
    (; origin=snapshot.origin, generation=snapshot.generation)
end

function _replace_current(t::ServiceRuntime, ctx)
    snapshot = service_peer(t, ctx.name)
    snapshot.configured || throw(_ReplaceFailure(:targets,
        "runtime $(t.name) has no endpoint for service $(ctx.name)"))
    (; origin=snapshot.origin, generation=snapshot.generation)
end

function _replace_remote_current(t, ctx, r)
    r.status == 200 && r.value isa AbstractDict && get(r.value, "configured", false) === true ||
        throw(_ReplaceFailure(:targets, "$(_replace_label(t)) did not report its target for $(ctx.name): $(_replace_refused(r))"))
    (; origin=String(r.value["origin"]), generation=r.value["generation"])
end

function _replace_current(t::RemoteFront, ctx)
    r = _replace_request(ctx, "GET", t.origin * t.path; caller=false)
    if r.status == 200 && r.value isa AbstractVector
        for entry in r.value
            entry isa AbstractDict && get(entry, "peer", nothing) == string(ctx.name) &&
                return _replace_remote_current(t, ctx, (; r..., value=entry))
        end
        throw(_ReplaceFailure(:targets, "$(_replace_label(t)) has no target for service $(ctx.name)"))
    end
    _replace_remote_current(t, ctx, r)
end

_replace_current(t::RemoteRuntime, ctx) = _replace_remote_current(t, ctx,
    _replace_control(ctx, t.origin, ["action" => "peer", "peer" => string(ctx.name)]))

# A switch's outcome: whether it switched, its status, and what the drain
# that follows needs to name the superseded target.
_replace_switched(result) = (; switched=result.switched, status=result.status, previous=result.previous)

function _replace_switch(t::ServiceFront, ctx, origin; expected_origin, candidate_generation, adopt_routes)
    _replace_switched(switch_front_target!(t, ctx.name, origin; headers=ctx.headers,
        timeout=ctx.timeout, expected_origin, candidate_generation, adopt_routes))
end

# A runtime keeps its plan: only the routes it forwards to a peer matter to it,
# and those are checked before the switch.
function _replace_switch(t::ServiceRuntime, ctx, origin; expected_origin, candidate_generation, adopt_routes)
    _replace_switched(switch_service_peer!(t, ctx.name, origin; headers=ctx.headers,
        timeout=ctx.timeout, expected_origin, candidate_generation))
end

function _replace_remote_switched(r)
    r.status == 200 && r.value isa AbstractDict ||
        return (; switched=false, status=r.status === nothing ? :unavailable : Symbol("http_$(r.status)"),
            previous=nothing, message=_replace_refused(r))
    previous = r.value["previous"]
    (; switched=r.value["switched"] === true, status=Symbol(r.value["status"]),
        previous=previous isa AbstractDict ? previous["generation"] : nothing)
end

_replace_switch_fields(ctx, origin, expected_origin, candidate_generation) = filter(p -> !isempty(last(p)), [
    "origin" => origin, "expected_origin" => expected_origin,
    "candidate_generation" => something(candidate_generation, ""), "timeout" => string(ctx.timeout)])

function _replace_switch(t::RemoteFront, ctx, origin; expected_origin, candidate_generation, adopt_routes)
    _replace_remote_switched(_replace_request(ctx, "POST", t.origin * t.path * "/switch",
        vcat(["service" => string(ctx.name)], adopt_routes ? ["adopt_routes" => "true"] : Pair{String,String}[],
            _replace_switch_fields(ctx, origin, expected_origin, candidate_generation));
        caller=false, timeout=(adopt_routes ? 3 : 2)ctx.timeout))
end

function _replace_switch(t::RemoteRuntime, ctx, origin; expected_origin, candidate_generation, adopt_routes)
    _replace_remote_switched(_replace_control(ctx, t.origin,
        vcat(["action" => "switch_peer", "peer" => string(ctx.name)],
             _replace_switch_fields(ctx, origin, expected_origin, candidate_generation));
        timeout=2ctx.timeout))
end

_replace_drain(t::ServiceFront, ctx, switched, timeout) =
    drain_front_target!(t, ctx.name; generation=switched.previous, timeout)
_replace_drain(t::ServiceRuntime, ctx, switched, timeout) =
    drain_service_peer!(t, ctx.name; generation=switched.previous, timeout)

function _replace_remote_drained(r)
    r.status == 200 && r.value isa AbstractDict && r.value["drained"] === true
end

_replace_drain_fields(switched, timeout) = filter(p -> !isempty(last(p)),
    ["generation" => something(switched.previous, ""), "timeout" => string(timeout)])

_replace_drain(t::RemoteFront, ctx, switched, timeout) = _replace_remote_drained(_replace_request(
    ctx, "POST", t.origin * t.path * "/drain", vcat(["service" => string(ctx.name)], _replace_drain_fields(switched, timeout));
    caller=false, timeout=timeout + ctx.timeout))
_replace_drain(t::RemoteRuntime, ctx, switched, timeout) = _replace_remote_drained(_replace_control(
    ctx, t.origin, vcat(["action" => "drain_peer", "peer" => string(ctx.name)], _replace_drain_fields(switched, timeout));
    timeout=timeout + ctx.timeout))

# What a runtime needs of a peer: the routes the two forward to each other, and
# the events they exchange.
function _check_routes(service::ServiceRuntime, peer, origin; headers, timeout)
    name = _service_peer_name(service, peer)
    _check_routes(service, name, origin; headers, timeout) do manifest
        slice, old = _service_slice(service.plan, service.name), _service_slice(service.plan, name).manifest
        find(m, key) = (i = findfirst(r -> _service_route_key(r) == key, m.routes); i === nothing ? nothing : m.routes[i])
        for (key, destination) in slice.forwards
            destination === name || continue
            route, before = find(manifest, key), find(old, key)
            route === nothing && throw(ArgumentError(
                "service $(service.name) forwards $(key[1]) $(key[2]) to $name, and the candidate no longer serves it"))
            (route.kind, route.params) == (before.kind, before.params) || throw(ArgumentError(
                "service $(service.name) forwards $(key[1]) $(key[2]) to $name, and the candidate defines it differently"))
        end
        # A service answers only the routes its own plan has the caller forward.
        accepted = _service_slice(service.plan, name).forwards
        for route in manifest.forwards
            route.destination === service.name && !haskey(accepted, _service_route_key(route)) && throw(ArgumentError(
                "the candidate forwards $(route.verb) $(route.path) to $(service.name), whose process does not accept it from $name"))
        end
        for r in service.plan.resources
            r.owner === name && service.name in r.listeners && !(r.name in manifest.owns) && throw(ArgumentError(
                "service $(service.name) listens to $(r.name), and the candidate no longer owns it"))
            r.owner === service.name && (name in r.listeners) != (r.name in manifest.subscribes) && throw(ArgumentError(
                "the candidate changes whether $name listens to $(r.name) of service $(service.name)"))
        end
        (; ok=true, error=nothing, changed=false, added=String[], removed=String[])
    end
end

# Ask a target whether it can switch to the process at `origin`. One in another
# process may give no answer, such as an HTMXObjects older than the question:
# then this is what it said instead.
_replace_check(t::Union{ServiceFront,ServiceRuntime}, ctx, origin) =
    _check_routes(t, ctx.name, origin; ctx.headers, ctx.timeout)
_replace_check(t::RemoteFront, ctx, origin) = _replace_remote_check(_replace_request(ctx, "POST",
    t.origin * t.path * "/check", ["service" => string(ctx.name), "origin" => origin,
    "timeout" => string(ctx.timeout)]; caller=false, timeout=2ctx.timeout))
_replace_check(t::RemoteRuntime, ctx, origin) = _replace_remote_check(_replace_control(ctx, t.origin,
    ["action" => "check_peer", "peer" => string(ctx.name), "origin" => origin,
     "timeout" => string(ctx.timeout)]; timeout=2ctx.timeout))
function _replace_remote_check(r)
    r.status == 200 && r.value isa AbstractDict && get(r.value, "ok", nothing) isa Bool || return _replace_refused(r)
    (; ok=r.value["ok"], error=r.value["error"], changed=r.value["changed"] === true,
        added=String.(r.value["added"]), removed=String.(r.value["removed"]))
end

_replace_warm(w::AbstractString) = ("GET", String(w), UInt8[])
_replace_warm(w::Pair) = (uppercase(string(first(w))), String(last(w)), UInt8[])
function _replace_warm(w::Tuple)
    2 <= length(w) <= 3 || throw(ArgumentError("a warm request is a path, a `verb => path` pair or a `(verb, path, body)` tuple"))
    (uppercase(string(w[1])), String(w[2]), length(w) == 3 ? w[3] : UInt8[])
end
_replace_warm(w) = throw(ArgumentError("a warm request is a path, a `verb => path` pair or a `(verb, path, body)` tuple; got $(repr(w))"))

# Waits at most `timeout` seconds for the process at `origin` to be gone: a
# process this one launched is awaited, another one polled until it refuses
# connections. Windows takes about two seconds to refuse one, so a shorter wait
# would never see it.
function _replace_await_gone(ctx, origin, timeout)
    process = lock(() -> get(_SERVICE_LAUNCHED, origin, nothing), _SERVICE_LAUNCHED_LOCK)
    gone = if process !== nothing
        timedwait(() -> process_exited(process), timeout; pollint=0.05) === :ok
    else
        timedwait(timeout; pollint=0.1) do
            _replace_request(ctx, "GET", origin * _SERVICE_OBSERVATIONS_PATH; timeout=min(10.0, ctx.timeout)).unreachable
        end === :ok
    end
    gone && lock(() -> delete!(_SERVICE_LAUNCHED, origin), _SERVICE_LAUNCHED_LOCK)
    gone
end

# Ask the process at `origin` to drain and exit, then wait for it to go.
function _replace_exit(ctx, origin; timeout, stream_grace, wait_timeout)
    r = _replace_control(ctx, origin, ["action" => "exit", "timeout" => string(timeout),
        "stream_grace" => string(stream_grace)])
    r.unreachable && return (; stopped=true, message="it was already gone")
    r.status == 202 || return (; stopped=false, message=_replace_refused(r))
    stopped = _replace_await_gone(ctx, origin, timeout + wait_timeout)
    (; stopped, message=stopped ? "" : "it had not exited $(timeout + wait_timeout) s after the request")
end

function _replace_stop_candidate!(ctx, spawned, origin; timeout, wait_timeout)
    spawned === nothing && return true
    process_exited(spawned.process) && return true
    if origin !== nothing
        _replace_exit(ctx, origin; timeout, stream_grace=min(1.0, timeout), wait_timeout).stopped &&
            process_exited(spawned.process) && return true
    end
    kill(spawned.process)
    timedwait(() -> process_exited(spawned.process), 10; pollint=0.05)
    origin === nothing || lock(() -> delete!(_SERVICE_LAUNCHED, origin), _SERVICE_LAUNCHED_LOCK)
    process_exited(spawned.process)
end

# Undo a replacement that failed before its commit: the old process restarts
# the tasks it stopped, the targets switch back, and the candidate stops. Tasks
# still stopping get another `task_timeout` to return before they restart;
# `false` reports tasks that could not be restarted. A candidate that keeps
# running stops its tasks first, so no task runs in both processes.
function _replace_rollback!(ctx, old, candidate, spawned, switched, stopped_old; drain_timeout,
        task_timeout, running=nothing)
    restarted = nothing
    if stopped_old in (:stopped, :stopping)
        returned = stopped_old === :stopped || begin
            r = _replace_control(ctx, old.origin, ["action" => "stop_tasks",
                "timeout" => string(task_timeout)]; timeout=task_timeout + ctx.timeout)
            r.status == 200 && r.value isa AbstractDict && r.value["stopped"] === true
        end
        if returned && running !== nothing
            r = _replace_control(ctx, candidate.origin, ["action" => "stop_tasks",
                "timeout" => string(task_timeout)]; timeout=task_timeout + ctx.timeout)
            returned = r.unreachable || r.status == 200 && r.value isa AbstractDict && r.value["stopped"] === true
        end
        restarted = returned && _replace_control(ctx, old.origin, ["action" => "start_tasks"]).status == 200
    end
    switched_back = map(reverse(switched)) do (t, before)
        result = try
            _replace_switch(t, ctx, old.origin; expected_origin=candidate.origin,
                candidate_generation=old.generation, before.adopt_routes)
        catch err
            err isa ArgumentError || _service_transport_error(err) || rethrow()
            (; switched=false, status=:error)
        end
        (; target=_replace_label(t), switched=result.switched, status=result.status)
    end
    timeout = min(Float64(drain_timeout), 5.0)
    candidate_stopped = if running === nothing
        _replace_stop_candidate!(ctx, spawned, candidate === nothing ? nothing : candidate.origin;
            timeout, wait_timeout=10.0)
    else
        running.stop_on_rollback && _replace_exit(ctx, running.origin; timeout,
            stream_grace=min(1.0, timeout), wait_timeout=10.0).stopped
    end
    (; switched_back, candidate_stopped, old_tasks_restarted=restarted)
end

"""
    RunningService(origin; stop_on_rollback=false)

A service process something else started, for example a service manager with
its own limits, as the `launch` of [`replace_service!`](@ref). It serves
[`run_service`](@ref) at `origin`. Start it with the environment variable
`HTMXO_SERVICE_TASKS=wait` when the service has tasks, so they wait for the
handover. A rollback leaves the process running, with its tasks stopped, or
asks it to exit when `stop_on_rollback=true`.

`origin` may be the address the targets use now: the service was restarted in
place, and they still expect the generation of the process that is gone.
"""
struct RunningService
    origin::String
    stop_on_rollback::Bool
end
RunningService(origin; stop_on_rollback::Bool=false) =
    RunningService(_service_origin(:candidate, origin), stop_on_rollback)

# The running process as a candidate, from its own observations.
function _replace_running(running::RunningService, ctx)
    observation = _service_observe_origin(ctx, ctx.name, running.origin; ctx.headers, ctx.timeout)
    observation.status === :ok || throw(_ReplaceFailure(:check,
        "the process at $(running.origin) reads $(observation.status)"))
    snapshot = observation.snapshot
    (; service=ctx.name, running.origin, generation=String(snapshot["generation"]), ctx.contract,
        manifest=String(snapshot["manifest"]))
end

_replace_candidate_methods(candidate::LaunchedService) = candidate.methods
_replace_candidate_methods(_) = nothing

const _REPLACE_PHASES = (:targets, :build, :start, :bind, :warm, :check, :switch, :handover,
    :drain, :stop)

"""
    replace_service!(targets, name; launch, token=nothing, contract=nothing,
                     headers=[], warm=[], ready=nothing, timeout=10, launch_timeout=600,
                     task_timeout=30, drain_timeout=30, stream_grace=min(5, drain_timeout),
                     stop_timeout=30) -> NamedTuple

Replace the process that serves service `name` with a new one, and return a
receipt. `targets` are the callers to switch, one or a collection: a
[`ServiceFront`](@ref) or [`ServiceRuntime`](@ref) in this process, or a
[`RemoteFront`](@ref) or [`RemoteRuntime`](@ref) in another. All of them must
send `name` to the same process now. That process is replaced.

Pass a [`ServiceLaunch`](@ref) to start a fresh process, or a prepared
[`ServiceStandby`](@ref) to activate its process at `start`. The latter
adds no preparation or idle time to `phases.total`. The receipt's `standby`
is `nothing` for a fresh launch, otherwise `prepare` seconds before the call
and `activate` seconds from activation to `run_service` (the `start` phase,
or `nothing` if the child never announced itself).

Pass a [`ServiceQuickStart`](@ref) to serve changed functions from the image an
earlier build left. It skips `build`, and the receipt's `quick` holds the
`package` and its `changes` (`nothing` for any other launch): the process
answers as the full build would, which should then replace it.

Pass a [`RunningService`](@ref) to switch to a process something else started.
It skips `build`, `start` and `bind`. If it serves at the address the targets
already use, the old process is gone: `handover` only starts tasks that wait,
`drain` and `stop` are skipped, and a target that switched is not switched back.

1. `targets`: read where each target sends `name`.
2. `build`: when the launch specifies `build=true`, ask the old process which
   methods it had to compile, store that list in the service's package and
   precompile the project. A package that calls [`precompile_service`](@ref)
   compiles the list into its image.
3. `start` and `bind`: start the candidate (see [`launch_service`](@ref)) and
   wait for its announcement.
4. `warm`: send the `warm` requests to the candidate (a path, `verb => path`
   or `(verb, path, body)`, with `headers`); a failed connection or a 5xx
   answer fails the phase.
5. `check`: read the candidate's observations (`token`, `contract`): it must
   accept requests and report the announced generation. Every target says
   whether it can switch to it: a front, whether the candidate's routes compose
   with the other services'; a runtime, whether the routes it exchanges with
   `name` still fit its plan. Then `ready(candidate)` must
   return `true`; `candidate(method, target; headers, body)` sends a request
   to the candidate alone, as for [`switch_service_peer!`](@ref).
6. `switch`: switch every target to the candidate, each guarded by the old
   origin and pinned to the candidate's generation. A front takes over changed
   routes in the same step; requests already sent finish at the old process.
7. `handover`: the old process stops the service's tasks, and waits up to
   `task_timeout` for them to return; only then the candidate starts them. An
   old process that refuses connections runs no tasks.
8. `drain`: wait up to `drain_timeout` for requests already sent to the old
   process.
9. `stop`: ask the old process to drain and exit (`drain_timeout`,
   `stream_grace`), then wait up to `stop_timeout` more for it to be gone. If
   this replacement launched a process without a build, the new process first
   takes over the list of methods, for the next build.

A failure up to and including `handover` rolls back: the old process restarts
the tasks it stopped, the targets switch back, and the candidate is stopped.
Tasks that were still stopping get another `task_timeout` to return first;
`rollback.old_tasks_restarted` is `false` when they could not be restarted.
After the handover the candidate serves and owns the tasks, so an incomplete
`drain` or `stop` is reported but not undone.

The receipt has `service`, `outcome` (`:replaced`, `:rolled_back`, or
`:incomplete` when a process restarted in place was not switched in everywhere
or could not start its tasks; the call can be repeated),
`failed_phase`, `error`, `old` (origin and generation), `new` (the
[`LaunchedService`](@ref) once it announced itself, else `nothing`; after a
rollback it has been stopped; for a [`RunningService`](@ref) its `service`,
`origin`, `generation`, `contract` and `manifest`),
`phases` (seconds per phase, `nothing` when not reached, and `total`),
`targets` (each target's label and switch status), `routes` (`added` and
`removed` in the fronts, as `"GET /path"`; `nothing` before `check`), `tasks` (`stopped_old`,
`started`), `drained`, `stopped`, `methods` and `rollback` (what was restored).
`methods` is `nothing` unless the candidate's package calls
[`precompile_service`](@ref). Otherwise it counts the stored list's statements
in the candidate's image (`compiled`, of which `renamed` name a closure an edit
renumbered; `skipped`, which this build could not compile; `rejected`, which
are no `precompile` statement), and its `list` is `:updated` or `:unchanged` by
this build, `:kept` when there was no build and the new process holds the old
one's list for the next, `:unavailable` when the old process answered none or the
new one could not take it, or `nothing` when the replacement ended before that.
Arguments are checked before anything starts; an invalid one throws.
"""
function replace_service!(targets, name; launch::Union{ServiceLaunch,ServiceStandby,ServiceQuickStart,RunningService},
        token=nothing, contract=nothing,
        headers=[], warm=[], ready=nothing, timeout::Real=10, launch_timeout::Real=600,
        task_timeout::Real=30, drain_timeout::Real=30, stream_grace::Real=min(5, drain_timeout),
        stop_timeout::Real=30)
    targets = targets isa _ReplaceTarget ? _ReplaceTarget[targets] : _ReplaceTarget[t for t in targets]
    isempty(targets) && throw(ArgumentError("replace_service! needs at least one target"))
    for (label, value) in (("timeout", timeout), ("launch_timeout", launch_timeout))
        isfinite(value) && value > 0 || throw(ArgumentError("$label must be finite and positive"))
    end
    for (label, value) in (("task_timeout", task_timeout), ("drain_timeout", drain_timeout),
            ("stop_timeout", stop_timeout))
        isfinite(value) && value >= 0 || throw(ArgumentError("$label must be finite and nonnegative"))
    end
    isfinite(stream_grace) && 0 <= stream_grace <= drain_timeout ||
        throw(ArgumentError("stream_grace must be between 0 and drain_timeout"))
    local_targets = [t for t in targets if t isa Union{ServiceFront,ServiceRuntime}]
    token = token === nothing ? (isempty(local_targets) ? nothing : first(local_targets).token) : String(token)
    contract = contract === nothing ? (isempty(local_targets) ? nothing : first(local_targets).contract) : String(contract)
    (token === nothing || contract === nothing) && throw(ArgumentError(
        "pass token and contract: no target in this process supplies them"))
    for t in local_targets
        t.token == token && t.contract == contract || throw(ArgumentError(
            "$(_replace_label(t)) uses another deployment token or contract"))
    end
    header_pairs = Pair{String,String}[String(k) => String(v) for (k, v) in headers]
    any(h -> _service_header(first(h)), header_pairs) &&
        throw(ArgumentError("headers must not contain reserved service headers"))
    warm_requests = [_replace_warm(w) for w in warm]
    ctx = _ReplaceContext(Symbol(name), token, contract, header_pairs, Float64(timeout))
    for t in local_targets
        _service_slice(t.plan, ctx.name)
    end

    quick = launch isa ServiceQuickStart ? launch : nothing
    quick === nothing || isempty(quick.refused) || throw(ArgumentError(
        "$(quick.package) needs a full build: $(join(quick.refused, "; "))"))
    standby = quick !== nothing ? quick.standby : launch isa ServiceStandby ? launch : nothing
    running = launch isa RunningService ? launch : nothing
    spec = standby === nothing ? launch : standby.launch
    started = time()
    phases = Dict{Symbol,Float64}()
    current = Ref(:targets)
    function phase(f, key)
        current[] = key
        t0 = time()
        try
            f()
        finally
            phases[key] = get(phases, key, 0.0) + time() - t0
        end
    end
    fail(msg) = throw(_ReplaceFailure(current[], msg))

    old = (; origin=nothing, generation=nothing)
    candidate = spawned = nothing
    switched = Tuple{_ReplaceTarget,Any}[]
    statuses = Dict{Int,Symbol}()
    stopped_old = nothing
    started_tasks = Symbol[]
    drained = stopped = nothing
    rollback = nothing
    listed = routes = nothing
    adopts = falses(length(targets))
    failed_phase = message = nothing
    committed = in_place = incomplete = false
    try
        old_origin, pinned = phase(:targets) do
            currents = [_replace_current(t, ctx) for t in targets]
            origins = unique(c.origin for c in currents)
            length(origins) == 1 || fail(string("the targets send ", ctx.name,
                " to different processes: ", join(origins, ", ")))
            (only(origins), unique(String[c.generation for c in currents if c.generation !== nothing]))
        end
        old = (; old..., origin=old_origin)
        if running === nothing
            dir = standby === nothing ? _service_launch_dir(spec) : dirname(standby.spawned.log)
            deadline = time() + launch_timeout
            if spec.build && quick === nothing
                listed = phase(:build) do
                    methods = _replace_methods(ctx, old_origin)
                    # A process that compiled nothing leaves nothing to store.
                    store = methods !== nothing && methods.statements > 0
                    try
                        _service_build(spec, dir, launch_timeout; methods=store ? methods : nothing)
                    catch err
                        err isa ServiceLaunchError || rethrow()
                        fail(sprint(showerror, err))
                    end
                    methods === nothing ? :unavailable : methods.changed ? :updated : :unchanged
                end
            end
            spawned = phase(:start) do
                try
                    standby === nothing ? _service_spawn(spec, dir; candidate=true) : _service_activate(standby)
                catch err
                    err isa ServiceLaunchError || rethrow()
                    fail(sprint(showerror, err))
                end
            end
            record = phase(:bind) do
                try
                    _service_await_announcement(spawned, max(1.0, deadline - time()))
                catch err
                    err isa ServiceLaunchError || rethrow()
                    fail(sprint(showerror, err))
                end
            end
            candidate = _service_launched(spawned, record, nothing)::LaunchedService
            # The child's own clock splits the wait: Julia's start and the
            # packages' load up to `run_service`, then the bind and announcement.
            phases[:start] += candidate.timings.start
            phases[:bind] = max(0.0, phases[:bind] - candidate.timings.start)
            candidate.service === ctx.name || fail("the launched process runs service $(candidate.service), not $(ctx.name)")
        else
            # The process at the old address is the candidate: the one it
            # replaced is gone, and only the targets still know its generation.
            in_place = running.origin == old_origin
            in_place && length(pinned) == 1 && (old = (; old..., generation=only(pinned)))
            candidate = phase(() -> _replace_running(running, ctx), :check)
        end
        probe = _ServicePeerCandidate(ctx, ctx.name, candidate.origin, candidate.generation,
            (; status=:launched), header_pairs, Float64(timeout))
        phase(:warm) do
            for (verb, target, body) in warm_requests
                response = try
                    probe(verb, target; body)
                catch err
                    _service_transport_error(err) || rethrow()
                    fail("warm request $verb $target failed: $(sprint(showerror, err))")
                end
                response.status >= 500 && fail("warm request $verb $target answered $(response.status)")
            end
        end
        old_snapshot, candidate_tasks = phase(:check) do
            candidate.contract == contract || fail(string("the candidate announced contract ",
                repr(candidate.contract), ", not ", repr(contract)))
            observation = _service_observe_origin(ctx, ctx.name, candidate.origin;
                headers=header_pairs, timeout)
            observation.status === :ok || fail("the candidate's observations read $(observation.status)")
            snapshot = observation.snapshot
            snapshot["accepting"] === true || fail("the candidate does not accept requests")
            snapshot["generation"] == candidate.generation || fail("the candidate reports another generation")
            old_snapshot = if in_place
                nothing
            else
                previous = _service_observe_origin(ctx, ctx.name, old_origin; headers=header_pairs, timeout)
                previous.status === :ok ? previous.snapshot : nothing
            end
            tasks = snapshot["tasks"]
            if running !== nothing && any(t -> t["state"] in ("running", "stopping"), tasks)
                in_place || fail(
                    "the candidate already runs the service's tasks; start it with $_SERVICE_TASKS_ENV=wait")
                tasks = []
            end
            old_snapshot === nothing || (old = (; old..., generation=old_snapshot["generation"]))
            added, removed = String[], String[]
            for (i, t) in enumerate(targets)
                checked = _replace_check(t, ctx, candidate.origin)
                if checked isa AbstractString
                    # It may not know how to take over other routes, so there must be none.
                    same = old_snapshot === nothing ? !in_place : old_snapshot["manifest"] == candidate.manifest
                    same || fail(string(_replace_label(t),
                        " did not say whether it can take over the candidate's routes, which needs HTMXObjects 0.1.320: ",
                        checked))
                    continue
                end
                checked.ok || fail(string(_replace_label(t), " cannot switch to the candidate: ", checked.error))
                adopts[i] = checked.changed
                union!(added, checked.added)
                union!(removed, checked.removed)
            end
            routes = (; added, removed)
            if ready !== nothing
                ok = ready(_ServicePeerCandidate(ctx, ctx.name, candidate.origin,
                    candidate.generation, observation, header_pairs, Float64(timeout)))
                ok isa Bool || fail("ready returned $(repr(ok)), not a Bool")
                ok || fail("ready(candidate) returned false")
            end
            (old_snapshot, tasks)
        end
        phase(:switch) do
            for (i, t) in enumerate(targets)
                result = _replace_switch(t, ctx, candidate.origin; expected_origin=old_origin,
                    candidate_generation=candidate.generation, adopt_routes=adopts[i])
                statuses[i] = result.status
                result.switched || fail(string(_replace_label(t), " refused the switch: ",
                    result.status, hasproperty(result, :message) ? " ($(result.message))" : ""))
                push!(switched, (t, (; result..., adopt_routes=adopts[i])))
            end
        end
        phase(:handover) do
            isempty(candidate_tasks) && return
            r = in_place ? (; unreachable=true) : _replace_control(ctx, old_origin, ["action" => "stop_tasks",
                "timeout" => string(task_timeout)]; timeout=task_timeout + timeout)
            if r.unreachable
                stopped_old = :unreachable
            elseif r.status == 404
                # Not `running`: that is the process this call was given, which the
                # rollback reads.
                old_runs_tasks = old_snapshot === nothing ? true :
                    any(t -> t["state"] in ("running", "stopping"), old_snapshot["tasks"])
                old_runs_tasks && fail("the old process runs tasks and takes no control requests")
                stopped_old = :none
            elseif r.status == 200 && r.value isa AbstractDict
                stopped_old = r.value["stopped"] === true ? :stopped : :stopping
                stopped_old === :stopped || fail("the old process's tasks did not stop within $(task_timeout) s")
            else
                fail("the old process refused to stop its tasks: $(_replace_refused(r))")
            end
            r = _replace_control(ctx, candidate.origin, ["action" => "start_tasks"])
            r.status == 200 && r.value isa AbstractDict ||
                fail("the candidate could not start its tasks: $(_replace_refused(r))")
            append!(started_tasks, Symbol.(r.value["started"]))
        end
        # The candidate serves and owns the tasks: what follows is reported,
        # never undone.
        committed = true
        # A process restarted in place left no other one to drain or stop.
        in_place || (drained = phase(:drain) do
            all(_replace_drain(t, ctx, result, drain_timeout) for (t, result) in switched)
        end)
        drained === false && ((failed_phase, message) = (:drain,
            "requests to the old process were still running after $(drain_timeout) s"))
        in_place || listed !== nothing || _replace_candidate_methods(candidate) === nothing ||
            (listed = phase(() -> _replace_hand_methods(ctx, old_origin, candidate.origin), :stop))
        in_place || (stopped = phase(:stop) do
            ended = _replace_exit(ctx, old_origin; timeout=drain_timeout, stream_grace,
                wait_timeout=stop_timeout)
            ended.stopped || ((failed_phase, message) = (:stop, "the old process did not stop: $(ended.message)"))
            ended.stopped
        end)
    catch err
        if committed
            err isa InterruptException && rethrow()
            failed_phase = current[]
            message = sprint(showerror, err)
            current[] === :drain ? (drained = false) : (stopped = false)
        else
            failed_phase = err isa _ReplaceFailure ? err.phase : current[]
            message = err isa _ReplaceFailure ? err.msg : sprint(showerror, err)
            # No process is left to switch back to once a target moved on.
            incomplete = in_place && !isempty(switched)
            incomplete || (rollback = _replace_rollback!(ctx, old, candidate, spawned, switched, stopped_old;
                drain_timeout, task_timeout, running))
            err isa InterruptException && rethrow()
        end
    end
    (; service=ctx.name, outcome=incomplete ? :incomplete : rollback === nothing ? :replaced : :rolled_back,
        failed_phase, error=message, old, new=candidate,
        standby=standby === nothing ? nothing :
            (; prepare=standby.prepare, activate=candidate === nothing ? nothing : phases[:start]),
        quick=quick === nothing ? nothing : (; quick.package, quick.changes),
        phases=NamedTuple{(_REPLACE_PHASES..., :total)}((
            (get(phases, key, nothing) for key in _REPLACE_PHASES)..., time() - started)),
        targets=[(; target=_replace_label(t), switched=any(s -> first(s) === t, switched),
            status=get(statuses, i, nothing)) for (i, t) in enumerate(targets)],
        routes, tasks=(; stopped_old, started=started_tasks), drained, stopped,
        methods=(methods = _replace_candidate_methods(candidate)) === nothing ? nothing :
            (; list=listed, methods...),
        rollback)
end

"""
    stop_service!(service::LaunchedService; token, contract, headers=[], timeout=30,
                  stream_grace=min(5, timeout), wait_timeout=30) -> Bool

Ask a process [`launch_service`](@ref) started to drain and exit, as
[`replace_service!`](@ref) does for the process it replaces; wait at most
`timeout + wait_timeout` seconds, then kill it. Returns whether it exited on
its own.
"""
function stop_service!(service::LaunchedService; token, contract, headers=[], timeout::Real=30,
        stream_grace::Real=min(5, timeout), wait_timeout::Real=30)
    ctx = _ReplaceContext(service.service, String(token), String(contract),
        Pair{String,String}[String(k) => String(v) for (k, v) in headers], 10.0)
    process_exited(service.process) && return true
    exited = _replace_exit(ctx, service.origin; timeout, stream_grace, wait_timeout).stopped &&
        process_exited(service.process)
    exited && return true
    kill(service.process)
    timedwait(() -> process_exited(service.process), 10; pollint=0.05)
    lock(() -> delete!(_SERVICE_LAUNCHED, service.origin), _SERVICE_LAUNCHED_LOCK)
    false
end
