param(
    [string]$DownloadUrl = "",
    [string]$LocalExePath = "",
    [string]$TargetVersion = "",
    [string]$ExpectedSha256 = "",
    [string]$ProxyUrl = "",
    [string]$BaseDir = ""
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
$logFile  = Join-Path $BaseDir "auto-switch.log"
$liveExe  = Join-Path $BaseDir "mihomo-google.exe"
$cfgFile  = Join-Path $BaseDir "config.yaml"
$stageDir = Join-Path $BaseDir "_core_update_stage"
$bakDir   = Join-Path $BaseDir "backup-core"
$bakExe   = Join-Path $bakDir  "mihomo-google.exe"

function Write-AutoLog($msg) {
    try {
        $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        Add-Content -Path $logFile -Value "[$ts] $msg" -Encoding UTF8
    } catch {}
}

function Parse-MihomoVersion($exePath) {
    if (-not (Test-Path $exePath)) { return "" }
    try {
        $out = (& $exePath -v 2>&1) -join " "
        if ($out -match '(v?\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.]+)?)') {
            $v = $Matches[1]
            if (-not $v.StartsWith('v')) { $v = "v$v" }
            return $v
        }
    } catch {}
    return ""
}

function Get-RunningCoreVersion($timeoutMs = 2000) {
    try {
        $req = [System.Net.HttpWebRequest]::Create("http://127.0.0.1:19090/version")
        $req.Method = "GET"
        $req.Proxy = $null
        $req.Timeout = $timeoutMs
        $req.ReadWriteTimeout = $timeoutMs
        $resp = $req.GetResponse()
        try {
            $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $txt = $sr.ReadToEnd()
            $obj = $txt | ConvertFrom-Json
            if ($obj -and $obj.version) { return [string]$obj.version }
        } finally {
            $resp.Close()
        }
    } catch {}
    return ""
}

function Wait-CoreReady($maxWaitSec = 10) {
    $deadline = (Get-Date).AddSeconds($maxWaitSec)
    while ((Get-Date) -lt $deadline) {
        $v = Get-RunningCoreVersion 1500
        if ($v) { return $v }
        Start-Sleep -Milliseconds 350
    }
    return ""
}

function Stop-CoreClean($maxWaitSec = 6) {
    $deadline = (Get-Date).AddSeconds($maxWaitSec)
    Stop-Process -Name "mihomo-google" -Force -ErrorAction SilentlyContinue
    while ((Get-Date) -lt $deadline) {
        $p = Get-Process -Name "mihomo-google" -ErrorAction SilentlyContinue
        if (-not $p) { return $true }
        Start-Sleep -Milliseconds 200
    }
    return (-not [bool](Get-Process -Name "mihomo-google" -ErrorAction SilentlyContinue))
}

function Start-CoreHidden {
    Start-Process -FilePath $liveExe -ArgumentList @("-d", $BaseDir) -WorkingDirectory $BaseDir -WindowStyle Hidden | Out-Null
}

$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, "Global\ClashGoogleCoreUpdateLock", [ref]$createdNew)
if (-not $createdNew) {
    Write-Output (@{ ok = $false; message = "已有内核更新任务正在执行，请稍候" } | ConvertTo-Json -Compress)
    exit 0
}

