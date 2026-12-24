param(
    [string]$BaseDir = ""
)
$ErrorActionPreference = "SilentlyContinue"

if (-not $BaseDir) {
    $BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path
}

$mihomoExe = Join-Path $BaseDir "mihomo-google.exe"
if (-not (Test-Path $mihomoExe)) {
    exit 1
}

Stop-Process -Name "mihomo-google" -Force -ErrorAction SilentlyContinue
for ($i = 0; $i -lt 15; $i++) {
    if (-not (Get-Process -Name "mihomo-google" -ErrorAction SilentlyContinue)) { break }
    Start-Sleep -Milliseconds 200
}
Start-Sleep -Milliseconds 200
Start-Process -FilePath $mihomoExe -ArgumentList @("-d", $BaseDir) -WorkingDirectory $BaseDir -WindowStyle Hidden
