#!/usr/bin/env bash
# scripts/validate-docs.sh — Documentation accuracy validation
# Run: bash scripts/validate-docs.sh
set -euo pipefail

ERRORS=0

# Contributor-facing guides checked by V8-V11 (agent skill references excluded).
GUIDES=()
while read -r f; do GUIDES+=("$f"); done < <(git ls-files README.md CONTRIBUTING.md 'docs/*.md' '.devcontainer/*.md' 'frontend/README.md' 'frontend/playwrite/*.md')

# V8: Relative links point to files that exist (fenced code blocks are examples, not links)
check_relative_links() {
	echo "=== Checking relative links ==="
	local f link bad=""
	for f in "${GUIDES[@]}"; do
		while read -r link; do
			[ -e "$(dirname "$f")/$link" ] || bad+="$f -> $link"$'\n'
		done < <(awk '/^[[:space:]]*```/ { fence = !fence; next } !fence' "$f" | grep -oE '\]\([^)#[:space:]]+' | sed 's/^](//' | grep -vE '^(https?|mailto):' || true)
	done
	report "$bad" "Broken relative links:" "Relative links resolve"
}

# V9: GitHub workflow badges and links name workflows that exist
check_workflow_refs() {
	echo "=== Checking workflow references ==="
	local wf bad=""
	while read -r wf; do
		[ -f ".github/workflows/${wf##*/}" ] || bad+="$wf"$'\n'
	done < <(grep -ohE 'actions/workflows/[A-Za-z0-9_.-]+\.ya?ml' "${GUIDES[@]}" | sort -u || true)
	report "$bad" "Docs reference missing workflows:" "Workflow references exist"
}

# V10: Bun version in docs matches frontend/package.json packageManager
check_bun_version() {
	echo "=== Checking Bun version ==="
	local want bad
	want=$(sed -nE 's/.*"packageManager": *"bun@([0-9.]+)".*/\1/p' frontend/package.json)
	bad=$(grep -nE 'Bun [0-9]+\.[0-9]+\.[0-9]+' "${GUIDES[@]}" | grep -v "Bun $want" || true)
	report "$bad" "Bun version differs from frontend/package.json ($want):" "Bun version matches $want"
}

# V11: Documented `just` recipes and `bun run` scripts exist
check_documented_commands() {
	echo "=== Checking documented just/bun commands ==="
	local recipes scripts f n m bad=""
	recipes=$(grep -oE '^[a-z][a-z0-9_-]*' justfile | sort -u)
	scripts=$(sed -n '/"scripts": {/,/}/p' frontend/package.json | sed -nE 's/^[[:space:]]*"([^"]+)":.*/\1/p')
	while IFS=: read -r f n m; do
		grep -qx "${m##* }" <<<"$recipes" || bad+="$f:$n: $m"$'\n'
	done < <(grep -noE '(^|`|\$ )just [a-z][a-z0-9_-]*' "${GUIDES[@]}" | sed -E 's/:(`|\$ )just/:just/' || true)
	while IFS=: read -r f n m; do
		[[ $m == *.* ]] && continue # `bun run file.ts` runs a file, not a script
		grep -qx "${m#bun run }" <<<"$scripts" || bad+="$f:$n: $m"$'\n'
	done < <(grep -noE 'bun run [a-z][a-z0-9:_.-]*' "${GUIDES[@]}" || true)
	report "$bad" "Docs mention commands that do not exist:" "Documented commands exist"
}

report() {
	if [ -n "$1" ]; then
		echo "ERROR: $2"
		printf '%s\n' "${1%$'\n'}"
		ERRORS=$((ERRORS + 1))
	else
		echo "OK: $3"
	fi
}

