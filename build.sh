#!/bin/sh
# Baut und signiert build/MacPilot.app. Gleiche Signatur bei jedem Build -> Berechtigungen bleiben erhalten.
set -e
cd "$(dirname "$0")"
swift build -c release
# Außerhalb des Schreibtischs: dort hängt macOS Attribute an, die das Signieren verhindern.
APP="$HOME/Applications/MacPilot.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/MacPilot" "$APP/Contents/MacOS/MacPilot"
cp Resources/Info.plist "$APP/Contents/Info.plist"
xattr -cr "$APP"
codesign --force --sign "MacPilot Self-Signed" --identifier local.macpilot "$APP"
codesign --verify "$APP"
echo "Fertig: $APP"
