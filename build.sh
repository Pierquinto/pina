#!/bin/bash
# Compila Pina e la installa in ~/Applications.
# BUNDLE_ID si può cambiare per una propria distribuzione: BUNDLE_ID=com.tuodominio.pina ./build.sh
# SIGN_IDENTITY firma con un Developer ID (con hardened runtime): serve per l'aiutante di sistema,
# che con la sola firma locale non parte. Senza, la firma è locale ("-").
set -euo pipefail
cd "$(dirname "$0")"
BUNDLE_ID="${BUNDLE_ID:-app.pina.mac}"
VERSIONE="0.2.1"
swift build -c release
APP="${DEST:-$HOME/Applications}/Pina.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons"
cp .build/release/Pina "$APP/Contents/MacOS/Pina"
cp .build/release/PinaAiutante "$APP/Contents/MacOS/PinaAiutante"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Pina</string>
  <key>CFBundleDisplayName</key><string>Pina</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Pina</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSIONE</string>
  <key>CFBundleVersion</key><string>$VERSIONE</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# L'aiutante si firma per primo: il sigillo dell'app copre anche lui.
FIRMA="${SIGN_IDENTITY:--}"
OPZIONI=()
[ "$FIRMA" != "-" ] && OPZIONI=(--options runtime --timestamp)
codesign --force "${OPZIONI[@]+"${OPZIONI[@]}"}" --identifier "$BUNDLE_ID.aiutante" --sign "$FIRMA" "$APP/Contents/MacOS/PinaAiutante"
# L'aiutante di sistema: launchd lo avvia come root solo quando Pina lo chiama (SMAppService).
# L'app può stare in una cartella scrivibile dall'utente (~/Applications): il vincolo di avvio fa sì
# che launchd avvii solo un eseguibile firmato da questo team con questo identificativo, non uno sostituito.
TEAM=$(codesign -dv "$APP/Contents/MacOS/PinaAiutante" 2>&1 | sed -n 's/^TeamIdentifier=//p')
VINCOLO=""
if [ -n "$TEAM" ] && [ "$TEAM" != "not set" ]; then
  VINCOLO="<key>SpawnConstraint</key><dict><key>team-identifier</key><string>$TEAM</string><key>signing-identifier</key><string>$BUNDLE_ID.aiutante</string></dict>"
fi
cat > "$APP/Contents/Library/LaunchDaemons/$BUNDLE_ID.aiutante.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$BUNDLE_ID.aiutante</string>
  <key>BundleProgram</key><string>Contents/MacOS/PinaAiutante</string>
  <key>MachServices</key><dict><key>$BUNDLE_ID.aiutante</key><true/></dict>
  <key>AssociatedBundleIdentifiers</key><array><string>$BUNDLE_ID</string></array>
  $VINCOLO
</dict></plist>
PLIST
plutil -lint -s "$APP/Contents/Library/LaunchDaemons/$BUNDLE_ID.aiutante.plist"
codesign --force "${OPZIONI[@]+"${OPZIONI[@]}"}" --sign "$FIRMA" "$APP"
echo "Installata in $APP"
