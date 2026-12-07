# RAW decode and slider work, November 28, 2026

This 30-minute pass measured three changes on the native release path. RAW
preview binning now gathers adjacent Bayer or X-Trans phases together. The
RGB16 copy from LibRaw exchanges red and blue eight pixels at a time on Apple
Silicon. A changed editing transaction logs its final correction snapshot
when it completes. Sample-by-sample settings submission still feeds the
existing persistence mailbox.

## RAW decode

The release probe decoded `fuji400-fresh/DSCF2833.RAF` at the 640px draft and
4000px inspect bounds, then at a bound above the sensor dimensions for the
full-size one-pass preview. Each process warmed each bound once and recorded
five more samples. The first trial changed only CFA binning in the decoder.
The final trial also changed the RGB16 copy. Frozen binaries allowed the
baseline and trials to run in alternating order with warm filesystem pages.

The table shows the median of each set of process medians, in milliseconds.
There were three baseline, three binning-only, and two final processes.

| Measure | Baseline | CFA binning | Final |
|---|---:|---:|---:|
| 594 × 396 draft decode | 156.3 | 142.0 | 147.3 |
| 3876 × 2592 inspect decode | 478.3 | 460.8 | 427.7 |
| 7752 × 5184 full one-pass decode | 1010.6 | 993.6 | 964.9 |
| Draft wall time outside tracked stages | 16.6 | 10.5 | 10.5 |
| Inspect wall time outside tracked stages | 19.0 | 8.5 | 8.3 |
| Full RGB16 copy and channel swap | 39.7 | 39.7 | 18.2 |

Time outside tracked stages includes binning, setup and cleanup. The 4000px
baseline process medians range from 472.8 to 569.6 ms, with the slower process
also recording a 31.1 ms copy versus 8.3 and 9.5 ms in the other two. All
samples remain in the evidence. These timings cover the one-pass decoder
and Swift pixel copy for one local X-Trans scan.

All timed output hashes match at each bound. Separate production diagnostic
runs match dimensions, bound flags, native mosaic/demosaic/output stage
hashes and Swift pixel hashes. A C++ oracle checks both CFA periods at four
binning factors with padded rows, margins, partial tiles and cancellation.
The RGB16 copy oracle checks the Apple Silicon implementation and the
fallback with 0–31 pixels, shifted addresses, and guard values.
Peak process footprint ranged from 548.6–549.3 MiB on the baseline and
547.5–548.3 MiB on the final build.

On a second X-Trans scan, `cinestill800t/DSCF3247.RAF`, two processes per arm
recorded three warm samples each. Draft process medians were 137.1–140.4 ms
on the baseline and 132.3–135.9 ms on the final build. Inspect medians were
433.4–444.4 ms and 415.3–417.8 ms, respectively. The full copy fell from
36.2–38.1 ms to 14.6–18.0 ms. Whole full-size decode medians varied from
940.7–941.3 ms on the baseline and 915.6–1028.1 ms on the final build. All
image hashes, dimensions and flags match.

## Slider replay

C-41 / Clean Invert on the same full-sensor RAW, with Metal, was replayed at
a Fit-style viewport using ten 120-value gestures per process. The probe
used the production AppModel and a temporary log and settings store. It
verified final saved parameters, undo names, full raster dimensions and all
ten final JSON snapshots in order. The first trial reduced diagnostic entries
from 1,213 to 23. Median Exposure and Contrast setter times were 0.170–0.187 ms
in two baseline processes, 0.085–0.087 ms in the first trial, and 0.059–0.061 ms
on the final build. This measurement covers the setter and preview submission.

The separate native-window replay uses Fit and 100%, Exposure and Contrast,
three repetitions per case, and 60 values per gesture. It records delayed
model publication, ScreenCaptureKit revision delivery and exact release
refinement. The setter savings are repeatable. Model and capture latencies
vary across cases and processes. Timing begins at the programmatic setter
and the capture measurement ends at ScreenCaptureKit callback delivery.

The original baseline and first trial exceeded 40 observed revisions per
second in all 12 cases. The first final run included 11 cases below that
target. A recheck with the frozen baseline lacked capture samples for four
cases and generally delivered about 28 observed revisions per second in
the remaining cases. The last final recheck recorded full-raster refinements
and no capture samples. The reports retain all runs. The native replay supports
the lower setter cost, with variable evidence for compositor cadence.

An early logging trial moved every snapshot onto the log queue. Source review
identified possible backlog if file writes stalled, so the measured trial
coalesces snapshots at the editing transaction boundary. An asynchronous
edit can end one transaction and start another during the same physical drag.

## Roll navigation

Matched release processes exercised the same ten-file local roll with two
repetitions per arm. First corrected AppModel publications were 357.9 and
418.6 ms on the initial baseline, 213.6 and 248.4 ms on the final build,
and 263.8 and 312.1 ms on the frozen baseline recheck. Cached-switch samples
were 15.4–21.5 ms across the three processes. Uncached switching and rapid
selection drain varied. All runs passed the retained-preview reuse,
bounded-cache and cleanup assertions. The first-publication timer polls
model state at 5 ms intervals.

## Verification

- The fast, RAW, color, and UI release scopes reported 944 tests with four
  opt-in skips. A separate run passed those four cases, covering the
  representative three-frame roll, repaired RAW output, and the photographic
  tone and white-balance exports.
- The release comparator checked all 4,832 cases. All 4,334 GPU comparisons
  were within 2/255 and 498 explicit CPU routes passed.
- The real three-frame sustained preview gate passed two loops and six
  measured switches, including retained pixel checks, simulated app memory
  pressure, and verified model release.
- The native RAW compatibility and exact packing oracles, strict Swift
  formatting, and documentation link checks passed.

## Proxy preparation experiment

An isolated trial precomputed the input column offsets for nearest-neighbour
resizing and copied each row directly into one output buffer. In twelve
alternating pairs, the 2048px proxy resize took a median 4.3 ms versus
7.3 ms for the production method. The same experiment on the second RAW
measured 4.9 ms versus 6.9 ms. Every output matched the production pixels.
The experiment remains in the local evidence directory. This timing covers
resize work with a decoded source in memory.

## Evidence

Mac16,7, 14 CPU cores, 48 GiB RAM, macOS 15.7.9 (24G830), Swift 6.1.2 and
LibRaw 0.22.3. The source starts at commit
`e70b874` plus pre-existing tracked local changes. Existing files and
uncommitted corrections were preserved. Git diffs, command logs, frozen
binary fingerprints, input checksums, memory samples and all raw measurements
are kept locally under ignored `dist/decode-slider-2026-11-28/`.
The measurement window began at 17:06:50 Pacific time.

The retained probe builders link production release objects. For a fresh
run, build with `swift test -c release --disable-sandbox --package-path
native/FilmScanEngine -j 4 list` and run the probe builders in the evidence
directory. The RAW probe takes an input path, fresh report path,
`640,4000,100000` and `5`. Its `--stage-hashes` mode supplies a separate
correctness pass with hashing outside the timing comparison. The interaction
test uses the documented native-window harness with normal graphics access.
The comparison script preserves per-run medians and verifies exact RAW
dimensions, flags and digests. The private input and local evidence directory
are unavailable in a clean checkout.

The workload guard sampled system memory and swapouts at five-second
intervals, with additional samples at process start and exit. The system
reported 79–94% free memory and zero swapouts, below the workload's
memory-pressure stop threshold.
