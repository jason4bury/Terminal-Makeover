<#
.SYNOPSIS
    Draws Terminal Makeover's icon: a dark Terminal window with a ">_" prompt, a rainbow prompt bar and a sparkle, on a solid rounded tile in the app's colour.

.DESCRIPTION
    Writes assets\Terminal-Makeover.ico (16, 20, 24, 32, 40, 48 and 64 pixels as bitmaps, each drawn at its own
    size so small ones stay sharp, and 256 pixels as PNG) and assets\Terminal-Makeover.png (256 pixels, for the
    README and About box). The tile fills the whole square, so the taskbar icon is full size and solid. Run it
    again with -Colour when the app's colour changes ($script:AccentColour in src\Terminal-Makeover.ps1).

.EXAMPLE
    .\tools\Make-Icon.ps1 -Colour '#2F5DBA'

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#2F5DBA',
    [string]$OutDir = '',   # empty: the repo's assets folder
    [string]$Name = 'Terminal-Makeover'
)

$ErrorActionPreference = 'Stop'
if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'assets' }
Add-Type -AssemblyName System.Drawing

function New-RoundRect([float]$X, [float]$Y, [float]$W, [float]$H, [float]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 30), [Math]::Min(255, $base.G + 30), [Math]::Min(255, $base.B + 30))
    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($Size -le 24) { $Size * 0.16 } else { $Size * 0.2 }
    $tile = New-RoundRect 0 0 $Size $Size $r
    $g.FillPath((New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $Size, $Size), $top, $base, 90.0), $tile)
    $small = $Size -lt 32
    $white = [Drawing.Color]::White
    if ($small) {
        # Tiny sizes: just a bold white ">_" on the tile.
        $pw = [float][Math]::Max(1.6, $Size * 0.12)
        $pen = New-Object Drawing.Pen $white, $pw; $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
        $g.DrawLines($pen, [Drawing.PointF[]]@((New-Object Drawing.PointF ($Size * 0.2), ($Size * 0.27)), (New-Object Drawing.PointF ($Size * 0.45), ($Size * 0.5)), (New-Object Drawing.PointF ($Size * 0.2), ($Size * 0.73))))
        $g.DrawLine($pen, [float]($Size * 0.55), [float]($Size * 0.73), [float]($Size * 0.82), [float]($Size * 0.73))
        $g.Dispose(); return $bmp
    }
    # A dark Terminal window with a lighter title strip.
    $wx = $Size * 0.12; $wy = $Size * 0.2; $ww = $Size * 0.76; $wh = $Size * 0.62
    $win = New-RoundRect $wx $wy $ww $wh ([float]($Size * 0.07))
    $g.FillPath((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, 24, 26, 32))), $win)
    $state = $g.Save(); $g.SetClip($win)
    $g.FillRectangle((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, 52, 56, 66))), [float]$wx, [float]$wy, [float]$ww, [float]($wh * 0.17))
    $g.Restore($state)
    $dot = $Size * 0.035
    $k = 0; foreach ($c in @([Drawing.Color]::FromArgb(255, 255, 95, 87), [Drawing.Color]::FromArgb(255, 254, 188, 46), [Drawing.Color]::FromArgb(255, 40, 200, 64))) {
        $g.FillEllipse((New-Object Drawing.SolidBrush $c), [float]($wx + $ww * 0.07 + $k * $dot * 1.7), [float]($wy + $wh * 0.085 - $dot / 2), [float]$dot, [float]$dot); $k++
    }
    # A rainbow prompt bar (like Starship's powerline looks): four arrow-ended blocks.
    $by = $wy + $wh * 0.3; $bh = $wh * 0.2; $bx = $wx + $ww * 0.08; $seg = $ww * 0.19
    $cols = @([Drawing.Color]::FromArgb(255, 214, 93, 14), [Drawing.Color]::FromArgb(255, 215, 153, 33), [Drawing.Color]::FromArgb(255, 104, 157, 106), [Drawing.Color]::FromArgb(255, 69, 133, 136))
    for ($i = 3; $i -ge 0; $i--) {
        $x0 = $bx + $i * $seg; $tip = $bh * 0.45
        $pts = [Drawing.PointF[]]@((New-Object Drawing.PointF $x0, $by), (New-Object Drawing.PointF ($x0 + $seg), $by), (New-Object Drawing.PointF ($x0 + $seg + $tip), ($by + $bh / 2)),
            (New-Object Drawing.PointF ($x0 + $seg), ($by + $bh)), (New-Object Drawing.PointF $x0, ($by + $bh)))
        $g.FillPolygon((New-Object Drawing.SolidBrush $cols[$i]), $pts)
    }
    # The ">_" prompt underneath.
    $pw = [float][Math]::Max(1.5, $Size * 0.045)
    $pen = New-Object Drawing.Pen $white, $pw; $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
    $py = $wy + $wh * 0.62; $ph = $wh * 0.24; $px = $wx + $ww * 0.1
    $g.DrawLines($pen, [Drawing.PointF[]]@((New-Object Drawing.PointF $px, $py), (New-Object Drawing.PointF ($px + $ph * 0.6), ($py + $ph / 2)), (New-Object Drawing.PointF $px, ($py + $ph))))
    $g.DrawLine($pen, [float]($px + $ph * 0.85), [float]($py + $ph), [float]($px + $ph * 1.7), [float]($py + $ph))
    # A white sparkle at the top right: the makeover.
    $cx = $Size * 0.8; $cy = $Size * 0.2; $sr = $Size * 0.15; $in = $sr * 0.28
    $star = [Drawing.PointF[]]@((New-Object Drawing.PointF $cx, ($cy - $sr)), (New-Object Drawing.PointF ($cx + $in), ($cy - $in)), (New-Object Drawing.PointF ($cx + $sr), $cy), (New-Object Drawing.PointF ($cx + $in), ($cy + $in)),
        (New-Object Drawing.PointF $cx, ($cy + $sr)), (New-Object Drawing.PointF ($cx - $in), ($cy + $in)), (New-Object Drawing.PointF ($cx - $sr), $cy), (New-Object Drawing.PointF ($cx - $in), ($cy - $in)))
    $g.FillPolygon((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, 255, 236, 150))), $star)
    $g.DrawPolygon((New-Object Drawing.Pen $base, ([float][Math]::Max(1.0, $Size * 0.012))), $star)
    $g.Dispose()
    return $bmp
}

