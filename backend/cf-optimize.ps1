param(
    [switch]$Force,
    [string]$ApplyIp = ""
)
$ErrorActionPreference = "SilentlyContinue"
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}
Remove-Item Env:HTTP_PROXY,Env:HTTPS_PROXY,Env:ALL_PROXY,Env:NO_PROXY -ErrorAction SilentlyContinue

$baseDir       = $PSScriptRoot
if (-not $baseDir) { $baseDir = "D:\Clash-Google" }
$logFile       = Join-Path $baseDir "cf-optimize.log"
$nodesFile     = Join-Path $baseDir "nodes.json"
$cfgFile       = Join-Path $baseDir "config.yaml"
$cfCfgFile     = Join-Path $baseDir "cf-config.json"
$lastResultFile = Join-Path $baseDir "cf-last-result.json"
$mihomo        = Join-Path $baseDir "mihomo-google.exe"

$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, "Global\ClashGoogleCFOptimizeLock", [ref]$createdNew)
if (-not $createdNew) {
    Write-Output "已有优选任务正在运行，跳过本次重复执行"
    exit 0
}

function Write-Log($msg) {
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    Add-Content -Path $logFile -Value "[$ts] $msg" -Encoding UTF8
    $lines = @(Get-Content $logFile -Encoding UTF8)
    if ($lines.Count -gt 300) {
        $lines | Select-Object -Last 200 | Set-Content -Path $logFile -Encoding UTF8
    }
}

function Run-RouterSsh($routerUser, $routerIp, $shScript, $timeoutSec = 90) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes(($shScript -replace "`r`n", "`n"))
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo.FileName = "ssh"
    $p.StartInfo.Arguments = "-o BatchMode=yes -o ConnectTimeout=5 ${routerUser}@${routerIp} sh -s"
    $p.StartInfo.UseShellExecute = $false
    $p.StartInfo.RedirectStandardInput = $true
    $p.StartInfo.RedirectStandardOutput = $true
    $p.StartInfo.RedirectStandardError = $true
    $p.StartInfo.CreateNoWindow = $true
    $p.Start() | Out-Null
    $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $p.StandardInput.Close()
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutSec * 1000)) {
        try { $p.Kill() } catch {}
        return @{ Ok = $false; Out = ""; Err = "SSH timeout" }
    }
    return @{ Ok = ($p.ExitCode -eq 0); Out = $outTask.Result; Err = $errTask.Result }
}

function Is-AtHome($routerIp) {
    if (-not $routerIp) { return $false }
    $gw = Get-NetIPConfiguration -ErrorAction SilentlyContinue |
        Where-Object { $_.IPv4DefaultGateway -ne $null -and $_.IPv4DefaultGateway.NextHop -contains $routerIp }
    return [bool]$gw
}

function Is-ValidCfIp($ip) {
    if ($ip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return $false }
    if ($ip -match '^(10\.|127\.|192\.168\.|169\.254\.|198\.18\.|0\.|224\.|240\.)') { return $false }
    return $true
}

function Invoke-LocalJsonReq($method, $url, $jsonBody, $timeoutMs = 6000) {
    $req = [System.Net.HttpWebRequest]::Create($url)
    $req.Method = $method
    $req.Proxy = $null
    $req.Timeout = $timeoutMs
    $req.ReadWriteTimeout = $timeoutMs
    if ($null -ne $jsonBody) {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($jsonBody)
        $req.ContentType = "application/json; charset=utf-8"
        $req.ContentLength = $bytes.Length
        $rs = $req.GetRequestStream()
        $rs.Write($bytes, 0, $bytes.Length)
        $rs.Close()
    }
    $resp = $req.GetResponse()
    try {
        $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        return $sr.ReadToEnd()
    } finally {
        $resp.Close()
    }
}

