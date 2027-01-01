# Isles

App nativa de macOS: una barra de islas de Liquid Glass con apps y widgets que puede sustituir al Dock, más otra isla en el notch. Modular: cada función nueva entra como widget o módulo con su interruptor y sus opciones, nunca siempre activa.

Responde en español. La interfaz, las notas de versión y los comentarios también van en español.

## Preparar un Mac nuevo

1. Xcode 27.3 y `brew install cmake gh`.
2. `scripts/adaptador.sh`: compila `Vendor/adaptador`, que no está en git. Sin él, Xcode no compila la app.
3. Certificado «Developer ID Application» (equipo 39A739K44P) con su clave privada en el llavero. La firma es manual.
4. Solo para publicar: `gh auth login` y `xcrun notarytool store-credentials isla-notarizacion`.

Compilar:

```bash
xcodebuild -project Isles.xcodeproj -scheme Isles -configuration Release -derivedDataPath build build
```

La app queda en `build/Build/Products/Release/Isles.app`. Los ajustes viven en `~/Library/Application Support/Isles/config.json`.

## Código

- Swift 6 con `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, arm64, macOS 26 como mínimo. SwiftUI sobre `NSPanel` que no activan la app. Sin Swift Package Manager.
- La carpeta `Isles/` está sincronizada con el proyecto: un archivo nuevo entra solo.
- Código nuevo: identificadores en inglés y comentarios en español. Lo que viene de NOTCH (`Isles/Notch` y los `Servicio…`) conserva sus identificadores en español.
- `Archivo/NOTCH` es el proyecto original del notch; solo de consulta.
- Dock+ es de terceros y Smooth es GPL-3: solo ideas, nunca código ni recursos.

| Carpeta | Qué hay |
|---|---|
| `Config` | Modelo de la barra, guardado y migraciones |
| `Dock` | Ocultar y restaurar el Dock del sistema |
| `Models` | Estado de la barra, arrastre, tamaño y apps abiertas |
| `Notch` | La isla del notch o píldora |
| `Services` | Multimedia, tiempo, portapapeles, ventanas, menús del Dock… |
| `Settings` | Ventana de ajustes |
| `Views`, `Widgets`, `Windows` | Interfaz, widgets y paneles |

## Al probar

- Si Isles sustituye al Dock, ciérrala siempre con una salida normal (SIGTERM, nunca SIGKILL) antes de cambiar la app: al salir restaura el Dock. Cada arranque reinicia el Dock del sistema, y el globo de Mail no vuelve hasta que cambia su número.
- No cambies el ajuste que sustituye al Dock: lo decide el usuario. Tampoco añadas ni quites nada de su barra sin que lo pida.
- Edita `config.json` solo con Isles cerrada y con una copia hecha.
- Para probar sin tocar la app de diario, usa una copia con otro bundle id y otra carpeta de ajustes.
- No muestres el contenido de notas, portapapeles ni notificaciones; bastan recuentos.
- El aviso «failed with exit code 0 but produced no further output» al compilar es inofensivo.

## Lo que no es evidente

- **Ventanas fuera de pantalla** (minimizadas, en otro Space o a pantalla completa): ScreenCaptureKit falla con ellas. `WindowShot.swift` usa la función privada `CGSHWCaptureWindowList`.
- **Pantalla completa:** macOS crea una ventana aparte para la barra de herramientas. `isToolbar` la descarta para que no salga como una segunda previsualización.
- **Menús del Dock:** `DockMenus.swift` abre por Accesibilidad el menú real del icono, lo lee y lo cierra. Se ve uno o dos fotogramas.
- **Ancho del notch por debajo del 100 %:** el hueco de la cámara no puede ser más estrecho que la cámara; lo que encoge son las alas.
- **Contenido compacto del notch:** se dibuja a su tamaño real con `escala`; con `scaleEffect` salía borroso.

## Publicar una versión

1. Sube `MARKETING_VERSION` y `CURRENT_PROJECT_VERSION`, las dos veces que aparece cada una.
2. Escribe las novedades en `notas/<versión>.md`.
3. `scripts/publicar.sh` prepara el DMG notarizado en `build/publicar/`. Con `--publicar` además crea la versión en `Pooldeaddy/isles`.

Publica solo cuando el usuario lo pida. Los commits van con el correo noreply de GitHub.

## Sin probar (a 1 de enero de 2027, versión 0.4.1)

- El arreglo de la doble previsualización con Rumba; se probó con una app de prueba.
- Los anchos del notch en un Mac con cámara; se probaron con una simulada.
- La app en un Mac con macOS 26.
- Del menú derecho: Vaciar papelera, Abrir al iniciar sesión, Mostrar todas las ventanas, Ocultar, Salir y Forzar salida.
