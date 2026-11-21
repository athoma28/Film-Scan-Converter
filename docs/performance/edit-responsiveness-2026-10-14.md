# Native edit responsiveness — October 14, 2026

This pass continues the uncommitted October 12 UI work. Short keyboard and exact
numeric edits now retain their queued interactive preview before the serial
render worker produces the complete, exact raster. Inspector statistics update
independently of tone controls, and collapsed sections defer control construction.
Processing math, saved settings, factory looks, and export rendering are unchanged.

## Behavior and work boundaries

Previously, beginning a gesture, changing a value, and ending it in one main-actor
turn replaced the queued quick render with full-resolution refinement before the
worker could start. A released pending Fit/detail request now survives; once the
latest pending request drains, the same worker queues exact current full-source
refinement. There is still one active request and one latest pending request.
New requests and source/comparison/geometry changes supersede deferred work. An
unchanged new gesture inherits the refinement obligation, so releasing it cannot
leave a temporary raster settled on screen. Full-resolution work already running
still drains; this is not preemption of synchronous rendering.

Inspector headers, pages, and Develop sections have separate observation scopes.
Clipping-statistics reads live in their own child view. A section retains its
content closure and only constructs controls while expanded. This removes
unnecessary view construction without changing control ranges or layout.

`QuickEditPreviewTests` uses small injected RAW tiers and held worker completions
to check Fit/detail publication before refinement, repeated discrete edits,
gesture handoff, changed contexts, exact complete-raster RGB pixels, persistence,
Undo, and Close All/model release. `InspectorWorkReuseTests` hosts native views
and verifies dormant collapsed controls, latest values on expansion, and a
clipping update without reconstructing tone controls. These deterministic checks
do not measure physical input or presentation latency.

## Native-window measurement

The unchanged interaction harness replays 120 programmatic Exposure or Contrast
changes at planned 120 Hz, at Fit and 100%, with three counterbalanced repetitions.
It uses the production native window, the 7752 × 5184 Fuji 400 DSCF2833 RAW,
C-41 / Clean Invert (tone version 2), and existing ScreenCaptureKit/trace
instrumentation. This continuous-drag workload measures the combined change; it
does not isolate the inspector changes or measure short keyboard/numeric edits.

The baseline has 12 completed cases, exact full-resolution final rasters and
successful model release. Its wrapper rejected the compositor gate because
Fit Contrast repetition 3 and 100% Exposure repetition 3 had no captured gesture
revisions. It retained 274 complete decoded marker frames and 212 incomplete
frames, with no trace/capture capacity overflow; seven cases also lacked captured
final refinement. These omissions prevent a complete screen-latency comparison.
Internal model/worker observations remain available. No capture failures or
timing samples are silently excluded.

Baseline median setter-to-model publication was 23.226 ms at Fit and 24.763 ms at
100%, taking the median of the six per-case medians in each view. The individual
case medians ranged 22.773–23.857 and 24.613–25.287 ms respectively. Actual gesture
durations were 2.688–2.814 s at Fit and 2.899–2.974 s at 100%, versus roughly one
second planned: input scheduling lag must be considered alongside publication
latency. The median setter itself was about 0.27 ms. These are same-machine
instrumented observations, not population tail guarantees or physical scan-out.

The final run matches the baseline's RAW input hash, input values and order, hardware,
OS, toolchain, viewport, backing scale, instrumentation, and replay configuration.
The production-source differences are listed below. Both runs retain every case;
this is a sequential comparison, not an interleaved binary A/B experiment.

| Internal observation | Fit: baseline → final | 100%: baseline → final |
|---|---:|---:|
| Median setter → model publication | 23.226 → 18.643 ms | 24.763 → 20.748 ms |
| Range of per-case publication medians | 22.773–23.857 → 18.489–18.914 ms | 24.613–25.287 → 20.558–21.144 ms |
| Median worker finish → main-actor resume | 17.112 → 12.475 ms | 11.970 → 8.208 ms |
| Median worker computation | 5.667 → 5.693 ms | 12.539 → 12.211 ms |
| Actual gesture-duration range | 2.688–2.814 → 2.174–2.230 s | 2.899–2.974 → 2.408–2.480 s |
| Median release → exact model refinement | 40.313 → 55.876 ms | 41.388 → 56.093 ms |

Medians for timed stages are medians of six case medians per view. The reduced
main-actor delay is consistent with less inspector work; this combined study
does not isolate causal contributions. Planned 120 Hz input cadence is still
not sustained. Preserving the final quick frame also adds about 15 ms before
full refinement; the final release-to-refinement ranges are 51.506–58.009 ms
at Fit and 53.744–62.263 ms at 100%. That tradeoff is retained to give short edits
a quick preview opportunity instead of skipping it entirely.

