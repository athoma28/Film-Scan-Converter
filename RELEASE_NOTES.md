# Release Notes

These notes describe versioned macOS artifacts. See
[development status](docs/development/native-macos.md) for current source
behavior, verification, and remaining limitations.

## Film Scan Converter 0.4.0

Version 0.4.0, build 6, runs on Apple Silicon Macs with macOS 14 or later.
It is an ad-hoc-signed technical prerelease. Changes below cover the full
range since [0.3.0 Beta 1](https://github.com/athoma28/Film-Scan-Converter/releases/tag/v0.3.0-beta.1).

### Editing and export

- **Copy All Edits** and **Paste All Edits** use Command-C and Command-V in
  the scan workspace. They carry the look, film base and inversion,
  calibration, crop and perspective geometry, orientation, and healing
  strokes. Film-base measurements are recalculated for the destination.
  Text fields retain their standard copy and paste shortcuts.
- Selective Sync & Paste continues to transfer chosen adjustment groups.
  Older clipboard snapshots still apply their tone and color adjustments.
- The **Corrections** menu adds Film Base, Rotate Left, and Rotate Right.
  Film Base gives direct access to the negative, Slide, and Original choices.
- **File → Quick Export JPEG** (Option-Command-E) saves selected scans beside
  their sources at 95% quality with their current image edits and no added
  export border or padding.
- The Export inspector keeps actions readable at narrow widths, shows when
  cancellation is draining, and restores import availability after it finishes.
  Export queue jobs retain their own destination and options, and result
  reporting follows the input order.

### Film detection and framing

- Auto Frame looks for the exposed picture inside the holder, rebate, and
  sprockets. It can rectify perspective when four reliable edges show skew.
  Changing Dark or Light Threshold selects brightness-based detection.
- Automatic film-base selection requires stronger evidence for Slide and
  treats ambiguous color scans as C-41 unless a confirmed roll hint applies.
  Slide remains selectable by hand.
- In local checks, false Slide guesses dropped from seven to zero across 58
  RAW scans of known negative stocks. Four of 34 converted JPEGs were
  recognized as positive examples. Captures of actual reversal film still
  need validation.
- Auto Frame found the picture area on 14 of 16 reviewed RAW previews.
  Two weak-edge scans used fallback detection and retained some sprockets.

### Roll browsing and controls

- Large rolls use two background thumbnail workers and reuse roll-order and
  stack lookups as the selected scan changes. Fast navigation cancels
  superseded cold RAW drafts, and retained full RAW previews reuse their
  prepared interaction images.
- Short keyboard and numeric edits keep a responsive preview before exact
  refinement. Collapsed and inactive inspector sections defer work, and
  changing clipping diagnostics refreshes fewer controls.
- Looks, saved presets, older clipboard snapshots, and Reset Adjustments
  survive first-load film-base initialization. Early orientation and threshold
  changes also retain the automatic film-base choice.
- Curve insertion and point dragging handle channel and scan changes more
  reliably. Numeric entry uses the shared field behavior, and Reset All
  records one undo step. Grading wheels align the displayed hue, marker
  radius, and pointer input.
- Narrow inspectors retain readable framing controls and named accessibility
  actions. Preset thumbnails reuse prepared tiles after temporary hiding,
  and brush-mask previews avoid extra image copies and resampling.

### Rendering, decoding, and compatibility

- Photographic Temperature and Tint taper as a display channel approaches
  black, preserving detail under strong color casts in CPU exports and Metal
  previews. The five recorded preferred looks matched fresh renders.
- Basic legacy black-and-white previews now match the CPU export path for
  migrated tone settings.
- Standard-image decoding uses less memory and packs 8-bit samples directly
  into the final image. Documented JPEG, preview, and TIFF-orientation checks
  preserved their decoded pixels and dimensions.
- The legacy RawPy-compatible path restores the historical half-size X-T5
  output with LibRaw 0.22.2 and 0.22.3. Geometry operations avoid some
  full-image copies, and low-ISO sharpening uses bounded row workers.
- Native test tooling adds fast, UI, RAW, color, and full scopes with
  change-aware GitHub CI. Regression additions cover real RAW browsing,
  preview parity, native controls, export ordering, and saved edit recovery.
  Project documentation explains the native app's origins and distinguishes
  the maintained legacy Python workflows.
- Both hosted CI lanes now use macOS 15 with Xcode 16.2 and 16.4 following
  the retirement of the GitHub-hosted macOS 14 image. macOS 14 remains the
  app's minimum OS. Explicit numeric types keep grading-wheel geometry
  compatible with both Swift toolchains. Instrumented tests use SwiftPM's
  standard test invocation so it writes coverage reports. The native curve
  regression uses a graph-background click to set up marker selection and
  waits for scan loading independently of preview rendering.

### Verification and limitations

Local release checks on Apple Silicon covered the 972-test native suite
(946 passes and 26 skips), all four opt-in RAW workflows, all 4,692 CPU/Metal
comparator cases, the five preferred-look renders, and legacy and RAW
compatibility checks. The release page records CI and archive verification.
This build has no Apple notarization, and installation on an independent
Mac remains unverified. See [Installation](docs/installation.md) for the
macOS opening steps.

[Compare the changes since 0.3.0 Beta 1](https://github.com/athoma28/Film-Scan-Converter/compare/v0.3.0-beta.1...v0.4.0)

## Film Scan Converter 0.3.0 Beta 1 — October 12, 2026 (PDT)

Beta 1 packages version 0.3.0, build 4 of the native macOS application for
Apple Silicon Macs running macOS 14 or later. It is an ad-hoc-signed technical
beta and is not Apple-notarized.

- Selective Sync & Paste transfers Exposure, Tone, Color & Balance, Curves,
  and Grading independently while preserving each destination's film base,
  calibration, framing, and local repairs. Exposure starts unchecked.
- Exports default beside each source, with an optional common destination.
  Queued destinations remain fixed, and late filename collisions preserve
  existing files and report an error.
- Editable dust masks, Auto Repair Mask, and a Healing Brush with automatic
  nearby texture or an Option-click donor. Completed repairs persist,
  support Undo/Redo, and apply before framing and inversion in preview/export.
- Relaunch restores open scans, sidebar order, and selection, including paths
  on disconnected drives. Close All Scans preserves source files and edits.
- Resizable and collapsible inspector, native editing toolbar, exact numeric
  adjustment entry, and optional factory-look thumbnails rendered from the scan.
- RAW revisits can display retained corrected canvases while full detail reloads.
  Cached CPU preparation reduces repeated geometry work. Photographic correction,
  X-Trans decoding, and lossless PNG writing include further optimizations.
- Stronger protection for unreadable settings, stale framing/repair results,
  cancellation, and Undo/Redo during active adjustment gestures.

Release-source verification reported 924 native tests: 902 passed, 22 intentional
skips, and zero failures. All 4,608 comparator cases passed: 4,164 GPU comparisons
within the existing 2/255 tolerance and 444 verified CPU routes. Six
full-resolution photographs passed same-source preview checks and exact reopened
production-CPU TIFF checks. The repaired-RAW output,
three-frame roll/re-export/relaunch workflow, TIFF/JPEG/PNG/DNG output-reader
contract, and all five freshly rendered preferred-look checkpoints passed.
Legacy Python, diagnostic runner/contracts, storage-tool safety tests, RAW
compatibility, strict Swift formatting, documentation links, and a strict MkDocs
build also passed. The release packager validates the app and extracted ZIP,
dependency closure, licenses, ad-hoc signatures, and archive checksum. The release
page records the source commit, artifact hashes, and GitHub Actions acceptance.

Release CI follow-through updated Xcode 16.2 assertion compatibility and the
native numeric-field test's activation/focus setup. Production code and the
preferred-look ledger remained unchanged. CI now runs that interaction check
explicitly and requires completed test summaries for both it and the full
regression suite; final macOS 14/15 outcomes are recorded on the release page.

Compatibility: repair-bearing settings use schema 3. Earlier builds reject
these stores instead of discarding repairs; settings without repairs retain
schema 2. Factory looks and color defaults are unchanged.

Known limitations: the beta is not notarized and independent-Mac installation
review remains incomplete. Photographic dust quality and real Noise/HDR repeated
captures need broader review. Stack alignment handles translation only. Processed
DNG contains RGB output rather than untouched sensor RAW, and reader support
varies. Restored rolls do not resume enabled stacks, export jobs, flat fields,
or transient history. Opt-in performance studies and broad camera coverage are
outside the release regression gates. See [Features](docs/features.md) and
[development status](docs/development/native-macos.md).

## Film Scan Converter 0.2.0 Beta 3 — September 25, 2026 (PDT)

Beta 3 packages version 0.2.0, build 3 of the native macOS application for
Apple Silicon Macs running macOS 14 or later. It is an ad-hoc-signed technical
beta and is not Apple-notarized.

- Film Base choices for Color C-41, color cyan-mask, B&W negative, Slide, and
  Original, plus nine factory looks and saved presets based on public controls.
  Applying a look preserves each frame's film base, calibration, and geometry.
- Separate Highlights/Shadows and Whites/Blacks controls, plus independent
  Shadow Floor, Midtone Level, and Highlight Ceiling controls. Existing saved
  edits keep their earlier tone response until the user changes a promoted
  control.
- Faster RAW navigation with bounded retained previews, cached corrected
  images, and sharper interactive adjustment previews followed by exact
  full-source refinement.
- Frame ratios for perspective correction, projected alignment grids, keyboard
  corner nudges, and preserved crop/history behavior across orientation changes.
- Deferred look transfer for scans that have not finished decoding, with
  consistent preview, export, contact-sheet, undo/redo, and relaunch behavior.

Final-source verification recorded 739 native tests with 17 opt-in skips and
zero issues, 4,608 CPU/Metal comparator cases with no render failures, all 24
diagnostic Python tests, and strict Swift formatting. Six full-resolution
photographs passed same-source CPU/Metal checks and reopened 16-bit TIFF checks;
a three-frame Fuji roll export and relaunch workflow also passed. The release
packager validates the app bundle, extracted archive, bundled dependencies and
licenses, signatures, and ZIP checksum.

Known limitations: the beta is not notarized and has not passed independent-Mac
installation review. Independent repeated captures for real Noise/HDR quality
checks remain unavailable. Dust detection is diagnostic only, stack alignment
handles translation only, and DNG export contains processed RGB rather than
untouched sensor RAW. See [Features](docs/features.md) and
[development status](docs/development/native-macos.md) for current details.

## Film Scan Converter 0.2.0 Beta 2 — September 9, 2026

Beta 2 packages version 0.2.0, build 2 of the native macOS application for
Apple Silicon Macs running macOS 14 or later. It is an ad-hoc-signed technical
beta and is not Apple-notarized.

- Develop, Geometry, Calibrate, and Export inspector pages with contextual
  conversion, tone/color, film-base, crop, and output controls.
- Colour-accurate staged RAW previews, parallel Fuji unpack and deterministic
  X-Trans wavefront demosaic, plus selected-file three-pass decode retention
  for settings-only re-export.
- Darkroom film/paper inversion, B&W tone curves with CPU/GPU parity, presets,
  roll-wide look transfer, and import-ordered navigation.
- Original-capture Noise/HDR stacking with bounded memory and temporary disk
  storage, explicit upgrade failures, and one output per enabled stack.
- Shared viewport/overlay coordinates, stable Original comparison and source
  upgrades, truthful full-output dimensions, and dependent manual-crop
  invalidation when upstream geometry changes.
- Undo/Redo preserves the uncropped canvas while Manual Crop or Straighten
  remains open, including when restoring geometry after Reset Corrections.
- Perspective and film-base sampling retain the original scan through
  adjustments, presets, Reset, and Undo/Redo. Original comparison is locked
  until the tool closes and restores the prior comparison view.
- Contact-sheet PDF export for selected or all scans: 12 corrected previews per
  Letter-size page, filenames, import order, and one tile per enabled stack.
  Edits are captured at export start; cancellation, failures, and existing PDFs
  are handled without leaving an incomplete sheet or replacing an earlier one.
- Manual Crop now offers square, common landscape, and portrait aspect ratios.
  Ratios stay fixed while drawing and resizing and are saved per scan with
  Undo/Redo. Switching to Free retains the current crop.
- Bounded CPU preview statistics and faster Darkroom analysis. The beta's
  isolated textured-input benchmark measured 103.34 → 43.83 ms p50; process
  peak increased 13.84 → 16.76 MB. Exact output references remain unchanged.

Strict Swift formatting passed. The full native release suite reported 595
tests (585 passing records and 10 opt-in skips) in 325.206 seconds with normal
macOS graphics access. The legacy Python suite ran 24 tests: 23 passed and one
was skipped. Packaged-app, extracted-archive, dependency, license, signature,
and checksum validation are performed by the release packager. Further local
viewport/manual-crop, duplicate-stack, and independent-reader checks are
recorded in [development status](docs/development/native-macos.md). Detailed
timings and source states are in the
[analysis benchmark](docs/performance/preview-analysis.md).

Remaining validation includes broader photographic and real-roll/stack
judgment, Preview/Photos review on an independent Mac, and notarized distribution.
Native dust detection is diagnostic only. Processed DNG contains RGB output,
not untouched sensor RAW. See [Features](docs/features.md) for the current
source's limitations; they may differ from this beta.

## Earlier Releases

[Film Scan Converter 0.2.0 Beta 2](https://github.com/athoma28/Film-Scan-Converter/releases/tag/v0.2.0-beta.2)
was published September 9, 2026. It is an ad-hoc-signed technical beta for
Apple Silicon Macs running macOS 14 or later and is not Apple-notarized.

[Film Scan Converter 0.2.0 Beta 1](https://github.com/athoma28/Film-Scan-Converter/releases/tag/v0.2.0-beta.1)
was published August 14, 2026 for Apple Silicon Macs on macOS 14 or later.
It is ad-hoc signed and is not Apple-notarized. Its release page preserves the
artifact-specific feature list and verification.

Download the ZIP and matching SHA-256 file from the release page and follow
[Installation](docs/installation.md). Release artifacts identify their own
source commit, version/build, checksums, and validation under the
[release runbook](docs/development/native-release.md).
