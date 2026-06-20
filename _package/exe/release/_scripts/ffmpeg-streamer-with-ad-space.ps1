param (
    [Parameter(Mandatory=$true)][string]$ServerIP,
    [Parameter(Mandatory=$true)][string]$ServerPort,
    [Parameter(Mandatory=$true)][string]$VideoInput,
    [string]$QRCode = $null,
    [string]$Manual = "false",
    [string]$ZmqPort = $null,
    [string]$MediaType = "0",
    [string]$AlsaDevice = "default",
    # Which ad-space elements to render: "both" | "qr" | "ticker" | "none"
    [string]$AdPanels = "both"
)

# ================== CLEAN & NORMALIZE VIDEO INPUT ==================
$VideoInput = $VideoInput.Trim('"', "'")
if ($VideoInput -notmatch '^video=') {
    $VideoInput = "video=$VideoInput"
}
Write-Host "Final VideoInput being used: '$VideoInput'"

# ================== SETTINGS ==================
# "warning" surfaces the failures that matter for chop debugging (real-time
# buffer too full / frame dropped, aresample compensation, rtmp stalls) at
# negligible volume. "quiet" hides all of them — don't ship quiet while the
# stream is misbehaving.
$LogLevel = "warning"
# Pin the bundled ffmpeg (8.0.1, built with freetype/harfbuzz for drawtext).
# A bare "ffmpeg.exe" resolves through the service's PATH and can silently
# pick up an older system build. Fall back to PATH only if the bundle is gone.
$FFMPEG = "C:\Program Files\TSR Prism\ffmpeg\bin\ffmpeg.exe"
if (-not (Test-Path $FFMPEG)) { $FFMPEG = "ffmpeg.exe" }

# A/V sync compensation for the live capture path (milliseconds, applied as an
# adelay audio filter). The Magewell video pipeline has latency the audio path
# doesn't, so audio plays ahead by a constant offset; this delays the audio
# samples to match. Tune by ear: raise if audio still leads, lower if it
# trails. (adelay only delays — if audio ever TRAILS video at 0, the offset
# has to move to the video side instead.)
$AudioOffsetMs = "300"

# ================== CREATE AUDIO DEVICE NAME ==================
# Automatically convert video device name to audio device name
$AudioInput = $VideoInput -replace '^video=Video ', 'audio=Audio '

# ================== MAIN LOGIC ==================
Write-Host "TSR PRISM: Streaming to rtmp://$ServerIP`:$ServerPort"

if ($Manual -eq "true") {
    $ServerIP = "10.24.3.24"
    $ServerPort = "1063"
    $VideoInput = "/dev/video0"
}

