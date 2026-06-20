<#
.SYNOPSIS
    Checks and opens firewall ports for incoming TCP connections on Windows.

.PARAMETER Ports
    One or more port numbers to check/open (TCP).

.EXAMPLE
    .\Open-FirewallPorts.ps1 9999
    .\Open-FirewallPorts.ps1 1935,8080,7777,4442
#>

param (
    [Parameter(Mandatory=$true, ValueFromRemainingArguments=$true)]
    [ValidateRange(1,65535)]
    [int[]]$Ports
)

# Run as Administrator check
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Error "This script must be run as Administrator."
    exit 1
}

# Default profile to open ports in (change to "Domain", "Private" or "Public")
$Profile = "Public"

foreach ($port in $Ports) {
    Write-Host "Processing port $port (TCP)..."

    # Check if rule already exists
    $existingRule = Get-NetFirewallRule -DisplayName "Allow TCP $port" -Direction Inbound -Action Allow -ErrorAction SilentlyContinue |
            Where-Object { $_.LocalPort -eq $port -and $_.Protocol -eq "TCP" }

    if ($existingRule) {
        Write-Host "Port $port/TCP is already allowed in profile $Profile."
    } else {
        Write-Host "Port $port/TCP not open → creating rule..."
        try {
            New-NetFirewallRule -DisplayName "Allow TCP $port" `
                                -Direction Inbound `
                                -Action Allow `
                                -Protocol TCP `
                                -LocalPort $port `
                                -Profile $Profile `
                                -Enabled True `
                                | Out-Null

            Write-Host "Successfully opened port $port/TCP in profile $Profile."
        } catch {
            Write-Error "Failed to create firewall rule for port $port`: $_"
            continue
        }
    }

    # Optional: Verify if something is listening on the port
    $listener = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
    if ($listener) {
        Write-Host "Port $port is listening (process ID: $($listener.OwningProcess))."
    } else {
        Write-Warning "Port $port is open in firewall but nothing is listening on it yet."
    }
}

Write-Host "All requested ports processed."
exit 0