"""Regression checks for omissions and false-green outcomes in the native runner."""

import importlib.util
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import re
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("native_runner", Path(__file__).parents[1] / "run-tests.py")
runner = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(runner)


class TestSelection(unittest.TestCase):
    def setUp(self):
        self.cohorts = runner.load_cohorts()

    def test_exact_method_boundaries_and_unlisted_tests_stay_in_fast(self):
        pattern = runner.skip_pattern(self.cohorts, set())
        for method in sum(self.cohorts.values(), []):
            self.assertRegex("FilmScanEngineTests." + method + "(argument:)", pattern)
            self.assertIsNone(re.search(pattern, "FilmScanEngineTests." + method + "WithoutRAW()"))
        for method in [
            "FirstLoadRecipeTests/applyBeforeDecode(application:initialState:)",
            "StillPreviewPerformanceTests/newSyntheticPixelGuard()",
            "NewRegressionTests/futureTest()",
        ]:
            self.assertIsNone(re.search(pattern, "FilmScanEngineTests." + method))

    def test_combining_scopes_restores_exact_cohorts(self):
        pattern = runner.skip_pattern(self.cohorts, {"raw", "ui"})
        for scope, methods in self.cohorts.items():
            for method in methods:
                excluded = re.search(pattern, "FilmScanEngineTests." + method + "()") is not None
                self.assertEqual(excluded, scope not in {"raw", "ui"})
        self.assertIsNone(runner.skip_pattern(self.cohorts, runner.SCOPES))

    def test_inventory_rejects_renamed_or_removed_exclusions(self):
        lines = ["FilmScanEngineTests." + name + "()" for name in sum(self.cohorts.values(), [])]
        self.assertEqual(len(runner.validate_inventory("\n".join(lines), self.cohorts)), len(lines))
        with self.assertRaisesRegex(ValueError, "Stale scope selectors"):
            runner.validate_inventory("\n".join(lines[1:]), self.cohorts)
        with self.assertRaisesRegex(ValueError, "no recognizable"):
            runner.validate_inventory("Build complete!", self.cohorts)

    def test_duplicate_membership_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "scopes.json"
            cohorts = {key: value.copy() for key, value in self.cohorts.items()}
            cohorts["ui"].append(cohorts["raw"][0])
            path.write_text(json.dumps({"schemaVersion": 1, "cohorts": cohorts}))
            with self.assertRaisesRegex(ValueError, "duplicate"):
                runner.load_cohorts(path)

    def test_changes_select_dependent_work_and_unknown_native_is_conservative(self):
        cases = {
            "native/FilmScanEngine/Sources/FilmScanConverterMac/CurvesView.swift": {"ui"},
            "native/FilmScanEngine/Sources/FilmScanConverterMac/AppModel.swift": {"raw", "ui"},
            "native/FilmScanEngine/Sources/CLibRawShim/RawTherapeePipeline.cpp": {"raw", "color"},
            "native/FilmScanEngine/Sources/FilmScanEngine/Processing.swift": {"raw", "color"},
            "native/FilmScanEngine/Sources/FilmScanPreviewRenderer/StillPreviewRenderer.swift": {"raw", "color", "ui"},
            "native/FilmScanEngine/Package.swift": {"raw", "color", "ui"},
            "native/tests/test_run_tests.py": {"raw", "color", "ui"},
            "native/unknown-new-target.swift": {"raw", "color", "ui"},
            "tests/generate_raw_decode_reference.py": {"raw", "color", "ui"},
            "docs/features.md": set(),
        }
        for path, expected in cases.items():
            with self.subTest(path=path):
                self.assertEqual(runner.scopes_for_paths([path], self.cohorts)[0], expected)

    def test_shared_helpers_and_deleted_test_files_cannot_narrow_coverage(self):
        for name in ["SampleRawCorpus.swift", "FixtureLoader.swift", "IndependentViewerInspection.swift", "RemovedTests.swift"]:
            path = "native/FilmScanEngine/Tests/FilmScanEngineTests/" + name
            self.assertEqual(runner.scopes_for_paths([path], self.cohorts)[0], {"raw", "color", "ui"})

    def test_mixed_suite_file_uses_declared_types(self):
        path = "native/FilmScanEngine/Tests/FilmScanEngineTests/AdjustmentValueEditingTests.swift"
        self.assertEqual(runner.scopes_for_paths([path], self.cohorts)[0], {"ui"})

    def test_changed_ref_includes_dirty_and_untracked_paths(self):
        calls = []

        def git(command, **kwargs):
            calls.append(command)
            if command[1] == "rev-parse":
                return "a" * 40 + "\n"
            if command[1] == "diff":
                return b"native/with spaces.swift\0native/tracked.swift\0"
            return b"native/untracked.swift\0"

        with patch.object(runner.subprocess, "check_output", side_effect=git):
            self.assertEqual(runner.changed_paths("main"), ["native/tracked.swift", "native/untracked.swift", "native/with spaces.swift"])
        self.assertIn("--end-of-options", calls[0])
        self.assertEqual(calls[1][-1], "--")


