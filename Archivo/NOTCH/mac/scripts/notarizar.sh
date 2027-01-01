#!/bin/zsh
# Envía el DMG a Apple para notarizarlo y le grapa el resultado.
# Antes, una sola vez, guarda tus credenciales en el llavero:
#   xcrun notarytool store-credentials isla-notarizacion
set -euo pipefail
cd "$(dirname "$0")/.."
PERFIL="${PERFIL:-isla-notarizacion}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Recursos/Info.plist)"
DMG="build/Isla-$VERSION.dmg"
[[ -f "$DMG" ]] || { echo "✗ No existe $DMG. Ejecuta antes scripts/crear-dmg.sh" >&2; exit 1; }
DATOS_FIRMA="$(codesign -dvv "$DMG" 2>&1 || true)"
[[ "$DATOS_FIRMA" == *"Authority=Developer ID Application"* ]] \
  || { echo "✗ El DMG no está firmado con Developer ID" >&2; exit 1; }

echo "▸ Enviando $DMG a Apple (suele tardar unos minutos)…"
RESULTADO="$(xcrun notarytool submit "$DMG" --keychain-profile "$PERFIL" --wait --output-format json)"
ESTADO="$(plutil -extract status raw -o - - <<<"$RESULTADO")"
ID="$(plutil -extract id raw -o - - <<<"$RESULTADO")"
if [[ "$ESTADO" != "Accepted" ]]; then
  echo "✗ Apple no lo ha aceptado ($ESTADO). Motivos:" >&2
  xcrun notarytool log "$ID" --keychain-profile "$PERFIL" >&2
  exit 1
fi
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
echo "✓ Notarizado: $(pwd)/$DMG"
