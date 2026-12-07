# Performance evidence and next measurements

Reviewed October 2, 2026; entries updated December 6. This index organizes the native performance records;
the review itself produced no new benchmarks or image renders. The latest
implementation and verification reports describe the recorded working tree,
including uncommitted work. They do not establish what a published app contains.

Use [development status](../development/native-macos.md#verification-summary)
for the latest completed checks and their omissions,
[native contracts](https://github.com/athoma28/Film-Scan-Converter/blob/main/native/README.md)
for behavior, and the [roadmap](../improvements/MacOS-Native-Roadmap.md) for
priority. Start new collection with the
[measurement runbook](../development/data-collection-optimization-target-discovery.md)
and current commands in the
[test guide](https://github.com/athoma28/Film-Scan-Converter/blob/main/tests/README.md).

## Latest implementation and decisions

| Record | Status and useful evidence | Limit |
|---|---|---|
| [December 6 X-Trans demosaic stage splitting](xtrans-stage-split-2026-12-06.md) | Each X-Trans demosaic stage runs across a wavefront diagonal's tiles in checked 32-row bands. Three-pass demosaic medians fell from 1.13–1.15 s to 0.76–0.77 s and C-41 export medians by 12.5–13.5% on three scans. 4000px inspect decodes took 29–30% less time. Stage digests, JPEGs, preview pixels and the serial oracle match | One Mac and one X-Trans CFA layout; Spotlight indexing ran during collection in both arms. Preview timings cover the decoder only |
| [December 6 CPU correction bands and proxy resizing](correction-bands-2026-12-06.md) | Up to eight workers claim smaller correction bands without per-stage waits; nearest-neighbour proxies copy rows from precomputed column offsets. 17.8–18.5% lower C-41 correction medians on three scans, identical JPEGs and unchanged peak footprint | One Mac and one neutral C-41 export workload; preview-sized timings cover engine work only. A paper-black hoist and unrolled grading masks were measured and rejected |
| [November 28 RAW decode and slider work](decode-slider-2026-11-28.md) | CFA-phase locality, vectorized RGB16 copy and coalesced gesture diagnostics. Frozen release comparisons verify exact decoded pixels and lower setter time. | One primary X-Trans timing frame and programmatic Exposure/Contrast replays. Preview publication and compositor delivery vary. |
| [November 20 standard-image decoding](../development/native-macos.md#november-20-2026-standard-image-decoding-and-raw-compatibility) | Full-size and bounded JPEG decoding with matched pixel hashes, orientation checks and peak resident memory | The 24-file decoder probe excludes app scheduling and screen presentation |
| [November 20 large-roll navigation](../development/native-macos.md#november-20-2026-large-rolls-and-white-balance) | Two sidebar thumbnail workers, cached roll paths and indexed stack membership. Matched 24-RAW imports and selection bursts | App-model publication on one Mac. Sidebar completion and selected-preview latency are timed separately. |
| [October 22 first-load edits and interaction](first-load-interaction-2026-10-22.md) | Pending classification survives early looks, reset and geometry edits; native-window replay records all Fit/100% cases | Workflow correctness and instrumented interaction evidence. The November 20 follow-up traces the native curve-pointer focus failure |
| [October 14 geometry and RAW sharpening](geometry-iso-work-2026-10-14.md) | Combined rotation/flip and frame/aspect avoid full-image intermediates; low-ISO RAW sharpening uses bounded row bands with exact original pixels | 28.2%/47.9% geometry-stage and 83.8–85.7% ISO-stage reductions in bounded workloads; variable complete-export timings do not establish a general export gain |
| [October 14 edit responsiveness](edit-responsiveness-2026-10-14.md) | Pending quick previews survive keyboard/numeric gesture completion; inspector observation and collapsed controls avoid unrelated work | Continuous native-window replay measures model publication; incomplete baseline capture prevents a complete compositor comparison |
| [October 12 UI follow-up](ui-follow-up-2026-10-12.md) | Curve editing, export cancellation and adaptive action layouts; direct dust-overlay bitmap packing | Overlay stage timings exclude native input, presentation and process memory; no photographic repair-quality claim |
| [October 12 UI consistency and work reuse](ui-work-reuse-2026-10-12.md) | Native wheel/curve/framing corrections, completed preset-tile reuse, and mask-only brush preparation with exact-output guards | Synthetic stage timings exclude pointer input, mask display, process memory, and compositor latency; appearance captures cover settled minimum-size layouts |
| [October 12 non-JPEG export](non-jpeg-export-2026-10-12.md) | Fixed Average PNG filter: 20.9–27.1% lower writer medians and 6.2–11.8% lower complete-export medians; exact 16-bit pixels, five preferences, unchanged TIFF and rejected DNG pointer trial | Three 40 MP X-Trans scans through one C-41 profile; warm filesystem; engine timing excludes app queue/UI; PNG file sizes change by −0.061% to +0.496% |
| [October 11 first detailed cached gesture](detailed-cached-revisit-2026-10-11.md) | Bracketed two-RAW CPU viewport collection: first-revisit publication medians 90.6 ms versus 308.3–311.8 ms; 18 full/overview/detail oracle sets | Three pairs per process; higher physical retention; full release refinement still about one second; broader source cohorts, no isolated causal, Fit, continuous-drag or screen claim |
| [October 11 eight-RAW byte policy](sustained-byte-capacity-2026-10-11.md) | 32 switches, full-session loss below depth eight and a zero pre-simulation pressure-drop count under the normal 3 GiB policy; exact reuse guards and recovery/release | Unexposed admission reservations; no exact capacity ceiling, older-code comparison or OS-pressure claim; unusually low physical readings preserved without attribution |
| [October 11 CPU cached revisit](cpu-revisit-preparation-2026-10-11.md) | Session-owned full/proxy preparation removes a 187–261 ms first-edit penalty in a bracketed two-RAW workload; 30 exact full CPU outputs and cache/pressure/release guards | 15.3–20.9% lower model-publication medians for a CPU geometry fallback; substantially higher settled physical footprint; no general capacity or screen-latency gain |
| [October 11 sustained RAW navigation](sustained-preview-2026-10-11.md) | Eight loops, 24 count-limit evictions, exact revisit pixels, current edits/Original, simulated pressure and verified model release | Single collection; every retained-canvas publication still needed one full decode/correction; residual physical footprint; no OS-pressure, capacity or improvement claim |
| [October 10 three-RAW JPEG export](jpeg-three-export-2026-10-10.md) | Exact X-Trans homogeneity reordering; 32.4–34.3% lower export medians, 45 identical JPEGs, five preferred-look checks, and rejected CPU trials | Three 40 MP X-Trans scans using the same C-41 profile and warm filesystem pages; engine export timing excludes app queue/UI |
| [October 10 JPEG export](jpeg-export-2026-10-10.md) | Bounded parallel photographic conversion; identical full-resolution JPEGs and all five preferred-look replays | Correction-stage gain on one C-41 RAW; strong machine drift prevents a general total-export multiplier |
| [October 2 implementation](implementation-2026-10-02.md) | Exact CPU density lookup, thumbnail workers/shared RAW metadata, two-pass dust closing, resident stack reference, bounded DNG packing, and render invalidation checks implemented; matched baseline/candidate/recheck records | One RAW-derived CPU source, synthetic dust/I/O cases, eight landscape thumbnail inputs; no end-to-end screen or general export-throughput claim |
| [October 2 discovery](opportunities-2026-10-02.md) | Historical source audit leading to that implementation; straightforward parallel RGBA8 packing measured and rejected | Its six ranked implementation items are completed follow-ups, not a current to-do list |
| [September 28 CPU follow-up](cpu-point-work-2026-09-28.md) | Scalar initial conversion and correction at the requested overview size; matching full/detail/overview and branch hashes | Quieter-machine repeatability remains open; contended additional-frame timings excluded |
| [September 27 implementation](implementation-2026-09-27.md) | Prepared CPU state, CPU viewport path, deferred RGBA backing, auxiliary workers, independent export writers | First geometry warp excluded from CPU timings; deferred allocation and writer overlap are not measured sustained-memory or throughput gains |

The October 2 report records a bounded CPU density-render improvement and a
synthetic dust-detector improvement. DNG evidence supports a transient writer
peak reduction; variable writer/stack timings do not establish general
throughput gains. The November 20 comparison adds thumbnail concurrency and
selected-preview publication timings. Native input-to-screen latency during
large-roll navigation remains open.

## Measurement questions still open

These are scoped questions for choosing a future experiment. They are not
authorization to implement every candidate or change final quality/defaults.
Select one with the runbook's stopping rule and the roadmap's priorities.

| Question | Existing evidence | Smallest useful next measurement |
|---|---|---|
| How does large-roll navigation feel on screen? | November 20 records 24-RAW import and rapid-selection publication times, completed thumbnail times, and abandoned draft decodes | Measure native input-to-screen latency and compare additional roll sizes, camera models, and slower storage |
| How much obsolete rendering remains during rapid selection/geometry changes? | October 2 context-invalidation tests preserve single-worker draining and point-edit publication | Correlate invalidated-stage counts, completed-but-unused work, and latest-preview latency in CPU fallback navigation |
| How far does the cached CPU preparation benefit transfer? | [Committed edits](cpu-revisit-preparation-2026-10-11.md) and [first detailed gestures](detailed-cached-revisit-2026-10-11.md) show bounded two-RAW CPU benefits with higher physical retention; the [eight-RAW collection](sustained-byte-capacity-2026-10-11.md) records eviction under the normal byte policy | Other photographs/machines and continuous gestures with physical/release guards; separate native input and screen presentation from model publication |
| Can initial photographic conversion improve further? | October 10 bounded workers; [December 6 band scheduling](correction-bands-2026-12-06.md) removed per-stage waits. Its sample profile attributes the remaining stage mainly to `pow`, `exp10`, `tanh`, `log` and `exp` in the density-print and tone models | Exact options are mostly spent. Measure whether a separately validated, non-exact approximation is acceptable before trying one; the eight-worker limit is a separate policy question |
| What limits the staged X-Trans demosaic now? | [December 6 stage splitting](xtrans-stage-split-2026-12-06.md) split each tile's stages across workers. In the same digest runs, eight workers took about 0.75 s against 4.7–4.9 s for the serial oracle, about 6.3 times faster. 16-row bands matched 32-row bands; 64-row bands were 3% slower | Measure per-stage barrier waits and efficiency-core use before changing band size or the eight-worker bound; keep stage digests and the serial oracle |
| How does parallel low-ISO sharpening transfer to other decode workloads? | [October 14 comparison](geometry-iso-work-2026-10-14.md) preserves three X-T5 RAWs exactly and reduces the ISO stage; high-ISO denoising is unchanged | Other cameras and concurrent preview decodes, with stage identity, cancellation, total latency and physical-memory guards |
| Can the remaining export writers improve further? | [October 12 PNG implementation](non-jpeg-export-2026-10-12.md) reduces fixed-filter work; DNG pointer packing saved only 2–5 ms and was rejected; default uncompressed TIFF writing was about 0.11 s | Other PNG content/machines and compressed TIFF writing with exact samples/profile, output-size, cleanup and memory guards |
| Does standard-image writer overlap improve throughput? | September 27 overlap/cancellation tests; RAW intentionally exports sequentially | Matched standard-image format/size cohort with output, cleanup and peak-memory guards |
| What is settled retained-cache capacity under memory pressure? | [Three-RAW count eviction](sustained-preview-2026-10-11.md) and [eight-RAW byte-policy eviction](sustained-byte-capacity-2026-10-11.md) cover simulated app pressure/recovery and release | Controlled OS pressure and recovery, other machines and explicit admission/native-work instrumentation; keep accepted results separate from cancelled native starts |
| What is today's interaction/refinement cost after later engine changes? | [October 22 collection](first-load-interaction-2026-10-22.md) refreshes current native-window evidence and retains substantial captured-rate variation despite similar model latency; the older [October 14 optimization comparison](edit-responsiveness-2026-10-14.md) still has incomplete baseline capture | Isolate captured-rate instability and below-target Fit/100% cases; extend to short edits and native-input timestamps. Current-source capture does not reconstruct the older optimization baseline |
| What are energy and thermal costs? | No controlled energy study in these reports | Fix power/display/idle conditions and duration after selecting a repeatable latency or memory workload |

The calibrated-color input-lookup idea in the September 28 report is separate
from the October 2 density-print lookup. It requires its own release-code
inspection and exactness/amortization study. The rejected RGBA8 packing trial
is evidence against that particular implementation, not every possible packing
strategy. Avoid proposing either as an unmeasured guaranteed speedup.

## Earlier evidence by workflow

| Workflow | Records | Interpretation |
|---|---|---|
| Native editing and observation | [September 24 slider latency](slider-preview-latency-2026-09-24.md), [September 23 work reuse](edit-switch-work-reuse-2026-09-23.md), [coalesced persistence](settings-persistence-implementation.md) | Distinguishes setters, model publication, captured compositor revisions and persistence; later schema/render changes need current checks |
| RAW browsing | [September 22 draft unpack](raw-preview-unpack-2026-09-22.md) | Three-frame X-T5 decode comparison, exact stage/pixel guards, rejected unrestricted concurrency and retained contention policy |
| C-41 GPU refinement | [September 22 source inventory](optimization-target-discovery-2026-09-22.md) → [bounded collection](c41-refinement-discovery-2026-09-22.md) → [shared output](c41-shared-output-2026-09-22.md) | Discovery, baseline measurement and matched implementation are distinct; diagnostic consumption is not app screen presentation |
| Retention and preview scale | [September 19 retained previews](retained-preview-2026-09-19.md), [September 14 scaling](preview-scale-2026-09-14.md) | Removes rejected speculation and bounds active-edit work; later CPU viewport/overview changes supersede the original fallback routing |
| CPU analysis | [September 4/8 preview analysis](preview-analysis.md) | Bounded statistics and percentile-sort reuse with exact references; isolated stage measurements |
| Export and RAW determinism | [40 MP export benchmark](40mp-export.md), [RAW compatibility benchmark](../development/native-raw-benchmark.md) | Current commands plus dated design evidence; camera-scan three-pass export and RawPy compatibility are different contracts |
| B&W quality investigation | [September 13 tonality](bw-tonality-2026-09-13.md) | Historical synthetic mechanism/reconstruction research; the reported photographic symptom remains unconfirmed and this is not default-change authorization |

## Evidence availability and provenance

Committed reports under `docs/performance/` are readable in a clean checkout.
Named local artifacts under ignored `dist/` and private
inputs under ignored `sample-raw/` are listed as repository-relative code paths,
not website links. They are available only on machines that retain those files;
a fresh clone or published documentation site does not contain them. Missing
local artifacts mean the associated measurements cannot be independently
recomputed there from the prose alone. Do not substitute a neighboring private
frame or quietly recreate a historical output path.

Superseded snapshots removed from the current tree remain in Git history.
For example, the September 4/8 raw analysis samples and the September 13
synthetic follow-up can be inspected at revision
`d80644d1c0e43273541a89465eeac53291ccc370`:

```sh
git show d80644d1c0e43273541a89465eeac53291ccc370:docs/performance/preview-analysis-2026-09-04.json
git show d80644d1c0e43273541a89465eeac53291ccc370:docs/performance/darkroom-sort-reuse-2026-09-08.json
git show d80644d1c0e43273541a89465eeac53291ccc370:docs/performance/research-pass-two-2026-09-13.md
```

The report date, source/dirty-state fingerprint, harness, binary, input/settings,
machine, source tier and stage boundaries define its measurement cohort. A new
run on changed source is a new cohort. Keep every sample, failure, exclusion,
rejected candidate and quality guard alongside the accepted summary. Never add
percentages measured on different stages/cohorts into an app-wide improvement.

## Updating this collection

For a new investigation, name a dated report after the workflow/question and
state whether it is source inspection, a baseline collection, a rejected trial,
or an implementation comparison. Include the exact result and its scope early;
follow with provenance, reproducible commands, raw-evidence paths, numerical and
photographic guards, failures/exclusions, and remaining unrun checks. Use the
runbook's scorecard and reporting fields to keep reports comparable.

When a follow-up completes an opportunity, add its link and status to the older
record and update this index's open questions. Keep the older measurements and
their original meaning. Update current contracts/status and the test guide if
behavior or commands changed. A documentation-only pass should record link and
source checks separately from fresh engine, benchmark or photographic evidence.
