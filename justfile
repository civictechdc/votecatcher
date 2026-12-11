# VoteCatcher Task Runner
#
# Usage:
#   just                  # List available recipes
#   just dev-postgres     # Start PostgreSQL for development
#   just test             # Run all tests
#
# Install just:
#   brew install just      # macOS
#   apt install just       # Linux
#   winget install just    # Windows

# Default recipe - show help
default:
    @just --list

# Stop all votecatcher-related processes (backend uvicorn, frontend vite)
stop:
    @echo "Stopping votecatcher processes..."
    @pkill -f "uvicorn.*app\.api:app" 2>/dev/null; true
    @pkill -f "uvicorn.*app\.main:app" 2>/dev/null; true
    @pkill -f "votecatcher/backend.*main\.py" 2>/dev/null; true
    @pkill -f "votecatcher/backend/\.venv.*python" 2>/dev/null; true
    @pkill -f "votecatcher/frontend.*vite" 2>/dev/null; true
    @lsof -ti :8080 2>/dev/null | xargs kill 2>/dev/null; true
    @lsof -ti :5173 2>/dev/null | xargs kill 2>/dev/null; true
    @echo "All votecatcher processes stopped."

# Install all dependencies (backend + frontend)
install:
    cd backend && uv sync
    cd frontend && bun install

# Regenerate both API artifacts from app code (one command): the FastAPI
# contract export (backend/openapi.yaml) and the generated TS client
# (frontend/src/lib/api/generated, stamped @ts-nocheck by generate:client).
# Deterministic; requires Java 21 for the client generator (design D6).
openapi-generate:
    cd backend && uv run python scripts/export_openapi.py
    cd frontend && bun run generate:client

# Start development servers via docker-compose
dev:
    docker compose up --build

# Start backend development server
dev-backend:
    cd backend && uv run python main.py --env local

# Start frontend development server
dev-frontend:
    cd frontend && bun run dev

# Start frontend in demo mode (loads .env.demo)
dev-frontend-demo:
    cd frontend && MODE=demo bun run dev

# Run all tests (backend pytest, frontend vitest)
test:
    cd backend && uv run pytest
    cd frontend && bun run test:unit

# Run linters (ruff, oxlint) - validates all modified files
lint:
    @echo "=== Linting all modified files ==="
    cd backend && uv run ruff check .
    cd backend && uv run ruff format --check .
    cd frontend && bun run lint
    cd frontend && bun run fmt:check
    @echo "=== Linting complete ==="

# Run type checkers (baseline-aware basedpyright, svelte-check) - validates all modified files
typecheck:
    @echo "=== Typechecking all modified files ==="
    just typecheck-backend
    just typecheck-frontend
    @echo "=== Typechecking complete ==="

# Clean build artifacts
clean:
    rm -rf backend/.pytest_cache backend/.ruff_cache backend/__pycache__ backend/**/__pycache__
    rm -rf frontend/.svelte-kit frontend/node_modules/.cache

# Start docker containers
docker-up:
    docker-compose up -d

# Stop docker containers
docker-down:
    docker-compose down

# Start PostgreSQL for local development with migrations
dev-postgres:
    @echo "Starting PostgreSQL container..."
    docker compose up db -d
    @echo "Waiting for PostgreSQL to be ready..."
    @until docker compose exec -T db pg_isready -U votecatcher -d votecatcher > /dev/null 2>&1; do \
        sleep 1; \
    done
    @echo "PostgreSQL is ready!"
    @echo "Running migrations..."
    cd backend && DATABASE_URL=postgresql+psycopg://votecatcher:votecatcher_dev@localhost:5432/votecatcher uv run alembic upgrade head
    @echo ""
    @echo "PostgreSQL ready at localhost:5432"
    @echo "Connection: postgresql+psycopg://votecatcher:votecatcher_dev@localhost:5432/votecatcher"
    @echo ""
    @echo "To use with backend, update backend/.env.local:"
    @echo "  DATABASE_URL=postgresql+psycopg://votecatcher:votecatcher_dev@localhost:5432/votecatcher"
    @echo ""
    @echo "Then run: cd backend && uv run python main.py --env local"

