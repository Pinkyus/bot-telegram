<#
    claude-telegram-bot.ps1  -  v2
    Puente entre un bot de Telegram y el CLI de Claude Code en esta PC.
    Sin dependencias: solo Windows PowerShell 5.1.

    Novedades v2:
      - Recibe fotos, PDFs, documentos, audio y video y se los pasa a Claude
      - Devuelve archivos por Telegram
      - Progreso en vivo mientras Claude trabaja
      - Secretos y logs fuera de OneDrive
      - /sudo con contrasena para desbloquear permisos totales

    Uso:  powershell -ExecutionPolicy Bypass -File .\claude-telegram-bot.ps1
#>

[CmdletBinding()]
param(
    [string]$ConfigPath
)

$ErrorActionPreference = 'Stop'

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.DirectoryServices.AccountManagement

# =============================================================== datos privados
# Todo lo sensible vive aqui, FUERA de OneDrive: token, log, archivos recibidos.
$DataDir = Join-Path $env:LOCALAPPDATA 'ClaudeTelegramBot'
$InboxDir = Join-Path $DataDir 'inbox'
$OutboxDir = Join-Path $DataDir 'outbox'
foreach ($d in @($DataDir, $InboxDir, $OutboxDir)) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

$logFile = Join-Path $DataDir 'bot.log'

# Start-Process -ArgumentList une los elementos con espacios SIN comillas, asi
# que cualquier argumento con espacios se parte en varios. Hay que citarlos.
function Quote-Arg {
    param([string]$a)
    if ($null -eq $a -or $a -eq '') { return '""' }
    if ($a -notmatch '[\s"]') { return $a }
    $esc = [regex]::Replace($a, '(\\*)"', '$1$1\"')   # duplicar barras antes de comilla
    $esc = [regex]::Replace($esc, '(\\+)$', '$1$1')   # y las del final
    return '"' + $esc + '"'
}
function Quote-Args {
    param([string[]]$Lista)
    return @($Lista | ForEach-Object { Quote-Arg $_ })
}

# Escribe texto en un archivo temporal como UTF-8 sin BOM (el BOM se colaria
# dentro del prompt).
function New-TempText {
    param([string]$Texto)
    $f = [IO.Path]::GetTempFileName()
    [IO.File]::WriteAllText($f, $Texto, (New-Object Text.UTF8Encoding($false)))
    return $f
}

function Write-Log {
    param([string]$Message, [string]$Color = 'Gray')
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Message
    Write-Host $line -ForegroundColor $Color
    try { Add-Content -Path $logFile -Value $line -Encoding UTF8 } catch { }
}

# Una sola instancia: Telegram solo admite un getUpdates por bot (error 409) y
# dos bots a la vez se reparten los mensajes y contestan por duplicado.
# Va despues de Write-Log a proposito: si el bot muere aqui, tiene que quedar
# escrito en bot.log, porque quien lo lanza (og, la carpeta Inicio) no ve la consola.
$script:instMutex = New-Object System.Threading.Mutex($false, 'Local\ClaudeTelegramBot')
$tengoElMutex = $false
try { $tengoElMutex = $script:instMutex.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $tengoElMutex = $true }  # el anterior murio de golpe
if (-not $tengoElMutex) {
    Write-Log "No arranco: el bot YA esta corriendo en otra ventana (mandale /stop o cierra esa)." 'Yellow'
    exit 1
}

# ================================================================ configuracion

if (-not $ConfigPath) {
    $candidates = @(
        (Join-Path $DataDir 'config.json'),
        (Join-Path $PSScriptRoot 'config.json')
    )
    foreach ($c in $candidates) { if (Test-Path $c) { $ConfigPath = $c; break } }
}

if (-not $ConfigPath -or -not (Test-Path $ConfigPath)) {
    Write-Log "No arranco: no encuentro config.json. Corre instalar.ps1." 'Red'
    exit 1
}

# Aviso si el config quedo dentro de OneDrive (el token se sincronizaria a la nube)
if ($ConfigPath -like '*OneDrive*') {
    Write-Log "AVISO: config.json esta dentro de OneDrive y el token se sincroniza a la nube." 'Yellow'
    Write-Log "Muevelo con:  .\instalar.ps1  (lo deja en $DataDir)" 'Yellow'
}

$cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json

if (-not $cfg.botToken -or $cfg.botToken -like '*PEGA_AQUI*') {
    Write-Log "No arranco: falta botToken en $ConfigPath (te lo da @BotFather)." 'Red'
    exit 1
}

# Localizar claude.exe (la carpeta cambia de nombre en cada actualizacion)
# La app de escritorio es un paquete MSIX: desde dentro de su contenedor el CLI
# se ve en %APPDATA%\Claude\claude-code, pero el bot corre FUERA y ahi esa
# carpeta no existe. La ruta real vive bajo %LOCALAPPDATA%\Packages\Claude_*.
function Find-ClaudeExe {
    $roots = @()
    # Layout nuevo (app 3.x, oct-2026): %LOCALAPPDATA%\Claude-Data\claude_<pkg>\claude-code\<version>\<hash>\claude.exe
    $datos = Join-Path $env:LOCALAPPDATA 'Claude-Data'
    if (Test-Path $datos) {
        $roots += Get-ChildItem $datos -Directory -ErrorAction SilentlyContinue |
                  ForEach-Object { Join-Path $_.FullName 'claude-code' }
    }
    # Layout viejo (app 1.x): dentro del contenedor MSIX, sin la carpeta de hash
    $pkgs = Join-Path $env:LOCALAPPDATA 'Packages'
    if (Test-Path $pkgs) {
        $roots += Get-ChildItem $pkgs -Directory -Filter 'Claude_*' -ErrorAction SilentlyContinue |
                  ForEach-Object { Join-Path $_.FullName 'LocalCache\Roaming\Claude\claude-code' }
    }
    $roots += (Join-Path $env:APPDATA 'Claude\claude-code')

    $cands = @()
    foreach ($r in $roots) {
        if (Test-Path $r) {
            $cands += Get-ChildItem $r -Directory -ErrorAction SilentlyContinue |
                      Sort-Object { try { [version]$_.Name } catch { [version]'0.0.0' } } -Descending |
                      ForEach-Object {
                          # El exe cuelga de la version, o un nivel mas abajo (carpeta de hash)
                          Join-Path $_.FullName 'claude.exe'
                          Get-ChildItem $_.FullName -Directory -ErrorAction SilentlyContinue |
                              Sort-Object LastWriteTime -Descending |
                              ForEach-Object { Join-Path $_.FullName 'claude.exe' }
                      }
        }
    }
    $cands += @(
        (Join-Path $env:LOCALAPPDATA 'Programs\claude\claude.exe'),
        (Join-Path $env:USERPROFILE '.local\bin\claude.exe')
    )
    $enPath = Get-Command claude -ErrorAction SilentlyContinue
    if ($enPath) { $cands += $enPath.Source }
    foreach ($c in $cands) { if ($c -and (Test-Path $c -PathType Leaf)) { return $c } }
    return $null
}

$claudeExe = $cfg.claudePath
if (-not $claudeExe -or -not (Test-Path $claudeExe)) { $claudeExe = Find-ClaudeExe }
if (-not $claudeExe) {
    Write-Log "No encuentro claude.exe. Pon la ruta en claudePath dentro de config.json." 'Red'
    Write-Log "Si la app de escritorio se actualizo y movio el CLI, este mensaje es la pista." 'Yellow'
    exit 1
}

