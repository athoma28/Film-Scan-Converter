# X-Trans demosaic stage splitting, December 6, 2026

This implementation comparison shortens the critical path of the camera-scan
X-Trans demosaic by splitting each tile's work across workers. LibRaw's pixel
arithmetic, the overlapping-tile order and the serial oracle are unchanged.

On three full-resolution X-Trans scans exported as C-41 JPEGs, the three-pass
demosaic median fell from 1.13–1.15 s to **0.76–0.77 s**. Complete measured
exports fell by 12.5–13.5%, and every JPEG was byte-identical to the
baseline's. Stage digests and TIFFs of four scans matched the frozen baseline
and the one-worker serial oracle. Preview decodes at the 4000px inspect bound
took 29–30% less time, and full one-pass previews 15% less. Peak physical
footprint rose by at most 0.5 MiB.

## Change and exactness boundary

The full-resolution camera-scan decode runs LibRaw's three-pass Markesteijn
demosaic over overlapping 512-pixel tiles that step by 496 pixels. A 7752 ×
5184 frame forms 11 rows and 16 columns of tiles. Each tile reads its left,
upper-left, upper and upper-right neighbours' final writes, so the decoder runs
36 `2*row+col` diagonals in order. Before this change each worker took whole
tiles of a diagonal. Diagonals hold one to eight tiles and average 4.9, so most
of the eight workers waited on short diagonals and the slowest tile set each
diagonal's length.

Now a diagonal's tiles run in groups of at most one tile per worker buffer.
Within a group, each stage finishes for every tile before the next stage
starts. Workers claim the stage's jobs from a shared counter:

| Stage | Jobs per tile | Why the split keeps the serial result |
|---|---:|---|
| Copy the tile and interpolate green | 16 bands of 32 rows | Reads only the decoded image; each row writes only its own rows |
| Copy first-pass planes for the later passes | 16 bands | Row copies |
| Recalculate green (passes 2 and 3) | 16 bands, after the CFA check | Reads green two rows away |
| Red and blue at solitary greens | 16 bands | Writes one pixel per 3 × 3 cell and reads at most two pixels away |
| Red for blue and blue for red | 16 bands, after the CFA check | Reads red or blue one or three rows away |
| Red and blue in 2 × 2 green blocks | 16 bands, after the CFA check | Reads red and blue on the green hexagon |
| CIELab and derivatives | one per direction (8) | Each direction reads only its own RGB plane and writes only its own derivative plane |
| Homogeneity maps | 1 | Unchanged |
| Averaging into the image | 16 bands | Reads tile buffers and writes the tile's own image rows |

A band keeps the serial row order, so reads within a row are unaffected. A
band is safe only if no row reads a sample that another row of the same stage
writes. Three stages read rows above and below the samples they write. The new
`XTransStageSplit.h` follows their reads and writes over the frame's 6 × 6 CFA
layout before demosaicing. If any row would read another row's write, that
stage runs as one job per tile, in the original order. All 36 phases of the
X-Trans layout that LibRaw reports for the corpus pass the check, so real
X-Trans frames use bands for every stage. The four RAF files below all report
that layout with the solitary greens at row 2, column 2.

The tiles of one diagonal remain independent. Each stage ends in a barrier, so
a job reads only finished writes from earlier stages. The derivative stage no
longer needs a tile's Lab plane: each worker uses the Lab plane in its own tile
buffer, which no stage holds live at that point. The homogeneity stage still
reuses the tile's own Lab plane for its threshold map. No buffer is added and
the buffer size is unchanged.

The decode still uses at most eight demosaic workers and one 24.6 MB tile
buffer per worker. `FSC_XTRANS_WORKERS=1` keeps LibRaw's tile-by-tile raster
order with every stage over the whole tile. Non-full-resolution camera-scan
decodes run the same staged path with one pass and four directions.

## Exactness

Frozen release `FilmScanExportBenchmark` executables ran `--determinism` with
five repetitions per process. Each process hashed the unpacked mosaic, the
demosaiced, processed, post-ISO, Swift and corrected images, and the output
TIFF. For every scan, every process below produced the same digest at every
boundary in all five repetitions.

