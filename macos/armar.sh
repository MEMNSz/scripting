#!/bin/bash
# Arma Scripting.app (ventana propia) y el helper de PDF. Necesita las Command Line Tools: xcode-select --install
set -e
cd "$(dirname "$0")/.."
ROOT="$PWD"; APP="$ROOT/Scripting.app"
mkdir -p macos/bin "$APP/Contents/MacOS" "$APP/Contents/Resources"
echo "→ helper de PDF (WebKit)"; swiftc -O -swift-version 5 macos/html2pdf.swift -o macos/bin/html2pdf
echo "→ Scripting.app";          swiftc -O -swift-version 5 macos/ScriptingApp.swift -o "$APP/Contents/MacOS/Scripting"
VER="$(tr -d '[:space:]' < VERSION)"
# icono (opcional): icon.svg -> .icns
ICON=""
TMP="$(mktemp -d)"
if qlmanage -t -s 1024 -o "$TMP" icon.svg >/dev/null 2>&1 && [ -f "$TMP/icon.svg.png" ]; then
  mkdir "$TMP/s.iconset"
  for z in 16 32 128 256 512; do
    sips -z $z $z "$TMP/icon.svg.png" --out "$TMP/s.iconset/icon_${z}x${z}.png" >/dev/null
    sips -z $((z*2)) $((z*2)) "$TMP/icon.svg.png" --out "$TMP/s.iconset/icon_${z}x${z}@2x.png" >/dev/null
  done
  iconutil -c icns "$TMP/s.iconset" -o "$APP/Contents/Resources/Scripting.icns" && ICON="Scripting"
fi
rm -rf "$TMP"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Scripting</string>
  <key>CFBundleDisplayName</key><string>Scripting</string>
  <key>CFBundleIdentifier</key><string>com.memnsz.scripting</string>
  <key>CFBundleExecutable</key><string>Scripting</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VER</string>
  <key>CFBundleVersion</key><string>$VER</string>
  <key>CFBundleIconFile</key><string>$ICON</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>ScriptingDir</key><string>$ROOT</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Listo: $APP"
