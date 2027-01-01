# Análisis de Dynamic Notch y diseño de «Isla»

## 1. Qué es Dynamic Notch (v1.6.6, `com.Jackson.DynamicNotch`)

Proyecto de código abierto (github.com/jackson-storm/DynamicNotch) escrito en **Swift + SwiftUI**
(mínimo macOS 14). Analizado a partir del bundle instalado en `/Applications`: `Info.plist`,
entitlements, recursos, cadenas localizadas y símbolos del binario.

### 1.1 Cómo se dibuja la «isla»

| Pieza | Cómo lo hace |
|---|---|
| Ventana | Un `NSPanel` sin bordes, transparente, por encima de la barra de menús (`NNSWindowLevel`), visible en todos los Espacios y en pantalla completa. Para la pantalla de bloqueo usa **SkyLight** (framework privado, `SkyLightOperator`, `SkyLightSpaceLevel`) y así dibuja encima del login. |
| Geometría | `NotchGeometryCoordinator` / `CalculatedNotchGeometry`: lee el hueco físico de la muesca (`safeAreaInsets`, `auxiliaryTopLeftArea/RightArea`). En Macs sin muesca o monitores externos simula una píldora (`IsNotchlessScreenKey`, «Estilo sin muesca»). |
| Forma | `NotchShape`: rectángulo negro con esquinas superiores cóncavas (imitan la muesca del hardware) y esquinas inferiores redondeadas; borde (`stroke`) opcional configurable en grosor y opacidad. |
| Estados | `NotchState`: **cerrado** (solo la muesca), **compacto** (contenido a izquierda/derecha de la muesca: carátula + ecualizador, batería, temporizador…) y **expandido** (panel grande con páginas). |
| Animación | Muelles de SwiftUI con velocidad global configurable (rápido / normal / lento) y transiciones propias (`NotchTransitionModifier`). |
| Gestos | `GestureCoordinator`, `NotchExpandInteraction`, `NotchCollapseInteraction`: expandir al pasar el cursor o con pulsación prolongada, colapsar al hacer clic fuera o al salir el cursor, deslizar para descartar, háptica al entrar. |

### 1.2 Motor de eventos

El núcleo es un **motor de actividades con prioridades**:

- `NotchEngine` + `NotchEventCoordinator` reciben eventos de muchos *handlers*
  (`NotchMediaEventsHandler`, `NotchCalendarEventsHandler`, `NotchHUDEventsHandler`,
  `NotchConnectivityEventsHandler`, `NotchDownloadEventsHandler`, …).
- Cada contenido implementa `NotchContentProtocol` con una `NotchContentPriority`.
  Hay dos tipos: **actividades en vivo persistentes** (música, temporizador, VPN, descargas)
  y **notificaciones temporales** (Wi‑Fi conectado, batería baja, AirPods…) que se muestran
  unos segundos y luego vuelven a la actividad persistente de mayor prioridad.
- El usuario puede reordenar las prioridades en Ajustes.

### 1.3 Fuentes de datos (APIs del sistema)

| Función | API usada |
|---|---|
| En reproducción | **MediaRemote** (privado). Desde macOS 15.4 Apple lo bloquea a apps de terceros, así que usan `mediaremote-adapter` (BSD‑3, de ungive): un script Perl (`/usr/bin/perl` sí tiene permiso) que carga un framework puente y emite JSON. Para los comandos usan `MRMediaRemoteSendCommand`, `SetElapsedTime`, `SetShuffle/RepeatMode`. |
| Calendario | **EventKit** (`EKEventStore`), aviso X minutos antes, «Unirse a la reunión», modo privacidad. |
| Batería | IOKit Power Sources: cargando, carga completa, batería baja (con sonido). |
| Bluetooth | `IOBluetooth` + CoreBluetooth: conexión de AirPods/dispositivos y su batería. |
| Wi‑Fi / VPN / Hotspot | CoreWLAN, SystemConfiguration (`SCNetworkService`). |
| HUD de volumen/brillo/teclado | Intercepta teclas multimedia (`IOHIDEventService`) y oculta el HUD del sistema; brillo vía `DisplayServices` (privado). |
| Modos de Concentración | Lee `com.apple.focus.*` / `donotdisturb` (requiere Acceso total al disco para los iconos). |
| Temporizador | Lee el temporizador de la app Reloj (`com.apple.mobiletimerd`) o uno propio. |
| Descargas | Vigila la carpeta Descargas (`com.apple.progress.fractionCompleted`). |
| Bandeja / AirDrop | Arrastrar archivos a la muesca, bandeja temporal, compartir por AirDrop (`NSSharingService`). |
| Pantalla de bloqueo | Notificaciones distribuidas de bloqueo/desbloqueo, panel multimedia y letras en el bloqueo. |
| Otros | Cámara (espejo), discos externos, capturas/grabaciones de pantalla, «Face ID» con la cámara, actualizaciones desde GitHub. |

### 1.4 Permisos que pide

Automatización (Apple Events), Calendarios, Cámara, Bluetooth, Red local, Accesibilidad
(para atajos y HUD) y opcionalmente Acceso total al disco. **No está en sandbox** (no podría
usar SkyLight, IOHID ni MediaRemote), por eso se distribuye fuera de la Mac App Store.

