@echo off
title Permisos del bot
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0permisos-totales.ps1"
echo.
pause
