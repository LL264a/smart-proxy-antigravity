param(
    [Parameter(Mandatory = $true)]
    [string]$DownloadUrl,
    [string]$TargetVersion = "",
    [string]$ProxyUrl = "",
    [string]$BaseDir = "",
    [string]$PluginDir = "",
    [switch]$SkipTrayRestart
)
$ErrorActionPreference = "Stop"
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}
Remove-Item Env:HTTP_PROXY,Env:HTTPS_PROXY,Env:ALL_PROXY,Env:NO_PROXY -ErrorAction SilentlyContinue

if (-not $BaseDir) {
    $BaseDir = $PSScriptRoot
    if (-not $BaseDir) { $BaseDir = "D:\Clash-Google" }
}
if (-not $PluginDir) {
    $PluginDir = Join-Path $env:USERPROFILE ".gemini\config\plugins\smart-proxy"
}
$logFile = Join-Path $BaseDir "auto-switch.log"

function Write-AutoLog($msg) {
    try {
        $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        Add-Content -Path $logFile -Value "[$ts] $msg" -Encoding UTF8
    } catch {}
}

function Find-NodeExe {
    $cmd = Get-Command node -ErrorAction SilentlyContinue
    if ($cmd -and (Test-Path $cmd.Source)) { return $cmd.Source }
    foreach ($c in @(
        (Join-Path $env:LOCALAPPDATA "Programs\nodejs\node.exe"),
        (Join-Path $env:ProgramFiles "nodejs\node.exe"),
        "D:\Program Files\nodejs\node.exe"
    )) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    return ""
}

function Get-FileSha256($path) {
    if (-not (Test-Path $path)) { return "" }
    return (Get-FileHash -Path $path -Algorithm SHA256).Hash
}

function Find-CscExe {
    foreach ($p in @(
        "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
        "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
    )) {
        if (Test-Path $p) { return $p }
    }
    return ""
}

$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, "Global\ClashGoogleSelfUpdateLock", [ref]$createdNew)
if (-not $createdNew) {
    Write-Output (@{ ok = $false; message = "已有更新任务正在执行，请稍候" } | ConvertTo-Json -Compress)
    exit 0
}

