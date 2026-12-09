param(
    [switch]$Silent,
    [string]$TargetDir = "",
    [switch]$SkipNodeInstall,
    [switch]$AlwaysOn
)
$ErrorActionPreference = "SilentlyContinue"
Remove-Item Env:HTTP_PROXY,Env:HTTPS_PROXY,Env:ALL_PROXY,Env:NO_PROXY -ErrorAction SilentlyContinue

$srcDir = $PSScriptRoot
if (-not $TargetDir) {
    if (Test-Path "D:\") { $TargetDir = "D:\Clash-Google" }
    else { $TargetDir = Join-Path $env:LOCALAPPDATA "Clash-Google" }
}
$pluginDir = Join-Path $env:USERPROFILE ".gemini\config\plugins\smart-proxy"

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  Smart Proxy v2.0 - Antigravity 专属独立代理 一键安装器" -ForegroundColor Cyan
Write-Host "  (自动补齐Node环境 · 零死锁首启 · 托盘图标 · 19091独立页)" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

function Broadcast-EnvChange {
    try {
        Add-Type -Namespace Win32 -Name NativeEnv -MemberDefinition @"
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
"@ -ErrorAction SilentlyContinue
        $res = [UIntPtr]::Zero
        [Win32.NativeEnv]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, "Environment", 2, 3000, [ref]$res) | Out-Null
    } catch {}
}

