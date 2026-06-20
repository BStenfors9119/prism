<#
.SYNOPSIS
    Emit current machine vitals as a single compact JSON object on stdout.

.DESCRIPTION
    Consumed by the Rust vitals collector (src/vitals/mod.rs), which stamps the
    timestamp and appends the reading to the rolling _data/vitals.json ring.
    Every probe is best-effort: anything that fails comes back as null (or an
    empty object) rather than aborting the whole reading.

    Temperatures, fan speeds, GPU load and CPU package power all come from
    LibreHardwareMonitor's web server (http://localhost:8085, install it and
    enable "Run web server"). We walk the whole sensor tree once and bucket each
    leaf by the unit in its Value string, so the set of temps/fans adapts to
    whatever this board exposes without hardcoding labels. CPU temperature falls
    back to the ACPI thermal zone if LHM isn't running.

    NOTE: keep this file ASCII-only and BOM'd. Windows PowerShell 5.1 (the host
    that runs it) misparses BOM-less .ps1 with non-ASCII bytes as CP1252, so the
    degree sign is matched via the trailing 'C' rather than embedded literally.
#>
$ErrorActionPreference = 'SilentlyContinue'

# CPU load (% average across logical processors)
$cpu = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average

# Memory (MB)
$os = Get-CimInstance Win32_OperatingSystem
$memTotalMb = [math]::Round($os.TotalVisibleMemorySize / 1024)
$memFreeMb  = [math]::Round($os.FreePhysicalMemory / 1024)
$memUsedMb  = $memTotalMb - $memFreeMb

# System drive free / total (GB)
$drive = Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':'))
$diskFreeGb  = [math]::Round($drive.Free / 1GB, 1)
$diskTotalGb = [math]::Round(($drive.Free + $drive.Used) / 1GB, 1)

# Running ffmpeg processes (more than the active beam count means orphans)
$ffmpeg = @(Get-Process ffmpeg -ErrorAction SilentlyContinue).Count

# Uptime (seconds since last boot)
$uptime = [int]((Get-Date) - $os.LastBootUpTime).TotalSeconds

# ---- LibreHardwareMonitor sensor sweep ----
# Buckets, filled by walking the LHM /data.json tree. Keyed by sensor label so
# the dashboard gets every temp/fan the board reports. On a label collision
# (e.g. two identical GPUs) we keep the hotter/faster reading.
$temps    = [ordered]@{}   # label -> Celsius
$fans     = [ordered]@{}   # label -> RPM
$gpuLoad  = $null          # max load % on a "GPU Core" sensor
$cpuPower = $null          # "CPU Package" power in watts

# Physically-plausible bands. LHM can emit transient garbage samples when its MSR
# reads collide with another sensor tool (seen on this i9-14900K: phantom 125C
# spikes and sub-ambient 6.6C dips, while HWiNFO read a sane 65C). Drop anything
# outside the band so a bad sample never poisons the panel's peak/thresholds.
$TEMP_SANE_MIN = 5     # any silicon temp sensor, lower bound (below this = bogus)
$TEMP_SANE_MAX = 115   # any silicon temp sensor, upper bound
$CPU_TEMP_MIN  = 20    # CPU package: below ambient is impossible while running
$CPU_TEMP_MAX  = 102   # CPU package: above TjMax (100C) + trip margin = bogus

function Read-LhmNumber($raw) {
    if ($raw -match '(-?[0-9]+(\.[0-9]+)?)') { return [double]$matches[1] }
    return $null
}

function Walk-Lhm($node) {
    $label = [string]$node.Text
    $val   = [string]$node.Value
    if ($label -and $val) {
        $num = Read-LhmNumber $val
        if ($null -ne $num) {
            # Units (case-sensitive): "<n> C" temp, "<n> RPM" fan, "<n> %" load,
            # "<n> W" power. Only the temperature unit ends in 'C'.
            if ($val -cmatch 'C\s*$') {
                if ($num -ge $TEMP_SANE_MIN -and $num -le $TEMP_SANE_MAX -and (-not $temps.Contains($label) -or $num -gt $temps[$label])) { $temps[$label] = $num }
            }
            elseif ($val -match 'RPM') {
                if (-not $fans.Contains($label) -or $num -gt $fans[$label]) { $fans[$label] = $num }
            }
            elseif ($val -match '%' -and $label -match 'GPU Core') {
                if ($null -eq $script:gpuLoad -or $num -gt $script:gpuLoad) { $script:gpuLoad = $num }
            }
            elseif ($val -cmatch 'W\s*$' -and $label -match 'CPU Package') {
                if ($null -eq $script:cpuPower) { $script:cpuPower = $num }
            }
        }
    }
    foreach ($child in $node.Children) { Walk-Lhm $child }
}

try {
    $lhm = Invoke-RestMethod -Uri 'http://localhost:8085/data.json' -TimeoutSec 2
    Walk-Lhm $lhm
} catch { }

# CPU temp headline: LHM "CPU Package" if present, else ACPI thermal zone.
$temp = $null
if ($temps.Contains('CPU Package')) {
    $cpuPkg = $temps['CPU Package']
    if ($cpuPkg -ge $CPU_TEMP_MIN -and $cpuPkg -le $CPU_TEMP_MAX) { $temp = $cpuPkg }
}
if ($null -eq $temp) {
    try {
        $tz = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($tz) {
            $acpi = [math]::Round((($tz.CurrentTemperature / 10) - 273.15), 1)
            if ($acpi -ge $CPU_TEMP_MIN -and $acpi -le $CPU_TEMP_MAX) { $temp = $acpi }
        }
    } catch { }
}

$obj = [ordered]@{
    cpu_temp_c    = $temp
    cpu_load_pct  = $cpu
    cpu_power_w   = $cpuPower
    gpu_load_pct  = $gpuLoad
    mem_used_mb   = $memUsedMb
    mem_total_mb  = $memTotalMb
    disk_free_gb  = $diskFreeGb
    disk_total_gb = $diskTotalGb
    ffmpeg_count  = $ffmpeg
    uptime_secs   = $uptime
    temps         = $temps
    fans          = $fans
}
$obj | ConvertTo-Json -Compress -Depth 5
