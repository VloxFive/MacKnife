#!/bin/sh
# Packt die App samt Anleitung und Claude-Plugin in dist/Sidelight.dmg.
set -e
cd "$(dirname "$0")"
./build.sh
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$HOME/Applications/Sidelight.app" "$STAGE/Sidelight.app"
# Debug-Symbole enthalten Pfade dieses Macs.
strip -S "$STAGE/Sidelight.app/Contents/MacOS/Sidelight"
. ./signing.sh
codesign --force --sign "$SIGN" --identifier local.sidelight "$STAGE/Sidelight.app"
codesign --verify --strict "$STAGE/Sidelight.app"
ln -s /Applications "$STAGE/Programme"
cp Resources/Anleitung.txt "$STAGE/Anleitung.txt"
mkdir "$STAGE/Claude-Plugin"
cp -R .claude-plugin claude-plugin "$STAGE/Claude-Plugin/"
mkdir -p dist
hdiutil create -volname Sidelight -srcfolder "$STAGE" -ov -format UDZO dist/Sidelight.dmg