$allowed = @()
if ($cfg.allowedUserIds) { $allowed = @($cfg.allowedUserIds | ForEach-Object { [int64]$_ }) }

$api        = "https://api.telegram.org/bot$($cfg.botToken)"
$fileApi    = "https://api.telegram.org/file/bot$($cfg.botToken)"
$workDir    = if ($cfg.workingDirectory -and (Test-Path $cfg.workingDirectory)) { $cfg.workingDirectory } else { $env:USERPROFILE }
$baseMode   = if ($cfg.permissionMode) { $cfg.permissionMode } else { 'acceptEdits' }
$timeoutSec = if ($cfg.timeoutSeconds) { [int]$cfg.timeoutSeconds } else { 900 }
$model      = $cfg.model
$allowShell = [bool]$cfg.allowShell
$shellTimeout = if ($cfg.shellTimeoutSeconds) { [int]$cfg.shellTimeoutSeconds } else { 120 }

# ------------------------------------------------------------------ sudo (gate)
$sudoCfg      = $cfg.sudo
$sudoEnabled  = if ($sudoCfg) { [bool]$sudoCfg.enabled } else { $false }
$sudoMethod   = if ($sudoCfg -and $sudoCfg.method) { $sudoCfg.method } else { 'windows' }
$sudoWindow   = if ($sudoCfg -and $sudoCfg.windowMinutes) { [int]$sudoCfg.windowMinutes } else { 15 }
$sudoMaxTries = if ($sudoCfg -and $sudoCfg.maxAttempts) { [int]$sudoCfg.maxAttempts } else { 5 }
$sudoUser     = if ($sudoCfg -and $sudoCfg.windowsUser) { $sudoCfg.windowsUser } else { $env:USERNAME }

$script:sudoUntil    = [datetime]::MinValue
$script:sudoFails    = 0
$script:sudoLockedTo = [datetime]::MinValue

function Test-SudoPassword {
    param([string]$Password)

    if ($sudoMethod -eq 'passphrase') {
        if (-not $sudoCfg.passphraseHash -or -not $sudoCfg.passphraseSalt) { return $false }
        $salt  = [Convert]::FromBase64String($sudoCfg.passphraseSalt)
        $kdf   = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Password, $salt, 100000)
        $hash  = [Convert]::ToBase64String($kdf.GetBytes(32))
        $kdf.Dispose()
        # Comparacion de tiempo constante
        $a = [Text.Encoding]::ASCII.GetBytes($hash)
        $b = [Text.Encoding]::ASCII.GetBytes([string]$sudoCfg.passphraseHash)
        if ($a.Length -ne $b.Length) { return $false }
        $diff = 0
        for ($i = 0; $i -lt $a.Length; $i++) { $diff = $diff -bor ($a[$i] -bxor $b[$i]) }
        return ($diff -eq 0)
    }

    # metodo 'windows': valida contra la cuenta real de esta PC
    $ctx = $null
    try {
        $ctx = New-Object System.DirectoryServices.AccountManagement.PrincipalContext('Machine', $env:COMPUTERNAME)
        return $ctx.ValidateCredentials($sudoUser, $Password)
    } catch {
        Write-Log "Error validando contrasena de Windows: $($_.Exception.Message)" 'Red'
        return $false
    } finally {
        if ($ctx) { $ctx.Dispose() }
    }
}

function Test-SudoActive { return ((Get-Date) -lt $script:sudoUntil) }

# ============================================================= API de Telegram

function Invoke-Telegram {
    param([string]$Method, [hashtable]$Payload = @{}, [int]$TimeoutSec = 70)

    $json  = $Payload | ConvertTo-Json -Depth 6 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $resp  = Invoke-WebRequest -Uri "$api/$Method" -Method Post -Body $bytes `
                               -ContentType 'application/json; charset=utf-8' `
                               -TimeoutSec $TimeoutSec -UseBasicParsing
    [Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray()) | ConvertFrom-Json
}

function Send-Reply {
    param([int64]$ChatId, [string]$Text, [int64]$ReplyTo = 0)

    if ([string]::IsNullOrWhiteSpace($Text)) { $Text = '(sin salida)' }

    $limit = 3900
    $i = 0
    $first = $null
    while ($i -lt $Text.Length) {
        $len   = [Math]::Min($limit, $Text.Length - $i)
        $chunk = $Text.Substring($i, $len)
        $i += $len
        try {
            $p = @{ chat_id = $ChatId; text = $chunk; disable_web_page_preview = $true }
            if ($ReplyTo -gt 0 -and -not $first) { $p['reply_to_message_id'] = $ReplyTo }
            $r = Invoke-Telegram -Method 'sendMessage' -Payload $p
            if (-not $first) { $first = $r.result.message_id }
        } catch {
            Write-Log "Error enviando mensaje: $($_.Exception.Message)" 'Red'
        }
    }
    return $first
}

function Send-Typing {
    param([int64]$ChatId, [string]$Action = 'typing')
    try { Invoke-Telegram -Method 'sendChatAction' -Payload @{ chat_id = $ChatId; action = $Action } | Out-Null } catch { }
}

function Edit-Status {
    param([int64]$ChatId, [int64]$MessageId, [string]$Text)
    if (-not $MessageId) { return }
    try {
        Invoke-Telegram -Method 'editMessageText' -Payload @{
            chat_id = $ChatId; message_id = $MessageId; text = $Text
        } | Out-Null
    } catch { }   # "message is not modified" y rate limits son inofensivos
}

function Remove-TgMessage {
    param([int64]$ChatId, [int64]$MessageId)
    if (-not $MessageId) { return }
    try { Invoke-Telegram -Method 'deleteMessage' -Payload @{ chat_id = $ChatId; message_id = $MessageId } | Out-Null } catch { }
}

# ------------------------------------------------------- subir y bajar archivos

