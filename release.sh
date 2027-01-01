#!/bin/sh
# Veröffentlicht ein Update: prüfen, testen, bauen, signieren, Code hochladen, DMG ins öffentliche Download-Repo.
# Installierte Versionen ab 0.5 finden es dort selbst (appcast.xml, Adresse in Info.plist unter SUFeedURL).
# Die Seite des Download-Repos kommt aus public/ und geht vor dem Release als eigener Commit dorthin.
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
grep -q "^## $VERSION\$" public/CHANGELOG.md || { echo "In public/CHANGELOG.md fehlt der Abschnitt „## $VERSION“."; exit 1; }
# public/SECURITY.md schickt Leute dorthin. Ausgeschaltet landen sie im Leeren.
[ "$(gh api "repos/$REPO/private-vulnerability-reporting" --jq .enabled)" = true ] || { echo "In $REPO erst einschalten: Settings › Advanced Security › Private vulnerability reporting."; exit 1; }
# Name und Adresse aus diesem Repo: Die allgemeine Git-Einstellung könnte eine private Adresse enthalten.
NAME=$(git log -1 --format=%an); MAIL=$(git config user.email)
case "$MAIL" in *@users.noreply.github.com) ;; *) echo "Die Commit-Adresse ist nicht die anonyme von GitHub. Erst git config user.email setzen."; exit 1;; esac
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
sed -i '' "s/^## $VERSION\$/## $VERSION – $(date +%F)/" public/CHANGELOG.md
./dmg.sh
rm -rf dist/update
mkdir -p dist/update
cp dist/MacKnife.dmg dist/update/
NOTES="$NOTES

SHA-256 (MacKnife.dmg): \`$(shasum -a 256 dist/update/MacKnife.dmg | cut -d' ' -f1)\`"
printf '%s\n' "$NOTES" > dist/update/MacKnife.md
"$BIN/generate_appcast" --account sidelight --embed-release-notes --maximum-deltas 0 \
  --download-url-prefix "https://github.com/$REPO/releases/download/v$VERSION/" dist/update
grep -q "<sparkle:shortVersionString>$VERSION<" dist/update/appcast.xml
grep -q 'sparkle:edSignature' dist/update/appcast.xml
./check-private.sh
# Seite vorbereiten, hochgeladen wird sie erst unten.
SITE=$(mktemp -d)
trap 'rm -rf "$SITE"' EXIT
gh repo clone "$REPO" "$SITE" -- -q --depth 1
cp -R public/. "$SITE/"
# Hinweise auf den Quellcode gelten erst, wenn dieses Repo öffentlich ist.
if [ "$(gh repo view "$(git remote get-url origin)" --json visibility --jq .visibility)" != PUBLIC ]; then
  echo "Dieses Repo ist privat: Die Seite nennt weder Quellcode noch GPL."
  sed -i '' '/<!-- source -->/,/<!-- \/source -->/d' "$SITE/README.md" "$SITE/CHANGELOG.md"
fi
git -C "$SITE" add -A
git -C "$SITE" diff --cached --quiet || git -C "$SITE" -c user.name="$NAME" -c user.email="$MAIL" commit -qm "MacKnife $VERSION: Seite aktualisiert"
git diff --quiet || git commit -qam "Version $VERSION"
git tag "v$VERSION"
git push -u origin main "v$VERSION"
git -C "$SITE" push -q origin HEAD
gh release create "v$VERSION" dist/update/MacKnife.dmg dist/update/appcast.xml --repo "$REPO" --latest --title "MacKnife $VERSION" --notes "$NOTES"
