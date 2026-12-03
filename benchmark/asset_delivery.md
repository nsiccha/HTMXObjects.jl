# Retained asset encodings

`asset_delivery.jl` measures a synthetic work-queue shell with all 100 master/detail
rows, a draft textarea and a PDF panel. It never loads an application database.
Run it in a test consumer environment containing this checkout and Treebars:

```sh
julia --startup-file=no --project=<test-env> benchmark/asset_delivery.jl
```

The baseline drops the private encoding hint after the vendor handler and uses
the existing per-request CodecZlib path. The candidate retains one lazy gzip
representation per retained asset. Both paths construct fresh response bodies
and headers and run the same negotiation, middleware and framing code. The
benchmark checks decoded bytes, encoded lengths and immutable cache headers.
It alternates the order of baseline/candidate trials over 21 paired samples.

The direct cycle covers the full runtime catalog. The HTTP cycle requests the
shell's eager resources through `serve()`, sequentially over loopback. URLs in
inert math and syntax templates are excluded. HTTP allocations include the
client and server in the same process. This measures resource delivery, not
browser parsing, layout, interaction latency or an application's route work.

## Recorded run, 2026-12-03

Base source: `8c10bcb619dced1bfbe27dfda43604de3ec6a996`, plus this change.
Linux x86_64, Julia 1.10.12, four Julia threads sharing a one-CPU job quota.
The host was busy (8 logical CPUs, load 11.26 at admission and 14.15 at exit).
Timings below are observations with substantial scheduling noise, not a
page-load speed guarantee. Allocations provide the clearer comparison.

| Cycle | Baseline median | Retained median | Baseline allocations | Retained allocations |
| --- | ---: | ---: | ---: | ---: |
| Full runtime catalog | 61.995 ms | 1.365 ms | 17,402,723 B | 1,887,776 B |
| 51 eager resources through HTTP | 95.666 ms | 74.791 ms | 16,480,992 B | 3,820,928 B |

HTTP allocation reduction was 76.8%; direct-cycle reduction was 89.2%.
HTTP minimum/maximum timings were 32.722/364.009 ms for baseline and
11.560/416.654 ms for retained encodings. The first encoding of the full
catalog, with compilation excluded, took 40.481 ms and allocated 19,359,395 B;
its retained gzip strings occupied 480,841 payload bytes. Vendor encodings and
object overhead are additional. Small and non-text assets are not compressed;
incompressible assets retain only an empty sentinel.

| Synthetic shell | HTML bytes | Gzip bytes |
| --- | ---: | ---: |
| Inline runtime | 809,757 | 210,139 |
| Linked runtime | 160,711 | 31,148 |

The linked shell has 51 eager resource URLs, totaling 818,368 identity bytes
and 247,279 transmitted body bytes after eligible compression. First-view
shell plus resources therefore totals 278,427 compressed/body bytes, excluding
headers. A browser retaining those immutable resources needs no repeat resource
requests on a subsequent page. Linking also introduces independent blocking
scripts on the first view: the smaller HTML alone establishes no first-view win.
The encoding cache itself changes neither requests nor transferred bytes.

The run used HTTP 2.17.1 and CodecZlib 0.7.9, with HTMX 1.4.7
(`f8c2376e18e3aeab72ff20418652a1bc7a0c91e9`), DynamicObjects 0.5.57
(`13f0ebc0a3a7dc9632560b85d05af767f8895cc1`), Treebars 0.1.12
(`1e52b7845eb8033697e6a3884210ceba47ddc5c2`), PrecompileTools 1.4.0
(`e1198b45970f68eb507df5088696ce49684c7eff`) and SelectiveTests 0.1.1
(`0ab7f733778dc2f0158d4208c1b72581c1eb6ec5`).

The associated selective gate ran `asset_encoding.jl`, `runtime_assets.jl`,
`linked_runtime.jl` and `serve_compression.jl` with `HTMXO_BROWSER_TESTS=1`:
1,243 checks passed, including three Chrome fixtures. This is a focused result,
not a full-suite verdict. It covers byte parity, middleware mutation, conditional
requests, gzip negotiation, concurrent readers, provider replacement, static
exports, browser cache reuse, HTMX swaps and streamed responses.
