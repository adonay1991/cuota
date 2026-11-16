#!/usr/bin/env bash
# Con solo las Command Line Tools, el backend de build de SwiftPM no siempre carga el
# plugin de macros de swift-testing («plugin for module 'TestingMacros' not found»).
# Se le pasa la ruta a mano; con Xcode completo no hace falta.
set -euo pipefail
cd "$(dirname "$0")/.."
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$plugins" ]; then
  exec swift test -Xswiftc -plugin-path -Xswiftc "$plugins" "$@"
fi
exec swift test "$@"
