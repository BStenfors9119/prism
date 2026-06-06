param (
    [Parameter(Mandatory=$true)][string]$Logo,          # path to logo image
    [Parameter(Mandatory=$true)][string]$QrCode,        # path to QR code image
    [Parameter(Mandatory=$true)][string]$OutputName,    # output filename (e.g. panel.png)
    [string]$BgColor = "black",
    [string]$QrCodeText = ""
)

$magick = "magick.exe"   # Change to full path if needed

Write-Host "Generating right panel: $OutputName"
Write-Host "Logo     : $Logo"
Write-Host "QR Code  : $QrCode"
Write-Host "Output   : $OutputName"

# Build the command as an array of arguments (safest way in PowerShell)
$argsList = @(
    "convert",
    "-size", "240x955",
    "xc:$BgColor",
    "-gravity", "center",
    # Logo: top of the panel, full panel width (240 — matches
    # RIGHT_PANEL_SCALE_WIDTH in the streamer filter complex; height capped
    # at 477, aspect preserved)
    "(", "$Logo", "-resize", "240x477", ")", "-geometry", "+0-350", "-composite",
    # QR Code: bottom of the panel, full panel width (240x240).
    # Canvas is 955 tall, gravity center => center y = 477.5. Offset +325 puts
    # the QR at y ~682-922, leaving a ~32px gap above the bottom ticker —
    # flush against the bottom (+352) read as "hidden behind the ticker" on
    # the TV after the 1080p->720p muxer downscale.
    # (The old 125x125 at +0+450 was both small and clipped off the bottom.)
    "(", "$QrCode", "-resize", "240x240", ")", "-geometry", "+0+325", "-composite"
)

# Add optional text if provided — sits just above the QR code
if ($QrCodeText) {
    $argsList += @("-font", "Arial", "-pointsize", "16", "-fill", "white", "-gravity", "center", "-annotate", "+0+185", $QrCodeText)
}

$argsList += @("$OutputName")

# Execute
& $magick $argsList

if ($LASTEXITCODE -eq 0) {
    Write-Host "✅ Right panel created successfully: $OutputName"
} else {
    Write-Error "❌ Failed to create panel. ImageMagick exit code: $LASTEXITCODE"
}