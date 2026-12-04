@echo off
title Paso 2 - Configurar el bot de Telegram
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0instalar.ps1"
echo.
pause
