#!/bin/bash
# Fabrique « Mon Patrimoine.app » sur ce Mac et l'installe dans Applications.
set -e
cd "$(dirname "$0")"
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo ""
  echo "→ Il manque les outils de développement d'Apple (gratuits)."
  echo "  Une fenêtre va s'ouvrir : clique sur « Installer » et attends la fin (quelques minutes)."
  echo "  Ensuite, relance exactement la même commande."
  xcode-select --install 2>/dev/null || true
  exit 1
fi
APP="/Applications/Mon Patrimoine.app"
TMP="$(mktemp -d)"
echo "→ Compilation de l'app…"
xcrun swiftc -O -swift-version 5 main.swift -o "$TMP/MonPatrimoine" -framework Cocoa -framework WebKit
if [ -z "$MP_AUTO" ]; then osascript -e 'tell application "Mon Patrimoine" to quit' >/dev/null 2>&1 || true; fi
sleep 1
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/web"
cp "$TMP/MonPatrimoine" "$APP/Contents/MacOS/MonPatrimoine"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
WEB=.; [ -f index.html ] || WEB=..
cp "$WEB/index.html" "$WEB/jspdf.umd.min.js" "$APP/Contents/Resources/web/"
codesign --force --deep -s - "$APP" >/dev/null 2>&1 || true
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
touch "$APP"
echo "✓ C'est prêt : « Mon Patrimoine » est dans tes Applications."
open "$APP"
