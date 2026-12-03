param(
    [string]$OutExe = ""
)
$ErrorActionPreference = "Stop"

$trayDir = $PSScriptRoot
$repoRoot = Split-Path $trayDir -Parent
if (-not $OutExe) { $OutExe = Join-Path $repoRoot "backend\smart-proxy-tray.exe" }

$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) {
    throw "未找到 Windows 内置 .NET Framework 4.x 编译器: $csc"
}

$csFile  = Join-Path $trayDir "smart-proxy-tray.cs"
$icoFile = Join-Path $env:TEMP "smart-proxy-tray-build.ico"

# Generate high-DPI 48x48 PNG-in-ICO matching assets/logo.svg
Add-Type -AssemblyName System.Drawing
$bmp = New-Object System.Drawing.Bitmap(48, 48)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.Clear([System.Drawing.Color]::Transparent)
$path = New-Object System.Drawing.Drawing2D.GraphicsPath
$path.AddArc(2, 2, 20, 20, 180, 90)
$path.AddArc(26, 2, 20, 20, 270, 90)
$path.AddArc(26, 26, 20, 20, 0, 90)
$path.AddArc(2, 26, 20, 20, 90, 90)
$path.CloseFigure()
$br = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    (New-Object System.Drawing.PointF(0, 0)),
    (New-Object System.Drawing.PointF(48, 48)),
    [System.Drawing.Color]::FromArgb(26, 115, 232),
    [System.Drawing.Color]::FromArgb(13, 71, 161)
)
$g.FillPath($br, $path)
$pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 2.5)
$g.DrawEllipse($pen, 9, 13, 24, 24)
$g.DrawEllipse($pen, 15, 13, 12, 24)
$g.DrawLine($pen, 9, 25, 33, 25)
$g.FillEllipse((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(11, 37, 69))), 25, 1, 22, 22)
$g.FillEllipse((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(34, 211, 94))), 28, 4, 16, 16)
$g.Dispose(); $br.Dispose(); $path.Dispose(); $pen.Dispose()

$msPng = New-Object System.IO.MemoryStream
$bmp.Save($msPng, [System.Drawing.Imaging.ImageFormat]::Png)
$pngBytes = $msPng.ToArray()
$msPng.Dispose(); $bmp.Dispose()

$msIco = New-Object System.IO.MemoryStream
$bw = New-Object System.IO.BinaryWriter($msIco)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
$bw.Write([byte]48); $bw.Write([byte]48); $bw.Write([byte]0); $bw.Write([byte]0)
$bw.Write([uint16]1); $bw.Write([uint16]32)
$bw.Write([uint32]$pngBytes.Length); $bw.Write([uint32]22)
$bw.Write($pngBytes)
[System.IO.File]::WriteAllBytes($icoFile, $msIco.ToArray())
$bw.Close(); $msIco.Dispose()

& $csc /nologo /target:winexe /optimize+ /utf8output /win32icon:$icoFile /out:$OutExe `
    /r:System.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll /r:System.Web.Extensions.dll $csFile
Remove-Item $icoFile -ErrorAction SilentlyContinue
if ($LASTEXITCODE -ne 0) { throw "smart-proxy-tray.exe 编译失败" }

$fi = Get-Item $OutExe
Write-Host ("编译成功: {0} ({1:N1} KB)" -f $fi.FullName, ($fi.Length / 1KB)) -ForegroundColor Green
