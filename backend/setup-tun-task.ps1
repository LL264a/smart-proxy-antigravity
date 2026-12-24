param(
    [string]$BaseDir = ""
)
$ErrorActionPreference = "Stop"

if (-not $BaseDir) {
    $BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList @(
        "-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden",
        "-File", "`"$PSCommandPath`"", "-BaseDir", "`"$BaseDir`""
    )
    exit $LASTEXITCODE
}

$vbsPath = Join-Path $BaseDir "start-tun-core.vbs"
if (-not (Test-Path $vbsPath)) {
    throw "start-tun-core.vbs not found in $BaseDir"
}

$taskName = "ClashGoogle-Tun"
$userId = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

$action = New-ScheduledTaskAction -Execute "wscript.exe" -Argument "`"$vbsPath`"" -WorkingDirectory $BaseDir
$principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -ExecutionTimeLimit (New-TimeSpan -Seconds 0)

Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings `
    -Description "Smart Proxy v2.0 elevated Mihomo launcher for Google/YouTube TUN mode" -Force | Out-Null
