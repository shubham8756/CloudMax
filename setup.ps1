<#
.SYNOPSIS
    CloudMax Automated Setup Assistant for Windows (PowerShell 5.1+ / 7+).

.DESCRIPTION
    Guides open-source contributors and users through environment checks,
    permission-gated installation of missing prerequisites (via winget),
    .env file generation, and launching their chosen CloudMax workflow.

    Safety guarantee:
    This script NEVER installs software or overwrites existing .env files
    without first displaying the exact command and receiving explicit
    confirmation ([y/N], default No).

.EXAMPLE
    .\setup.ps1
    .\setup.ps1 -Mode full
    .\setup.ps1 -Mode preview -CheckOnly
#>

[CmdletBinding()]
param(
    [ValidateSet("", "full", "frontend", "backend", "preview")]
    [string]$Mode = "",
    [switch]$CheckOnly,
    [switch]$DryRun,
    [switch]$Help
)

$ErrorActionPreference = "Stop"

if ($DryRun) {
    $CheckOnly = $true
}

if ($Help) {
    Write-Host @"
CloudMax Automated Setup Assistant (Windows PowerShell)

Usage:
  .\setup.ps1 [OPTIONS]

Options:
  -Mode <mode>    Select workflow directly:
                    full      Full application stack via Docker Compose
                    frontend  Frontend local development (Docker backend + local Vite)
                    backend   Backend local development (Docker deps + local Uvicorn)
                    preview   Frontend UI preview only (Node.js only, no Docker)
  -CheckOnly      Dry-run: inspect prerequisites, ports, and .env files only
  -DryRun         Alias for -CheckOnly
  -Help           Display this help message

Examples:
  .\setup.ps1
  .\setup.ps1 -Mode full
  .\setup.ps1 -Mode preview -CheckOnly
"@
    exit 0
}

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $ScriptDir

$script:MissingRequired = $false
$script:PythonBin = $null

function Write-Banner {
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "               CloudMax Automated Setup                     " -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "AI-powered SRE Alert Dashboard — Open-Source Setup Assistant" -ForegroundColor DarkGray
    Write-Host ""
}

function Write-Info    ($Msg) { Write-Host "[INFO] $Msg" -ForegroundColor Blue }
function Write-Ok      ($Msg) { Write-Host "[OK]   $Msg" -ForegroundColor Green }
function Write-Warn    ($Msg) { Write-Host "[WARN] $Msg" -ForegroundColor Yellow }
function Write-Err     ($Msg) { Write-Host "[ERR]  $Msg" -ForegroundColor Red }
function Write-Section ($Msg) { Write-Host ""; Write-Host "--- $Msg ---" -ForegroundColor White }

function Ask-Permission {
    param([string]$Prompt)
    if ($CheckOnly) {
        return $false
    }
    $reply = Read-Host "$Prompt [y/N]"
    return ($reply -match '^(y|yes)$')
}

