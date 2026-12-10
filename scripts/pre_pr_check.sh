#!/usr/bin/env bash
# =============================================================================
# CloudMax Pre-PR Local Verification Script (macOS / Linux / WSL)
# =============================================================================
# Runs the same checks locally that CloudMax CI runs on Pull Requests:
#   1. Git hygiene check (flags stray preview files or committed .env files)
#   2. Backend Python syntax validation (py_compile)
#   3. Backend unit tests & API tests (pytest; auto-detects Docker for testcontainers)
#   4. Backend lint check on changed files (ruff, if installed)
#   5. Frontend unit tests (Vitest) & production build (Vite)
#   6. Quick secret scan across git diff
#   7. Optional backend Docker image build (--docker or --full)
#
# Usage:
#   ./scripts/pre_pr_check.sh              # Run standard backend + frontend checks
#   ./scripts/pre_pr_check.sh --backend    # Backend checks only
#   ./scripts/pre_pr_check.sh --frontend   # Frontend checks only
#   ./scripts/pre_pr_check.sh --docker     # Include backend Docker image build
#   ./scripts/pre_pr_check.sh --full       # Full pytest suite + Docker build
#   ./scripts/pre_pr_check.sh --help       # Show help
# =============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "$REPO_ROOT"

RUN_BACKEND=1
RUN_FRONTEND=1
RUN_DOCKER=0
RUN_FULL=0
AUTO_FIX=0

PASSED=0
FAILED=0
SKIPPED=0

# Colors (only when stdout is a TTY)
if [[ -t 1 ]]; then
  RED='\033[0;31m'
  GREEN='\033[0;32m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  CYAN='\033[0;36m'
  BOLD='\033[1m'
  NC='\033[0m'
else
  RED='' GREEN='' YELLOW='' BLUE='' CYAN='' BOLD='' NC=''
fi

pass()    { PASSED=$((PASSED + 1)); echo -e "${GREEN}[PASS]${NC} $*"; }
fail()    { FAILED=$((FAILED + 1)); echo -e "${RED}[FAIL]${NC} $*"; }
skip()    { SKIPPED=$((SKIPPED + 1)); echo -e "${YELLOW}[SKIP]${NC} $*"; }
info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
section() { echo ""; echo -e "${CYAN}${BOLD}=== $* ===${NC}"; }

usage() {
  cat <<'EOF'
CloudMax Pre-PR Local Verification Script

Usage:
  ./scripts/pre_pr_check.sh [OPTIONS]

Options:
  --fix         Auto-fix local PR issues: remove stray preview files from git,
                untrack .env files, restore upstream vite.config.ts if modified,
                install missing frontend node_modules, and set up backend .venv
  --backend     Run backend checks only
  --frontend    Run frontend checks only
  --docker      Also run 'docker build' for core/backend
  --full        Run full backend pytest suite + Docker build
  -h, --help    Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fix)
      AUTO_FIX=1
      shift
      ;;
    --backend)
      RUN_BACKEND=1
      RUN_FRONTEND=0
      shift
      ;;
    --frontend)
      RUN_BACKEND=0
      RUN_FRONTEND=1
      shift
      ;;
    --docker)
      RUN_DOCKER=1
      shift
      ;;
    --full)
      RUN_FULL=1
      RUN_DOCKER=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
done

echo -e "${CYAN}${BOLD}============================================================${NC}"
echo -e "${CYAN}${BOLD}            CloudMax Pre-PR Local Test Runner               ${NC}"
echo -e "${CYAN}${BOLD}============================================================${NC}"

