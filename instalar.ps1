<#
    instalar.ps1  -  configuracion inicial del bot

    Deja el config.json (con el token) FUERA de OneDrive, en
    %LOCALAPPDATA%\ClaudeTelegramBot\, para que no se sincronice a la nube.
#>

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.DirectoryServices.AccountManagement

$DataDir    = Join-Path $env:LOCALAPPDATA 'ClaudeTelegramBot'
$ConfigPath = Join-Path $DataDir 'config.json'
$LocalCfg   = Join-Path $PSScriptRoot 'config.json'

if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir -Force | Out-Null }

Write-Host ""
Write-Host "  Configuracion del bot de Telegram" -ForegroundColor Cyan
Write-Host "  Los secretos van a: $DataDir" -ForegroundColor DarkGray
Write-Host "  (fuera de OneDrive, no se sincroniza a la nube)" -ForegroundColor DarkGray
Write-Host ""

# ------------------------------------------------- punto de partida del config
$cfg = $null
if (Test-Path $ConfigPath) {
    Write-Host "Ya existe una configuracion. La actualizo." -ForegroundColor Yellow
    $cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
} elseif (Test-Path $LocalCfg) {
    Write-Host "Encontre un config.json dentro de OneDrive. Lo muevo a un lugar privado." -ForegroundColor Yellow
    $cfg = Get-Content $LocalCfg -Raw -Encoding UTF8 | ConvertFrom-Json
} else {
    $ex = Join-Path $PSScriptRoot 'config.example.json'
    $cfg = Get-Content $ex -Raw -Encoding UTF8 | ConvertFrom-Json
}

# ------------------------------------------------------------------- 1. token
Write-Host "1. Token del bot" -ForegroundColor White
Write-Host "   Te lo da @BotFather en Telegram con /newbot" -ForegroundColor DarkGray
$actual = [string]$cfg.botToken
if ($actual -and $actual -notlike '*PEGA_AQUI*') {
    Write-Host "   Actual: ...$($actual.Substring([Math]::Max(0,$actual.Length-6)))" -ForegroundColor DarkGray
}
$t = Read-Host "   Token (Enter para dejar el actual)"
if ($t) { $cfg.botToken = $t.Trim() }
if (-not $cfg.botToken -or $cfg.botToken -like '*PEGA_AQUI*') {
    Write-Host "   Sin token no puedo seguir." -ForegroundColor Red; exit 1
}

# ------------------------------------------------------- 2. usuarios permitidos
Write-Host ""
Write-Host "2. Quien puede usar el bot" -ForegroundColor White
Write-Host "   Si no sabes tu ID: deja esto vacio, arranca el bot y mandale /id" -ForegroundColor DarkGray
if ($cfg.allowedUserIds -and @($cfg.allowedUserIds).Count -gt 0) {
    Write-Host "   Actual: $(@($cfg.allowedUserIds) -join ', ')" -ForegroundColor DarkGray
}
$ids = Read-Host "   IDs de Telegram separados por coma (Enter para dejar)"
if ($ids) {
    $cfg.allowedUserIds = @($ids -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | ForEach-Object { [int64]$_ })
}

# ------------------------------------------------------------- 3. directorio
Write-Host ""
Write-Host "3. Carpeta de trabajo" -ForegroundColor White
Write-Host "   Actual: $($cfg.workingDirectory)" -ForegroundColor DarkGray
$wd = Read-Host "   Ruta (Enter para dejar)"
if ($wd) {
    if (Test-Path $wd -PathType Container) { $cfg.workingDirectory = $wd }
    else { Write-Host "   No existe, dejo la anterior." -ForegroundColor Yellow }
}