function Send-File {
    param([int64]$ChatId, [string]$Path, [string]$Caption = '', [switch]$AsVoice)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Send-Reply $ChatId "No pude enviar: no existe $Path"
        return
    }
    $info = Get-Item -LiteralPath $Path
    # $DataDir guarda config.json (el token) y el log: nunca sale por Telegram,
    # salvo las carpetas donde el bot deja lo que si envia (voz, capturas de pc.py).
    # shortcut: compara rutas de texto; un nombre corto 8.3 o un enlace la esquivan.
    $dentro = { param($dir) $info.FullName.StartsWith([IO.Path]::GetFullPath($dir).TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) }
    if ((& $dentro $DataDir) -and -not ((& $dentro $OutboxDir) -or (& $dentro (Join-Path $DataDir 'capturas')))) {
        Write-Log "Bloqueado envio desde la carpeta de datos: $($info.Name)" 'Yellow'
        Send-Reply $ChatId "Ese archivo no se puede enviar."
        return
    }
    if ($info.Length -eq 0) {
        Write-Log "No envio $($info.Name): el archivo esta vacio (0 bytes)." 'Yellow'
        return
    }
    if ($info.Length -gt 49MB) {
        Send-Reply $ChatId "No pude enviar $($info.Name): pesa $([math]::Round($info.Length/1MB,1)) MB y Telegram corta en 50 MB."
        return
    }

    $ext = $info.Extension.ToLower()
    $method = 'sendDocument'; $field = 'document'; $action = 'upload_document'
    if ($ext -in @('.jpg', '.jpeg', '.png', '.webp')) { $method = 'sendPhoto'; $field = 'photo'; $action = 'upload_photo' }
    elseif ($ext -in @('.mp4', '.mov')) { $method = 'sendVideo'; $field = 'video'; $action = 'upload_video' }
    elseif ($ext -in @('.mp3', '.ogg', '.m4a', '.wav')) { $method = 'sendAudio'; $field = 'audio'; $action = 'upload_voice' }
    # Nota de voz (burbuja con play): Telegram la acepta en .ogg/opus, .mp3 o .m4a
    if ($AsVoice -and $ext -in @('.mp3', '.ogg', '.m4a')) { $method = 'sendVoice'; $field = 'voice' }

    Send-Typing -ChatId $ChatId -Action $action

    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromMinutes(10)
    $content = New-Object System.Net.Http.MultipartFormDataContent
    try {
        $bytes = [IO.File]::ReadAllBytes($info.FullName)
        $fc = New-Object System.Net.Http.ByteArrayContent -ArgumentList @(, $bytes)
        $content.Add($fc, $field, $info.Name)
        $content.Add((New-Object System.Net.Http.StringContent($ChatId.ToString())), 'chat_id')
        if ($Caption) {
            $cap = if ($Caption.Length -gt 1000) { $Caption.Substring(0, 1000) } else { $Caption }
            $content.Add((New-Object System.Net.Http.StringContent($cap, [Text.Encoding]::UTF8)), 'caption')
        }
        $resp = $client.PostAsync("$api/$method", $content).GetAwaiter().GetResult()
        if (-not $resp.IsSuccessStatusCode) {
            $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            Write-Log "Fallo subida ($method): $body" 'Red'
            Send-Reply $ChatId "No pude subir $($info.Name). Telegram dijo: $($resp.StatusCode)"
        } else {
            Write-Log "enviado: $($info.Name) ($([math]::Round($info.Length/1KB)) KB)" 'DarkGray'
        }
    } catch {
        Write-Log "Error subiendo archivo: $($_.Exception.Message)" 'Red'
        Send-Reply $ChatId "Error subiendo $($info.Name): $($_.Exception.Message)"
    } finally {
        try { $content.Dispose() } catch { }
        try { $client.Dispose() } catch { }
    }
}

# Lee un texto en voz alta (hablar.py) y lo manda como nota de voz.
function Send-Voice {
    param([int64]$ChatId, [string]$Text)
    if (-not $ttsDisponible -or -not $Text) { return }

    Send-Typing -ChatId $ChatId -Action 'record_voice'
    $txt = New-TempText $Text
    $out = Join-Path $OutboxDir ("voz-{0}-{1}.mp3" -f $ChatId, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $err = [IO.Path]::GetTempFileName()
    try {
        $a = @($ttsScript, $txt, $out); if ($ttsVoice) { $a += $ttsVoice }
        $p = Start-Process $pyExe -ArgumentList (Quote-Args $a) -NoNewWindow -PassThru -Wait `
                           -RedirectStandardOutput ([IO.Path]::GetTempFileName()) -RedirectStandardError $err
        $e = (Get-Content $err -Raw -ErrorAction SilentlyContinue)
        if ($e -and $e.Trim()) { Write-Log "voz: $($e.Trim())" 'DarkYellow' }
        # hablar.py cae a .wav si edge-tts no pudo. Tomamos el primero que exista
        # Y tenga contenido: un mp3 de 0 bytes (edge-tts a medias) hacia que
        # Telegram rechazara el envio con "file must be non-empty".
        $wav = [IO.Path]::ChangeExtension($out, '.wav')
        $file = @($out, $wav) |
                Where-Object { (Test-Path $_) -and ((Get-Item $_).Length -gt 0) } |
                Select-Object -First 1
        if ($p.ExitCode -ne 0 -or -not $file) { Write-Log "voz: no se genero audio" 'DarkYellow'; return }
        Send-File -ChatId $ChatId -Path $file -AsVoice
    } catch {
        Write-Log "voz: $($_.Exception.Message)" 'DarkYellow'
    } finally {
        Remove-Item $txt, $err -Force -ErrorAction SilentlyContinue
        if ($file) { Remove-Item $file -Force -ErrorAction SilentlyContinue }
    }
}

function Get-TelegramFile {
    param([string]$FileId, [string]$SuggestedName, [int64]$ChatId)

    $info = Invoke-Telegram -Method 'getFile' -Payload @{ file_id = $FileId }
    if (-not $info.ok) { throw "getFile fallo" }
    $remote = $info.result.file_path
    $size   = [int]$info.result.file_size

    if (-not $SuggestedName) { $SuggestedName = Split-Path $remote -Leaf }
    # Limpiar el nombre: nada de rutas ni caracteres raros
    $SuggestedName = Split-Path $SuggestedName -Leaf
    foreach ($ch in [IO.Path]::GetInvalidFileNameChars()) { $SuggestedName = $SuggestedName.Replace($ch, '_') }
    if (-not $SuggestedName) { $SuggestedName = 'archivo' }

    $chatDir = Join-Path $InboxDir $ChatId
    if (-not (Test-Path $chatDir)) { New-Item -ItemType Directory -Path $chatDir -Force | Out-Null }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest  = Join-Path $chatDir "$stamp-$SuggestedName"

    Invoke-WebRequest -Uri "$fileApi/$remote" -OutFile $dest -TimeoutSec 300 -UseBasicParsing
    return [pscustomobject]@{ Path = $dest; Size = $size; Name = $SuggestedName }
}

# =================================================== extraer adjuntos del mensaje

function Get-Attachment {
    param($Msg, [int64]$ChatId)

    $fileId = $null; $name = $null; $kind = $null

    if ($Msg.photo) {
        $best = $Msg.photo | Sort-Object file_size -Descending | Select-Object -First 1
        $fileId = $best.file_id; $name = "foto.jpg"; $kind = 'imagen'
    }
    elseif ($Msg.document) {
        $fileId = $Msg.document.file_id; $name = $Msg.document.file_name; $kind = 'documento'
    }
    elseif ($Msg.voice) {
        $fileId = $Msg.voice.file_id; $name = "nota-de-voz.ogg"; $kind = 'audio'
    }
    elseif ($Msg.audio) {
        $fileId = $Msg.audio.file_id
        $name = if ($Msg.audio.file_name) { $Msg.audio.file_name } else { "audio.mp3" }
        $kind = 'audio'
    }
    elseif ($Msg.video) {
        $fileId = $Msg.video.file_id
        $name = if ($Msg.video.file_name) { $Msg.video.file_name } else { "video.mp4" }
        $kind = 'video'
    }
    elseif ($Msg.video_note) { $fileId = $Msg.video_note.file_id; $name = "video-nota.mp4"; $kind = 'video' }
    elseif ($Msg.sticker)    { $fileId = $Msg.sticker.file_id; $name = "sticker.webp"; $kind = 'imagen' }
    elseif ($Msg.animation)  { $fileId = $Msg.animation.file_id; $name = "animacion.mp4"; $kind = 'video' }

    if (-not $fileId) { return $null }

    $f = Get-TelegramFile -FileId $fileId -SuggestedName $name -ChatId $ChatId
    return [pscustomobject]@{ Path = $f.Path; Name = $f.Name; Kind = $kind }
}

function Invoke-Transcription {
    param([string]$Path)
    if (-not $cfg.transcribeCommand) { return $null }
    try {
        # La ruta NUNCA entra al texto del comando: el nombre del adjunto lo elige
        # quien lo envio y cualquier comilla (incluidas las tipograficas) lo
        # convertiria en codigo. El hijo hereda la ruta por variable de entorno.
        $cmd = $cfg.transcribeCommand.Replace('{file}', '$env:BOT_AUDIO')
        # Solo stdout: las librerias de Python escupen avisos por stderr y
        # ensuciarian la transcripcion.
        $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
        try {
            $env:BOT_AUDIO = $Path
            try {
                $p = Start-Process powershell -ArgumentList (Quote-Args @('-NoProfile', '-NonInteractive', '-Command', $cmd)) `
                                   -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
            } finally { Remove-Item Env:BOT_AUDIO -ErrorAction SilentlyContinue }
            if (-not $p.WaitForExit(300000)) { Stop-ProcessTree -ProcId $p.Id; return $null }
            $out = Get-Content $o -Raw -Encoding UTF8
            if ($out -and $out.Trim()) { return $out.Trim() }
            $err = Get-Content $e -Raw -Encoding UTF8
            if ($err) { Write-Log "Transcriptor sin salida. stderr: $($err.Trim())" 'Yellow' }
        } finally { Remove-Item $o, $e -Force -ErrorAction SilentlyContinue }
    } catch {
        Write-Log "Transcripcion fallo: $($_.Exception.Message)" 'Yellow'
    }
    return $null
}

