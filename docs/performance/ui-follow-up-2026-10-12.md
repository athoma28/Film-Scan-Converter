# Native UI follow-up: curves, export, and dust overlays

This second October 12 UI loop continues the
[earlier consistency and work-reuse pass](ui-work-reuse-2026-10-12.md).
It improves export state feedback and narrow-inspector actions, prevents
ambiguous curve points, preserves the point-drag grab offset, and removes
repeated dust-overlay preparation work. It preserves the previous loop's
uncommitted changes. Image-processing defaults and export quality are unchanged.

## Changes

- Cancelling export has an observable draining state. Queue additions and
  repeated cancellation are rejected while synchronous native work finishes;
  the inspector explains that state and disables its actions. Command-O and
  the import-panel entry point now follow the toolbar's export availability.
- Export, destination, queue and PDF actions choose a vertical arrangement
  when complete titles need more room. Active filenames use middle truncation
  with full hover help. Custom destinations show the folder name above its path.
  Repeated identical errors keep distinct view identities
  and their text can be selected. Sidebar and inspector filename help shows the
  complete source path, disambiguating identical names from different folders.
- Curve insertion rejects duplicate or crowded input positions; clicking an
  occupied input column selects its existing point. Dragging preserves the
  initial grab offset and rejects continuation on another source or channel.
  Crowded imported knots remain editable vertically without crossing neighbors.
  Points have larger hit targets, descriptive accessibility names, output
  adjustment and removal actions.
- Dust overlay preparation keeps the same geometry and nonzero-mask threshold
  but packs directly into its final RGBA bitmap. Brush refreshes no longer
  allocate a normalized UInt16 mask or count marked pixels for a discarded result.
  Detection still counts once for its status. The display remains synchronous;
  this change introduces no worker or cache lifecycle.

## Measurement boundaries

The optional `DustMaskPreviewPerformanceTests` compares the old production
normalization, bitmap packing and discarded count with the new direct packing.
Both arms apply identical geometry to a fixed, already-painted 2048 × 1370
single-channel synthetic mask. Ten pairs alternate execution order in each
of two configurations: unframed brushing and combined perspective, orientation,
straightening and manual crop. Every resulting bitmap byte and format is checked
outside timing. All samples remain in the JSON report.

The unframed path avoids a **5,611,520-byte (5.35 MiB)** temporary normalized
mask. This is allocation accounting, not measured process memory. Both arms
retain their final RGBA bitmap. Timings exclude source decoding, brush painting,
NSImage wrapping, native pointer input, compositor presentation and physical
memory. They do not establish complete brush latency or screen responsiveness.

## Fresh results and verification

| Overlay preparation | Previous median | Direct-packing median | Previous range | Direct-packing range |
|---|---:|---:|---:|---:|
| Unframed brush canvas | 3.376 ms | 0.705 ms | 3.194–6.716 ms | 0.678–1.294 ms |
| Combined framing | 14.526 ms | 12.530 ms | 12.905–16.521 ms | 11.050–13.237 ms |

All twenty paired bitmaps matched exactly; no timing samples were excluded.
Geometry remains the larger cost in the combined case. The new packing path is
retained based on these bounded savings and its reduced temporary allocation.

- Complete release regression: **943 tests, 921 passed, 22 intentional skips,
  zero failures, 173.001 s** after compilation, using committed fixtures and
  the default local RAW checks enabled by the available corpus.
- Separate light-appearance workspace run: **3 tests, zero skips/failures,
  3.299 s**, covering all four pages for one scan and a selected 12-scan roll.
  Native viewport identity, 200% zoom/pan and inspector width were preserved.
- Enabled overlay measurement: **1 test, zero skips/failures, 0.337 s**.
  Fifteen default exactness cases additionally cover framing, narrow/small
  dimensions, zero and nonzero uniform masks, and partial UInt16 values.
