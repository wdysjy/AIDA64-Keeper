@echo off
rem Installs / upgrades AIDA64 Panel Keeper. Will ask for administrator rights.
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
if errorlevel 1 (
  echo.
  echo Installation failed - read the messages above.
  pause
)
