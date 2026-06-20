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
    # Both elements render at 200 wide on the 240 panel — 20px padding each
    # side (edge-to-edge 240 was tried and looked cramped on the TV).
    # Canvas is 955 tall, gravity center => center y = 477.5.
    # Logo: top of the panel, offset -357 => 200x200 spans y ~20-220
    # (20px top padding; source logo is square 128x128).
    "(", "$Logo", "-resize", "200x200", ")", "-geometry", "+0-357", "-composite",
    # QR Code: bottom of the panel. Offset +342 puts the 200x200 QR at
    # y ~720-920, leaving a ~35px gap above the bottom ticker — flush
    # against the bottom read as "hidden behind the ticker" on the TV
    # after the 1080p->720p muxer downscale.
    # (The old 125x125 at +0+450 was both small and clipped off the bottom.)
    "(", "$QrCode", "-resize", "200x200", ")", "-geometry", "+0+342", "-composite"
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