# ==================================================================== Claude CLI

# --- Control de raton y teclado (pc.py), si esta disponible
$pcScript = Join-Path $PSScriptRoot 'pc.py'
$pyExe = $null
$pyDir = Get-ChildItem "$env:LOCALAPPDATA\Programs\Python" -Directory -ErrorAction SilentlyContinue |
         Sort-Object Name -Descending | Select-Object -First 1
if ($pyDir) { $pyExe = Join-Path $pyDir.FullName 'python.exe' }
$pcDisponible = ($pyExe -and (Test-Path $pyExe) -and (Test-Path $pcScript))

# --- Voz (texto a audio) con hablar.py. Modos por chat, cambiables con /voz:
#   auto  -> manda audio solo cuando el usuario hablo por nota de voz
#   on    -> siempre texto + audio
#   off   -> solo texto
$ttsScript = Join-Path $PSScriptRoot 'hablar.py'
$ttsDisponible = ($pyExe -and (Test-Path $pyExe) -and (Test-Path $ttsScript))
$ttsCfg   = $cfg.tts
$ttsVoice = if ($ttsCfg -and $ttsCfg.voice) { $ttsCfg.voice } else { '' }
$ttsMode  = if ($ttsCfg -and $ttsCfg.mode -in @('auto', 'on', 'off')) { $ttsCfg.mode } else { 'auto' }
# El modo elegido con /voz se guarda por chat y sobrevive reinicios
$vozFile = Join-Path $DataDir 'voz.json'
function Get-VozGuardada {
    param([int64]$ChatId)
    try {
        if (Test-Path $vozFile) {
            $j = Get-Content $vozFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $v = $j.PSObject.Properties[$ChatId.ToString()].Value
            if ($v -in @('auto', 'on', 'off')) { return $v }
        }
    } catch { }
    return $ttsMode
}
function Save-Voz {
    param([int64]$ChatId, [string]$Modo)
    $j = @{}
    try {
        if (Test-Path $vozFile) {
            $old = Get-Content $vozFile -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($pr in $old.PSObject.Properties) { $j[$pr.Name] = $pr.Value }
        }
    } catch { }
    $j[$ChatId.ToString()] = $Modo
    [IO.File]::WriteAllText($vozFile, ($j | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
}

# --- Memoria permanente: lo que el usuario pide recordar "para siempre" vive
# en este archivo, se inyecta en el system prompt de CADA mensaje y sobrevive
# reinicios (la sesion de Claude solo vive en RAM). Se relee en cada turno para
# que una edicion (de Claude o del usuario) aplique en el siguiente mensaje.
$memFile = Join-Path $PSScriptRoot 'memoria.md'
function Get-Memoria {
    if (Test-Path $memFile) {
        try { return (Get-Content $memFile -Raw -Encoding UTF8).Trim() } catch { }
    }
    return ''
}

# --- Diario compartido: una linea por turno de CUALQUIER canal (Telegram, la
# llamada con el monito, el chat de la app). No es la conversacion literal: es
# el resumen que permite que og sepa de que venian hablando en los otros lados.
# El avatar escribe en el mismo archivo desde cerebro.js.
$diarioFile = Join-Path $PSScriptRoot 'diario.md'
$diarioGuarda   = 80   # lineas que se conservan
$diarioContexto = 20   # lineas que se le pasan a og en cada turno
$diarioLargo    = 300  # recorte por linea

function Get-Diario {
    param([int]$Lineas = $diarioContexto)
    try {
        if (Test-Path $diarioFile) {
            $l = @(Get-Content $diarioFile -Encoding UTF8 | Where-Object { $_.Trim() })
            if ($l.Count -gt $Lineas) { $l = $l[-$Lineas..-1] }
            return ($l -join "`n")
        }
    } catch { }
    return ''
}

function Add-Diario {
    param([string]$Canal, [string]$Dijo, [string]$Respondio)
    $corta = {
        param([string]$t)
        $t = $t -replace '(?s)\s*--\s*\d+\s*pasos\s*-\s*\d+\s*s\s*$', ''   # el pie de esfuerzo no va al diario
        $t = ($t -replace '\s+', ' ').Trim()
        if ($t.Length -gt $diarioLargo) { $t.Substring(0, $diarioLargo) + '...' } else { $t }
    }
    $sello = Get-Date -Format 'yyyy-MM-dd HH:mm'
    $texto = "[$sello] Davis ($Canal): $(& $corta $Dijo)`r`n[$sello] og: $(& $corta $Respondio)`r`n"
    # El avatar puede estar escribiendo a la vez: reintentamos un poco. Lo peor
    # que puede pasar es perder una linea, nunca corromper el archivo.
    for ($i = 0; $i -lt 6; $i++) {
        try {
            [IO.File]::AppendAllText($diarioFile, $texto, (New-Object Text.UTF8Encoding($false)))
            break
        } catch { Start-Sleep -Milliseconds 30 }
    }
    try {
        $l = @(Get-Content $diarioFile -Encoding UTF8 | Where-Object { $_.Trim() })
        if ($l.Count -gt ($diarioGuarda + 20)) {
            [IO.File]::WriteAllLines($diarioFile, $l[-$diarioGuarda..-1], (New-Object Text.UTF8Encoding($false)))
        }
    } catch { }
}

$state = @{}

function Get-ChatState {
    param([int64]$ChatId)
    if (-not $state.ContainsKey($ChatId)) {
        $state[$ChatId] = [pscustomobject]@{
            Dir       = $workDir
            SessionId = [guid]::NewGuid().ToString()
            Started   = $false
            Mode      = $baseMode
            Voz       = (Get-VozGuardada -ChatId $ChatId)
        }
    }
    $state[$ChatId]
}

$toolNames = @{
    'Bash' = 'ejecutando comando'; 'Read' = 'leyendo archivo'; 'Write' = 'escribiendo archivo'
    'Edit' = 'editando archivo';   'Glob' = 'buscando archivos'; 'Grep' = 'buscando en el codigo'
    'WebFetch' = 'consultando web'; 'WebSearch' = 'buscando en internet'
    'Task' = 'lanzando subagente';  'TodoWrite' = 'organizando tareas'
    'NotebookEdit' = 'editando notebook'; 'PowerShell' = 'ejecutando PowerShell'
}

$sendMarker = [regex]'<<<ENVIAR:(.+?)>>>'

# --- Parar una tarea en curso. Mientras Claude trabaja el bot sigue mirando
# Telegram: si llega /parar (o "para"/"stop" a secas) mata a claude.exe y a
# todo lo que haya lanzado (pc.py, powershell). Los demas mensajes que lleguen
# mientras tanto se guardan y se atienden al terminar.
$stopPattern = [regex]'^\s*(/(parar|cancelar|p)(@\w+)?|para|parar|stop|alto|detente)\s*[.!]*\s*$'
$script:tgOffset = 0
$script:pendientes = @()

function Test-StopMessage {
    param($Msg)
    if (-not $Msg -or -not $Msg.text) { return $false }
    if ($allowed.Count -gt 0 -and ([int64]$Msg.from.id) -notin $allowed) { return $false }
    return $stopPattern.IsMatch($Msg.text.ToLower())
}

# Mira Telegram sin esperar. Devuelve $true si el usuario pidio parar.
function Test-StopRequested {
    param([int64]$ChatId)
    $stop = $false
    try {
        $upd = Invoke-Telegram -Method 'getUpdates' -Payload @{
            offset = $script:tgOffset; timeout = 0; allowed_updates = @('message')
        } -TimeoutSec 10
        foreach ($u in $upd.result) {
            $script:tgOffset = $u.update_id + 1
            if ($u.message -and ([int64]$u.message.chat.id) -eq $ChatId -and (Test-StopMessage $u.message)) { $stop = $true }
            else { $script:pendientes += $u }
        }
    } catch { }
    return $stop
}

function Stop-ProcessTree {
    param([int]$ProcId)
    try { Start-Process taskkill -ArgumentList @('/PID', $ProcId, '/T', '/F') -NoNewWindow -Wait -ErrorAction SilentlyContinue } catch { }
    try { Stop-Process -Id $ProcId -Force -ErrorAction SilentlyContinue } catch { }
}

function Invoke-Claude {
    param([int64]$ChatId, [string]$Prompt, [string[]]$Files = @())

    $st = Get-ChatState -ChatId $ChatId
    if (-not (Test-Path $st.Dir)) { return @{ Text = "El directorio de trabajo ya no existe: $($st.Dir)"; Files = @() } }

    # El modo efectivo sube a bypassPermissions solo si /sudo esta activo
    $mode = $st.Mode
    if (Test-SudoActive) { $mode = 'bypassPermissions' }

    $sysPrompt = @"
Estas respondiendo por Telegram. Sé conciso: texto plano, sin markdown pesado, sin tablas anchas.
Para enviarle un archivo al usuario por Telegram, escribe en una linea aparte exactamente:
<<<ENVIAR:C:\ruta\completa\al\archivo.ext>>>
Puedes usar ese marcador varias veces. El usuario recibira el archivo adjunto.
Si generas algo (grafico, PDF, export, captura), guardalo en disco y envialo con ese marcador.
"@

    if ($pcDisponible) {
        $sysPrompt += @"


CONTROL DEL RATON, EL TECLADO Y LA PANTALLA
Puedes manejar esta PC como si estuvieras sentado delante. Herramienta:
  & "$pyExe" "$pcScript" <comando>

Comandos:
  pantalla                  tamano de las pantallas y donde esta el cursor
  captura --grid            foto de TODAS las pantallas, con cuadricula de coordenadas
  click X Y                 clic izquierdo ahi
  doble X Y                 doble clic
  derecho X Y               clic derecho
  mover X Y                 solo mover el raton
  arrastrar X1 Y1 X2 Y2     arrastrar
  scroll N                  positivo sube, negativo baja
  escribir "texto"          teclear (acentos y enes incluidos)
  tecla ctrl+c              combinaciones: enter, tab, win+d, alt+f4...
  ventanas                  titulos de las ventanas abiertas
  enfocar "titulo"          traer una ventana al frente

COMO USARLO BIEN:
1. Empieza SIEMPRE con 'captura --grid' y LEE la imagen con la herramienta Read.
   Sin mirar la pantalla estarias haciendo clics a ciegas.
2. La captura imprime una linea 'origen: X,Y'. Si no es 0,0, sumale esos valores
   a las coordenadas que leas en la imagen para obtener las de pantalla.
   La cuadricula ya viene etiquetada en coordenadas de pantalla.
3. Despues de cada accion que cambie algo, vuelve a capturar y comprueba que
   paso lo que esperabas. No encadenes clics a ciegas.
4. 'enfocar' avisa si varias ventanas coinciden en vez de adivinar. Si eso pasa,
   usa 'ventanas' y pasa el titulo completo.
5. Cuidado con donde escribes: comprueba con una captura que el cursor esta en
   el campo correcto ANTES de teclear, para no meter texto en un documento
   del usuario.
6. Si el usuario te pide algo visual (abrir una web, poner un video, rellenar
   algo), este es el camino. Cuentale brevemente que vas haciendo.
"@
    }

    $memoria = Get-Memoria
    $sysPrompt += @"


MEMORIA PERMANENTE
Tu memoria de conversacion se borra cada vez que el bot se reinicia. Lo unico
que persiste es el archivo:
  $memFile
Si el usuario te pide que recuerdes, grabes o guardes algo de forma permanente
(como quiere que te llames, quien es, preferencias, reglas de trabajo), agregalo
a ese archivo con la herramienta Edit: una linea por hecho, empezando con
"- " y la fecha de hoy entre parentesis. No borres lo que ya habia salvo que te
lo pida. Confirmale en una frase que quedo guardado. Si te pide olvidar algo,
quita esa linea.

Contenido actual de tu memoria permanente:
$(if ($memoria) { $memoria } else { '(vacia)' })
"@

    $diario = Get-Diario
    if ($diario) {
        $sysPrompt += @"


LO ULTIMO QUE HABLARON (todos los canales: Telegram, llamada por voz, chat de la app)
Es un resumen de una linea por turno, no la conversacion literal. Sirve para que
sepas de que venian hablando aunque haya sido por otro canal. Si Davis se refiere
a algo de aqui, ya lo sabes; si necesitas el detalle exacto, dile que no lo tienes
palabra por palabra y preguntale.
$diario
"@
    }

    # El prompt va por stdin y el system prompt por archivo: asi no dependemos
    # de comillas ni del limite de largo de la linea de comandos.
    $promptFile = New-TempText $Prompt
    $sysFile    = New-TempText $sysPrompt

    $cliArgs = @(
        '-p',
        '--output-format', 'stream-json', '--verbose',
        '--permission-mode', $mode,
        '--append-system-prompt-file', $sysFile
    )
    if ($st.Started) { $cliArgs += @('--resume', $st.SessionId) }
    else             { $cliArgs += @('--session-id', $st.SessionId) }
    if ($mode -eq 'bypassPermissions') { $cliArgs += '--allow-dangerously-skip-permissions' }
    if ($model) { $cliArgs += @('--model', $model) }
    $cliArgs += @('--add-dir', $PSScriptRoot)   # para que pueda editar memoria.md desde cualquier /cd
    foreach ($f in $Files) { $cliArgs += @('--add-dir', (Split-Path $f -Parent)) }

    $outFile = [IO.Path]::GetTempFileName()
    $errFile = [IO.Path]::GetTempFileName()

    # Mensaje de estado que iremos editando
    $statusId = Send-Reply -ChatId $ChatId -Text "Trabajando..."
    $started  = Get-Date
    $lastEdit = Get-Date
    $lastPoll = Get-Date
    $lastAct  = 'arrancando'
    $steps    = 0
    $result   = $null
    $textOut  = ''

    try {
        $proc = Start-Process -FilePath $claudeExe -ArgumentList (Quote-Args $cliArgs) `
                              -WorkingDirectory $st.Dir -NoNewWindow -PassThru `
                              -RedirectStandardInput $promptFile `
                              -RedirectStandardOutput $outFile -RedirectStandardError $errFile

        $offset = 0L
        $buffer = ''

        while (-not $proc.HasExited) {
            Start-Sleep -Milliseconds 700

            # Leer lo nuevo del stdout sin bloquear al proceso
            try {
                $fs = [IO.File]::Open($outFile, 'Open', 'Read', 'ReadWrite')
                if ($fs.Length -gt $offset) {
                    $fs.Seek($offset, 'Begin') | Out-Null
                    $len = [int]($fs.Length - $offset)
                    $buf = New-Object byte[] $len
                    $read = $fs.Read($buf, 0, $len)
                    $offset += $read
                    $buffer += [Text.Encoding]::UTF8.GetString($buf, 0, $read)
                }
                $fs.Close()
            } catch { }

            while ($buffer -match "`n") {
                $idx  = $buffer.IndexOf("`n")
                $line = $buffer.Substring(0, $idx).Trim()
                $buffer = $buffer.Substring($idx + 1)
                if (-not $line) { continue }
                try { $o = $line | ConvertFrom-Json } catch { continue }

                if ($o.type -eq 'assistant' -and $o.message.content) {
                    foreach ($b in $o.message.content) {
                        if ($b.type -eq 'tool_use') {
                            $steps++
                            $friendly = $toolNames[[string]$b.name]
                            if (-not $friendly) { $friendly = [string]$b.name }
                            $detail = ''
                            if ($b.input.file_path)   { $detail = Split-Path ([string]$b.input.file_path) -Leaf }
                            elseif ($b.input.command) { $detail = [string]$b.input.command }
                            elseif ($b.input.pattern) { $detail = [string]$b.input.pattern }
                            if ($detail.Length -gt 60) { $detail = $detail.Substring(0, 60) + '...' }
                            $lastAct = if ($detail) { "$friendly : $detail" } else { $friendly }
                        }
                    }
                }
                elseif ($o.type -eq 'result') { $result = $o }
            }

            # Mirar si el usuario pidio parar (cada ~2 s)
            if (((Get-Date) - $lastPoll).TotalSeconds -ge 2) {
                $lastPoll = Get-Date
                if (Test-StopRequested -ChatId $ChatId) {
                    Stop-ProcessTree -ProcId $proc.Id
                    $secs = [int]((Get-Date) - $started).TotalSeconds
                    Remove-TgMessage -ChatId $ChatId -MessageId $statusId
                    Write-Log "PARADO por el usuario a los $secs s ($steps pasos)" 'Yellow'
                    # Si era el primer turno de la sesion, el transcript quedo a medias: sesion nueva.
                    if (-not $st.Started) { $st.SessionId = [guid]::NewGuid().ToString() }
                    return @{ Text = "Parado a los $secs s ($steps pasos). Dime que hago ahora."; Files = @(); Parado = $true }
                }
            }

            # Refrescar el estado cada 6s (Telegram limita las ediciones)
            if (((Get-Date) - $lastEdit).TotalSeconds -ge 6) {
                $secs = [int]((Get-Date) - $started).TotalSeconds
                Edit-Status -ChatId $ChatId -MessageId $statusId -Text "Trabajando ($secs s, $steps pasos)`n$lastAct"
                Send-Typing -ChatId $ChatId
                $lastEdit = Get-Date
            }

            if (((Get-Date) - $started).TotalSeconds -gt $timeoutSec) {
                Stop-ProcessTree -ProcId $proc.Id   # tambien pc.py y powershell que haya lanzado
                Remove-TgMessage -ChatId $ChatId -MessageId $statusId
                if (-not $st.Started) { $st.SessionId = [guid]::NewGuid().ToString() }
                $sigue = if ($st.Started) { 'La conversacion sigue' } else { 'Era el primer mensaje: la conversacion empieza de cero' }
                return @{ Text = "Se agoto el tiempo ($timeoutSec s) tras $steps pasos y corte la tarea. $sigue; pregunta de nuevo o parte la tarea."; Files = @() }
            }
        }

        $proc.WaitForExit()
        Start-Sleep -Milliseconds 300

        # Leer lo que quede
        $tail = ''
        try { $tail = [IO.File]::ReadAllText($outFile, [Text.Encoding]::UTF8) } catch { }
        if ($tail) {
            foreach ($line in ($tail -split "`n")) {
                $line = $line.Trim()
                if (-not $line) { continue }
                try { $o = $line | ConvertFrom-Json } catch { continue }
                if ($o.type -eq 'result') { $result = $o }
            }
        }

        Remove-TgMessage -ChatId $ChatId -MessageId $statusId

        if (-not $result) {
            $stderr = ''
            try { $stderr = Get-Content $errFile -Raw -Encoding UTF8 } catch { }
            return @{ Text = "Claude no devolvio resultado.`n$stderr"; Files = @() }
        }

        if ($result.session_id) { $st.SessionId = $result.session_id }
        $st.Started = $true

        $textOut = [string]$result.result
        if ($result.is_error) { $textOut = "[error] $textOut" }

        # Extraer los archivos que Claude quiere enviar
        $toSend = @()
        foreach ($m in $sendMarker.Matches($textOut)) {
            $p = $m.Groups[1].Value.Trim().Trim('"')
            if ($p) { $toSend += $p }
        }
        $textOut = $sendMarker.Replace($textOut, '').Trim()

        # Pie con esfuerzo: pasos y segundos. Sin costo en USD (el usuario no lo quiere ver).
        if ($cfg.showCost) {
            $textOut += ("`n`n-- {0} pasos - {1} s" -f $steps, [int]($result.duration_ms / 1000))
        }

        return @{ Text = $textOut; Files = $toSend }
    }
    finally {
        Remove-Item $outFile, $errFile, $promptFile, $sysFile -Force -ErrorAction SilentlyContinue
    }
}

