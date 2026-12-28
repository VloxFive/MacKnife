#!/bin/sh
# Baut und signiert build/Sidelight.app. Gleiche Signatur bei jedem Build -> Berechtigungen bleiben erhalten.
set -e
cd "$(dirname "$0")"
swift build -c release
# Außerhalb des Schreibtischs: dort hängt macOS Attribute an, die das Signieren verhindern.
APP="$HOME/Applications/Sidelight.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Sidelight" "$APP/Contents/MacOS/Sidelight"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Fertig übersetzt aus Resources/Sidelight.icon (siehe .github/workflows/icon.yml).
cp Resources/Icon/* "$APP/Contents/Resources/"
xattr -cr "$APP"
# Ohne das eigene Zertifikat (z. B. auf einem fremden Mac) ad hoc signieren; dann fragt macOS nach jedem Build neu.
. ./signing.sh
codesign --force --sign "$SIGN" --identifier local.sidelight "$APP"
codesign --verify "$APP"
echo "Fertig: $APP"
