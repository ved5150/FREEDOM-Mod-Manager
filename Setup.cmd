@echo off
title FREEDOM Mod Manager Setup
cd /d "%~dp0"
echo Opening the setup window...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\setup.ps1"
if errorlevel 1 pause
