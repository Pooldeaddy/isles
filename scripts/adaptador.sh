#!/bin/zsh
# Compila mediaremote-adapter (BSD-3) para leer lo que suena en cualquier app.
# Solo hace falta la primera vez o si cambia Vendor/mediaremote-adapter. Requiere cmake.
# El macOS mínimo es el mismo que el del proyecto.
set -euo pipefail
cd "$(dirname "$0")/.."
cmake -S Vendor/mediaremote-adapter -B Vendor/adaptador -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 >/dev/null
cmake --build Vendor/adaptador --config Release >/dev/null
ls -d Vendor/adaptador/MediaRemoteAdapter.framework Vendor/adaptador/MediaRemoteAdapterTestClient
