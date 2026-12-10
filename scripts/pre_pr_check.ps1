<#
.SYNOPSIS
    CloudMax Pre-PR Local Verification Script for Windows PowerShell (5.1+ / 7+).

.DESCRIPTION
    Runs the same checks locally that CloudMax CI runs on Pull Requests:
      1. Git hygiene check (flags stray preview files or committed .env files)
      2. Backend Python syntax validation (py_compile)
      3. Backend unit tests & API tests (pytest; auto-detects Docker for testcontainers)
      4. Backend lint check on changed files (ruff, if installed)
      5. Frontend unit tests (Vitest) & production build (Vite)
      6. Quick secret scan across git diff
      7. Optional backend Docker image build (-Docker or -Full)

.EXAMPLE
    .\scripts\pre_pr_check.ps1
    .\scripts\pre_pr_check.ps1 -Backend
    .\scripts\pre_pr_check.ps1 -Frontend
    .\scripts\pre_pr_check.ps1 -Full
#>

[CmdletBinding()]
param(
    [switch]$Fix,
    [switch]$Backend,
    [switch]$Frontend,
    [switch]$Docker,
    [switch]$Full,
    [switch]$Help
)

$ErrorActionPreference = "Continue"

if ($Help) {
    Write-Host @"
CloudMax Pre-PR Local Verification Script (Windows PowerShell)

Usage:
  .\scripts\pre_pr_check.ps1 [OPTIONS]

Options:
  -Fix          Auto-fix local PR issues: remove stray preview files from git,
                untrack .env files, restore upstream vite.config.ts if modified,
                install missing frontend node_modules, and set up backend .venv
  -Backend      Run backend checks only
  -Frontend     Run frontend checks only
  -Docker       Also run 'docker build' for core\backend
  -Full         Run full backend pytest suite + Docker build
  -Help         Show this help message
"@
    exit 0
}

$RunBackend = $true
$RunFrontend = $true
if ($Backend -and -not $Frontend) { $RunFrontend = $false }
if ($Frontend -and -not $Backend) { $RunBackend = $false }
if ($Full) { $Docker = $true }

$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
Set-Location $RepoRoot

$script:Passed = 0
$script:Failed = 0
$script:Skipped = 0

function Write-Pass ($Msg)    { $script:Passed++;  Write-Host "[PASS] $Msg" -ForegroundColor Green }
function Write-Fail ($Msg)    { $script:Failed++;  Write-Host "[FAIL] $Msg" -ForegroundColor Red }
function Write-Skip ($Msg)    { $script:Skipped++; Write-Host "[SKIP] $Msg" -ForegroundColor Yellow }
function Write-Info ($Msg)    { Write-Host "[INFO] $Msg" -ForegroundColor Blue }
function Write-Section ($Msg) { Write-Host ""; Write-Host "=== $Msg ===" -ForegroundColor Cyan }

function Test-Cmd ($Name) { $null -ne (Get-Command $Name -ErrorAction SilentlyContinue) }

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "            CloudMax Pre-PR Local Test Runner               " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# -----------------------------------------------------------------------------
# 1. Git Hygiene & Secret Scan
# -----------------------------------------------------------------------------
Write-Section "1. Git Hygiene & Secret Check"

$isGit = $false
if (Test-Cmd "git") {
    & git rev-parse --is-inside-work-tree *> $null
    if ($LASTEXITCODE -eq 0) { $isGit = $true }
}

