<#
    permisos-totales.ps1

    Interruptor entre dos formas de trabajar:

      LIMITADO  - Claude edita archivos pero no ejecuta comandos ni navega.
                  Para soltarlo hay que escribir /sudo <frase> en Telegram,
                  y dura 15 minutos.

      TOTAL     - Claude hace cualquier cosa en la PC, siempre, sin pedir nada
                  ni preguntar la frase.
#>

$ErrorActionPreference = 'Stop'

$ConfigPath = Join-Path $env:LOCALAPPDATA 'ClaudeTelegramBot\config.json'
if (-not (Test-Path $ConfigPath)) {
    Write-Host ""
    Write-Host "  No encuentro la configuracion. Corre 2-configurar-bot.cmd primero." -ForegroundColor Red
    Write-Host ""
    exit 1
}

$cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json

$esTotal = ($cfg.permissionMode -eq 'bypassPermissions')

Write-Host ""
Write-Host "  Permisos del bot" -ForegroundColor Cyan
Write-Host ""
if ($esTotal) {
    Write-Host "  Estado actual: TOTAL" -ForegroundColor Yellow
    Write-Host "  Claude ejecuta lo que sea en esta PC, sin pedir permiso." -ForegroundColor DarkGray
} else {
    Write-Host "  Estado actual: LIMITADO ($($cfg.permissionMode))" -ForegroundColor Green
    Write-Host "  Edita archivos, pero no ejecuta comandos ni navega." -ForegroundColor DarkGray
    if ($cfg.sudo.enabled) {
        Write-Host "  Se puede soltar por 15 min con /sudo <frase> desde Telegram." -ForegroundColor DarkGray
    }
}
Write-Host ""

if ($esTotal) {
    Write-Host "  1) Volver a LIMITADO (recuperar la proteccion con frase)" -ForegroundColor White
    Write-Host "  2) Dejarlo como esta" -ForegroundColor White
    Write-Host ""
    $op = Read-Host "  Opcion [1/2]"
    if ($op -ne '1') { Write-Host "  Sin cambios." -ForegroundColor DarkGray; Write-Host ""; exit 0 }

    $cfg.permissionMode = 'acceptEdits'
    if ($cfg.sudo) { $cfg.sudo.enabled = $true }
    $cfg | ConvertTo-Json -Depth 6 | Out-File $ConfigPath -Encoding utf8 -Force
    Write-Host ""
    Write-Host "  Listo. Vuelve a estar limitado, con /sudo disponible." -ForegroundColor Green
    Write-Host "  Reinicia el bot para que tome el cambio." -ForegroundColor Green
    Write-Host ""
    exit 0
}

# ------------------------------------------------------- pasar a TOTAL
Write-Host "  Vas a activar permisos TOTALES y permanentes." -ForegroundColor Yellow
Write-Host ""
Write-Host "  Que significa:" -ForegroundColor White
Write-Host "   - Claude ejecuta comandos, navega y modifica lo que quiera," -ForegroundColor Gray
Write-Host "     en cualquier carpeta a la que llegue, sin preguntarte." -ForegroundColor Gray
Write-Host "   - Se desactiva la frase de /sudo: ya no hara falta." -ForegroundColor Gray
Write-Host "   - Lo unico que protege tu PC pasa a ser tu cuenta de Telegram." -ForegroundColor Gray
Write-Host "     Quien entre ahi, entra aqui." -ForegroundColor Gray
Write-Host ""
Write-Host "  Esto es reversible: corre este mismo archivo y elige volver." -ForegroundColor DarkGray
Write-Host ""

$conf = Read-Host "  Escribe TOTAL en mayusculas para confirmar"
if ($conf -cne 'TOTAL') {
    Write-Host "  Cancelado, no cambie nada." -ForegroundColor Yellow
    Write-Host ""
    exit 0
}

$cfg.permissionMode = 'bypassPermissions'
if ($cfg.sudo) { $cfg.sudo.enabled = $false }
$cfg | ConvertTo-Json -Depth 6 | Out-File $ConfigPath -Encoding utf8 -Force

Write-Host ""
Write-Host "  Permisos TOTALES activados." -ForegroundColor Green
Write-Host "  Reinicia el bot (cierra su ventana y abre iniciar-bot.cmd)." -ForegroundColor Green
Write-Host ""
Write-Host "  Al arrancar deberia decir:  Permisos : bypassPermissions" -ForegroundColor DarkGray
Write-Host ""
