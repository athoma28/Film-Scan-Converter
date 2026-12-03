#!/usr/bin/env python3
"""Run broad native regressions plus explicitly relevant expensive cohorts."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "native/FilmScanEngine"
MANIFEST = Path(__file__).with_name("test-scopes.json")
SCOPES = {"raw", "color", "ui", "benchmarks"}
UI_FILES = {
    "AdjustmentSlider.swift", "ColorWheelControl.swift", "ContentView.swift",
    "CurvesView.swift", "DustRepairOverlay.swift", "FilmScanConverterMacApp.swift",
    "InspectorSection.swift", "PresetPreviewStrip.swift", "PreviewOverlays.swift",
    "ScanSidebarRow.swift", "WorkspaceLayout.swift",
}


def load_cohorts(path=MANIFEST):
    data = json.loads(path.read_text())
    if data.get("schemaVersion") != 1 or set(data.get("cohorts", {})) != SCOPES:
        raise ValueError("Unsupported test scope manifest")
    cohorts = data["cohorts"]
    seen = set()
    for names in cohorts.values():
        for name in names:
            if not re.fullmatch(r"\w+/\w+", name) or name in seen:
                raise ValueError(f"Invalid or duplicate test selector: {name}")
            seen.add(name)
    return cohorts


def changed_paths(ref):
    # Resolve first so revisions cannot be interpreted as command options.
    commit = subprocess.check_output(
        ["git", "rev-parse", "--verify", "--end-of-options", ref + "^{commit}"],
        cwd=ROOT, text=True,
    ).strip()
    tracked = subprocess.check_output(
        ["git", "diff", "--name-only", "-z", commit, "--"], cwd=ROOT,
    )
    untracked = subprocess.check_output(
        ["git", "ls-files", "--others", "--exclude-standard", "-z"], cwd=ROOT,
    )
    return sorted(set((tracked + untracked).decode().strip("\0").split("\0")) - {""})


def scopes_for_paths(paths, cohorts):
    selected, reasons = set(), []
    for path in paths:
        name = Path(path).name
        if path.startswith("native/FilmScanEngine/Tests/") and name.endswith(".swift"):
            source = ROOT / path
            if not source.is_file():
                scopes = SCOPES - {"benchmarks"}
            else:
                # Inspect declared suite names, not filenames: several files contain
                # separate pure and hosted suites. New tests are in the broad base.
                text = source.read_text()
                suites = set(re.findall(r"(?:struct|class)\s+(\w+)", text))
                scopes = (
                    {scope for scope, tests in cohorts.items()
                     if scope != "benchmarks" and any(t.split("/")[0] in suites for t in tests)}
                    if re.search(r"@Test\b", text) else SCOPES - {"benchmarks"}
                )
        elif path.startswith("native/FilmScanEngine/Sources/FilmScanConverterMac/"):
            scopes = {"ui"} if name in UI_FILES else {"raw", "ui"}
        elif path.startswith("native/FilmScanEngine/Sources/CLibRaw"):
            scopes = {"raw", "color"}
        elif path.startswith("native/FilmScanEngine/Sources/FilmScanPreviewRenderer/"):
            scopes = {"raw", "color", "ui"}
        elif path.startswith("native/FilmScanEngine/Sources/FilmScanEngine/"):
            scopes = {"raw", "color"}
        elif path.startswith("native/") or path in {
            ".github/workflows/native-engine.yml",
            "tests/generate_native_snapshots.py", "tests/generate_raw_decode_reference.py",
        }:
            # Unknown native/build/fixture changes must never silently narrow coverage.
            scopes = SCOPES - {"benchmarks"}
        else:
            scopes = set()
        selected.update(scopes)
        if scopes:
            reasons.append({"path": path, "adds": sorted(scopes)})
    return selected, reasons


def test_id(line):
    match = re.fullmatch(r"FilmScanEngineTests\.(\w+/\w+)\(.*\)", line.strip())
    return match[1] if match else None


def validate_inventory(output, cohorts):
    inventory = {value for line in output.splitlines() if (value := test_id(line))}
    if not inventory:
        raise ValueError("SwiftPM returned no recognizable test inventory")
    missing = set().union(*map(set, cohorts.values())) - inventory
    if missing:
        raise ValueError("Stale scope selectors (update manifest): " + ", ".join(sorted(missing)))
    return inventory


def skip_pattern(cohorts, selected):
    omitted = sorted(t for scope, tests in cohorts.items() if scope not in selected for t in tests)
    # Include the method boundary: nativeCancellation must not match a future
    # nativeCancellationWithoutRAW test. Arguments are supplied by Swift Testing.
    return "(?:^|\\.)(?:" + "|".join(map(re.escape, omitted)) + ")\\(" if omitted else None


def completion(output, returncode):
    matches = re.findall(r"Test run with ([1-9]\d*) tests? (passed|failed) after ([\d.]+) seconds", output)
    if not matches:
        return {"passed": False, "reason": "No nonempty Swift Testing completion summary", "exitCode": returncode}
    count, outcome, seconds = matches[-1]
    return {
        "passed": returncode == 0 and outcome == "passed",
        "reportedTests": int(count), "outcome": outcome, "seconds": float(seconds),
        "exitCode": returncode,
        "skips": [line for line in output.splitlines() if re.match(r'^.*?Test ".*" skipped(?:[ .:]|$)', line)],
        "failures": [line for line in output.splitlines() if "✘" in line and not re.match(r'^.*?Test ".*" skipped(?:[ .:]|$)', line)],
    }


def run_logged(command, path):
    display = command.copy()
    if "--skip" in display:
        display[display.index("--skip") + 1] = "<scope exclusions; exact command in summary.json>"
    print("Running: " + shlex.join(display), flush=True)
    print("Log: " + str(path), flush=True)
    with path.open("w") as log:
        result = subprocess.run(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
    return result.returncode, path.read_text(errors="replace")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scope", action="append", choices=["fast", "raw", "color", "ui", "benchmarks", "full"],
                        help="Add a cohort to the broad fast base; repeat to combine. Default: fast.")
    parser.add_argument("--changed-since", help="Add conservative cohorts for tracked/untracked changes since a Git commit/ref")
    parser.add_argument("--plan", action="store_true", help="Print selection without building or running tests")
    parser.add_argument("--configuration", choices=["debug", "release"], default="debug")
    parser.add_argument("--enable-code-coverage", action="store_true")
    parser.add_argument("--skip-build", action="store_true",
                        help="Use an existing exact build for discovery and non-coverage tests")
    parser.add_argument("--output", type=Path, help="Fresh directory for inventory, full log and JSON summary")
    args = parser.parse_args(argv)
    cohorts = load_cohorts()
    requested = set(args.scope or ["fast"])
    selected = set(SCOPES) if "full" in requested else requested & SCOPES
    reasons = []
    if args.changed_since:
        additions, reasons = scopes_for_paths(changed_paths(args.changed_since), cohorts)
        selected |= additions
    excluded = {scope: tests for scope, tests in cohorts.items() if scope not in selected}
    report = {
        "createdUTC": datetime.now(timezone.utc).isoformat(),
        "scopes": ["fast", *sorted(selected)], "changeReasons": reasons,
        "excluded": excluded, "configuration": args.configuration,
        "codeCoverage": args.enable_code_coverage,
        "scopeManifestSHA256": hashlib.sha256(MANIFEST.read_bytes()).hexdigest(),
        "runnerSHA256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "note": "Scopes select tests, not prerequisites. RAW can skip without private inputs; opt-in acceptance and benchmarks still require their documented environment switches. External C++/Metal/release gates remain separate.",
    }
    if args.plan:
        print(json.dumps(report, indent=2))
        return 0
    output = (args.output or ROOT / "dist/native-tests" / datetime.now().strftime("%Y%m%d-%H%M%S-%f")).resolve()
    output.mkdir(parents=True, exist_ok=False)
    source_hashes = {
        str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
        for tree in [PACKAGE / "Sources", PACKAGE / "Tests"]
        for path in sorted(tree.rglob("*")) if path.is_file()
    }
    source_hashes["native/FilmScanEngine/Package.swift"] = hashlib.sha256((PACKAGE / "Package.swift").read_bytes()).hexdigest()
    (output / "source-hashes.json").write_text(json.dumps(source_hashes, indent=2) + "\n")
    report["sourceFingerprint"] = hashlib.sha256(json.dumps(source_hashes, sort_keys=True).encode()).hexdigest()
    print("Scopes: " + ", ".join(report["scopes"]), flush=True)
    swift = ["swift", "test", "--disable-sandbox", "--package-path", str(PACKAGE), "-c", args.configuration]
    if args.enable_code_coverage:
        swift.append("--enable-code-coverage")
    inventory_command = swift + ["list"] + (["--skip-build"] if args.skip_build else [])
    report["inventoryCommand"] = inventory_command
    code, listing = run_logged(inventory_command, output / "inventory.log")
    if code:
        report["result"] = {"passed": False, "reason": "Inventory/build failed", "exitCode": code}
    else:
        try:
            inventory = validate_inventory(listing, cohorts)
        except ValueError as error:
            report["result"] = {"passed": False, "reason": str(error)}
        else:
            report["discoveredTests"] = len(inventory)
            report["selectedTests"] = sorted(inventory - set().union(set(), *map(set, excluded.values())))
            command = swift + ["--no-parallel"]
            # SwiftPM 6.1 removes the coverage directory when it tests with --skip-build.
            if not args.enable_code_coverage:
                command.append("--skip-build")
            pattern = skip_pattern(cohorts, selected)
            if pattern:
                command += ["--skip", pattern]
            report["testCommand"] = command
            code, log = run_logged(command, output / "tests.log")
            report["result"] = completion(log, code)
            if report["result"].get("reportedTests") != len(report["selectedTests"]):
                report["result"]["passed"] = False
                report["result"]["reason"] = "Executed test count differs from the selected inventory"
    (output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
    result = report["result"]
    print(json.dumps({k: v for k, v in result.items() if k not in {"skips", "failures"}}, indent=2))
    print(f"Summary: {output / 'summary.json'}")
    for line in result.get("failures", [])[-12:]:
        print(line)
    if result.get("skips"):
        print(f"Explicit skips: {len(result['skips'])}; details in summary.json")
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
