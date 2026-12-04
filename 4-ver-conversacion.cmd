@echo off
title Ver conversaciones del bot
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ver-conversacion.ps1"
echo.
pause
