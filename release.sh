#!/bin/sh
# Veröffentlicht ein Update auf GitHub: prüfen, testen, bauen, Code hochladen, Release mit der DMG anlegen.
# Aufruf: ./release.sh 0.2 "Was ist neu"
set -e
cd "$(dirname "$0")"
VERSION="$1"; NOTES="$2"
echo "$VERSION" | grep -qE '^[0-9]+(\.[0-9]+){1,2}$' && [ -n "$NOTES" ] || { echo 'Aufruf: ./release.sh 0.2 "Was ist neu"'; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Es gibt ungespeicherte Änderungen. Erst committen."; exit 1; }
[ "$(git branch --show-current)" = main ] || { echo "Bitte zuerst auf den Branch main wechseln."; exit 1; }
git remote get-url origin >/dev/null
gh auth status >/dev/null
! git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null || { echo "Version $VERSION gibt es schon."; exit 1; }
swift test
PLIST=Resources/Info.plist
sed -i '' -E "/CFBundleShortVersionString/s#<string>[^<]*#<string>$VERSION#; /CFBundleVersion/s#<string>[^<]*#<string>$(git rev-list --count HEAD)#" $PLIST
plutil -lint -s $PLIST
./dmg.sh
./check-private.sh
git diff --quiet || git commit -qam "Version $VERSION"
git tag "v$VERSION"
git push -u origin main "v$VERSION"
gh release create "v$VERSION" dist/Sidelight.dmg --verify-tag --title "Sidelight $VERSION" --notes "$NOTES"
