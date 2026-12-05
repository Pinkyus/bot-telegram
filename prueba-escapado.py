"""Prueba de que la ruta del audio no puede inyectar codigo en Invoke-Transcription
(claude-telegram-bot.ps1).

Solo usa el PARSER de PowerShell: lee el bot y los comandos armados como texto,
nunca los ejecuta. Necesita powershell.exe (Windows).

    python prueba-escapado.py
"""

import base64
import json
import os
import shutil
import subprocess
import unittest

AQUI = os.path.dirname(os.path.abspath(__file__))
PLANTILLA = '& "C:\\py\\python.exe" "C:\\bot\\transcribir.py" {file}'   # como la arma instalar.ps1
# Nombres que Windows acepta y que un tercero puede poner a un audio reenviado.
# Incluye las cuatro comillas tipograficas que PowerShell acepta como comilla simple.
MALICIOSOS = [
    "C:\\inbox\\1\\20261205-$(Get-Date).ogg",
    "C:\\inbox\\1\\20261205-x'; Get-Date; '.ogg",
    "C:\\inbox\\1\\20261205-`$(Get-Date).ogg",
] + [f"C:\\inbox\\1\\20261205-x{q}; Get-Date; {q}.ogg" for q in "\u2018\u2019\u201a\u201b"]

# Busca en el bot, con el parser, el .Replace('{file}', X) de Invoke-Transcription
# y devuelve X: tipo de nodo y valor. No invoca nada.
LEER_REGLA = (
    "$e = $null;"
    "$ast = [System.Management.Automation.Language.Parser]::ParseFile($env:PRUEBA_BOT, [ref]$null, [ref]$e);"
    "$fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Invoke-Transcription' }, $true);"
    "$r = @($fn.FindAll({ param($x) $x -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and"
    " [string]$x.Member -eq 'Replace' -and $x.Arguments.Count -eq 2 -and [string]$x.Arguments[0].Value -eq '{file}' }, $true));"
    "$a = $r[0].Arguments[1];"
    "@{ n = $r.Count; tipo = $a.GetType().Name; valor = [string]$a.Value; errores = @($e).Count } | ConvertTo-Json -Compress"
)

# Parsea $env:PRUEBA_CMD y cuenta comandos, subexpresiones y errores. No invoca nada.
CONTAR = (
    "$e = $null;"
    "$ast = [System.Management.Automation.Language.Parser]::ParseInput($env:PRUEBA_CMD, [ref]$null, [ref]$e);"
    "$c = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.CommandAst] }, $true)).Count;"
    "$s = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.SubExpressionAst] }, $true)).Count;"
    "Write-Output ('{0} {1} {2}' -f $c, $s, @($e).Count)"
)


def powershell(script, **env):
    codigo = base64.b64encode(script.encode("utf-16-le")).decode()
    r = subprocess.run(
        ["powershell", "-NoProfile", "-NonInteractive", "-EncodedCommand", codigo],
        env=dict(os.environ, **env), capture_output=True, text=True,
        encoding="utf-8", errors="replace", check=True,
    )
    return r.stdout.strip()


def contar(cmd):
    """(comandos, subexpresiones, errores) del comando, solo parseado."""
    return tuple(int(n) for n in powershell(CONTAR, PRUEBA_CMD=cmd).split())


@unittest.skipUnless(shutil.which("powershell"), "requiere powershell.exe")
class PruebaEscapado(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.regla = json.loads(powershell(LEER_REGLA, PRUEBA_BOT=os.path.join(AQUI, "claude-telegram-bot.ps1")))

    def test_el_bot_reemplaza_file_por_una_constante(self):
        # Si el segundo argumento depende de $Path (concatenacion, variable...) no es constante.
        self.assertEqual(self.regla["errores"], 0)
        self.assertEqual(self.regla["n"], 1)
        self.assertEqual(self.regla["tipo"], "StringConstantExpressionAst")

    def test_el_comando_no_contiene_la_ruta_ni_inyecta(self):
        cmd = PLANTILLA.replace("{file}", self.regla["valor"])
        self.assertEqual(contar(cmd), (1, 0, 0))
        for ruta in MALICIOSOS:
            with self.subTest(ruta=ruta):
                self.assertNotIn(ruta, cmd)

    def test_control_las_reglas_viejas_si_inyectaban(self):
        # Si estas reglas no se detectan como inyectables, la prueba no mide nada.
        dobles = PLANTILLA.replace("{file}", '"' + MALICIOSOS[0] + '"')
        self.assertGreater(contar(dobles)[1], 0)
        for ruta in MALICIOSOS[-4:]:
            simples = PLANTILLA.replace("{file}", "'" + ruta.replace("'", "''") + "'")
            with self.subTest(ruta=ruta):
                self.assertGreater(contar(simples)[0], 1)


if __name__ == "__main__":
    unittest.main()
