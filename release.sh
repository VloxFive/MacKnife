#!/bin/sh
# Veröffentlicht ein Update: prüfen, testen, bauen, signieren, Code hochladen, DMG ins öffentliche Download-Repo.
# Installierte Versionen ab 0.5 finden es dort selbst (appcast.xml, Adresse in Info.plist unter SUFeedURL).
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
PLIST=Resources/Info.plist
REPO=$(plutil -extract SUFeedURL raw $PLIST | sed -E 's#https://github.com/([^/]+/[^/]+)/.*#\1#')
[ "$(gh repo view "$REPO" --json visibility --jq .visibility)" = PUBLIC ] || { echo "$REPO fehlt oder ist nicht öffentlich. Andere könnten das Update nicht laden."; exit 1; }
# Ohne dasselbe Zertifikat gingen bei allen die Berechtigungen verloren.
. ./signing.sh
[ "$SIGN" != - ] || { echo "Das Zertifikat „Sidelight Self-Signed“ fehlt im Schlüsselbund."; exit 1; }
swift package resolve
BIN="${SPARKLE_BIN:-.build/artifacts/sparkle/Sparkle/bin}"
# Passt der Schlüssel nicht zur App, lehnen alle installierten Versionen das Update ab.
[ "$("$BIN/generate_keys" --account sidelight -p)" = "$(plutil -extract SUPublicEDKey raw $PLIST)" ] || { echo "Der Update-Schlüssel im Schlüsselbund passt nicht zu SUPublicEDKey in Info.plist."; exit 1; }
# Sparkle vergleicht nur diese Nummer. Sie muss steigen, auch wenn die Historie einmal gekürzt wird.
OLD=$(git show "$(git describe --tags --abbrev=0)":$PLIST | plutil -extract CFBundleVersion raw -)
[ "$(git rev-list --count HEAD)" -gt "$OLD" ] || { echo "Die Build-Nummer ist nicht höher als $OLD."; exit 1; }
swift test
sed -i '' -E "/CFBundleShortVersionString/s#<string>[^<]*#<string>$VERSION#; /CFBundleVersion/s#<string>[^<]*#<string>$(git rev-list --count HEAD)#" $PLIST
plutil -lint -s $PLIST
./dmg.sh
rm -rf dist/update
mkdir -p dist/update
cp dist/Sidelight.dmg dist/update/
printf '%s\n' "$NOTES" > dist/update/Sidelight.md
"$BIN/generate_appcast" --account sidelight --embed-release-notes --maximum-deltas 0 \
  --download-url-prefix "https://github.com/$REPO/releases/download/v$VERSION/" dist/update
grep -q "<sparkle:shortVersionString>$VERSION<" dist/update/appcast.xml
grep -q 'sparkle:edSignature' dist/update/appcast.xml
./check-private.sh
git diff --quiet || git commit -qam "Version $VERSION"
git tag "v$VERSION"
git push -u origin main "v$VERSION"
gh release create "v$VERSION" dist/update/Sidelight.dmg dist/update/appcast.xml --repo "$REPO" --latest --title "Sidelight $VERSION" --notes "$NOTES"
