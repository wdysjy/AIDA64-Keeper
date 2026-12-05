@echo off
rem Re-calibrates the keeper: stop, drag the window where you want it, press Enter.
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0learn.ps1" %*
if errorlevel 1 (
  echo.
  echo Calibration failed - read the messages above.
  pause
)
