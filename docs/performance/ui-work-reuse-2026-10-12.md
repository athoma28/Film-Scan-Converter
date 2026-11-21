# Native UI consistency and work reuse

This October 12 session iterates on the native workspace and removes repeated
UI preparation work. It corrects the grading wheel's displayed hue direction,
keeps framing actions readable at the minimum inspector width, and unifies
curve numeric entry with the other adjustment fields. Processing math, film
bases, factory recipe values, and export quality are unchanged.

## Changes

- Grading-wheel input and marker travel use the same radius. Clicking the marker
  preserves its strength; selecting the center preserves the remembered hue.
  The rendered ring now follows the pointer's counterclockwise hue direction.
  Accessibility exposes strength, hue, and reset actions.
- Curve fields use buffered locale-aware entry, Return/Escape, hidden-precision
  preservation, and source/point/channel draft invalidation. Fixed endpoint
  inputs are disabled. Point drags use the graph's coordinate space. Reset All
  groups the available channels into one persisted Undo/Redo step.
- Framing tools use a second row when their complete titles do not fit. Their
  inactive titles reserve space while active, so changing to Done does not move
  the actions. Detection/repair actions keep their title and icon slot while
  showing progress. Icon actions, disclosure state, and truncated filenames
  have explicit accessible names or hover help.
- Crop-handle borders/corners/shadows and straighten dashes/guide labels use
  the existing screen-to-document conversion, matching the adjacent reticles.
- A temporarily hidden preset strip retains one completed bitmap batch and
  reveals the same key synchronously. Source/framing/calibration/repair changes,
  Close All Scans, and the budget circuit breaker discard it. Stale workers and
  over-budget results retain their existing suppression rules. The cache owns
  no decoded source; nine 160px RGBA tiles have at most 900 KiB of pixel payload,
  excluding object/key metadata.
- Dust brushing formerly resampled the complete RGB source on every dab merely
  to read mask dimensions. The first dab now calculates the identical rounded
  bounds and allocates a zero single-channel mask; later dabs use the existing
  mask. Dust detection's bounded resize now runs in its existing detached worker
  with cancellation checks before and after preparation.

## Measurement boundaries

`UIWorkReusePerformanceTests` compares ten fresh production CPU strip
calculations with ten exact-key hide/reveal cycles after one completed strip.
The 1200 × 800 synthetic source uses C-41, a manual crop, and 1.2° straightening;
the test checks every rendered bitmap's bytes and retained CGImage identity.

Two brush stages use a fixed already-decoded 7752 × 5184 synthetic RGB16 source.
Ten alternating-order pairs compare the former resample/mask/painting code
with current mask-only preparation/painting, both with a first mask and with
an existing mask. Every paired output mask must be exact. The discarded RGB
resample would be 2048 × 1370 × 3 × 2 = **16,834,560 bytes (16.05 MiB)** per
dab. This is avoided allocation work, not measured process memory.

These stages exclude RAW decode, mask-overlay normalization/bitmap packing and
display, native pointer input, compositor presentation, and physical memory.
They do not establish end-to-end input latency. Whole-mask overlay preparation
still runs on the main actor during brushing. Detection preparation moved off
the main actor, but no separate detection-latency gain is claimed.

## Fresh stage results

All ten samples per arm are retained in `reuse-report.json`. The brush pairs
alternate execution order. The strip compares a complete new calculation with
the different, intentionally cheaper operation of revealing completed pixels;
it is work avoidance, not a renderer-throughput or screen-latency multiplier.

| Stage | Prior-work median | Current-work median | Prior range | Current range |
|---|---:|---:|---:|---:|
| Complete strip calculation / retained reveal | 40.509 ms | 0.009 ms | 39.793–41.959 ms | 0.007–0.015 ms |
| First mask preparation and dab | 6.851 ms | 0.482 ms | 6.616–8.603 ms | 0.388–0.698 ms |
| Existing-mask preparation and dab | 6.509 ms | 0.268 ms | 6.397–7.195 ms | 0.208–0.356 ms |

