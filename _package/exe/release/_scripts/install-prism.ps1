<#
.SYNOPSIS
    Install TSR Prism: lay files into C:\Program Files\TSR Prism and register
    core.exe as the TSR-Prism-Core-Service (nssm).

.DESCRIPTION
    The deploy zip unpacks flat (core.exe, beam-manager.exe, nssm.exe,
    config.toml, .env, _scripts\, ffmpeg\, _data\) with this script sitting in
    _scripts\. Running it from there installs everything and starts the service.

    - Idempotent: stops + removes any existing TSR-Prism-* / TSR-Beam-* services
      first so a re-install is clean (the per-beam RTMP services are recreated by
      core on first phone-home anyway).
    - Preserves an existing config.toml in the install dir (keeps device
      registration / cert across upgrades) — everything else is overwritten.
    - Sets AppDirectory to the install dir so core.exe's bare `nssm.exe` and
      bundled `ffmpeg` invocations resolve via cwd.

    Under the service core runs as LocalSystem, for which IsUserAnAdmin() is
    true, so core's relaunch_elevated() self-elevation path (main.rs) is skipped
    and the process runs directly.

.EXAMPLE
    # From the unzipped folder:
    powershell -ExecutionPolicy Bypass -File .\_scripts\install-prism.ps1
#>
[CmdletBinding()]
param(
    # Unzip root = parent of this script's _scripts dir. Resolved below if not
    # passed; $PSScriptRoot is unreliable inside param() defaults on PS 5.1.
    [string]$Source,
    [switch]$Force
)

$ErrorActionPreference = "Stop"

if (-not $Source) {
    $scriptDir = $PSScriptRoot
    if (-not $scriptDir) { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
    $Source = Split-Path $scriptDir -Parent
}

# Must be run as Administrator
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Error "This script must be run as Administrator."
    exit 1
}

$InstallDir   = "C:\Program Files\TSR Prism"
$ServiceName  = "TSR-Prism-Core-Service"
$DisplayName  = "TSR Prism Core"
$Nssm         = Join-Path $InstallDir "nssm.exe"

Write-Host "TSR Prism installer" -ForegroundColor Cyan
Write-Host "==================================" -ForegroundColor Cyan
Write-Host "Source     : $Source"
Write-Host "Install dir: $InstallDir"

if (-not (Test-Path (Join-Path $Source "core.exe"))) {
    Write-Error "core.exe not found in source '$Source'. Run this from the unzipped Prism folder."
    exit 1
}

# ---- 1. Remove any existing TSR services for a clean (re)install -------------
$existing = Get-Service -Name "TSR-Prism*","TSR-Beam*" -ErrorAction SilentlyContinue
foreach ($svc in $existing) {
    Write-Host "Removing existing service $($svc.Name) (Status: $($svc.Status))" -ForegroundColor Yellow
    if ($svc.Status -eq 'Running') {
        Stop-Service -Name $svc.Name -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 800
    }
    & sc.exe delete $svc.Name | Out-Null
}

# ---- 2. Lay down files -------------------------------------------------------
$dirs = @(
    $InstallDir,
    (Join-Path $InstallDir "logs"),
    (Join-Path $InstallDir "_data\uploads"),
    (Join-Path $InstallDir "_data\ads"),
    (Join-Path $InstallDir "_data\hls")
)
foreach ($d in $dirs) {
    if (-not (Test-Path $d)) { New-Item -Path $d -ItemType Directory -Force | Out-Null }
}

# Preserve an existing config.toml (device registration / cert) across upgrades.
$preserveConfig = $false
$configBackup   = Join-Path $env:TEMP "tsr-prism-config.toml.bak"
$installedConfig = Join-Path $InstallDir "config.toml"
if (Test-Path $installedConfig) {
    Copy-Item $installedConfig $configBackup -Force
    $preserveConfig = $true
    Write-Host "Preserving existing config.toml"
}

# robocopy: /E recurse incl. empty dirs. Exit codes 0-7 are success (8+ = error).
Write-Host "Copying files into $InstallDir ..."
& robocopy $Source $InstallDir /E /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) {
    Write-Error "robocopy failed with exit code $LASTEXITCODE"
    exit 1
}

if ($preserveConfig) {
    Copy-Item $configBackup $installedConfig -Force
}

if (-not (Test-Path $Nssm)) {
    Write-Error "nssm.exe not found at $Nssm after copy — cannot register service."
    exit 1
}

# ---- 3. Register + start the core service -----------------------------------
$coreExe = Join-Path $InstallDir "core.exe"
Write-Host "Installing service $ServiceName -> $coreExe"
& $Nssm install $ServiceName $coreExe | Out-Null
& $Nssm set $ServiceName DisplayName $DisplayName | Out-Null
& $Nssm set $ServiceName AppDirectory $InstallDir | Out-Null
& $Nssm set $ServiceName Start SERVICE_AUTO_START | Out-Null
& $Nssm set $ServiceName AppStdout (Join-Path $InstallDir "logs\core_stdout.log") | Out-Null
& $Nssm set $ServiceName AppStderr (Join-Path $InstallDir "logs\core_stderr.log") | Out-Null
& $Nssm set $ServiceName AppRotateFiles 1 | Out-Null
& $Nssm set $ServiceName AppRotateOnline 1 | Out-Null
& $Nssm set $ServiceName AppRotateBytes 10485760 | Out-Null

Write-Host "Starting $ServiceName ..."
& $Nssm start $ServiceName | Out-Null
Start-Sleep -Seconds 2

$svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if ($svc -and $svc.Status -eq 'Running') {
    Write-Host "`n$ServiceName is RUNNING." -ForegroundColor Green
    Write-Host "Prism API should be reachable on http://<this-host>:1111/api/"
} else {
    Write-Warning "$ServiceName is not running (Status: $($svc.Status)). Check $InstallDir\logs\core_stderr.log"
    exit 1
}