## 2. Diseño de nuestra app: «Isla»

Mismo concepto (isla negra compacta ↔ expandida) pero con forma de **píldora flotante**, al estilo
Dynamic Island: junto al borde superior sin tocarlo (posición ajustable), esquinas continuas, sombra suave y un filo sutil.
En Mac se puede volver al estilo muesca desde Ajustes. Código, nombre e iconos propios. Todo en **español**: interfaz, fechas (`es_ES`), código y documentación.

### 2.1 Arquitectura común (igual en Mac y Windows)

```
Servicios (datos del SO)  ──►  ModeloNotch (estado + prioridades)  ──►  Vistas
  Multimedia                    estado: cerrado | compacto | expandido     Compacta (izq/dcha)
  Calendario + Recordatorios    actividad persistente de mayor prioridad   Expandida (pestañas)
  Agentes (Claude Code, Codex)  cola de avisos temporales                  Ajustes
  Batería
  Temporizador / Pomodoro
  Portapapeles
  Bandeja de archivos
```

Prioridad de la vista compacta (de mayor a menor): aviso temporal → temporizador en marcha →
reunión en < 10 min → agentes trabajando → música sonando → cerrado.

### 2.2 macOS — Swift 6 + SwiftUI + AppKit (`mac/`)

| Función | Implementación |
|---|---|
| Ventana | `NSPanel` no activante, nivel por encima de la barra de menús, todos los Espacios. Deja pasar los clics fuera de la isla (`ignoresMouseEvents` dinámico según la posición del ratón). |
| En reproducción | **MediaRemote vía `mediaremote-adapter`** (BSD‑3, en `Vendor/`, compilado por nosotros): `/usr/bin/perl` carga el framework y emite JSON en streaming → cualquier app, navegadores incluidos, con carátula, progreso y controles. Isla comprueba al arrancar (`test`) que macOS lo permite; si no, o si el proceso falla 5 veces seguidas, cae a **AppleScript** sobre Música y Spotify. |
| Calendario y recordatorios | EventKit (acceso completo, macOS 14+). Detecta enlaces de Zoom / Meet / Teams / Webex y muestra «Unirse». Recordatorios: lista de hoy y vencidos, marcar como hechos. |
| Agentes | `LectorAgentes` consulta cada 2 s, en segundo plano, los registros locales de Claude Code y Codex. Hay registros de casi 1 GB: solo lee el final y lo que se va añadiendo. El fin de turno se confirma en dos lecturas para no avisar en falso. |
| Varias pantallas | Sigue al cursor cuando lleva 250 ms en otra pantalla y la isla no está abierta. |
| Batería | `IOPSNotificationCreateRunLoopSource`. |
| Extras | Temporizador / Pomodoro, bandeja de archivos con arrastrar y soltar, historial de portapapeles (desactivado por defecto). |

### 2.3 Windows — C# (.NET 10) + WPF + APIs WinRT (`windows/`)

| Función | Implementación |
|---|---|
| Ventana | WPF sin bordes, transparente, `Topmost`, centrada arriba (no existe muesca: se dibuja la píldora). No aparece en la barra de tareas; icono en la bandeja del sistema. |
| En reproducción | `GlobalSystemMediaTransportControlsSessionManager` (API pública y oficial: Spotify, navegadores, Música, etc.). Mejor que en Mac. |
| Calendario | `Windows.ApplicationModel.Appointments` (calendario de Windows/Outlook). Requiere empaquetar como MSIX con la capacidad `appointments`. Alternativa: Microsoft Graph. |
| Recordatorios | Windows no tiene recordatorios del sistema: almacén local JSON + notificación. Fase 2: Microsoft To Do vía Graph. |
| Agentes | `LectorAgentes.cs`, sin dependencias de interfaz: misma lógica que en Mac. |
| Varias pantallas | Sigue al cursor; se coloca en píxeles físicos para respetar la escala de cada monitor. |
| Batería | `Windows.System.Power.PowerManager`. |
| Extras | Temporizador / Pomodoro, bandeja de archivos, portapapeles. |

¿Por qué WPF y no WinUI 3? WPF permite ventanas realmente transparentes con forma libre
(`AllowsTransparency`) sin trucos, y desde .NET accede igual a todas las APIs WinRT.

### 2.4 Hoja de ruta (ideas «guays»)

1. **HUD propio** de volumen y brillo (Mac: CGEventTap + Accesibilidad; Windows: `IAudioEndpointVolume`).
2. **AirPods / Bluetooth** conectados con nivel de batería.
3. **Letras sincronizadas** de la canción (LRCLIB, API libre).
4. **Tiempo** del día (Open‑Meteo, sin clave).
5. **Espejo de cámara** rápido antes de una videollamada.
6. **Descargas en curso** con barra de progreso.
7. **Modo Concentración**: el Pomodoro activa «No molestar».
8. **Visualizador de audio real** (Mac: ScreenCaptureKit audio; Windows: WASAPI loopback).
9. **Atajos de teclado globales** para abrir la isla o pausar la música.
10. **Sincronización entre equipos** de la bandeja y los recordatorios.