# -----------------------------------------------------------------------------
# 1. Git Hygiene & Secret Scan
# -----------------------------------------------------------------------------
section "1. Git Hygiene & Secret Check"

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if [[ "$AUTO_FIX" -eq 1 ]]; then
    info "[--fix] Cleaning stray preview files and untracking local .env files..."
    for preview_file in "metadata.json" "core/frontend/mock-api.ts"; do
      if git ls-files --error-unmatch "$preview_file" >/dev/null 2>&1; then
        git rm -f "$preview_file" >/dev/null 2>&1 || true
      elif [[ -f "$preview_file" ]]; then
        rm -f "$preview_file"
      fi
    done
    for env_file in "core/backend/.env" "agents/code-triage/.env"; do
      if git ls-files --error-unmatch "$env_file" >/dev/null 2>&1; then
        git rm --cached "$env_file" >/dev/null 2>&1 || true
      fi
    done
    if grep -q "mock-api" "core/frontend/vite.config.ts" 2>/dev/null; then
      if git rev-parse --verify origin/main >/dev/null 2>&1; then
        git checkout origin/main -- core/frontend/vite.config.ts && info "Restored core/frontend/vite.config.ts from origin/main"
      else
        info "Please restore core/frontend/vite.config.ts from upstream main (still references mock-api)."
      fi
    fi
  fi

  STRAY_FILES=()
  for candidate in "metadata.json" "core/frontend/mock-api.ts" "core/backend/.env" "agents/code-triage/.env"; do
    if git ls-files --error-unmatch "$candidate" >/dev/null 2>&1; then
      STRAY_FILES+=("$candidate")
    elif [[ "$candidate" != *.env ]] && git status --porcelain -- "$candidate" 2>/dev/null | grep -q .; then
      STRAY_FILES+=("$candidate")
    fi
  done

  if [[ ${#STRAY_FILES[@]} -gt 0 ]]; then
    fail "Found files that should NOT be committed in a CloudMax PR: ${STRAY_FILES[*]} (run with --fix to clean)"
  else
    pass "No stray preview or tracked .env files detected in git"
  fi

  if grep -q "mock-api" "core/frontend/vite.config.ts" 2>/dev/null; then
    fail "core/frontend/vite.config.ts still references mock-api (run with --fix to restore from origin/main)"
  else
    pass "core/frontend/vite.config.ts is clean of preview mock-api"
  fi

  # Quick secret pattern check on uncommitted/branch diff
  DIFF_BASE="HEAD"
  if git rev-parse --verify origin/main >/dev/null 2>&1; then
    DIFF_BASE="origin/main"
  fi
  SECRET_HITS="$(git diff "$DIFF_BASE" -- . ':!*.example' ':!scripts/pre_pr_check.*' 2>/dev/null \
    | grep -E '^\+.*(ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9]{20,}|BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY)' || true)"
  if [[ -n "$SECRET_HITS" ]]; then
    fail "Potential secret token detected in git diff! Inspect before pushing."
  else
    pass "No hardcoded secret patterns found in git diff"
  fi
else
  skip "Not inside a git repository — skipping git hygiene & secret diff checks"
fi

# -----------------------------------------------------------------------------
# 2. Backend Checks (core/backend)
# -----------------------------------------------------------------------------
if [[ "$RUN_BACKEND" -eq 1 ]]; then
  section "2. Backend Checks (core/backend)"

  # Locate Python & pytest (prefer core/backend/.venv)
  PYTHON_BIN=""
  PYTEST_BIN=""
  RUFF_BIN=""

  if [[ "$AUTO_FIX" -eq 1 && ! -x "${REPO_ROOT}/core/backend/.venv/bin/pytest" ]]; then
    SYS_PY="$(command -v python3 || command -v python || true)"
    if [[ -n "$SYS_PY" ]]; then
      info "[--fix] Creating core/backend/.venv and installing backend requirements + ruff..."
      (cd "${REPO_ROOT}/core/backend" && "$SYS_PY" -m venv .venv && .venv/bin/pip install -r py_requirements.txt ruff==0.17.6) || true
    fi
  fi

  if [[ -x "${REPO_ROOT}/core/backend/.venv/bin/python" ]]; then
    PYTHON_BIN="${REPO_ROOT}/core/backend/.venv/bin/python"
  elif command -v python3 >/dev/null 2>&1; then
    PYTHON_BIN="$(command -v python3)"
  elif command -v python >/dev/null 2>&1; then
    PYTHON_BIN="$(command -v python)"
  fi

  if [[ -x "${REPO_ROOT}/core/backend/.venv/bin/pytest" ]]; then
    PYTEST_BIN="${REPO_ROOT}/core/backend/.venv/bin/pytest"
  elif command -v pytest >/dev/null 2>&1; then
    PYTEST_BIN="$(command -v pytest)"
  fi

  if [[ -x "${REPO_ROOT}/core/backend/.venv/bin/ruff" ]]; then
    RUFF_BIN="${REPO_ROOT}/core/backend/.venv/bin/ruff"
  elif command -v ruff >/dev/null 2>&1; then
    RUFF_BIN="$(command -v ruff)"
  fi

  # 2a. Syntax validation (exact CI command)
  if [[ -n "$PYTHON_BIN" ]]; then
    info "Running Python syntax check (py_compile) on core/backend/src..."
    if (cd "${REPO_ROOT}/core/backend" && find src -name "*.py" -print0 | xargs -0 "$PYTHON_BIN" -m py_compile); then
      pass "Backend Python syntax validation (py_compile)"
    else
      fail "Backend Python syntax validation failed"
    fi
  else
    fail "Python not found — cannot run backend syntax validation"
  fi

  # 2b. Ruff lint on changed files (optional if installed)
  if [[ -n "$RUFF_BIN" ]]; then
    info "Running ruff lint on backend runbook files..."
    if [[ "$RUN_FULL" -eq 1 ]]; then
      if (cd "${REPO_ROOT}/core/backend" && "$RUFF_BIN" check src/); then
        pass "Ruff lint (full src/)"
      else
        fail "Ruff lint reported issues in src/"
      fi
    else
      TARGET_PY=(
        "src/server/models/api/runbooks.py"
        "src/server/services/runbook_generation.py"
        "src/server/apis_v1/runbooks.py"
        "src/server/services/tests/test_runbook_duplicate_detection.py"
        "src/server/apis_v1_tests/test_runbooks.py"
      )
      EXISTING_PY=()
      for f in "${TARGET_PY[@]}"; do
        [[ -f "${REPO_ROOT}/core/backend/${f}" ]] && EXISTING_PY+=("$f")
      done
      if [[ ${#EXISTING_PY[@]} -gt 0 ]]; then
        if (cd "${REPO_ROOT}/core/backend" && "$RUFF_BIN" check "${EXISTING_PY[@]}"); then
          pass "Ruff lint (runbook files)"
        else
          fail "Ruff lint found issues in runbook files"
        fi
      fi
    fi
  else
    skip "ruff not installed (run with --fix or: pip install ruff==0.17.6)"
  fi

  # 2c. Pytest unit tests (no Docker required)
  if [[ -n "$PYTEST_BIN" ]]; then
    if [[ -f "${REPO_ROOT}/core/backend/src/server/services/tests/test_runbook_duplicate_detection.py" ]]; then
      info "Running fast backend unit tests (no Docker required)..."
      if (cd "${REPO_ROOT}/core/backend" && "$PYTEST_BIN" src/server/services/tests/test_runbook_duplicate_detection.py -v); then
        pass "Backend fast unit tests (test_runbook_duplicate_detection.py)"
      else
        fail "Backend fast unit tests failed"
      fi
    fi

    # 2d. Pytest API tests (requires Docker for testcontainers Postgres)
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
      if [[ "$RUN_FULL" -eq 1 ]]; then
        info "Running full backend pytest suite (Docker detected)..."
        if (cd "${REPO_ROOT}/core/backend" && "$PYTEST_BIN"); then
          pass "Full backend pytest suite"
        else
          fail "Full backend pytest suite had failures"
        fi
      else
        info "Running backend runbook duplicate & merge API tests (Docker detected)..."
        if (cd "${REPO_ROOT}/core/backend" && "$PYTEST_BIN" src/server/apis_v1_tests/test_runbooks.py -k "duplicate or merge" -v); then
          pass "Backend API tests (test_runbooks.py -k 'duplicate or merge')"
        else
          fail "Backend API tests failed"
        fi
      fi
    else
      skip "Docker is not running — skipped testcontainers API tests (start Docker Desktop to run them)"
    fi
  else
    skip "pytest not installed (run with --fix, or: cd core/backend && python3 -m venv .venv && source .venv/bin/activate && pip install -r py_requirements.txt)"
  fi

  # 2e. Optional Docker image build
  if [[ "$RUN_DOCKER" -eq 1 ]]; then
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
      info "Building backend Docker image (cloudmax-backend:local)..."
      if docker build -t cloudmax-backend:local "${REPO_ROOT}/core/backend"; then
        pass "Backend Docker image build"
      else
        fail "Backend Docker image build failed"
      fi
    else
      fail "--docker was requested, but Docker daemon is not running"
    fi
  fi
fi

# -----------------------------------------------------------------------------
# 3. Frontend Checks (core/frontend)
# -----------------------------------------------------------------------------
if [[ "$RUN_FRONTEND" -eq 1 ]]; then
  section "3. Frontend Checks (core/frontend)"

  if command -v npm >/dev/null 2>&1; then
    if [[ ! -x "${REPO_ROOT}/core/frontend/node_modules/.bin/vite" && ! -x "${REPO_ROOT}/node_modules/.bin/vite" ]]; then
      if [[ "$AUTO_FIX" -eq 1 ]]; then
        info "[--fix] Installing frontend dependencies (npm install)..."
        (cd "${REPO_ROOT}/core/frontend" && npm install) || true
      else
        info "Frontend node_modules missing — run './scripts/pre_pr_check.sh --fix' or 'cd core/frontend && npm install'."
      fi
    fi

    info "Running frontend unit tests (Vitest)..."
    if (cd "${REPO_ROOT}/core/frontend" && npm test); then
      pass "Frontend unit tests (npm test)"
    else
      fail "Frontend unit tests failed"
    fi

    info "Running frontend production build (Vite)..."
    if (cd "${REPO_ROOT}/core/frontend" && npm run build); then
      pass "Frontend production build (npm run build)"
    else
      fail "Frontend production build failed"
    fi
  else
    fail "npm not found — cannot run frontend tests or build"
  fi
fi

# -----------------------------------------------------------------------------
# Summary
# -----------------------------------------------------------------------------
section "Pre-PR Verification Summary"
echo -e "  ${GREEN}Passed:${NC}  ${PASSED}"
echo -e "  ${YELLOW}Skipped:${NC} ${SKIPPED}"
echo -e "  ${RED}Failed:${NC}  ${FAILED}"
echo ""

if [[ "$FAILED" -gt 0 ]]; then
  echo -e "${RED}${BOLD}Pre-PR check failed. Fix the items marked [FAIL] before raising your PR.${NC}"
  exit 1
fi

echo -e "${GREEN}${BOLD}All executed pre-PR checks passed!${NC}"
exit 0