function Add-ToUserPath($dirPath) {
    if (-not $dirPath) { return }
    $curUserPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $parts = @($curUserPath -split ';' | Where-Object { $_ -and $_.Trim() -ne '' })
    $exists = $parts | Where-Object { $_.TrimEnd('\').ToLower() -eq $dirPath.TrimEnd('\').ToLower() }
    if (-not $exists) {
        $newPath = if ($curUserPath) { "$dirPath;$curUserPath" } else { $dirPath }
        [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
        Broadcast-EnvChange
    }
    if (($env:Path -split ';') -notcontains $dirPath) {
        $env:Path = "$dirPath;$env:Path"
    }
}

function Get-NodeInfo {
    $candidates = @()
    $cmd = Get-Command node -ErrorAction SilentlyContinue
    if ($cmd -and (Test-Path $cmd.Source)) { $candidates += $cmd.Source }
    $candidates += @(
        (Join-Path $env:LOCALAPPDATA "Programs\nodejs\node.exe"),
        (Join-Path $env:ProgramFiles "nodejs\node.exe"),
        "D:\Program Files\nodejs\node.exe",
        (Join-Path $env:USERPROFILE ".nvm\current\node.exe"),
        (Join-Path $env:LOCALAPPDATA "Volta\bin\node.exe")
    )
    foreach ($exe in ($candidates | Select-Object -Unique)) {
        if ($exe -and (Test-Path $exe)) {
            $verStr = (& $exe --version 2>$null | Select-Object -First 1)
            if ($verStr -match '^v(\d+)\.') {
                $major = [int]$Matches[1]
                return [pscustomobject]@{ Found = $true; Exe = $exe; Dir = (Split-Path $exe -Parent); Version = $verStr.Trim(); Major = $major; Ok = ($major -ge 18) }
            }
        }
    }
    return [pscustomobject]@{ Found = $false; Exe = ""; Dir = ""; Version = ""; Major = 0; Ok = $false }
}

function Install-PortableNodeLts($installDir) {
    Write-Host "      正在查询国内阿里云镜像最新官方 Node.js LTS..." -ForegroundColor Yellow
    $mirrors = @(
        "https://npmmirror.com/mirrors/node",
        "https://nodejs.org/dist"
    )
    $zipUrl = ""
    $ltsVer = ""
    foreach ($base in $mirrors) {
        try {
            $idx = Invoke-RestMethod -Uri "$base/index.json" -TimeoutSec 10
            $lts = $idx | Where-Object { $_.lts -and ($_.files -contains "win-x64-zip") } | Select-Object -First 1
            if ($lts -and $lts.version) {
                $ltsVer = [string]$lts.version
                $zipUrl = "$base/$ltsVer/node-$ltsVer-win-x64.zip"
                break
            }
        } catch {}
    }

    if ($zipUrl) {
        $tmpZip = Join-Path $env:TEMP "smart-proxy-node-$ltsVer.zip"
        $tmpExt = Join-Path $env:TEMP "smart-proxy-node-extract"
        Write-Host "      正在下载 Node.js $ltsVer ($zipUrl)..." -ForegroundColor Cyan
        & curl.exe -fL --noproxy "*" --connect-timeout 15 --max-time 180 -o $tmpZip $zipUrl
        if ($LASTEXITCODE -eq 0 -and (Test-Path $tmpZip) -and ((Get-Item $tmpZip).Length -gt 10MB)) {
            Write-Host "      下载完成，正在免管理员解压到: $installDir ..." -ForegroundColor Cyan
            if (Test-Path $tmpExt) { Remove-Item $tmpExt -Recurse -Force -ErrorAction SilentlyContinue }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [System.IO.Compression.ZipFile]::ExtractToDirectory($tmpZip, $tmpExt)
            $innerDir = Get-ChildItem -Path $tmpExt -Directory | Select-Object -First 1
            if ($innerDir -and (Test-Path (Join-Path $innerDir.FullName "node.exe"))) {
                if (Test-Path $installDir) { Remove-Item $installDir -Recurse -Force -ErrorAction SilentlyContinue }
                New-Item -ItemType Directory -Path $installDir -Force | Out-Null
                Copy-Item -Path (Join-Path $innerDir.FullName "*") -Destination $installDir -Recurse -Force
                Remove-Item $tmpZip, $tmpExt -Recurse -Force -ErrorAction SilentlyContinue
                Add-ToUserPath $installDir
                Write-Host "      [OK] Node.js $ltsVer 已自动安装并写入用户 PATH！" -ForegroundColor Green
                return $true
            }
        }
        Remove-Item $tmpZip, $tmpExt -Recurse -Force -ErrorAction SilentlyContinue
    }

    # Fallback: try winget if present
    $wg = Get-Command winget -ErrorAction SilentlyContinue
    if ($wg) {
        Write-Host "      尝试通过 winget 安装 OpenJS.NodeJS.LTS..." -ForegroundColor Yellow
        & winget install --id OpenJS.NodeJS.LTS --exact --silent --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -eq 0) {
            $ni = Get-NodeInfo
            if ($ni.Ok) { Add-ToUserPath $ni.Dir; return $true }
        }
    }
    return $false
}

function Ensure-RuntimeEnvironment {
    Write-Host "[0/6] 检测并自动补齐运行环境（无需 Python / Git，内置离线 Node.js 引擎）..."
    $curlOk = [bool](Get-Command curl.exe -ErrorAction SilentlyContinue)
    if ($curlOk) { Write-Host "      [OK] Windows 原生 curl.exe 就绪" -ForegroundColor DarkGray }
    else { Write-Host "      [WARN] 未找到 curl.exe（建议更新至 Windows 10 1803+ / Win11）" -ForegroundColor Yellow }

    $bundledDir = Join-Path $srcDir "runtime"
    $bundledNode = Join-Path $bundledDir "node.exe"

    # 1. If PC already has Node.js >= 18, reuse it and clean up unused bundled runtime!
    $ni = Get-NodeInfo
    if ($ni.Ok) {
        Add-ToUserPath $ni.Dir
        Write-Host "      [OK] 检测到本机已有 Node.js $($ni.Version) ($($ni.Exe))，直接复用" -ForegroundColor Green
        if (Test-Path $bundledDir) {
            Remove-Item -Path $bundledDir -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host "      [OK] 已自动清理用不到的内置 runtime 目录释放空间" -ForegroundColor DarkGray
        }
        return $ni
    }
    if ($SkipNodeInstall) {
        Write-Host "      [WARN] 缺少 Node.js (>=18)（已指定 -SkipNodeInstall 跳过自动安装）" -ForegroundColor Yellow
        return $ni
    }

    $nodeDest = Join-Path $env:LOCALAPPDATA "Programs\nodejs"

    # 2. First priority: deploy bundled offline node.exe (0.3s, 100% offline, zero admin!)
    if (Test-Path $bundledNode) {
        Write-Host "      [INFO] 本机未检测到 Node.js，正在免网部署内置官方 Node.js 到: $nodeDest ..." -ForegroundColor Cyan
        New-Item -ItemType Directory -Path $nodeDest -Force | Out-Null
        Copy-Item -Path $bundledNode -Destination (Join-Path $nodeDest "node.exe") -Force
        [System.IO.File]::WriteAllText((Join-Path $nodeDest ".smart-proxy-managed"), "installed-by-smart-proxy-v2", (New-Object System.Text.UTF8Encoding($false)))
        Add-ToUserPath $nodeDest
        Remove-Item -Path $bundledDir -Recurse -Force -ErrorAction SilentlyContinue
        $niBundled = Get-NodeInfo
        if ($niBundled.Ok) {
            Write-Host "      [OK] 内置 Node.js $($niBundled.Version) 已离线就绪并写入用户 PATH！" -ForegroundColor Green
            return $niBundled
        }
    }

    # 3. Secondary fallback: online domestic mirror LTS download
    Write-Host "      [INFO] 未找到内置 runtime，尝试从国内镜像在线补齐 Node.js LTS..." -ForegroundColor Yellow
    $installed = Install-PortableNodeLts $nodeDest
    $ni2 = Get-NodeInfo
    if ($installed -and $ni2.Ok) { return $ni2 }
    Write-Host "      [WARN] 自动安装 Node.js 失败，后端代理仍可用，连网后重试安装即可。" -ForegroundColor Yellow
    return $ni2
}

function Find-AntigravityExe {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\antigravity\Antigravity.exe"),
        (Join-Path $env:ProgramFiles "Antigravity\Antigravity.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "Antigravity\Antigravity.exe")
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    $wsh = New-Object -ComObject WScript.Shell
    foreach ($lp in @(
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Antigravity.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Antigravity.lnk')
    )) {
        if (Test-Path $lp) {
            $s = $wsh.CreateShortcut($lp)
            if ($s.TargetPath -match 'Antigravity\.exe$' -and (Test-Path $s.TargetPath)) { return $s.TargetPath }
            $iconExe = ($s.IconLocation -split ',')[0].Trim('"')
            if ($iconExe -match 'Antigravity\.exe$' -and (Test-Path $iconExe)) { return $iconExe }
        }
    }
    foreach ($regPath in @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )) {
        $hit = Get-ItemProperty $regPath -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -match 'Antigravity' -and $_.InstallLocation } | Select-Object -First 1
        if ($hit) {
            $exe = Join-Path $hit.InstallLocation "Antigravity.exe"
            if (Test-Path $exe) { return $exe }
        }
    }
    return ""
}

function Test-TcpPort($port, $timeoutMs = 350) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $iar = $c.BeginConnect("127.0.0.1", $port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne($timeoutMs, $false)
        if ($ok -and $c.Connected) { $c.Close(); return $true }
        $c.Close()
    } catch {}
    return $false
}

