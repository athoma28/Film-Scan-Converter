# Geometry buffers and low-ISO RAW sharpening — October 14, 2026

Two native performance changes preserve exact existing pixels: combined
rotation/flip and frame/aspect operations avoid an intermediate full image,
and low-ISO camera-scan sharpening processes independent row bands. In the
matched workloads below, combined geometry takes **28.2% and 47.9% less time**;
the RAW sharpening stage takes **83.8–85.7% less time**. Complete-export timings
are variable and do **not** establish a general export-speed improvement.

The owner redirected the next roadmap work to performance because no additional
independent repeated captures were available. Photographic and distribution
acceptance remain open. This work preserves the existing uncommitted UI changes,
processing defaults, saved settings, quality boundaries, and preferred looks.

## Implementation

`UInt16Image.rotated` composes horizontal flip in the rotated output's coordinate
space, choosing one source mapping before entering the pixel loop. A rotation
plus flip now creates one destination instead of two. `addingFrame` calculates
both padding contributions before copying into the final white canvas. It keeps
the minimum one-pixel border when an aspect ratio is supplied, truncation, and
bottom/right placement of odd padding. No-op operations still return the source.

`IsoSharpen.h` retains the original serial loop below 1,048,576 pixels. Larger
low-ISO RGB16 images use up to eight row bands, capped at four when another
camera-scan decode is active. Original boundary rows are copied before any
worker writes; workers use bounded rolling rows and write disjoint interiors.
The original double arithmetic, clamping, truncation, untouched image borders,
ISO eligibility, and processing flags are preserved. All workers drain before
return. High-ISO denoising and decode-stage cancellation boundaries are unchanged.
`FSC_ISO_WORKERS=1` selects the original serial stage for diagnosis.

At a width of 7,752 pixels, eight bands allocate 1,488,384 bytes of row storage
versus 139,536 bytes for the serial loop, excluding container/dispatch overhead.
This is bounded scratch accounting, not a process-memory measurement. It avoids
copying the entire decoded image.

## Matched measurements

Both arms use ordinary release builds on Mac16,7 (M4 Pro, 14 logical CPUs,
48 GiB RAM), macOS 15.7.9 (24G830), Swift 6.1.2 and LibRaw 0.22.2. Baseline is
`38deafe37e4f87bf9c4ef05582fcfc73e3cf55b5` plus the existing dirty working tree;
source archives and fingerprints identify both arms. Frozen binaries prevent
later builds from replacing either arm. Measurements run serially, without
concurrent builds or other task benchmarks. OS load, thermal state and filesystem
caches were not controlled; no cold-disk claim follows.

### Geometry

Each case uses an already-decoded deterministic 7,728 × 5,200 RGB16 image, one
warmup and five timed production calls per process. Independent two-pass pixel
comparisons and checksums occur outside timing. The sequence is baseline,
candidate, baseline; each table entry is its process median in milliseconds.

| Operation | Baseline before | Candidate | Baseline after |
|---|---:|---:|---:|
| Quarter turn plus horizontal flip | 345.590 | 246.866 | 341.938 |
| 2% frame plus square aspect | 57.329 | 30.273 | 58.947 |
| Quarter turn without flip, control | 257.653 | 259.050 | 256.848 |
| 2% frame without aspect, control | 22.042 | 23.073 | 20.769 |

The affected-path reductions compare the candidate median with the mean of the
two bracket medians. All 72 initial-cohort warmup/timed outputs match the old algorithm exactly.
Control samples overlap, but the initial frame-only candidate median is 7.8%
higher; that observation prompted the bounded repeat recorded below.

Separate fresh-process memory runs omit the retained oracle and require matching
output checksums. Peak physical footprint changes from **699.28 to 469.81 MiB**
for rotation/flip and **844.63 to 598.94 MiB** for frame/aspect. Avoided image
buffers are respectively 241,113,600 and 257,507,328 bytes. These process peaks
include source preparation and six calls. Current-footprint samples fall near
source-only charges despite subsequent output consumption; they do not establish
precise live-allocation ownership or settled-memory release. RAW decoding,
correction, encoding, app publication and screen latency are outside this study.

### Production RAW exports

The JPEG workload uses three 40 MP X-T5 scans: Fuji 400 `DSCF2833`, Phoenix II
`DSCF3079`, and Lucky 200 `DSCF3811`, with neutral Color C-41, no added frame,
and the production three-pass export decode. Three rounds rotate source order;
each runs baseline/candidate/baseline in fresh processes. That gives six baseline
and three candidate samples per photograph, including every first-process sample.

| Photograph | ISO stage, baseline → candidate | Complete export, baseline → candidate |
|---|---:|---:|
| Fuji | 110.489 → 16.443 ms | 4.147 → 4.008 s |
| Phoenix | 109.655 → 15.685 ms | 4.010 → 3.910 s |
| Lucky | 109.577 → 17.788 ms | 4.051 → 4.256 s |

Every one of the 27 initial-cohort JPEGs has the same complete-file hash and size as its matched
arm; outputs are removed after hashing. Candidate maximum process peaks are
about 1.0–1.3 MiB higher than baseline maxima, consistent in scale with additional
scratch but without attributing the full process difference to that allocation.
Post-release physical samples remain in the reports.

Lucky's initial complete-export median is 5.1% higher, with correction times
ranging 1.758–2.137 s in the candidate and 1.802–2.216 s in the baseline. The
source change does not alter that correction operator, but timing variation
alone does not disprove a regression. A bounded repeat was selected before
examining further samples; the initial cohort remains intact.

