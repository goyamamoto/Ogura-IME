@echo off
rem Uninstalls the Ogura preview (asks to run as administrator).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
pause
