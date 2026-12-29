@echo off
chcp 65001 >nul
echo stop > "%~dp0tray-exit.signal"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$rp='HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'; $p=Get-ItemProperty -Path $rp -Name AutoConfigURL -ErrorAction SilentlyContinue; if($p -and ([string]$p.AutoConfigURL) -like 'http://127.0.0.1:19091/gemini.pac*'){ Remove-ItemProperty -Path $rp -Name AutoConfigURL -ErrorAction SilentlyContinue; try{ Add-Type -MemberDefinition '[DllImport(\"wininet.dll\",SetLastError=true)] public static extern bool InternetSetOption(IntPtr h,int o,IntPtr b,int l);' -Name W -Namespace S -ErrorAction SilentlyContinue | Out-Null; [S.W]::InternetSetOption([IntPtr]::Zero,39,[IntPtr]::Zero,0)|Out-Null; [S.W]::InternetSetOption([IntPtr]::Zero,37,[IntPtr]::Zero,0)|Out-Null }catch{} }" >nul 2>&1
taskkill /F /IM mihomo-google.exe >nul 2>&1
powershell.exe -NoProfile -Command "Get-NetTCPConnection -LocalPort 19091 -State Listen -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }" >nul 2>&1
timeout /t 2 /nobreak >nul
taskkill /F /IM smart-proxy-tray.exe >nul 2>&1
del /f /q "%~dp0tray-exit.signal" >nul 2>&1
echo Smart Proxy backend stopped.
timeout /t 1 >nul
