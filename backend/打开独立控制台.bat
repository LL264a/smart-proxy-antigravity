@echo off
chcp 65001 >nul
setlocal
for %%F in ("%~dp01-*.vbs") do wscript.exe "%%~fF"
timeout /t 1 /nobreak >nul
start "" "http://127.0.0.1:19091"
