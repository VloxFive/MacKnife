#!/bin/sh
# Baut und signiert build/MacKnife.app. Gleiche Signatur bei jedem Build -> Berechtigungen bleiben erhalten.
set -e
cd "$(dirname "$0")"
# TESTLAUF=1: getrennte Test-App mit eigener Kennung und eigenen Einstellungen, ohne Updates und ohne globale Kürzel.
# Fake Sleep endet dort nach 60 Sekunden von selbst. Nur zum Ausprobieren, nie zum Weitergeben.
FLAGS=""
ID=local.sidelight
if [ -n "$TESTLAUF" ]; then ID=local.sidelight.test; APP="${APP:-$HOME/Library/Caches/SidelightTest/Sidelight Test.app}"; fi
CONFIG=release
# Testversion ohne Optimierung: baut nach kleinen Änderungen in Sekunden.
[ -z "$TESTLAUF" ] || { CONFIG=debug; FLAGS="--scratch-path .build/testlauf -Xswiftc -DTESTLAUF"; }
swift build -c $CONFIG $FLAGS
# Außerhalb des Schreibtischs: dort hängt macOS Attribute an, die das Signieren verhindern.
# Die App hieß bis 0.9 Sidelight. Kennung, Datenordner und Programmdatei heißen weiter so, sonst gingen Updates, Einstellungen und Keys verloren.
if [ -z "$APP" ]; then
  for old in "$HOME/Applications/Sidelight.app" /Applications/Sidelight.app /Applications/MacKnife.app; do
    # Zwei Kopien mit derselben Kennung bringen macOS durcheinander.
    [ ! -e "$old" ] || { echo "$old ist schon installiert. Zum Ausprobieren: TESTLAUF=1 ./build.sh, sonst APP=/pfad/MacKnife.app ./build.sh"; exit 1; }
  done
fi
APP="${APP:-$HOME/Applications/MacKnife.app}"
# Eine Verknüpfung (z. B. auf /Applications) nicht durch eine zweite Kopie ersetzen.
[ ! -L "$APP" ] || { echo "$APP ist eine Verknüpfung. Anderes Ziel wählen: APP=/pfad/MacKnife.app ./build.sh"; exit 1; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
BIN="$(swift build -c $CONFIG $FLAGS --show-bin-path)"
cp "$BIN/Sidelight" "$APP/Contents/MacOS/Sidelight"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -z "$TESTLAUF" ] || plutil -replace CFBundleIdentifier -string "$ID" "$APP/Contents/Info.plist"
[ -z "$TESTLAUF" ] || plutil -replace CFBundleName -string "Sidelight Test" "$APP/Contents/Info.plist"
# Fertig übersetzt aus Resources/MacKnife.icon (siehe .github/workflows/icon.yml).
cp Resources/Icon/* Resources/MenuBar.svg "$APP/Contents/Resources/"
# Texte, die macOS selbst anzeigt (Berechtigungen). Ohne diese Ordner bliebe auch das Update-Fenster von Sparkle immer englisch.
cp -R Resources/en.lproj Resources/de.lproj "$APP/Contents/Resources/"
# Sparkle installiert Updates. Die XPC-Dienste braucht nur eine App mit Sandbox, die Header niemand.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
ditto "$BIN/Sparkle.framework" "$SPARKLE"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$APP/Contents/Resources/Sparkle-Lizenz.txt"
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
for x in XPCServices Headers PrivateHeaders Modules; do rm -rf "$SPARKLE/$x" "$SPARKLE/Versions/B/$x"; done
# Liest, was gerade läuft, auch Videos im Browser. Siehe Vendor/MediaRemoteAdapter/HERKUNFT.md.
MEDIA="$APP/Contents/Resources/MediaRemoteAdapter.framework"; V=Vendor/MediaRemoteAdapter
mkdir -p "$MEDIA"
clang -dynamiclib -arch arm64 -mmacosx-version-min=26.0 -O2 -fobjc-arc -fvisibility=default -I$V/include -I$V/src $V/src/*/*.m \
  -framework Foundation -framework AppKit -framework UniformTypeIdentifiers -install_name @rpath/MediaRemoteAdapter.framework/MediaRemoteAdapter -o "$MEDIA/MediaRemoteAdapter"
cp $V/bin/mediaremote-adapter.pl "$APP/Contents/Resources/"
cp $V/LICENSE "$APP/Contents/Resources/MediaRemoteAdapter-Lizenz.txt"
xattr -cr "$APP"
# Ohne das eigene Zertifikat (z. B. auf einem fremden Mac) ad hoc signieren; dann fragt macOS nach jedem Build neu.
. ./signing.sh
# Von innen nach außen.
for x in Versions/B/Autoupdate Versions/B/Updater.app .; do sign_part "$SPARKLE/$x"; done
sign_part "$MEDIA/MediaRemoteAdapter"
sign_app "$APP" "$ID"
codesign --verify --deep --strict "$APP"
echo "Fertig: $APP"