if ($MediaType -eq "1") {
    # Hardcoded mjpeg for Magewell Pro Capture Quad HDMI
    Write-Host "Using hardcoded mjpeg format for Magewell Pro Capture"

    $WriteQRCodePath = "C:\Program Files\TSR Prism\_data\uploads\$QRCode"

    Write-Host "Starting media stick streaming with QR code overlay..."

    # Define all variables clearly first
    $RightPanelScaleWidth = 240
    $RightPanelScaleHeight = 955
    $BottomPanelHeight = 125
    $RightPanelWidth = 240
    $PanelTextSize = 75
    $PanelTextHeight = 0
    $PanelBgColor = "black"
    $FadeInOutDelay = 900
    $VisibleTime = 125
    # Real Windows path — used by Test-Path / New-Item / Out-File below.
    # The drawtext filter needs the FFmpeg-escaped form instead (escaped colon,
    # forward slashes) — that's $DrawtextFilterPath. Don't feed the escaped
    # form to New-Item — PowerShell reads "C\" as the drive and fails with
    # "Cannot find drive".
    $DrawtextFilePath   = "C:\Program Files\TSR Prism\_data\ads\ad_pipe_$ServerPort.txt"
    $DrawtextFilterPath = "C\:/Program Files/TSR Prism/_data/ads/ad_pipe_$ServerPort.txt"

    # Seed default ticker text when the file is missing OR blank. (Blank
    # happens in practice: prism's ticker-update handler truncates the file
    # with File::create, so an existing-but-empty file is the common state —
    # and drawtext scrolling an empty string looks like "ticker broken".)
    #
    # CRITICAL — LF line endings only: ffmpeg 8's drawtext (harfbuzz text
    # shaping) renders NOTHING — no error, just a blank ticker — if the
    # textfile contains \r (CRLF). Never write this file with Set-Content
    # (it appends CRLF); use WriteAllText. Newlines are collapsed to spaces
    # because a scrolling ticker is one line (multi-line text would render
    # only the first line; the rest lands below the frame).
    $DrawtextDir = Split-Path $DrawtextFilePath
    if (-not (Test-Path $DrawtextDir)) {
        New-Item -Path $DrawtextDir -ItemType Directory -Force | Out-Null
    }
    $TickerText = ""
    if (Test-Path $DrawtextFilePath) {
        $TickerText = Get-Content $DrawtextFilePath -Raw -ErrorAction SilentlyContinue
    }
    if ([string]::IsNullOrWhiteSpace($TickerText)) {
        [IO.File]::WriteAllText($DrawtextFilePath, "TSR Prism")
        Write-Host "Seeded default ticker text in: $DrawtextFilePath"
    } elseif ($TickerText -match "[`r`n]") {
        $Normalized = (($TickerText -replace "`r", "") -replace "`n", "  ").Trim()
        [IO.File]::WriteAllText($DrawtextFilePath, $Normalized)
        Write-Host "Normalized ticker text line endings in: $DrawtextFilePath"
    }

    # ---- Ad-space filtergraph -------------------------------------------
    # Rebuilt from the original Linux graph with fixes:
    #  - audio leg moved [2:a] -> [0:a] (audio now rides the combined dshow
    #    input) and carries the aresample+adelay chain (a filter_complex
    #    stream can't also take -filter:a)
    #  - drawtext textfile/fontfile use quoted FFmpeg-escaped paths
    #  - final format=yuv420p so libx264 doesn't encode 4:4:4 from the rgb24
    #    working space (Pi cvlc decodes 4:2:0 much cheaper)
    #  - zmq stage only included when a ZmqPort was passed
    # $AdPanels picks the elements: both | qr | ticker | none.
    $RightPanelOn = @("both", "qr") -contains $AdPanels
    $TickerOn     = @("both", "ticker") -contains $AdPanels

    $RightW  = if ($RightPanelOn) { $RightPanelWidth } else { 0 }
    $BottomH = if ($TickerOn) { $BottomPanelHeight } else { 0 }
    $ShrunkW = 1920 - $RightW
    $ShrunkH = 1080 - $BottomH

    # tm = seconds into the current ad cycle; Show = panels-visible window.
    # Slide IN over 5s, hold until VisibleTime, then snap OUT instantly.
    # The animate-out is deliberately gone (this matches the original Linux
    # graph, whose animate-out branch was dead code): a 5s slide-out was
    # tried and looked worse — the per-frame odd-dimension rescale flashed
    # green on the way out and the slow re-enlarge read as lag, not polish.
    # The hard cut keeps the scale, overlays, and drawtext enable all
    # toggling on the exact same Show edge.
    $tm   = "mod(t\,${FadeInOutDelay})"
    $Show = "lt(${tm}\,${VisibleTime})"
    $WExpr = "if(lt(${tm}\,5),1920-${RightW}*(${tm}/5),if(${Show},${ShrunkW},1920))"
    $HExpr = "if(lt(${tm}\,5),1080-${BottomH}*(${tm}/5),if(${Show},${ShrunkH},1080))"

    # rgb24 working space avoids 4:2:0 subsampling errors at the shrunk
    # dimensions; pad keeps the encoder at a constant 1920x1080.
    $stages = @("[0:v]format=rgb24,scale=w='${WExpr}':h='${HExpr}':eval=frame,pad=1920:1080:color=0x000000[v_base]")
    $last = "v_base"

    if ($RightPanelOn) {
        # [1:v] is NOT a bare QR code — it's the pre-composed 240x955 right
        # panel (logo at top + QR at bottom, built by generate-right-panel.ps1).
        # Scale it to the full panel size like the original Linux graph; layout
        # WITHIN the panel belongs to generate-right-panel.ps1, not here.
        # (An earlier rev shrank [1:v] into a 180x180 box assuming it was a
        # square QR — that rendered the whole panel at ~45px wide. Do not
        # reintroduce a QrSize box here.)
        $stages += "color=c=${PanelBgColor}@1:s=${RightW}x1080:r=15,format=rgba[border_right]"
        $stages += "[1:v]scale=${RightPanelScaleWidth}:${RightPanelScaleHeight}:force_original_aspect_ratio=disable[v_panel]"
        $stages += "[${last}][border_right]overlay=${ShrunkW}:0:shortest=0:enable='${Show}'[v_right]"
        $stages += "[v_right][v_panel]overlay=${ShrunkW}+(${RightW}-w)/2:0:shortest=0:enable='${Show}'[v_panel_done]"
        $last = "v_panel_done"
    }
    if ($TickerOn) {
        $stages += "color=c=${PanelBgColor}@1:s=1920x${BottomH}:r=15,format=rgba[border_bottom]"
        $stages += "[${last}][border_bottom]overlay=0:${ShrunkH}:shortest=0:enable='${Show}'[v_bottom]"
        $stages += "[v_bottom]drawtext=textfile='${DrawtextFilterPath}':fontfile='C\:/Windows/Fonts/arial.ttf':fontcolor=white:fontsize=${PanelTextSize}:y=(h-line_h)+${PanelTextHeight}:x='w-mod(${tm}*75\,w+tw)':reload=5:enable='${Show}'[v_ticker]"
        $last = "v_ticker"
    }
    if ($ZmqPort) {
        $stages += "[${last}]zmq=bind_address='tcp\://127.0.0.1\:${ZmqPort}'[v_zmq]"
        $last = "v_zmq"
    }
    $stages += "[${last}]format=yuv420p[vout]"
    # Audio: gap repair (see AUDIO CHOP FIX comment below) + A/V offset.
    $stages += "[0:a]aresample=async=1000,adelay=${AudioOffsetMs}:all=1[aout]"

    $FilterComplex = ($stages -join ";")
    Write-Host "AdPanels=$AdPanels filter_complex:`n$FilterComplex"

    Write-Host "Starting FFmpeg streaming..."

    # A/V sync: audio leads video by a constant offset (the Magewell video
    # pipeline has latency the audio path doesn't). adelay pushes the audio
    # samples later WITHOUT touching any timestamps — earlier attempts with
    # -itsoffset shifted the audio PTS and made the downstream
    # rtmp→muxer→receiver chain slow/choppy.
    #
    # NO -re HERE: -re throttles input reads to "native rate" and is for FILE
    # inputs only (the file/image branches below keep it). On a live dshow
    # device it makes ffmpeg read slightly slower than the Magewell produces,
    # so the rtbuf fills to 100% and frames drop in bursts every couple of
    # seconds ("real-time buffer too full ... frame dropped!") — that was the
    # source chop that no downstream tuning could fix.
    #
    # AUDIO CHOP FIX (rev 2): dshow audio with -use_wallclock_as_timestamps gets
    # jittery PTS with micro-gaps; without repair the player stutters (~1
    # blip/sec, "broken record"). aresample async pads/trims samples to keep the
    # stream gapless, BEFORE adelay applies the fixed offset.
    #   - async=1000: continuous compensation up to 1000 samples/sec (~2% @48k).
    #     (async=1 is a special case that only corrects the START — useless for
    #     ongoing jitter.)
    #   - NO first_pts=0: rev 1 had it and it made video choppy too — if the
    #     wallclock PTS reach the filtergraph un-normalized, aresample tries to
    #     backfill from 0, stalling audio and blocking the FLV interleave (which
    #     stalls video with it).
    # SINGLE dshow input for video+audio (was two separate -i's): separate
    # inputs mean two independent DirectShow graphs with two clocks, and that
    # is the classic cause of audio sample gaps that survive every downstream
    # fix (the "hiccups" were audible even in buffered HLS playback, i.e.
    # baked into the encode). One combined input = one graph, one clock.
    # -audio_buffer_size 80: dshow's default audio buffering is ~500ms chunks;
    # 80ms keeps audio delivery smooth and timestamps honest.
    # GENERATION LOSS: this is the FIRST of two encodes — the muxer re-encodes
    # this stream per-receiver (720p12). Anything this pass throws away (blocking
    # on a fast play) gets baked in and then amplified by the second encode. So
    # keep this pass near visually-lossless: crf 18 (was 22) + 12M ceiling (was
    # 8M) gives the muxer a clean source. The RTMP hop is loopback, so the extra
    # bitrate is free local bandwidth, not network. bf 3 (was 0) adds a few frames
    # of reorder latency — fine for a bar TV — and the better compression frees
    # bits for motion. preset stays `faster`: this pass also runs the heavy
    # ad-overlay filtergraph in realtime, so don't go slower without watching the
    # warning log for "real-time buffer too full ... frame dropped!" (try `medium`
    # only if it stays clean).
    # NOTE: keep comments OUT of the backtick-continued command below — a comment
    # between `-continued lines breaks the continuation and ffmpeg gets a truncated
    # arg list (unconnected [vout], "-c: not recognized").
    & $FFMPEG -loglevel $LogLevel `
        -y `
        -rtbufsize 200M `
        -f dshow -thread_queue_size 4096 `
        -video_size 1920x1080 `
        -sample_rate 48000 -audio_buffer_size 80 `
        -use_wallclock_as_timestamps 1 `
        -i "${VideoInput}:${AudioInput}" `
        -thread_queue_size 2048 `
        -i $WriteQRCodePath `
        -filter_complex $FilterComplex `
        -map "[vout]" `
        -map "[aout]" `
        -c:v libx264 -crf 18 `
        -maxrate 12M -bufsize 24M -g 90 -bf 3 -threads 0 `
        -preset faster `
        -c:a aac -b:a 64k -ar 22050 -flags +global_header `
        -r 30 `
        -f flv "rtmp://$ServerIP`:$ServerPort/live/test"

} else {
    # Static image or video loop
    Write-Host "Starting media file streaming process..."

    if ($VideoInput -match "\.png" -or $VideoInput -match "\.jpg") {
        Write-Host "Input is an image file"
        $imageInput = $VideoInput

        if ($VideoInput -match "\.png") {
            Write-Host "Detected PNG input, converting to JPEG..."
            $jpgOutput = $VideoInput -replace '\.png$', '.jpg'
            magick convert $VideoInput -colorspace RGB $jpgOutput
            $imageInput = $jpgOutput
        }

        & $FFMPEG -loglevel quiet `
            -re -y `
            -f image2 `
            -loop 1 `
            -i $imageInput `
            -c:v libx264 -r 30 -s 1280x720 -b:v 3000k -minrate 3000k -maxrate 3000k `
            -bufsize 6000k -g 30 -keyint_min 30 -pix_fmt yuv420p -preset ultrafast -tune stillimage `
            -flvflags no_duration_filesize `
            -f flv "rtmp://$ServerIP`:$ServerPort/live/beam"
    } else {
        & $FFMPEG -loglevel quiet `
            -re -y `
            -stream_loop -1 `
            -i $VideoInput `
            -c:v libx264 -r 30 -s 1280x720 -b:v 3000k -minrate 3000k -maxrate 3000k `
            -bufsize 6000k -g 30 -keyint_min 30 -pix_fmt yuv420p -preset ultrafast `
            -c:a aac -b:a 128k `
            -flvflags no_duration_filesize `
            -f flv "rtmp://$ServerIP`:$ServerPort/live/beam"
    }
}