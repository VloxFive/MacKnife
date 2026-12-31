#!/bin/sh
# Packt die App samt Anleitung und Claude-Plugin in dist/MacKnife.dmg.
set -e
cd "$(dirname "$0")"
unset TESTLAUF
# Nicht nach ~/Applications: Die installierte App soll das Update wie bei allen anderen selbst laden.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/MacKnife.app" ./build.sh
# Debug-Symbole enthalten Pfade dieses Macs.
strip -S "$STAGE/MacKnife.app/Contents/MacOS/Sidelight"
. ./signing.sh
codesign --force --sign "$SIGN" --identifier local.sidelight "$STAGE/MacKnife.app"
codesign --verify --deep --strict "$STAGE/MacKnife.app"
ln -s /Applications "$STAGE/Applications"
cp Resources/Anleitung.txt "$STAGE/Anleitung (Deutsch).txt"
cp "Resources/Read Me.txt" "$STAGE/Read Me.txt"
mkdir "$STAGE/Claude-Plugin"
cp -R .claude-plugin claude-plugin "$STAGE/Claude-Plugin/"
mkdir -p dist
hdiutil create -volname MacKnife -srcfolder "$STAGE" -ov -format UDZO dist/MacKnife.dmg
