<#
.SYNOPSIS
    FFmpeg muxer script that pulls from an RTMP server, applies processing, and outputs to stdout (pipe:1).

.PARAMETER RtmpServer
    The RTMP server URL (e.g., rtmp://10.24.3.7:2220/live/beam)

.EXAMPLE
    .\ffmpeg-muxer.ps1 "rtmp://10.24.3.7:2220/live/beam" | ffplay -f mpegts -i pipe:0
#>

param (
    [Parameter(Mandatory=$true)][string]$RtmpServer
)

# Logging level (change to "debug" for troubleshooting)
$LogLevel = "quiet"

# You can make this dynamic later if needed
# if ($RtmpServer -match "2213") { $LogLevel = "debug" }

# Path to FFmpeg (adjust if not in PATH)
$FFMPEG = "ffmpeg.exe"  # or "C:\Program Files\FFmpeg\bin\ffmpeg.exe"

Write-Host "Starting FFmpeg muxer for RTMP: $RtmpServer"

& $FFMPEG -loglevel $LogLevel `
    -nostdin `
    -rtbufsize 500M `
    -i "$RtmpServer/live/test" `
    -map 0:v:0 -map 0:a:0 `
    -c:v libx264 -crf 25 `
    -b:v 3400k -maxrate 4500k -bufsize 16M `
    -preset veryfast `
    -g 90 -bf 0 -threads 0 `
    -c:a aac -b:a 64k -ar 22050 `
    -r 30 `
    -vf "scale=1920:1080" `
    -max_delay 600000 `
    -f mpegts `
    pipe:1

#try {
#    & $FFMPEG -loglevel $LogLevel `
#        -nostdin `
#        -rtbufsize 500M `
#        -i "$RtmpServer/live/test" `
#        -map 0:v:0 -map 0:a:0 `
#        -c:v libx264 -crf 27 `
#        -b:v 3M -maxrate 5M -bufsize 10M `
#        -preset ultrafast -g 90 -bf 1 `
#        -c:a aac -b:a 64k -ar 22050 `
#        -vf "yadif=1,scale=1920:1080" `
#        -f mpegts `
#        pipe:1

#}
#catch {
#    Write-Error "FFmpeg failed: $_"
#    exit 1
#}
#
#Write-Host "FFmpeg muxer completed."