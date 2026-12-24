param(
    [switch]$Immediate,
    [switch]$RepairShortcutsOnly
)
$ErrorActionPreference = "SilentlyContinue"
Remove-Item Env:HTTP_PROXY,Env:HTTPS_PROXY,Env:ALL_PROXY,Env:NO_PROXY -ErrorAction SilentlyContinue

$baseDir = $PSScriptRoot
if (-not $baseDir) { $baseDir = "D:\Clash-Google" }
$logFile = Join-Path $baseDir "auto-switch.log"

function Write-Log($msg) {
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    Add-Content -Path $logFile -Value "[$ts] $msg" -Encoding UTF8
    $lines = @(Get-Content $logFile -Encoding UTF8)
    if ($lines.Count -gt 200) {
        $lines | Select-Object -Last 150 | Set-Content -Path $logFile -Encoding UTF8
    }
}

function Find-AntigravityExe {
    $pathFile = Join-Path $baseDir "antigravity-path.txt"
    if (Test-Path $pathFile) {
        $saved = (Get-Content $pathFile -Raw -Encoding UTF8).Trim()
        if ($saved -and (Test-Path $saved)) { return $saved }
    }
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\antigravity\Antigravity.exe"),
        (Join-Path $env:ProgramFiles "Antigravity\Antigravity.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "Antigravity\Antigravity.exe")
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) {
            [System.IO.File]::WriteAllText($pathFile, $c, (New-Object System.Text.UTF8Encoding($false)))
            return $c
        }
    }
    # Check existing shortcuts or uninstall registry
    $wsh = New-Object -ComObject WScript.Shell
    $lnkPaths = @(
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Antigravity.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Antigravity.lnk')
    )
    foreach ($lp in $lnkPaths) {
        if (Test-Path $lp) {
            $s = $wsh.CreateShortcut($lp)
            if ($s.TargetPath -match 'Antigravity\.exe$' -and (Test-Path $s.TargetPath)) {
                [System.IO.File]::WriteAllText($pathFile, $s.TargetPath, (New-Object System.Text.UTF8Encoding($false)))
                return $s.TargetPath
            }
            $iconExe = ($s.IconLocation -split ',')[0].Trim('"')
            if ($iconExe -match 'Antigravity\.exe$' -and (Test-Path $iconExe)) {
                [System.IO.File]::WriteAllText($pathFile, $iconExe, (New-Object System.Text.UTF8Encoding($false)))
                return $iconExe
            }
        }
    }
    return ""
}

