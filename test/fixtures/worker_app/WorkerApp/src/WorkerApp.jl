# A real package, because DynamicObjects' worker loads the package that defines
# the root object's type: an `@htmx` struct in a test module cannot be sent to
# a worker. Every value names the process that computed it.
module WorkerApp

using HTMXObjects
import HTMXObjects: h
import Treebars

# Record when this package actually loads, even if no job has been submitted.
function __init__()
    dir = get(ENV, "HTMXO_TEST_WORKER_LAUNCH_DIR", nothing)
    dir === nothing && return
    path = joinpath(dir, string(getpid()))
    options = Base.JLOptions()
    open(path * ".tmp", "w") do io
        println(io, Threads.nthreads(:default))
        println(io, Threads.nthreads(:interactive))
        println(io, options.nmarkthreads)
        println(io, Int(options.heap_size_hint))
    end
    mv(path * ".tmp", path)
end

@htmx struct ParamChild
    @param (; dataset, data_version, tags, level, optional, note) = __parent__
    @param child::Int = 3
    @queued @get results(; method::String="pathfinder") =
        h.p("pid=$(getpid()) dataset=$dataset version=$data_version tags=$(join(tags, ',')) child=$child method=$method level=$level optional=$optional")
    @queued @post results(; method::String="pathfinder") =
        h.p("pid=$(getpid()) dataset=$dataset version=$data_version tags=$(join(tags, ',')) child=$child method=$method note=$(repr(note))")
end

@htmx struct UploadApp
    @param file::Upload
    @queued @post received() =
        h.p("pid=$(getpid()) name=$(file.filename) data=$(String(copy(file.data)))")
end

@htmx struct ParamApp
    @param dataset::String = "default"
    @param data_version::Int = 0
    @param tags::Vector{String} = ["default"]
    @param level::Int = 1
    @options(level) = [1, 2]
    @param enabled::Bool = false
    @param optional::Int = 4
    @param note::Union{Nothing,String} = "default"
    @relevant(optional) = enabled
    @include fit = ParamChild()
    @include nested = begin
        @include deeper = begin
            @queued @get results() =
                h.p("pid=$(getpid()) dataset=$dataset version=$data_version tags=$(join(tags, ','))")
        end
    end
end

# What a body sees of the answer it serves: the page's language, the reader's
# audience and whether it is written for a report, which a worker must bind as
# the requesting process has them.
seen() = "lang=$(something(HTMXObjects.page_lang(), "none")) audience=$(HTMXObjects._AUDIENCE[]) " *
    "report=$(HTMXObjects.page_report())"

# A progress tree that a body draws itself, in the words the app declares for its
# language.
function own_tree()
    node = Treebars.initialize_progress!(:state; description="")
    Treebars.update_progress!(node, DynamicObjects.progress_notes(:loading_packages; packages="WorkerApp"))
    texts = only(t for t in HTMXObjects.page_progress_texts() if t.locale === :de)
    Treebars.htmx_render(node; texts)
end

@htmx struct App
    __lang__ = "de"
    __progress_texts__ = (Treebars.treebar_texts(:en),
        Treebars.treebar_texts(:de, DynamicObjects.progress_notes => (loading_packages = "Simulator startet",)))
    "Heavy read that draws a progress tree of its own"
    @queued @get drawn() = h.div(h.p("drawn pid=$(getpid())"), own_tree(); id="drawn")
    "Heavy read, computed where the job queue places it"
    @queued @get heavy(; n::Int=1) = h.p("heavy pid=$(getpid()) n=$(n) $(seen())"; id="heavy")
    "Heavy read that sends a part ahead, then waits for a gate file before it finishes"
    @queued @get ahead(; gate::String="") = begin
        send_ahead(h.p("ahead-part pid=$(getpid())"; id="part"))
        while !isempty(gate) && !isfile(gate)
            sleep(0.05)
        end
        built = Ref(false)
        send_ahead() do
            built[] = true
            h.p("lazy-part pid=$(getpid())")
        end
        while !isempty(gate) && !isfile(gate * ".finish")
            sleep(0.05)
        end
        h.p("ahead-done pid=$(getpid()) built=$(built[])"; id="done")
    end
    "Heavy read that keeps a part of its answer, then waits for a gate file"
    @queued @get kept(; gate::String="") = begin
        send_ahead("kept-part pid=$(getpid())"; keep=true)
        while !isempty(gate) && !isfile(gate)
            sleep(0.05)
        end
        "kept-done pid=$(getpid())"
    end
    "Light read, always here"
    @get light() = h.p("light pid=$(getpid()) $(seen())"; id="light")
end

# Types of the app's own that a parameter fault holds, in `allowed` and in `type`.
@enum Colour red green
struct Millis
    value::Int
end
Base.parse(::Type{Millis}, text::AbstractString) = Millis(parse(Int, text))

