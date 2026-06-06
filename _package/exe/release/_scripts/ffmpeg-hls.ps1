<#
.SYNOPSIS
    Remux the live RTMP beam into browser-playable HLS (Windows port of
    ffmpeg-hls.sh).

.DESCRIPTION
    The streamer already pushes H.264 + AAC to <rtmp>/live/beam, so this is a
    pure remux (`-c copy`, no re-encode) into a short rolling HLS playlist that
    the PWA's <video>/hls.js preview consumes. Independent of the WebSocket
    muxer. Restores the HLS output lost when beam-manager moved off xiu to
    rtmp-rs for Windows portability.

    INPUT: the core passes the RTMP URL and the output dir via the env vars
    TSR_HLS_RTMP / TSR_HLS_OUTDIR. Env vars are used because the output dir
    (e.g. "C:\Program Files\TSR Prism\_data\hls\Flipster") contains spaces, and
    PowerShell's `-File` mangles space-containing positional arguments. A
    positional fallback (re-joining any split fragments) is kept so the script
    still works when run by hand.

    Everything is logged to <OutDir>\ffmpeg-hls.log — read that to see why a run
    failed (ffmpeg not on PATH, RTMP not up yet, permissions, etc.).
#>

param (
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest
)

# Prefer env vars (space-safe). Fall back to positional args, re-joining any
# fragments the -File space-split produced: arg 0 is the RTMP url (no spaces),
# everything after it is the output path.
$RtmpServer = $env:TSR_HLS_RTMP
$OutDir     = $env:TSR_HLS_OUTDIR
if (-not $RtmpServer -and $Rest.Count -ge 1) { $RtmpServer = $Rest[0] }
if (-not $OutDir     -and $Rest.Count -ge 2) { $OutDir = ($Rest[1..($Rest.Count - 1)] -join ' ') }

if (-not $RtmpServer -or -not $OutDir) {
    Write-Error "usage: ffmpeg-hls.ps1 <rtmpServer> <outDir>  (or set TSR_HLS_RTMP / TSR_HLS_OUTDIR)"
    exit 1
}

# Defensive: a beam name with a trailing space (e.g. "Flipster ") yields a dir
# Win32 creates as "Flipster" but .NET/ffmpeg try to open as "Flipster " →
# DirectoryNotFoundException. Core sanitizes the name too (BeamServer::fs_name),
# but trim here so an already-deployed core still works with an updated script.
$OutDir = $OutDir.TrimEnd(' ', '\')

$FFMPEG   = "ffmpeg.exe"   # from PATH; set to a full path if the service PATH lacks it
$HlsDir   = Join-Path $OutDir "live\beam"
$Playlist = Join-Path $HlsDir "index.m3u8"
$Segments = Join-Path $HlsDir "seg%05d.ts"
$Log      = Join-Path $OutDir "ffmpeg-hls.log"

New-Item -ItemType Directory -Force -Path $HlsDir | Out-Null

function Write-Log($msg) {
    "[{0}] {1}" -f (Get-Date -Format o), $msg | Out-File -FilePath $Log -Append -Encoding utf8
}

Write-Log "ffmpeg-hls start: in=$RtmpServer/live/test out=$Playlist ffmpeg=$FFMPEG"

# Pull /live/test — the proven key the working WS muxer consumes. Output path
# stays /live/beam so the PWA URL is unchanged. Args are splatted (not
# backtick-continued) so nothing can be re-split/dropped. If the preview is
# audio-only / black, add "-bsf:v","h264_mp4toannexb" before "-f","hls".
$ffArgs = @(
    "-loglevel","warning",
    "-nostdin",
    "-rw_timeout","5000000",
    "-i","$RtmpServer/live/test",
    "-c","copy",
    "-f","hls",
    "-hls_time","2",
    "-hls_list_size","6",
    "-hls_flags","delete_segments+append_list+omit_endlist",
    "-hls_segment_type","mpegts",
    "-hls_segment_filename",$Segments,
    $Playlist
)

Write-Log ("running: {0} {1}" -f $FFMPEG, ($ffArgs -join ' '))

try {
    & $FFMPEG @ffArgs *>> $Log
} catch {
    Write-Log "EXCEPTION: $_"
}

Write-Log "ffmpeg-hls exited (exit code $LASTEXITCODE)"
