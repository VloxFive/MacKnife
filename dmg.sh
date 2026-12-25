#!/bin/sh
# Packt die App samt Anleitung und Claude-Plugin in dist/MacPilot.dmg.
set -e
cd "$(dirname "$0")"
./build.sh
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$HOME/Applications/MacPilot.app" "$STAGE/MacPilot.app"
# Debug-Symbole enthalten Pfade dieses Macs.
strip -S "$STAGE/MacPilot.app/Contents/MacOS/MacPilot"
codesign --force --sign "MacPilot Self-Signed" --identifier local.macpilot "$STAGE/MacPilot.app"
codesign --verify --strict "$STAGE/MacPilot.app"
ln -s /Applications "$STAGE/Programme"
cp Resources/Anleitung.txt "$STAGE/Anleitung.txt"
mkdir "$STAGE/Claude-Plugin"
cp -R .claude-plugin claude-plugin "$STAGE/Claude-Plugin/"
mkdir -p dist
hdiutil create -volname MacPilot -srcfolder "$STAGE" -ov -format UDZO dist/MacPilot.dmg