Every repeated strip's bitmap data matched; every retained reveal kept its
CGImage identity, and the retained store's renderer ran exactly once. Its
measured pixel payload was **570,780 bytes (557.4 KiB)**. All twenty paired
brush masks matched exactly. There were no failed or excluded timing samples.

## Verification

- Final complete release regression: **933 tests, 912 passed, 21 intentional
  skips, zero failures, 160.907 s** after compilation. This uses committed
  fixtures and the default local RAW checks enabled by the available corpus.
- The separate light-appearance workspace check passed **3 tests, no skips or
  failures, 1.353 s**. All four pages were inspected in both dark and light
  appearance; complete framing titles fit at the minimum inspector width.
- The enabled work-reuse benchmark passed **1 test, no skips or failures,
  0.673 s**. Final source hashes remained unchanged through all three runs.
- Recursive strict Swift formatting, the public documentation-link gate, and
  whitespace validation passed. The app's release executable was compiled and
  linked by the complete-suite build.

## Provenance and reproduction

The final source is the working tree on
`38deafe37e4f87bf9c4ef05582fcfc73e3cf55b5`, with native source/test/fixture
fingerprint `5b0ecf03af4e276ff66b5795715dd726366274614c9f8084eca2d5eb240cc45e`.
The task started with a clean working tree. The measurement environment is
arm64 Mac16,7, 48 GiB RAM, 14 logical CPUs, macOS 15.7.9 (24G830), Swift 6.1.2,
and LibRaw 0.22.2, with normal macOS graphics access. Sources remain frozen
through the final full suite, appearance checks, and stage measurement.

Local evidence is under ignored `dist/ui-loop-2026-10-12/`: final source hashes,
changed Swift source snapshot, test logs, dark/light per-page captures, the
original truncated Geometry capture, and `reuse-report.json` with all samples
and the test-binary hash. Private scans are not included in the artifact bundle.

Run the complete release suite and the optional stage measurement with the
[test guide](../development/building.md) and [test inventory](https://github.com/athoma28/Film-Scan-Converter/blob/main/tests/README.md).
Use a fresh output path after source/input changes:

```sh
CLANG_MODULE_CACHE_PATH=/tmp/fsc-ui-loop-clang \
SWIFTPM_MODULECACHE_OVERRIDE=/tmp/fsc-ui-loop-swift \
swift test --disable-sandbox -c release \
  --package-path native/FilmScanEngine --no-parallel

RUN_UI_WORK_REUSE_BENCHMARK=1 \
UI_WORK_REUSE_BENCHMARK_OUTPUT="$PWD/dist/ui-work-reuse-next/report.json" \
CLANG_MODULE_CACHE_PATH=/tmp/fsc-ui-loop-clang \
SWIFTPM_MODULECACHE_OVERRIDE=/tmp/fsc-ui-loop-swift \
swift test --disable-sandbox -c release \
  --package-path native/FilmScanEngine --no-parallel \
  --filter UIWorkReusePerformanceTests
```

## Failures and remaining limits

The first focused UI cohort passed. A subsequent full run found one failure in
an added label-fitting test: SwiftUI hosts its Label content outside the native
NSButtonCell, leaving blank native titles and a sentinel cell size. The
unsupported assertion was removed after an isolated native probe. Rendered
workspace captures remain the title-fitting check; the all-page minimum-window,
viewport identity, pan, magnification, and inspector-width assertions remain.

The workspace check visits Develop, Geometry, Calibrate, and Export at
980 × 640 points with a 345-point inspector and retained 200% zoom/pan. The
captures establish settled layouts, not busy transitions or input latency.
Native curve point dragging and curve-specific focus/selection cancellation
are not directly dispatched by these checks. Shared numeric-field native
interaction and the actual Reset All action have their own regression tests.
The standalone full CPU/Metal comparator, extended photographic/preference
studies, and packaged/distributed app checks were not rerun for this UI session.
