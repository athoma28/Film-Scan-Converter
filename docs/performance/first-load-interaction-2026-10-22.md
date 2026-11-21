# First-load edits and native interaction — October 22, 2026

This owner-directed 45-minute roadmap pass repairs edits made while the first
preview is loading and collects current native-window interaction evidence.
It continues the existing dirty `38deafe37e4f87bf9c4ef05582fcfc73e3cf55b5`
checkout; the earlier UI, geometry, RAW, and documentation work is preserved.
The change is current source work, not a published release or photographic
acceptance. No rendering algorithm, factory recipe, or export writer changes.

## Workflow repairs

A newly selected, never-edited scan previously used an Original placeholder
without recording that classification was pending. Applying a full correction
paste, named preset, or factory recipe before decoding completed saved that
placeholder as if it were an intentional Original choice. Density controls
could also be discarded before the film base was known. Early rotation, flip,
or detection-threshold edits could cause the same classification failure.
Geometry controls remain reachable when the previous scan's retained preview
keeps the inspector visible during loading.

The selected scan now starts with automatic initialization pending. Geometry
edits preserve it, allowing classification to retain geometry and install the
normal recommended look. Factory recipes use the shared full-correction path;
that path promotes pending initialization to preserve the requested look,
including Cast Cleanup and Color Separation. Reset Adjustments uses the same
rule. A saved Original or explicit Film Base choice still suppresses automatic
classification. Existing pending-look persistence/export resolution is reused.

`FirstLoadRecipeTests` covers 16 recipe/reset scenarios and two geometry
scenarios. It applies actions before yielding the main actor, checks pending
state, resolved film base, public controls, displayed RGB against the production
CPU result, Undo/Redo, and saved settings. Measured channel medians are transient
source analysis, deliberately absent from the settings file. Tests require every
persisted field to match, without pretending those medians are serialized.
The implementation and oracle changes received independent source review.

## Native-window measurement

The existing production-window diagnostic replays Exposure and Contrast at Fit
and 100%, three repetitions each, with 120 programmatic setter events planned at
120 Hz. The input is Fuji 400 `DSCF2833.RAF`, 7752 × 5184, using C-41 / Clean
Invert, photographic tone version 2. Both arms use the same existing harness.
This checks the steady editing path around the workflow repair; it does not
measure the short first-load actions themselves.

Measurements separate setter-to-model publication, ScreenCaptureKit delivery of
compositor revision markers, exact final refinement, and physical footprint.
They do not measure native pointer latency or physical display scan-out. The
40-revision/s value is a desired target, not a passing assertion. All cases,
including ones below that target, remain in the report. No timing sample is
excluded. These sequential instrumented runs cannot establish a general speedup.