function Test-CommandExists {
    param([string]$Name)
    return $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Test-VersionGe {
    param(
        [string]$Actual,
        [int]$ReqMajor,
        [int]$ReqMinor = 0
    )
    if ($Actual -match '(\d+)\.(\d+)') {
        $maj = [int]$Matches[1]
        $min = [int]$Matches[2]
        if ($maj -gt $ReqMajor) { return $true }
        if ($maj -eq $ReqMajor -and $min -ge $ReqMinor) { return $true }
    } elseif ($Actual -match '(\d+)') {
        $maj = [int]$Matches[1]
        if ($maj -gt $ReqMajor) { return $true }
        if ($maj -eq $ReqMajor -and $ReqMinor -eq 0) { return $true }
    }
    return $false
}

function Invoke-PermittedInstall {
    param(
        [string]$ToolName,
        [string]$Reason,
        [string]$WingetId,
        [string]$ManualUrl
    )

    $hasWinget = Test-CommandExists "winget"
    $installCmd = if ($hasWinget -and $WingetId) {
        "winget install --id $WingetId -e --accept-source-agreements --accept-package-agreements"
    } else {
        ""
    }

    Write-Host ""
    Write-Host "  Required software: $ToolName" -ForegroundColor White
    Write-Host "  Why it is needed:  $Reason"
    if ($installCmd) {
        Write-Host "  Install command:   $installCmd" -ForegroundColor Cyan
    }
    Write-Host "  Manual install:    $ManualUrl"

    if ($CheckOnly) {
        Write-Info "[-CheckOnly mode] Not installing $ToolName. Run without -CheckOnly to be prompted."
        $script:MissingRequired = $true
        return $false
    }

    if (-not $installCmd) {
        Write-Warn "winget is not available. Please install $ToolName manually from: $ManualUrl"
        $script:MissingRequired = $true
        return $false
    }

    if (Ask-Permission "Do you grant permission to install $ToolName by running the command above?") {
        Write-Info "Installing $ToolName via winget..."
        & winget install --id $WingetId -e --accept-source-agreements --accept-package-agreements
        if ($LASTEXITCODE -eq 0) {
            Write-Ok "$ToolName installation completed. (You may need to restart your terminal for PATH changes to take effect.)"
            return $true
        } else {
            Write-Err "Installation of $ToolName failed. Please install it manually from: $ManualUrl"
            $script:MissingRequired = $true
            return $false
        }
    } else {
        Write-Warn "Skipped installing $ToolName (permission not granted)."
        Write-Info "Manual install link: $ManualUrl"
        $script:MissingRequired = $true
        return $false
    }
}

function Check-Docker {
    if (Test-CommandExists "docker") {
        $ver = (& docker --version 2>$null)
        Write-Ok "Docker found ($ver)"
    } else {
        Write-Warn "Docker Desktop is not installed."
        $null = Invoke-PermittedInstall `
            -ToolName "Docker Desktop" `
            -Reason "Runs CloudMax containers (PostgreSQL, Redis, Backend, Frontend, Langfuse)" `
            -WingetId "Docker.DockerDesktop" `
            -ManualUrl "https://docs.docker.com/desktop/install/windows-install/"
        return
    }

    & docker compose version *> $null
    if ($LASTEXITCODE -eq 0) {
        $cver = (& docker compose version 2>$null | Select-Object -First 1)
        Write-Ok "Docker Compose v2 found ($cver)"
    } else {
        Write-Warn "Docker Compose v2 ('docker compose') is not available. Update Docker Desktop."
        $script:MissingRequired = $true
        return
    }

    & docker info *> $null
    if ($LASTEXITCODE -eq 0) {
        Write-Ok "Docker daemon is running."
    } else {
        Write-Warn "Docker daemon is not running. Please start Docker Desktop and wait until it is ready."
        $script:MissingRequired = $true
    }
}

function Check-Make {
    if (Test-CommandExists "make") {
        $mver = (& make --version 2>$null | Select-Object -First 1)
        Write-Ok "GNU Make found ($mver)"
    } else {
        Write-Warn "GNU Make is not installed (optional on Windows if running docker compose directly, required for 'make' commands)."
        $null = Invoke-PermittedInstall `
            -ToolName "GNU Make" `
            -Reason "Runs CloudMax Makefile stack and migration commands" `
            -WingetId "GnuWin32.Make" `
            -ManualUrl "https://gnuwin32.sourceforge.net/packages/make.htm"
    }
}

function Check-Node {
    $needInstall = $false
    if (Test-CommandExists "node") {
        $nver = (& node -v 2>$null)
        if (Test-VersionGe -Actual $nver -ReqMajor 18 -ReqMinor 0) {
            Write-Ok "Node.js found ($nver, requires >= 18.0)"
        } else {
            Write-Warn "Node.js $nver is older than the required v18.0+."
            $needInstall = $true
        }
    } else {
        Write-Warn "Node.js (>= 18) is not installed."
        $needInstall = $true
    }

    if ($needInstall) {
        $null = Invoke-PermittedInstall `
            -ToolName "Node.js LTS (18+) & npm" `
            -Reason "Builds and serves the CloudMax React/Vite frontend" `
            -WingetId "OpenJS.NodeJS.LTS" `
            -ManualUrl "https://nodejs.org/en/download"
        return
    }

    if (Test-CommandExists "npm") {
        $npmVer = (& npm -v 2>$null)
        Write-Ok "npm found (v$npmVer)"
    } else {
        Write-Warn "npm was not found on PATH."
        $script:MissingRequired = $true
    }
}

function Find-Python312 {
    foreach ($candidate in @("python", "python3", "py")) {
        if (Test-CommandExists $candidate) {
            try {
                $ver = if ($candidate -eq "py") {
                    & py -3 -c "import sys; print(f'{sys.version_info.major}.{sys.version_info.minor}')" 2>$null
                } else {
                    & $candidate -c "import sys; print(f'{sys.version_info.major}.{sys.version_info.minor}')" 2>$null
                }
                if ($ver -and (Test-VersionGe -Actual $ver -ReqMajor 3 -ReqMinor 12)) {
                    $script:PythonBin = $candidate
                    return $true
                }
            } catch {
                # continue searching
            }
        }
    }
    return $false
}

function Check-Python {
    if (Find-Python312) {
        $pver = (& $script:PythonBin --version 2>$null)
        Write-Ok "Python found ($pver via '$($script:PythonBin)', requires >= 3.12)"
    } else {
        Write-Warn "Python 3.12+ is not installed."
        $installed = Invoke-PermittedInstall `
            -ToolName "Python 3.12" `
            -Reason "Runs the CloudMax FastAPI backend locally" `
            -WingetId "Python.Python.3.12" `
            -ManualUrl "https://www.python.org/downloads/"
        if ($installed) {
            $null = Find-Python312
        }
    }
}

function Check-Ports {
    param([int[]]$Ports)
    Write-Section "Checking Port Availability"
    $anyBusy = $false
    foreach ($port in $Ports) {
        $inUse = $false
        try {
            $conn = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
            if ($conn) { $inUse = $true }
        } catch {
            # fallback ignored if Get-NetTCPConnection unavailable
        }
        if ($inUse) {
            Write-Warn "Port $port appears to be in use by another process."
            $anyBusy = $true
        } else {
            Write-Ok "Port $port is available."
        }
    }
    if ($anyBusy) {
        Write-Info "If a conflicting service is using any port above, stop it before starting CloudMax."
    }
}

function New-HexSecret {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $rng.Dispose()
    return ([System.BitConverter]::ToString($bytes) -replace '-', '').ToLower()
}

function Setup-EnvFile {
    param(
        [string]$ExampleFile,
        [string]$TargetFile,
        [string]$Label,
        [bool]$OfferJwt = $false
    )

    if (-not (Test-Path $ExampleFile)) {
        Write-Err "Template file not found: $ExampleFile"
        $script:MissingRequired = $true
        return
    }

    if (Test-Path $TargetFile) {
        Write-Ok "$Label already exists ($TargetFile) — preserving your existing configuration."
        return
    }

    if ($CheckOnly) {
        Write-Warn "$Label not yet created ($TargetFile). Run .\setup.ps1 to generate it from $ExampleFile."
        return
    }

    Copy-Item -Path $ExampleFile -Destination $TargetFile
    Write-Ok "Created $TargetFile from $ExampleFile."

    if ($OfferJwt) {
        if (Ask-Permission "Generate a secure random JWT_SECRET_KEY in $TargetFile automatically?") {
            $secret = New-HexSecret
            $lines = Get-Content -Path $TargetFile
            $updated = $false
            $newLines = foreach ($line in $lines) {
                if ($line -match '^JWT_SECRET_KEY=') {
                    $updated = $true
                    "JWT_SECRET_KEY=$secret"
                } else {
                    $line
                }
            }
            if (-not $updated) {
                $newLines += "JWT_SECRET_KEY=$secret"
            }
            Set-Content -Path $TargetFile -Value $newLines -Encoding UTF8
            Write-Ok "Generated and saved JWT_SECRET_KEY in $TargetFile."
        } else {
            Write-Info "You can set JWT_SECRET_KEY later in $TargetFile."
        }
    }
}

function Select-ModeInteractive {
    if ($Mode) { return }
    Write-Host "Choose how you would like to run CloudMax:"
    Write-Host ""
    Write-Host "  1) Full Application Stack (Docker)       [Recommended] Complete app in containers"
    Write-Host "  2) Frontend Local Development            Backend in Docker + local Vite dev server"
    Write-Host "  3) Backend Local Development             Postgres/Redis/Frontend in Docker + local FastAPI"
    Write-Host "  4) Frontend UI Preview Only (No Docker)  Node.js only — instant preview with built-in mock API"
    Write-Host ""
    $choice = Read-Host "Select an option [1-4] (default: 1)"
    if (-not $choice) { $choice = "1" }
    switch ($choice.ToLower()) {
        "1"        { $script:Mode = "full" }
        "full"     { $script:Mode = "full" }
        "2"        { $script:Mode = "frontend" }
        "frontend" { $script:Mode = "frontend" }
        "3"        { $script:Mode = "backend" }
        "backend"  { $script:Mode = "backend" }
        "4"        { $script:Mode = "preview" }
        "preview"  { $script:Mode = "preview" }
        default {
            Write-Err "Invalid selection '$choice'. Please choose 1, 2, 3, or 4."
            exit 1
        }
    }
}

# -----------------------------------------------------------------------------
# Main Flow
# -----------------------------------------------------------------------------
Write-Banner
$wingetStatus = if (Test-CommandExists "winget") { "winget" } else { "none" }
Write-Info "Detected OS: Windows | Package manager: $wingetStatus"
if ($CheckOnly) {
    Write-Info "Running in -CheckOnly (dry-run) mode — no software will be installed and no files will be modified."
}

Select-ModeInteractive

switch ($Mode) {
    "full" {
        Write-Section "Step 1: Checking Prerequisites (Full Docker Stack)"
        Check-Docker
        Check-Make

        Write-Section "Step 2: Environment Configuration"
        Setup-EnvFile -ExampleFile "core\backend\.env.example" -TargetFile "core\backend\.env" -Label "Backend .env" -OfferJwt $true
        Setup-EnvFile -ExampleFile "agents\code-triage\.env.example" -TargetFile "agents\code-triage\.env" -Label "Code Triage Agent .env" -OfferJwt $false

        Check-Ports -Ports @(3101, 3100, 8080, 3000, 5432, 6379)

        if (-not $CheckOnly) {
            if ($script:MissingRequired) {
                Write-Section "Action Required"
                Write-Warn "One or more required prerequisites are missing or not running. Install/start them and re-run .\setup.ps1 -Mode full."
                exit 1
            }
            Write-Section "Step 3: Launch Full Stack"
            Write-Host "  Command: `$env:MCP_MTLS_ENABLED='false'; docker compose up -d --build" -ForegroundColor Cyan
            if (Ask-Permission "Start the CloudMax full Docker stack now?") {
                $env:MCP_MTLS_ENABLED = "false"
                & docker compose up -d --build
                Write-Host ""
                Write-Ok "CloudMax Full Stack is up and running!"
                Write-Host "  Frontend (HTTPS): https://localhost:3101 (accept self-signed cert warning)"
                Write-Host "  Backend API:      http://localhost:8080"
                Write-Host "  Langfuse UI:      http://localhost:3000"
                Write-Host ""
                Write-Host "  Stop anytime with: docker compose down"
            } else {
                Write-Info "Setup complete! Start anytime with: `$env:MCP_MTLS_ENABLED='false'; docker compose up -d --build"
            }
        }
    }

    "frontend" {
        Write-Section "Step 1: Checking Prerequisites (Frontend Local Dev)"
        Check-Docker
        Check-Make
        Check-Node

        Write-Section "Step 2: Environment Configuration"
        Setup-EnvFile -ExampleFile "core\backend\.env.example" -TargetFile "core\backend\.env" -Label "Backend .env" -OfferJwt $true

        Check-Ports -Ports @(3000, 8000, 3001)

        if (-not $CheckOnly) {
            if ($script:MissingRequired) {
                Write-Section "Action Required"
                Write-Warn "One or more required prerequisites are missing. Install/start them and re-run .\setup.ps1 -Mode frontend."
                exit 1
            }
            Write-Section "Step 3: Install Frontend Dependencies"
            Write-Host "  Command: npm install" -ForegroundColor Cyan
            if (Ask-Permission "Install frontend npm dependencies now?") {
                & npm install
                Write-Ok "Frontend dependencies installed."
            }
            Write-Section "Step 4: Start Backend Docker Stack"
            Write-Host "  Command: docker compose -f docker-compose.frontend-dev.yml up -d --build" -ForegroundColor Cyan
            if (Ask-Permission "Start the backend Docker services for frontend development now?") {
                & docker compose -f docker-compose.frontend-dev.yml up -d --build
                Write-Ok "Backend Docker services are running."
            }
            Write-Host ""
            Write-Ok "Frontend local dev setup is ready!"
            Write-Host "  Start the Vite frontend dev server with: npm run dev"
            Write-Host "  Then open: http://localhost:3000"
        }
    }

    "backend" {
        Write-Section "Step 1: Checking Prerequisites (Backend Local Dev)"
        Check-Docker
        Check-Make
        Check-Python

        Write-Section "Step 2: Environment Configuration"
        Setup-EnvFile -ExampleFile "core\backend\.env.example" -TargetFile "core\backend\.env" -Label "Backend .env" -OfferJwt $true

        Check-Ports -Ports @(8000, 8443, 5432, 6379)

        if (-not $CheckOnly) {
            if ($script:MissingRequired) {
                Write-Section "Action Required"
                Write-Warn "One or more required prerequisites are missing. Install/start them and re-run .\setup.ps1 -Mode backend."
                exit 1
            }
            Write-Section "Step 3: Python Virtual Environment & Dependencies"
            $venvDir = "core\backend\.venv"
            if (Test-Path $venvDir) {
                Write-Ok "Virtual environment already exists at $venvDir."
            } else {
                Write-Host "  Command: $($script:PythonBin) -m venv $venvDir" -ForegroundColor Cyan
                if (Ask-Permission "Create Python virtual environment at $venvDir?") {
                    if ($script:PythonBin -eq "py") {
                        & py -3 -m venv $venvDir
                    } else {
                        & $script:PythonBin -m venv $venvDir
                    }
                    Write-Ok "Created virtual environment at $venvDir."
                }
            }
            $venvPython = Join-Path $venvDir "Scripts\python.exe"
            if (Test-Path $venvPython) {
                Write-Host "  Command: $venvPython -m pip install -r core\backend\py_requirements.txt" -ForegroundColor Cyan
                if (Ask-Permission "Install Python backend dependencies into $venvDir?") {
                    & $venvPython -m pip install -r core\backend\py_requirements.txt
                    Write-Ok "Backend Python dependencies installed."
                }
            }
            Write-Section "Step 4: Start Supporting Docker Services"
            Write-Host "  Command: docker compose -f docker-compose.backend-dev.yml up -d --build" -ForegroundColor Cyan
            if (Ask-Permission "Start supporting Docker services (PostgreSQL, Redis, Frontend) now?") {
                & docker compose -f docker-compose.backend-dev.yml up -d --build
                Write-Ok "Supporting services are running."
            }
            Write-Host ""
            Write-Ok "Backend local dev setup is ready!"
            Write-Host "  Run the FastAPI server locally:"
            Write-Host "    cd core\backend"
            Write-Host "    .\.venv\Scripts\Activate.ps1"
            Write-Host "    uvicorn src.server.web:app --reload --host 0.0.0.0 --port 8000"
        }
    }

    "preview" {
        Write-Section "Step 1: Checking Prerequisites (Frontend Preview Only — No Docker)"
        Check-Node

        Check-Ports -Ports @(3000)

        if (-not $CheckOnly) {
            if ($script:MissingRequired) {
                Write-Section "Action Required"
                Write-Warn "Node.js 18+ and npm are required for the frontend preview. Install them and re-run .\setup.ps1 -Mode preview."
                exit 1
            }
            Write-Section "Step 2: Install Frontend Dependencies"
            Write-Host "  Command: npm install" -ForegroundColor Cyan
            if (Ask-Permission "Install frontend npm dependencies now?") {
                & npm install
                Write-Ok "Frontend dependencies installed."
            }
            Write-Section "Step 3: Launch Frontend Preview"
            Write-Host "  Command: npm run dev" -ForegroundColor Cyan
            if (Ask-Permission "Start the CloudMax frontend preview server on http://localhost:3000 now?") {
                & npm run dev
            } else {
                Write-Host ""
                Write-Ok "Preview setup complete! Start anytime with: npm run dev"
            }
        }
    }
}

if ($CheckOnly) {
    Write-Section "Check Summary"
    if (-not $script:MissingRequired) {
        Write-Ok "All required software prerequisites for '$Mode' mode are satisfied!"
    } else {
        Write-Warn "Some prerequisites for '$Mode' mode need attention. Run '.\setup.ps1 -Mode $Mode' to install them with your permission."
    }
}
