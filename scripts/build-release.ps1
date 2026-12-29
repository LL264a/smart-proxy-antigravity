param(
    [string]$Version = "v2.1.4",
    [string]$MihomoPath = "",
    [string]$MmdbPath = "",
    [string]$NodeExePath = ""
)
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path $PSScriptRoot -Parent
$distDir  = Join-Path $repoRoot "dist"
$stageDir = Join-Path $distDir "staging\SmartProxy-Antigravity"
$zipOut   = Join-Path $distDir "SmartProxy-Antigravity-$Version-便携脱敏版.zip"

if (Test-Path $stageDir) { Remove-Item (Split-Path $stageDir -Parent) -Recurse -Force }
New-Item -ItemType Directory -Path (Join-Path $stageDir "backend") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $stageDir "plugin\smart-proxy") -Force | Out-Null

# 1. Copy clean scripts & plugin
foreach ($f in @("install.ps1", "uninstall.ps1", "一键安装.bat", "一键卸载.bat", "AGENT_INSTALL.md", "使用说明.txt")) {
    Copy-Item (Join-Path $repoRoot $f) (Join-Path $stageDir $f) -Force
}
Copy-Item (Join-Path $repoRoot "plugin\smart-proxy\*") (Join-Path $stageDir "plugin\smart-proxy") -Recurse -Force
Remove-Item (Join-Path $stageDir "plugin\smart-proxy\install-path.txt") -ErrorAction SilentlyContinue

foreach ($f in @(
    "1-启动独立代理后台.vbs",
    "2-停止独立代理后台.bat",
    "3-启动Antigravity(独立通道).vbs",
    "打开独立控制台.bat",
    "auto-switch.ps1",
    "auto-switch.vbs",
    "cf-optimize.ps1",
    "cf-optimize.vbs",
    "setup-tun-task.ps1",
    "start-tun-core.ps1",
    "start-tun-core.vbs",
    "update-self.ps1",
    "update-core.ps1",
    "config.yaml",
    "mode.json"
)) {
    Copy-Item (Join-Path $repoRoot "backend\$f") (Join-Path $stageDir "backend\$f") -Force
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText((Join-Path $stageDir "backend\nodes.json"), "[]", $utf8NoBom)
[System.IO.File]::WriteAllText((Join-Path $stageDir "backend\subscriptions.json"), "[]", $utf8NoBom)

# 2. Build smart-proxy-tray.exe
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "tray\build-tray.ps1") -OutExe (Join-Path $stageDir "backend\smart-proxy-tray.exe")

# 3. Bundle mihomo-google.exe, Country.mmdb, and optional offline node.exe
if (-not $MihomoPath -and (Test-Path (Join-Path $repoRoot "backend\mihomo-google.exe"))) { $MihomoPath = Join-Path $repoRoot "backend\mihomo-google.exe" }
if (-not $MmdbPath -and (Test-Path (Join-Path $repoRoot "backend\Country.mmdb"))) { $MmdbPath = Join-Path $repoRoot "backend\Country.mmdb" }
if (-not $MihomoPath -or -not (Test-Path $MihomoPath)) { throw "请通过 -MihomoPath 指定 mihomo-google.exe 或放到 backend\mihomo-google.exe" }
Copy-Item $MihomoPath (Join-Path $stageDir "backend\mihomo-google.exe") -Force
if ($MmdbPath -and (Test-Path $MmdbPath)) { Copy-Item $MmdbPath (Join-Path $stageDir "backend\Country.mmdb") -Force }

if (-not $NodeExePath) {
    $nc = Get-Command node -ErrorAction SilentlyContinue
    if ($nc -and (Test-Path $nc.Source)) { $NodeExePath = $nc.Source }
}
if ($NodeExePath -and (Test-Path $NodeExePath)) {
    New-Item -ItemType Directory -Path (Join-Path $stageDir "runtime") -Force | Out-Null
    Copy-Item $NodeExePath (Join-Path $stageDir "runtime\node.exe") -Force
}

# 4. Pack ZIP
if (Test-Path $zipOut) { Remove-Item $zipOut -Force }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory((Split-Path $stageDir -Parent), $zipOut, [System.IO.Compression.CompressionLevel]::Optimal, $false)
Remove-Item (Split-Path $stageDir -Parent) -Recurse -Force

$fi = Get-Item $zipOut
Write-Host ("Release 便携包已生成: {0} ({1:N2} MB)" -f $fi.FullName, ($fi.Length / 1MB)) -ForegroundColor Green
