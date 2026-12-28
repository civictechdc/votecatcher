# Agent Commit Message Notes

Use this when writing a commit message. For the Conventional Commits contract and the `just commit` prompt, see [CONTRIBUTING.md](../../CONTRIBUTING.md).

## Keep Commits Terse

- Subject: Conventional Commits, specific enough to be useful in release notes, which are generated from commit messages ([versioning.md](../development/versioning.md)).
- Body: the why only, at most three wrapped lines, and only when the subject cannot carry it. Do not restate what the diff does and do not narrate verification; evidence belongs in the PR body, kept short.
- Docs-only commits usually need no body.
- Squash merges can pull commit bodies onto `main` (`CONTRIBUTING.md` asks the merger to keep the squash message to the title line), so a long body outlives the PR.

Too much (the opening of the body of `0a13299` on `main`; it restates the diff and its evidence):

    docs(agents): add dependency audit notes

    Records which dependency checks actually gate. `uv audit` and
    `bun audit` do; the CI `sca` job, on osv-scanner v1.9.2, does not
    in effect: it printed "No issues found" on main at 42e89b8 while
    the two audits exited 1 on seven advisories between them, and
    …

Enough (docs-only, but the subject cannot carry the why):

    docs(agents): add dependency audit notes

    CI's osv-scanner v1.9.2 misses lockfile advisories, so a green
    `sca` job did not mean a clean audit.
