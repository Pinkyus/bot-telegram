#!/usr/bin/env python3
"""
pc.py - control del raton, el teclado y la pantalla de esta PC.

Pensado para que Claude lo llame desde la terminal. Cada subcomando imprime
una linea de resultado.

    python pc.py pantalla
    python pc.py captura [--grid] [ruta.png]
    python pc.py donde
    python pc.py mover X Y
    python pc.py click [X Y]
    python pc.py doble [X Y]
    python pc.py derecho [X Y]
    python pc.py arrastrar X1 Y1 X2 Y2
    python pc.py scroll N              (positivo = arriba)
    python pc.py escribir "texto"
    python pc.py tecla ctrl+c
    python pc.py ventanas
    python pc.py enfocar "parte del titulo"

Freno de emergencia: lleva el raton a la esquina superior izquierda de la
pantalla y cualquier accion en curso se aborta con una excepcion.
"""

import ctypes
import os
import sys
import time
from datetime import datetime

# Hacer el proceso consciente del escalado de Windows ANTES de importar nada
# que lea la pantalla. Sin esto, en pantallas al 125% o 150% las coordenadas
# no coinciden con lo que se ve.
try:
    ctypes.windll.shcore.SetProcessDpiAwareness(2)   # PER_MONITOR_AWARE
except Exception:
    try:
        ctypes.windll.user32.SetProcessDPIAware()
    except Exception:
        pass

import pyautogui

pyautogui.FAILSAFE = True      # esquina superior izquierda = abortar
pyautogui.PAUSE = 0.05

CAPTURAS = os.path.join(os.environ.get("LOCALAPPDATA", "."), "ClaudeTelegramBot", "capturas")


def _xy(args, i=0):
    """Lee un par de coordenadas de los argumentos, si vienen."""
    if len(args) >= i + 2:
        return int(args[i]), int(args[i + 1])
    return None


def escritorio_virtual():
    """Limites del escritorio completo, sumando todos los monitores.

    Con varios monitores el origen puede ser negativo (por ejemplo si la
    segunda pantalla esta a la izquierda de la principal).
    """
    u = ctypes.windll.user32
    return (u.GetSystemMetrics(76),   # SM_XVIRTUALSCREEN
            u.GetSystemMetrics(77),   # SM_YVIRTUALSCREEN
            u.GetSystemMetrics(78),   # SM_CXVIRTUALSCREEN
            u.GetSystemMetrics(79))   # SM_CYVIRTUALSCREEN


def cmd_pantalla():
    pw, ph = pyautogui.size()
    vx, vy, vw, vh = escritorio_virtual()
    x, y = pyautogui.position()
    print(f"monitor principal: {pw}x{ph}  (de 0,0 a {pw},{ph})")
    print(f"escritorio completo: {vw}x{vh}  (de {vx},{vy} a {vx + vw},{vy + vh})")
    if (vw, vh) != (pw, ph):
        print("HAY VARIOS MONITORES: usa 'captura' (que los toma todos)")
    print(f"cursor: {x},{y}")


def cmd_captura(args):
    from PIL import ImageGrab

    grid = "--grid" in args
    solo_principal = "--principal" in args
    args = [a for a in args if not a.startswith("--")]

    if args:
        destino = args[0]
    else:
        os.makedirs(CAPTURAS, exist_ok=True)
        destino = os.path.join(CAPTURAS, datetime.now().strftime("%Y%m%d-%H%M%S.png"))

    if solo_principal:
        img = pyautogui.screenshot()
        ox, oy = 0, 0
    else:
        # all_screens=True toma todos los monitores en una sola imagen
        img = ImageGrab.grab(all_screens=True)
        ox, oy, _, _ = escritorio_virtual()

    if grid:
        from PIL import ImageDraw
        d = ImageDraw.Draw(img)
        w, h = img.size
        paso = 100
        # Las etiquetas muestran coordenadas DE PANTALLA, no de la imagen,
        # para poder leerlas y usarlas directo en 'click'.
        for ix in range(0, w, paso):
            sx = ix + ox
            grueso = (sx % 500 == 0)
            d.line([(ix, 0), (ix, h)], fill=(255, 0, 0) if grueso else (255, 170, 170),
                   width=2 if grueso else 1)
            if grueso:
                d.text((ix + 3, 3), str(sx), fill=(255, 0, 0))
        for iy in range(0, h, paso):
            sy = iy + oy
            grueso = (sy % 500 == 0)
            d.line([(0, iy), (w, iy)], fill=(0, 0, 255) if grueso else (170, 170, 255),
                   width=2 if grueso else 1)
            if grueso:
                d.text((3, iy + 3), str(sy), fill=(0, 0, 255))

    img.save(destino)
    w, h = img.size
    print(f"captura: {os.path.abspath(destino)}")
    print(f"tamano: {w}x{h}")
    print(f"origen: {ox},{oy}")
    if (ox, oy) != (0, 0):
        print(f"OJO: para pasar de la imagen a la pantalla suma {ox} a X y {oy} a Y")


def cmd_donde():
    x, y = pyautogui.position()
    print(f"cursor: {x},{y}")


def cmd_mover(args):
    p = _xy(args)
    if not p:
        print("uso: mover X Y", file=sys.stderr)
        return 2
    pyautogui.moveTo(p[0], p[1], duration=0.2)
    print(f"raton en {p[0]},{p[1]}")


