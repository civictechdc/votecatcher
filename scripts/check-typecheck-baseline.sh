#!/usr/bin/env bash
# Fail when basedpyright reports an error that is not in backend/typecheck-baseline.json.
set -euo pipefail
exec python3 "$(dirname "$0")/typecheck_baseline.py" check
