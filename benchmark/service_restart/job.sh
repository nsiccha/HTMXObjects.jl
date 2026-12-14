#!/usr/bin/env bash
# Full benchmark in one held run: setup, then run.jl per slice, then summarize.
#
#   bash benchmark/service_restart/job.sh BASE_ENV OUTDIR
#
# Environment (all optional):
#   CORE=27000                              shared-core lines
#   SLICES="Slice30k=30000 Slice75k=75000"  slices to generate and time, in order
#   REPS=3                                  repetitions per variant
#   VARIANTS=image,source,...               subset of run.jl's variants (default all)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
base=$(cd "$1" && pwd)
out=$(mkdir -p "$2" && cd "$2" && pwd)
core=${CORE:-27000}
slices=${SLICES:-"Slice30k=30000 Slice75k=75000"}
reps=${REPS:-3}
export OPENBLAS_NUM_THREADS=1
work=$(mktemp -d "${TMPDIR:-/tmp}/srbench.XXXXXX")
echo "JOB host=$(hostname) cpus=${KB_COMPUTE_CPUS:-?} nproc=$(nproc) load=$(cut -d' ' -f1-3 /proc/loadavg) work=$work"
genargs=(--core "$core")
for s in $slices; do genargs+=(--slice "$s"); done
noimage=--noimage
[[ -n "${VARIANTS:-}" && "$VARIANTS" != *no_pkgimages* ]] && noimage=
julia --startup-file=no "$here/setup.jl" "$work" "$base" "${genargs[@]}" $noimage 2>&1 | tee "$out/setup.log"
for s in $slices; do
  name=${s%%=*}
  variants=()
  [[ -n "${VARIANTS:-}" ]] && variants=(--variants "$VARIANTS")
  julia --startup-file=no -t1,1 --project="$work/env" "$here/run.jl" --work "$work" --slice "$name" \
    --reps "$reps" --out "$out/results.jsonl" "${variants[@]}" 2>&1 | tee -a "$out/run.log"
done
julia --startup-file=no --project="$work/env" "$here/summarize.jl" "$out/results.jsonl" | tee "$out/summary.md"
echo "JOB_DONE load=$(cut -d' ' -f1-3 /proc/loadavg)"
