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
    # Logo
    "(", "$Logo", "-resize", "226x477", ")", "-geometry", "+0-350", "-composite",
    # QR Code
    "(", "$QrCode", "-resize", "125x125", ")", "-geometry", "+0+450", "-composite"
)

# Add optional text if provided
if ($QrCodeText) {
    $argsList += @("-font", "Arial", "-pointsize", "16", "-fill", "white", "-gravity", "center", "-annotate", "+0+410", $QrCodeText)
}

$argsList += @("$OutputName")

# Execute
& $magick $argsList

if ($LASTEXITCODE -eq 0) {
    Write-Host "✅ Right panel created successfully: $OutputName"
} else {
    Write-Error "❌ Failed to create panel. ImageMagick exit code: $LASTEXITCODE"
}