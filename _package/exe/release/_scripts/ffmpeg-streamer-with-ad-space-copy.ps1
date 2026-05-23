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

# Clean and normalize VideoInput for Magewell cards
$VideoInput = $VideoInput.Trim('"', "'")

if ($VideoInput -notmatch '^video=') {
    $VideoInput = "video=$VideoInput"
}

Write-Host "Final VideoInput being used: '$VideoInput'"

$LogLevel = "quiet"
$RightPanelScaleWidth = 240
$RightPanelScaleHeight = 955
$BottomPanelHeight = 125
$RightPanelWidth = 240
$PanelTextSize = 75
$PanelTextHeight = 0
$PanelBgColor = "black"
$FadeInOutDelay = 900   # 15 minutes (use 30 for testing)
$VisibleTime = 125

if ($Manual -eq "true") {
    $ServerIP = "10.24.3.24"
    $ServerPort = "1063"
    $VideoInput = "/dev/video0"
}

Write-Host "TSR PRISM: Streaming to rtmp://$ServerIP`:$ServerPort"

$FFMPEG = "ffmpeg.exe"  # or full path if needed

# Function to find a valid audio device
function Get-AudioDevice {
    param ([string]$DeviceHint)

    $devices = & $FFMPEG -list_devices true -f dshow -i dummy 2>&1 | Select-String "audio="

    $match = $devices | Where-Object { $_.Line -match $DeviceHint } | Select-Object -First 1
    if ($match) {
        return ($match.Line -split '=')[1].Trim('"')
    }

    if ($devices.Count -gt 0) {
        return ($devices[0].Line -split '=')[1].Trim('"')
    }

    Write-Error "No valid audio device found."
    exit 1
}

function Get-InputFormat {
    param (
        [Parameter(Mandatory=$true)][string]$DeviceName
    )

    Write-Host "Detecting input format for device: '$DeviceName'"

    # Special handling for Magewell Pro Capture cards
    if ($DeviceName -match 'Pro Capture' -or $DeviceName -match '00-\d') {
        Write-Host "✓ Magewell Pro Capture Quad HDMI detected → Using mjpeg"
        return "mjpeg"
    }

    # Fallback: Try normal query for other devices
    Write-Host "Trying standard FFmpeg format query..."
    $output = & $FFMPEG -f dshow -list_options true -i $DeviceName 2>&1

    if ($LASTEXITCODE -eq 0) {
        $raw = $output -join "`n"
        if ($raw -match 'mjpeg') {
            Write-Host "✓ Detected: mjpeg"
            return "mjpeg"
        }
        if ($raw -match 'yuyv422') {
            Write-Host "✓ Detected: yuyv422"
            return "yuyv422"
        }
    }

    # Ultimate fallback
    Write-Warning "Could not detect format. Defaulting to mjpeg (safe for most capture cards)"
    return "mjpeg"
}