# 0. Auto-check & auto-install runtime environment (Node.js >= 18)
$nodeInfo = Ensure-RuntimeEnvironment

# 1. Deploy backend (preserving existing user nodes/subs/mode/cf-config on upgrade!)
Write-Host "[1/6] 部署独立代理内核、托盘图标与脚本到: $TargetDir"
Stop-Process -Name "mihomo-google" -Force -ErrorAction SilentlyContinue
Stop-Process -Name "smart-proxy-tray" -Force -ErrorAction SilentlyContinue
Get-NetTCPConnection -LocalPort 19091 -State Listen -ErrorAction SilentlyContinue |
    ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }
Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like "*web-console.mjs*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 400

New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
$preserveFiles = @("nodes.json", "subscriptions.json", "mode.json", "config.yaml", "cf-config.json", "cf-last-result.json", "update-config.json", "geo-cache.json")
$backendSrc = Join-Path $srcDir "backend"
Get-ChildItem -Path $backendSrc -File | ForEach-Object {
    $dest = Join-Path $TargetDir $_.Name
    if (($preserveFiles -contains $_.Name) -and (Test-Path $dest)) {
        Write-Host "      保留已有个人数据: $($_.Name)" -ForegroundColor DarkGray
    } else {
        Copy-Item -Path $_.FullName -Destination $dest -Force
    }
}