$stageDir = Join-Path $BaseDir "_update_stage"
try {
    if ($DownloadUrl -notmatch '^https://') {
        throw "更新下载地址必须为 HTTPS: $DownloadUrl"
    }

    # Read current version
    $fromVersion = "unknown"
    $curPlugJson = Join-Path $PluginDir "plugin.json"
    if (Test-Path $curPlugJson) {
        try {
            $pj = Get-Content $curPlugJson -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($pj -and $pj.version) { $fromVersion = [string]$pj.version }
        } catch {}
    }

    if (Test-Path $stageDir) { Remove-Item $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
    $zipPath = Join-Path $stageDir "release.zip"
    $extractDir = Join-Path $stageDir "extracted"

    # 1. Download archive (~100 KB source zip); try proxy first if specified, then direct fallback
    $downloaded = $false
    if ($ProxyUrl) {
        & curl.exe -fsSL --ssl-no-revoke --connect-timeout 10 --max-time 60 -x $ProxyUrl -o $zipPath $DownloadUrl 2>$null
        if ($LASTEXITCODE -eq 0 -and (Test-Path $zipPath) -and (Get-Item $zipPath).Length -gt 5000) {
            $downloaded = $true
        }
    }
    if (-not $downloaded) {
        & curl.exe -fsSL --ssl-no-revoke --noproxy "*" --connect-timeout 10 --max-time 60 -o $zipPath $DownloadUrl 2>$null
        if ($LASTEXITCODE -eq 0 -and (Test-Path $zipPath) -and (Get-Item $zipPath).Length -gt 5000) {
            $downloaded = $true
        }
    }
    if (-not $downloaded) {
        throw "下载更新包失败，请检查网络或切换代理节点后重试"
    }

    # 2. Extract and locate repository root
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractDir)

    $repoRoot = $null
    if ((Test-Path (Join-Path $extractDir "backend\auto-switch.ps1")) -and (Test-Path (Join-Path $extractDir "plugin\smart-proxy\plugin.json"))) {
        $repoRoot = $extractDir
    } else {
        $subDirs = Get-ChildItem -Path $extractDir -Directory
        foreach ($sd in $subDirs) {
            if ((Test-Path (Join-Path $sd.FullName "backend\auto-switch.ps1")) -and (Test-Path (Join-Path $sd.FullName "plugin\smart-proxy\plugin.json"))) {
                $repoRoot = $sd.FullName
                break
            }
        }
    }
    if (-not $repoRoot) {
        throw "更新包目录结构无效（缺少 backend 或 plugin/smart-proxy）"
    }

    # 3. Strict Pre-Flight Validation (NEVER overwrite live files until every check passes!)
    $requiredRel = @(
        "backend\auto-switch.ps1",
        "backend\cf-optimize.ps1",
        "backend\1-启动独立代理后台.vbs",
        "backend\2-停止独立代理后台.bat",
        "backend\3-启动Antigravity(独立通道).vbs",
        "backend\打开独立控制台.bat",
        "plugin\smart-proxy\plugin.json",
        "plugin\smart-proxy\sidecars\dashboard\core.mjs",
        "plugin\smart-proxy\sidecars\dashboard\web-console.mjs",
        "plugin\smart-proxy\sidecars\dashboard\main.mjs",
        "plugin\smart-proxy\sidecars\dashboard\index.html"
    )
    foreach ($rel in $requiredRel) {
        if (-not (Test-Path (Join-Path $repoRoot $rel))) {
            throw "更新包缺少关键文件: $rel"
        }
    }

    $newPlugJson = Get-Content (Join-Path $repoRoot "plugin\smart-proxy\plugin.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    $toVersion = if ($newPlugJson -and $newPlugJson.version) { [string]$newPlugJson.version } elseif ($TargetVersion) { $TargetVersion.TrimStart('v') } else { "unknown" }

    # Validate & normalize backend scripts
    $backendSrc = Join-Path $repoRoot "backend"
    foreach ($f in (Get-ChildItem -Path $backendSrc -File)) {
        $ext = $f.Extension.ToLowerInvariant()
        if ($ext -eq ".ps1") {
            # Ensure UTF-8 WITH BOM + CRLF for Windows PowerShell 5.1 Chinese safety
            $b = [System.IO.File]::ReadAllBytes($f.FullName)
            $hasBom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
            if (-not $hasBom) {
                $txt = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8) -replace "`r?`n", "`r`n"
                [System.IO.File]::WriteAllText($f.FullName, $txt, (New-Object System.Text.UTF8Encoding($true)))
            }
            $errs = $null
            [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs) | Out-Null
            if ($errs.Count -gt 0) {
                throw "PowerShell 语法校验失败 ($($f.Name)): $($errs[0].Message)"
            }
        } elseif ($ext -eq ".vbs") {
            $b = [System.IO.File]::ReadAllBytes($f.FullName)
            if (-not ($b.Length -ge 2 -and $b[0] -eq 0xFF -and $b[1] -eq 0xFE)) {
                throw "VBS 编码校验失败（缺少 UTF-16 LE BOM）: $($f.Name)"
            }
        } elseif ($ext -eq ".bat") {
            $rawBat = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
            $normBat = $rawBat -replace "`r?`n", "`r`n"
            [System.IO.File]::WriteAllText($f.FullName, $normBat, (New-Object System.Text.UTF8Encoding($false)))
        }
    }

    # Validate JS syntax with node --check
    $nodeExe = Find-NodeExe
    if ($nodeExe) {
        $dashSrc = Join-Path $repoRoot "plugin\smart-proxy\sidecars\dashboard"
        foreach ($jsName in @("core.mjs", "web-console.mjs", "main.mjs")) {
            & $nodeExe --check (Join-Path $dashSrc $jsName) 2>$null
            if ($LASTEXITCODE -ne 0) { throw "JS 语法校验失败: $jsName" }
        }
        $htmlRaw = [System.IO.File]::ReadAllText((Join-Path $dashSrc "index.html"), [System.Text.Encoding]::UTF8)
        if ($htmlRaw -match '(?s)<script>\s*(.*?)\s*</script>') {
            $tmpUiJs = Join-Path $stageDir "check-ui.mjs"
            [System.IO.File]::WriteAllText($tmpUiJs, $Matches[1], (New-Object System.Text.UTF8Encoding($false)))
            & $nodeExe --check $tmpUiJs 2>$null
            if ($LASTEXITCODE -ne 0) { throw "前端 index.html 脚本语法校验失败" }
        }
    }

    # 4. Pre-compile tray exe into staging if tray/smart-proxy-tray.cs changed (before touching live files)
    $traySrc = Join-Path $repoRoot "tray\smart-proxy-tray.cs"
    $trayShaFile = Join-Path $BaseDir "tray-src.sha256"
    $trayLiveExe = Join-Path $BaseDir "smart-proxy-tray.exe"
    $trayStagedExe = Join-Path $stageDir "smart-proxy-tray.exe"
    $trayRebuilt = $false
    $newTraySha = ""

    if (Test-Path $traySrc) {
        $newTraySha = Get-FileSha256 $traySrc
        $oldTraySha = if (Test-Path $trayShaFile) { (Get-Content $trayShaFile -Raw -Encoding UTF8).Trim() } else { "" }
        if ((-not (Test-Path $trayLiveExe)) -or ($newTraySha -ne $oldTraySha)) {
            $csc = Find-CscExe
            if ($csc) {
                $cscArgs = @(
                    "/nologo", "/target:winexe", "/optimize+", "/utf8output",
                    "/out:$trayStagedExe",
                    "/r:System.dll", "/r:System.Drawing.dll", "/r:System.Windows.Forms.dll", "/r:System.Web.Extensions.dll",
                    $traySrc
                )
                & $csc @cscArgs 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0 -and (Test-Path $trayStagedExe)) {
                    $trayRebuilt = $true
                }
            }
        }
    }

    # 5. Backup current live scripts + plugin into backup-prev\ (NEVER touch user personal data!)
    $backupDir = Join-Path $BaseDir "backup-prev"
    if (Test-Path $backupDir) { Remove-Item $backupDir -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path (Join-Path $backupDir "backend") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $backupDir "plugin\smart-proxy") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $backupDir "prev-version.txt"), $fromVersion, (New-Object System.Text.UTF8Encoding($false)))

    $allowedExts = @(".ps1", ".vbs", ".bat")
    Get-ChildItem -Path $BaseDir -File -ErrorAction SilentlyContinue | Where-Object { $allowedExts -contains $_.Extension.ToLowerInvariant() } | ForEach-Object {
        Copy-Item $_.FullName (Join-Path $backupDir "backend\$($_.Name)") -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path $PluginDir) {
        Copy-Item (Join-Path $PluginDir "*") (Join-Path $backupDir "plugin\smart-proxy") -Recurse -Force -ErrorAction SilentlyContinue
    }

    # 6. Apply incremental update (strictly preserving ALL user data files & running mihomo-google.exe!)
    $updatedCount = 0
    foreach ($f in (Get-ChildItem -Path $backendSrc -File)) {
        if ($allowedExts -contains $f.Extension.ToLowerInvariant()) {
            Copy-Item -Path $f.FullName -Destination (Join-Path $BaseDir $f.Name) -Force
            $updatedCount++
        }
    }

    # Preserve plugin install-path.txt
    $installPathFile = Join-Path $PluginDir "install-path.txt"
    $savedInstallPath = if (Test-Path $installPathFile) { [System.IO.File]::ReadAllText($installPathFile, [System.Text.Encoding]::UTF8) } else { $BaseDir }

    New-Item -ItemType Directory -Path $PluginDir -Force | Out-Null
    $pluginSrc = Join-Path $repoRoot "plugin\smart-proxy"
    Get-ChildItem -Path $pluginSrc -Recurse -File | ForEach-Object {
        $relPath = $_.FullName.Substring($pluginSrc.Length).TrimStart('\')
        if ($relPath -ieq "install-path.txt") { return }
        $destPath = Join-Path $PluginDir $relPath
        $destParent = Split-Path $destPath -Parent
        if (-not (Test-Path $destParent)) { New-Item -ItemType Directory -Path $destParent -Force | Out-Null }
        Copy-Item -Path $_.FullName -Destination $destPath -Force
        $updatedCount++
    }
    [System.IO.File]::WriteAllText($installPathFile, $savedInstallPath, (New-Object System.Text.UTF8Encoding($false)))

    # 7. Swap smart-proxy-tray.exe cleanly if rebuilt
    if ($trayRebuilt -and (Test-Path $trayStagedExe)) {
        if (-not $SkipTrayRestart) {
            $sigPath = Join-Path $BaseDir "tray-exit.signal"
            [System.IO.File]::WriteAllText($sigPath, "update", (New-Object System.Text.UTF8Encoding($false)))
            for ($i = 0; $i -lt 10; $i++) {
                Start-Sleep -Milliseconds 250
                if (-not (Get-Process -Name "smart-proxy-tray" -ErrorAction SilentlyContinue)) { break }
            }
            Stop-Process -Name "smart-proxy-tray" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 300
            Remove-Item $sigPath -Force -ErrorAction SilentlyContinue
        }
        Copy-Item -Path $trayStagedExe -Destination $trayLiveExe -Force
        if ($newTraySha) {
            [System.IO.File]::WriteAllText($trayShaFile, $newTraySha, (New-Object System.Text.UTF8Encoding($false)))
        }
        $updatedCount++
    }

    Write-AutoLog "[在线更新] 已从 v$fromVersion 增量热更新至 v$toVersion（更新 $updatedCount 个文件，托盘重编=$trayRebuilt，个人配置完好保留）"

    $outObj = [pscustomobject]@{
        ok           = $true
        fromVersion  = $fromVersion
        toVersion    = $toVersion
        updatedCount = $updatedCount
        trayRebuilt  = $trayRebuilt
        backupDir    = $backupDir
        message      = "已成功更新至 v$toVersion（共更新 $updatedCount 个文件，个人节点与配置完好保留）"
    }
    Write-Output ($outObj | ConvertTo-Json -Compress)
} catch {
    $errMsg = $_.Exception.Message
    Write-AutoLog "[在线更新失败] $errMsg"
    Write-Output (@{ ok = $false; message = $errMsg } | ConvertTo-Json -Compress)
} finally {
    if (Test-Path $stageDir) { Remove-Item $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
    if ($mutex) { $mutex.ReleaseMutex(); $mutex.Dispose() }
}