function Get-DibBytes([Drawing.Bitmap]$Bmp) {
    <# A 32-bit bitmap .ico entry (BITMAPINFOHEADER, bottom-up BGRA rows, then the AND mask). #>
    $s = $Bmp.Width
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$s); $w.Write([int32]($s * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $s - 1; $y -ge 0; $y--) { for ($x = 0; $x -lt $s; $x++) { $c = $Bmp.GetPixel($x, $y); $w.Write([byte]$c.B); $w.Write([byte]$c.G); $w.Write([byte]$c.R); $w.Write([byte]$c.A) } }
    $rowBytes = [int]([Math]::Ceiling($s / 32.0) * 4)
    for ($y = $s - 1; $y -ge 0; $y--) {
        $row = New-Object byte[] $rowBytes
        for ($x = 0; $x -lt $s; $x++) { if ($Bmp.GetPixel($x, $y).A -eq 0) { $row[[int][Math]::Floor($x / 8)] = $row[[int][Math]::Floor($x / 8)] -bor (0x80 -shr ($x % 8)) } }
        $w.Write($row)
    }
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$parts = foreach ($s in $sizes) {
    $img = New-IconImage $s
    if ($s -eq 256) {
        $ms = New-Object IO.MemoryStream
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $img.Save((Join-Path $OutDir "$Name.png"), [Drawing.Imaging.ImageFormat]::Png)
        , $ms.ToArray()
    } else { , (Get-DibBytes $img) }
    $img.Dispose()
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $len = $parts[$i].Length
    $bw.Write([byte]($s % 256)); $bw.Write([byte]($s % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($p in $parts) { $bw.Write($p) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir "$Name.ico"), $out.ToArray())
Write-Output "$Name.ico ($($sizes -join ', ') px) and $Name.png in $OutDir, colour $Colour"



