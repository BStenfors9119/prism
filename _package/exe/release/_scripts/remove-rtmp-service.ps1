# ========================================================
# Remove-TSR-RTMP-Service.ps1
# Removes a service installed with NSSM
# Usage: .\Remove-TSR-RTMP-Service.ps1 "Service Name"
# ========================================================

param (
    [Parameter(Mandatory=$true, Position=0)]
    [string]$ServiceName
)

$NssmPath = "C:\Program Files\TSR Prism\nssm.exe"

Write-Host "=== TSR Prism Service Removal Tool ===" -ForegroundColor Cyan
Write-Host "Target Service : $ServiceName" -ForegroundColor Yellow
Write-Host "NSSM Path      : $NssmPath" -ForegroundColor Yellow
Write-Host ""

# Check if running as Administrator
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "❌ ERROR: This script must be run as Administrator!" -ForegroundColor Red
    Write-Host "   Right-click → Run as administrator" -ForegroundColor Red
    pause
    exit 1
}

# Check if NSSM exists at the specified path
if (-not (Test-Path $NssmPath)) {
    Write-Host "❌ ERROR: NSSM not found at:" -ForegroundColor Red
    Write-Host "   $NssmPath" -ForegroundColor Red
    Write-Host "   Please make sure NSSM is installed in the TSR Prism folder." -ForegroundColor Red
    pause
    exit 1
}

# Check if the service exists
$service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if (-not $service) {
    Write-Host "⚠️  Service '$ServiceName' was not found." -ForegroundColor Yellow
    Write-Host "   It may have already been removed or the name is incorrect." -ForegroundColor Yellow
    pause
    exit 0
}

Write-Host "Service found. Preparing to remove..." -ForegroundColor Cyan

try {
    # Stop the service first
    Write-Host "Stopping service '$ServiceName'..." -ForegroundColor White
    & $NssmPath stop "$ServiceName" | Out-Null
    Write-Host "   Stopped." -ForegroundColor Green

    # Remove the service with confirmation (suppresses popup)
    Write-Host "Removing service '$ServiceName'..." -ForegroundColor White
    & $NssmPath remove "$ServiceName" confirm | Out-Null
    Write-Host "   Service removed successfully." -ForegroundColor Green

    # Final verification
    Start-Sleep -Seconds 2
    $serviceCheck = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue

    if (-not $serviceCheck) {
        Write-Host "`n✅ SUCCESS: Service '$ServiceName' has been completely removed." -ForegroundColor Green
    } else {
        Write-Host "`n⚠️  WARNING: Service still appears in the system. A reboot may be required." -ForegroundColor Yellow
    }
}
catch {
    Write-Host "`n❌ ERROR during removal: $($_.Exception.Message)" -ForegroundColor Red
}

Write-Host "`nOperation completed." -ForegroundColor Cyan
Write-Host "You can now safely delete the application folder if desired." -ForegroundColor Gray

pause