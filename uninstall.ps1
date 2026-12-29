param([switch]$Silent)
$ErrorActionPreference = "SilentlyContinue"

$pluginDir = Join-Path $env:USERPROFILE ".gemini\config\plugins\smart-proxy"
$targetDir = ""
$pathFile = Join-Path $pluginDir "install-path.txt"
if (Test-Path $pathFile) { $targetDir = (Get-Content $pathFile -Raw -Encoding UTF8).Trim() }
if (-not $targetDir) {
    if (Test-Path "D:\Clash-Google") { $targetDir = "D:\Clash-Google" }
    else { $targetDir = Join-Path $env:LOCALAPPDATA "Clash-Google" }
}

Write-Host "[1/4] 停止独立代理内核、控制台与任务栏托盘图标..."
$regInet = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
try {
    $pacProp = Get-ItemProperty -Path $regInet -Name AutoConfigURL -ErrorAction SilentlyContinue
    if ($pacProp -and ([string]$pacProp.AutoConfigURL) -like "http://127.0.0.1:19091/gemini.pac*") {
        Remove-ItemProperty -Path $regInet -Name AutoConfigURL -ErrorAction SilentlyContinue
        Add-Type -MemberDefinition '[DllImport("wininet.dll", SetLastError=true)] public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);' -Name WinInetUn -Namespace SpPac -ErrorAction SilentlyContinue | Out-Null
        [SpPac.WinInetUn]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
        [SpPac.WinInetUn]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
    }
} catch {}
Stop-Process -Name "mihomo-google" -Force -ErrorAction SilentlyContinue
Stop-Process -Name "smart-proxy-tray" -Force -ErrorAction SilentlyContinue
Get-NetTCPConnection -LocalPort 19091 -State Listen -ErrorAction SilentlyContinue |
    ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }
Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like "*web-console.mjs*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Write-Host "[2/4] 移除开机自启（计划任务与用户启动文件夹快捷方式）..."
& schtasks.exe /Delete /TN "ClashGoogle-AutoSwitch" /F 2>$null | Out-Null
& schtasks.exe /Delete /TN "ClashGoogle-CFOptimize" /F 2>$null | Out-Null
& schtasks.exe /Delete /TN "ClashGoogle-Tun" /F 2>$null | Out-Null
$startLnk = Join-Path ([Environment]::GetFolderPath('Startup')) "SmartProxy-AutoStart.lnk"
if (Test-Path $startLnk) { Remove-Item -Path $startLnk -Force -ErrorAction SilentlyContinue }

Write-Host "[3/4] 恢复桌面与开始菜单 Antigravity 原版快捷方式..."
$agyExe = ""
$agyFile = Join-Path $targetDir "antigravity-path.txt"
if (Test-Path $agyFile) {
    $saved = (Get-Content $agyFile -Raw -Encoding UTF8).Trim()
    if ($saved -and (Test-Path $saved)) { $agyExe = $saved }
}
if (-not $agyExe) {
    $def = Join-Path $env:LOCALAPPDATA "Programs\antigravity\Antigravity.exe"
    if (Test-Path $def) { $agyExe = $def }
}
if ($agyExe) {
    $wsh = New-Object -ComObject WScript.Shell
    foreach ($t in @(
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Antigravity.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Antigravity.lnk')
    )) {
        if (Test-Path $t) {
            $s = $wsh.CreateShortcut($t)
            $s.TargetPath = $agyExe
            $s.Arguments = ""
            $s.WorkingDirectory = (Split-Path $agyExe -Parent)
            $s.IconLocation = "$agyExe,0"
            $s.Save()
        }
    }
}

Write-Host "[4/4] 移除插件目录: $pluginDir"
if (Test-Path $pluginDir) { Remove-Item -Path $pluginDir -Recurse -Force -ErrorAction SilentlyContinue }

# Clean up managed offline Node.js ONLY if installed by Smart Proxy
$managedNodeDir = Join-Path $env:LOCALAPPDATA "Programs\nodejs"
if (Test-Path (Join-Path $managedNodeDir ".smart-proxy-managed")) {
    Write-Host "      同步清理内置安装的 Node.js 目录: $managedNodeDir" -ForegroundColor DarkGray
    Remove-Item -Path $managedNodeDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "卸载完成！如需彻底删除个人节点与内核目录，可手动删除: $targetDir" -ForegroundColor Green