The initial arm completed all 12 cases with compositor evidence, exact final
parameters/dimensions, no discarded trace events, and successful model release.
It decoded 1,475 complete marker frames and retained four complete frames without
a decoded marker. Two 100% Exposure repetitions fell below the desired 40/s
rate (38.6 and 39.4/s). Raw timings and the final-arm comparison live in the
retained bundle; current verification is owned by
[development status](../development/native-macos.md#verification-summary).

The first final-source run kept similar model publication but captured far fewer
distinct revisions later in the replay: all 12 cases were below 40/s, ranging
from 2.3 to 32.2/s. It retained 643 decoded marker frames and five missing
markers. A fresh-process final-source recheck recovered most of that rate,
retaining 1,842 decoded markers and seven missing markers. Three recheck cases
remained below target: Fit Contrast repetition 3 at 39.9/s, 100% Contrast
repetition 3 at 35.2/s, and 100% Exposure repetition 3 at 32.9/s. All three runs
had compositor evidence and observed final refinement for every case, zero trace
or capture-capacity overflow, and successful model release. The cause of the
captured-rate variation remains unresolved; the first final run is not excluded.

| Observation | Initial source | Final source | Final-source recheck |
|---|---:|---:|---:|
| Fit setter → model, ms | 21.14 | 20.12 | 19.89 |
| 100% setter → model, ms | 22.92 | 22.60 | 22.39 |
| Fit setter → capture callback, ms | 55.56 | 55.39 | 52.09 |
| 100% setter → capture callback, ms | 60.36 | 61.57 | 56.64 |
| Fit release → full-raster model publication, ms | 62.09 | 57.19 | 56.87 |
| 100% release → full-raster model publication, ms | 64.48 | 62.49 | 65.99 |
| Highest sampled post-case physical footprint, MiB | 895.2 | 892.1 | 892.3 |
| Process peak physical footprint, MiB | 1202.0 | 1199.0 | 1199.2 |
| Physical footprint after model release, MiB | 594.1 | 591.8 | 591.3 |

Latency entries are medians of six case medians per viewport; refinement entries
are medians of six release observations. Actual gesture durations ranged
2.274–3.134 seconds across the initial/final comparison despite roughly one
second of planned input. Capture latency summarizes only observed revisions and
does not compensate for missed updates. Residual process memory after model
release includes framework/allocator retention; these samples do not establish
a leak or a memory improvement. Final refinement checks current parameters and
complete dimensions, not a captured-pixel checksum. The separate fixture and
real-RAW roll checks provide their own pixel/output guards.

Input and harness hashes, hardware, viewport, backing scale, event values/order and
replay settings matched. This is a useful current baseline and a capture-stability
question, not evidence that the initialization repair improves screen speed.

## Failures and limits

- The initial full release suite failed its native curve-pointer test while
  starting the second drag. The nominal five-second wait overran while native
  event handling was blocked. An isolated initial-binary recheck failed later,
  starting a fresh endpoint drag on the second scan. Captures showed the
  expected graph/endpoint placement. A late gesture callback retaining stale
  drag state is a source-inspection hypothesis; it is not a confirmed cause.
  The test was not disabled or weakened. Further callback/event tracing is
  required before changing the curve implementation.
- The new recipe test against initial production source failed, including
  pending-initialization, film-base, and density-control assertions. Its first
  candidate run also revealed incorrect test expectations that transient
  measured medians survive disk serialization and predecode Original history.
  Those expectations were corrected to the documented source-analysis contract;
  actual-render checks were retained and repeated after Redo.
- A small ImageIO probe confirmed that the existing TIFF LZW compression option
  takes effect. No writer replacement or compression change was justified.
- Strict Swift formatting and public documentation link checks passed. MkDocs
  was unavailable in the existing Python environment, so no strict site build
  is claimed.
- Photographic judgments, real independent Noise/HDR captures, broader camera
  coverage, energy/thermal measurements, notarization, and independent-Mac
  installation remain open. No defaults or preferred-look ledger were changed.

## Provenance and reproduction

The session started October 22 at 21:57 PDT (October 23 04:57 UTC). Environment:
Mac16,7, 48 GiB RAM, macOS 15.7.9 (24G830), Apple Swift 6.1.2, LibRaw 0.22.2.
The filesystem was warm; background applications, power and thermal conditions
were not controlled. Native tests/benchmarks ran serially. Only `AppModel.swift`
and the new `FirstLoadRecipeTests.swift` changed in native sources/tests during
this pass. Full source snapshots retain the pre-existing uncommitted work.

Local retained evidence is under ignored `dist/autonomous-roadmap-2026-10-22/`:
initial/final source snapshots and SHA-256 inventories, the session-only app
patch, baseline/final test logs, baseline recipe reproduction, curve diagnostics,
interaction raw reports/summaries, and validation outcomes. The input hash and
physical-memory samples are in each interaction report. Generated output images
are not required to interpret the compact records. The private RAW corpus is
not distributed with the repository.

Use the focused first-load command in the
[test guide](https://github.com/athoma28/Film-Scan-Converter/blob/main/tests/README.md#current-default-coverage),
then the complete serialized release gate. The unchanged interaction runner
provides source/input/binary provenance for future fresh collections:

```sh
swift test --disable-sandbox -c release --package-path native/FilmScanEngine --no-parallel
.venv/bin/python native/diagnostics/run-preview-interaction-study.py \
  --output dist/first-load-interaction-next --repetitions 3 --events 120
```

This session used `--skip-build` for each replay after the corresponding release
build and recorded binary hashes separately, so rebuilding could not replace a
running arm. Preserve a fresh output path for every changed source or input.
