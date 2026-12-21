"""Exercise the baseline scripts with controlled typechecker output."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[4] / "scripts"


class TypecheckBaselineTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "backend").mkdir()
        (self.root / "bin").mkdir()
        self.baseline = self.root / "backend/typecheck-baseline.json"
        self.baseline.write_text('{"count": 9, "errors": {}}')
        self.original = self.baseline.read_bytes()
        self.output = self.root / "output.json"
        stub = self.root / "bin/uv"
        stub.write_text(
            '#!/bin/sh\ncat "$TYPECHECK_OUTPUT"\nexit "$TYPECHECK_STATUS"\n'
        )
        stub.chmod(0o755)
        self.env = {
            **os.environ,
            "PATH": str(self.root / "bin") + os.pathsep + os.environ["PATH"],
            "TYPECHECK_OUTPUT": str(self.output),
            "TYPECHECK_STATUS": "1",
        }

    def run_script(self, name="update-typecheck-baseline.sh"):
        return subprocess.run(
            ["bash", str(SCRIPTS / name)],
            cwd=self.root,
            env=self.env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_errors_are_recorded_and_accepted_by_gate(self):
        self.env["TYPECHECK_STATUS"] = "0"
        diagnostic = {
            "severity": "error",
            "file": "app/example.py",
            "message": "Wrong type",
            "range": {"start": {"line": 2, "character": 4}},
        }
        self.output.write_text(
            json.dumps(
                {
                    "summary": {"filesAnalyzed": 3},
                    "generalDiagnostics": [
                        diagnostic,
                        diagnostic,
                        {**diagnostic, "severity": "warning"},
                    ],
                }
            )
        )
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        baseline = json.loads(self.baseline.read_text())
        self.assertEqual(baseline["count"], 2)
        self.assertEqual(baseline["errors"], {"app/example.py [] Wrong type": 2})
        gate = self.run_script("check-typecheck-baseline.sh")
        self.assertEqual(gate.returncode, 0, gate.stderr)

    def test_clean_report_records_zero(self):
        self.env["TYPECHECK_STATUS"] = "0"
        self.output.write_text(
            '{"generalDiagnostics": [], "summary": {"filesAnalyzed": 3}}'
        )
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            json.loads(self.baseline.read_text()), {"count": 0, "errors": {}}
        )

    def report(self, *diagnostics, status="1"):
        self.env["TYPECHECK_STATUS"] = status
        self.output.write_text(
            json.dumps(
                {
                    "summary": {"filesAnalyzed": 3},
                    "generalDiagnostics": [
                        {
                            "severity": "error",
                            "file": str(self.root / "backend" / file),
                            "rule": "reportArgumentType",
                            "message": message,
                            "range": {"start": {"line": line, "character": 0}},
                        }
                        for file, line, message in diagnostics
                    ],
                }
            )
        )

    def gate_after_baseline(self, *diagnostics):
        self.report(("app/a.py", 1, "Old problem"), ("app/b.py", 5, "Other problem"))
        self.assertEqual(self.run_script().returncode, 0)
        self.report(*diagnostics)
        return self.run_script("check-typecheck-baseline.sh")

    def test_baseline_keys_are_relative_and_line_free(self):
        self.report(("app/a.py", 1, "Old problem"))
        self.run_script()
        self.assertEqual(
            json.loads(self.baseline.read_text())["errors"],
            {"app/a.py [reportArgumentType] Old problem": 1},
        )

    def test_gate_keeps_known_errors_passing(self):
        gate = self.gate_after_baseline(
            ("app/a.py", 1, "Old problem"), ("app/b.py", 5, "Other problem")
        )
        self.assertEqual(gate.returncode, 0, gate.stdout)

    def test_gate_accepts_moved_code(self):
        gate = self.gate_after_baseline(
            ("app/a.py", 40, "Old problem"), ("app/b.py", 9, "Other problem")
        )
        self.assertEqual(gate.returncode, 0, gate.stdout)

    def test_gate_accepts_improvement(self):
        gate = self.gate_after_baseline(("app/a.py", 1, "Old problem"))
        self.assertEqual(gate.returncode, 0, gate.stdout)
        self.assertIn("Improved", gate.stdout)

    def test_gate_catches_new_error_when_total_is_unchanged(self):
        gate = self.gate_after_baseline(
            ("app/a.py", 1, "Old problem"), ("app/c.py", 2, "New problem")
        )
        self.assertEqual(gate.returncode, 1)
        self.assertIn("app/c.py [reportArgumentType] New problem", gate.stdout)
        self.assertIn("::error file=backend/app/c.py,line=3::", gate.stdout)

    def test_gate_catches_another_copy_of_a_known_error(self):
        gate = self.gate_after_baseline(
            ("app/a.py", 1, "Old problem"),
            ("app/a.py", 8, "Old problem"),
            ("app/b.py", 5, "Other problem"),
        )
        self.assertEqual(gate.returncode, 1)

    def test_gate_fails_on_unreadable_or_failed_report(self):
        self.gate_after_baseline()
        for status, text in (
            ("0", "not JSON"),
            ("0", "{}"),
            ("2", '{"generalDiagnostics": [], "summary": {"filesAnalyzed": 3}}'),
        ):
            self.env["TYPECHECK_STATUS"] = status
            self.output.write_text(text)
            gate = self.run_script("check-typecheck-baseline.sh")
            self.assertNotEqual(gate.returncode, 0, text)
            self.assertNotIn("passed", gate.stdout)

    def test_gate_fails_when_no_files_were_analyzed(self):
        self.gate_after_baseline()
        self.output.write_text(
            '{"generalDiagnostics": [], "summary": {"filesAnalyzed": 0}}'
        )
        gate = self.run_script("check-typecheck-baseline.sh")
        self.assertNotEqual(gate.returncode, 0)
        self.assertIn("analyzed no files", gate.stderr)

    def test_tool_failure_prints_its_stderr(self):
        stub = self.root / "bin/uv"
        stub.write_text('#!/bin/sh\necho "config broken" >&2\nexit 3\n')
        gate = self.run_script("check-typecheck-baseline.sh")
        self.assertEqual(gate.returncode, 3)
        self.assertIn("config broken", gate.stderr)

    def test_gate_reports_bad_or_missing_baseline_cleanly(self):
        self.report(("app/a.py", 1, "Old problem"))
        for text in ("not JSON", "[]", None):
            if text is None:
                self.baseline.unlink()
            else:
                self.baseline.write_text(text)
            gate = self.run_script("check-typecheck-baseline.sh")
            self.assertEqual(gate.returncode, 1, text)
            self.assertIn("::error::", gate.stderr, text)
            self.assertNotIn("Traceback", gate.stderr, text)

    def test_gate_rejects_old_count_only_baseline(self):
        self.baseline.write_text('{"count": 1, "errors": {"/abs/app/a.py:2:0": "Old"}}')
        self.report(("app/a.py", 1, "Old problem"))
        self.assertNotEqual(
            self.run_script("check-typecheck-baseline.sh").returncode, 0
        )

    def test_error_exit_status_still_records_diagnostics(self):
        self.output.write_text(
            json.dumps(
                {
                    "summary": {"filesAnalyzed": 3},
                    "generalDiagnostics": [
                        {
                            "severity": "error",
                            "file": "app/example.py",
                            "message": "Wrong type",
                            "range": {"start": {"line": 0, "character": 0}},
                        }
                    ],
                }
            )
        )
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.baseline.read_text())["count"], 1)

    def test_tool_failure_preserves_baseline_even_with_valid_json(self):
        self.env["TYPECHECK_STATUS"] = "2"
        self.output.write_text(
            '{"generalDiagnostics": [], "summary": {"filesAnalyzed": 3}}'
        )
        result = self.run_script()
        self.assertEqual(result.returncode, 2)
        self.assertEqual(self.baseline.read_bytes(), self.original)

    def test_invalid_json_preserves_baseline(self):
        self.env["TYPECHECK_STATUS"] = "0"
        self.output.write_text("not JSON")
        self.assertNotEqual(self.run_script().returncode, 0)
        self.assertEqual(self.baseline.read_bytes(), self.original)

    def test_missing_diagnostics_preserves_baseline(self):
        self.env["TYPECHECK_STATUS"] = "0"
        self.output.write_text("{}")
        self.assertNotEqual(self.run_script().returncode, 0)
        self.assertEqual(self.baseline.read_bytes(), self.original)


if __name__ == "__main__":
    unittest.main()