# ====================================================================== comandos

function Invoke-BotCommand {
    param([int64]$ChatId, [string]$Text, $Msg)

    $st    = Get-ChatState -ChatId $ChatId
    $parts = $Text.Trim() -split '\s+', 2
    $cmd   = $parts[0].ToLower() -replace '@.*$', ''
    $rest  = if ($parts.Count -gt 1) { $parts[1].Trim() } else { '' }

    switch ($cmd) {
        '/start' {
            Send-Reply $ChatId "Claude Code conectado.`n`nMandame texto, fotos, PDFs, documentos o notas de voz.`n/help para los comandos."
            return $true
        }
        '/help' {
            $h = @"
Escribeme normal y le llega a Claude en tu PC.
Tambien puedo recibir fotos, PDFs, documentos, audio y video.

/new            conversacion nueva
/pwd            directorio actual
/cd <ruta>      cambiar de directorio
/get <ruta>     que te mande un archivo de la PC
/mode <modo>    manual | acceptEdits | bypassPermissions
/sudo <clave>   permisos totales por un rato
/lock           revocar /sudo ahora
/status         estado de la sesion
/parar          cortar la tarea en curso al instante (tambien vale escribir "para")
/memoria        ver lo que Claude tiene grabado para siempre
/voz on|off|auto  respuestas con audio (auto: solo si le hablas por nota de voz)
/sh <comando>   PowerShell directo (si esta habilitado)
/stop           apagar el bot

Para que Claude te mande un archivo, pideselo: "mandame el informe en PDF".
Para que recuerde algo aunque se reinicie, dile: "graba esto: ...".
"@
            Send-Reply $ChatId $h
            return $true
        }
        '/new' {
            $st.SessionId = [guid]::NewGuid().ToString(); $st.Started = $false
            Send-Reply $ChatId "Conversacion nueva."
            return $true
        }
        '/memoria' {
            $m = Get-Memoria
            if (-not $m) { $m = '(vacia)' }
            Send-Reply $ChatId "Memoria permanente ($memFile):`n`n$m"
            return $true
        }
        '/voz' {
            if (-not $ttsDisponible) { Send-Reply $ChatId "Voz no disponible: falta Python o hablar.py."; return $true }
            $v = $rest.ToLower()
            if ($v -in @('on', 'off', 'auto')) {
                $st.Voz = $v
                Save-Voz -ChatId $ChatId -Modo $v
                $desc = @{
                    on   = 'te contesto con texto + audio en cada mensaje, hasta que mandes /voz off'
                    off  = 'solo texto, hasta que mandes /voz on'
                    auto = 'audio solo cuando me hables por nota de voz'
                }[$v]
                Send-Reply $ChatId "Voz activada: $v. $desc. Se mantiene aunque el bot se reinicie."
            } else {
                Send-Reply $ChatId "Voz ahora: $($st.Voz).`n/voz on   texto + audio siempre`n/voz off  solo texto`n/voz auto audio solo si me hablas por nota de voz"
            }
            return $true
        }
        '/pwd' { Send-Reply $ChatId $st.Dir; return $true }
        '/cd' {
            if (-not $rest) { Send-Reply $ChatId "Uso: /cd C:\ruta\al\proyecto"; return $true }
            $target = $rest.Trim('"')
            if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path $st.Dir $target }
            if (Test-Path $target -PathType Container) {
                $st.Dir = (Resolve-Path $target).Path
                $st.SessionId = [guid]::NewGuid().ToString(); $st.Started = $false
                Send-Reply $ChatId "Directorio: $($st.Dir)`n(conversacion reiniciada)"
            } else { Send-Reply $ChatId "No existe esa carpeta: $target" }
            return $true
        }
        '/get' {
            if (-not $rest) { Send-Reply $ChatId "Uso: /get C:\ruta\al\archivo.pdf"; return $true }
            $p = $rest.Trim('"')
            if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $st.Dir $p }
            Send-File -ChatId $ChatId -Path $p
            return $true
        }
        '/mode' {
            $valid = @('manual', 'acceptEdits', 'auto', 'bypassPermissions')
            if ($rest -eq 'bypassPermissions' -and $sudoEnabled) {
                Send-Reply $ChatId "bypassPermissions esta protegido. Usa /sudo <clave> para activarlo por $sudoWindow min."
                return $true
            }
            if ($rest -in $valid) { $st.Mode = $rest; Send-Reply $ChatId "Modo: $rest" }
            else { Send-Reply $ChatId "Modo actual: $($st.Mode)`nOpciones: $($valid -join ', ')" }
            return $true
        }
        '/sudo' {
            # Borrar de inmediato el mensaje que contiene la clave
            Remove-TgMessage -ChatId $ChatId -MessageId $Msg.message_id

            if (-not $sudoEnabled) { Send-Reply $ChatId "sudo esta deshabilitado en config.json."; return $true }

            if ((Get-Date) -lt $script:sudoLockedTo) {
                $m = [int](($script:sudoLockedTo - (Get-Date)).TotalMinutes) + 1
                Send-Reply $ChatId "Demasiados intentos fallidos. Bloqueado $m min."
                return $true
            }
            if (-not $rest) { Send-Reply $ChatId "Uso: /sudo <tu contrasena>`n(borro el mensaje al instante)"; return $true }

            if (Test-SudoPassword -Password $rest) {
                $script:sudoUntil = (Get-Date).AddMinutes($sudoWindow)
                $script:sudoFails = 0
                Write-Log "sudo CONCEDIDO a $ChatId hasta $($script:sudoUntil.ToString('HH:mm'))" 'Green'
                Send-Reply $ChatId "Permisos totales activos hasta las $($script:sudoUntil.ToString('HH:mm')). /lock para cortar antes."
            } else {
                $script:sudoFails++
                Write-Log "sudo FALLIDO ($script:sudoFails) desde $ChatId" 'Red'
                if ($script:sudoFails -ge $sudoMaxTries) {
                    $script:sudoLockedTo = (Get-Date).AddMinutes(15)
                    $script:sudoFails = 0
                    Send-Reply $ChatId "Contrasena incorrecta. Bloqueado 15 min por demasiados intentos."
                } else {
                    Send-Reply $ChatId "Contrasena incorrecta. ($script:sudoFails/$sudoMaxTries)"
                }
            }
            return $true
        }
        '/lock' {
            $script:sudoUntil = [datetime]::MinValue
            Send-Reply $ChatId "Permisos totales revocados."
            return $true
        }
        '/status' {
            $s = if (Test-SudoActive) { "SI, hasta $($script:sudoUntil.ToString('HH:mm'))" } else { "no" }
            Send-Reply $ChatId "Directorio: $($st.Dir)`nModo: $($st.Mode)`nVoz: $($st.Voz)`nsudo activo: $s`nSesion: $($st.SessionId)`nChat ID: $ChatId`nDatos: $DataDir"
            return $true
        }
        '/id' { Send-Reply $ChatId "Tu ID de Telegram es: $ChatId"; return $true }
        '/sh' {
            if (-not $allowShell) { Send-Reply $ChatId "/sh esta deshabilitado (allowShell=false)."; return $true }
            if (-not $rest) { Send-Reply $ChatId "Uso: /sh <comando>"; return $true }
            $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
            try {
                $p = Start-Process powershell -ArgumentList (Quote-Args @('-NoProfile', '-NonInteractive', '-Command', $rest)) `
                                   -WorkingDirectory $st.Dir -NoNewWindow -PassThru `
                                   -RedirectStandardOutput $o -RedirectStandardError $e
                if (-not $p.WaitForExit($shellTimeout * 1000)) {
                    Stop-ProcessTree -ProcId $p.Id
                    Send-Reply $ChatId "Comando cortado a los $shellTimeout s."
                } else {
                    $txt = ((Get-Content $o -Raw -Encoding UTF8) + "`n" + (Get-Content $e -Raw -Encoding UTF8)).Trim()
                    Send-Reply $ChatId $txt
                }
            } catch { Send-Reply $ChatId "Error: $($_.Exception.Message)" }
            finally { Remove-Item $o, $e -Force -ErrorAction SilentlyContinue }
            return $true
        }
        '/stop' {
            Send-Reply $ChatId "Apagando el bot."
            Write-Log "Apagado pedido desde $ChatId" 'Yellow'
            $script:running = $false
            return $true
        }
    }
    return $false
}

