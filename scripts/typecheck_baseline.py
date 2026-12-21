"""Record known basedpyright errors and fail when a new one appears.

Usage: python3 scripts/typecheck_baseline.py update|check   (run from the repo root)

Each error is identified by file, rule and message, not by line, so moving code
keeps matching. The check compares counts per identity, so fixing one known
error never makes room for a different new one.
"""

import json
import subprocess
import sys
from collections import Counter
from pathlib import Path

BASELINE = Path("backend/typecheck-baseline.json")


def current_errors() -> tuple[Counter, dict[str, list[str]]]:
    """Return error counts per identity, and the file:line locations of each."""
    run = subprocess.run(
        ["uv", "run", "basedpyright", "--outputjson"],
        cwd="backend",
        capture_output=True,
        text=True,
        check=False,
    )
    # basedpyright exits 1 when it finds errors; anything higher is a tool failure.
    if run.returncode > 1:
        print(run.stderr, file=sys.stderr)
        print(f"::error::basedpyright failed (exit {run.returncode}); no result.")
        sys.exit(run.returncode)
    try:
        report = json.loads(run.stdout)
        diagnostics = report["generalDiagnostics"]
        # An empty report from a run that analyzed nothing must not read as clean.
        if not report["summary"]["filesAnalyzed"]:
            sys.exit("::error::basedpyright analyzed no files; no result.")
        root = Path("backend").resolve()
        errors = Counter()
        where: dict[str, list[str]] = {}
        for d in diagnostics:
            if d["severity"] != "error":
                continue
            path = Path(d["file"])
            if path.is_absolute() and path.resolve().is_relative_to(root):
                path = path.resolve().relative_to(root)
            message = " ".join(d["message"].split())
            identity = f"{path.as_posix()} [{d.get('rule', '')}] {message}"
            errors[identity] += 1
            line = d["range"]["start"]["line"] + 1
            where.setdefault(identity, []).append(
                f"file=backend/{path.as_posix()},line={line}"
            )
    except (ValueError, KeyError, TypeError) as e:
        sys.exit(f"::error::Unreadable basedpyright report ({e!r}); no result.")
    return errors, where


def update() -> None:
    errors, _ = current_errors()
    BASELINE.write_text(
        json.dumps(
            {"count": sum(errors.values()), "errors": dict(sorted(errors.items()))},
            indent=2,
        )
        + "\n"
    )
    print(f"Baseline updated: {sum(errors.values())} errors written to {BASELINE}")


def check() -> None:
    if not BASELINE.is_file():
        sys.exit(
            f"::error::{BASELINE} not found. Run scripts/update-typecheck-baseline.sh."
        )
    try:
        known = json.loads(BASELINE.read_text()).get("errors")
    except (ValueError, AttributeError):
        known = None
    if not isinstance(known, dict) or not all(
        isinstance(n, int) for n in known.values()
    ):
        sys.exit(
            f"::error::{BASELINE} is not in the expected format. "
            "Run scripts/update-typecheck-baseline.sh."
        )
    known = Counter(known)
    errors, where = current_errors()
    new, fixed = errors - known, known - errors
    for error, n in sorted(new.items()):
        # Which copies are new can't be told apart, so every location is listed.
        for location in where[error]:
            print(f"::error {location}::New type error ({n}x): {error}")
    if new:
        print(
            f"{sum(new.values())} new type errors. Fix them, or run "
            "scripts/update-typecheck-baseline.sh to accept them."
        )
        sys.exit(1)
    if fixed:
        print(
            f"Improved! {sum(fixed.values())} known errors fixed. "
            "Run scripts/update-typecheck-baseline.sh to lock in the improvement."
        )
    print(
        f"Typecheck baseline check passed: {sum(errors.values())} known errors, no new ones."
    )


if __name__ == "__main__":
    {"update": update, "check": check}[sys.argv[1]]()
