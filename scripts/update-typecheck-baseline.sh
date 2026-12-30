#!/usr/bin/env bash
# Record the current basedpyright errors as the known baseline. Commit the result.
set -euo pipefail
exec python3 "$(dirname "$0")/typecheck_baseline.py" update
