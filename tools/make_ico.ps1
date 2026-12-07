Add-Type -AssemblyName System.Drawing
$srcPath = Join-Path $PSScriptRoot '..\images\bilz-control-256.png'
$outPath = Join-Path $PSScriptRoot '..\VibroAdjust.ico'
$sizes = 16, 24, 32, 48, 64, 128
$src = [System.Drawing.Image]::FromFile($srcPath)

$frames = @()
foreach ($s in $sizes) {
    $bmp = New-Object System.Drawing.Bitmap $s, $s, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'HighQuality'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.DrawImage($src, 0, 0, $s, $s)
    $g.Dispose()
    $rect = New-Object System.Drawing.Rectangle 0, 0, $s, $s
    $data = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $raw = New-Object byte[] ($data.Stride * $s)
    [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $raw, 0, $raw.Length)
    $bmp.UnlockBits($data); $bmp.Dispose()
    # DIB: Zeilen von unten nach oben, BGRA (GDI+ liefert bereits BGRA)
    $pix = New-Object byte[] ($s * $s * 4)
    for ($y = 0; $y -lt $s; $y++) {
        [Array]::Copy($raw, ($s - 1 - $y) * $data.Stride, $pix, $y * $s * 4, $s * 4)
    }
    $maskRow = [int]([Math]::Ceiling($s / 32.0) * 4)
    $mask = New-Object byte[] ($maskRow * $s)          # alles 0 = undurchsichtig; Transparenz kommt aus dem Alpha-Kanal
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter $ms
    $bw.Write([uint32]40); $bw.Write([int32]$s); $bw.Write([int32](2 * $s)); $bw.Write([uint16]1); $bw.Write([uint16]32)
    $bw.Write([uint32]0); $bw.Write([uint32]($pix.Length + $mask.Length)); $bw.Write([int32]0); $bw.Write([int32]0); $bw.Write([uint32]0); $bw.Write([uint32]0)
    $bw.Write($pix); $bw.Write($mask); $bw.Flush()
    $frames += , @{ Size = $s; Bytes = $ms.ToArray() }
}
$src.Dispose()

$fs = [System.IO.File]::Create($outPath)
$w = New-Object System.IO.BinaryWriter $fs
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$frames.Count)
$offset = 6 + 16 * $frames.Count
foreach ($f in $frames) {
    $w.Write([byte]$f.Size); $w.Write([byte]$f.Size); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$f.Bytes.Length); $w.Write([uint32]$offset)
    $offset += $f.Bytes.Length
}
foreach ($f in $frames) { $w.Write($f.Bytes) }
$w.Flush(); $fs.Close()
"VibroAdjust.ico: $((Get-Item $outPath).Length) Byte, $($frames.Count) Bilder (BMP)"


