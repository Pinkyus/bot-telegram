<#
    ver-conversacion.ps1

    Lista las conversaciones que el bot ha tenido y muestra la que elijas
    en formato legible. Solo lee: no borra ni modifica nada.
#>

$ErrorActionPreference = 'Stop'
$Proyectos = Join-Path $env:USERPROFILE '.claude\projects'

if (-not (Test-Path $Proyectos)) {
    Write-Host ""
    Write-Host "  No hay conversaciones guardadas todavia." -ForegroundColor Yellow
    Write-Host "  ($Proyectos no existe)" -ForegroundColor DarkGray
    Write-Host ""
    exit 0
}

function Get-Resumen {
    param([string]$Ruta)
    $texto = '(sin texto)'
    $cwd   = ''
    try {
        foreach ($l in (Get-Content $Ruta -Encoding UTF8 -TotalCount 60)) {
            $o = $null
            try { $o = $l | ConvertFrom-Json } catch { continue }
            if (-not $cwd -and $o.cwd) { $cwd = [string]$o.cwd }
            if ($texto -eq '(sin texto)' -and $o.type -eq 'user' -and $o.message.content -is [string]) {
                $t = ($o.message.content -replace '\s+', ' ').Trim()
                if ($t -and -not $t.StartsWith('<')) {
                    if ($t.Length -gt 55) { $t = $t.Substring(0, 55) + '...' }
                    $texto = $t
                }
            }
            if ($cwd -and $texto -ne '(sin texto)') { break }
        }
    } catch { }
    return [pscustomobject]@{ Texto = $texto; Cwd = $cwd }
}

# ------------------------------------------------------------ elegir la sesion
$sesiones = Get-ChildItem $Proyectos -Recurse -Filter '*.jsonl' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 20

if (-not $sesiones) {
    Write-Host ""
    Write-Host "  No encontre conversaciones." -ForegroundColor Yellow
    Write-Host ""
    exit 0
}

Write-Host ""
Write-Host "  Conversaciones guardadas (la mas reciente arriba)" -ForegroundColor Cyan
Write-Host ""
for ($i = 0; $i -lt $sesiones.Count; $i++) {
    $s = $sesiones[$i]
    $r = Get-Resumen $s.FullName
    $carpeta = if ($r.Cwd) { $r.Cwd } else { Split-Path $s.DirectoryName -Leaf }
    Write-Host ("   {0,2}) {1}   {2,7} KB" -f ($i + 1), $s.LastWriteTime.ToString('dd/MM HH:mm'), [math]::Round($s.Length / 1KB, 1)) -NoNewline
    Write-Host ("   {0}" -f $r.Texto) -ForegroundColor White
    Write-Host ("       carpeta: {0}" -f $carpeta) -ForegroundColor DarkGray
}

Write-Host ""
$sel = Read-Host "  Cual quieres ver (numero, Enter = la 1)"
if (-not $sel) { $sel = '1' }
if ($sel -notmatch '^\d+$') { Write-Host "  Cancelado." -ForegroundColor Yellow; exit 0 }
$idx = [int]$sel - 1
if ($idx -lt 0 -or $idx -ge $sesiones.Count) { Write-Host "  Fuera de rango." -ForegroundColor Red; exit 1 }

$archivo = $sesiones[$idx].FullName

# ------------------------------------------------------------------ mostrarla
$lineas = Get-Content $archivo -Encoding UTF8
$salida = New-Object System.Collections.ArrayList
function P($texto, $color) {
    [void]$salida.Add($texto)
    if ($color) { Write-Host $texto -ForegroundColor $color } else { Write-Host $texto }
}

Write-Host ""
Write-Host ("=" * 70) -ForegroundColor DarkGray
P "Conversacion: $(Split-Path $archivo -Leaf)" 'DarkGray'
P "Fecha: $($sesiones[$idx].LastWriteTime)" 'DarkGray'
P "" $null

$modelos = @{}

foreach ($l in $lineas) {
    $o = $null
    try { $o = $l | ConvertFrom-Json } catch { continue }

    if ($o.message.model) {
        $modelos[[string]$o.message.model] = $true
    }

    if ($o.type -eq 'user') {
        $c = $o.message.content
        if ($c -is [string]) {
            if ($c.StartsWith('<') -or -not $c.Trim()) { continue }
            P "" $null
            P "TU:" 'Cyan'
            P "   $($c -replace "`n", "`n   ")" 'White'
        }
        # los resultados de herramientas llegan como bloques: no los mostramos
    }
    elseif ($o.type -eq 'assistant' -and $o.message.content) {
        foreach ($b in $o.message.content) {
            if ($b.type -eq 'text' -and $b.text.Trim()) {
                P "" $null
                P "CLAUDE:" 'Green'
                P "   $($b.text -replace "`n", "`n   ")" 'Gray'
            }
            elseif ($b.type -eq 'tool_use') {
                $det = ''
                if ($b.input.file_path)   { $det = Split-Path ([string]$b.input.file_path) -Leaf }
                elseif ($b.input.command) { $det = [string]$b.input.command }
                elseif ($b.input.pattern) { $det = [string]$b.input.pattern }
                if ($det.Length -gt 70) { $det = $det.Substring(0, 70) + '...' }
                P "   > $($b.name)$(if ($det) { ": $det" })" 'DarkYellow'
            }
        }
    }
}

P "" $null
Write-Host ("=" * 70) -ForegroundColor DarkGray
P "Modelo(s): $(($modelos.Keys | Sort-Object) -join ', ')" 'DarkGray'
P "Archivo:   $archivo" 'DarkGray'

# --------------------------------------------------------------- exportar
Write-Host ""
$exp = Read-Host "  Guardar esto en un .txt? [s/N]"
if ($exp -match '^[sSyY]') {
    $destino = Join-Path ([Environment]::GetFolderPath('Desktop')) "conversacion-$($sesiones[$idx].LastWriteTime.ToString('yyyyMMdd-HHmm')).txt"
    $salida -join "`r`n" | Out-File $destino -Encoding utf8
    Write-Host "  Guardado en: $destino" -ForegroundColor Green
}
Write-Host ""