if ($MediaType -eq "1") {
    $InputFormat = Get-InputFormat $VideoInput
#    $AudioDevice = Get-AudioDevice $AlsaDevice

    $Pipe = "C\\:/Program Files/TSR Prism/_data/ads/ad_pipe_$ServerPort.txt"
    $QRCodePath = "C\\:/Program Files/TSR Prism/_data/uploads/$QRCode"

    $DrawtextFilePath = "C:/Program Files/TSR Prism/_data/ads/ad_pipe_$ServerPort.txt"
    $WriteQRCodePath = "C:/Program Files/TSR Prism/_data/uploads/$QRCode"

    if (Test-Path $DrawtextFilePath) {
        Write-Host "Pipe exists, removing it..."
        Remove-Item $DrawtextFilePath -Force
    }

    Write-Host "Creating named pipe..."
    New-Item -Path $DrawtextFilePath -ItemType File -Force | Out-Null
    "Starting..." | Out-File -FilePath $DrawtextFilePath -Encoding ascii -Append

    Write-Host "Pipe ready at $DrawtextFilePath"
    "TSR Prism" | Out-File -FilePath $DrawtextFilePath -Encoding ascii -Append

    Write-Host "Adding QR code overlay from $WriteQRCodePath"
    Write-Host "Starting media stick streaming process... on $VideoInput sending to rtmp://$ServerIP`:$ServerPort/live/beam"

    $VAAPI = $false
    $VAAPIArgs = ""

    # Use single quotes for filter_complex to avoid PowerShell variable expansion

    $fontPath = "C\\:/Windows/Fonts/arial.ttf"

#    $FilterComplex = "[0:v]format=rgb24,scale=" + `
#    "w='if(lt(mod(t,$FadeInOutDelay),5),1920-$RightPanelWidth*((mod(t,$FadeInOutDelay))/5)," + `
#    "if(lt(mod(t,$FadeInOutDelay),$VisibleTime),1920-$RightPanelWidth," + `
#    "if(lt(mod(t,$FadeInOutDelay),$VisibleTime),(1920-$RightPanelWidth)+$RightPanelWidth*(((mod(t,$FadeInOutDelay))-$VisibleTime)/5),1920)))'" + `
#    ":h='if(lt(mod(t,$FadeInOutDelay),5),1080-$BottomPanelHeight*((mod(t,$FadeInOutDelay))/5)," + `
#    "if(lt(mod(t,$FadeInOutDelay),$VisibleTime),1080-$BottomPanelHeight," + `
#    "if(lt(mod(t,$FadeInOutDelay),$VisibleTime),(1080-$BottomPanelHeight)+$BottomPanelHeight*(((mod(t,$FadeInOutDelay))-$VisibleTime)/5),1080)))'" + `
#    ":force_original_aspect_ratio=disable:eval=frame,pad=1920:1080:0:0:0x000000[v_shrunk];" + `
#    "color=c=black@1:s=${RightPanelWidth}x1080:r=15,format=rgba[border_right];" + `
#    "color=c=black@1:s=1920x${BottomPanelHeight}:r=15,format=rgba[border_bottom];" + `
#    "[1:v]scale=${RightPanelScaleWidth}:${RightPanelScaleHeight}:force_original_aspect_ratio=disable[v_qr_scaled];" + `
#    "[v_shrunk][border_right]overlay=1680:0:shortest=0:enable='lt(mod(t,$FadeInOutDelay),$VisibleTime)'[v_with_right];" + `
#    "[v_with_right][v_qr_scaled]overlay=1680+($RightPanelWidth-w)/2:0:shortest=0:enable='lt(mod(t,$FadeInOutDelay),$VisibleTime)'[v_with_right_image];" + `
#    "[v_with_right_image][border_bottom]overlay=0:(1080-${BottomPanelHeight}):shortest=0:enable='lt(mod(t,$FadeInOutDelay),$VisibleTime)'[v_with_borders];" + `
#    "[v_with_borders]drawtext=textfile=${Pipe}:fontfile=${fontPath}:fontcolor=white:fontsize=$PanelTextSize:y=(h-line_h)+$PanelTextHeight:x='w-mod((mod(t,$FadeInOutDelay))*75\,w+tw)':reload=5:enable='lt(mod(t,$FadeInOutDelay),$VisibleTime)'[v_with_ticker];" + `
#    "[v_with_ticker]$VAAPIArgs zmq=bind_address='tcp\\\://127.0.0.1\\\:${ZmqPort}'[inputs];" + `
#    "[2:a]aresample=async=1:first_pts=0[aout]"

#    $FilterComplex = "[0:v]scale=1920:1080[v];[v][1:v]overlay=0:0[vout];[vout]zmq=bind_address='tcp\://127.0.0.1\:${ZmqPort}'[inputs]"

    $FilterComplex = "[0:v]scale=1920:1080[v];[v][1:v]overlay=0:0[vout];[vout]zmq=bind_address='tcp\://127.0.0.1\:${ZmqPort}'[outv]"

    Write-Host "Starting FFmpeg streaming..."

    & $FFMPEG -loglevel $LogLevel `
        -re -y `
        -rtbufsize 50M `
        -f dshow `
        -i $VideoInput `
        -thread_queue_size 1024 `
        -i $WriteQRCodePath `
        -filter_complex $FilterComplex `
        -map "[outv]" -an `
        -c:v libx264 -crf 23 `
        -b:v 4M -maxrate 5M -bufsize 16M -g 150 -bf 0 -threads 4 `
        -preset ultrafast `
        -c:a aac -b:a 64k -ar 48000 -flags +global_header `
        -f flv "rtmp://$ServerIP`:$ServerPort/live/beam?key=pr1smB3aming"

} else {
    # Static image/video loop (unchanged)
    Write-Host "Starting media file streaming process... on $VideoInput sending to rtmp://$ServerIP`:$ServerPort/live/beam"

    if ($VideoInput -match "\.png" -or $VideoInput -match "\.jpg") {
        Write-Host "Input is an image file, using image2 format"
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
            -f flv "rtmp\\://$ServerIP`:$ServerPort/live/beam"
    } else {
        & $FFMPEG -loglevel quiet `
            -re -y `
            -stream_loop -1 `
            -i $VideoInput `
            -c:v libx264 -r 30 -s 1280x720 -b:v 3000k -minrate 3000k -maxrate 3000k `
            -bufsize 6000k -g 30 -keyint_min 30 -pix_fmt yuv420p -preset ultrafast `
            -c:a aac -b:a 128k `
            -flvflags no_duration_filesize `
            -f flv "rtmp\\://$ServerIP`:$ServerPort/live/beam"
    }
}