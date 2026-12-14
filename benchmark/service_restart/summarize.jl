# Summarize run.jl samples: per slice and variant, median [min–max] of each phase.
#
#   julia --startup-file=no --project=WORK/env summarize.jl results.jsonl...
#
# Prints a Markdown table per slice. Times are seconds. `n` counts samples;
# errors are listed after the tables.
using HTMXObjects
const JSON = HTMXObjects.JSON

med(xs) = (s = sort(xs); n = length(s); isodd(n) ? s[cld(n, 2)] : (s[n ÷ 2] + s[n ÷ 2 + 1]) / 2)
fmt(x) = x >= 10 ? string(round(Int, x)) : x >= 1 ? string(round(x; digits=1)) : string(round(x; digits=2))
cell(xs) = isempty(xs) ? "–" : length(xs) == 1 ? fmt(only(xs)) :
    string(fmt(med(xs)), " [", fmt(minimum(xs)), "–", fmt(maximum(xs)), "]")

const COLUMNS = [
    ("build", r -> r["build_wall"]),
    ("start", r -> r["process_start"]),
    ("deps", r -> r["deps_load"]),
    ("slice load", r -> r["slice_load"]),
    ("runtime", r -> r["runtime"]),
    ("warm", r -> r["warm"]),
    ("bind", r -> r["bind"]),
    ("launch→ready", r -> r["launch_to_ready"]),
    ("1st page", r -> r["requests"][1]["seconds"]),
    ("1st JSON", r -> length(r["requests"]) >= 3 ? r["requests"][3]["seconds"] : NaN),
    ("1st detail", r -> length(r["requests"]) >= 5 ? r["requests"][5]["seconds"] : NaN),
    ("1st post", r -> r["requests"][end - 1]["seconds"]),
    ("warm page", r -> r["requests"][2]["seconds"]),
    ("all 1st reqs", r -> r["first_requests_total"]),
    ("switch", r -> r["switch"]),
    ("switch again", r -> haskey(r, "switch_warm") ? r["switch_warm"] : NaN),
    ("verify", r -> r["verify"]),
    ("edit→verified", r -> r["edit_to_verified"]),
    ("…without warm-up reqs", r -> r["edit_to_verified_no_warmup_requests"]),
]

function main(files)
    samples = Dict{String,Vector{Any}}()
    setups = Any[]
    errors = Any[]
    order = String[]
    for f in files, line in eachline(f)
        isempty(strip(line)) && continue
        r = JSON.parse(line)
        if r["kind"] == "sample"
            key = string(r["slice"], " ", r["variant"])
            haskey(samples, key) || push!(order, key)
            push!(get!(Vector{Any}, samples, key), r)
        elseif r["kind"] == "setup"
            push!(setups, r)
        else
            push!(errors, r)
        end
    end
    for s in setups
        println("- setup ", s["slice"], ": julia ", s["julia"], " on ", s["host"], ", ", s["cpus"],
            " image threads, initial build ", fmt(s["initial_build"]["wall"]), " s, empty julia ",
            fmt(s["julia_noop"]), " s, control's first switch ", fmt(s["first_switch_s"]), " s, load ", s["load"])
    end
    println()
    for slice in unique(first.(split.(order, " ")))
        println("### ", slice, "\n")
        println("| variant | n | ", join(first.(COLUMNS), " | "), " |")
        println("|", repeat("---|", length(COLUMNS) + 2))
        for key in order
            startswith(key, slice * " ") || continue
            rs = samples[key]
            vals = [filter(!isnan, Float64[f(r) for r in rs]) for (_, f) in COLUMNS]
            println("| ", split(key, " ")[2], " | ", length(rs), " | ", join(cell.(vals), " | "), " |")
        end
        loads = [parse(Float64, split(r["load_before"])[1]) for k in order if startswith(k, slice * " ") for r in samples[k]]
        isempty(loads) || println("\n1-minute load during samples: ", cell(loads), "\n")
    end
    for e in errors
        println("- ERROR ", e["slice"], " ", e["variant"], " rep ", e["rep"], ": ", first(e["error"], 300))
    end
end

main(ARGS)
