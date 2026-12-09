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
                    "generalDiagnostics": [
                        diagnostic,
                        diagnostic,
                        {**diagnostic, "severity": "warning"},
                    ]
                }
            )
        )
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        baseline = json.loads(self.baseline.read_text())
        self.assertEqual(baseline["count"], 2)
        self.assertEqual(baseline["errors"], {"app/example.py:3:4": "Wrong type"})
        gate = self.run_script("check-typecheck-baseline.sh")
        self.assertEqual(gate.returncode, 0, gate.stderr)

    def test_clean_report_records_zero(self):
        self.env["TYPECHECK_STATUS"] = "0"
        self.output.write_text('{"generalDiagnostics": []}')
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            json.loads(self.baseline.read_text()), {"count": 0, "errors": {}}
        )

    def test_error_exit_status_still_records_diagnostics(self):
        self.output.write_text(
            json.dumps(
                {
                    "generalDiagnostics": [
                        {
                            "severity": "error",
                            "file": "app/example.py",
                            "message": "Wrong type",
                            "range": {"start": {"line": 0, "character": 0}},
                        }
                    ]
                }
            )
        )
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.baseline.read_text())["count"], 1)

    def test_tool_failure_preserves_baseline_even_with_valid_json(self):
        self.env["TYPECHECK_STATUS"] = "2"
        self.output.write_text('{"generalDiagnostics": []}')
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
