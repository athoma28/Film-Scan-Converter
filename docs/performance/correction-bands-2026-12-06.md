# CPU correction bands and proxy resizing, December 6, 2026

This implementation comparison changes how CPU corrections schedule their row
bands and how nearest-neighbour proxies are copied. Both changes preserve the
existing arithmetic.

On three full-resolution X-Trans scans exported as C-41 JPEGs, the
photographic correction stage fell by **17.8–18.5%**. Complete measured exports
fell by 7.3–7.5%. All 36 candidate JPEGs were byte-identical to the baseline
JPEGs of the same scan.
Peak physical footprint did not change. The 2048px preview proxy resize fell
from about 7–8 ms to 2.5 ms. CPU correction of that proxy took 19–26% less time
with identical pixels.

## Change and quality boundary

`FilmProcessing.mapCorrectionBands` previously processed one band of up to
131,072 pixels at a time. Each stage inside a band split it into eight equal
parts and waited for all of them. A full-resolution photographic export has
324 such bands, each with three to five of these waits. A part assigned to an efficiency
core delayed the whole stage.

Now at most eight workers claim bands in order from a shared counter. A worker
runs its band through every stage, then claims the next. Each band holds one
eighth of the former pixel limit, so eight bands in flight use the same scratch
as one former band. Bands of that size run their stages serially. Results are
written to the band's own output rows. Review added a worker cap for wider
images where a row exceeds the usual per-worker share. Such images still
process at least one row per band. The measured scans use eight workers.