- Native pointer dispatch verifies grab offset, one-step Undo, no extra point
  on release, occupied-column selection, removal of a dragged child during a
  source switch, and a subsequent fresh drag. Native action-layout checks cover
  307/480-point rows, a 240-point column fallback and disabled cancellation.
  Reviewed captures show complete action titles and clear destination hierarchy.
- Recursive strict Swift lint, public documentation links and whitespace checks
  passed. Native package/source/test/fixture hashes stayed unchanged through the
  full regression, measurement and light-appearance run. The app was compiled
  and linked by the release test build. A strict MkDocs site build was unavailable
  because MkDocs is not installed in the available Python environment.

## Provenance and reproduction

The session began at 20:49 PDT on October 12 (03:49 UTC October 13), continuing
the dirty working tree on `38deafe37e4f87bf9c4ef05582fcfc73e3cf55b5`.
The environment is macOS 15.7.9 (24G830), arm64, Swift 6.1.2, and LibRaw 0.22.2.
Final native package/source/test/fixture fingerprint:
`f1de1ba253dcb97a0ab4337b2c6ad78a1e6882af1c1c17061ee6400f4ee09e71`.
Ignored local evidence uses `dist/ui-loop-2026-10-12-follow-up/`, including
the initial diff/hash inventory, source fingerprints, native captures, raw logs
and measurement JSON. It contains no private scan originals.

Use a fresh output path after source or input changes:

```sh
CLANG_MODULE_CACHE_PATH=/tmp/fsc-ui-loop-clang \
SWIFTPM_MODULECACHE_OVERRIDE=/tmp/fsc-ui-loop-swift \
swift test --disable-sandbox -c release \
  --package-path native/FilmScanEngine --no-parallel

RUN_DUST_OVERLAY_BENCHMARK=1 \
DUST_OVERLAY_BENCHMARK_OUTPUT="$PWD/dist/dust-overlay-next/report.json" \
CLANG_MODULE_CACHE_PATH=/tmp/fsc-ui-loop-clang \
SWIFTPM_MODULECACHE_OVERRIDE=/tmp/fsc-ui-loop-swift \
swift test --disable-sandbox -c release \
  --package-path native/FilmScanEngine --no-parallel \
  --filter DustMaskPreviewPerformanceTests
```

Workspace appearance/capture flags and the focused native interaction command
are in the [test guide](https://github.com/athoma28/Film-Scan-Converter/blob/main/tests/README.md).

## Failures and remaining limits

The initial build rejected a test file edited while compilation was running;
no tests ran in that attempt. All native sources and tests were then frozen for
the replacement build. A restricted run could not activate the native AppKit
test process; native interaction checks require normal macOS graphics access.
Two new harness assumptions also failed: SwiftUI hosted the buttons' labels
outside native button metadata, and its color-managed graph gray did not match
the source color literal. The revised tests measure native alignment frames
and locate the graph's rendered neutral background. Logs retain these failures.
The final focused run passed 56 tests (55 passed, one optional benchmark skip,
zero failures) in 8.270 s before the last test-formatting-only change.
The first complete run then finished 943 tests in 208.259 s with one native
curve-test timeout while starting its second drag (920 passed, 22 intentional
skips). That test reused graph bounds after point-selection controls changed
the layout. It now recaptures the rendered graph before later gestures and
gives mouse-down and drag/up events separate native turns. This final repair
changes only the test harness; the complete suite result above uses that repaired state.

The standalone full CPU/Metal comparator, extended photographic/preference
studies and packaged/distributed-app gates are outside this UI loop. Engine and
renderer sources are unchanged. Synthetic overlay agreement covers display
mask preparation; it does not evaluate the photographic quality of repairs.
The native curve check dispatches AppKit events against synthetic committed PNG
inputs. It does not measure physical display latency, invoke VoiceOver, or test
every curve-specific numeric-field focus transition. Workspace captures show
settled pages, while cancellation button layout uses a separate hosted fixture.
