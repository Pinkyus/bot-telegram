@echo off
title Paso 3 - Autorizar mi Telegram
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0mi-id.ps1"
echo.
pause