# V1: No source code in documentation
check_no_source_code() {
	echo "=== Checking for source code in docs/ ==="
	local found
	found=$(find docs/ -name "*.md" -exec grep -l "^import \|^from \|^def \|^class \|^@router\|^async def " {} \; 2>/dev/null | grep -v "decisions/" | grep -v "specs/" | grep -v "template.md" | grep -v "adding-a-region.md" | grep -v "matching-algorithm" || true)
	if [ -n "$found" ]; then
		echo "ERROR: Found source code patterns in documentation files:"
		echo "$found"
		ERRORS=$((ERRORS + 1))
	else
		echo "OK: No source code in docs/"
	fi
}

# V2: Correct backend port (8080, not 8000)
check_port() {
	echo "=== Checking port references ==="
	local bad_port
	bad_port=$(grep -rn "localhost:8000" docs/ --include="*.md" 2>/dev/null | grep -v "nginx" | grep -v "8000:8000" || true)
	if [ -n "$bad_port" ]; then
		echo "ERROR: Found references to localhost:8000 (should be 8080):"
		echo "$bad_port"
		ERRORS=$((ERRORS + 1))
	else
		echo "OK: Port references correct"
	fi
}

# V3: No 'fastapi dev' command in docs
check_commands() {
	echo "=== Checking command accuracy ==="
	local bad_cmd
	bad_cmd=$(grep -rn "fastapi dev\|python -m app" "${GUIDES[@]}" 2>/dev/null || true)
	if [ -n "$bad_cmd" ]; then
		echo "ERROR: Found 'fastapi dev' or 'python -m app' (should be 'python main.py --env local'):"
		echo "$bad_cmd"
		ERRORS=$((ERRORS + 1))
	else
		echo "OK: Command references correct"
	fi
}

# V4: No old env var names
check_env_vars() {
	echo "=== Checking environment variable names ==="
	local old_vars
	old_vars=$(grep -rn "OPENAI_API_KEY\|GEMINI_API_KEY\|MISTRAL_API_KEY" docs/ --include="*.md" 2>/dev/null | grep -v "#.*old\|example\|deprecated\|OPENAI_API_KEY=.*#.*" || true)
	if [ -n "$old_vars" ]; then
		echo "ERROR: Found old env var names (should be OCR_PROVIDER_NAME/MODEL/API_KEY):"
		echo "$old_vars"
		ERRORS=$((ERRORS + 1))
	else
		echo "OK: Environment variable names correct"
	fi
}

# V5: ADR index matches files
check_adr_index() {
	echo "=== Checking ADR index consistency ==="
	local adr_files
	adr_files=$(find docs/architecture/decisions -name '[0-9]*.md' | sort || true)
	local adr_indexed
	adr_indexed=$(grep -oP '\d{4}' docs/architecture/decisions/README.md 2>/dev/null | sort || true)
	if [ "$adr_files" != "$adr_indexed" ] && [ -n "$adr_files" ]; then
		echo "WARNING: ADR index may not match files"
		echo "Files: $adr_files"
		echo "Indexed: $adr_indexed"
	fi
	echo "OK: ADR index check complete"
}

# V7: No malformed docker-compose in docs
check_yaml_in_docs() {
	echo "=== Checking for broken YAML in docs ==="
	local yaml_files
	yaml_files=$(find docs/ -name "*.md" -exec grep -l "^version:\|^services:" {} \; 2>/dev/null || true)
	if [ -n "$yaml_files" ]; then
		echo "WARNING: Found docker-compose-like YAML in:"
		echo "$yaml_files"
		echo "Should be in deployment guide format"
	fi
	echo "OK: YAML check complete"
}

# Run all checks
check_no_source_code
check_port
check_commands
check_env_vars
check_adr_index
check_yaml_in_docs
check_relative_links
check_workflow_refs
check_bun_version
check_documented_commands

echo ""
if [ "$ERRORS" -gt 0 ]; then
	echo "FAILED: $ERRORS validation error(s) found"
	exit 1
else
	echo "PASSED: All documentation validation checks passed"
	exit 0
fi