if ($isGit) {
    if ($Fix) {
        Write-Info "[-Fix] Cleaning stray preview files and untracking local .env files..."
        foreach ($pf in @("metadata.json", "core/frontend/mock-api.ts")) {
            & git ls-files --error-unmatch $pf *> $null
            if ($LASTEXITCODE -eq 0) {
                & git rm -f $pf *> $null
            } elseif (Test-Path $pf) {
                Remove-Item -Force $pf
            }
        }
        foreach ($ef in @("core/backend/.env", "agents/code-triage/.env")) {
            & git ls-files --error-unmatch $ef *> $null
            if ($LASTEXITCODE -eq 0) {
                & git rm --cached $ef *> $null
            }
        }
        if ((Test-Path "core/frontend/vite.config.ts") -and (Select-String -Path "core/frontend/vite.config.ts" -Pattern "mock-api" -Quiet)) {
            & git rev-parse --verify origin/main *> $null
            if ($LASTEXITCODE -eq 0) {
                & git checkout origin/main -- core/frontend/vite.config.ts
                Write-Info "Restored core/frontend/vite.config.ts from origin/main"
            }
        }
    }

    $stray = @()
    foreach ($candidate in @("metadata.json", "core/frontend/mock-api.ts", "core/backend/.env", "agents/code-triage/.env")) {
        & git ls-files --error-unmatch $candidate *> $null
        $tracked = ($LASTEXITCODE -eq 0)
        $status = (& git status --porcelain -- $candidate 2>$null)
        if ($tracked -or (($candidate -notlike "*.env") -and $status)) {
            $stray += $candidate
        }
    }
    if ($stray.Count -gt 0) {
        Write-Fail "Found files that should NOT be committed in a CloudMax PR: $($stray -join ', ') (run with -Fix to clean)"
    } else {
        Write-Pass "No stray preview or tracked .env files detected in git"
    }

    if ((Test-Path "core/frontend/vite.config.ts") -and (Select-String -Path "core/frontend/vite.config.ts" -Pattern "mock-api" -Quiet)) {
        Write-Fail "core/frontend/vite.config.ts still references mock-api (run with -Fix to restore from origin/main)"
    } else {
        Write-Pass "core/frontend/vite.config.ts is clean of preview mock-api"
    }

    $diffBase = "HEAD"
    & git rev-parse --verify origin/main *> $null
    if ($LASTEXITCODE -eq 0) { $diffBase = "origin/main" }

    $diffLines = & git diff $diffBase -- . ":!*.example" ":!scripts/pre_pr_check.*" 2>$null
    $secretHits = $diffLines | Select-String -Pattern '^\+.*(ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9]{20,}|BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY)'
    if ($secretHits) {
        Write-Fail "Potential secret token detected in git diff! Inspect before pushing."
    } else {
        Write-Pass "No hardcoded secret patterns found in git diff"
    }
} else {
    Write-Skip "Not inside a git repository — skipping git hygiene & secret diff checks"
}

# -----------------------------------------------------------------------------
# 2. Backend Checks (core\backend)
# -----------------------------------------------------------------------------
if ($RunBackend) {
    Write-Section "2. Backend Checks (core\backend)"

    $backendDir = Join-Path $RepoRoot "core\backend"
    $venvPython = Join-Path $backendDir ".venv\Scripts\python.exe"
    $venvPytest = Join-Path $backendDir ".venv\Scripts\pytest.exe"
    $venvRuff   = Join-Path $backendDir ".venv\Scripts\ruff.exe"

    if ($Fix -and -not (Test-Path $venvPytest)) {
        $sysPy = if (Test-Cmd "python") { "python" } elseif (Test-Cmd "python3") { "python3" } else { $null }
        if ($sysPy) {
            Write-Info "[-Fix] Creating core\backend\.venv and installing backend requirements + ruff..."
            Push-Location $backendDir
            & $sysPy -m venv .venv
            & $venvPython -m pip install -r py_requirements.txt ruff==0.17.6
            Pop-Location
        }
    }

    $pythonBin = if (Test-Path $venvPython) { $venvPython } elseif (Test-Cmd "python") { "python" } elseif (Test-Cmd "python3") { "python3" } else { $null }
    $pytestBin = if (Test-Path $venvPytest) { $venvPytest } elseif (Test-Cmd "pytest") { "pytest" } else { $null }
    $ruffBin   = if (Test-Path $venvRuff)   { $venvRuff }   elseif (Test-Cmd "ruff")   { "ruff" }   else { $null }

    # 2a. Syntax validation
    if ($pythonBin) {
        Write-Info "Running Python syntax check (py_compile) on core\backend\src..."
        Push-Location $backendDir
        $pyFiles = Get-ChildItem -Path "src" -Filter "*.py" -Recurse | ForEach-Object { $_.FullName }
        & $pythonBin -m py_compile $pyFiles
        $pyOk = ($LASTEXITCODE -eq 0)
        Pop-Location
        if ($pyOk) { Write-Pass "Backend Python syntax validation (py_compile)" } else { Write-Fail "Backend Python syntax validation failed" }
    } else {
        Write-Fail "Python not found — cannot run backend syntax validation"
    }

    # 2b. Ruff lint
    if ($ruffBin) {
        Push-Location $backendDir
        if ($Full) {
            Write-Info "Running ruff lint on full src\..."
            & $ruffBin check src/
            if ($LASTEXITCODE -eq 0) { Write-Pass "Ruff lint (full src/)" } else { Write-Fail "Ruff lint reported issues in src/" }
        } else {
            $targets = @(
                "src/server/models/api/runbooks.py",
                "src/server/services/runbook_generation.py",
                "src/server/apis_v1/runbooks.py",
                "src/server/services/tests/test_runbook_duplicate_detection.py",
                "src/server/apis_v1_tests/test_runbooks.py"
            ) | Where-Object { Test-Path $_ }
            if ($targets.Count -gt 0) {
                Write-Info "Running ruff lint on runbook files..."
                & $ruffBin check $targets
                if ($LASTEXITCODE -eq 0) { Write-Pass "Ruff lint (runbook files)" } else { Write-Fail "Ruff lint found issues in runbook files" }
            }
        }
        Pop-Location
    } else {
        Write-Skip "ruff not installed (run with -Fix or: pip install ruff==0.17.6)"
    }

    # 2c. Pytest
    if ($pytestBin) {
        Push-Location $backendDir
        $fastTest = "src/server/services/tests/test_runbook_duplicate_detection.py"
        if (Test-Path $fastTest) {
            Write-Info "Running fast backend unit tests (no Docker required)..."
            & $pytestBin $fastTest -v
            if ($LASTEXITCODE -eq 0) { Write-Pass "Backend fast unit tests (test_runbook_duplicate_detection.py)" } else { Write-Fail "Backend fast unit tests failed" }
        }

        $dockerRunning = $false
        if (Test-Cmd "docker") {
            & docker info *> $null
            if ($LASTEXITCODE -eq 0) { $dockerRunning = $true }
        }

        if ($dockerRunning) {
            if ($Full) {
                Write-Info "Running full backend pytest suite (Docker detected)..."
                & $pytestBin
                if ($LASTEXITCODE -eq 0) { Write-Pass "Full backend pytest suite" } else { Write-Fail "Full backend pytest suite had failures" }
            } else {
                Write-Info "Running backend runbook duplicate & merge API tests (Docker detected)..."
                & $pytestBin src/server/apis_v1_tests/test_runbooks.py -k "duplicate or merge" -v
                if ($LASTEXITCODE -eq 0) { Write-Pass "Backend API tests (test_runbooks.py -k 'duplicate or merge')" } else { Write-Fail "Backend API tests failed" }
            }
        } else {
            Write-Skip "Docker is not running — skipped testcontainers API tests (start Docker Desktop to run them)"
        }
        Pop-Location
    } else {
        Write-Skip "pytest not installed (run with -Fix or: cd core\backend; python -m venv .venv; .\.venv\Scripts\Activate.ps1; pip install -r py_requirements.txt)"
    }

    # 2d. Optional Docker build
    if ($Docker) {
        $dockerOk = $false
        if (Test-Cmd "docker") {
            & docker info *> $null
            if ($LASTEXITCODE -eq 0) { $dockerOk = $true }
        }
        if ($dockerOk) {
            Write-Info "Building backend Docker image (cloudmax-backend:local)..."
            & docker build -t cloudmax-backend:local $backendDir
            if ($LASTEXITCODE -eq 0) { Write-Pass "Backend Docker image build" } else { Write-Fail "Backend Docker image build failed" }
        } else {
            Write-Fail "-Docker was requested, but Docker daemon is not running"
        }
    }
}

