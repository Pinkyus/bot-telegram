#!/usr/bin/env python3
"""
Convierte texto en un archivo de audio para mandarlo por Telegram.

    python hablar.py "<archivo con el texto>" "<salida.mp3>" [voz]

Usa edge-tts (voces neuronales de Microsoft, necesita internet). Si falla,
cae a la voz de Windows (Sabina, es-MX) y escribe un .wav en vez de .mp3.
Imprime la ruta del archivo generado.

Voces: es-CL-CatalinaNeural, es-CL-LorenzoNeural, es-MX-DaliaNeural,
       es-MX-JorgeNeural, es-AR-ElenaNeural, es-AR-TomasNeural ...
       (python -m edge_tts --list-voices)
"""

import asyncio
import os
import re
import sys

VOZ_POR_DEFECTO = "es-CL-CatalinaNeural"
MAX_CHARS = 4000  # mas que esto no tiene sentido como nota de voz


def limpiar(texto: str) -> str:
    """Quita lo que no se lee en voz alta: marcadores, markdown, pie de esfuerzo."""
    t = texto
    t = re.sub(r"<<<ENVIAR:[^>]*>>>", "", t)
    t = re.sub(r"\n--\s*\d+\s*pasos.*$", "", t, flags=re.S)  # pie "-- N pasos - S s"
    t = re.sub(r"```.*?```", " (codigo omitido) ", t, flags=re.S)
    t = re.sub(r"`([^`]*)`", r"\1", t)
    t = re.sub(r"[*_#>]+", "", t)
    t = re.sub(r"https?://\S+", "un enlace", t)
    t = re.sub(r"[ \t]+", " ", t)
    t = re.sub(r"\n{2,}", "\n", t).strip()
    if len(t) > MAX_CHARS:
        t = t[:MAX_CHARS].rsplit(" ", 1)[0] + ". Y sigue en el texto."
    return t


async def con_edge(texto: str, salida: str, voz: str) -> str:
    import edge_tts

    com = edge_tts.Communicate(texto, voz)
    try:
        await com.save(salida)
    except Exception:
        _borrar(salida)          # no dejar un mp3 a medias que el bot crea bueno
        raise
    if not os.path.isfile(salida) or os.path.getsize(salida) < 1000:
        _borrar(salida)
        raise RuntimeError("edge-tts no genero audio")
    return salida


def _borrar(ruta: str) -> None:
    try:
        if os.path.isfile(ruta):
            os.remove(ruta)
    except OSError:
        pass


def con_windows(texto: str, salida: str) -> str:
    """Respaldo offline con SAPI. Sale en .wav (Telegram lo acepta como audio)."""
    import subprocess

    wav = os.path.splitext(salida)[0] + ".wav"
    ps = (
        "Add-Type -AssemblyName System.Speech;"
        "$s = New-Object System.Speech.Synthesis.SpeechSynthesizer;"
        "try { $s.SelectVoiceByHints('NotSet','NotSet',0,[Globalization.CultureInfo]'es-MX') } catch {};"
        "$s.SetOutputToWaveFile($env:HABLAR_OUT);"
        "$s.Speak($env:HABLAR_TXT);"
        "$s.Dispose()"
    )
    # El texto ya limpio (sin marcadores ni URLs); MAX_CHARS cabe de sobra en una variable de entorno.
    env = dict(os.environ, HABLAR_TXT=texto, HABLAR_OUT=wav)
    subprocess.run(
        ["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
        env=env, check=True, capture_output=True,
    )
    return wav


def main() -> int:
    if len(sys.argv) < 3:
        print("uso: hablar.py <archivo-texto> <salida.mp3> [voz]", file=sys.stderr)
        return 2
    with open(sys.argv[1], encoding="utf-8") as f:
        texto = limpiar(f.read())
    salida = sys.argv[2]
    voz = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else VOZ_POR_DEFECTO

    if not texto:
        print("(nada que decir)", file=sys.stderr)
        return 1

    try:
        print(asyncio.run(con_edge(texto, salida, voz)))
        return 0
    except Exception as exc:
        _borrar(salida)
        print(f"edge-tts fallo ({exc}); uso la voz de Windows", file=sys.stderr)
        try:
            print(con_windows(texto, salida))
            return 0
        except Exception as exc2:
            print(f"error generando voz: {exc2}", file=sys.stderr)
            return 1


if __name__ == "__main__":
    sys.exit(main())
