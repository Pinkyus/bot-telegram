<#
    arranque-automatico.ps1

    Hace que el bot se levante solo al iniciar sesion en Windows.
    Usa la carpeta de Inicio: no necesita permisos de administrador y se
    deshace borrando un archivo.
#>

$ErrorActionPreference = 'Stop'

$Inicio = [Environment]::GetFolderPath('Startup')
$Lanzador = Join-Path $Inicio 'ClaudeTelegramBot.cmd'
$Bot = Join-Path $PSScriptRoot 'claude-telegram-bot.ps1'

if (-not (Test-Path $Bot)) {
    Write-Host ""
    Write-Host "  No encuentro claude-telegram-bot.ps1 junto a este archivo." -ForegroundColor Red
    Write-Host ""
    exit 1
}

$instalado = Test-Path $Lanzador

Write-Host ""
Write-Host "  Arranque automatico del bot" -ForegroundColor Cyan
Write-Host ""
if ($instalado) {
    $modo = if ((Get-Content $Lanzador -Raw) -match 'Hidden') { 'oculto' } else { 'minimizado' }
    Write-Host "  Estado: ACTIVADO ($modo)" -ForegroundColor Yellow
    Write-Host "  Archivo: $Lanzador" -ForegroundColor DarkGray
} else {
    Write-Host "  Estado: desactivado" -ForegroundColor Green
    Write-Host "  Hoy el bot solo corre mientras tengas su ventana abierta." -ForegroundColor DarkGray
}
Write-Host ""

if ($instalado) {
    Write-Host "  1) Quitar el arranque automatico" -ForegroundColor White
    Write-Host "  2) Dejarlo como esta" -ForegroundColor White
    Write-Host ""
    if ((Read-Host "  Opcion [1/2]") -eq '1') {
        Remove-Item $Lanzador -Force
        Write-Host ""
        Write-Host "  Quitado. El bot ya no arrancara solo." -ForegroundColor Green
        Write-Host "  (el que este corriendo ahora sigue hasta que lo cierres)" -ForegroundColor DarkGray
    } else {
        Write-Host "  Sin cambios." -ForegroundColor DarkGray
    }
    Write-Host ""
    exit 0
}

Write-Host "  El bot quedara escuchando Telegram desde que enciendas la PC," -ForegroundColor White
Write-Host "  sin que tengas que abrir nada." -ForegroundColor White
Write-Host ""
Write-Host "  1) Minimizado  - hay un icono en la barra de tareas. RECOMENDADO." -ForegroundColor White
Write-Host "                   Siempre sabes si esta corriendo y lo cierras de un clic." -ForegroundColor DarkGray
Write-Host "  2) Oculto      - sin ninguna senal visible." -ForegroundColor White
Write-Host "                   Solo se para con /stop desde Telegram o el Administrador" -ForegroundColor DarkGray
Write-Host "                   de tareas. No sabras a simple vista que esta activo." -ForegroundColor DarkGray
Write-Host "  3) Cancelar" -ForegroundColor White
Write-Host ""

$op = Read-Host "  Opcion [1/2/3]"
if ($op -eq '3' -or -not $op) { Write-Host "  Cancelado." -ForegroundColor Yellow; Write-Host ""; exit 0 }
if ($op -notin @('1', '2')) { Write-Host "  Opcion no valida." -ForegroundColor Red; exit 1 }

$estilo = if ($op -eq '2') { 'Hidden' } else { 'Minimized' }

# cmd.exe lee el .cmd en la codepage OEM, asi que una "o" con tilde en la ruta
# (Automatizacion) llega rota y el arranque falla en silencio. Usamos la ruta
# corta 8.3, que es ASCII puro.
$rutaBot = $Bot
try {
    $fso = New-Object -ComObject Scripting.FileSystemObject
    $corta = $fso.GetFile($Bot).ShortPath
    if ($corta) { $rutaBot = $corta }
} catch { }

@"
@echo off
rem Arranca el bot de Telegram al iniciar sesion en Windows.
rem Para quitarlo: borra este archivo, o corre arranque-automatico.ps1
start "" powershell -NoProfile -WindowStyle $estilo -ExecutionPolicy Bypass -File "$rutaBot"
"@ | Out-File $Lanzador -Encoding ascii -Force

Write-Host ""
Write-Host "  Activado en modo $estilo." -ForegroundColor Green
Write-Host "  Arrancara en tu proximo inicio de sesion." -ForegroundColor Green
Write-Host ""
Write-Host "  Para quitarlo: vuelve a correr este archivo y elige 1," -ForegroundColor DarkGray
Write-Host "  o borra $Lanzador" -ForegroundColor DarkGray
Write-Host ""
Write-Host "  OJO: no dejes dos bots corriendo a la vez. Si ahora tienes uno" -ForegroundColor Yellow
Write-Host "  abierto a mano, cierralo antes de reiniciar; Telegram no deja que" -ForegroundColor Yellow
Write-Host "  dos procesos lean los mensajes del mismo bot." -ForegroundColor Yellow
Write-Host ""