try {
    if (-not $DownloadUrl -and -not $LocalExePath) {
        throw "未提供内核下载地址或本地内核路径"
    }

    $fromVersion = Get-RunningCoreVersion 1500
    if (-not $fromVersion) { $fromVersion = Parse-MihomoVersion $liveExe }
    if (-not $fromVersion) { $fromVersion = "unknown" }

    if (Test-Path $stageDir) { Remove-Item $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

    $newExe = ""
    if ($LocalExePath) {
        if (-not (Test-Path $LocalExePath)) { throw "未找到本地内核文件: $LocalExePath" }
        $newExe = Join-Path $stageDir "mihomo-new.exe"
        Copy-Item -Path $LocalExePath -Destination $newExe -Force
    } else {
        if ($DownloadUrl -notmatch '^https://') {
            throw "内核下载地址必须为 HTTPS: $DownloadUrl"
        }
        $zipPath = Join-Path $stageDir "mihomo.zip"
        $extDir  = Join-Path $stageDir "extracted"

        $downloaded = $false
        if ($ProxyUrl) {
            & curl.exe -fsSL --ssl-no-revoke --connect-timeout 10 --max-time 120 -x $ProxyUrl -H "User-Agent: SmartProxy-CoreUpdater" -o $zipPath $DownloadUrl 2>$null
            if ($LASTEXITCODE -eq 0 -and (Test-Path $zipPath) -and (Get-Item $zipPath).Length -gt 5000000) {
                $downloaded = $true
            }
        }
        if (-not $downloaded) {
            & curl.exe -fsSL --ssl-no-revoke --noproxy "*" --connect-timeout 10 --max-time 120 -H "User-Agent: SmartProxy-CoreUpdater" -o $zipPath $DownloadUrl 2>$null
            if ($LASTEXITCODE -eq 0 -and (Test-Path $zipPath) -and (Get-Item $zipPath).Length -gt 5000000) {
                $downloaded = $true
            }
        }
        if (-not $downloaded) {
            throw "下载 Mihomo 内核压缩包失败，请检查网络或代理状态后重试"
        }

        if ($ExpectedSha256) {
            $actualHash = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash
            if ($actualHash.ToLowerInvariant() -ne $ExpectedSha256.Trim().ToLowerInvariant()) {
                throw "下载内核包 SHA-256 校验不匹配，已终止更新"
            }
        }

        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extDir)
        $exeHit = Get-ChildItem -Path $extDir -Recurse -Filter "*.exe" | Where-Object { $_.Name -match 'mihomo' } | Select-Object -First 1
        if (-not $exeHit) {
            throw "解压后未找到 mihomo 可执行文件"
        }
        $newExe = $exeHit.FullName
    }

    # 1. Pre-flight check: execute -v on this CPU
    $toVersion = Parse-MihomoVersion $newExe
    if (-not $toVersion) {
        throw "新内核无法在当前系统运行（可能架构不兼容），已取消替换"
    }

    # 2. Pre-flight check: validate existing config.yaml with the NEW core before stopping live core!
    if (Test-Path $cfgFile) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        $testOut = (& $newExe -t -d $BaseDir -f $cfgFile 2>&1) -join " "
        $testExit = $LASTEXITCODE
        $ErrorActionPreference = $prevEap
        if ($testExit -ne 0) {
            throw "新内核 $toVersion 校验当前 config.yaml 失败: $testOut"
        }
    }

    # 3. Backup current live core (keep single clean backup)
    New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
    if (Test-Path $liveExe) {
        Copy-Item -Path $liveExe -Destination $bakExe -Force
        [System.IO.File]::WriteAllText((Join-Path $bakDir "prev-version.txt"), $fromVersion, (New-Object System.Text.UTF8Encoding($false)))
    }

    # 4. Atomic stop -> swap -> start -> verify -> auto-rollback on failure
    $stopped = Stop-CoreClean 6
    if (-not $stopped) {
        throw "停止旧内核进程超时，请手动关闭后重试"
    }

    $rolledBack = $false
    try {
        Copy-Item -Path $newExe -Destination $liveExe -Force
        Start-CoreHidden
        $liveVer = Wait-CoreReady 10
        if (-not $liveVer) {
            throw "新内核 $toVersion 启动后未在 10 秒内响应 19090"
        }
        $toVersion = $liveVer
    } catch {
        $swapErr = $_.Exception.Message
        if (Test-Path $bakExe) {
            Stop-CoreClean 5 | Out-Null
            Copy-Item -Path $bakExe -Destination $liveExe -Force
            Start-CoreHidden
            Wait-CoreReady 10 | Out-Null
            $rolledBack = $true
            Write-AutoLog "[内核更新回滚] $swapErr；已自动回滚至 $fromVersion"
        }
        throw "$swapErr$(if ($rolledBack) { '（已自动回滚至旧版 ' + $fromVersion + '）' } else { '' })"
    }

    Write-AutoLog "[内核更新] Mihomo 内核已从 $fromVersion 升级至 $toVersion（旧版已备份至 backup-core，config.yaml 校验通过）"
    $outObj = [pscustomobject]@{
        ok          = $true
        fromVersion = $fromVersion
        toVersion   = $toVersion
        rolledBack  = $false
        backupDir   = $bakDir
        message     = "Mihomo 内核已从 $fromVersion 升级至 $toVersion（旧版已备份至 backup-core）"
    }
    Write-Output ($outObj | ConvertTo-Json -Compress)
} catch {
    $errMsg = $_.Exception.Message
    Write-AutoLog "[内核更新失败] $errMsg"
    Write-Output (@{ ok = $false; message = $errMsg } | ConvertTo-Json -Compress)
} finally {
    if (Test-Path $stageDir) { Remove-Item $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
    if ($mutex) { $mutex.ReleaseMutex(); $mutex.Dispose() }
}