function Sync-RouterDynamicIp($routerUser, $routerIp, $targetIp, $fixedIp) {
    if (-not $routerIp -or -not (Is-ValidCfIp $targetIp)) { return }
    $pushSh = @'
set -e
NEW_IP="__NEW_IP__"
FIXED_IP="__FIXED_IP__"
LFILE="/etc/openclash/custom/openclash_custom_localnetwork_ipv4.list"

if [ -f "$LFILE" ]; then
  PREV_DYN=$(grep "# auto-cf-dynamic" "$LFILE" | awk '{print $1}' | cut -d/ -f1 | head -n 1)
  if [ -n "$PREV_DYN" ] && [ "$PREV_DYN" != "$NEW_IP" ] && [ "$PREV_DYN" != "$FIXED_IP" ]; then
    nft delete element inet fw4 localnetwork "{ ${PREV_DYN} }" 2>/dev/null || true
  fi
fi

nft add element inet fw4 localnetwork "{ ${NEW_IP} }" 2>/dev/null || true

if [ -f "$LFILE" ]; then
  grep -v -E "# auto-cf-(best|dynamic)" "$LFILE" > "${LFILE}.tmp"
  if ! grep -q "^${NEW_IP}/32" "${LFILE}.tmp"; then
    echo "${NEW_IP}/32  # auto-cf-dynamic" >> "${LFILE}.tmp"
  fi
  mv -f "${LFILE}.tmp" "$LFILE"
fi
echo "ROUTER_DYN_SYNC_OK:$NEW_IP (FIXED_UNTOUCHED:$FIXED_IP)"
'@
    $pushSh = $pushSh.Replace('__NEW_IP__', $targetIp).Replace('__FIXED_IP__', $fixedIp)
    $pushRes = Run-RouterSsh $routerUser $routerIp $pushSh 20
    if ($pushRes.Ok -and $pushRes.Out.Trim()) {
        Write-Log "路由器动态槽位热放行: $($pushRes.Out.Trim())"
    } else {
        Write-Log "路由器动态槽位热放行跳过 (SSH 不可用或非家庭路由)"
    }
}

function Apply-DynamicNodeIp($targetIp, $dynNode, $nodes, $nodesFile, $cfgFile, $mihomo, $baseDir) {
    $dynNode.server = $targetIp
    $nodesJson = ($nodes | ConvertTo-Json -Depth 10)
    [System.IO.File]::WriteAllText($nodesFile, $nodesJson, (New-Object System.Text.UTF8Encoding($false)))

    $cfgText = [System.IO.File]::ReadAllText($cfgFile, [System.Text.Encoding]::UTF8)
    $dynNameEsc = [regex]::Escape([string]$dynNode.name)
    $pattern = "(?ms)(-\s*name:\s*[`"']?$dynNameEsc[`"']?\s*\r?\n\s*type:\s*\w+\s*\r?\n\s*server:\s*)([^\r\n]+)"
    $newCfgText = [regex]::Replace($cfgText, $pattern, "`${1}$targetIp", 1)
    if ($newCfgText -eq $cfgText) {
        # Fallback if server is already equal to targetIp
        if ($cfgText -notmatch "(?ms)-\s*name:\s*[`"']?$dynNameEsc[`"']?") {
            throw "未在 config.yaml 中匹配到 $($dynNode.name) 节点块"
        }
    }

    $tmpCfg = Join-Path $baseDir "config.cfopt.tmp.yaml"
    [System.IO.File]::WriteAllText($tmpCfg, $newCfgText, (New-Object System.Text.UTF8Encoding($false)))
    & $mihomo -t -d $baseDir -f $tmpCfg | Out-Null
    $ok = ($LASTEXITCODE -eq 0)
    Remove-Item $tmpCfg -ErrorAction SilentlyContinue
    if (-not $ok) { return $false }

    [System.IO.File]::WriteAllText($cfgFile, $newCfgText, (New-Object System.Text.UTF8Encoding($false)))
    $reloadBody = (@{ path = $cfgFile } | ConvertTo-Json -Compress)
    try {
        Invoke-LocalJsonReq "PUT" "http://127.0.0.1:19090/configs?force=true" $reloadBody 6000 | Out-Null
    } catch {}
    try {
        Invoke-LocalJsonReq "POST" "http://127.0.0.1:19091/api/clash-verge-sync" "{}" 3000 | Out-Null
    } catch {}
    return $true
}

