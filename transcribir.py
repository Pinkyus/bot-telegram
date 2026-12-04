#!/usr/bin/env python3
"""
Transcribe un archivo de audio y lo imprime como texto plano.

    python transcribir.py "C:\\ruta\\nota-de-voz.ogg"

El modelo se descarga solo la primera vez y queda en cache.
Tamano del modelo: variable de entorno WHISPER_MODEL (por defecto "small").
"""

import os
import sys

# Silenciar el ruido que estas librerias mandan a stderr
os.environ.setdefault("HF_HUB_DISABLE_SYMLINKS_WARNING", "1")
os.environ.setdefault("HF_HUB_DISABLE_PROGRESS_BARS", "1")
os.environ.setdefault("TQDM_DISABLE", "1")


def main() -> int:
    if len(sys.argv) < 2:
        print("uso: transcribir.py <archivo de audio>", file=sys.stderr)
        return 2

    audio = sys.argv[1]
    if not os.path.isfile(audio):
        print(f"no existe: {audio}", file=sys.stderr)
        return 1

    from faster_whisper import WhisperModel

    size = os.environ.get("WHISPER_MODEL", "small")

    # int8 en CPU: rapido y suficiente para notas de voz
    model = WhisperModel(size, device="cpu", compute_type="int8")

    segments, info = model.transcribe(
        audio,
        beam_size=5,
        vad_filter=True,                      # recorta los silencios
        vad_parameters={"min_silence_duration_ms": 500},
    )

    partes = [s.text.strip() for s in segments]
    texto = " ".join(p for p in partes if p).strip()

    if not texto:
        print("(audio sin voz reconocible)")
        return 0

    print(f"[idioma: {info.language}]")
    print(texto)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:                  # que el bot vea el motivo
        print(f"error transcribiendo: {exc}", file=sys.stderr)
        sys.exit(1)
