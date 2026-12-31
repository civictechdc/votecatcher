"""Run scripts/audit-ignore-ids.sh against small ignore lists."""

import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
SCRIPT = ROOT / "scripts/audit-ignore-ids.sh"
GOOD = "GHSA-gcqx-w48m-w2h4  deepmerge LOW | no fix | @owner | 2027-03-01, or later"


class AuditIgnoreIdsTests(unittest.TestCase):
    def run_list(self, text, today="2027-01-01"):
        with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as f:
            f.write(text)
        self.addCleanup(Path(f.name).unlink)
        return subprocess.run(
            ["bash", str(SCRIPT), f.name, today], capture_output=True, text=True
        )

    def test_valid_lines_print_ids_and_skip_comments(self):
        result = self.run_list(
            f"# header\n\n{GOOD}\n1234  pkg HIGH | r | @o | 2027-01-01\n"
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.split(), ["GHSA-gcqx-w48m-w2h4", "1234"])

    def test_bad_lines_fail_and_print_no_ids(self):
        for line, message in (
            ("$(touch x)  pkg LOW | r | @o | 2027-03-01", "not a GHSA"),
            ("--all  pkg LOW | r | @o | 2027-03-01", "not a GHSA"),
            ("GHSA-gcqx-w48m-w2h4  pkg LOW | r |  | 2027-03-01", "needs"),
            ("GHSA-gcqx-w48m-w2h4  pkg LOW | r | @o", "needs"),
            ("GHSA-gcqx-w48m-w2h4 | r | @o | 2027-03-01", "needs"),
            ("GHSA-gcqx-w48m-w2h4  pkg LOW | r | @o | soon", "no review date"),
            ("GHSA-gcqx-w48m-w2h4  pkg LOW | r | @o | 2026-12-31", "due for review"),
        ):
            result = self.run_list(f"{GOOD}\n{line}\n")
            self.assertEqual(result.returncode, 1, line)
            self.assertEqual(result.stdout, "", line)
            self.assertIn(message, result.stderr, line)

    def test_missing_file_fails(self):
        result = subprocess.run(
            ["bash", str(SCRIPT), "/nonexistent/audit-ignore.txt"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 1)
        self.assertIn("missing", result.stderr)


if __name__ == "__main__":
    unittest.main()