Photographic, power-law and semantic display corrections use this helper.
Their band transforms are per-pixel operations. Negative medians and density
analysis are still computed once from the whole source before banding. The
closures capture immutable copies of the measured inversion settings.
The [native contracts](https://github.com/athoma28/Film-Scan-Converter/blob/main/native/README.md)
now state that a band transform must not read neighbouring pixels or band
statistics.

`UInt16Image.resizedToFit` and `resized(width:height:)` keep the same source
sample, `min(size - 1, index * size / outputSize)`. The source column offsets
are computed once per resize, and each output row copies from one source row.
Rotation and flip remapping are unchanged.

Neither change alters the RAW decode, film bases, looks, tone versions, color
defaults, Metal shaders, writer settings, export dimensions or the eight-worker
CPU limit.

## Full-resolution export comparison

Frozen ordinary release builds of `FilmScanExportBenchmark` were made from the
same working tree before and after the band change. That tree is `e70b874` plus
the pre-existing uncommitted changes, including the untracked frame-detection
files. The baseline executable SHA-256 begins `63e8657a`, the candidate
`97560028`. Each process exported one scan three times with
`--film-base=colorC41 --formats=jpeg`, full-resolution three-pass
`rawTherapeeCameraScan` decoding, neutral tone and no frame. Four rounds
alternated the arm order for each scan, giving 12 samples per arm and scan.
The first sample in each process is labelled `first-run` and is included.
No builds, tests or other measurements ran during collection.

| Median | DSCF2833 | DSCF3079 | DSCF3811 |
|---|---:|---:|---:|
| Correction, baseline | 1.390 s | 1.361 s | 1.408 s |
| Correction, candidate | 1.133 s | 1.119 s | 1.150 s |
| Correction reduction | 18.5% | 17.8% | 18.3% |
| Complete export, baseline | 3.087 s | 3.155 s | 3.144 s |
| Complete export, candidate | 2.861 s | 2.917 s | 2.909 s |
| Complete export reduction | 7.3% | 7.5% | 7.5% |

The inputs are `fuji400-fresh/DSCF2833.RAF`, `harmanphoenixii/DSCF3079.RAF` and
`luckyc200/DSCF3811.RAF`. Per-round candidate/baseline correction ratios ranged
from 0.802 to 0.832. Baseline process medians spanned 1.346–1.434 s and
candidate process medians 1.117–1.151 s. RAW decode medians stayed between
1.55 and 1.60 s in both arms.

Every JPEG kept the same SHA-256 for its scan in both arms. A separate
one-sample run also matched uncompressed TIFF, JPEG and PNG output for DSCF2833.
Peak physical footprint was 670.1–670.4 MiB on the baseline and 670.1–670.5 MiB
on the candidate.

## Preview-sized work

A probe linked against each arm's release engine objects. It decoded the
full-sensor one-pass preview of DSCF2833 (7752 × 5184), resized it to
2048 × 1370 and corrected that proxy. Each process warmed every workload once
and recorded nine more samples. The final arm includes both changes.

| Process median, three alternating processes per arm | Baseline | Final |
|---|---:|---:|
| 2048px proxy resize | 6.9–8.4 ms | 2.5–2.6 ms |
| C-41, neutral | 110.6–111.8 ms | 88.6–89.7 ms |
| C-41, edited tone and color | 129.2–130.4 ms | 104.6–105.2 ms |
| B&W, neutral | 59.3–59.8 ms | 43.7–44.0 ms |

One process per arm on `cinestill800t/DSCF3247.RAF` recorded the same pattern:
8.5 → 2.5 ms for resizing and 108.8 → 88.5 ms for neutral C-41. A second probe
set added C-41 with all three grading wheels: 134.6–135.0 ms before and
108.7–108.9 ms after in its first two alternating rounds. Its last two rounds ran
under external CPU load in both arms and are retained but excluded from
this summary. All resize and correction hashes matched between arms and
across repetitions.

These are engine timings with a decoded source in memory. Metal remains the
interactive preview path on supported Macs. The CPU route is used for exports,
contact sheets, CPU preparation and fallback previews.

## Rejected trial

Sampling the final export showed the correction stage dominated by `pow`,
`exp10`, `tanh`, `log` and `exp` in the density-print and tone models. Two exact
follow-ups were tried: computing the per-frame paper black once instead of per
pixel, and replacing the three-element grading mask array with unrolled code in
the same order. Outputs stayed identical, but neither showed a measurable gain
on the proxy probe or in six alternating full-resolution exports. Both were
removed. Faster transcendental approximations would change pixels and were not
attempted.

## X-Trans demosaic critical path

RAW decode is now the largest export stage, and three-pass demosaicing is most
of it. Source review shows why its eight workers are not fully used. The
7752 × 5184 frame forms 11 rows and 16 columns of overlapping tiles. A tile
depends on its left, upper-left, upper and upper-right neighbours, so the
decoder runs 36 `2*row+col` diagonals in sequence. They average 4.9 tiles, which
limits equal-sized tiles to about 4.9 times the serial speed.

The final export binary decoded DSCF2833 twice in each of two alternating
processes per setting. With `FSC_XTRANS_WORKERS=1`, demosaicing took
4.75–6.75 s; with the default eight workers it took 1.35–1.88 s, about
3.5 times faster. All TIFFs matched. Shortening this chain would require
splitting work inside a tile, checked against the serial oracle and stage
hashes. This was a measurement only; the decoder is unchanged. The later
[X-Trans stage splitting](xtrans-stage-split-2026-12-06.md) report implements
that split.

## Verification

- Before any change, the fast debug scope passed 905 tests in 331 s.
- `PhotographicConversionTests` still compares banded output with serial tiles
  for every inversion branch and tone versions 2–4. New cases cover one-row
  bands wider than the per-worker share, 50,021 three-pixel rows,
  single-channel images and a 7752-pixel width. Each checks that every row is
  covered once and lands in place.
- A new resize case compares the row-copy resize with per-pixel nearest-neighbour
  sampling for one to four channels, upscaling and downscaling.
- All five frozen preferred looks reproduced their recorded settings and PNG
  hashes from fresh RAW decodes with the final engine.
- On the final source, the serialized release fast, RAW, color and UI scopes
  passed 954 tests with four opt-in skips. A separate run with their switches
  enabled passed all four: the representative three-frame roll, repaired RAW
  output, and the photographic tone and white-balance exports.
- The release CPU/Metal comparator checked all 4,832 cases. All 4,334 GPU
  comparisons were within 2/255 and 498 explicit CPU routes passed.
- Strict Swift formatting and the documentation link check passed.

## Evidence

Mac16,7 (Apple M4 Pro, 10 performance and 4 efficiency cores), 48 GiB RAM,
macOS 15.7.9 (24G830), Swift 6.1.2 and LibRaw 0.22.3. Timing records,
binary checksums, probe sources, the sample profile, the rejected trial and
the replayed preferences are under the ignored local directory
`dist/correction-bands-2026-12-06/`. `export-timing/records.json` keeps every
sample, and `export-timing/run.py` reproduces the collection order. The private
inputs and local evidence directory are unavailable in a clean checkout.