| Scan | Final candidate | Frozen baseline | Demosaiced image | Output TIFF |
|---|---|---|---|---|
| `fuji400-fresh/DSCF2833.RAF` | 8 and 1 workers | committed reference | `70092621…` | `7be6f460…` |
| `harmanphoenixii/DSCF3079.RAF` | 8 and 3 workers | 8 workers | `6caf4ac4…` | `2b69734b…` |
| `luckyc200/DSCF3811.RAF` | 8 workers | 8 workers | `acfce888…` | `74b24947…` |
| `cinestill800t/DSCF3247.RAF` | 8 and 4 workers | 8 workers | `fe5927d3…` | `c4211aff…` |

The DSCF2833 stage digests equal the committed
`camera_scan_decode_reference.json` values. Three and four workers form smaller
groups than some diagonals, so a diagonal runs as two or three groups. An
earlier candidate fell back to one job per plane, rather than per tile, when a
stage failed the CFA check. With eight workers and with one, it matched these
digests on all four scans. The fallback was simplified because no X-Trans
phase uses it.

## Full-resolution export comparison

The baseline executable is the frozen final build from the
[correction band report](correction-bands-2026-12-06.md), SHA-256 `fa5a253b`.
Its source differs from the candidate's only in `RawTherapeePipeline.cpp`,
`XTransDemosaicBody.inc` and the new `XTransStageSplit.h`. The candidate
executable's SHA-256 begins `d0c14990`. Each process exported one scan three
times with `--film-base=colorC41 --formats=jpeg`, full-resolution three-pass
`rawTherapeeCameraScan` decoding, neutral tone and no frame. Four rounds
alternated the arm order for each scan, giving 12 samples per arm and scan.
The first sample in each process is labelled `first-run` and is included.

| Median | DSCF2833 | DSCF3079 | DSCF3811 |
|---|---:|---:|---:|
| Demosaic, baseline | 1.145 s | 1.142 s | 1.131 s |
| Demosaic, candidate | 0.766 s | 0.764 s | 0.773 s |
| RAW decode, baseline | 1.557 s | 1.559 s | 1.540 s |
| RAW decode, candidate | 1.184 s | 1.176 s | 1.180 s |
| Complete export, baseline | 2.818 s | 2.865 s | 2.861 s |
| Complete export, candidate | 2.439 s | 2.487 s | 2.504 s |
| Complete export reduction | 13.5% | 13.2% | 12.5% |

Demosaic samples ranged from 1.120 to 1.311 s on the baseline and from 0.749
to 0.810 s on the candidate. Per-round candidate/baseline export ratios ranged
from 0.859 to 0.879. Every JPEG kept the same SHA-256 for its scan in both
arms. Peak physical footprint was 670.0–670.4 MiB on the baseline and
670.3–670.7 MiB on the candidate.

At the start of each export process, the three busiest other processes used
1.3–2.8 cores, mostly Spotlight indexing (`mds_stores`) and `mediaanalysisd`.
The arms alternated, and no builds or tests ran. Warm samples of the same
baseline binary in the digest runs took 1.11–1.14 s to demosaic, close to
these medians.

## Preview decodes

Camera-scan previews use the same staged path with one pass and four
directions. A small release probe, linked against each arm's production
objects, decoded two scans at the app's 640px draft and 4000px inspect bounds,
then at a bound above the sensor size for the full one-pass preview. Each
process decoded every bound six times; the first was discarded as warm-up.
Four rounds alternated the arms, giving 20 warm samples per arm, scan and
bound.

| Median wall time | Baseline | Candidate | Change |
|---|---:|---:|---:|
| DSCF2833, 3876 × 2592 inspect | 426.2 ms | 297.4 ms | −30.2% |
| DSCF3247, 3876 × 2592 inspect | 431.1 ms | 307.7 ms | −28.6% |
| DSCF2833, 7752 × 5184 one pass | 915.4 ms | 778.1 ms | −15.0% |
| DSCF3247, 7752 × 5184 one pass | 917.2 ms | 781.9 ms | −14.7% |
| DSCF2833, 594 × 396 draft | 134.8 ms | 130.0 ms | control |
| DSCF3247, 594 × 396 draft | 136.5 ms | 133.6 ms | control |

