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
#   -r 18        : MOTION-SMOOTHNESS TEST (12 -> 15 -> 18). The Pis play via
#                  cvlc = SOFTWARE decode and can't sustain 1080p30; 12fps was
#                  the safe cap, but low fps is the main cause of "fast motion
#                  looks blurry" (a ball/pan jumps far between frames). 15 ran
#                  clean on a Zero 2 W; 18 is the next step. ~18-20 is roughly
#                  the 720p software-decode ceiling for the quad-core Zero 2 W —
#                  past that needs HARDWARE decode (beam_config.extra_args,
#                  --avcodec-hw). Validate: restart a beam, watch cvlc CPU and a
#                  fast play for stutter/dropped frames (drop_late_frames=true
#                  drops rather than lags). If it stutters, drop back to 15. Any
#                  single-core Zero W will not handle 18 — keep those at 12-15.
#   -g 30 -bf 3 -refs 3 : 2.5s GOP at 12fps; 3 B-frames + 3 ref frames free up
#                  bits for fast motion (was bf 1). Tiny extra latency, fine for
#                  a bar TV. x264-params rc-lookahead=30:aq-mode=3 lets the rate
#                  control see a full GOP ahead and biases bits toward the
#                  high-motion, high-variance regions that were blocking up.
#   bwdif        : deinterlace (Magewell HDMI capture of broadcast is often
#                  1080i). bwdif replaces yadif — markedly better on fast motion
#                  (yadif left comb/smear on quick action). Same trivial cost.
#   maxrate 8M / bufsize 16M (VBV ~2s): raised from 6M — the 6M cap was still
#   clipping fast-motion peaks at crf 20 -> visible pixelation/blocking on quick
#   plays. lanczos = sharper downscale. (Costs a little Pi decode + LAN bw across
#   the fan-out; back off toward 6M if a weak receiver starts dropping frames.)
#   preset slow: much better motion estimation than faster -> sharper fast action
#   at the same bitrate. Trivial for the i9 at 720p12 (huge headroom here).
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
    -maxrate 8M -bufsize 16M `
    -preset slow -g 30 -bf 3 -refs 3 `
    -x264-params "rc-lookahead=30:aq-mode=3" `
    -c:a aac -b:a 32k -ar 16000 -ac 1 `
    -r 18 `
    -vf "bwdif=1,scale=1280:720:flags=lanczos" `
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