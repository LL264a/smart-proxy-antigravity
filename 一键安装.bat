@echo off
chcp 65001 >nul
title Smart Proxy v2.0 Installer
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
echo.
pause