# Stop PostgreSQL container (data preserved)
dev-postgres-stop:
    docker compose stop db
    @echo "PostgreSQL stopped. Data preserved in docker volume."

# Stop PostgreSQL and remove data volume
dev-postgres-clean:
    docker compose down -v
    @echo "PostgreSQL stopped and data volume removed."

# Show docker logs
docker-logs:
    docker-compose logs -f

# Run database migrations
migrate:
    cd backend && uv run alembic upgrade head

# Rollback last migration
migrate-down:
    cd backend && uv run alembic downgrade -1

# Create new migration
migrate-create msg="description":
    cd backend && uv run alembic revision --autogenerate -m "{{msg}}"

# Reset database (drop all tables and re-run migrations)
db-reset:
    cd backend && uv run alembic downgrade base && uv run alembic upgrade head

# Run all security scans
security-scan:
    just security-scan-backend
    just security-scan-frontend

# Run backend security scans (bandit, uv audit)
security-scan-backend:
    cd backend && uv run bandit -r app/
    cd backend && uv audit

# Run frontend security scan (bun audit)
# Ignore list mirrors .github/workflows/ci.yml "Security scan (bun audit)" — keep both in sync.
security-scan-frontend:
    cd frontend && bun audit --ignore GHSA-gcqx-w48m-w2h4 --ignore GHSA-3g3m-2fjr-6pw4 --ignore GHSA-g3hv-75wg-m249 --ignore GHSA-c859-jr93-m5j4 --ignore GHSA-h4fr-cmh5-qr62 --ignore GHSA-jfwm-3p3c-6hx5

# Run SAST with semgrep (full scan)
sast:
    semgrep --config auto --config p/owasp-top-ten --config p/fastapi --config p/jwt --config p/xss --json -o semgrep-results.json backend/ frontend/src/

# Run SAST with baseline commit mode (PR diffs only)
sast-pr:
    semgrep --config auto --config p/owasp-top-ten --config p/fastapi --config p/jwt --config p/xss --baseline-commit origin/main --json -o semgrep-pr.json backend/ frontend/src/

# Run SCA — dependency vulnerability + license scanning
sca:
    osv-scanner scan -r .
    trivy fs --severity CRITICAL,HIGH --scanners vuln --format json --output trivy-results.json .

# Run container image scanning
container-scan:
    docker build -t votecatcher-backend ./backend
    docker build -t votecatcher-frontend ./frontend
    trivy image --severity CRITICAL,HIGH votecatcher-backend
    trivy image --severity CRITICAL,HIGH votecatcher-frontend

# Run Dockerfile linting with hadolint
docker-lint:
    hadolint backend/Dockerfile
    hadolint frontend/Dockerfile

# Lint backend only (ruff check + format check)
lint-backend:
    cd backend && uv run ruff check .
    cd backend && uv run ruff format --check .

# Lint frontend only (oxlint + format check)
lint-frontend:
    cd frontend && bun run lint
    cd frontend && bun run fmt:check

# Typecheck backend only (baseline-aware)
typecheck-backend:
    bash scripts/check-typecheck-baseline.sh

# Typecheck frontend only
typecheck-frontend:
    cd frontend && bun run check

# Run backend tests with coverage (unit, matching, and config tests)
test-backend:
    cd backend && uv run pytest tests/unit tests/matching tests/test_config.py --cov=app --cov-report=xml

# Run backend integration tests (in-memory SQLite — no external services required)
test-backend-integration:
    cd backend && uv run pytest tests/integration

# Run security tests (matches CI security-test-backend job)
security-test:
    @echo "=== Running Security Tests ==="
    cd backend && uv run pytest tests/security/ -v --tb=short
    @echo "=== Security Tests Complete ==="

