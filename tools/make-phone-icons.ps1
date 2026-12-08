# Generates the phone app icons (phone\icon-*.png) in the same style as san.ico.
Add-Type -AssemblyName System.Drawing
$dir = Join-Path $PSScriptRoot '..\phone'

function New-SanIcon([int]$size, [string]$file, [switch]$Full) {
    $bmp = New-Object System.Drawing.Bitmap $size, $size
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
    $g.Clear([System.Drawing.Color]::Transparent)
    $rect = New-Object System.Drawing.Rectangle 0, 0, $size, $size
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, ([System.Drawing.Color]::FromArgb(255, 170, 40, 200)), ([System.Drawing.Color]::FromArgb(255, 20, 190, 220)), 45.0
    if ($Full) { $g.FillRectangle($brush, $rect) }   # maskable / apple: the OS rounds the corners
    else {
        $m = [int]($size * 0.03); $r = [int]($size * 0.19)
        $path = New-Object System.Drawing.Drawing2D.GraphicsPath
        $path.AddArc($m, $m, $r * 2, $r * 2, 180, 90)
        $path.AddArc($size - $m - $r * 2, $m, $r * 2, $r * 2, 270, 90)
        $path.AddArc($size - $m - $r * 2, $size - $m - $r * 2, $r * 2, $r * 2, 0, 90)
        $path.AddArc($m, $size - $m - $r * 2, $r * 2, $r * 2, 90, 90)
        $path.CloseFigure(); $g.FillPath($brush, $path)
    }
    $scale = if ($Full) { 0.8 } else { 1.0 }   # keep the text inside the maskable safe zone
    $fmt = New-Object System.Drawing.StringFormat; $fmt.Alignment = 'Center'; $fmt.LineAlignment = 'Center'
    $font = New-Object System.Drawing.Font 'Consolas', ([single]($size * 0.375 * $scale)), ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
    $g.DrawString('SAN', $font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 0, ([single](-$size * 0.04 * $scale)), $size, $size), $fmt)
    $small = New-Object System.Drawing.Font 'Consolas', ([single]($size * 0.156 * $scale)), ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
    $g.DrawString('>_', $small, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 0, ([single]($size * (0.5 + 0.2 * $scale))), $size, ([single]($size * 0.3 * $scale))), $fmt)
    $g.Dispose()
    $bmp.Save((Join-Path $dir $file), [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}

New-SanIcon 192 'icon-192.png'
New-SanIcon 512 'icon-512.png'
New-SanIcon 512 'icon-maskable-512.png' -Full
New-SanIcon 180 'apple-touch-icon.png' -Full
Write-Host 'icons written to phone\'
