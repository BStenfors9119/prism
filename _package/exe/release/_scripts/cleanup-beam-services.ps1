<#
.SYNOPSIS
    Stop + delete every per-beam RTMP server service (TSR-Prism-RTMP-Server-*),
    leaving the Core service alone.

.DESCRIPTION
    Called from Prism::remove_all_beam_services at Core startup so a full restart
    rebuilds the beam pipeline from a clean slate. The per-beam RTMP servers are
    independent nssm services whose --url/--port args are baked into the service
    definition at create time; they survive a Core bounce and keep stale publish /
    WS consumer state, so the beam shows Running but frozen. Removing them here
    lets start_prism_beam_server recreate each one fresh (and pick up any changed
    ports/paths).

    Deliberately NOT reusing cleanup-services.ps1: its "TSR-Prism*" pattern also
    matches TSR-Prism-Core-Service (this very process). This script matches only
    the RTMP server services.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "SilentlyContinue"

# Only the per-beam RTMP servers — NOT TSR-Prism-Core-Service.
$pattern  = "TSR-Prism-RTMP-Server-*"
$services = Get-Service -Name $pattern -ErrorAction SilentlyContinue

if (-not $services) {
    Write-Host "No beam RTMP services found ($pattern)"
    exit 0
}

foreach ($svc in $services) {
    $name = $svc.Name
    Write-Host "Tearing down beam service $name (Status: $($svc.Status))"
    if ($svc.Status -eq 'Running') {
        Stop-Service -Name $name -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 800
    }
    # sc.exe delete is more reliable than Remove-Service across Windows builds.
    & sc.exe delete $name | Out-Null
}

# sc delete only marks the service for deletion; it isn't fully gone until the
# last handle closes. Give it a beat so the immediate recreate (nssm install with
# the same name) doesn't hit "service marked for deletion".
Start-Sleep -Milliseconds 800
Write-Host "Beam service cleanup complete."
