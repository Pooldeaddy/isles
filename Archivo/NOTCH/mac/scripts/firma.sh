# Elige con qué firmar. Se carga con `source` desde los demás scripts.
#  · Por defecto, el primer certificado «Developer ID Application» del llavero; si no hay, firma ad hoc.
#  · FIRMA=- fuerza la firma ad hoc; FIRMA="<huella o nombre>" elige otro certificado.
if [[ -z "${FIRMA:-}" ]]; then
  FIRMA="$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')"
  FIRMA="${FIRMA:--}"
fi
export FIRMA
if [[ "$FIRMA" == "-" ]]; then
  OPCIONES_FIRMA=(--force --sign -)
else
  # Entorno reforzado y sello de tiempo de Apple: los exige la notarización.
  OPCIONES_FIRMA=(--force --sign "$FIRMA" --options runtime --timestamp)
fi
