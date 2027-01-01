<img src="diseno/icono.png" width="128" alt="Icono de Isla">

# Isla

Tu muesca convertida en una isla viva, para **macOS** y **Windows**, con código nativo en cada
plataforma y todo en español.

| | macOS (`mac/`) | Windows (`windows/`) |
|---|---|---|
| Lenguaje | Swift 6 · SwiftUI + AppKit | C# · .NET 10 · WPF + APIs WinRT |
| Dónde aparece | Píldora flotante junto al borde superior, estilo Dynamic Island (opcional: modo muesca) | Píldora flotante junto al borde superior |
| En reproducción | Cualquier app, navegadores incluidos (MediaRemote vía `mediaremote-adapter`); plan B: Música y Spotify por AppleScript | Cualquier app que use los controles multimedia de Windows (Spotify, navegadores…) |
| Calendario | EventKit (Calendario de macOS) | Calendario de Windows (requiere empaquetado MSIX) |
| Recordatorios | Recordatorios de macOS (EventKit) | Locales, con lenguaje natural («… a las 17:30», «… en 20 min») |
| Agentes | Claude Code y Codex: estado, tokens, tareas y avisos | Igual |
| Extras | Batería · Temporizador/Pomodoro · Bandeja de archivos + AirDrop · Portapapeles | Batería · Temporizador/Pomodoro · Bandeja de archivos · Portapapeles |

El análisis de Dynamic Notch y la arquitectura están en [docs/ANALISIS.md](docs/ANALISIS.md).

## Cómo funciona la isla

Una píldora negra flotante, separada del borde superior (como la Dynamic Island), con cuatro
estados y animación de muelle. En Ajustes se elige la separación del borde y la posición horizontal
(se ve al momento), si sigue al cursor entre pantallas, si se oculta cuando no hay actividad y, en Mac,
el estilo muesca.

- **Cerrada**: píldora pequeña en reposo.
- **Compacta**: actividad a los lados de la píldora (carátula + ecualizador, cuenta atrás, reunión inminente).
- **Aviso**: notificación breve (cargando, batería baja, canción nueva, reunión en 5 min, Pomodoro terminado…).
- **Expandida**: al pasar el cursor; pestañas Inicio · Agentes · Calendario · Recordatorios · Temporizador · Bandeja · Portapapeles.

Prioridad de la vista compacta: aviso → temporizador → reunión en menos de N minutos → agentes → música.
Si suena música mientras trabaja un agente, se ven los dos: carátula a la izquierda y anillo a la derecha.

## Agentes: Claude Code y Codex

La pestaña **Agentes** muestra cada sesión abierta con su estado, el tiempo que lleva, los tokens generados
en el turno, los que ocupa la conversación y la lista de tareas. Isla avisa cuando una sesión termina y
cuando necesita una respuesta.

Todo se lee en local y no se envía nada. Son archivos internos de cada herramienta, sin formato
garantizado: una actualización suya puede obligar a adaptar `LectorAgentes`.

| | Claude Code | Codex |
|---|---|---|
| Estado | `~/.claude/sessions/<pid>.json` | Eventos `task_started` / `task_complete` de `~/.codex/sessions/**/rollout-*.jsonl` |
| Tokens | `usage` de cada mensaje en `~/.claude/projects/**/<sesión>.jsonl` | Eventos `token_count` |
| Tareas | Lista de tareas de la sesión | Herramienta `update_plan` |
| «Necesita tu respuesta» | Sí | No: Codex no lo guarda en disco |

Límites: no se suman los tokens de los subagentes; una sesión de Codex sin actividad durante 30 minutos
se da por parada; en Windows no se ven las sesiones que corren dentro de WSL.

## macOS

Requisitos: macOS 14 o superior y Xcode 16 o superior.

```bash
cd mac
./scripts/compilar.sh          # genera build/Isla.app (universal y firmada)
open build/Isla.app
```

Para crear el instalador (`build/Isla-<versión>.dmg`, con la ventana de «arrastra a Aplicaciones»):

```bash
./scripts/crear-dmg.sh
```

**Firma.** Los scripts usan el primer certificado *Developer ID Application* del llavero; si no hay,
firman ad hoc (`FIRMA=-` lo fuerza). Para que otros Macs la abran sin avisos, falta notarizar:

```bash
xcrun notarytool store-credentials isla-notarizacion   # solo la primera vez
./scripts/notarizar.sh                                 # envía el DMG a Apple y le grapa el resultado
```

Sin notarizar, en otro Mac hay que ir a Ajustes del Sistema › Privacidad y seguridad › «Abrir igualmente».

El icono y el fondo del DMG se dibujan con código en `diseno/`; `diseno/generar.sh` los regenera
(requiere ImageMagick para el `.ico` de Windows).

Para desarrollar: `open Package.swift` en Xcode, o `swift run`. Para probar estados sin interacción:
`.build/debug/Isla --expandida=agentes`, `--aviso`, `--abrir-cerrar` o `--ajustes`. Con
`--carpeta-claude=` y `--carpeta-codex=` se leen agentes de carpetas de ejemplo.

Requiere CMake (`brew install cmake`) para compilar el adaptador de MediaRemote, que va en
`Vendor/mediaremote-adapter` (licencia BSD‑3, incluida en la app en `Resources/Licencias`).
Se puede desactivar en Ajustes › Actividades.

Permisos que pedirá: Calendarios, Recordatorios y Automatización (Música/Spotify).
Con firma ad hoc, macOS olvida los permisos en cada recompilación; con un certificado
Developer ID se conservan.

## Windows

Requisitos: Windows 10 2004+ / Windows 11 y .NET 10 SDK.

```powershell
cd windows\Isla
dotnet run
# o para distribuir:
dotnet publish -c Release -r win-x64 --self-contained -p:PublishSingleFile=true
```

Desde macOS/Linux se puede compilar (no ejecutar) con `dotnet build` para validar el código.

**Calendario en Windows**: `AppointmentStore` solo funciona con identidad de paquete. Para activarlo,
empaqueta Isla como MSIX (proyecto *Windows Application Packaging Project* en Visual Studio o
`winapp`/`makeappx`) y declara en `Package.appxmanifest`:

```xml
<Capabilities>
  <uap:Capability Name="appointments" />
</Capabilities>
```

Sin empaquetar, todo lo demás funciona y la pestaña Calendario lo explica.

## Hoja de ruta

Ver la sección 2.4 de [docs/ANALISIS.md](docs/ANALISIS.md): HUD de volumen/brillo, AirPods,
letras sincronizadas, tiempo, espejo de cámara, descargas, Concentración, visualizador real,
atajos globales y sincronización.
