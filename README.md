# Claude Code en Telegram

Bot que le pasa tus mensajes al CLI de Claude Code corriendo en esta PC y te
devuelve la respuesta. Recibe fotos, PDFs y documentos, te manda archivos de
vuelta, y muestra en qué va mientras trabaja. Sin dependencias: solo Windows
PowerShell 5.1.

## Puesta en marcha

### 1. Loguear el CLI de Claude

El `claude.exe` que trae la app de escritorio **no está logueado**. En una
PowerShell normal:

```
& "$env:APPDATA\Claude\claude-code\2.1.260\claude.exe"
```

Escribe `/login`, sigue el flujo en el navegador, y sal con `/exit`. Sin esto
el bot responde `Not logged in` a todo.

### 2. Crear el bot

En Telegram habla con **@BotFather** → `/newbot`. Te da un token tipo
`8123456789:AAG...`. Ese token es la llave de tu PC.

### 3. Configurar

```
powershell -ExecutionPolicy Bypass -File .\instalar.ps1
```

Te pregunta el token, quién puede usarlo, la carpeta de trabajo y cómo quieres
proteger los permisos totales. **Guarda todo en `%LOCALAPPDATA%\ClaudeTelegramBot\`,
fuera de OneDrive.**

Si no sabes tu ID de Telegram: déjalo vacío, arranca el bot, mándale `/id` y
vuelve a correr el instalador con el número.

### 4. Arrancar

Doble clic en `iniciar-bot.cmd`. Mientras la ventana esté abierta, el bot
responde.

## Memoria permanente

La conversación de Claude vive en RAM: cada `/new` o reinicio del bot la borra.
Lo que quieras que recuerde para siempre va en `memoria.md` (en esta carpeta).
Se inyecta en el prompt de cada mensaje.

- Por Telegram: dile "graba esto: ..." y Claude lo escribe él mismo en el archivo.
- A mano: edita `memoria.md`, una línea por hecho. Aplica en el siguiente mensaje, sin reiniciar.
- `/memoria` te muestra lo que tiene grabado.

## Respuestas con voz

Claude puede contestarte con una nota de voz además del texto (`hablar.py`,
voces neuronales de Microsoft vía `edge-tts`; si no hay internet cae a la voz
de Windows "Sabina").

- `/voz auto` (por defecto): manda audio solo cuando tú le hablaste por nota de voz.
- `/voz on`: siempre texto + audio. `/voz off`: solo texto.
- La voz se elige en `config.json` → `"tts": { "mode": "auto", "voice": "es-CL-CatalinaNeural" }`.
  Otras: `es-CL-LorenzoNeural`, `es-MX-DaliaNeural`, `es-MX-JorgeNeural`, `es-AR-ElenaNeural`…
  (`python -m edge_tts --list-voices` las lista todas).

## Qué le puedes mandar

| Le mandas | Qué pasa |
|---|---|
| Texto | Va directo a Claude |
| Foto / captura | La descarga y Claude la mira |
| PDF | Lo lee, incluidas varias páginas |
| .txt .md .csv .json .py .js … | Los lee como texto |
| .docx .xlsx .pptx | Claude los abre con sus skills |
| Nota de voz / audio | Se transcribe con Whisper y Claude lee el texto |
| Video | Solo metadatos, no ve el contenido |

Puedes mandar el archivo con un texto al pie ("¿por qué falla esto?") y Claude
lo usa como pregunta. Si no pones nada, lo mira y te cuenta qué ve.

Los archivos entran a `%LOCALAPPDATA%\ClaudeTelegramBot\inbox\<tu-chat-id>\`.

### Audio: cómo funciona

Claude no puede escuchar — ni el CLI ni la API aceptan sonido. El bot resuelve
eso transcribiendo antes: cuando llega una nota de voz, la pasa por Whisper y le
entrega a Claude el texto.

Instalado en esta PC:

- **Python 3.12.10** (`%LOCALAPPDATA%\Programs\Python\Python312`)
- **faster-whisper 1.2.1** — más liviano que el Whisper de OpenAI y trae ffmpeg
  incorporado vía PyAV, así que lee los `.ogg` de Telegram sin nada más
- **Modelo `small`** (464 MB) cacheado en `%USERPROFILE%\.cache\huggingface`

El transcriptor es [`transcribir.py`](transcribir.py), y `config.json` lo llama así:

```json
"transcribeCommand": "& \"...\\python.exe\" \"...\\transcribir.py\" {file}"
```

`{file}` se reemplaza por `$env:BOT_AUDIO`, una variable con la ruta del audio
(así un nombre de archivo nunca se ejecuta como código). Déjalo sin comillas o
entre comillas dobles; entre comillas simples llegaría el texto literal. Detecta el idioma solo. Tarda unos
**14 segundos** para una nota de voz corta, de los cuales ~8 son cargar el
modelo en cada llamada.

Para cambiar el tamaño del modelo, la variable de entorno `WHISPER_MODEL`
(`tiny`, `base`, `small`, `medium`, `large-v3`). Más grande = mejor y más lento.

## Qué te puede mandar el bot

Pídeselo en lenguaje normal: *"hazme un resumen en PDF y mándamelo"*. Claude
guarda el archivo y lo marca para envío; el bot lo sube a Telegram.

También `/get C:\ruta\archivo.pdf` para pedir cualquier archivo directamente.

Límites de Telegram: descarga hasta 20 MB, subida hasta 50 MB.

## Progreso en vivo

Ya no hay silencio. El bot manda un mensaje que se va editando solo:

```
Trabajando (34 s, 6 pasos)
ejecutando comando : npm test
```

Cuando termina, ese mensaje desaparece y llega la respuesta.

## Permisos y /sudo

Tres niveles, de menos a más:

- **`manual`** — deniega solo todo lo que pediría confirmación.
- **`acceptEdits`** (por defecto) — edita archivos, pero no ejecuta comandos.
- **`bypassPermissions`** — sin frenos: cualquier comando en tu PC.

El tercero está detrás de contraseña. `/sudo <clave>` lo activa **15 minutos** y
luego se cierra solo. `/lock` lo corta antes. El bot **borra al instante** el
mensaje donde escribiste la clave, y a los 5 intentos fallidos se bloquea 15
minutos.

**Ya está configurado** con una frase aparte, guardada como hash PBKDF2. Para
cambiarla, corre `instalar.ps1` y elige la opción b.

El instalador te deja elegir entre tu contraseña de Windows o una frase aparte.
**La frase aparte es mejor**: escribir la contraseña de Windows en un chat la
deja en los servidores de Telegram, en el historial y en tu teléfono, aunque el
bot borre el mensaje de la vista. La frase aparte se guarda solo como hash
PBKDF2 (100k iteraciones, con salt) y no abre nada más que este bot.

Tu cuenta es Microsoft Account: el instalador prueba la validación antes de
dejarte elegir esa opción, porque con PIN o Windows Hello a veces no funciona.

## Dónde queda cada cosa

| Qué | Dónde | ¿Se sincroniza? |
|---|---|---|
| Scripts | esta carpeta (OneDrive) | Sí — no hay nada secreto |
| Token y config | `%LOCALAPPDATA%\ClaudeTelegramBot\config.json` | **No** |
| Log | `%LOCALAPPDATA%\ClaudeTelegramBot\bot.log` | **No** |
| Archivos recibidos | `…\ClaudeTelegramBot\inbox\` | **No** |

El `config.json` queda además con permisos solo para tu usuario (`icacls`).

Si alguna vez tuviste el token dentro de OneDrive, ya estuvo en la nube: pídele
a @BotFather `/revoke` y pon el token nuevo con el instalador.

## Comandos

```
/new            conversación nueva
/pwd            directorio actual
/cd <ruta>      cambiar de directorio
/get <ruta>     que te mande un archivo
/mode <modo>    manual | acceptEdits | bypassPermissions
/sudo <clave>   permisos totales por 15 min
/lock           revocar /sudo ahora
/status         estado de la sesión
/id             tu ID de Telegram
/sh <comando>   PowerShell directo (si allowShell = true)
/stop           apagar el bot
```

## Arranque automático (opcional)

```
schtasks /create /tn "Claude Telegram Bot" /tr "powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"C:\ruta\a\bot-telegram\claude-telegram-bot.ps1\"" /sc onlogon
```

Se quita con `schtasks /delete /tn "Claude Telegram Bot" /f`.

## Pruebas

Corren sin red, sin el bot y sin tocar el config real:

```
python prueba-hablar.py      # limpieza del texto que se lee en voz alta
python prueba-escapado.py    # la ruta del audio no puede inyectar comandos (solo usa el parser de PowerShell, no ejecuta nada)
```

## Límites que siguen ahí

- Atiende **un mensaje a la vez**; lo demás espera en cola.
- El estado (directorio, hilo, sudo) vive en memoria: al cerrar la ventana se pierde.
- Respuestas en texto plano, cortadas cada 3900 caracteres.
- Sin tope de gasto.
- Álbumes de fotos: cada foto llega como mensaje aparte.
- La PC tiene que estar encendida y con internet.
- Cuando la app se actualice, la carpeta `2.1.260` cambia de nombre; el script
  busca la más nueva solo, pero el comando de login de arriba habrá que ajustarlo.