# Run DAST scan with nuclei (requires running backend at localhost:8080)
dast:
    nuclei -t security/nuclei-templates/ -u http://localhost:8080 -j -o nuclei-results.json

# Run code duplication analysis
duplication:
    jscpd backend/app/ --min-lines 5 --min-tokens 50 --threshold 5 --reporters html --output jscpd-report

duplication-frontend:
    cd frontend && npx fallow dupes

duplication-all:
    just duplication
    just duplication-frontend

# Run complexity analysis
complexity:
    cd backend && uv run radon cc app/ -a -nb --total-average
    cd backend && uv run radon mi app/ -s -nc

complexity-check:
    cd backend && uv run radon cc app/ -nc -n B

# Run dead code analysis
dead-code:
    cd backend && uv run vulture app/ vulture_whitelist.py --min-confidence 80

dead-code-frontend:
    cd frontend && npx fallow dead-code

# Run fallow analysis on frontend (SvelteKit)
fallow:
    cd frontend && npx fallow

fallow-dead-code:
    cd frontend && npx fallow dead-code

fallow-dupes:
    cd frontend && npx fallow dupes

fallow-health:
    cd frontend && npx fallow health

fallow-audit:
    cd frontend && npx fallow audit --base main

# Run frontend tests
test-frontend:
    cd frontend && bun run prepare
    cd frontend && bun run test:unit

# Generate SBOM (Software Bill of Materials) for backend and frontend
sbom:
    syft backend/ -o spdx-json > sbom-backend.spdx.json
    syft frontend/ -o spdx-json > sbom-frontend.spdx.json

# Check for AGPL/GPL/LGPL license violations
license-check:
    @command -v osv-scanner >/dev/null 2>&1 || (echo "ERROR: osv-scanner not installed — run 'just install-tools'" && exit 1)
    @osv-scanner scan -r --licenses --format json --output /tmp/osv-licenses.json . || (echo "ERROR: osv-scanner failed — check lockfiles exist" && exit 1)
    @if [ ! -s /tmp/osv-licenses.json ]; then echo "ERROR: osv-scanner produced no output" && exit 1; fi
    @if grep -q "AGPL\|GPL\|LGPL" /tmp/osv-licenses.json; then echo "ERROR: AGPL/GPL/LGPL licenses detected" && exit 1; fi
    @echo "OK: No copyleft license violations"

# Lint and type-check Supabase Edge Functions
edge-functions:
    cd supabase/functions && deno lint
    cd supabase/functions && deno check */index.ts

# Build frontend and check bundle size
bundle-size:
    cd frontend && test -f .env || cp .env.example .env
    cd frontend && bun run build
    @echo "=== Bundle size ===" && find frontend/.svelte-kit/output/client -name "*.js" -exec du -ch {} + | tail -1

# Run backend performance benchmarks
benchmark:
    cd backend && uv run pytest tests/benchmarks/ --benchmark-only --benchmark-json=../benchmark-results.json

# Simulate full CI pipeline locally
ci-sim:
    @echo "=== Lockfile Integrity ==="
    cd backend && uv lock --check
    cd frontend && bun install --frozen-lockfile
    @echo "=== Backend Lint ==="
    just lint-backend
    @echo "=== Backend Typecheck ==="
    just typecheck-backend
    @echo "=== Backend Tests ==="
    just test-backend
    @echo "=== Security Tests ==="
    just security-test
    @echo "=== Frontend Lint ==="
    just lint-frontend
    @echo "=== Frontend Typecheck ==="
    just typecheck-frontend
    @echo "=== Frontend Tests ==="
    just test-frontend
    @echo "=== Security Scan ==="
    just security-scan
    @echo "=== Docker Lint ==="
    just docker-lint
    @echo "=== Docs Validation ==="
    just validate-docs
    @echo "=== CI Simulation Complete ==="