function Save-LastResult($obj) {
    try {
        $json = ($obj | ConvertTo-Json -Depth 6)
        [System.IO.File]::WriteAllText($lastResultFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}

try {
    # In on-demand lifecycle mode, background scheduled CF tasks should not wake up when Antigravity is closed
    if (-not $Force -and -not $ApplyIp) {
        $lifecycle = "on-demand"
        $modeFile = Join-Path $baseDir "mode.json"
        if (Test-Path $modeFile) {
            try {
                $mCfg = Get-Content $modeFile -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($mCfg -and $mCfg.lifecycle) { $lifecycle = [string]$mCfg.lifecycle }
            } catch {}
        }
        if ($lifecycle -ne "always-on") {
            $agyAlive = [bool](Get-Process -Name "Antigravity" -ErrorAction SilentlyContinue)
            if (-not $agyAlive) { exit 0 }
        }
    }

    if (-not (Test-Path $nodesFile)) { throw "未找到 nodes.json，请先添加自建 CF 节点" }
    $nodes = Get-Content $nodesFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $nodeArr = if ($nodes) { @($nodes) } else { @() }
    if ($nodeArr.Count -eq 0) { throw "nodes.json 为空，请先添加自建 CF 节点" }

    # Optional personal router & fixed-node protection config (stays local, never bundled in portable ZIP)
    $cfCfg = $null
    if (Test-Path $cfCfgFile) {
        $cfCfg = Get-Content $cfCfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
    }

    $routerIp     = if ($cfCfg -and $cfCfg.routerIp) { [string]$cfCfg.routerIp } else { "" }
    $routerUser   = if ($cfCfg -and $cfCfg.routerUser) { [string]$cfCfg.routerUser } else { "root" }
    $preferRegion = if ($cfCfg -and $cfCfg.preferRegion) { ([string]$cfCfg.preferRegion).ToUpperInvariant() } else { "US" }
    $usColos      = @(
        'SJC','SEA','LAX','SFO','PDX','SMF','LAS','PHX','DEN','SLC',
        'DFW','IAH','ORD','IAD','EWR','JFK','ATL','MIA','BOS','MSP',
        'DTW','MCI','STL','BNA','CLT','RDU','TPA','MCO','AUS','SAT',
        'SAN','OAK','OMA','IND','CMH','CLE','PIT','PHL','BUF','ORF',
        'RIC','JAX','MEM','BHM','MSY','OKC','TUL','ABQ','ELP','HNL','ANC'
    )

    # Locate fixed primary node to protect (NEVER modify it!)
    $fixedNames = if ($cfCfg -and $cfCfg.fixedNodeNames) { @($cfCfg.fixedNodeNames) } else { @() }
    $fixedNode = if ($fixedNames.Count -gt 0) { $nodeArr | Where-Object { $_.name -in $fixedNames } | Select-Object -First 1 } else { $null }
    $fixedIp   = if ($fixedNode) { [string]$fixedNode.server } elseif ($cfCfg -and $cfCfg.fixedIp) { [string]$cfCfg.fixedIp } else { "" }

    # Locate dynamic target node
    $dynNames = if ($cfCfg -and $cfCfg.dynamicNodeNames) { @($cfCfg.dynamicNodeNames) } else { @() }
    $dynNode = $null
    if ($dynNames.Count -gt 0) {
        $dynNode = $nodeArr | Where-Object { $_.name -in $dynNames } | Select-Object -First 1
    }
    if (-not $dynNode) {
        $dynNode = $nodeArr | Where-Object {
            ($_.name -match '动态|dynamic') -and ((-not $fixedNode) -or ($_.name -ne $fixedNode.name))
        } | Select-Object -First 1
    }
    if (-not $dynNode) {
        $dynNode = $nodeArr | Where-Object {
            ($_.network -eq 'ws' -or $_.server -match 'cloudflare|182682|090227|^(104\.(1[6-9]|2[0-9]|3[01])|172\.(6[4-9]|7[01])|162\.159)\.') -and
            ((-not $fixedNode) -or ($_.name -ne $fixedNode.name))
        } | Select-Object -First 1
    }
    if (-not $dynNode) {
        throw "未在 nodes.json 中找到可优选的动态 CF 节点（建议将动态节点命名为含「动态」字样）"
    }

    $sniHost = if ($cfCfg -and $cfCfg.sniHost) { [string]$cfCfg.sniHost } elseif ($dynNode.sni) { [string]$dynNode.sni } elseif ($dynNode.wsHost) { [string]$dynNode.wsHost } else { "speed.cloudflare.com" }
    $dynPort = if ($dynNode.port) { [int]$dynNode.port } else { 2053 }
    $currentDyn = [string]$dynNode.server
    $atHome = Is-AtHome $routerIp
    $envMode = if ($atHome) { "路由器WAN直测" } else { "本机直测" }

    # Direct manual IP apply mode (-ApplyIp <ip>)
    if ($ApplyIp) {
        $targetIp = $ApplyIp.Trim()
        if (-not (Is-ValidCfIp $targetIp)) {
            $errObj = [pscustomobject]@{
                ok = $false; targetNode = [string]$dynNode.name; fixedIp = $fixedIp;
                switched = $false; previousIp = $currentDyn; activeIp = $currentDyn;
                reason = "无效的 Cloudflare 公网 IPv4 地址: $targetIp"
            }
            Write-Output ($errObj | ConvertTo-Json -Compress)
            exit 0
        }
        if ($fixedIp -and $targetIp -eq $fixedIp) {
            $errObj = [pscustomobject]@{
                ok = $false; targetNode = [string]$dynNode.name; fixedIp = $fixedIp;
                switched = $false; previousIp = $currentDyn; activeIp = $currentDyn;
                reason = "[$fixedIp] 是固定主力专用 IP，请从动态候选中选择"
            }
            Write-Output ($errObj | ConvertTo-Json -Compress)
            exit 0
        }
        if ($atHome) {
            Sync-RouterDynamicIp $routerUser $routerIp $targetIp $fixedIp
        }
        $applied = Apply-DynamicNodeIp $targetIp $dynNode $nodes $nodesFile $cfgFile $mihomo $baseDir
        if (-not $applied) {
            Write-Log "手动应用 [$targetIp] 校验失败，保留原动态节点 [$currentDyn]"
            $errObj = [pscustomobject]@{
                ok = $false; targetNode = [string]$dynNode.name; fixedIp = $fixedIp;
                switched = $false; previousIp = $currentDyn; activeIp = $currentDyn;
                reason = "新配置校验失败，已保留原 IP [$currentDyn]"
            }
            Write-Output ($errObj | ConvertTo-Json -Compress)
            exit 0
        }
        $switched = ($targetIp -ne $currentDyn)
        Write-Log "手动指定 $($dynNode.name): [$currentDyn] -> [$targetIp]"

        # Preserve previous topList & test stats while updating activeIp
        $prev = $null
        if (Test-Path $lastResultFile) {
            try { $prev = Get-Content $lastResultFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
        }
        $prevTop = if ($prev -and $prev.topList) { @($prev.topList) } else { @() }
        $pickedStat = $prevTop | Where-Object { $_.IP -eq $targetIp } | Select-Object -First 1
        $outObj = [pscustomobject]@{
            ok          = $true
            atHome      = $atHome
            envMode     = if ($prev -and $prev.envMode) { [string]$prev.envMode } else { $envMode }
            testedAt    = if ($prev -and $prev.testedAt) { [string]$prev.testedAt } else { (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") }
            appliedAt   = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            targetNode  = [string]$dynNode.name
            fixedNode   = if ($fixedNode) { [string]$fixedNode.name } else { "" }
            fixedIp     = $fixedIp
            switched    = $switched
            previousIp  = $currentDyn
            activeIp    = $targetIp
            reason      = if ($switched) { "已手动切换 $($dynNode.name) 为 $targetIp" } else { "$($dynNode.name) 当前已是 $targetIp" }
            bestIp      = if ($prev -and $prev.bestIp) { [string]$prev.bestIp } else { $targetIp }
            bestPingMs  = if ($pickedStat) { [int]$pickedStat.PingMs } elseif ($prev -and $prev.bestPingMs) { [int]$prev.bestPingMs } else { 0 }
            bestSpeedMB = if ($pickedStat) { [double]$pickedStat.SpeedMB } elseif ($prev -and $prev.bestSpeedMB) { [double]$prev.bestSpeedMB } else { 0 }
            curPingMs   = if ($pickedStat) { [int]$pickedStat.PingMs } else { 0 }
            curSpeedMB  = if ($pickedStat) { [double]$pickedStat.SpeedMB } else { 0 }
            topList     = @($prevTop)
        }
        Save-LastResult $outObj
        Write-Output ($outObj | ConvertTo-Json -Depth 5 -Compress)
        exit 0
    }

    # Build candidate pool EXCLUDING fixed primary IP ($fixedIp)
    $candSet = New-Object System.Collections.Generic.List[string]
    if ((Is-ValidCfIp $currentDyn) -and ($currentDyn -ne $fixedIp)) { $candSet.Add($currentDyn) }

    $domains = @(
        "cloudflare.182682.xyz",
        "cf.090227.xyz",
        "icook.hk",
        "visa.cn",
        "shopify.com",
        "www.csgo.com",
        "time.is"
    )
    foreach ($d in $domains) {
        $recs = Resolve-DnsName $d -Type A -Server 223.5.5.5 -ErrorAction SilentlyContinue |
            Where-Object { $_.QueryType -eq 'A' } | Select-Object -ExpandProperty IPAddress
        foreach ($ip in $recs) {
            if ((Is-ValidCfIp $ip) -and ($ip -ne $fixedIp) -and (-not $candSet.Contains($ip))) {
                $candSet.Add($ip)
            }
        }
    }
    foreach ($ip in @("104.17.134.200", "104.17.138.143", "104.17.143.94", "104.17.142.232", "104.16.132.229", "104.17.2.81", "104.26.3.252", "104.18.2.161", "172.67.75.50", "162.159.135.42")) {
        if (($ip -ne $fixedIp) -and (-not $candSet.Contains($ip))) { $candSet.Add($ip) }
    }
    $candidates = @($candSet | Select-Object -First 28)
    Write-Log "开始优选 $($dynNode.name) | 环境=$envMode | 机房偏好=$preferRegion | 保护固定主力=$(if($fixedIp){$fixedIp}else{'无'}) | 当前=$currentDyn | 候选数=$($candidates.Count)"

    $results = @()
    $curIpForTest = if (Is-ValidCfIp $currentDyn) { $currentDyn } else { "" }
    $routerTested = $false
    $routerSshErr = ""

    if ($atHome) {
        $ipListStr = ($candidates -join " ")
        $remoteSh = @'
IPS="__IPS__"
CUR="__CUR__"
SNI="__SNI__"
PORT="__PORT__"
PREF="__PREF__"
US_RE="^(SJC|SEA|LAX|SFO|PDX|SMF|LAS|PHX|DEN|SLC|DFW|IAH|ORD|IAD|EWR|JFK|ATL|MIA|BOS|MSP|DTW|MCI|STL|BNA|CLT|RDU|TPA|MCO|AUS|SAT|SAN|OAK|OMA|IND|CMH|CLE|PIT|PHL|BUF|ORF|RIC|JAX|MEM|BHM|MSY|OKC|TUL|ABQ|ELP|HNL|ANC)$"

TMP_P1=/tmp/cf_p1.txt
: > "$TMP_P1"
for ip in $IPS; do
  raw=$(curl -skI --connect-timeout 2 -m 3 --resolve "${SNI}:${PORT}:${ip}" -w "\nSTAT %{http_code} %{time_connect} %{time_starttransfer}" "https://${SNI}:${PORT}/" 2>/dev/null)
  stat=$(echo "$raw" | grep '^STAT ' | tail -n 1)
  code=$(echo "$stat" | awk '{print $2}')
  tc=$(echo "$stat" | awk '{print $3}')
  ttfb=$(echo "$stat" | awk '{print $4}')
  colo=$(echo "$raw" | grep -i '^cf-ray:' | head -n 1 | sed -n 's/.*-\([A-Z]\{3\}\).*/\1/p')
  [ -z "$colo" ] && colo="---"
  if [ "$code" != "000" ] && [ -n "$ttfb" ]; then
    ttfb_ms=$(awk -v t="$ttfb" 'BEGIN{printf "%d", t*1000}')
    conn_ms=$(awk -v t="${tc:-0}" 'BEGIN{printf "%d", t*1000}')
    est_ms=$(awk -v t="$ttfb" 'BEGIN{printf "%d", (t*1000)/3 + 0.5}')
    if [ "$ttfb_ms" -gt 0 ]; then
      echo "$ttfb_ms $est_ms $conn_ms $colo $ip" >> "$TMP_P1"
    fi
  fi
done

if [ "$PREF" = "US" ]; then
  TOP_US=$(sort -n "$TMP_P1" | awk -v re="$US_RE" '$4 ~ re {print $5}' | head -n 5)
  TOP_ALL=$(sort -n "$TMP_P1" | awk '{print $5}' | head -n 5)
  TOP=$(printf "%s\n%s\n" "$TOP_US" "$TOP_ALL" | awk 'NF && !seen[$0]++' | head -n 5)
else
  TOP=$(sort -n "$TMP_P1" | head -n 5 | awk '{print $5}')
fi
TEST_LIST=$(printf "%s\n%s\n" "$CUR" "$TOP" | awk 'NF && !seen[$0]++')

for ip in $TEST_LIST; do
  row=$(awk -v target="$ip" '$5==target {print $1,$2,$3,$4; exit}' "$TMP_P1")
  ttfb_ms=$(echo "$row" | awk '{print $1}')
  est_ms=$(echo "$row" | awk '{print $2}')
  conn_ms=$(echo "$row" | awk '{print $3}')
  colo=$(echo "$row" | awk '{print $4}')
  [ -z "$ttfb_ms" ] && ttfb_ms=9999
  [ -z "$est_ms" ] && est_ms=9999
  [ -z "$conn_ms" ] && conn_ms=9999
  [ -z "$colo" ] && colo="---"
  sp=$(curl -s --http1.1 -o /dev/null --connect-timeout 3 -m 4 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36" -H "Referer: https://speed.cloudflare.com/" --resolve "speed.cloudflare.com:443:${ip}" -w "%{http_code} %{speed_download} %{size_download}" "https://speed.cloudflare.com/__down?bytes=25000000" 2>/dev/null)
  sc=$(echo "$sp" | awk '{print $1}')
  bps=$(echo "$sp" | awk '{print $2}')
  sz=$(echo "$sp" | awk '{print $3}')
  mbs=$(awk -v b="${bps:-0}" 'BEGIN{printf "%.2f", b/1048576}')
  echo "RES|${ip}|${est_ms}|${mbs}|${sc}|${sz}|${ttfb_ms}|${conn_ms}|${colo}"
done
rm -f "$TMP_P1"
'@
        $remoteSh = $remoteSh.Replace('__IPS__', $ipListStr).Replace('__CUR__', $curIpForTest).Replace('__SNI__', $sniHost).Replace('__PORT__', [string]$dynPort).Replace('__PREF__', $preferRegion)
        $sshRes = Run-RouterSsh $routerUser $routerIp $remoteSh 100
        if ($sshRes.Ok -or $sshRes.Out) {
            foreach ($line in ($sshRes.Out -split "`r?`n")) {
                if ($line -match '^RES\|([^|]+)\|(\d+)\|([\d.]+)\|(\d+)\|(\d+)\|(\d+)\|(\d+)\|([^|]*)') {
                    $results += [pscustomobject]@{
                        IP      = $Matches[1]
                        PingMs  = [int]$Matches[2]
                        SpeedMB = [double]$Matches[3]
                        Http    = [int]$Matches[4]
                        Bytes   = [long]$Matches[5]
                        TtfbMs  = [int]$Matches[6]
                        EdgeMs  = [int]$Matches[7]
                        Colo    = [string]$Matches[8]
                    }
                }
            }
            if ($results.Count -gt 0) { $routerTested = $true }
        }
        if (-not $routerTested) {
            $routerSshErr = [string]$sshRes.Err
            $errHint = ($routerSshErr -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 1)
            Write-Log "路由器 SSH 测速不可用，自动降级为本机直测 ($errHint)"
            $atHome = $false
            $envMode = "本机直测"
        }
    }

    if (-not $routerTested) {
        $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        $p1 = @()
        foreach ($ip in $candidates) {
            $raw = (& curl.exe -skI --ssl-no-revoke -A $ua --noproxy "*" --connect-timeout 2 --max-time 3 --resolve "${sniHost}:${dynPort}:${ip}" -w "`nSTAT %{http_code} %{time_connect} %{time_starttransfer}" "https://${sniHost}:${dynPort}/") -join "`n"
            $colo = if ($raw -match '(?im)^cf-ray:\s*[0-9a-f]+-([A-Z]{3})') { $Matches[1] } else { "---" }
            if ($raw -match 'STAT (\d+) ([\d.]+) ([\d.]+)') {
                $code = $Matches[1]
                $connMs = [int]([double]$Matches[2] * 1000)
                $ttfbMs = [int]([double]$Matches[3] * 1000)
                if ($code -ne "000" -and $ttfbMs -gt 0) {
                    $estMs = [int][math]::Round($ttfbMs / 3.0)
                    $p1 += [pscustomobject]@{ IP = $ip; PingMs = $estMs; TtfbMs = $ttfbMs; EdgeMs = $connMs; Colo = $colo }
                }
            }
        }
        # Transparent proxy / TUN hijack guard: local TCP SYN accepted in <15ms while TTFB is >250ms higher => intercepted!
        $hijacked = @($p1 | Where-Object { $_.EdgeMs -gt 0 -and $_.EdgeMs -lt 15 -and ($_.TtfbMs - $_.EdgeMs) -gt 250 })
        if ($p1.Count -ge 3 -and $hijacked.Count -ge [math]::Ceiling($p1.Count * 0.5)) {
            $hColos = (@($hijacked | Select-Object -ExpandProperty Colo -Unique) -join '/')
            Write-Log "检测到透明代理/TUN劫持 ($($hijacked.Count)/$($p1.Count) 个IP握手<15ms, 机房=$hColos)，拒绝写入被劫持的假优选IP，保持 $($dynNode.name) [$currentDyn]"
            $hijackReason = "检测到当前网络被透明代理/TUN 劫持（TCP握手仅1~2ms，机房=$hColos），测速结果失真；已拒绝写入，保持当前 [$currentDyn]"
            if ($routerSshErr -match 'Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED') {
                $hijackReason = "路由器 $routerIp SSH 指纹已变更导致无法走路由 WAN 直测，且本机直测被路由 OpenClash 劫持（握手<15ms，机房=$hColos）；请更新路由器 SSH 指纹后重试"
            } elseif ($routerSshErr) {
                $hijackReason = "路由器 $routerIp SSH 不可用且本机直测被路由透明代理劫持（握手<15ms，机房=$hColos），已取消更新"
            }
            $hijackObj = [pscustomobject]@{
                ok = $false; atHome = $atHome; targetNode = [string]$dynNode.name; fixedIp = $fixedIp;
                switched = $false; previousIp = $currentDyn; activeIp = $currentDyn;
                reason = $hijackReason
            }
            Write-Output ($hijackObj | ConvertTo-Json -Compress)
            exit 0
        }

        # Rank Phase-1 strictly by full origin round-trip (TtfbMs), preferring US PoPs first when $preferRegion == "US"
        if ($preferRegion -eq "US") {
            $p1Us    = @($p1 | Where-Object { $usColos -contains $_.Colo } | Sort-Object TtfbMs | Select-Object -First 5 -ExpandProperty IP)
            $p1Other = @($p1 | Where-Object { $usColos -notcontains $_.Colo } | Sort-Object TtfbMs | Select-Object -First 5 -ExpandProperty IP)
            $topIps  = @((@($p1Us) + @($p1Other)) | Select-Object -Unique -First 5)
        } else {
            $topIps = @($p1 | Sort-Object TtfbMs | Select-Object -First 5 -ExpandProperty IP)
        }
        if ($curIpForTest -and ($topIps -notcontains $curIpForTest)) { $topIps = @($curIpForTest) + $topIps }
        foreach ($ip in ($topIps | Select-Object -Unique)) {
            $latObj = $p1 | Where-Object { $_.IP -eq $ip } | Select-Object -First 1
            $estMs  = if ($latObj) { $latObj.PingMs } else { 9999 }
            $ttfbMs = if ($latObj) { $latObj.TtfbMs } else { 9999 }
            $edgeMs = if ($latObj) { $latObj.EdgeMs } else { 9999 }
            $colo   = if ($latObj) { $latObj.Colo } else { "---" }
            $sp = & curl.exe -sk --ssl-no-revoke --http1.1 -o NUL --noproxy "*" --connect-timeout 3 --max-time 5 -A $ua -H "Referer: https://speed.cloudflare.com/" --resolve "speed.cloudflare.com:443:${ip}" -w "%{http_code} %{speed_download} %{size_download}" "https://speed.cloudflare.com/__down?bytes=15000000"
            $pts = $sp -split " "
            $sc = if ($pts.Count -ge 1) { [int]$pts[0] } else { 0 }
            $bps = if ($pts.Count -ge 2) { [double]$pts[1] } else { 0 }
            $sz = if ($pts.Count -ge 3) { [long]$pts[2] } else { 0 }
            # Fallback to cdnjs.cloudflare.com if speed.cloudflare.com ever returns non-200
            if ($sc -ne 200) {
                $sp2 = & curl.exe -sk --ssl-no-revoke --http1.1 -o NUL --noproxy "*" --connect-timeout 3 --max-time 5 -A $ua --resolve "cdnjs.cloudflare.com:443:${ip}" -w "%{http_code} %{speed_download} %{size_download}" "https://cdnjs.cloudflare.com/ajax/libs/monaco-editor/0.52.0/min/vs/editor/editor.main.js"
                $pts2 = $sp2 -split " "
                if ($pts2.Count -ge 3 -and [int]$pts2[0] -eq 200) {
                    $sc = 200; $bps = [double]$pts2[1]; $sz = [long]$pts2[2]
                }
            }
            $results += [pscustomobject]@{
                IP      = $ip
                PingMs  = $estMs
                TtfbMs  = $ttfbMs
                EdgeMs  = $edgeMs
                Colo    = $colo
                SpeedMB = [math]::Round($bps / 1048576, 2)
                Http    = $sc
                Bytes   = $sz
            }
        }
    }

    $valid = @($results | Where-Object { $_.PingMs -lt 650 -and $_.Http -eq 200 -and $_.SpeedMB -gt 0.2 })
    if ($valid.Count -eq 0) {
        Write-Log "本轮未测出可用动态优选IP，保持 $($dynNode.name) [$currentDyn]"
        $failReason = "本轮未测出可用优选IP（请检查网络），保持当前 [$currentDyn]"
        if ($routerSshErr -match 'Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED') {
            $failReason = "路由器 $routerIp SSH 指纹已变更（需更新 known_hosts），且本机直测被路由透明代理拦截"
        } elseif ($routerSshErr) {
            $failReason = "路由器 $routerIp SSH 不可用且本机直测被拦截，请检查路由器 SSH 或网络"
        }
        $failObj = [pscustomobject]@{
            ok = $false; atHome = $atHome; targetNode = [string]$dynNode.name; fixedIp = $fixedIp;
            switched = $false; previousIp = $currentDyn; activeIp = $currentDyn;
            reason = $failReason
        }
        Write-Output ($failObj | ConvertTo-Json -Compress)
        exit 0
    }

    # Prioritize low real end-to-end latency to origin (30ms ~ 1 MB/s, throughput capped at 10 MB/s)
    # When $preferRegion == "US" and any US PoP succeeded, strictly rank US PoPs ahead of non-US PoPs!
    $scoreExpr = @{ Expression = { [math]::Min($_.SpeedMB, 10.0) - ($_.PingMs / 30.0) }; Descending = $true }
    if ($preferRegion -eq "US") {
        $validUs    = @($valid | Where-Object { $usColos -contains $_.Colo } | Sort-Object -Property $scoreExpr)
        $validOther = @($valid | Where-Object { $usColos -notcontains $_.Colo } | Sort-Object -Property $scoreExpr)
        $ranked = if ($validUs.Count -gt 0) { @($validUs) + @($validOther) } else { @($validOther) }
    } else {
        $ranked = @($valid | Sort-Object -Property $scoreExpr)
    }
    $best = $ranked[0]
    $curStat  = if ($curIpForTest) { $results | Where-Object { $_.IP -eq $curIpForTest } | Select-Object -First 1 } else { $null }
    $curSpeed = if ($curStat) { $curStat.SpeedMB } else { 0.0 }
    $curPing  = if ($curStat) { $curStat.PingMs } else { 9999 }
    $curColo  = if ($curStat) { [string]$curStat.Colo } else { "---" }

    $summaryLines = $ranked | ForEach-Object {
        $mark = if ($_.IP -eq $curIpForTest) { "(当前动态)" } elseif ($_.IP -eq $best.IP) { "(动态冠军)" } else { "" }
        "  $($_.IP.PadRight(16)) [$($_.Colo)] | 真实估算=$($_.PingMs)ms (回源$($_.TtfbMs)ms) | 下载=$($_.SpeedMB) MB/s $mark"
    }
    Write-Log ("$($dynNode.name) 测速排行:`n" + ($summaryLines -join "`n"))

    $shouldSwitch = $false
    $reason = ""
    if (-not $curIpForTest) {
        $shouldSwitch = $true
        $reason = "替换原公共域名($currentDyn)为实测最快独立IP"
    } elseif ($Force -and $best.IP -ne $curIpForTest) {
        $shouldSwitch = $true
        $reason = "手动强制切换至动态冠军IP [$($best.Colo)]"
    } elseif ($curPing -ge 650 -or $curSpeed -le 0.2) {
        $shouldSwitch = $true
        $reason = "当前动态IP异常/失效(${curPing}ms, ${curSpeed} MB/s)"
    } elseif ($preferRegion -eq "US" -and ($usColos -contains $best.Colo) -and ($usColos -notcontains $curColo)) {
        $shouldSwitch = $true
        $reason = "替换非美国机房($curColo)为美国机房($($best.Colo))"
    } elseif ($best.IP -ne $curIpForTest) {
        if (($curPing - $best.PingMs) -ge 30 -and $best.SpeedMB -ge ($curSpeed * 0.7)) {
            $shouldSwitch = $true
            $reason = "真实回源延迟降低>=30ms (${curPing}ms -> $($best.PingMs)ms)"
        } elseif ($best.SpeedMB -ge ($curSpeed * 1.25) -and $best.PingMs -le ($curPing + 25)) {
            $shouldSwitch = $true
            $reason = "速度提升>=25% (${curSpeed} -> $($best.SpeedMB) MB/s)"
        }
    }

    $targetIp = if ($shouldSwitch) { $best.IP } else { $curIpForTest }

    if ($atHome -and (Is-ValidCfIp $targetIp)) {
        Sync-RouterDynamicIp $routerUser $routerIp $targetIp $fixedIp
    }

    if ($shouldSwitch) {
        $applied = Apply-DynamicNodeIp $targetIp $dynNode $nodes $nodesFile $cfgFile $mihomo $baseDir
        if ($applied) {
            Write-Log "已无感更新 $($dynNode.name): [$currentDyn] -> [$targetIp] ($reason)"
        } else {
            Write-Log "新配置校验失败，保留原动态节点 [$currentDyn]"
            $shouldSwitch = $false
            $targetIp = $currentDyn
        }
    } else {
        Write-Log "$($dynNode.name) [$curIpForTest] (${curPing}ms, ${curSpeed} MB/s) 表现优秀，保持不变"
    }

    $topArr = @($ranked | Select-Object -First 5 IP, PingMs, TtfbMs, EdgeMs, Colo, SpeedMB)
    $nowStr = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $outObj = [pscustomobject]@{
        ok          = $true
        atHome      = $atHome
        envMode     = $envMode
        testedAt    = $nowStr
        appliedAt   = $nowStr
        targetNode  = [string]$dynNode.name
        fixedNode   = if ($fixedNode) { [string]$fixedNode.name } else { "" }
        fixedIp     = $fixedIp
        switched    = $shouldSwitch
        previousIp  = $currentDyn
        activeIp    = $targetIp
        reason      = if ($shouldSwitch) { $reason } elseif ($best.IP -eq $curIpForTest) { "当前动态 IP 已经是本轮测速第 1 名" } else { "当前动态 IP 未超后台防抖阈值，保持不变" }
        bestIp      = $best.IP
        bestPingMs  = $best.PingMs
        bestSpeedMB = $best.SpeedMB
        curPingMs   = $curPing
        curSpeedMB  = $curSpeed
        topList     = $topArr
    }
    Save-LastResult $outObj
    Write-Output ($outObj | ConvertTo-Json -Depth 5 -Compress)
} catch {
    $msg = $_.Exception.Message
    Write-Log "CF优选异常: $msg"
    $errObj = [pscustomobject]@{
        ok = $false; switched = $false; reason = "CF优选执行异常: $msg"
    }
    Write-Output ($errObj | ConvertTo-Json -Compress)
} finally {
    if ($mutex) { $mutex.ReleaseMutex(); $mutex.Dispose() }
}