# --------------------------------------------------------------------- 4. sudo
Write-Host ""
Write-Host "4. Permisos totales protegidos con contrasena (/sudo)" -ForegroundColor White
Write-Host "   Sin /sudo, Claude edita archivos pero no ejecuta comandos." -ForegroundColor DarkGray
Write-Host "   Con /sudo, hace cualquier cosa en la PC durante un rato." -ForegroundColor DarkGray
Write-Host ""
$yaConfig = ($cfg.sudo -and $cfg.sudo.enabled)
if ($yaConfig) {
    Write-Host "   Ya esta configurado (metodo: $($cfg.sudo.method))." -ForegroundColor Green
}
Write-Host "   a) contrasena de Windows" -ForegroundColor Gray
Write-Host "   b) frase aparte, solo para el bot  (recomendada)" -ForegroundColor Gray
Write-Host "   c) desactivar /sudo" -ForegroundColor Gray
if ($yaConfig) { Write-Host "   d) dejarlo como esta" -ForegroundColor Gray }
$prompt = if ($yaConfig) { "   Opcion [a/b/c/d] (Enter = d)" } else { "   Opcion [a/b/c]" }
$op = Read-Host $prompt
if ($yaConfig -and -not $op) { $op = 'd' }

if (-not $cfg.sudo) {
    $cfg | Add-Member -NotePropertyName sudo -NotePropertyValue ([pscustomobject]@{}) -Force
}

switch ($op.ToLower()) {
    'a' {
        Write-Host ""
        Write-Host "   Tu cuenta es Microsoft Account. Voy a probar la validacion ahora" -ForegroundColor Yellow
        Write-Host "   para confirmar que funciona (si solo usas PIN, puede fallar)." -ForegroundColor Yellow
        $sec = Read-Host "   Contrasena de Windows (no se guarda, solo se prueba)" -AsSecureString
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)

        $ctx = New-Object System.DirectoryServices.AccountManagement.PrincipalContext('Machine', $env:COMPUTERNAME)
        $ok = $ctx.ValidateCredentials($env:USERNAME, $plain)
        $ctx.Dispose()
        $plain = $null; [GC]::Collect()

        if ($ok) {
            Write-Host "   Funciona. /sudo pedira tu contrasena de Windows." -ForegroundColor Green
            $cfg.sudo = [pscustomobject]@{
                enabled = $true; method = 'windows'; windowsUser = $env:USERNAME
                windowMinutes = 15; maxAttempts = 5
            }
        } else {
            Write-Host "   No valido. Windows no acepta esa contrasena por esta via" -ForegroundColor Red
            Write-Host "   (pasa con cuentas que solo usan PIN o Windows Hello)." -ForegroundColor Red
            Write-Host "   Usa la opcion b: frase aparte." -ForegroundColor Yellow
            $op = 'b'
        }
    }
}

if ($op.ToLower() -eq 'b') {
    Write-Host ""
    Write-Host "   Esta frase la escribiras por Telegram para desbloquear." -ForegroundColor DarkGray
    Write-Host "   Se guarda solo su hash, nunca la frase." -ForegroundColor DarkGray
    $s1 = Read-Host "   Frase de desbloqueo" -AsSecureString
    $s2 = Read-Host "   Repitela" -AsSecureString
    $b1 = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s1)
    $b2 = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s2)
    $p1 = [Runtime.InteropServices.Marshal]::PtrToStringAuto($b1)
    $p2 = [Runtime.InteropServices.Marshal]::PtrToStringAuto($b2)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b1)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b2)

    if ($p1 -ne $p2) { Write-Host "   No coinciden. Corre el instalador de nuevo." -ForegroundColor Red; exit 1 }
    if ($p1.Length -lt 4) { Write-Host "   Muy corta: minimo 4 caracteres." -ForegroundColor Red; exit 1 }
    if ($p1.Length -lt 8) {
        Write-Host "   Aviso: menos de 8 caracteres. Es lo unico que separa a alguien" -ForegroundColor Yellow
        Write-Host "   con acceso a tu Telegram del control total de esta PC." -ForegroundColor Yellow
    }

    $salt = New-Object byte[] 16
    ([System.Security.Cryptography.RNGCryptoServiceProvider]::new()).GetBytes($salt)
    $kdf  = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($p1, $salt, 100000)
    $hash = [Convert]::ToBase64String($kdf.GetBytes(32))
    $kdf.Dispose()
    $p1 = $null; $p2 = $null; [GC]::Collect()

    $cfg.sudo = [pscustomobject]@{
        enabled = $true; method = 'passphrase'
        passphraseSalt = [Convert]::ToBase64String($salt); passphraseHash = $hash
        windowMinutes = 15; maxAttempts = 5
    }
    Write-Host "   Listo. /sudo <tu frase> desbloquea 15 minutos." -ForegroundColor Green
}
elseif ($op.ToLower() -eq 'c') {
    $cfg.sudo = [pscustomobject]@{ enabled = $false; method = 'passphrase'; windowMinutes = 15; maxAttempts = 5 }
    Write-Host "   /sudo desactivado. Cambia el modo a mano con /mode." -ForegroundColor Yellow
}

