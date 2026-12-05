@echo off
rem Removes the AIDA64 Panel Keeper scheduled task.
rem Add -Purge to also delete the install folder and its logs.
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1" %*
if errorlevel 1 pause