# -----------------------------------------------------------------------------
# 3. Frontend Checks (core\frontend)
# -----------------------------------------------------------------------------
if ($RunFrontend) {
    Write-Section "3. Frontend Checks (core\frontend)"

    if (Test-Cmd "npm") {
        $frontendDir = Join-Path $RepoRoot "core\frontend"
        Push-Location $frontendDir

        $viteLocal = Join-Path $frontendDir "node_modules\.bin\vite.cmd"
        $viteRoot  = Join-Path $RepoRoot "node_modules\.bin\vite.cmd"
        if (-not (Test-Path $viteLocal) -and -not (Test-Path $viteRoot)) {
            if ($Fix) {
                Write-Info "[-Fix] Installing frontend dependencies (npm install)..."
                & npm install
            } else {
                Write-Info "Frontend node_modules missing — run '.\scripts\pre_pr_check.ps1 -Fix' or 'cd core\frontend; npm install'."
            }
        }

        Write-Info "Running frontend unit tests (Vitest)..."
        & npm test
        if ($LASTEXITCODE -eq 0) { Write-Pass "Frontend unit tests (npm test)" } else { Write-Fail "Frontend unit tests failed" }

        Write-Info "Running frontend production build (Vite)..."
        & npm run build
        if ($LASTEXITCODE -eq 0) { Write-Pass "Frontend production build (npm run build)" } else { Write-Fail "Frontend production build failed" }

        Pop-Location
    } else {
        Write-Fail "npm not found — cannot run frontend tests or build"
    }
}

# -----------------------------------------------------------------------------
# Summary
# -----------------------------------------------------------------------------
Write-Section "Pre-PR Verification Summary"
Write-Host "  Passed:  $($script:Passed)"  -ForegroundColor Green
Write-Host "  Skipped: $($script:Skipped)" -ForegroundColor Yellow
Write-Host "  Failed:  $($script:Failed)"  -ForegroundColor Red
Write-Host ""

if ($script:Failed -gt 0) {
    Write-Host "Pre-PR check failed. Fix the items marked [FAIL] before raising your PR." -ForegroundColor Red
    exit 1
}

Write-Host "All executed pre-PR checks passed!" -ForegroundColor Green
exit 0