def _click(args, boton="left", clicks=1):
    p = _xy(args)
    if p:
        pyautogui.moveTo(p[0], p[1], duration=0.2)
    x, y = pyautogui.position()
    pyautogui.click(button=boton, clicks=clicks, interval=0.1)
    print(f"click {boton} x{clicks} en {x},{y}")


def cmd_arrastrar(args):
    if len(args) < 4:
        print("uso: arrastrar X1 Y1 X2 Y2", file=sys.stderr)
        return 2
    x1, y1, x2, y2 = (int(a) for a in args[:4])
    pyautogui.moveTo(x1, y1, duration=0.2)
    pyautogui.dragTo(x2, y2, duration=0.4, button="left")
    print(f"arrastrado de {x1},{y1} a {x2},{y2}")


def cmd_scroll(args):
    if not args:
        print("uso: scroll N   (positivo sube, negativo baja)", file=sys.stderr)
        return 2
    n = int(args[0])
    pyautogui.scroll(n * 100)
    print(f"scroll {n}")


def cmd_escribir(args):
    if not args:
        print("uso: escribir \"texto\"", file=sys.stderr)
        return 2
    texto = " ".join(args)

    # pyautogui.write() solo maneja bien ASCII. Para acentos y enes va por el
    # portapapeles, que respeta cualquier caracter.
    if all(ord(c) < 128 for c in texto):
        pyautogui.write(texto, interval=0.01)
        print(f"escrito ({len(texto)} caracteres)")
    else:
        import pyperclip
        previo = ""
        try:
            previo = pyperclip.paste()
        except Exception:
            pass
        pyperclip.copy(texto)
        time.sleep(0.05)
        pyautogui.hotkey("ctrl", "v")
        time.sleep(0.15)
        try:
            pyperclip.copy(previo)      # devolver el portapapeles como estaba
        except Exception:
            pass
        print(f"escrito via portapapeles ({len(texto)} caracteres)")


def cmd_tecla(args):
    if not args:
        print("uso: tecla ctrl+c   |   tecla enter   |   tecla win+d", file=sys.stderr)
        return 2
    combo = args[0].lower()
    partes = [p.strip() for p in combo.split("+") if p.strip()]
    if len(partes) == 1:
        pyautogui.press(partes[0])
    else:
        pyautogui.hotkey(*partes)
    print(f"tecla {combo}")


def cmd_ventanas():
    import pygetwindow as gw
    vistas = set()
    for t in gw.getAllTitles():
        t = t.strip()
        if t and t not in vistas:
            vistas.add(t)
            print(t)
    if not vistas:
        print("(sin ventanas con titulo)")


def cmd_enfocar(args):
    if not args:
        print("uso: enfocar \"parte del titulo\" [--forzar]", file=sys.stderr)
        return 2

    import pygetwindow as gw
    forzar = "--forzar" in args
    args = [a for a in args if a != "--forzar"]
    buscado = " ".join(args).lower()

    coincidencias = [t for t in gw.getAllTitles() if t.strip() and buscado in t.lower()]

    if not coincidencias:
        print(f"no encontre ninguna ventana con: {buscado}", file=sys.stderr)
        return 1

    # Varias ventanas encajan: no adivinar. Escribir en la equivocada puede
    # meter texto dentro de un documento del usuario.
    if len(coincidencias) > 1 and not forzar:
        print(f"AMBIGUO: {len(coincidencias)} ventanas coinciden con '{buscado}':", file=sys.stderr)
        for t in coincidencias:
            print(f"  - {t}", file=sys.stderr)
        print("Repite con el titulo completo, o agrega --forzar para tomar la primera.",
              file=sys.stderr)
        return 1

    t = coincidencias[0]
    v = gw.getWindowsWithTitle(t)[0]
    try:
        if v.isMinimized:
            v.restore()
        v.activate()
    except Exception:
        pass   # activate() falla a veces; restaurar suele bastar
    time.sleep(0.3)
    print(f"enfocada: {t}")
    return 0


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2

    cmd = sys.argv[1].lower()
    args = sys.argv[2:]

    acciones = {
        "pantalla":  lambda: cmd_pantalla(),
        "captura":   lambda: cmd_captura(args),
        "donde":     lambda: cmd_donde(),
        "mover":     lambda: cmd_mover(args),
        "click":     lambda: _click(args),
        "doble":     lambda: _click(args, clicks=2),
        "derecho":   lambda: _click(args, boton="right"),
        "arrastrar": lambda: cmd_arrastrar(args),
        "scroll":    lambda: cmd_scroll(args),
        "escribir":  lambda: cmd_escribir(args),
        "tecla":     lambda: cmd_tecla(args),
        "ventanas":  lambda: cmd_ventanas(),
        "enfocar":   lambda: cmd_enfocar(args),
    }

    if cmd not in acciones:
        print(f"comando desconocido: {cmd}", file=sys.stderr)
        print(__doc__, file=sys.stderr)
        return 2

    r = acciones[cmd]()
    return r if isinstance(r, int) else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except pyautogui.FailSafeException:
        print("ABORTADO: el raton estaba en la esquina (freno de emergencia)", file=sys.stderr)
        sys.exit(1)
    except Exception as exc:
        print(f"error: {exc}", file=sys.stderr)
        sys.exit(1)