function Repair-AgyShortcuts {
    $agy = Find-AntigravityExe
    $vbs = Join-Path $baseDir "3-启动Antigravity(独立通道).vbs"
    if (-not (Test-Path $vbs)) { return "未找到启动脚本" }

    $wsh = New-Object -ComObject WScript.Shell
    $targets = @(
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Antigravity.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Antigravity.lnk')
    )
    $repaired = 0
    foreach ($t in $targets) {
        $exists = Test-Path $t
        $needFix = $false
        if ($exists) {
            $cur = $wsh.CreateShortcut($t)
            if (($cur.TargetPath -notmatch 'wscript\.exe$') -or ($cur.Arguments -notmatch '3-启动Antigravity')) {
                $needFix = $true
            }
        } elseif ($t -like '*Desktop*') {
            $needFix = $true
        }
        if ($needFix) {
            $s = $wsh.CreateShortcut($t)
            $s.TargetPath = "C:\Windows\System32\wscript.exe"
            $s.Arguments = "`"$vbs`""
            $s.WorkingDirectory = $baseDir
            if ($agy -and (Test-Path $agy)) { $s.IconLocation = "$agy,0" }
            $s.Save()
            $repaired++
        }
    }
    if ($repaired -gt 0) {
        Write-Log "[快捷方式自愈] 检测到 Antigravity 更新覆盖或缺失，已自动恢复 $repaired 处独立通道挂载"
        return "已修复 $repaired 处 Antigravity 快捷方式"
    }
    return "桌面与开始菜单快捷方式均已正确挂载（无需修复）"
}

if ($RepairShortcutsOnly) {
    $msg = Repair-AgyShortcuts
    Write-Output $msg
    exit 0
}

# Prevent duplicate concurrent runs on bursty Windows network/wake events.
# When invoked with -Immediate (user launching Antigravity), wait for any in-flight wake/net refresh
# instead of exiting early before the proxy is ready.
$mutex = New-Object System.Threading.Mutex($false, "Global\ClashGoogleAutoSwitchLock")
$hasLock = $false
try {
    $waitMs = if ($Immediate) { 15000 } else { 0 }
    try {
        $hasLock = $mutex.WaitOne($waitMs, $false)
    } catch [System.Threading.AbandonedMutexException] {
        $hasLock = $true
    }
    if (-not $hasLock) { exit 0 }

    # Always keep shortcuts mounted even in on-demand mode when Antigravity is closed
    Repair-AgyShortcuts | Out-Null

    # In on-demand lifecycle mode (default), background network/wake triggers must NOT launch proxy when Antigravity is closed
    if (-not $Immediate) {
        $lifecycle = "on-demand"
        $modePathEarly = Join-Path $baseDir "mode.json"
        if (Test-Path $modePathEarly) {
            try {
                $mEarly = Get-Content $modePathEarly -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($mEarly -and $mEarly.lifecycle) { $lifecycle = [string]$mEarly.lifecycle }
            } catch {}
        }
        if ($lifecycle -ne "always-on") {
            $agyAlive = [bool](Get-Process -Name "Antigravity" -ErrorAction SilentlyContinue)
            if (-not $agyAlive) {
                exit 0
            }
        }
    }
    function Test-TcpPort($port, $timeoutMs = 300) {
        try {
            $c = New-Object System.Net.Sockets.TcpClient
            $iar = $c.BeginConnect("127.0.0.1", $port, $null, $null)
            $ok = $iar.AsyncWaitHandle.WaitOne($timeoutMs, $false)
            if ($ok -and $c.Connected) { $c.Close(); return $true }
            $c.Close()
        } catch {}
        return $false
    }

    function Invoke-MihomoReq($method, $uri, $jsonBody = $null, $timeoutSec = 4) {
        try {
            $req = [System.Net.HttpWebRequest]::Create($uri)
            $req.Method = $method
            $req.Timeout = $timeoutSec * 1000
            $req.ReadWriteTimeout = $timeoutSec * 1000
            $req.Proxy = $null
            if ($null -ne $jsonBody -and $jsonBody -ne "") {
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($jsonBody)
                $req.ContentType = "application/json; charset=utf-8"
                $req.ContentLength = $bytes.Length
                $st = $req.GetRequestStream()
                $st.Write($bytes, 0, $bytes.Length)
                $st.Close()
            }
            $resp = $req.GetResponse()
            $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $txt = $sr.ReadToEnd()
            $sr.Close()
            $resp.Close()
            if ($txt -and $txt.Trim()) { return ($txt | ConvertFrom-Json) }
            return @{}
        } catch {}
        return $null
    }

    function Invoke-MihomoJson($uri, $timeoutSec = 4) {
        return (Invoke-MihomoReq "GET" $uri $null $timeoutSec)
    }

    function Test-ProxyGoogle204($port, $timeoutSec = 3) {
        $code = & curl.exe -o NUL -s --max-time $timeoutSec -x "http://127.0.0.1:$port" --ssl-no-revoke -w "%{http_code}" "https://www.google.com/generate_204"
        return ($code -eq "204")
    }

    function Detect-HostProxyPort {
        try {
            $reg = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
            if ($reg -and $reg.ProxyEnable -eq 1 -and $reg.ProxyServer) {
                if ($reg.ProxyServer -match '(?:https?://)?(?:127\.0\.0\.1|localhost):(\d+)') {
                    $p = [int]$Matches[1]
                    if ($p -gt 0 -and $p -ne 17897 -and (Test-TcpPort $p 300) -and (Test-ProxyGoogle204 $p 3)) { return $p }
                }
            }
        } catch {}
        foreach ($p in @(7897, 7890, 10809, 10808, 2081, 7891)) {
            if ((Test-TcpPort $p 250) -and (Test-ProxyGoogle204 $p 3)) { return $p }
        }
        return 0
    }

    function Ensure-ZeroDeadlockBootstrap {
        $nodesFile = Join-Path $baseDir "nodes.json"
        $subsFile  = Join-Path $baseDir "subscriptions.json"
        $hasNodes = $false
        $hasSubs  = $false
        if (Test-Path $nodesFile) {
            $nRaw = Get-Content $nodesFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($nRaw -and @($nRaw).Count -gt 0) { $hasNodes = $true }
        }
        if (Test-Path $subsFile) {
            $sRaw = Get-Content $subsFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($sRaw -and (@($sRaw | Where-Object { $_.enabled -and $_.url }).Count -gt 0)) { $hasSubs = $true }
        }
        if ($hasNodes -or $hasSubs) { return $false }

        $hostPort = Detect-HostProxyPort
        if ($hostPort -le 0) { return $false }

        $cfgFile = Join-Path $baseDir "config.yaml"
        $relayYaml = @"
# Generated by Smart Proxy v2.0 (Zero-Deadlock Host Relay)
mixed-port: 17897
bind-address: 127.0.0.1
allow-lan: false
mode: rule
log-level: warning
ipv6: false
unified-delay: true
tcp-concurrent: true
external-controller: 127.0.0.1:19090

profile:
  store-selected: true

tun:
  enable: false

dns:
  enable: true
  ipv6: false
  default-nameserver:
    - https://223.5.5.5/dns-query
    - https://1.12.12.12/dns-query
  proxy-server-nameserver:
    - https://223.5.5.5/dns-query
    - https://1.12.12.12/dns-query
  nameserver:
    - https://223.5.5.5/dns-query
    - https://223.6.6.6/dns-query
    - https://1.12.12.12/dns-query

proxies:
  - name: "🔄 宿主代理接力"
    type: http
    server: 127.0.0.1
    port: $hostPort

proxy-groups:
  - name: "Google专线"
    type: select
    proxies:
      - "🔄 宿主代理接力"
      - "DIRECT"

rules:
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - MATCH,Google专线
"@
        [System.IO.File]::WriteAllText($cfgFile, $relayYaml, (New-Object System.Text.UTF8Encoding($false)))
        $cfgBody = (@{ path = $cfgFile } | ConvertTo-Json -Compress)
        Invoke-MihomoReq "PUT" "http://127.0.0.1:19090/configs?force=true" $cfgBody 5 | Out-Null
        Write-Log "[首次零死锁] 尚未导入节点，已自动接力宿主代理 127.0.0.1:$hostPort 保障首次顺畅启动"
        return $true
    }

    function Wait-IPv4Ready($maxSec = 15) {
        for ($i = 0; $i -lt $maxSec; $i++) {
            $gw = Get-NetIPConfiguration -ErrorAction SilentlyContinue |
                Where-Object {
                    $_.IPv4DefaultGateway -ne $null -and
                    $_.InterfaceAlias -notmatch "Meta|Wintun|Clash|SmartProxy|VMware|Loopback" -and
                    $_.IPv4Address.IPAddress -notlike "169.254.*"
                } | Select-Object -First 1
            if ($gw) {
                return "$($gw.InterfaceAlias) ($($gw.IPv4Address[0].IPAddress) -> GW $($gw.IPv4DefaultGateway[0].NextHop))"
            }
            Start-Sleep -Seconds 1
        }
        return "timeout"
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

    function Ensure-StandaloneConsole {
        if (-not (Test-TcpPort 19091 250)) {
            $consoleJs = Join-Path $env:USERPROFILE ".gemini\config\plugins\smart-proxy\sidecars\dashboard\web-console.mjs"
            $nodeExe = Find-NodeExe
            if ($nodeExe -and (Test-Path $consoleJs)) {
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $nodeExe
                $psi.Arguments = "`"$consoleJs`""
                $psi.UseShellExecute = $false
                $psi.CreateNoWindow = $true
                $psi.EnvironmentVariables["SMART_PROXY_BASE_DIR"] = $baseDir
                [System.Diagnostics.Process]::Start($psi) | Out-Null
            }
        }
        $trayExe = Join-Path $baseDir "smart-proxy-tray.exe"
        if ((Test-Path $trayExe) -and -not (Get-Process -Name "smart-proxy-tray" -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath $trayExe -WorkingDirectory $baseDir -ErrorAction SilentlyContinue
        }
    }

    function Has-ConfiguredUpstreams {
        $nodesFile = Join-Path $baseDir "nodes.json"
        $subsFile  = Join-Path $baseDir "subscriptions.json"
        if (Test-Path $nodesFile) {
            try {
                $nRaw = Get-Content $nodesFile -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($nRaw -and @($nRaw).Count -gt 0) { return $true }
            } catch {}
        }
        if (Test-Path $subsFile) {
            try {
                $sRaw = Get-Content $subsFile -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($sRaw -and (@($sRaw | Where-Object { $_.enabled -and $_.url }).Count -gt 0)) { return $true }
            } catch {}
        }
        return $false
    }

    function Apply-ManualLockIfNeeded {
        $modeFileLocal = Join-Path $baseDir "mode.json"
        if (Test-Path $modeFileLocal) {
            try {
                $mLocal = Get-Content $modeFileLocal -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($mLocal.mode -eq "manual" -and $mLocal.lockedProxy) {
                    $apiUrlLocal = "http://127.0.0.1:19090/proxies/Google%E4%B8%93%E7%BA%BF"
                    $lockBodyLocal = (@{ name = [string]$mLocal.lockedProxy } | ConvertTo-Json -Compress)
                    Invoke-MihomoReq "PUT" $apiUrlLocal $lockBodyLocal 4 | Out-Null
                    return [string]$mLocal.lockedProxy
                }
            } catch {}
        }
        return ""
    }

    function Wait-MihomoReady($maxWaitSec = 10) {
        $deadline = (Get-Date).AddSeconds($maxWaitSec)
        while ((Get-Date) -lt $deadline) {
            $v = Invoke-MihomoJson "http://127.0.0.1:19090/version" 1
            if ($v -and $v.version -and (Test-TcpPort 17897 250)) {
                return $true
            }
            Start-Sleep -Milliseconds 300
        }
        return $false
    }

    function Restart-MihomoClean {
        $useTunTask = $false
        $modeFile = Join-Path $baseDir "mode.json"
        if (Test-Path $modeFile) {
            try {
                $mObj = Get-Content $modeFile -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($mObj -and $mObj.tunMode -eq $true) {
                    & schtasks.exe /Query /TN ClashGoogle-Tun 2>$null | Out-Null
                    if ($LASTEXITCODE -eq 0) { $useTunTask = $true }
                }
            } catch {}
        }
        if ($useTunTask) {
            & schtasks.exe /Run /TN ClashGoogle-Tun 2>$null | Out-Null
        } else {
            Stop-Process -Name "mihomo-google" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 400
            Start-Process -FilePath (Join-Path $baseDir "mihomo-google.exe") -ArgumentList @("-d", $baseDir) -WindowStyle Hidden
        }
        return (Wait-MihomoReady 14)
    }

    function Ensure-MihomoHealthy($onNetChange = $false) {
        $proc = Get-Process -Name "mihomo-google" -ErrorAction SilentlyContinue | Select-Object -First 1
        $ready = $false
        if ($proc) {
            $v = Invoke-MihomoJson "http://127.0.0.1:19090/version" 2
            if ($v -and $v.version -and (Test-TcpPort 17897 250)) {
                $ready = $true
            } else {
                # Do not prematurely kill a freshly spawned mihomo-google.exe during cold start (e.g. after reboot/hibernate)
                $ageSec = 999
                try { $ageSec = ((Get-Date) - $proc.StartTime).TotalSeconds } catch {}
                if ($ageSec -lt 12) {
                    $ready = Wait-MihomoReady 10
                }
            }
        }
        if (-not $ready) {
            Restart-MihomoClean | Out-Null
            return "restarted"
        }
        if ($onNetChange) {
            Invoke-MihomoReq "DELETE" "http://127.0.0.1:19090/connections" $null 2 | Out-Null
            $cfgBody = (@{ path = (Join-Path $baseDir "config.yaml") } | ConvertTo-Json -Compress)
            Invoke-MihomoReq "PUT" "http://127.0.0.1:19090/configs?force=true" $cfgBody 4 | Out-Null
            Wait-MihomoReady 5 | Out-Null
            Apply-ManualLockIfNeeded | Out-Null
            $code = & curl.exe -o NUL -s --max-time 5 -x http://127.0.0.1:17897 --ssl-no-revoke -w "%{http_code}" "https://www.google.com/generate_204"
            if ($code -ne "204") {
                Restart-MihomoClean | Out-Null
                Apply-ManualLockIfNeeded | Out-Null
                return "restarted-after-fail"
            }
            return "hot-reloaded"
        }
        return "ok"
    }

    function Test-BestFromList($list) {
        $bestName = ""
        $bestDelay = 99999
        foreach ($c in $list) {
            $enc = [uri]::EscapeDataString($c)
            $r = Invoke-MihomoJson "http://127.0.0.1:19090/proxies/$enc/delay?timeout=3800&url=https%3A%2F%2Fwww.google.com%2Fgenerate_204" 5
            if ($r -and $r.delay -gt 0 -and $r.delay -lt $bestDelay) {
                $bestDelay = $r.delay
                $bestName = $c
            }
        }
        if ($bestName) { return @{ Name = $bestName; Delay = $bestDelay } }
        return $null
    }

    function Select-BestTieredNode {
        $tier1 = @()
        $tier2 = @()

        $nodesFile = Join-Path $baseDir "nodes.json"
        if (Test-Path $nodesFile) {
            $raw = Get-Content $nodesFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $nList = if ($raw) { @($raw) } else { @() }
            foreach ($n in $nList) {
                $nm = [string]$n.name
                if (-not $nm) { continue }
                if ($nm -match "ESA|西雅图|Seattle|US|美|CF|xrcf|xr$") {
                    $tier1 += $nm
                } else {
                    $tier2 += $nm
                }
            }
            if ($tier1.Count -eq 0 -and $tier2.Count -gt 0) {
                $tier1 = $tier2
                $tier2 = @()
            }
        }

        if ($tier1.Count -gt 0) {
            $pick1 = Test-BestFromList $tier1
            if ($pick1) { return @{ Name = $pick1.Name; Delay = $pick1.Delay; Tier = "自建主力" } }
        }
        if ($tier2.Count -gt 0) {
            $pick2 = Test-BestFromList $tier2
            if ($pick2) { return @{ Name = $pick2.Name; Delay = $pick2.Delay; Tier = "自建备机" } }
        }

        $allProxies = Invoke-MihomoJson "http://127.0.0.1:19090/proxies" 3
        if ($allProxies -and $allProxies.proxies.'🆘 订阅灾备') {
            Invoke-MihomoJson "http://127.0.0.1:19090/providers/proxies/sub_active/healthcheck" 6 | Out-Null
            $fbEnc = [uri]::EscapeDataString("🆘 订阅灾备")
            $fb = Invoke-MihomoJson "http://127.0.0.1:19090/proxies/$fbEnc/delay?timeout=4500&url=https%3A%2F%2Fwww.google.com%2Fgenerate_204" 6
            if ($fb -and $fb.delay -gt 0) {
                return @{ Name = "🆘 订阅灾备"; Delay = $fb.delay; Tier = "灾备订阅兜底" }
            }
        }

        if ($tier1.Count -gt 0) { return @{ Name = $tier1[0]; Delay = 0; Tier = "默认保底" } }
        if ($allProxies -and $allProxies.proxies.'🔄 宿主代理接力') {
            return @{ Name = "🔄 宿主代理接力"; Delay = 0; Tier = "宿主代理接力" }
        }
        return @{ Name = "DIRECT"; Delay = 0; Tier = "待导入节点" }
    }

    $netInfo = ""
    $healthAction = "ok"
    if (-not $Immediate) {
        Start-Sleep -Seconds 2
        $netInfo = Wait-IPv4Ready 15
        & ipconfig.exe /flushdns | Out-Null
        $healthAction = Ensure-MihomoHealthy $true
    } else {
        $healthAction = Ensure-MihomoHealthy $false
        # Even if mihomo survived hibernate/sleep, verify the tunnel isn't stuck on stale sockets/DNS
        if ($healthAction -eq "ok" -and (Has-ConfiguredUpstreams)) {
            if (-not (Test-ProxyGoogle204 17897 2)) {
                $netInfo = Wait-IPv4Ready 10
                & ipconfig.exe /flushdns | Out-Null
                $healthAction = Ensure-MihomoHealthy $true
            }
        } elseif ($healthAction -eq "restarted" -and (Has-ConfiguredUpstreams)) {
            # Ensure freshly started core passes ready check after cold boot/hibernate
            Wait-MihomoReady 5 | Out-Null
        }
    }

    # P0: Ensure standalone browser console (19091) + Watchdog is alive
    Ensure-StandaloneConsole

    # P0: Zero-deadlock host proxy relay when no nodes/subs configured yet
    if (Ensure-ZeroDeadlockBootstrap) {
        Write-Output "首次零死锁接力模式已激活"
        exit 0
    }

    $modeFile = Join-Path $baseDir "mode.json"
    if (Test-Path $modeFile) {
        $mObj = Get-Content $modeFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($mObj.mode -eq "manual" -and $mObj.lockedProxy) {
            $apiUrl = "http://127.0.0.1:19090/proxies/Google%E4%B8%93%E7%BA%BF"
            $lockBody = (@{ name = [string]$mObj.lockedProxy } | ConvertTo-Json -Compress)
            Invoke-MihomoReq "PUT" $apiUrl $lockBody 4 | Out-Null
            $prefix = if ($netInfo) { "切网/唤醒($healthAction, $netInfo) -> " } else { "" }
            Write-Log "${prefix}手动锁定模式 -> 保持锁定节点 [$($mObj.lockedProxy)]"
            Write-Output "${prefix}手动锁定模式 -> [$($mObj.lockedProxy)]"
            exit 0
        }
    }

    $best = Select-BestTieredNode
    $targetProxy = $best.Name
    $prefix = if ($netInfo) { "切网/唤醒($healthAction, $netInfo) -> " } else { "智能选优 -> " }
    $reason = "${prefix}$($best.Tier) [$targetProxy] ($($best.Delay)ms)"

    $apiUrl = "http://127.0.0.1:19090/proxies/Google%E4%B8%93%E7%BA%BF"
    $body = (@{ name = [string]$targetProxy } | ConvertTo-Json -Compress)
    Invoke-MihomoReq "PUT" $apiUrl $body 4 | Out-Null

    $curObj = Invoke-MihomoJson $apiUrl 3
    $nowActive = if ($curObj) { $curObj.now } else { $targetProxy }
    Write-Log "$reason | 生效: [$nowActive]"
    Write-Output "$reason | 生效: [$nowActive]"
} finally {
    if ($mutex) {
        if ($hasLock) {
            try { $mutex.ReleaseMutex() } catch {}
        }
        $mutex.Dispose()
    }
}
