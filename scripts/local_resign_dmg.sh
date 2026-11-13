#!/bin/bash
# Re-sign a freshly built (ad-hoc) DMG with the local "Voqora Local Signing"
# certificate so macOS keeps the Accessibility grant across updates.
#
#   make release VERSION=X.Y.Z && ./scripts/local_resign_dmg.sh X.Y.Z
#
# For personal, non-distributable builds on a Mac with no Apple Development or
# Developer ID identity. The self-signed certificate is deliberately not marked
# trusted in the keychain (that is a system security setting); codesign signs
# with it regardless, and the designated requirement becomes
# `identifier ... and certificate leaf = H"<hash>"`, which is stable across
# rebuilds as long as the same certificate signs.
set -euo pipefail

VERSION="${1:?Usage: ./scripts/local_resign_dmg.sh <version>}"
IDENTITY_NAME="${LOCAL_SIGN_NAME:-Voqora Local Signing}"
DMG="build/Voqora-${VERSION}.dmg"
[ -f "$DMG" ] || { echo "❌ $DMG not found. Run make release first." >&2; exit 1; }

HASH="$(security find-identity -p codesigning | awk -v n="\"$IDENTITY_NAME\"" '$0 ~ n { print $2; exit }')"
[ -n "$HASH" ] || { echo "❌ No '$IDENTITY_NAME' identity in the keychain." >&2; exit 1; }

WORK="$(mktemp -d)"
MOUNT="$WORK/mount"
mkdir -p "$MOUNT" "$WORK/stage"
cleanup() { hdiutil detach "$MOUNT" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT

hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$DMG" >/dev/null
cp -R "$MOUNT/Voqora.app" "$WORK/stage/"
hdiutil detach "$MOUNT" >/dev/null

codesign --force --sign "$HASH" \
    --preserve-metadata=identifier,entitlements,requirements,flags,runtime \
    "$WORK/stage/Voqora.app"
codesign --verify --deep --strict "$WORK/stage/Voqora.app"

rm -f "$DMG"
create-dmg \
    --volname "Voqora ${VERSION}" \
    --volicon scripts/Voqora.icns \
    --background scripts/dmg_background_voqora.png \
    --window-pos 200 120 --window-size 660 415 --icon-size 128 \
    --icon "Voqora.app" 165 205 --hide-extension "Voqora.app" \
    --app-drop-link 495 205 --no-internet-enable --skip-jenkins \
    "$DMG" "$WORK/stage" >/dev/null

(cd build && shasum -a 256 "Voqora-${VERSION}.dmg" > "Voqora-${VERSION}.dmg.sha256")
./scripts/validate_release.sh "$VERSION" "$DMG"
echo "✅ Re-signed with '$IDENTITY_NAME': $DMG"