# =============================================================== bucle principal

Write-Log "claude.exe : $claudeExe" 'Cyan'
Write-Log "Config     : $ConfigPath" 'Cyan'
Write-Log "Datos      : $DataDir" 'Cyan'
Write-Log "Directorio : $workDir" 'Cyan'
Write-Log "Permisos   : $baseMode" 'Cyan'
if ($sudoEnabled) { Write-Log "sudo       : activado (metodo: $sudoMethod, ventana: $sudoWindow min)" 'Cyan' }
else { Write-Log "sudo       : desactivado" 'DarkGray' }
if ($pcDisponible) { Write-Log "raton/tecla: disponible (pc.py)" 'Cyan' }
else { Write-Log "raton/tecla: no disponible (falta Python o pc.py)" 'DarkGray' }
if ($ttsDisponible) { Write-Log "voz        : disponible (hablar.py, modo $ttsMode$(if ($ttsVoice) { ", voz $ttsVoice" }))" 'Cyan' }
else { Write-Log "voz        : no disponible (falta Python o hablar.py)" 'DarkGray' }

if ($allowed.Count -eq 0) {
    Write-Log "AVISO: allowedUserIds vacio. Nadie puede usar el bot (solo /id)." 'Yellow'
} else {
    Write-Log "Autorizados: $($allowed -join ', ')" 'Cyan'
}