The three additional Lucky brackets give complete-export times of
4.284/**4.124**/4.568 s, 4.052/**4.071**/4.055 s, and
4.148/**4.117**/4.118 s (candidate in bold). All nine JPEG hashes remain exact.
The initial total-time slowdown does not repeat consistently; these observations
support the isolated sharpening improvement, without a general export-speed
claim. Two extra frame-only brackets give medians
20.549/**20.036**/20.556 ms and 23.426/**20.928**/21.945 ms, with all 36 outputs
exact. That control's initial median slowdown also does not persist. All initial
and repeat samples remain separate; none is excluded or replaced.

The earlier isolated synthetic pilot measured full-size sharpening at
91.91/15.47/92.52 ms in five baseline/candidate/baseline rounds. Its first
one-worker candidate added roughly 6 microseconds on a small image; restoring
the original direct serial loop removed that overhead in the final pilot
(0.09692/0.09696/0.09675 ms). Initial and final reports are retained separately;
these timings are not pooled with production RAW measurements.

## Correctness and evidence

- The independent C++ oracle passes **7,416 cases**, including worker limits,
  uneven bands, repeated parallel-size images, sample extremes, random data,
  untouched borders and buffer canaries. Final AddressSanitizer and
  UndefinedBehaviorSanitizer checks pass. The C/C++ compatibility script also
  passes its existing adapter and X-Trans homogeneity checks.
- Swift geometry checks cover **936 rotation/flip and 2,016 frame/aspect cases**,
  including tiny and non-square images, signed/extreme turn counts, channels
  1–4, zero/negative frame percentages, and predicted/rendered dimensions.
- The focused release run reports **8 tests, 7 passed, one intentional benchmark
  skip, zero failures, 17.067 s**, including the committed real-RAW stage hashes
  and existing serial/parallel demosaic/unpack checks.
- Separate determinism runs produce **30 full-resolution TIFFs**, five per arm
  per photograph. All eight RAW/Swift/corrected/writer/file boundaries agree
  within and across arms; file sizes agree and every generated TIFF is removed.
- The complete release run reports **954 tests: 926 passed, 25 intentional
  skips, three failures, 197.036 s**. The failures are the numeric field, native
  curve pointer, and collapsed-inspector tests waiting for active/key test
  windows. An isolated four-test candidate recheck repeats the same three
  failures (13.974 s); the frozen unchanged baseline repeats them too (14.005 s).
  Diagnostics report `appActive=false` and `windowKey=false`. No assertions or
  deadlines were weakened. This is not a green full-suite result, and native
  input acceptance remains unverified in this session.
- The CPU/Metal comparator passes **4,608/4,608 cases**: 4,164 GPU comparisons
  within 2/255 and 444 explicit CPU routes, with zero rendering failures.
  Three freshly decoded RAWs reproduce all **five preferred-look PNG hashes**
  and normalized settings using the preserved historical medians; the ledger
  and color defaults are unchanged.
- Strict package-wide Swift formatting and the documentation link/navigation
  checker pass. The native app is compiled and linked during the release test
  build; no new app package, release, compositor replay or independent-Mac check
  is claimed.

The initial build attempt could not write the default module cache; writable
temporary caches resolved it. Two initial attempts to launch the copied macOS
test bundle used the wrong entry point/path. Subsequent geometry runs use
`swiftpm-testing-helper --test-bundle-path` with its Mach-O library path.
Those setup failures produced no accepted benchmark samples and are retained
in the logs. No numerical/output failure was excluded from the accepted runs.

## Reproduction and retention

The [test guide](https://github.com/athoma28/Film-Scan-Converter/blob/main/tests/README.md)
owns focused commands, geometry case selectors and separate memory mode, and
the standalone sharpening pilot. Build each source arm with release optimization
and temporary writable module caches, then freeze its export executable and
test library before comparing. The production export command is:

```sh
FilmScanExportBenchmark sample-raw OUTPUT.json 1 \
  --file=fuji400-fresh/DSCF2833.RAF --formats=jpeg --film-base=colorC41
```

For stage identity, use five repetitions and `--determinism`, omitting the
format/film-base switches. The local `run-matched.py` records the exact serial
commands; use fresh output names when repeating. `recheck.py` records the bounded
follow-up, and `summarize.py` checks cross-arm hashes before producing comparisons.

The ignored evidence root is `dist/performance-followup-2026-10-14/`. It retains
source/input/binary hashes, baseline and final source archives, the initial dirty
patch, raw JSON/logs, comparison scripts, and cleanup receipts. After verification,
95 temporary binaries and image products were retired (301.61 MiB), leaving an
11.24 MiB report bundle. Private originals remain in `sample-raw/`; other studies
were not cleaned up, so this is not a claim that the shared `dist/` retention
target is met. Hashes identify retired bytes but cannot reconstruct them.

The baseline source archive predates the new geometry harness. For a new baseline
collection, restore that archive and place the retained
`baseline-geometry-harness.swift` at
`native/FilmScanEngine/Tests/FilmScanEngineTests/ImageGeometryWorkReuseTests.swift`.
That harness was reconstructed from the original patch; no original pre-build
harness source digest was captured for independent authentication. The final
source archive includes the final harness. Rebuild and freeze each arm's binaries
at the paths read by the comparison scripts, and reuse the original private inputs
for a new collection. This does not validate other cameras, high-ISO captures,
simultaneous-decode throughput, native interaction latency, or energy use.