# Install CI/security tools (idempotent — skips if already installed)
install-tools:
    @echo "=== Installing CI/Security Tools ==="
    @command -v semgrep >/dev/null 2>&1 || pip install semgrep
    @command -v osv-scanner >/dev/null 2>&1 || (command -v go >/dev/null 2>&1 && go install github.com/google/osv-scanner/cmd/osv-scanner@latest || echo "SKIP: osv-scanner (go not available)")
    @command -v trivy >/dev/null 2>&1 || brew install trivy 2>/dev/null || echo "SKIP: trivy (brew not available)"
    @command -v syft >/dev/null 2>&1 || brew install syft 2>/dev/null || echo "SKIP: syft (brew not available)"
    @command -v hadolint >/dev/null 2>&1 || brew install hadolint 2>/dev/null || echo "SKIP: hadolint (brew not available)"
    @command -v actionlint >/dev/null 2>&1 || brew install actionlint 2>/dev/null || echo "SKIP: actionlint (brew not available)"
    @command -v jscpd >/dev/null 2>&1 || npm install -g jscpd 2>/dev/null || echo "SKIP: jscpd (npm not available)"
    @command -v deno >/dev/null 2>&1 || echo "SKIP: deno (install from https://deno.land)"
    @echo "=== Tool installation complete ==="

# Install pre-commit hooks
install-hooks:
    pre-commit install
    pre-commit install --hook-type pre-push

# Validate documentation accuracy
validate-docs:
    @bash scripts/validate-docs.sh

# Sync Makefile from justfile (for Unix users)
sync-makefile:
    @python scripts/just-to-make.py > Makefile
    @echo "Makefile synced from justfile"

# Show current project version
version:
    @cd backend && uv run cz version -p

# Set version across all package files (single source of truth)
version-set version:
    @echo "Setting version to {{version}}..."
    @sed -i '' 's/^version = ".*"/version = "{{version}}"/' backend/pyproject.toml
    @cd frontend && node -e "const p=require('./package.json'); p.version='{{version}}'; require('fs').writeFileSync('./package.json', JSON.stringify(p, null, '\t') + '\n');"
    @sed -i '' 's/^version = ".*"/version = "{{version}}"/' .cz.toml
    @cd backend && uv lock
    @echo "Updated: backend/pyproject.toml, frontend/package.json, .cz.toml, backend/uv.lock"
    @echo "Verify:  just version"

# Create an interactive conventional commit using commitizen
commit:
    @cd backend && uv run cz commit

# Auto-bump version based on conventional commits since last tag
release:
    @cd backend && uv run cz bump --yes && git push --tags
    @echo "Generating changelog..."
    @just changelog
    @echo "Release complete. If an agent is running this, run: just changelog-summarize"

# Generate raw changelog from git-cliff (writes CHANGELOG.md)
changelog:
    @git-cliff --config cliff.toml -o CHANGELOG.md
    @echo "Raw changelog written to CHANGELOG.md"

# Generate raw changelog for a specific tag range
changelog-range range:
    @git-cliff --config cliff.toml {{range}}

# Preview unreleased changes without writing
changelog-preview:
    @git-cliff --config cliff.toml --unreleased

# Summarize raw changelog using GitHub Models API (Level 1 GitHub Release).
# Uses GITHUB_TOKEN or gh auth. Set CHANGELOG_MODEL to override model.
changelog-summarize:
    @bash scripts/changelog-summarize.sh

# Dry-run the summarization (shows config without calling API)
changelog-summarize-dry:
    @CHANGELOG_DRY_RUN=true bash scripts/changelog-summarize.sh

# Force a specific bump level (patch, minor, major)
release-force level:
    @cd backend && uv run cz bump --increment-{{level}} --yes && git push --tags

# Bump prerelease suffix (alpha → beta → rc)
release-prerelease:
    @cd backend && uv run cz bump --prerelease alpha --yes && git push --tags

# Create a stable release (drops prerelease suffix)
release-stable:
    @cd backend && uv run cz bump --prerelease release --yes && git push --tags
