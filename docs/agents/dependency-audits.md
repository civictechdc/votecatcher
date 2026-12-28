# Agent Dependency Audit Notes

Use this when touching dependencies, lockfiles, audit configuration, or the CI audit jobs. For why the gates are split between pull requests and a scheduled triage job, see [ADR-0012](../architecture/decisions/0012-pr-only-advisory-gates-with-scheduled-triage.md).

## Which Checks Actually Gate

- `uv audit` is the effective PyPI gate. It runs bare (`cd backend && uv audit`) in the PR gate, the triage job, and `just security-scan-backend`; keep it that way and put ignores in `[tool.uv.audit]` in `backend/pyproject.toml`, so they apply everywhere at once. Prefer `ignore-until-fixed`, which stops applying once the advisory lists a fix version.
- `bun audit` is the effective npm gate. Its ignore list is duplicated across the PR gate, the triage job, and the `just security-scan-frontend` recipe; the triage job and the justfile carry a keep-in-sync comment. Change all three together.
- The CI `sca` job (osv-scanner v1.9.2, then Trivy at CRITICAL/HIGH) runs on pull requests that touch backend or frontend and on `main`, but with v1 it is not an effective gate for either lockfile. At commit `42e89b8` (2026-12-28) the job passed and osv-scanner printed `No issues found` with no error or warning in the step log, while on the same tree `uv audit` and `bun audit` both exited 1 on seven advisories between them (six npm, plus pillow; the bun audit even with its six existing ignores). The cause was not determined; [pr-14-ci-failures.md](../qa/tech-debt/pr-14-ci-failures.md) records an earlier osv-scanner `uv.lock` extractor failure with a different symptom. A green `sca` therefore does not clear npm or PyPI advisories.
- osv-scanner v2 does see them: v2.8.1 locally at that commit read `backend/uv.lock` and `frontend/bun.lock` and reported all seven plus the four minimatch and fallow advisories already on the bun ignore list. Moving the pin to v2 is the first thing to try; because v2 also reports what `bun audit` ignores, give the scanner its own ignore list (`osv-scanner.toml` next to the lockfile) in the same change.

## Pitfalls

- When osv-scanner cannot reach `api.osv.dev` (seen as an IPv6 `i/o timeout`; reproducible with `HTTPS_PROXY=http://127.0.0.1:9`), `just sca` exits 127, prints `Error running vulnmatch/osvdev enricher: max retries exceeded`, and still ends with `Total 0 packages affected by 0 known vulnerabilities`. That summary counts only what was checked; after a non-zero exit it means nothing was checked, not that nothing was found. Always check the exit code.
- `scripts/just-to-make.py` prints the Makefile to stdout. After editing `justfile`, run `just sync-makefile`; the `justfile-makefile-sync` pre-commit hook only runs `--check`.
