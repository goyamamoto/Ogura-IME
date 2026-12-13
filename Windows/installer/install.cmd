@echo off
rem Installs the Ogura preview (asks to run as administrator). Run from the package folder.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
pause
