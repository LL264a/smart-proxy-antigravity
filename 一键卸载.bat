@echo off
chcp 65001 >nul
title Smart Proxy v2.0 Uninstaller
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
echo.
pause
