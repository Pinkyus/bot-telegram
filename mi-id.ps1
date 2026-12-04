<#
    mi-id.ps1

    Lee quien le ha escrito al bot y guarda su ID en la lista de autorizados.
    Evita tener que correr el instalador una segunda vez.

    Antes de usarlo: cierra la ventana del bot si esta abierta, y escribele
    cualquier cosa a tu bot desde Telegram.
#>

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$DataDir    = Join-Path $env:LOCALAPPDATA 'ClaudeTelegramBot'
$ConfigPath = Join-Path $DataDir 'config.json'

if (-not (Test-Path $ConfigPath)) {
    Write-Host ""
    Write-Host "  No hay config.json. Corre primero 2-configurar-bot.cmd" -ForegroundColor Red
    Write-Host ""
    exit 1
}

$cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$tk  = [string]$cfg.botToken

if (-not $tk -or $tk -like '*PEGA_AQUI*') {
    Write-Host ""
    Write-Host "  Falta el token del bot." -ForegroundColor Red
    Write-Host "  Consiguelo con @BotFather (/newbot) y ponlo con 2-configurar-bot.cmd" -ForegroundColor Yellow
    Write-Host ""
    exit 1
}

$api = "https://api.telegram.org/bot$tk"

try {
    $me = Invoke-RestMethod "$api/getMe" -TimeoutSec 20
    Write-Host ""
    Write-Host "  Bot: @$($me.result.username)" -ForegroundColor Green
} catch {
    Write-Host ""
    Write-Host "  No pude conectar con Telegram. Revisa el token." -ForegroundColor Red
    Write-Host "  $($_.Exception.Message)" -ForegroundColor DarkGray
    Write-Host ""
    exit 1
}

Write-Host ""
Write-Host "  Buscando quien le ha escrito..." -ForegroundColor Cyan

$gente = @{}

# --- Fuente 1: los mensajes pendientes en Telegram.
# Si el bot esta corriendo, ya se los llevo y esto viene vacio.
try {
    $upd = Invoke-RestMethod "$api/getUpdates?timeout=0" -TimeoutSec 30
    foreach ($u in $upd.result) {
        $m = $u.message
        if (-not $m -or -not $m.from) { continue }
        $id = [int64]$m.from.id
        if (-not $gente.ContainsKey($id)) {
            $partes = @($m.from.first_name, $m.from.last_name) | Where-Object { $_ }
            $nom = ($partes -join ' ').Trim()
            if (-not $nom) { $nom = '(sin nombre)' }
            $gente[$id] = [pscustomobject]@{
                Id      = $id
                Nombre  = $nom
                Usuario = if ($m.from.username) { "@$($m.from.username)" } else { '(sin usuario)' }
                Fuente  = 'Telegram'
            }
        }
    }
} catch {
    Write-Host "  (Telegram no dio mensajes: el bot esta corriendo y ya los leyo)" -ForegroundColor DarkGray
}

# --- Fuente 2: el log del bot, que anota a quien ignoro.
$logFile = Join-Path $DataDir 'bot.log'
if (Test-Path $logFile) {
    $hits = Select-String -Path $logFile -Pattern 'Ignorado mensaje de (\d+) \(([^)]*)\)' -AllMatches -ErrorAction SilentlyContinue
    foreach ($h in $hits) {
        foreach ($m in $h.Matches) {
            $id = [int64]$m.Groups[1].Value
            $us = $m.Groups[2].Value
            if (-not $gente.ContainsKey($id)) {
                $gente[$id] = [pscustomobject]@{
                    Id      = $id
                    Nombre  = '(visto en el log)'
                    Usuario = if ($us) { "@$us" } else { '(sin usuario)' }
                    Fuente  = 'log del bot'
                }
            }
        }
    }
}

if ($gente.Count -eq 0) {
    Write-Host ""
    Write-Host "  No encontre a nadie automaticamente." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Dos formas de conseguir tu ID:" -ForegroundColor White
    Write-Host "   1. Escribele /id al bot en Telegram; te responde con el numero." -ForegroundColor White
    Write-Host "   2. Miralo en la ventana del bot: dice 'Ignorado mensaje de <numero>'." -ForegroundColor White
    Write-Host ""
    $manual = Read-Host "  Escribe tu ID aqui (Enter para salir)"
    if ($manual -match '^\d+$') {
        $gente[[int64]$manual] = [pscustomobject]@{
            Id = [int64]$manual; Nombre = '(escrito a mano)'; Usuario = ''; Fuente = 'manual'
        }
    } else {
        Write-Host "  Cancelado." -ForegroundColor Yellow
        exit 0
    }
}

$lista = @($gente.Values)
Write-Host ""
Write-Host "  Le han escrito:" -ForegroundColor White
for ($i = 0; $i -lt $lista.Count; $i++) {
    Write-Host ("   {0}) {1}  {2}   ID: {3}   [{4}]" -f ($i + 1), $lista[$i].Nombre, $lista[$i].Usuario, $lista[$i].Id, $lista[$i].Fuente)
}

$actuales = @()
if ($cfg.allowedUserIds) { $actuales = @($cfg.allowedUserIds | ForEach-Object { [int64]$_ }) }
if ($actuales.Count) {
    Write-Host ""
    Write-Host "  Ya autorizados: $($actuales -join ', ')" -ForegroundColor DarkGray
}

Write-Host ""
if ($lista.Count -eq 1) {
    $sel = $lista[0]
    Write-Host "  Autorizo a $($sel.Nombre) $($sel.Usuario) (ID $($sel.Id))?" -ForegroundColor Cyan
    $r = Read-Host "  [s/n]"
    if ($r -notmatch '^[sSyY]') { Write-Host "  Cancelado." -ForegroundColor Yellow; exit 0 }
    $elegidos = @($sel.Id)
} else {
    Write-Host "  Autoriza SOLO los tuyos. Cualquiera que este en la lista" -ForegroundColor Yellow
    Write-Host "  podra controlar esta PC." -ForegroundColor Yellow
    $r = Read-Host "  Numeros a autorizar, separados por coma (Enter = cancelar)"
    if (-not $r) { Write-Host "  Cancelado." -ForegroundColor Yellow; exit 0 }
    $elegidos = @()
    foreach ($n in ($r -split ',')) {
        $n = $n.Trim()
        if ($n -match '^\d+$') {
            $idx = [int]$n - 1
            if ($idx -ge 0 -and $idx -lt $lista.Count) { $elegidos += $lista[$idx].Id }
        }
    }
    if (-not $elegidos.Count) { Write-Host "  No entendi la seleccion." -ForegroundColor Red; exit 1 }
}

$final = @($actuales + $elegidos | Select-Object -Unique)
$cfg.allowedUserIds = $final
$cfg | ConvertTo-Json -Depth 6 | Out-File $ConfigPath -Encoding utf8 -Force

Write-Host ""
Write-Host "  Guardado. Autorizados ahora: $($final -join ', ')" -ForegroundColor Green
Write-Host "  Arranca el bot con iniciar-bot.cmd" -ForegroundColor Green
Write-Host ""