The inspect demosaic fell from about 213 ms to 98 ms. That frame has 6 × 8
tiles on 18 diagonals, averaging 2.7 tiles, so the previous scheduler left
most workers idle. The full one-pass demosaic fell from about 490 ms to
349 ms. The draft mosaic is smaller than one tile and still uses linear
interpolation; it serves as a control. Every image hash, dimension and processing flag matched between arms
at every bound.

## Band size

Builds that differed only in `xtransBandRows` exported DSCF2833 with the same
workload, rotating the order of the three arms over four rounds, 12 samples
each:

| Band rows | Demosaic median | Process medians |
|---:|---:|---|
| 16 | 0.764 s | 0.758–0.767 s |
| 32 | 0.766 s | 0.761–0.769 s |
| 64 | 0.792 s | 0.783–0.794 s |

All three produced the same JPEG. Sixteen-row bands were not measurably faster
than 32-row bands. Sixty-four-row bands were about 3% slower, consistent with
fewer jobs to balance before each stage barrier; that cause was not measured.
The change keeps 32 rows, 16 bands per tile.

## Stage costs before the change

An instrumented serial copy of the previous tile body measured about 6.2 s of
demosaic work for DSCF2833 while other work was running: CIELab and
derivatives 1.70 s, averaging 1.73 s, 2 × 2 green blocks 0.88 s, red/blue
0.58 s, solitary-green red/blue 0.46 s, green recalculation with the pass copy
0.39 s, initial green 0.19 s, homogeneity 0.15 s and the tile copy 0.07 s.
The uninstrumented serial oracle later took 4.7–4.9 s, so only the
proportions are useful. Every three-pass stage except homogeneity now splits
into at least eight jobs per tile.

## Verification

- `native/test-raw-compatibility.sh` passed. Its new `XTransStageSplitTests.cpp`
  checks that every one of the 36 phases of the X-Trans layout splits all three
  checked stages by rows. It also checks that one crafted cross-row read per
  stage keeps that stage whole, while same-row reads do not.
- `CameraScanByteIdentityTests` gained a one-pass case: a non-full-resolution
  camera-scan decode with the default workers matches `FSC_XTRANS_WORKERS=1` at
  the demosaiced and Swift-image boundaries and in its pixels. The existing
  three-pass oracle and recorded-digest cases still pass.
- The serialized release fast and RAW scopes passed 945 tests with four opt-in
  skips. A separate run with their switches enabled passed all four: the
  representative three-frame roll, repaired RAW output, and the photographic
  tone and white-balance exports.
- All five frozen preferred looks reproduced their recorded settings and PNG
  hashes from fresh RAW decodes with the candidate engine.
- Strict Swift formatting of the changed test and the documentation link check
  passed.
- After the scoped run had compiled the decoder, one comment in
  `RawTherapeePipeline.cpp` was corrected to say that one-pass decodes also use
  bands. With the final source rebuilt, all six `CameraScanByteIdentityTests`
  cases and `native/test-raw-compatibility.sh` passed again.

The color and UI scopes and the CPU/Metal comparator were not rerun: the change
is confined to the RAW decoder, and every decoded stage digest is unchanged.

## Evidence

Mac16,7 (Apple M4 Pro, 10 performance and 4 efficiency cores), 48 GiB RAM,
macOS 15.7.9 (24G830), Swift 6.1.2 and LibRaw 0.22.3. The working tree is
`e70b874` plus the uncommitted November 28 decoder changes and the December 6
[correction band scheduling](correction-bands-2026-12-06.md). Export timing
records, digest reports and their boundary comparison, binary checksums, the
CFA-layout probe, the preview decode probe and its samples, the band-size
trial, the source diff, test logs and the replayed preferences are under the
ignored local directory `dist/xtrans-stage-split-2026-12-06/`. Each timing
directory keeps its driver and analysis scripts. The private inputs and local
evidence directory are unavailable in a clean checkout.
