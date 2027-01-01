#!/bin/zsh
# Compila Isla en modo release y la empaqueta como Isla.app firmada (ver firma.sh).
# Incluye mediaremote-adapter (BSD‑3) para leer «En reproducción» de cualquier app.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/firma.sh

ADAPTADOR_SRC="Vendor/mediaremote-adapter"
ADAPTADOR_BUILD=".build/adapter"

echo "▸ Compilando mediaremote-adapter…"
cmake -S "$ADAPTADOR_SRC" -B "$ADAPTADOR_BUILD" -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$ADAPTADOR_BUILD" --config Release >/dev/null

echo "▸ Compilando Isla…"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Isla"

APP="build/Isla.app"
echo "▸ Empaquetando $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Licencias" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/Isla"
cp Recursos/Info.plist "$APP/Contents/Info.plist"
cp Recursos/AppIcon.icns "$APP/Contents/Resources/"

# Adaptador: framework en Frameworks/, script y cliente de prueba en Resources/
ditto "$ADAPTADOR_BUILD/MediaRemoteAdapter.framework" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
cp "$ADAPTADOR_SRC/bin/mediaremote-adapter.pl" "$APP/Contents/Resources/"
cp "$ADAPTADOR_BUILD/MediaRemoteAdapterTestClient" "$APP/Contents/Resources/"
cp "$ADAPTADOR_SRC/LICENSE" "$APP/Contents/Resources/Licencias/mediaremote-adapter.txt"

[[ "$FIRMA" == "-" ]] && echo "▸ Firmando (ad hoc)…" || echo "▸ Firmando con Developer ID…"
codesign "${OPCIONES_FIRMA[@]}" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
codesign "${OPCIONES_FIRMA[@]}" "$APP/Contents/Resources/MediaRemoteAdapterTestClient"
codesign "${OPCIONES_FIRMA[@]}" --entitlements Recursos/Isla.entitlements "$APP"
codesign --verify --deep --strict "$APP"

echo "✓ Listo: $(pwd)/$APP"
echo "  Ábrela con:  open \"$(pwd)/$APP\""
