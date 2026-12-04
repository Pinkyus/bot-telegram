# Recoge informacion del entorno para entender por que no se ve claude.exe.
# No cambia nada: solo mira y escribe un informe.

$salida = Join-Path $env:TEMP 'diagnostico-claude.txt'
$L = New-Object System.Collections.ArrayList
function A($t) { [void]$L.Add($t); Write-Host $t }

A "=== DIAGNOSTICO  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
A ""
A "-- quien soy --"
A "whoami        : $(whoami)"
A "USERNAME      : $env:USERNAME"
A "USERPROFILE   : $env:USERPROFILE"
A "APPDATA       : $env:APPDATA"
A "LOCALAPPDATA  : $env:LOCALAPPDATA"
A "PS version    : $($PSVersionTable.PSVersion)"
A "proceso 64bit : $([Environment]::Is64BitProcess)"
A "elevado       : $(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    A "SID           : $($id.User.Value)"
    A "integridad    : $(($id.Groups | Where-Object { $_.Value -like 'S-1-16-*' } | Select-Object -First 1).Value)"
} catch { A "identidad     : error $_" }

A ""
A "-- la ruta, nivel por nivel --"
$partes = @(
    "C:\Users",
    "C:\Users\$env:USERNAME",
    "$env:USERPROFILE\AppData",
    "$env:APPDATA",
    "$env:APPDATA\Claude",
    "$env:APPDATA\Claude\claude-code"
)
foreach ($p in $partes) {
    $ps  = Test-Path $p
    $net = [System.IO.Directory]::Exists($p)
    A ("  {0,-52} PS:{1,-6} .NET:{2}" -f $p, $ps, $net)
}

A ""
A "-- que dice cmd.exe --"
$b = "$env:APPDATA\Claude\claude-code"
A (cmd /c "if exist `"$b`" (echo SI existe) else (echo NO existe)" 2>&1 | Out-String).Trim()
A "  dir:"
A ((cmd /c "dir /b /a `"$b`"" 2>&1 | Out-String).Trim())

A ""
A "-- contenido de Roaming\Claude (primeros 30) --"
try {
    Get-ChildItem "$env:APPDATA\Claude" -Force -ErrorAction Stop |
        Select-Object -First 30 | ForEach-Object { A "  $($_.Mode)  $($_.Name)" }
} catch { A "  ERROR leyendo: $($_.Exception.Message)" }

A ""
A "-- permisos de la carpeta --"
foreach ($p in @("$env:APPDATA\Claude", $b)) {
    A "  [$p]"
    try {
        $acl = Get-Acl $p -ErrorAction Stop
        A "    dueno: $($acl.Owner)"
        $acl.Access | ForEach-Object { A "    $($_.IdentityReference) : $($_.FileSystemRights)" }
    } catch { A "    ERROR: $($_.Exception.Message)" }
}

A ""
A "-- busqueda amplia de claude.exe --"
$hits = @()
foreach ($raiz in @("$env:APPDATA\Claude", "$env:LOCALAPPDATA", "$env:USERPROFILE\.local")) {
    if (Test-Path $raiz) {
        try {
            $hits += Get-ChildItem $raiz -Recurse -Filter 'claude.exe' -ErrorAction SilentlyContinue -Force |
                     Select-Object -First 5 -ExpandProperty FullName
        } catch { }
    }
}
if ($hits) { $hits | ForEach-Object { A "  $_" } } else { A "  ninguno" }

$enPath = Get-Command claude -ErrorAction SilentlyContinue
A "  en PATH: $(if ($enPath) { $enPath.Source } else { 'no' })"

A ""
A "=== FIN ==="
$L -join "`r`n" | Out-File $salida -Encoding utf8

Write-Host ""
Write-Host "  Informe guardado en: $salida" -ForegroundColor Green
Write-Host "  Pasale esa ruta a Claude." -ForegroundColor Green
Write-Host ""
