#!/usr/bin/env bash
set -euo pipefail

BASELINE_FILE="backend/typecheck-baseline.json"

echo "Running basedpyright and capturing errors..."
TMPFILE=$(mktemp /tmp/basedpyright-XXXXXX.json)
trap "rm -f $TMPFILE" EXIT

status=0
(cd backend && uv run basedpyright --outputjson) >"$TMPFILE" || status=$?
if [ "$status" -gt 1 ]; then
	echo "Typechecker failed with exit code $status; baseline unchanged." >&2
	exit "$status"
fi

python3 -c "
import json

data = json.load(open('$TMPFILE'))
errors_by_file = {}
errors = [d for d in data['generalDiagnostics'] if d['severity'] == 'error']
for d in errors:
    key = f\"{d['file']}:{d['range']['start']['line']+1}:{d['range']['start']['character']}\"
    errors_by_file[key] = d['message']

output = {'count': len(errors), 'errors': errors_by_file}
json.dump(output, open('$BASELINE_FILE', 'w'), indent=2)

print(f'Baseline updated: {len(errors)} errors written to $BASELINE_FILE')
"

echo "Done. Commit the updated baseline file."
