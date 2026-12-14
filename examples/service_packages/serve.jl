# Each service process loads only its own package (and SharedCore):
#
#   julia --project=ENV serve.jl manifest ROLE MANIFEST_DIR
#   julia --project=ENV serve.jl run ROLE PORT MANIFEST_DIR CONTROL_DIR [WRITER_URL]
#
# `manifest` writes ROLE's manifest, as a deployment's build step would.
# `run` composes the plan from every manifest in MANIFEST_DIR, without loading
# the other services' code, then serves ROLE until CONTROL_DIR/drain appears.
# ROLE is writer or reader. Set HTMXO_SERVICE_TOKEN in the environment.
using HTMXObjects
import JSON

const PACKAGES = Dict("writer" => :WriterService, "reader" => :ReaderService)
mode, role = ARGS[1], ARGS[2]
haskey(PACKAGES, role) || error("ROLE must be writer or reader, got $(repr(role))")
const package = PACKAGES[role]
@eval using $package
const service = getfield(Main, package)

function receipt(dir, name, value)
    temporary = joinpath(dir, name * ".tmp")
    write(temporary, JSON.json(value))
    mv(temporary, joinpath(dir, name); force=true)
end

if mode == "manifest"
    write_service_manifest(joinpath(ARGS[3], role * ".json"), service.manifest())
elseif mode == "run"
    port, manifests, control = parse(Int, ARGS[3]), ARGS[4], ARGS[5]
    plan = service_plan([read_service_manifest(joinpath(manifests, file))
                         for file in sort!(readdir(manifests)) if endswith(file, ".json")])
    root = role == "writer" ? service.Writer() : service.Reader()
    # One retained root per process, so the writer's stream outlives each request.
    provider = RootProvider(; scope=:job, key=_ -> role, retention=RootRetention(; max_entries=1))
    runtime = ServiceRuntime(plan, Symbol(role), root; root_provider=provider,
        endpoints=length(ARGS) == 6 ? Dict(:writer => ARGS[6]) : Dict(),
        token=ENV["HTMXO_SERVICE_TOKEN"], contract="service-packages/v1")
    server = serve(runtime; port, async=true, parallel=:interactive,
        runtime_tracking=false, access_log=nothing, operation_log=nothing)
    receipt(control, "ready.json", (; pid=getpid(), generation=runtime.generation,
        manifest=service_manifest(runtime).manifest.contract,
        loaded=sort!([string(m) for m in (:SharedCore, :WriterService, :ReaderService)
                      if Base.root_module_exists(Base.PkgId(Base.identify_package(string(m)).uuid, string(m)))])))
    try
        while !isfile(joinpath(control, "drain"))
            sleep(0.02)
        end
        receipt(control, "drain.json", (; drained=drain_service!(runtime; timeout=30)))
    finally
        close(server)
    end
else
    error("mode must be manifest or run, got $(repr(mode))")
end
