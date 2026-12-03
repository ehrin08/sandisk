# Generates drive\SanChat\san.ico (a 256px PNG-in-ICO, supported since Windows Vista).
Add-Type -AssemblyName System.Drawing
$out = Join-Path $PSScriptRoot '..\drive\SanChat\san.ico'

$size = 256
$bmp = New-Object System.Drawing.Bitmap $size, $size
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'
$g.TextRenderingHint = 'AntiAliasGridFit'
$g.Clear([System.Drawing.Color]::Transparent)

# rounded square with a magenta -> cyan gradient
$r = 48
$path = New-Object System.Drawing.Drawing2D.GraphicsPath
$path.AddArc(8, 8, $r * 2, $r * 2, 180, 90)
$path.AddArc($size - 8 - $r * 2, 8, $r * 2, $r * 2, 270, 90)
$path.AddArc($size - 8 - $r * 2, $size - 8 - $r * 2, $r * 2, $r * 2, 0, 90)
$path.AddArc(8, $size - 8 - $r * 2, $r * 2, $r * 2, 90, 90)
$path.CloseFigure()
$rect = New-Object System.Drawing.Rectangle 0, 0, $size, $size
$brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, ([System.Drawing.Color]::FromArgb(255, 170, 40, 200)), ([System.Drawing.Color]::FromArgb(255, 20, 190, 220)), 45.0
$g.FillPath($brush, $path)

# "SAN" + terminal prompt
$font = New-Object System.Drawing.Font 'Consolas', 96, ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
$fmt = New-Object System.Drawing.StringFormat
$fmt.Alignment = 'Center'; $fmt.LineAlignment = 'Center'
$g.DrawString('SAN', $font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 0, -10, $size, $size), $fmt)
$small = New-Object System.Drawing.Font 'Consolas', 40, ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
$g.DrawString('>_', $small, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 0, 150, $size, 80), $fmt)
$g.Dispose()

$ms = New-Object System.IO.MemoryStream
$bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
$png = $ms.ToArray()

# ICO header (6 bytes) + one directory entry (16 bytes) + PNG data
$fs = [System.IO.File]::Create((Resolve-Path (Split-Path $out)).Path + '\san.ico')
$w = New-Object System.IO.BinaryWriter $fs
$w.Write([UInt16]0); $w.Write([UInt16]1); $w.Write([UInt16]1)
$w.Write([Byte]0); $w.Write([Byte]0)          # 0 = 256 px
$w.Write([Byte]0); $w.Write([Byte]0)          # palette, reserved
$w.Write([UInt16]1); $w.Write([UInt16]32)     # planes, bpp
$w.Write([UInt32]$png.Length); $w.Write([UInt32]22)
$w.Write($png)
$w.Close()
Write-Host "wrote $out"
