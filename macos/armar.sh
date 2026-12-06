#!/bin/bash
# Arma Scripting.app (ventana propia) y el helper de PDF. Necesita las Command Line Tools: xcode-select --install
#   ./macos/armar.sh         -> Scripting.app junto al código (para desarrollar)
#   ./macos/armar.sh --dmg   -> dist/Scripting-<versión>-macOS.dmg (app autocontenida, Intel + Apple Silicon)
set -e
cd "$(dirname "$0")/.."
ROOT="$PWD"; VER="$(tr -d '[:space:]' < VERSION)"
DMG=0; [ "$1" = "--dmg" ] && DMG=1
if [ $DMG = 1 ]; then OUT="$ROOT/dist"; STAGE="$OUT/stage"; APP="$STAGE/Scripting.app"; rm -rf "$STAGE"; else APP="$ROOT/Scripting.app"; fi
mkdir -p macos/bin "$APP/Contents/MacOS" "$APP/Contents/Resources"

# compila para esta Mac; con --dmg, también para Intel y se unen en un binario universal
build() {  # $1 = fuente.swift  $2 = salida
  if [ $DMG = 1 ]; then
    T="$(mktemp -d)"
    swiftc -O -swift-version 5 -target arm64-apple-macos13.0  "$1" -o "$T/a" && \
    swiftc -O -swift-version 5 -target x86_64-apple-macos13.0 "$1" -o "$T/x" && \
    lipo -create "$T/a" "$T/x" -output "$2" || { echo "(sin universal: compilo solo para esta Mac)"; swiftc -O -swift-version 5 "$1" -o "$2"; }
    rm -rf "$T"
  else
    swiftc -O -swift-version 5 "$1" -o "$2"
  fi
}
echo "→ helper de PDF (WebKit)"; build macos/html2pdf.swift macos/bin/html2pdf
echo "→ Scripting.app";          build macos/ScriptingApp.swift "$APP/Contents/MacOS/Scripting"

if [ $DMG = 1 ]; then  # copia autocontenida del código dentro del .app
  R="$APP/Contents/Resources/app"; mkdir -p "$R/macos/bin"
  cp server.py index.html VERSION manifest.webmanifest icon.svg LICENSE "$R/"
  rsync -a --exclude node_modules --exclude .wrangler diccionario vendor sync "$R/"
  cp macos/bin/html2pdf "$R/macos/bin/"
  PLIST_DIR=""
else
  PLIST_DIR="<key>ScriptingDir</key><string>$ROOT</string>"
fi

# icono (opcional): icon.svg -> .icns
ICON=""; TMP="$(mktemp -d)"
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
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  $PLIST_DIR
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

if [ $DMG = 1 ]; then
  ln -sfn /Applications "$STAGE/Applications"
  F="$OUT/Scripting-$VER-macOS.dmg"; rm -f "$F"
  hdiutil create -volname "Scripting $VER" -srcfolder "$STAGE" -ov -format UDZO "$F" >/dev/null
  rm -rf "$STAGE"
  echo "Listo: $F ($(du -h "$F" | cut -f1))"
else
  echo "Listo: $APP"
fi
