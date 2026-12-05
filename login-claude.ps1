# Loguea el CLI de Claude Code que trae la app de escritorio.

# La app de escritorio se instala como paquete MSIX y corre en un contenedor
# con el sistema de archivos virtualizado. Desde DENTRO del contenedor el CLI
# se ve en %APPDATA%\Claude\claude-code; desde FUERA (un doble clic normal)
# esa carpeta no existe y hay que ir a la ruta real, bajo Packages\.
function Get-ClaudeRoots {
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
    return $roots
}

function Find-ClaudeExe {
    $cands = @()

    foreach ($r in (Get-ClaudeRoots)) {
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

    # Instalaciones sueltas y lo que haya en el PATH
    $cands += @(
        (Join-Path $env:LOCALAPPDATA 'Programs\claude\claude.exe'),
        (Join-Path $env:USERPROFILE '.local\bin\claude.exe')
    )
    $enPath = Get-Command claude -ErrorAction SilentlyContinue
    if ($enPath) { $cands += $enPath.Source }

    foreach ($c in $cands) {
        if ($c -and (Test-Path $c -PathType Leaf)) { return $c }
    }
    return $null
}

$exe = Find-ClaudeExe

if (-not $exe) {
    Write-Host ""
    Write-Host "  No encuentro claude.exe." -ForegroundColor Red
    Write-Host ""
    Write-Host "  Esto es lo que veo:" -ForegroundColor Yellow
    foreach ($base in (Get-ClaudeRoots)) {
        Write-Host "    carpeta : $base"
        Write-Host "    existe  : $(Test-Path $base)"
        if (Test-Path $base) {
            Get-ChildItem $base -Force -ErrorAction SilentlyContinue | ForEach-Object {
                $tiene = Test-Path (Join-Path $_.FullName 'claude.exe')
                Write-Host "      - $($_.Name)   claude.exe adentro: $tiene"
            }
        }
    }
    Write-Host ""
    Write-Host "  Si la app de escritorio estaba actualizandose, espera y reintenta." -ForegroundColor Yellow
    Write-Host ""
    exit 1
}

Write-Host ""
Write-Host "  CLI encontrado: $exe" -ForegroundColor DarkGray

$estado = & $exe auth status 2>&1 | Out-String
if ($estado -match '"loggedIn":\s*true') {
    Write-Host "  Ya estabas logueado. No hay nada que hacer." -ForegroundColor Green
    Write-Host ""
    exit 0
}

Write-Host ""
Write-Host "  Se abrira tu navegador para iniciar sesion." -ForegroundColor Cyan
Write-Host "  Autoriza ahi y vuelve a esta ventana." -ForegroundColor Cyan
Write-Host ""

& $exe auth login

Write-Host ""
$final = & $exe auth status 2>&1 | Out-String
Write-Host "  --- Estado ---" -ForegroundColor Cyan
Write-Host $final

if ($final -match '"loggedIn":\s*true') {
    Write-Host "  Listo. Sigue con 2-configurar-bot.cmd" -ForegroundColor Green
} else {
    Write-Host "  Todavia no quedo." -ForegroundColor Yellow
    Write-Host "  Alternativa: abre el CLI y usa /login a mano con este comando:" -ForegroundColor Yellow
    Write-Host "     & `"$exe`"" -ForegroundColor DarkGray
}
Write-Host ""
