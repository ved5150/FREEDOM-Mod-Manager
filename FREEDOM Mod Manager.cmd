@echo off
title FREEDOM Mod Manager
cd /d "%~dp0"
if not exist data mkdir data
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\fmm.ps1"
if errorlevel 1 (
  echo.
  echo FREEDOM Mod Manager stopped with the error above.
  pause
)
