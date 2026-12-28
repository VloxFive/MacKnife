#!/bin/sh
# Sucht in Dateien, Git-Historie und (falls vorhanden) in der DMG nach Schlüsseln und privaten Daten.
# Bricht mit Fehler ab, wenn etwas gefunden wird. Gefundene Schlüssel werden nicht ausgegeben.
cd "$(dirname "$0")" || exit 1
SECRETS='sk-ant-[A-Za-z0-9_-]{20,}|(^|[^A-Za-z0-9])(sk-(proj|svcacct|admin)-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{20,}|xai-[A-Za-z0-9_-]{20,}|pplx-[A-Za-z0-9_-]{20,}|LLM[_|][A-Za-z0-9_|-]{20,}|AIza[A-Za-z0-9_-]{30,}|AQ[.][A-Za-z0-9_-]{30,})|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[A-Z0-9]{16}|BEGIN [A-Z ]*PRIVATE KEY'
PRIVATE="/Users/[A-Za-z0-9._-]+/|[A-Za-z0-9._%+-]+@(gmail|icloud|me|gmx|outlook|hotmail|web|proton|yahoo)\\.[a-z]+"
# Form des privaten Update-Schlüssels. Der öffentliche aus Info.plist sieht gleich aus und darf bleiben.
UPDATEKEY='(^|[^A-Za-z0-9+/])[A-Za-z0-9+/]{43}=([^=]|$)'
PUBLIC=$(plutil -extract SUPublicEDKey raw Resources/Info.plist 2>/dev/null) || PUBLIC=SUPublicEDKey
bad=0
report() { [ -z "$2" ] || { echo "GEFUNDEN in $1: $2 Treffer"; bad=1; }; }
# Steht in der Lizenz von Sparkle, die mitgeliefert werden muss.
ALLOWED='orsonpeters@gmail\.com'
count() { LC_ALL=C sed -E "s/(^|[^A-Za-z0-9._%+-])$ALLOWED/\\1/g" | grep -aE "$SECRETS|$PRIVATE" | grep -c . | sed 's/^0$//'; }
report "Dateien" "$(git ls-files -co --exclude-standard | grep -v '^check-private.sh$' | tr '\n' '\0' | xargs -0 cat 2>/dev/null | count)"
report "Git-Historie" "$(git log --all -p -- . ':!check-private.sh' | count)"
report "Commit-Adressen (Computername)" "$(git log --all --format='%ae%n%ce' | grep -E '\.(local|lan|localdomain|home)$' | grep -c . | sed 's/^0$//')"
report "Update-Schlüssel (Dateien)" "$(git ls-files -co --exclude-standard | tr '\n' '\0' | xargs -0 cat 2>/dev/null | grep -aE "$UPDATEKEY" | grep -avF "$PUBLIC" | grep -c . | sed 's/^0$//')"
report "Update-Schlüssel (Historie)" "$(git log --all -p | grep -aE "$UPDATEKEY" | grep -avF "$PUBLIC" | grep -c . | sed 's/^0$//')"
[ ! -f dist/update/appcast.xml ] || report "Update-Info" "$(count < dist/update/appcast.xml)"
if [ -f dist/Sidelight.dmg ]; then
  M=$(mktemp -d)
  if hdiutil attach -nobrowse -readonly -mountpoint "$M" dist/Sidelight.dmg >/dev/null 2>&1; then
    # Ohne den Link „Applications“, der auf /Applications zeigt.
    report "DMG" "$(find "$M" -type f -exec strings -a {} + | count)"
    hdiutil detach "$M" >/dev/null 2>&1
  else echo "DMG ließ sich nicht öffnen"; bad=1; fi
fi
[ $bad = 0 ] && echo "Keine privaten Daten gefunden."
exit $bad
