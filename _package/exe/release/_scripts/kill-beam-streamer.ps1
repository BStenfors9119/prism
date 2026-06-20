<#
.SYNOPSIS
    Kill the ffmpeg streamer/muxer processes for a single beam (by RTMP port).

.DESCRIPTION
    A beam's streamer publishes to rtmp://<ip>:<port>/live/test and its muxer
    reads rtmp://<ip>:<port>/live/beam, so every ffmpeg.exe that belongs to one
    beam carries ":<port>/live" in its command line. Restarting a single beam
    has to kill exactly those before re-forming, otherwise the old streamer
    keeps publishing and you get two encoders fighting over the same RTMP app.

    Scoped by port so it never touches other beams or the core service.
#>
param(
    [Parameter(Mandatory = $true)][string]$RtmpPort
)

Get-CimInstance Win32_Process -Filter "Name='ffmpeg.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -match ":$RtmpPort/live" } |
    ForEach-Object {
        Write-Host "Killing ffmpeg PID $($_.ProcessId) for beam port $RtmpPort"
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
