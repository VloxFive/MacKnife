# Wird von build.sh und dmg.sh eingelesen. Anderes Zertifikat: SIGN_ID="Name" ./build.sh
SIGN="${SIGN_ID:-Sidelight Self-Signed}"
security find-identity -p codesigning | grep -qF "\"$SIGN\"" || SIGN="-"
