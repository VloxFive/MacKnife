#!/bin/sh
# Sucht in Dateien, Git-Historie und (falls vorhanden) in der DMG nach Schlüsseln und privaten Daten.
# Bricht mit Fehler ab, wenn etwas gefunden wird. Gefundene Schlüssel werden nicht ausgegeben.
cd "$(dirname "$0")" || exit 1
SECRETS='sk-ant-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[A-Z0-9]{16}|BEGIN [A-Z ]*PRIVATE KEY'
PRIVATE="/Users/[A-Za-z0-9._-]+/|[A-Za-z0-9._%+-]+@(gmail|icloud|me|gmx|outlook|hotmail|web|proton|yahoo)\\.[a-z]+"
bad=0
report() { [ -z "$2" ] || { echo "GEFUNDEN in $1: $2 Treffer"; bad=1; }; }
count() { grep -aE "$SECRETS|$PRIVATE" | grep -c . | sed 's/^0$//'; }
report "Dateien" "$(git ls-files -co --exclude-standard | grep -v '^check-private.sh$' | tr '\n' '\0' | xargs -0 cat 2>/dev/null | count)"
report "Git-Historie" "$(git log --all -p -- . ':!check-private.sh' | count)"
report "Commit-Adressen (Computername)" "$(git log --all --format='%ae%n%ce' | grep -E '\.(local|lan|localdomain|home)$' | grep -c . | sed 's/^0$//')"
if [ -f dist/Sidelight.dmg ]; then
  M=$(mktemp -d)
  if hdiutil attach -nobrowse -readonly -mountpoint "$M" dist/Sidelight.dmg >/dev/null 2>&1; then
    # Ohne den Link „Programme“, der auf /Applications zeigt.
    report "DMG" "$(find "$M" -type f -exec strings -a {} + | count)"
    hdiutil detach "$M" >/dev/null 2>&1
  else echo "DMG ließ sich nicht öffnen"; bad=1; fi
fi
[ $bad = 0 ] && echo "Keine privaten Daten gefunden."
exit $bad