class TestInvocation(unittest.TestCase):
    # Small independent cohorts make omissions visible at the CLI boundary;
    # helper-only tests cannot detect main() ignoring a requested scope.
    cohorts = {
        "raw": ["RawTests/decode"],
        "color": ["ColorTests/reference"],
        "ui": ["UITests/nativeInput"],
        "benchmarks": ["BenchmarkTests/measure"],
    }

    def test_cli_scopes_reach_the_serial_swift_command_and_report(self):
        cases = [
            ([], set(), []),
            (["--scope", "raw", "--scope", "ui"], {"raw", "ui"}, []),
            (["--enable-code-coverage"], set(), []),
            (["--scope", "full", "--skip-build", "--configuration", "release",
              "--enable-code-coverage"], {"raw", "color", "ui", "benchmarks"}, []),
            (["--scope", "ui", "--changed-since", "main"], {"raw", "color", "ui"},
             ["native/FilmScanEngine/Sources/FilmScanEngine/Processing.swift"]),
        ]
        methods = {"OrdinaryTests/alwaysRun", *sum(self.cohorts.values(), [])}
        inventory = "\n".join("FilmScanEngineTests." + name + "()" for name in sorted(methods))
        for arguments, expected_scopes, changes in cases:
            with self.subTest(arguments=arguments), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                package = root / "native/FilmScanEngine"
                package.mkdir(parents=True)
                (package / "Package.swift").write_text("// fake package\n")
                expected = {"OrdinaryTests/alwaysRun"}
                for scope in expected_scopes:
                    expected.update(self.cohorts[scope])
                log = f"✔ Test run with {len(expected)} tests passed after 0.1 seconds."
                output = root / "result"
                with patch.object(runner, "ROOT", root), patch.object(runner, "PACKAGE", package), \
                     patch.object(runner, "load_cohorts", return_value=self.cohorts), \
                     patch.object(runner, "changed_paths", return_value=changes) as changed, \
                     patch.object(runner, "run_logged", side_effect=[(0, inventory), (0, log)]) as execute, \
                     redirect_stdout(io.StringIO()):
                    self.assertEqual(runner.main(arguments + ["--output", str(output)]), 0)
                self.assertEqual(execute.call_count, 2)
                listing, command = [call.args[0] for call in execute.call_args_list]
                report = json.loads((output / "summary.json").read_text())
                self.assertEqual(report["selectedTests"], sorted(expected))
                self.assertEqual(set(report["scopes"]), {"fast", *expected_scopes})
                self.assertEqual(report["inventoryCommand"], listing)
                self.assertEqual(report["testCommand"], command)
                self.assertIn("list", listing)
                self.assertIn("--no-parallel", command)
                self.assertEqual("--skip-build" in command, "--enable-code-coverage" not in arguments)
                self.assertEqual("--skip-build" in listing, "--skip-build" in arguments)
                for invocation in (listing, command):
                    configuration = "release" if "release" in arguments else "debug"
                    self.assertEqual(invocation[invocation.index("-c") + 1], configuration)
                    self.assertEqual("--enable-code-coverage" in invocation,
                                     "--enable-code-coverage" in arguments)
                if expected == methods:
                    self.assertNotIn("--skip", command)
                else:
                    pattern = command[command.index("--skip") + 1]
                    for method in methods:
                        self.assertEqual(bool(re.search(pattern, "FilmScanEngineTests." + method + "()")),
                                         method not in expected, method)
                if changes:
                    changed.assert_called_once_with("main")
                    self.assertEqual(report["changeReasons"], [{"path": changes[0], "adds": ["color", "raw"]}])
                else:
                    changed.assert_not_called()

    def test_plan_reports_changed_scope_union_without_building_or_writing(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "must-not-exist"
            console = io.StringIO()
            with patch.object(runner, "load_cohorts", return_value=self.cohorts), \
                 patch.object(runner, "changed_paths", return_value=[
                     "native/FilmScanEngine/Sources/FilmScanConverterMac/CurvesView.swift"]), \
                 patch.object(runner, "run_logged") as execute, redirect_stdout(console):
                self.assertEqual(runner.main([
                    "--scope", "raw", "--changed-since", "main", "--plan", "--output", str(output)]), 0)
            execute.assert_not_called()
            self.assertFalse(output.exists())
            report = json.loads(console.getvalue())
            self.assertEqual(report["scopes"], ["fast", "raw", "ui"])
            self.assertEqual(report["excluded"], {
                "color": self.cohorts["color"], "benchmarks": self.cohorts["benchmarks"]})
            self.assertNotIn("sourceFingerprint", report)


class TestCompletion(unittest.TestCase):
    def test_success_requires_exit_and_swift_testing_summary(self):
        good = "✔ Test run with 887 tests passed after 25.123 seconds."
        self.assertTrue(runner.completion(good, 0)["passed"])
        for text, code in [(good, 1), ("Build complete!", 0), ("Test run with 0 tests passed after 0.0 seconds.", 0), ("Test run with 887 tests failed after 25.123 seconds with 1 issue.", 0)]:
            self.assertFalse(runner.completion(text, code)["passed"])

    def test_skips_and_failures_remain_visible(self):
        text = '✘ Test "Missing RAW" skipped: "input unavailable"\n✘ Test "Optional probe" skipped.\n✔ Test "Excluded skipped scratches" passed after 0.01 seconds.\n✘ Test "Drag" failed after 5.0 seconds.\n✘ Test run with 3 tests failed after 5.1 seconds with 1 issue.'
        result = runner.completion(text, 1)
        self.assertFalse(result["passed"])
        self.assertEqual(len(result["skips"]), 2)
        self.assertEqual(len(result["failures"]), 2)

    def test_runner_rejects_partial_execution_and_zero_exit_without_summary(self):
        # Exercise orchestration, not only the summary parser: a valid discovery
        # followed by less coverage must fail even when the subprocess exits zero.
        cohorts = runner.load_cohorts()
        inventory = "\n".join(
            "FilmScanEngineTests." + name + "()"
            for name in sum(cohorts.values(), []) + ["NewTests/ordinary"])
        cases = [
            (0, "✔ Test run with 1 test passed after 0.1 seconds.", 0),
            (0, "✔ Test run with 2 tests passed after 0.1 seconds.", 1),
            (0, "Build complete!", 1),
            (1, "✔ Test run with 1 test passed after 0.1 seconds.", 1),
        ]
        for code, log, expected in cases:
            with self.subTest(log=log, code=code), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                package = root / "native/FilmScanEngine"
                (package / "Sources").mkdir(parents=True)
                (package / "Tests").mkdir()
                (package / "Package.swift").write_text("// fake package\n")
                output = root / "result"
                with patch.object(runner, "ROOT", root), patch.object(runner, "PACKAGE", package), \
                     patch.object(runner, "run_logged", side_effect=[(0, inventory), (code, log)]) as execute, \
                     redirect_stdout(io.StringIO()):
                    self.assertEqual(runner.main(["--output", str(output)]), expected)
                self.assertEqual(execute.call_count, 2)
                self.assertEqual(json.loads((output / "summary.json").read_text())["result"]["passed"], expected == 0)

    def test_inventory_build_failure_never_runs_tests(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            package = root / "native/FilmScanEngine"
            package.mkdir(parents=True)
            (package / "Package.swift").write_text("// fake package\n")
            with patch.object(runner, "ROOT", root), patch.object(runner, "PACKAGE", package), \
                 patch.object(runner, "run_logged", return_value=(1, "build failed")) as execute, \
                 redirect_stdout(io.StringIO()):
                self.assertEqual(runner.main(["--output", str(root / "result")]), 1)
            self.assertEqual(execute.call_count, 1)


if __name__ == "__main__":
    unittest.main()
