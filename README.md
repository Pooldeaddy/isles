<p align="center"><img src="icono.png" width="160" alt="Icono de Isles"></p>

# Isles

Una barra de islas de Liquid Glass para macOS, con tus apps y widgets. Puede ocupar el lugar del Dock y añade otra isla en el notch.

**[Descargar la última versión](https://github.com/Pooldeaddy/isles/releases/latest)**

Necesita macOS 26 o posterior y un Mac con Apple Silicon. Está firmada y notarizada por Apple.

Abre el `.dmg`, arrastra Isles a Aplicaciones y ábrela. Los ajustes están en su icono de la barra de menús.

## Compilar

Hace falta Xcode 27 y CMake (`brew install cmake`).

```bash
scripts/adaptador.sh
xcodebuild -project Isles.xcodeproj -scheme Isles -configuration Release -derivedDataPath build build
```

El proyecto firma con el certificado de su autor. Para compilar sin él, añade `CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=` a la segunda orden.

El funcionamiento por dentro está en [CLAUDE.md](CLAUDE.md). `Archivo/NOTCH` es el proyecto del que salió la isla del notch.

Isles usa [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), con licencia BSD de 3 cláusulas, incluida en `Vendor/mediaremote-adapter`.
