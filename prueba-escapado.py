"""Prueba del escapado de la ruta en Invoke-Transcription (claude-telegram-bot.ps1).

Solo usa el PARSER de PowerShell: cuenta subexpresiones en el comando armado,
nunca lo ejecuta. Necesita powershell.exe (Windows).

    python prueba-escapado.py
"""

import base64
import os
import shutil
import subprocess
import unittest

AQUI = os.path.dirname(os.path.abspath(__file__))
PLANTILLA = '& "C:\\py\\python.exe" "C:\\bot\\transcribir.py" {file}'   # como la arma instalar.ps1
# Nombres que Windows acepta y que un tercero puede poner a un audio reenviado
MALICIOSOS = [
    "C:\\inbox\\1\\20261205-$(Get-Date).ogg",
    "C:\\inbox\\1\\20261205-x'; Get-Date; '.ogg",
    "C:\\inbox\\1\\20261205-`$(Get-Date).ogg",
]

# Parsea $env:PRUEBA_CMD y cuenta subexpresiones y errores. No invoca nada.
PARSEAR = (
    "$e = $null;"
    "$ast = [System.Management.Automation.Language.Parser]::ParseInput($env:PRUEBA_CMD, [ref]$null, [ref]$e);"
    "$n = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.SubExpressionAst] }, $true)).Count;"
    "Write-Output ('{0} {1}' -f $n, @($e).Count)"
)


def escapar(ruta):
    """Misma regla que el bot: comillas simples, duplicando las simples internas."""
    return "'" + ruta.replace("'", "''") + "'"


def parsear(cmd):
    codigo = base64.b64encode(PARSEAR.encode("utf-16-le")).decode()
    r = subprocess.run(
        ["powershell", "-NoProfile", "-NonInteractive", "-EncodedCommand", codigo],
        env=dict(os.environ, PRUEBA_CMD=cmd), capture_output=True, text=True, errors="replace", check=True,
    )
    subexp, errores = r.stdout.split()
    return int(subexp), int(errores)


@unittest.skipUnless(shutil.which("powershell"), "requiere powershell.exe")
class PruebaEscapado(unittest.TestCase):
    def test_el_bot_usa_esta_regla(self):
        with open(os.path.join(AQUI, "claude-telegram-bot.ps1"), encoding="utf-8-sig") as f:
            fuente = f.read()
        self.assertIn(""".Replace('{file}', "'" + $Path.Replace("'", "''") + "'")""", fuente)

    def test_nombres_maliciosos_no_generan_subexpresiones(self):
        for ruta in MALICIOSOS:
            with self.subTest(ruta=ruta):
                self.assertEqual(parsear(PLANTILLA.replace("{file}", escapar(ruta))), (0, 0))

    def test_la_regla_vieja_si_era_vulnerable(self):
        # Control: con comillas dobles el parser ve la subexpresion. Si esto falla, la prueba no mide nada.
        n, _ = parsear(PLANTILLA.replace("{file}", '"' + MALICIOSOS[0] + '"'))
        self.assertEqual(n, 1)


if __name__ == "__main__":
    unittest.main()
