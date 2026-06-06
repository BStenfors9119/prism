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
# "warning" surfaces drop/stall messages that "quiet" hides — keep it while
# the stream is misbehaving.
$LogLevel = "warning"

# You can make this dynamic later if needed
# if ($RtmpServer -match "2213") { $LogLevel = "debug" }

# Pin the bundled ffmpeg; bare "ffmpeg.exe" resolves through the service's
# PATH and can silently pick up an older system build.
$FFMPEG = "C:\Program Files\TSR Prism\ffmpeg\bin\ffmpeg.exe"
if (-not (Test-Path $FFMPEG)) { $FFMPEG = "ffmpeg.exe" }

Write-Host "Starting FFmpeg muxer for RTMP: $RtmpServer"

# NOTE: This is a faithful port of the known-good Linux muxer (ffmpeg-muxer.sh)
# that drove up to 9 in-sync receivers, with only the VAAPI hwaccel removed (the
# 14900K decodes 1080p H.264 in software trivially). The key restored settings:
#   -r 12        : Pi Zero W / Zero 2 W play via cvlc = SOFTWARE decode. They
#                  cannot sustain 1080p30; 12fps is what kept them smooth before.
#                  This is the single most important value here.
#   -g 30 -bf 1  : 2.5s GOP at 12fps instead of a 3s GOP of 90 frames.
#   yadif        : deinterlace (Magewell HDMI capture of broadcast is often 1080i).
#   maxrate 6M / bufsize 12M (VBV ~2s): the old 4M cap starved fast motion at
#   crf 20 -> visible pixelation when players run. lanczos = sharper downscale.
#   preset faster: better quality/bit than veryfast; trivial for the i9 at 720p12.
#
# A/V SYNC: this stage is deliberately NEUTRAL. The old `setpts=PTS+0.25/TB`
# here delayed VIDEO by 250ms — with an audio-leads-video skew that made the
# lead WORSE, and it silently cancelled out compensation applied upstream
# (adelay=300 in the streamer netted only ~50ms of real correction). All A/V
# offset tuning lives in ONE place: $AudioOffsetMs (adelay) in
# ffmpeg-streamer-with-ad-space.ps1.
#
# AUDIO: 32k/16kHz/mono is deliberate — this is announcer + crowd noise on a
# bar TV, not music. Mono is the part that matters on the Pi: it halves
# decode, the 16k→48k HDMI resample, and ALSA output work. (The HLS path gets
# its audio elsewhere; this only affects the beam/WS receivers.)
#
# VIDEO 1280x720 (current default): at the fixed -maxrate 4M cap, 720p gets
# ~2.25x more bits per pixel than 1080p (fewer motion artifacts; the TV
# upscales), and it halves Pi decode CPU/heat (1080p ran cvlc at 135-145%
# with a sticky freq-cap bit). Bryan A/B'd and 720p looked surprisingly good.
# Flip to scale=1920:1080 if an at-the-TV comparison ever favors it.
& $FFMPEG -loglevel $LogLevel `
    -nostdin `
    -rtbufsize 200M `
    -i "$RtmpServer/live/test" `
    -map 0:v:0 -map 0:a:0 `
    -c:v libx264 -crf 20 `
    -maxrate 6M -bufsize 12M `
    -preset faster -g 30 -bf 1 `
    -c:a aac -b:a 32k -ar 16000 -ac 1 `
    -r 12 `
    -vf "yadif=1,scale=1280:720:flags=lanczos" `
    -max_delay 300000 `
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