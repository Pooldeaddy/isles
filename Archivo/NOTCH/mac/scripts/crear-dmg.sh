#!/bin/zsh
# Compila Isla y genera build/Isla-<versión>.dmg con la ventana de «arrastra a Aplicaciones».
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/firma.sh

./scripts/compilar.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Recursos/Info.plist)"
DMG="build/Isla-$VERSION.dmg"
VOLUMEN="Instalar Isla"
TMP="$(mktemp -d)"
MONTAJE=""
limpiar() {
  [[ -n "$MONTAJE" ]] && hdiutil detach "$MONTAJE" -quiet 2>/dev/null || true
  rm -rf "$TMP"
}
trap limpiar EXIT

if [[ -d "/Volumes/$VOLUMEN" ]]; then
  echo "✗ Ya hay un disco «$VOLUMEN» montado. Expúlsalo y vuelve a intentarlo." >&2
  exit 1
fi

echo "▸ Preparando el disco…"
mkdir -p "$TMP/raiz/.fondo"
ditto build/Isla.app "$TMP/raiz/Isla.app"
ln -s /Applications "$TMP/raiz/Aplicaciones"
cp Recursos/FondoDMG.tiff "$TMP/raiz/.fondo/fondo.tiff"
hdiutil create -volname "$VOLUMEN" -srcfolder "$TMP/raiz" -fs HFS+ -format UDRW -ov "$TMP/rw.dmg" -quiet
MONTAJE="/Volumes/$VOLUMEN"
hdiutil attach "$TMP/rw.dmg" -nobrowse -readwrite -noverify -noautoopen -quiet
cp Recursos/AppIcon.icns "$MONTAJE/.VolumeIcon.icns"
xcrun SetFile -a C "$MONTAJE"

echo "▸ Colocando los iconos…"
swift scripts/disenar-dmg.swift "$MONTAJE"
sync
rm -rf "$MONTAJE/.fseventsd"

echo "▸ Comprimiendo…"
hdiutil detach "$MONTAJE" -quiet
MONTAJE=""
rm -f "$DMG"
hdiutil convert "$TMP/rw.dmg" -format ULFO -o "$DMG" -quiet
if [[ "$FIRMA" != "-" ]]; then
  codesign --force --sign "$FIRMA" --timestamp "$DMG"
  codesign --verify --strict "$DMG"
fi
hdiutil verify "$DMG" -quiet
echo "✓ Listo: $(pwd)/$DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
