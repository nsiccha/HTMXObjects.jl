# Service restart benchmark

How long does a KB-sized HTMXObjects service take from a one-line edit to a
verified changed response? This harness generates service packages of a chosen
size, edits one line, rebuilds and restarts the service, switches a long-lived
control service over to it, and times every phase on the way.

## Files

| File | Role |
| --- | --- |
| `generate.jl` | Writes a shared-core package (`SharedCore`) and one package per slice (`Slice30k`, …), deterministic for the same arguments |
| `setup.jl` | Generates the packages, copies a base environment and develops them there, compiles everything once (nothing is timed) |
| `server.jl` | One service process: loads the slice, builds its `ServiceRuntime`, optionally warms up, binds, and writes its phase stamps to `ready.json` |
| `run.jl` | The driver and the long-lived control service: per variant and repetition, edit → build → start → first requests → `switch_service_peer!` → verified probe → stop the old process |
| `summarize.jl` | Turns the JSON-lines samples into one Markdown table per slice (median [min–max] per phase) |
| `job.sh` | All of the above in one held run |

## Running it

`BASE_ENV` is any resolved environment in which HTMXObjects loads, for example
a consumer environment that develops this checkout. On a fleet host take one
compute token for the whole run:

```sh
CORE=27000 SLICES="Slice30k=30000" REPS=3 \
  kb-acquire-compute-token --why '<what it is for>' [lane flags] -- \
  bash benchmark/service_restart/job.sh BASE_ENV benchmark/service_restart/out/30k
```

`job.sh` writes `setup.log`, `run.log`, `results.jsonl` (every sample, error and
setup record, each with the host load at that moment) and `summary.md` to the
output directory. `VARIANTS=image,standby,…` restricts the variants (the
runtime-only variants need `image`, whose build they reuse). `run.jl` builds
with `JULIA_IMAGE_THREADS` set to `--image-threads` (default
`$KB_COMPUTE_CPUS`).

To split the variants over several held runs, give each run `WORK=DIR`: the
first run with that directory generates, develops and compiles everything (with
the `--pkgimages=no` caches too) and writes `DIR/setup.done`; a later run with
the same `CORE` and `SLICES` prints `SETUP_REUSED` and starts measuring at
once. Runs that may be measured side by side each need their own `DIR`.

A run of a size takes 20–60 minutes plus its queue wait, longer than an agent
session's background command lives. Start it detached (`setsid`, with the
compute token taken inside), so that neither the session's end nor a background
time limit stops it, and watch its exit marker.

## What is generated

The code imitates the KnowledgeBase's route code: `@htmx` bundles of about 20
routes mounted with `@include`, every route delegating to a page function,
pages composing sections, sections composing table/group/card/form/stats
renderers and two 40–50-line composites (dashboard, timeline), and those
calling small leaf helpers (badges, summaries, text-to-HTML, timestamps, JSON
metadata, validation, grouping, filtering). Every helper is reachable from some
route, so a full request workload compiles all of it. Each slice mounts the
shared core's routes and adds a `/probe` route that returns the edited marker
and the process id.

| Ratio | KB `src/` + `packages/` (2026-12-14, 471k lines) | Generated slice |
| --- | --- | --- |
| routes per 1k lines | 1.4 | 1.8–1.9 |
| top-level `function`s per 1k lines | 23 | 45–46 |
| comment lines | 28% | 29% |

The generated code is denser in routes and functions than the KB, so per-line
compile costs here lean pessimistic. With `--core 27000`, `SharedCore` has
27.9k lines and 52 routes; `Slice30k` 31.2k lines and 57 routes, `Slice75k`
77.6k lines and 150 routes (each besides the core's routes it mounts).

The one-line edit is `src/marker.jl` (`probe_marker() = "rev-…"`); `src/workload.jl`
holds the precompile workload level (`const WORKLOAD = :none | :routes |
:requests`) and, for the per-module variants, a
`Base.Experimental.@compiler_options` line.

## Phases (columns of `summary.md`)

| Column | Meaning |
| --- | --- |
| build | Wall time of `Base.compilecache` for the slice alone in a fresh julia (shared core and HTMXObjects unchanged and already compiled) |
| start | Launch to the first line of `server.jl` (julia's own start) |
| deps | `using HTMXObjects; import SharedCore` |
| slice load | `using Slice…` (from its image, from source, or in a pre-started standby) |
| runtime | Constructing the slice's `ServiceRuntime` (`service_plan` included) |
| warm | Startup warm-up before binding (`precompile_routes!`, or every GET route once in process) |
| bind | `serve(runtime; async=true)` |
| launch→ready | Launch (or standby `go`) to `ready.json` as the driver sees it |
| 1st page / JSON / detail / post | First request of each representative route, sent to the candidate directly |
| warm page | The same page again |
| switch | `switch_service_peer!(control, :front, candidate; ready=…)` with a ready check through the control service |
| switch again | The same switch once more (the candidate has answered the ready check once) |
| verify | The control service's `/probe`, checked for the edited marker and the candidate's pid |
| edit→verified | Edit to verified changed response, including build and the direct first requests |
| …without warm-up reqs | The same without the direct first requests: build + launch→ready + switch + verify |

## Variants

| Variant | Build | Process | Startup warm-up |
| --- | --- | --- | --- |
| `image` | slice image | `-t1,1` | none |
| `startup_routes` | reuses `image`'s | `-t1,1` | `precompile_routes!` |
| `startup_requests` | reuses `image`'s | `-t1,1` | every GET route once, in process |
| `standby` | reuses `image`'s | pre-started with dependencies loaded; `using Slice…` on `go` | none |
| `compile_min` | reuses `image`'s | `--compile=min` | none |
| `standby_compile_min` | reuses `image`'s | pre-started standby with `--compile=min` | none |
| `threads4` | reuses `image`'s | `-t4,1` | none |
| `image_threads1` | slice image, `JULIA_IMAGE_THREADS=1` | `-t1,1` | none |
| `workload_routes` | slice image with `precompile_routes!` in `@compile_workload` | `-t1,1` | none |
| `workload_requests` | slice image with every GET route requested in `@compile_workload` | `-t1,1` | none |
| `no_pkgimages` | `--pkgimages=no` cache | `--pkgimages=no` | none |
| `source` | none: the slice is `include`d as a plain module | `-t1,1` | none |
| `source_compile_min` | none: `include`d as a plain module | `--compile=min` | none |
| `module_compile_min` | slice image with `@compiler_options compile=min infer=false` in the slice module | `-t1,1` | none |
| `module_optimize0` | slice image with `@compiler_options optimize=0` in the slice module | `-t1,1` | none |
| `compiled_existing` | reuses `image`'s | `--compiled-modules=existing` (Julia 1.11+ only; omitted on Julia 1.10) | none |

Variants are interleaved inside one run and rotated per repetition, so their
ratios compare under the same host load; absolute times depend on the host and
its load, which every sample records.
