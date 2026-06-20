<#
.SYNOPSIS
    Restart the TSR Prism Core service from OUTSIDE its own process tree.

.DESCRIPTION
    Prism::reset_prism spawns this script as a CHILD of core.exe to bounce the
    service. Running `nssm restart` directly here is fatal: nssm stops the service
    with AppKillProcessTree=1, which kills core's entire descendant tree — this
    script and the nssm process doing the restart included — mid-stop, so the
    START half never runs and the service stays down.

    To survive core's teardown we hand the bounce to the Windows Task Scheduler
    service: register a one-shot task that runs `nssm restart` a few seconds out,
    then return immediately. The task is owned by Task Scheduler (not a descendant
    of core), so it lives through the stop and completes the start. The short
    trigger delay also lets core flush the HTTP response for /prism/restart before
    it goes down — replacing the old in-line Start-Sleep, which couldn't help once
    nssm tree-killed this script anyway.

    nssm.exe lives one level up from this script (the install root,
    C:\Program Files\TSR Prism), resolved via $PSScriptRoot.
#>
param(
    [Parameter(Mandatory = $true)][string]$ServiceName
)

$ErrorActionPreference = "Stop"

$nssm     = Join-Path (Split-Path $PSScriptRoot -Parent) "nssm.exe"
$taskName = "TSR-Prism-Restart"

# ~6s out: long enough for Task Scheduler to pick the task up and for the
# /prism/restart response to flush before the service stops. StartWhenAvailable
# covers the case where the trigger time slips past during registration.
$action    = New-ScheduledTaskAction -Execute $nssm -Argument "restart $ServiceName"
$trigger   = New-ScheduledTaskTrigger -Once -At (Get-Date).AddSeconds(6)
$principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
                -DontStopIfGoingOnBatteries -StartWhenAvailable `
                -MultipleInstances IgnoreNew

Write-Host "Scheduling restart of $ServiceName via Task Scheduler ($taskName) using $nssm"
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger `
    -Principal $principal -Settings $settings -Force | Out-Null
Write-Host "Restart task registered; Task Scheduler will bounce $ServiceName shortly."
