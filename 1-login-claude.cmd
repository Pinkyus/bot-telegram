@echo off
title Paso 1 - Loguear Claude Code
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0login-claude.ps1"
echo.
pause
