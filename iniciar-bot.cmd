@echo off
title Claude Code - bot de Telegram
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0claude-telegram-bot.ps1"
echo.
echo El bot se detuvo. Pulsa una tecla para cerrar.
pause >nul
