module ReplaceExample

using HTMXObjects
using HTMXObjects.DynamicObjects.Treebars: replace_file
import HTTP
import JSON

# The counter's data lives in a directory, so a replacement process finds it:
# `values.txt` gets one line per added value; `summary.json` is rewritten by
# the compactor task alone; `owners.txt` records each compactor run with its
# process id, so two processes running it at once would show.
values_path(dir) = joinpath(dir, "values.txt")
summary_path(dir) = joinpath(dir, "summary.json")
owners_path(dir) = joinpath(dir, "owners.txt")

append_line(path, line) = open(io -> println(io, line), path, "a")
read_values(dir) = isfile(values_path(dir)) ? parse.(Int, readlines(values_path(dir))) : Int[]

@htmx struct Application
    data_dir::String
    release::String
    @fresh @get status() = JSONResponse((; pid=getpid(), release))
    @post add(; value::Int) = begin
        append_line(values_path(data_dir), value)
        JSONResponse((; value, pid=getpid()))
    end
    @fresh @get total() = JSONResponse((; total=sum(read_values(data_dir); init=0), pid=getpid()))
    @fresh @get report() = begin
        response = dispatch(:GET, "/total"; headers=["Accept" => "application/json"])
        response.status == 200 || return response
        counted = JSON.parse(String(response.body))
        "Total $(counted["total"]), counted by process $(counted["pid"])."
    end
end

# The counter owns the journal and runs its compactor; the pages service asks
# it for the total.
plan() = service_plan(Application, [
    ServiceSlice(:counter; routes=[:status, :add, :total], owns=[:journal],
        tasks=[:compactor => :journal]),
    ServiceSlice(:pages; routes=[:report], forwards=[:total => :counter]),
]; resources=[:journal => [:add, :total]])

const CONTRACT = "replace-example/v1"
const IDENTITY = ["X-Actor", "X-Request-ID"]

function runtime(name; data_dir, token, endpoints=Dict{Symbol,String}(),
        release=get(ENV, "REPLACE_EXAMPLE_RELEASE", "1"), middleware=[])
    actor = next -> req -> isempty(HTTP.header(req, "X-Actor", "")) ? HTTP.Response(401) : next(req)
    ServiceRuntime(plan(), name, Application(data_dir, release); token, contract=CONTRACT,
        endpoints, identity_headers=IDENTITY, middleware=[actor; middleware])
end

# Rewrites the summary every 50 ms until the service asks it to stop.
function compactor(data_dir)
    () -> begin
        append_line(owners_path(data_dir), "start $(getpid()) $(time())")
        try
            while service_task_sleep(0.05)
                values = read_values(data_dir)
                # Readers see the old or the new summary, never none or part
                # of one. (`mv(tmp, path; force=true)` can remove the old file
                # first.)
                summary = (; total=sum(values; init=0), count=length(values), pid=getpid(), at=time())
                replace_file(tmp -> write(tmp, JSON.json(summary)), summary_path(data_dir))
            end
        finally
            append_line(owners_path(data_dir), "stop $(getpid()) $(time())")
        end
    end
end

tasks(data_dir) = [:compactor => compactor(data_dir)]

end
