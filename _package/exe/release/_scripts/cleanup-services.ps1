<#
.SYNOPSIS
    Cleanup script: Stops and deletes all TSR Prism related services.

.DESCRIPTION
    - Finds services matching "TSR-Prism*" or "TSR-Beam*"
    - Stops them if running
    - Deletes them
    - Reports success/failure for each

.EXAMPLE
    .\Cleanup-TsrServices.ps1

    # To also force-delete without confirmation:
    .\Cleanup-TsrServices.ps1 -Force
#>

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [switch]$Force
)

# Must be run as Administrator
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Error "This script must be run as Administrator."
    exit 1
}

Write-Host "TSR Prism service cleanup" -ForegroundColor Cyan
Write-Host "==================================" -ForegroundColor Cyan

# Pattern to match your services
$servicePattern = "TSR-Prism*","TSR-Beam*"

$services = Get-Service -Name $servicePattern -ErrorAction SilentlyContinue

if (-not $services) {
    Write-Host "No TSR services found matching pattern: $($servicePattern -join ', ')" -ForegroundColor Yellow
    exit 0
}

foreach ($svc in $services) {
    $name = $svc.Name
    $status = $svc.Status

    Write-Host "Processing service: $name (Status: $status)" -ForegroundColor White

    # Stop if running
    if ($status -eq 'Running') {
        Write-Host "  Stopping $name..." -NoNewline
        if ($PSCmdlet.ShouldProcess($name, "Stop-Service")) {
            Stop-Service -Name $name -Force -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
            Start-Sleep -Milliseconds 800
            $svc.Refresh()
            if ($svc.Status -eq 'Stopped') {
                Write-Host " stopped" -ForegroundColor Green
            } else {
                Write-Host " failed to stop" -ForegroundColor Red
            }
        } else {
            Write-Host " would stop (WhatIf)" -ForegroundColor DarkYellow
        }
    }

    # Delete
    Write-Host "  Deleting $name..." -NoNewline
    if ($PSCmdlet.ShouldProcess($name, "Remove-Service / sc delete")) {
        # Use sc.exe delete for reliability (Remove-Service can be finicky on older Windows)
        $deleteResult = & sc.exe delete $name 2>&1
        if ($LASTEXITCODE -eq 0 -or $deleteResult -match "DeleteService SUCCESS") {
            Write-Host " deleted" -ForegroundColor Green
        } else {
            Write-Host " failed: $deleteResult" -ForegroundColor Red
        }
    } else {
        Write-Host " would delete (WhatIf)" -ForegroundColor DarkYellow
    }
}

Write-Host "`nCleanup complete." -ForegroundColor Cyan
Write-Host "Run 'Get-Service TSR*' to verify no services remain."