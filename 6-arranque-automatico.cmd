@echo off
title Arranque automatico del bot
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0arranque-automatico.ps1"
echo.
pause