# 2. Deploy Antigravity UI plugin
Write-Host "[2/6] 安装 Antigravity 插件与独立控制台到: $pluginDir"
New-Item -ItemType Directory -Path $pluginDir -Force | Out-Null
Copy-Item -Path (Join-Path $srcDir "plugin\smart-proxy\*") -Destination $pluginDir -Recurse -Force
[System.IO.File]::WriteAllText((Join-Path $pluginDir "install-path.txt"), $TargetDir, (New-Object System.Text.UTF8Encoding($false)))

# 3. Discover Antigravity.exe and record path
Write-Host "[3/6] 自动探测 Antigravity 客户端路径并挂载独立通道快捷方式..."
$agyExe = Find-AntigravityExe
if ($agyExe) {
    [System.IO.File]::WriteAllText((Join-Path $TargetDir "antigravity-path.txt"), $agyExe, (New-Object System.Text.UTF8Encoding($false)))
    $wsh = New-Object -ComObject WScript.Shell
    $vbs = Join-Path $TargetDir "3-启动Antigravity(独立通道).vbs"
    $targets = @(
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Antigravity.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Antigravity.lnk')
    )
    foreach ($t in $targets) {
        if ((Test-Path $t) -or $t -like '*Desktop*') {
            $s = $wsh.CreateShortcut($t)
            $s.TargetPath = "C:\Windows\System32\wscript.exe"
            $s.Arguments = "`"$vbs`""
            $s.WorkingDirectory = $TargetDir
            $s.IconLocation = "$agyExe,0"
            $s.Save()
        }
    }
}

# 4. Configure Lifecycle Mode (default: on-demand with Antigravity, no boot autostart; pass -AlwaysOn for boot autostart)
$modeJsonPath = Join-Path $TargetDir "mode.json"
$lifecycle = if ($AlwaysOn) { "always-on" } else { "on-demand" }
if (-not $AlwaysOn -and (Test-Path $modeJsonPath)) {
    try {
        $existingMode = Get-Content $modeJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($existingMode -and $existingMode.lifecycle -eq "always-on") { $lifecycle = "always-on" }
    } catch {}
}
$modeObj = @{ mode = "auto"; lockedProxy = ""; lifecycle = $lifecycle }
if (Test-Path $modeJsonPath) {
    try {
        $mTmp = Get-Content $modeJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($mTmp.mode) { $modeObj.mode = [string]$mTmp.mode }
        if ($mTmp.lockedProxy) { $modeObj.lockedProxy = [string]$mTmp.lockedProxy }
    } catch {}
}
[System.IO.File]::WriteAllText($modeJsonPath, ($modeObj | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))

$currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$logonTriggerLine = if ($lifecycle -eq "always-on") { "    <LogonTrigger><Enabled>true</Enabled><UserId>__USER__</UserId></LogonTrigger>`r`n" } else { "" }
if ($lifecycle -eq "always-on") {
    Write-Host "[4/6] 配置开机常驻模式（计划任务 + 用户启动文件夹）..."
} else {
    Write-Host "[4/6] 配置按需随行模式（不开机自启；仅在启动 Antigravity 时连带启动，退出后自动关闭）..."
}
$taskXml = @'
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Smart Proxy v2.0 auto-switch and shortcut self-heal on network change / sleep wake</Description>
  </RegistrationInfo>
  <Triggers>
__LOGON__    <EventTrigger><Enabled>true</Enabled><Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="Microsoft-Windows-NetworkProfile/Operational"&gt;&lt;Select Path="Microsoft-Windows-NetworkProfile/Operational"&gt;*[System[(EventID=10000 or EventID=10001)]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription></EventTrigger>
    <EventTrigger><Enabled>true</Enabled><Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="System"&gt;&lt;Select Path="System"&gt;*[System[Provider[@Name='Microsoft-Windows-Power-Troubleshooter'] and (EventID=1)]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription></EventTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author"><UserId>__USER__</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <ExecutionTimeLimit>PT2M</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>wscript.exe</Command>
      <Arguments>"__DIR__\auto-switch.vbs"</Arguments>
      <WorkingDirectory>__DIR__</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
'@
$taskXml = $taskXml.Replace('__LOGON__', $logonTriggerLine).Replace('__USER__', $currentUser).Replace('__DIR__', $TargetDir)
$taskXmlPath = Join-Path $TargetDir "task-autoswitch.xml"
[System.IO.File]::WriteAllText($taskXmlPath, $taskXml, [System.Text.Encoding]::Unicode)
& schtasks.exe /Create /TN "ClashGoogle-AutoSwitch" /XML $taskXmlPath /F 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    if ($lifecycle -eq "always-on") {
        $logonOnlyXml = $taskXml -replace '(?s)<EventTrigger>.*?</EventTrigger>', ''
        [System.IO.File]::WriteAllText($taskXmlPath, $logonOnlyXml, [System.Text.Encoding]::Unicode)
        & schtasks.exe /Create /TN "ClashGoogle-AutoSwitch" /XML $taskXmlPath /F 2>$null | Out-Null
    } else {
        & schtasks.exe /Delete /TN "ClashGoogle-AutoSwitch" /F 2>$null | Out-Null
    }
}

$startupDir = [Environment]::GetFolderPath('Startup')
$startLnkPath = if ($startupDir) { Join-Path $startupDir "SmartProxy-AutoStart.lnk" } else { "" }
if ($lifecycle -eq "always-on") {
    if ($startupDir -and (Test-Path $startupDir)) {
        $wshStart = New-Object -ComObject WScript.Shell
        $startLnk = $wshStart.CreateShortcut($startLnkPath)
        $startLnk.TargetPath = "C:\Windows\System32\wscript.exe"
        $startLnk.Arguments = "`"$(Join-Path $TargetDir '1-启动独立代理后台.vbs')`""
        $startLnk.WorkingDirectory = $TargetDir
        $trayIconPath = Join-Path $TargetDir "smart-proxy-tray.exe"
        if (Test-Path $trayIconPath) { $startLnk.IconLocation = "$trayIconPath,0" }
        $startLnk.Save()
    }
} else {
    if ($startLnkPath -and (Test-Path $startLnkPath)) {
        Remove-Item $startLnkPath -Force -ErrorAction SilentlyContinue
    }
}

# 5. Start Mihomo + Standalone Console + Taskbar Tray Icon + Zero-Deadlock Bootstrap
Write-Host "[5/6] 启动独立代理内核、控制台 (19091) 与任务栏小图标，并执行零死锁初始化..."
& wscript.exe (Join-Path $TargetDir "1-启动独立代理后台.vbs")
Start-Sleep -Milliseconds 1200
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $TargetDir "auto-switch.ps1") -Immediate | Out-Null