# ------------------------------------------------- 5. transcripcion de audio
Write-Host ""
Write-Host "5. Transcripcion de notas de voz" -ForegroundColor White
$pyDir = Get-ChildItem "$env:LOCALAPPDATA\Programs\Python" -Directory -ErrorAction SilentlyContinue |
         Sort-Object Name -Descending | Select-Object -First 1
$script = Join-Path $PSScriptRoot 'transcribir.py'
if ($pyDir -and (Test-Path $script)) {
    $pyExe = Join-Path $pyDir.FullName 'python.exe'
    $tieneFW = $false
    try { & $pyExe -c "import faster_whisper" 2>$null; $tieneFW = ($LASTEXITCODE -eq 0) } catch { }
    if ($tieneFW) {
        $cfg.transcribeCommand = "& `"$pyExe`" `"$script`" {file}"
        Write-Host "   Whisper detectado. Las notas de voz se transcriben solas." -ForegroundColor Green
    } else {
        Write-Host "   Falta faster-whisper. Instalalo con:" -ForegroundColor Yellow
        Write-Host "   & `"$pyExe`" -m pip install faster-whisper" -ForegroundColor DarkGray
    }
} else {
    Write-Host "   Sin Python. Las notas de voz llegaran sin transcribir." -ForegroundColor Yellow
}

# ------------------------------------------------------------------- guardar
$cfg | ConvertTo-Json -Depth 6 | Out-File $ConfigPath -Encoding utf8 -Force

# Permisos: solo tu usuario puede leer el archivo con el token
try {
    icacls $ConfigPath /inheritance:r /grant:r "$($env:USERNAME):(F)" | Out-Null
} catch { }
# icacls no lanza excepcion al fallar: hay que mirar su codigo de salida
if ($LASTEXITCODE -ne 0) {
    Write-Host "AVISO: no pude restringir los permisos de $ConfigPath (icacls salio con $LASTEXITCODE)." -ForegroundColor Yellow
    Write-Host "       Otros usuarios de esta PC podrian leer el token." -ForegroundColor Yellow
}

# Borrar la copia que quedo en OneDrive, si la hay
if (Test-Path $LocalCfg) {
    Remove-Item $LocalCfg -Force
    Write-Host ""
    Write-Host "Borre el config.json que estaba en OneDrive." -ForegroundColor Yellow
    Write-Host "OJO: si ya se habia sincronizado, el token viejo estuvo en la nube." -ForegroundColor Yellow
    Write-Host "     Si te preocupa, pidele a @BotFather /revoke y pon el token nuevo." -ForegroundColor Yellow
}

Write-Host ""
Write-Host "Guardado en $ConfigPath" -ForegroundColor Green
Write-Host "Arranca con: iniciar-bot.cmd" -ForegroundColor Green
Write-Host ""