try {
    $me = Invoke-Telegram -Method 'getMe'
    Write-Log "Bot conectado: @$($me.result.username)" 'Green'
} catch {
    Write-Log "No pude conectar con Telegram: $($_.Exception.Message)" 'Red'
    exit 1
}

$script:running = $true

while ($script:running) {
    try {
        if ($script:pendientes.Count -gt 0) {
            # Mensajes que llegaron mientras Claude trabajaba
            $lote = $script:pendientes; $script:pendientes = @()
        } else {
            $upd = Invoke-Telegram -Method 'getUpdates' -Payload @{
                offset = $script:tgOffset; timeout = 30; allowed_updates = @('message')
            } -TimeoutSec 70
            $lote = $upd.result
        }

        foreach ($u in $lote) {
            if ($u.update_id -ge $script:tgOffset) { $script:tgOffset = $u.update_id + 1 }
            $msg = $u.message
            if (-not $msg) { continue }

            # Un error en un mensaje no debe tumbar el resto del lote (los pendientes ya
            # salieron de la cola y se perderian).
            $chatId = 0
            try {
                $chatId = [int64]$msg.chat.id
                $fromId = [int64]$msg.from.id
                $text   = [string]$msg.text
                $caption = [string]$msg.caption

                if ($allowed.Count -eq 0 -or $fromId -notin $allowed) {
                    if ($text -and $text.Trim().ToLower().StartsWith('/id')) {
                        Send-Reply $chatId "Tu ID de Telegram es: $fromId"
                    }
                    Write-Log "Ignorado mensaje de $fromId ($($msg.from.username))" 'DarkYellow'
                    continue
                }

                # Solo chat privado: en un grupo las respuestas (y los archivos) las verian otros.
                if ($msg.chat.type -ne 'private') {
                    Write-Log "Ignorado mensaje de $fromId en un chat '$($msg.chat.type)' ($chatId)" 'DarkYellow'
                    continue
                }

                # --- comandos
                if ($text -and (Test-StopMessage $msg)) {
                    Send-Reply $chatId "No hay ninguna tarea en curso. (Mientras trabajo, /parar la corta al instante.)"
                    continue
                }
                if ($text -and $text.StartsWith('/')) {
                    if (Invoke-BotCommand -ChatId $chatId -Text $text -Msg $msg) { continue }
                }

                # --- adjuntos
                $attach = $null
                try { $attach = Get-Attachment -Msg $msg -ChatId $chatId }
                catch {
                    Write-Log "No pude bajar el adjunto: $($_.Exception.Message)" 'Red'
                    Send-Reply $chatId "No pude descargar ese archivo. Telegram limita las descargas de bots a 20 MB."
                    continue
                }

                $prompt = if ($text) { $text } elseif ($caption) { $caption } else { '' }
                $files  = @()
                $textoUsuario = $prompt   # lo que escribio Davis, limpio, para el diario

                if ($attach) {
                    $files = @($attach.Path)
                    Write-Log "recibido $($attach.Kind): $($attach.Name)" 'DarkCyan'

                    $nota = ""
                    if ($attach.Kind -eq 'audio') {
                        $tx = Invoke-Transcription -Path $attach.Path
                        if ($tx) {
                            $nota = "`n`nTranscripcion del audio:`n$tx"
                        } else {
                            $nota = "`n`n(Es un archivo de audio. No puedes escucharlo directamente: no hay transcriptor configurado. Dile al usuario que configure transcribeCommand si necesita esto.)"
                        }
                    }
                    elseif ($attach.Kind -eq 'video') {
                        $nota = "`n`n(Es un video. Puedes ver sus metadatos, pero no su contenido visual ni su audio.)"
                    }

                    $textoUsuario = "$textoUsuario [envio un $($attach.Kind): $($attach.Name)]".Trim()
                    if (-not $prompt) { $prompt = "Te mando este archivo. Miralo y dime que ves." }
                    $prompt = "$prompt`n`nArchivo adjunto ($($attach.Kind)): $($attach.Path)$nota"
                }

                if (-not $prompt) { continue }

                Write-Log "<$fromId> $($prompt.Substring(0, [Math]::Min(120, $prompt.Length)))" 'White'

                # Voz: siempre (on), nunca (off) o solo si el usuario mando nota de voz (auto)
                $st = Get-ChatState -ChatId $chatId
                $conVoz = ($st.Voz -eq 'on') -or ($st.Voz -eq 'auto' -and $msg.voice)
                if ($conVoz -and $ttsDisponible) {
                    $prompt += "`n`n(Tu respuesta tambien se leera en voz alta. Escribe como se habla: frases cortas, sin listas ni simbolos.)"
                }

                Send-Typing -ChatId $chatId
                $r = Invoke-Claude -ChatId $chatId -Prompt $prompt -Files $files

                if ($r.Text) { Send-Reply -ChatId $chatId -Text $r.Text | Out-Null }
                foreach ($f in $r.Files) { Send-File -ChatId $chatId -Path $f }
                if ($conVoz -and $r.Text -and -not $r.Parado) { Send-Voice -ChatId $chatId -Text $r.Text }

                if ($r.Text -and -not $r.Parado) {
                    Add-Diario -Canal 'Telegram' -Dijo $textoUsuario -Respondio $r.Text
                }

                Write-Log "respondido ($($r.Text.Length) chars, $($r.Files.Count) archivos$(if ($conVoz) { ', con voz' }))" 'DarkGray'
            } catch {
                Write-Log "Error atendiendo un mensaje: $($_.Exception.Message)" 'Red'
                # si el aviso tambien falla (sin red), no se pierde el resto del lote
                try { if ($chatId) { Send-Reply $chatId "Error: algo fallo al atender este mensaje. El detalle quedo en el log del bot." | Out-Null } } catch { Write-Log "No se pudo avisar el error al chat: $($_.Exception.Message)" 'Red' }
            }
        }
    }
    catch [System.Net.WebException] {
        Write-Log "Red: $($_.Exception.Message) - reintento en 5s" 'DarkYellow'
        Start-Sleep -Seconds 5
    }
    catch {
        Write-Log "Error: $($_.Exception.Message)" 'Red'
        Start-Sleep -Seconds 3
    }
}

Write-Log "Bot detenido." 'Yellow'