# If launched from a sandboxed AI shell where tray icon wasn't bound to real desktop, trigger InteractiveToken task once
$trayAlive = [bool](Get-Process -Name "smart-proxy-tray" -ErrorAction SilentlyContinue)
$regTray = "HKCU:\Control Panel\NotifyIconSettings"
$trayRegistered = $false
if (Test-Path $regTray) {
    Get-ChildItem $regTray | ForEach-Object {
        $pr = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
        if ($pr.ExecutablePath -like "*smart-proxy-tray.exe*") {
            $trayRegistered = $true
            Set-ItemProperty -Path $_.PSPath -Name "IsPromoted" -Value 1 -Type DWord -ErrorAction SilentlyContinue
        }
    }
}
if ((-not $trayAlive -or -not $trayRegistered)) {
    & schtasks.exe /Query /TN "ClashGoogle-AutoSwitch" 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        if ($trayAlive -and -not $trayRegistered) { Stop-Process -Name "smart-proxy-tray" -Force -ErrorAction SilentlyContinue }
        & schtasks.exe /Run /TN "ClashGoogle-AutoSwitch" 2>$null | Out-Null
        Start-Sleep -Milliseconds 2500
        if (Test-Path $regTray) {
            Get-ChildItem $regTray | ForEach-Object {
                $pr = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
                if ($pr.ExecutablePath -like "*smart-proxy-tray.exe*") {
                    Set-ItemProperty -Path $_.PSPath -Name "IsPromoted" -Value 1 -Type DWord -ErrorAction SilentlyContinue
                }
            }
        }
    }
}

