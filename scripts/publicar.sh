#!/bin/zsh
# Saca una versión de Isles: compila, monta el DMG, lo notariza y, con --publicar, lo sube a GitHub Releases.
# La versión es MARKETING_VERSION del proyecto; las novedades, notas/<versión>.md.
#   scripts/publicar.sh              prepara build/publicar/Isles-<versión>.dmg
#   scripts/publicar.sh --publicar   lo mismo y además crea la versión en GitHub
# Una sola vez por Mac: xcrun notarytool store-credentials <PERFIL>
set -euo pipefail
cd "$(dirname "$0")/.."
PERFIL="${PERFIL:-isla-notarizacion}"
REPO="${REPO:-Pooldeaddy/isles}"
# Aparte de build/, donde está la Isles que se usa a diario.
SALIDA="build/publicar"
VOLUMEN="Instalar Isles"
FIRMA="Developer ID Application"
mkdir -p "$SALIDA"

ajuste() { xcodebuild -project Isles.xcodeproj -scheme Isles -configuration Release -showBuildSettings 2>/dev/null | awk -v n="$1" '$1 == n {print $3; exit}'; }
VERSION="$(ajuste MARKETING_VERSION)"
NOTAS="notas/$VERSION.md"
DMG="$SALIDA/Isles-$VERSION.dmg"
if [[ "${1:-}" == "--publicar" ]]; then
  [[ -f "$NOTAS" ]] || { echo "✗ Faltan las novedades en $NOTAS" >&2; exit 1; }
  ! gh release view "v$VERSION" -R "$REPO" >/dev/null 2>&1 || { echo "✗ La $VERSION ya está publicada. Sube MARKETING_VERSION." >&2; exit 1; }
fi
[[ ! -d "/Volumes/$VOLUMEN" ]] || { echo "✗ Ya hay un disco «$VOLUMEN» montado. Expúlsalo y vuelve a intentarlo." >&2; exit 1; }

echo "▸ Compilando Isles $VERSION…"
# Sin símbolos, que llevan dentro las rutas de este Mac, y con el sello de tiempo que pide la notarización.
xcodebuild -project Isles.xcodeproj -scheme Isles -configuration Release -derivedDataPath "$SALIDA/datos" -quiet \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES OTHER_CODE_SIGN_FLAGS=--timestamp clean build
APP="$SALIDA/datos/Build/Products/Release/Isles.app"
codesign --verify --deep --strict "$APP"
! codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow || { echo "✗ La app lleva el permiso de depuración" >&2; exit 1; }
! grep -rqaE "$HOME/|$PWD/" "$APP" || { echo "✗ La app lleva rutas de este Mac:" >&2; grep -rlaE "$HOME/|$PWD/" "$APP" >&2; exit 1; }
# Una pieza que pida un macOS más nuevo que la app no funcionaría en los Mac con el mínimo.
MINIMO="$(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist")"
autoload -Uz is-at-least
find "$APP" -type f -perm +111 | while read -r PIEZA; do
  for PIDE in $(vtool -show-build "$PIEZA" 2>/dev/null | awk '$1 == "minos" {print $2}'); do
    is-at-least "$PIDE" "$MINIMO" || { echo "✗ ${PIEZA:t} pide macOS $PIDE y la app $MINIMO" >&2; exit 1; }
  done
done

echo "▸ Montando el disco…"
TMP="$(mktemp -d)"; MONTAJE=""
limpiar() {
  [[ -z "$MONTAJE" ]] || hdiutil detach "$MONTAJE" -quiet 2>/dev/null || true
  rm -rf "$TMP"
}
trap limpiar EXIT
mkdir -p "$TMP/raiz/.fondo"
ditto "$APP" "$TMP/raiz/Isles.app"
ln -s /Applications "$TMP/raiz/Aplicaciones"
swift scripts/fondo-dmg.swift "$TMP"
tiffutil -cathidpicheck "$TMP/fondo.png" "$TMP/fondo@2x.png" -out "$TMP/fondo.tiff" >/dev/null
tiffutil -lzw "$TMP/fondo.tiff" -out "$TMP/raiz/.fondo/fondo.tiff" >/dev/null
hdiutil create -volname "$VOLUMEN" -srcfolder "$TMP/raiz" -fs HFS+ -format UDRW -ov "$TMP/rw.dmg" -quiet
MONTAJE="/Volumes/$VOLUMEN"
hdiutil attach "$TMP/rw.dmg" -nobrowse -readwrite -noverify -noautoopen -quiet
cp "$APP/Contents/Resources/AppIcon.icns" "$MONTAJE/.VolumeIcon.icns"
xcrun SetFile -a C "$MONTAJE"
swift scripts/disenar-dmg.swift "$MONTAJE"
sync
rm -rf "$MONTAJE/.fseventsd"
hdiutil detach "$MONTAJE" -quiet
MONTAJE=""
rm -f "$DMG"
hdiutil convert "$TMP/rw.dmg" -format ULFO -o "$DMG" -quiet
codesign --force --sign "$FIRMA" --timestamp "$DMG"
hdiutil verify "$DMG" -quiet

echo "▸ Notarizando con Apple (unos minutos)…"
RESULTADO="$(xcrun notarytool submit "$DMG" --keychain-profile "$PERFIL" --wait --output-format json)"
ESTADO="$(plutil -extract status raw -o - - <<<"$RESULTADO")"
if [[ "$ESTADO" != "Accepted" ]]; then
  echo "✗ Apple no lo ha aceptado ($ESTADO). Motivos:" >&2
  xcrun notarytool log "$(plutil -extract id raw -o - - <<<"$RESULTADO")" --keychain-profile "$PERFIL" >&2
  exit 1
fi
xcrun stapler staple -q "$DMG"
xcrun stapler validate -q "$DMG"
echo "✓ Listo: $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"

[[ "${1:-}" == "--publicar" ]] || exit 0
echo "▸ Publicando en $REPO…"
gh release create "v$VERSION" "$DMG" -R "$REPO" --title "Isles $VERSION" --notes-file "$NOTAS"
