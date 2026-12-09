@echo off
chcp 65001 >nul
echo stop > "%~dp0tray-exit.signal"
taskkill /F /IM mihomo-google.exe >nul 2>&1
powershell.exe -NoProfile -Command "Get-NetTCPConnection -LocalPort 19091 -State Listen -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }" >nul 2>&1
timeout /t 2 /nobreak >nul
taskkill /F /IM smart-proxy-tray.exe >nul 2>&1
del /f /q "%~dp0tray-exit.signal" >nul 2>&1
echo Smart Proxy backend stopped.
timeout /t 1 >nul