# Refusals raised inside a computation, which runs in the worker with `workers=1`.
@htmx struct FaultApp
    @param fit::String = "good"
    @options(fit) = ["good", "better"]
    @param n::Int = 1
    @param must::Int
    @param colour::Colour = red
    @param wait::Millis = Millis(1)
    scenario = n == 0 ? throw(CallerFault(400, "new subjects need at least 1 subject, got 0")) : n
    "A fresh route whose non-route property raises the fault"
    @queued @fresh @get timecourse() = h.p("timecourse pid=$(getpid()) scenario=$scenario")
    "A fresh route reading a parameter outside its options"
    @queued @fresh @get options() = h.p("options pid=$(getpid()) fit=$fit")
    "A memoized route raising the fault in its own body"
    @queued @get memoized(; k::Int=1) = k == 0 ? throw(CallerFault(404, "unknown k 0")) : h.p("memoized pid=$(getpid()) k=$k")
    "A required parameter that is missing"
    @queued @fresh @get required() = h.p("required $must")
    "A value the declared type rejects, and a value outside the app's own Enum and parsed type"
    @queued @fresh @get typed() = h.p("typed pid=$(getpid()) n=$n colour=$colour wait=$(wait.value)")
    "An unmarked route reading a @queued property that raises the fault"
    @queued heavy_probe(k::Int) = k == 0 ? throw(CallerFault(409, "probe 0 is refused")) : (; pid=getpid(), k)
    @fresh @get probe(; k::Int=1) = h.p("probe $(heavy_probe(k))")
    "A server fault"
    @queued @fresh @get boom() = error("server fault in the body")
end

# A server fault whose cause the page shows (`__show_error_cause__`): one whose
# exception crosses to the requesting process, and one that holds the app, so
# it cannot.
struct HeldFault <: Exception
    app::Any
end
Base.showerror(io::IO, ::HeldFault) = print(io, "HeldFault: the held fault's message")

@htmx struct ShownFaultApp
    __show_error_cause__ = true
    "A server fault"
    @queued @fresh @get boom() = error("server fault shown\nits second line")
    "A server fault that cannot cross"
    @queued @fresh @get held() = throw(HeldFault(__self__))
    "A caller fault about one input"
    @queued @fresh @get param_fault() = throw(CallerFault(400, "the regimen does not parse"; param=:regimen))
end

# A list of records read in the worker process: each record typed by the app
# as it answers that record, under the request's other inputs.
@htmx struct RecordsWorkerApp
    @param basis::String = "typical"
    @param age::Float64 = 50.0
    @relevant(age) = basis == "typical"
    @param scenarios::Records = Records(:age; label="Scenario")
    "Ages"
    @queued @fresh @get ages() = h.p("ages pid=$(getpid()) ", join((string(s.label, "=", s.age) for s in scenarios), ","))
end

# Links and a form a body builds from its own object, which carry what the
# request set (snag `query-url-in-a-w-b1bfa0bb`): mounted, as an app mounts a
# view of its fit, with parameters of its own and its parent's.
@htmx struct LinkChild
    @param (; dataset, level) = __parent__
    @param cursor::Int = 1
    @queued @get links(; band::String="low") = h.div(
        h.p("links pid=$(getpid())"),
        h.a("report"; id="report", href=query_url(__self__/"report/$band", __self__; force=false)),
        h.a("next"; id="next", href=query_url(__self__; cursor=cursor + 1)),
        h.form(; id="form")(hidden_inputs(__self__; skip=[:level])...),
        get_form(__self__/"links"; obj=__self__, cursor=1),
    )
end

@htmx struct LinkApp
    @param dataset::String = "default"
    @param level::Int = 1
    @include sweep = LinkChild()
end

# An `__error__` hook reads the fault through `unwrap_error`, as the docs say.
@htmx struct FaultHookApp
    __error__(err) = begin
        fault = unwrap_error(err)
        fault isa CallerFault ? h.p("hook saw CallerFault status=$(fault.status) message=$(fault.message)") :
            h.p("hook saw $(typeof(fault))")
    end
    @queued @fresh @get hooked() = throw(CallerFault(422, "hooked fault"))
end

# A model shared by route roots, as in an app that serves both live pages and reports.
const EXPORT_FIT_RUNS = Threads.Atomic{Int}(0)
@dynamicstruct struct ExportModel
    fit(key::Int) = (; key, run=Threads.atomic_add!(EXPORT_FIT_RUNS, 1) + 1)
end
const EXPORT_MODEL = ExportModel()

function export_fit(key)
    result = EXPORT_MODEL.fit(key)
    h.p("fit=$(result.key) run=$(result.run)")
end
function export_census(key)
    held = any(DynamicObjects.mem_cache_entries(EXPORT_MODEL)) do entry
        entry.property === :fit && entry.role === :derived && entry.value.key == key
    end
    h.p("pid=$(getpid()) held=$held")
end

@htmx struct ExportLifetimeApp
    __page__(content) = content
    @fresh @direct @get app_fit(key::Int, embed::Int) = export_fit(key)
    @fresh @queued @get worker_fit(key::Int, embed::Int) = export_fit(key)
    @fresh @direct @get app_census(key::Int) = export_census(key)
    @fresh @queued @get worker_census(key::Int) = export_census(key)
end

end