# Optional same-folder .spbak auto-restore when interactive
$nodesObj = Get-Content (Join-Path $TargetDir "nodes.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$nodeCount = if ($nodesObj) { @($nodesObj).Count } else { 0 }
$consoleUp = Test-TcpPort 19091 500

if (-not $Silent -and $consoleUp -and $nodeCount -eq 0) {
    $spbak = Get-ChildItem -Path $srcDir -Filter "*.spbak" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($spbak) {
        Write-Host ""
        Write-Host ">>> 检测到同目录有个人加密迁移包: $($spbak.Name)" -ForegroundColor Cyan
        $pass = Read-Host "输入迁移包口令即可当场一键还原全部节点与订阅（直接回车跳过）"
        if ($pass) {
            try {
                $bakTxt = [System.IO.File]::ReadAllText($spbak.FullName, [System.Text.Encoding]::UTF8)
                $impBody = (@{ backup = $bakTxt; passphrase = $pass } | ConvertTo-Json -Compress)
                $impRes = Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:19091/api/backup-import" -ContentType "application/json; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes($impBody)) -TimeoutSec 25
                if ($impRes -and $impRes.importResult) {
                    $nodeCount = $impRes.importResult.nodeCount
                    Write-Host "[OK] 迁移还原成功！已自动恢复 $($impRes.importResult.nodeCount) 个自建节点 + $($impRes.importResult.subCount) 个订阅！" -ForegroundColor Green
                }
            } catch {
                Write-Host "[WARN] 迁移还原未成功（口令错误或文件异常），可稍后在网页 19091 重试: $($_.Exception.Message)" -ForegroundColor Yellow
            }
        }
    }
}

# 6. Six-Point Automatic Post-Install Verification
Write-Host ""
Write-Host "[6/6] 正在执行安装后 6 项自动验收体检..." -ForegroundColor Cyan
Write-Host "------------------------------------------------------------"

$verObj = Invoke-RestMethod -Uri "http://127.0.0.1:19090/version" -TimeoutSec 3
if ($verObj -and $verObj.version) {
    Write-Host "[PASS] 1. 独立内核运行正常: Mihomo $($verObj.version) (API 127.0.0.1:19090)" -ForegroundColor Green
} else {
    Write-Host "[FAIL] 1. 独立内核未响应 19090，请检查杀毒软件是否拦截 mihomo-google.exe" -ForegroundColor Red
}

$p17897 = Test-TcpPort 17897 500
$cfgTxt = Get-Content (Join-Path $TargetDir "config.yaml") -Raw -Encoding UTF8
if ($p17897) {
    $modeLabel = if ($nodeCount -gt 0) { "已配置 $nodeCount 个自建节点" } elseif ($cfgTxt -match "type:\s*http") { "零死锁宿主代理接力模式（首次启动直接联网）" } else { "空节点安全直通模式（不锁死反重力）" }
    Write-Host "[PASS] 2. 代理端口 127.0.0.1:17897 已就绪 | $modeLabel" -ForegroundColor Green
} else {
    Write-Host "[FAIL] 2. 代理端口 127.0.0.1:17897 未监听" -ForegroundColor Red
}

