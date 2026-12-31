#!/usr/bin/env bash
# Check an audit ignore list (frontend/audit-ignore.txt) and print its advisory ids, one per line.
# Line format: <GHSA or numeric id>  <package severity> | reason | owner | review by (YYYY-MM-DD ...)
# Fails, printing nothing to stdout, when the file is missing, a line is malformed,
# or a review date has passed. Usage: scripts/audit-ignore-ids.sh <file> [today as YYYY-MM-DD]
set -euo pipefail

file=${1:?usage: audit-ignore-ids.sh <file> [YYYY-MM-DD]}
today=${2:-$(date -u +%F)}
[ -f "$file" ] || { echo "::error::$file is missing" >&2; exit 1; }

awk -F'|' -v today="$today" -v file="$file" '
  /^#/ || !NF { next }
  {
    parts = split($1, head, " ")
    id = head[1]
    owner = $3; gsub(/^[ \t]+|[ \t]+$/, "", owner)
    review = $4; sub(/^[ \t]+/, "", review); review = substr(review, 1, 10)
    if (id !~ /^(GHSA-[0-9a-z][0-9a-z][0-9a-z][0-9a-z]-[0-9a-z][0-9a-z][0-9a-z][0-9a-z]-[0-9a-z][0-9a-z][0-9a-z][0-9a-z]|[0-9]+)$/) {
      bad = bad sprintf("::error::%s:%d: \"%s\" is not a GHSA or numeric advisory id\n", file, NR, id)
    } else if (NF != 4 || parts < 2 || $2 ~ /^[ \t]*$/ || owner == "") {
      bad = bad sprintf("::error::%s:%d: %s needs: <id> <package severity> | reason | owner | review by\n", file, NR, id)
    } else if (review !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) {
      bad = bad sprintf("::error::%s:%d: %s has no review date (YYYY-MM-DD)\n", file, NR, id)
    } else if (review < today) {
      bad = bad sprintf("::error::%s:%d: %s was due for review on %s\n", file, NR, id, review)
    } else {
      ids = ids id "\n"
    }
  }
  END {
    if (bad != "") { printf "%s", bad > "/dev/stderr"; exit 1 }
    printf "%s", ids
  }
' "$file"
