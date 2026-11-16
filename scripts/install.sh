#!/usr/bin/env bash
# Compila Cuota, la instala en ~/Applications/Cuota.app y la deja arrancando al iniciar
# sesión con un LaunchAgent. Repetirlo actualiza la app y la reinicia.
#   scripts/install.sh            instala o actualiza
#   scripts/install.sh --remove   la para y borra la app y el LaunchAgent
set -euo pipefail
cd "$(dirname "$0")/.."

etiqueta="com.adonay1991.cuota"
app="$HOME/Applications/Cuota.app"
agente="$HOME/Library/LaunchAgents/$etiqueta.plist"
dominio="gui/$(id -u)"

launchctl bootout "$dominio/$etiqueta" 2>/dev/null || true

if [ "${1:-}" = "--remove" ]; then
  rm -f "$agente"
  if [ -d "$app" ]; then (cd "$HOME/Applications" && rm -r Cuota.app); fi
  echo "Cuota desinstalada (la caché queda en ~/Library/Caches/cuota)."
  exit 0
fi

swift build -c release --product Cuota
binario="$(swift build -c release --show-bin-path)/Cuota"

mkdir -p "$app/Contents/MacOS"
cp "$binario" "$app/Contents/MacOS/Cuota"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$etiqueta</string>
  <key>CFBundleName</key><string>Cuota</string>
  <key>CFBundleExecutable</key><string>Cuota</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"

mkdir -p "$(dirname "$agente")"
cat > "$agente" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$etiqueta</string>
  <key>ProgramArguments</key><array><string>$app/Contents/MacOS/Cuota</string></array>
  <key>RunAtLoad</key><true/>
  <!-- Se relanza si se cae, pero no si se sale desde el menú (salida 0). -->
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
PLIST

launchctl bootstrap "$dominio" "$agente"
echo "Cuota instalada en $app y arrancada ($etiqueta)."
