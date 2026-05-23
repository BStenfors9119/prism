param (
    [Parameter(Mandatory=$true)][string]$ServerIP,
    [Parameter(Mandatory=$true)][string]$ServerPort,
    [Parameter(Mandatory=$true)][string]$VideoInput,
    [string]$QRCode = $null,
    [string]$Manual = "false",
    [string]$ZmqPort = $null,
    [string]$MediaType = "0",
    [string]$AlsaDevice = "default"
)

# ================== CLEAN & NORMALIZE VIDEO INPUT ==================
$VideoInput = $VideoInput.Trim('"', "'")
if ($VideoInput -notmatch '^video=') {
    $VideoInput = "video=$VideoInput"
}
Write-Host "Final VideoInput being used: '$VideoInput'"

# ================== SETTINGS ==================
$LogLevel = "quiet"
$FFMPEG = "ffmpeg.exe"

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
    $DrawtextFilePath = "C\\:/Program Files/TSR Prism/_data/ads/ad_pipe_$ServerPort.txt"
#    $DrawtextFilePath = "C:\Program Files\TSR Prism\_data\ads\ad_pipe_$ServerPort.txt"

    if (-not (Test-Path $DrawtextFilePath)) {
        New-Item -Path $DrawtextFilePath -ItemType File -Force | Out-Null
        "TSR Prism" | Out-File -FilePath $DrawtextFilePath -Encoding ascii -Append
        Write-Host "Created default ticker pipe: $DrawtextFilePath"
    }

#    $FilterComplex = @"
#[0:v]format=rgb24,scale=w='if(lt(mod(t\,${FadeInOutDelay})\,5),1920-${RightPanelWidth}*((mod(t\,${FadeInOutDelay}))/5),if(lt(mod(t\,${FadeInOutDelay})\,${VisibleTime}),1920-${RightPanelWidth},if(lt(mod(t\,${FadeInOutDelay})\,${VisibleTime}),(1920-${RightPanelWidth})+${RightPanelWidth}*(((mod(t\,${FadeInOutDelay}))-${VisibleTime})/5),1920)))':h='if(lt(mod(t\,${FadeInOutDelay})\,5),1080-${BottomPanelHeight}*((mod(t\,${FadeInOutDelay}))/5),if(lt(mod(t\,${FadeInOutDelay})\,${VisibleTime}),1080-${BottomPanelHeight},if(lt(mod(t\,${FadeInOutDelay})\,${VisibleTime}),(1080-${BottomPanelHeight})+${BottomPanelHeight}*(((mod(t\,${FadeInOutDelay}))-${VisibleTime})/5),1080)))':eval=frame,pad=1920:1080:color=0x000000[v_shrunk];
#color=c=black@1:s=${RightPanelWidth}x1080:r=15,format=rgba[border_right];
#color=c=black@1:s=1920x${BottomPanelHeight}:r=15,format=rgba[border_bottom];
#[1:v]scale=${RightPanelScaleWidth}:${RightPanelScaleHeight}:force_original_aspect_ratio=disable[v_qr_scaled];
#[v_shrunk][border_right]overlay=1680:0:shortest=0:enable='lt(mod(t\,${FadeInOutDelay})\,${VisibleTime})'[v_with_right];
#[v_with_right][v_qr_scaled]overlay=1680+(${RightPanelWidth}-w)/2:0:shortest=0:enable='lt(mod(t\,${FadeInOutDelay})\,${VisibleTime})'[v_with_right_image];
#[v_with_right_image][border_bottom]overlay=0:(1080-${BottomPanelHeight}):shortest=0:enable='lt(mod(t\,${FadeInOutDelay})\,${VisibleTime})'[v_with_borders];
#[v_with_borders]drawtext=textfile=${DrawtextFilePath}:fontfile=C\\:/Windows/Fonts/arial.ttf:fontcolor=white:fontsize=${PanelTextSize}:y=(h-line_h)+${PanelTextHeight}:x='w-mod((mod(t\,${FadeInOutDelay}))*75\,w+tw)':reload=5:enable='lt(mod(t\,${FadeInOutDelay})\,${VisibleTime})'[v_with_ticker];
#[v_with_ticker]zmq=bind_address=tcp\\://127.0.0.1\\:${ZmqPort}[inputs];
#[2:a]aresample=async=1:first_pts=0[aout]
#"@

    $FilterComplex = "[0:v]scale=1920:1080[vout]"

    Write-Host "Starting FFmpeg streaming..."

    & $FFMPEG -loglevel $LogLevel `
        -re -y `
        -rtbufsize 200M `
        -f dshow -thread_queue_size 4096 `
        -video_size 1920x1080 `
        -use_wallclock_as_timestamps 1 `
        -i $VideoInput `
        -thread_queue_size 2048 `
        -i $WriteQRCodePath `
        -f dshow -thread_queue_size 4096 -sample_rate 48000 `
        -use_wallclock_as_timestamps 1 `
        -i $AudioInput `
        -filter_complex $FilterComplex `
        -map "[vout]" `
        -map 2:a:0? `
        -c:v libx264 -crf 25 `
        -b:v 3400k -maxrate 4500k -bufsize 16M -g 90 -bf 0 -threads 0 `
        -preset ultrafast `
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