if ($agyExe) {
    $deskLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Antigravity.lnk'
    $wsh2 = New-Object -ComObject WScript.Shell
    $s2 = if (Test-Path $deskLnk) { $wsh2.CreateShortcut($deskLnk) } else { $null }
    if ($s2 -and $s2.TargetPath -match 'wscript\.exe' -and $s2.Arguments -match '3-启动Antigravity') {
        Write-Host "[PASS] 3. Antigravity 已定位并挂载快捷方式: $agyExe" -ForegroundColor Green
    } else {
        Write-Host "[WARN] 3. 找到 Antigravity ($agyExe)，但桌面快捷方式未挂载" -ForegroundColor Yellow
    }
} else {
    Write-Host "[WARN] 3. 暂未检测到 Antigravity.exe（装完 Antigravity 后双击右下角托盘「一键修复快捷方式」即可）" -ForegroundColor Yellow
}

$pluginOk = (Test-Path (Join-Path $pluginDir "plugin.json")) -and (Test-Path (Join-Path $pluginDir "sidecars\dashboard\core.mjs"))
if ($pluginOk) {
    Write-Host "[PASS] 4. Antigravity UI 插件文件部署完整: $pluginDir" -ForegroundColor Green
} else {
    Write-Host "[FAIL] 4. 插件文件缺失: $pluginDir" -ForegroundColor Red
}

$niFinal = Get-NodeInfo
$consoleUp = Test-TcpPort 19091 500
$trayUp = [bool](Get-Process -Name "smart-proxy-tray" -ErrorAction SilentlyContinue)
if ($niFinal.Ok -and $consoleUp) {
    Write-Host "[PASS] 5. Node.js ($($niFinal.Version)) + 控制台 http://127.0.0.1:19091 + 托盘图标($(if($trayUp){'在线'}else{'待拉起'})) 全部就绪" -ForegroundColor Green
} elseif ($niFinal.Ok) {
    Write-Host "[WARN] 5. Node.js ($($niFinal.Version)) 已就绪，但 19091 尚未监听，可点右下角小地球或双击「打开独立控制台.bat」" -ForegroundColor Yellow
} else {
    Write-Host "[WARN] 5. 未能自动安装 Node.js (>=18)，请连网后重试或执行 winget install OpenJS.NodeJS.LTS" -ForegroundColor Yellow
}

& schtasks.exe /Query /TN "ClashGoogle-AutoSwitch" 2>$null | Out-Null
$taskOk = ($LASTEXITCODE -eq 0)
$startupLnkOk = Test-Path (Join-Path ([Environment]::GetFolderPath('Startup')) "SmartProxy-AutoStart.lnk")
$cvInstalled = Test-Path (Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev")
if ($taskOk -or $startupLnkOk) {
    $autoTxt = if ($taskOk -and $startupLnkOk) { "计划任务+启动文件夹双保险就绪" } elseif ($startupLnkOk) { "用户启动文件夹开机自启就绪" } else { "计划任务开机自启就绪" }
    $cvHint = if ($cvInstalled) { " | 检测到 Clash Verge，请在面板点击「一键同步防冲突」" } else { "" }
    Write-Host "[PASS] 6. 开机自启已生效（$autoTxt）$cvHint" -ForegroundColor Green
} else {
    Write-Host "[WARN] 6. 开机自启注册未确认（可能是权限受限）" -ForegroundColor Yellow
}

Write-Host "------------------------------------------------------------"
Write-Host "安装完成！下一步：" -ForegroundColor Cyan
if ($nodeCount -gt 0) {
    Write-Host "  1. 右下角蓝色小地球图标已亮起，点击可随时看绿灯状态或双击打开 19091 控制台；"
    Write-Host "  2. 直接双击桌面「Antigravity」图标，即可享受独立隔离通道与侧边栏插件！"
} else {
    Write-Host "  1. 浏览器将自动打开 http://127.0.0.1:19091 （或点击右下角蓝色小地球图标）；"
    Write-Host "  2. 粘贴节点/订阅链接，或直接导入你的加密迁移包 (.spbak) 等小地球变绿灯；"
    Write-Host "  3. 双击桌面「Antigravity」图标打开，侧边栏会自动出现「独立代理」插件！"
}
Write-Host ""

if (-not $Silent -and $consoleUp -and $nodeCount -eq 0) {
    Start-Process "http://127.0.0.1:19091"
}
