# Generate Android launcher icons from a square design source.
# Usage (from repo root):
#   powershell -ExecutionPolicy Bypass -File tool\generate_icons.ps1 -Source assets\icon\app_icon.png
# Outputs:
#   res/mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher.png            (legacy icons 48/72/96/144/192 px)
#   res/mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher_foreground.png (adaptive foreground 108/162/216/324/432 px)
#   res/mipmap-anydpi-v26/ic_launcher.xml                      (adaptive icon descriptor)
#   res/values/colors.xml                                      (ic_launcher_background color)
param(
    [Parameter(Mandatory = $true)][string]$Source,
    [string]$ResDir = ''
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

if ([string]::IsNullOrEmpty($ResDir)) {
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
    $ResDir = Join-Path $scriptDir '..\android\app\src\main\res'
}

$srcPath = (Resolve-Path $Source).Path
$src = [System.Drawing.Image]::FromFile($srcPath)
try {
    # Center-crop to a square, then scale to a 1024 px master bitmap.
    $side = [Math]::Min($src.Width, $src.Height)
    $cropX = [int](($src.Width - $side) / 2)
    $cropY = [int](($src.Height - $side) / 2)

    $masterSize = 1024
    $master = New-Object System.Drawing.Bitmap($masterSize, $masterSize, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($master)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $destRect = New-Object System.Drawing.Rectangle(0, 0, $masterSize, $masterSize)
    $srcRect = New-Object System.Drawing.Rectangle($cropX, $cropY, $side, $side)
    $g.DrawImage($src, $destRect, $srcRect, [System.Drawing.GraphicsUnit]::Pixel)
    $g.Dispose()
}
finally {
    $src.Dispose()
}

function Save-Resized {
    param([System.Drawing.Bitmap]$Bitmap, [int]$Size, [string]$Path)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }

    $out = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $og = [System.Drawing.Graphics]::FromImage($out)
    $og.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $og.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $og.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $og.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    # TileFlipXY avoids dark/transparent edge samples when shrinking.
    $attr = New-Object System.Drawing.Imaging.ImageAttributes
    $attr.SetWrapMode([System.Drawing.Drawing2D.WrapMode]::TileFlipXY)
    $dest = New-Object System.Drawing.Rectangle(0, 0, $Size, $Size)
    $og.DrawImage($Bitmap, $dest, 0, 0, $Bitmap.Width, $Bitmap.Height, [System.Drawing.GraphicsUnit]::Pixel, $attr)
    $og.Dispose()
    $attr.Dispose()
    $out.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    $out.Dispose()
}

# Legacy launcher icons: 48 / 72 / 96 / 144 / 192 px
$legacy = @(
    @{ Dir = 'mipmap-mdpi';    Size = 48 },
    @{ Dir = 'mipmap-hdpi';    Size = 72 },
    @{ Dir = 'mipmap-xhdpi';   Size = 96 },
    @{ Dir = 'mipmap-xxhdpi';  Size = 144 },
    @{ Dir = 'mipmap-xxxhdpi'; Size = 192 }
)
foreach ($item in $legacy) {
    $path = Join-Path $ResDir (Join-Path $item.Dir 'ic_launcher.png')
    Save-Resized -Bitmap $master -Size $item.Size -Path $path
    Write-Output ("legacy  {0,-18} {1,3}px -> {2}" -f $item.Dir, $item.Size, $path)
}

# Android 8+ adaptive icon foreground: 108dp canvas (108/162/216/324/432 px).
# The whole artwork is used as the foreground layer, so the motif must sit inside
# the central ~66dp safe zone (design source: motif takes ~55-60% of the canvas).
$foreground = @(
    @{ Dir = 'mipmap-mdpi';    Size = 108 },
    @{ Dir = 'mipmap-hdpi';    Size = 162 },
    @{ Dir = 'mipmap-xhdpi';   Size = 216 },
    @{ Dir = 'mipmap-xxhdpi';  Size = 324 },
    @{ Dir = 'mipmap-xxxhdpi'; Size = 432 }
)
foreach ($item in $foreground) {
    $path = Join-Path $ResDir (Join-Path $item.Dir 'ic_launcher_foreground.png')
    Save-Resized -Bitmap $master -Size $item.Size -Path $path
    Write-Output ("fg      {0,-18} {1,3}px -> {2}" -f $item.Dir, $item.Size, $path)
}

# Average color of the four corners, used as adaptive icon background color.
function Get-CornerAvgColor {
    param([System.Drawing.Bitmap]$Bitmap, [int]$Block = 16)
    $sumR = 0; $sumG = 0; $sumB = 0; $count = 0
    $offsets = @(
        @(0, 0),
        @(($Bitmap.Width - $Block), 0),
        @(0, ($Bitmap.Height - $Block)),
        @(($Bitmap.Width - $Block), ($Bitmap.Height - $Block))
    )
    foreach ($o in $offsets) {
        for ($x = $o[0]; $x -lt ($o[0] + $Block); $x++) {
            for ($y = $o[1]; $y -lt ($o[1] + $Block); $y++) {
                $c = $Bitmap.GetPixel($x, $y)
                $sumR += $c.R; $sumG += $c.G; $sumB += $c.B; $count++
            }
        }
    }
    return ('#{0:X2}{1:X2}{2:X2}' -f [int]($sumR / $count), [int]($sumG / $count), [int]($sumB / $count))
}

$bgColor = Get-CornerAvgColor -Bitmap $master
Write-Output "background color: $bgColor"

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$valuesDir = Join-Path $ResDir 'values'
if (-not (Test-Path $valuesDir)) { New-Item -ItemType Directory -Force $valuesDir | Out-Null }
$colorsXml = @"
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">$bgColor</color>
</resources>
"@
[System.IO.File]::WriteAllText((Join-Path $valuesDir 'colors.xml'), $colorsXml, $utf8NoBom)

$anydpiDir = Join-Path $ResDir 'mipmap-anydpi-v26'
if (-not (Test-Path $anydpiDir)) { New-Item -ItemType Directory -Force $anydpiDir | Out-Null }
$adaptiveXml = @"
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
"@
[System.IO.File]::WriteAllText((Join-Path $anydpiDir 'ic_launcher.xml'), $adaptiveXml, $utf8NoBom)

$master.Dispose()
Write-Output "done."
