#!/bin/zsh
# Regenera el icono de Mac (.icns), el de Windows (.ico) y el fondo del DMG a partir del código.
# Solo hace falta si se cambia el dibujo: los resultados ya están en el proyecto. Requiere ImageMagick para el .ico.
set -euo pipefail
cd "$(dirname "$0")"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
swift icono.swift "$TMP"
swift fondo-dmg.swift "$TMP"

C="$TMP/AppIcon.iconset"; mkdir "$C"
for n in 16 32 128 256 512; do
  cp "$TMP/icono-mac-$n.png" "$C/icon_${n}x${n}.png"
  cp "$TMP/icono-mac-$((n * 2)).png" "$C/icon_${n}x${n}@2x.png"
done
iconutil -c icns "$C" -o ../mac/Recursos/AppIcon.icns
tiffutil -cathidpicheck "$TMP/fondo.png" "$TMP/fondo@2x.png" -out "$TMP/fondo.tiff"
tiffutil -lzw "$TMP/fondo.tiff" -out ../mac/Recursos/FondoDMG.tiff
magick "$TMP"/icono-win-{16,24,32,48,64,128,256}.png ../windows/Isla/Isla.ico
cp "$TMP/icono-mac-512.png" icono.png
echo "✓ Iconos y fondo regenerados"
