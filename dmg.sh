#!/bin/sh
# Packt die App samt Anleitung und Claude-Plugin in dist/Sidelight.dmg.
set -e
cd "$(dirname "$0")"
# Nicht nach ~/Applications: Die installierte App soll das Update wie bei allen anderen selbst laden.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Sidelight.app" ./build.sh
# Debug-Symbole enthalten Pfade dieses Macs.
strip -S "$STAGE/Sidelight.app/Contents/MacOS/Sidelight"
. ./signing.sh
codesign --force --sign "$SIGN" --identifier local.sidelight "$STAGE/Sidelight.app"
codesign --verify --deep --strict "$STAGE/Sidelight.app"
ln -s /Applications "$STAGE/Programme"
cp Resources/Anleitung.txt "$STAGE/Anleitung.txt"
mkdir "$STAGE/Claude-Plugin"
cp -R .claude-plugin claude-plugin "$STAGE/Claude-Plugin/"
mkdir -p dist
hdiutil create -volname Sidelight -srcfolder "$STAGE" -ov -format UDZO dist/Sidelight.dmg
