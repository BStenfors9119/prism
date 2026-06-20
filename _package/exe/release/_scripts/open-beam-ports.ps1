<#
.SYNOPSIS
    Checks and opens inbound TCP ports in Windows Defender Firewall.

.PARAMETER Ports
    One or more TCP port numbers to open/check.

.EXAMPLE
    .\Open-FirewallPorts.ps1 1935 8080 7777
#>

param (
    [Parameter(Mandatory=$true, ValueFromRemainingArguments=$true)]
    [ValidateRange(1,65535)]
    [int[]]$Ports
)

# Must be run as Administrator
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Error "This script must be run as Administrator."
    exit 1
}

# Target profile (Public is most restrictive; change to "Private","Domain","Any" if needed)
$Profile = "Public"

foreach ($port in $Ports) {
    Write-Host "Processing TCP port $port..."

    # Check if rule already exists for this port
    $existing = Get-NetFirewallRule -Direction Inbound -Action Allow -ErrorAction SilentlyContinue |
            Where-Object {
                $_.LocalPort -contains $port -and
                        $_.Protocol -eq "TCP"
            }

    if ($existing) {
        Write-Host "Port $port/TCP is already allowed."
    } else {
        Write-Host "Port $port/TCP not open → creating rule..."
        try {
            New-NetFirewallRule -DisplayName "Allow TCP $port (TSR Prism)" `
                                -Direction Inbound `
                                -Action Allow `
                                -Protocol TCP `
                                -LocalPort $port `
                                -Profile $Profile `
                                -Enabled True | Out-Null

            Write-Host "Successfully opened port $port/TCP in profile $Profile."
        } catch {
            Write-Error "Failed to open port $port`: $_"
            continue
        }
    }

    # Optional: check if something is listening
    $listener = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
    if ($listener) {
        Write-Host "Port $port is listening (PID: $($listener.OwningProcess))."
    } else {
        Write-Warning "Port $port is open in firewall but nothing is listening yet."
    }
}

Write-Host "Done! Run 'Get-NetFirewallRule -Direction Inbound | Where-Object { $_.LocalPort -in $Ports }' to see the rules."