The final compositor collection succeeds in all twelve cases, with 1,654 decoded
complete markers, nine complete frames whose marker could not be decoded, 121
incomplete captures, no capacity overflow, full final rasters, and model release.
It observes 46.20–50.04
distinct revisions/s at Fit and 44.55–46.09 at 100%. These describe only the final
run; the incomplete baseline prevents a before/after compositor claim. Revision
markers are not image checksums, and capture delivery is not physical scan-out.

## Verification

- Complete release regression: **951 tests, 927 passed, 24 intentional skips,
  zero failures, 225.049 s** after compilation. This includes committed fixtures
  and the default local RAW checks enabled by the available corpus. The native
  app was compiled and linked during the focused release build.
- Final enabled native-window replay: **2 tests passed, zero skips/failures,
  40.857 s**; all twelve cases finish with full current-parameter rasters and
  model release. The separately enabled replay is one of the default suite's
  skips; the other optional benchmarks and photographic export studies remain
  unrun for this pass.
- Final isolated inspector check: **2 tests passed, zero failures, 2.037 s**.
  The complete suite subsequently passes these same checks along with the
  quick-edit, native numeric-field, curve-pointer, and viewport regressions.
- Light-appearance workspace check: **3 tests passed, zero skips/failures,
  3.424 s**. Dark captures come from the full suite. Both check all four pages
  for one image and a selected 12-scan roll at minimum workspace dimensions,
  preserving viewport identity, 200% zoom/pan, and inspector width. Reviewed
  Develop, Geometry, and roll Export captures retain readable controls.
- Recursive strict Swift formatting, documentation links, and whitespace pass.
  The native source/test/fixture fingerprint remains unchanged through the
  final benchmark and complete regression. Strict MkDocs rendering was not run
  because MkDocs is unavailable in the project Python environment.

## Provenance and reproduction

The source starts from the dirty working tree on
`38deafe37e4f87bf9c4ef05582fcfc73e3cf55b5`; earlier UI edits are preserved.
Only `AppModel.swift` and `ContentView.swift` production sources differ from the
baseline; the two new test files cover this work. Other native source, test,
fixture, and harness files match the baseline hashes.
The environment is Mac16,7, 48 GiB RAM, 14 logical processors, macOS 15.7.9
(24G830), Swift 6.1.2, and LibRaw 0.22.2 with normal macOS graphics access.
Baseline viewport dimensions are 708 × 858 points with 2× backing scale.
The final viewport matches. Native package/source/test/fixture fingerprint:
`6e819e3400f688591c557c79f09746ccbf1ec6aeb25abca33d232db1a7bc8104`.
Local evidence is retained under ignored `dist/edit-responsiveness-2026-10-14/`.
It contains the initial diff/status, source hashes, logs, and native-window
manifests/raw numeric reports. It contains no private source scans.

Choose fresh ignored outputs after changes and run timing workloads sequentially:

```sh
.venv/bin/python native/diagnostics/run-preview-interaction-study.py \
  --output dist/edit-responsiveness-next --repetitions 3 --events 120

CLANG_MODULE_CACHE_PATH=/tmp/film-scan-clang-cache \
SWIFTPM_MODULECACHE_OVERRIDE=/tmp/film-scan-swiftpm-cache \
swift test --disable-sandbox -c release \
  --package-path native/FilmScanEngine --no-parallel \
  --filter 'QuickEditPreviewTests|InspectorWorkReuseTests|AppModelObservationTests|PreviewPublicationTests|ViewportRenderingTests|AdjustmentValueFieldInteractionTests|WorkspaceLayoutTests|CurvePointerInteractionTests'
```

The [test guide](https://github.com/athoma28/Film-Scan-Converter/blob/main/tests/README.md)
also describes the complete suite and optional workspace appearance captures.

## Failed attempts and limits

The first baseline preflight found LibRaw missing from Homebrew. The cached
0.22.2 bottle restored the required dependency; Homebrew's unrelated automatic
cleanup reported a permission error after installation. The next restricted
replay crashed while opening the AppKit diagnostic window. The replacement with
normal graphics access completed its tests but failed the compositor-evidence
gate described above. All available logs are retained.

The first focused regression exposed two test-harness assumptions: the isolated
SwiftUI host returned no accessibility children, and Original's GPU/CPU bitmaps
have different row allocation layouts. The inspector tests use native pointer
dispatch and rendered captures; the final-raster check uses the full-source
renderer and the shared visible-RGB comparator, excluding padding and skipped
alpha. The failed run is retained, including its expensive diagnostic byte diff.
The replacement focused run passed all rendering checks but its collapsed-section
fixture timed out waiting for window activation; activation now retries through
the native run loop and reports window state on failure.

No full standalone CPU/Metal comparator, photographic/preference gallery,
real keyboard timing, VoiceOver session, energy measurement, or packaged release
is established by this UI work. Synthetic exact bitmap comparisons do not
establish photographic appearance or export quality.
