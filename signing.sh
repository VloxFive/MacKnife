# Wird von build.sh und dmg.sh eingelesen. Anderes Zertifikat: SIGN_ID="Name" ./build.sh
SIGN="${SIGN_ID:-Sidelight Self-Signed}"
security find-identity -p codesigning | grep -qF "\"$SIGN\"" || SIGN="-"
# Hardened Runtime: Fremder Code lässt sich nicht mehr einschleusen. Was die App trotzdem braucht, steht in den Entitlements:
# Mikrofon, Kontakte, andere Apps steuern. Library Validation muss aus sein, weil ein selbst signiertes Zertifikat keine Team-ID hat;
# sonst lädt macOS Sparkle nicht.
# sign_part PFAD: Programm ohne eigene Rechte. sign_app PFAD KENNUNG: die App selbst, nach jeder Änderung an ihr noch einmal.
sign_part() { codesign --force --options runtime --sign "$SIGN" "$1"; }
sign_app() { codesign --force --options runtime --entitlements Resources/MacKnife.entitlements --sign "$SIGN" --identifier "$2" "$1"; }
