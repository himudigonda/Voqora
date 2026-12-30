#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="2.1.12"
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/voqora-appcast-test.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN_DIR="$TEST_DIR/bin"
PROJECT="$TEST_DIR/project"
TMP_ROOT="$TEST_DIR/tmp"
DMG="$PROJECT/build/Voqora-${VERSION}.dmg"
APPCAST="$PROJECT/docs/updates/appcast.xml"
SAFE_PATH="$BIN_DIR:/usr/bin:/bin:/usr/sbin:/sbin"
PASSED=0
FAILED=0

mkdir -p "$BIN_DIR" "$PROJECT/build" "$PROJECT/scripts" "$TMP_ROOT"
printf 'voqora release fixture %s\n' "$VERSION" > "$DMG"
printf '## [%s]\n\n- Fixture change.\n\n## [2.1.11]\n\n- Older change.\n' "$VERSION" > "$PROJECT/CHANGELOG.md"
ln -s "$ROOT_DIR/scripts/validate_appcast.sh" "$PROJECT/scripts/validate_appcast.sh"

cat > "$BIN_DIR/generate_appcast" <<'EOF'
#!/bin/bash
set -euo pipefail
prefix=""
output=""
while [ "$#" -gt 1 ]; do
    case "$1" in
        --download-url-prefix) prefix="$2"; shift 2 ;;
        -o) output="$2"; shift 2 ;;
        --maximum-versions) shift 2 ;;
        --embed-release-notes) shift ;;
        *) exit 64 ;;
    esac
done
staging="$1"
for archive in "$staging"/*.dmg; do
    name="$(basename "$archive")"
    length="$(stat -f%z "$archive")"
    signature="$(shasum -a 256 "$archive" | awk '{print $1}')"
    printf '%s\n' \
        '<?xml version="1.0" standalone="yes"?>' \
        '<rss version="2.0"><channel><item>' \
        "<enclosure url=\"${prefix}${name}\" length=\"${length}\" type=\"application/octet-stream\" sparkle:edSignature=\"${signature}\"/>" \
        '</item></channel></rss>' > "$output"
done
EOF

cat > "$BIN_DIR/sign_update" <<'EOF'
#!/bin/bash
set -euo pipefail
[ "$1" = "--verify" ] || exit 64
[ "$(shasum -a 256 "$2" | awk '{print $1}')" = "$3" ]
EOF

chmod +x "$BIN_DIR/generate_appcast" "$BIN_DIR/sign_update"

report() {
    if [ "$1" = PASS ]; then
        PASSED=$((PASSED + 1))
        printf 'PASS %s\n' "$2"
    else
        FAILED=$((FAILED + 1))
        printf 'FAIL %s: %s\n' "$2" "$3"
    fi
}

validate() {
    env -i PATH="$SAFE_PATH" SIGN_UPDATE="$BIN_DIR/sign_update" \
        bash "$ROOT_DIR/scripts/validate_appcast.sh" "$VERSION" "$DMG" "$1" > "$TEST_DIR/validate.log" 2>&1
}

expect_accept() {
    local name="$1" file="$2"
    if validate "$file"; then
        report PASS "$name"
    else
        report FAIL "$name" "rejected: $(tail -n 1 "$TEST_DIR/validate.log")"
    fi
}

expect_reject() {
    local name="$1" file="$2" needle="$3"
    if validate "$file"; then
        report FAIL "$name" "accepted"
    elif grep -F "$needle" "$TEST_DIR/validate.log" >/dev/null; then
        report PASS "$name"
    else
        report FAIL "$name" "missing message: $needle"
    fi
}

if ! (
    cd "$PROJECT"
    env -i PATH="$SAFE_PATH" TMPDIR="$TMP_ROOT" \
        SPARKLE_BIN="$BIN_DIR/generate_appcast" SIGN_UPDATE="$BIN_DIR/sign_update" \
        bash "$ROOT_DIR/scripts/create_appcast.sh" "$VERSION"
) > "$TEST_DIR/create.log" 2>&1; then
    echo "FAIL create_appcast.sh did not produce an appcast: $(tail -n 3 "$TEST_DIR/create.log")"
    exit 1
fi
report PASS "create_appcast.sh writes a signed appcast into the temp project"

expect_accept "validator accepts the generated appcast" "$APPCAST"

PACKAGE_BIN="$PROJECT/build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"
mkdir -p "$PACKAGE_BIN" "$TEST_DIR/home"
cp "$BIN_DIR/generate_appcast" "$BIN_DIR/sign_update" "$PACKAGE_BIN/"
if (
    cd "$PROJECT"
    env -i PATH="$SAFE_PATH" TMPDIR="$TMP_ROOT" HOME="$TEST_DIR/home" \
        bash "$ROOT_DIR/scripts/create_appcast.sh" "$VERSION"
) > "$TEST_DIR/discover.log" 2>&1; then
    report PASS "Sparkle tools are found in the project build directory"
else
    report FAIL "Sparkle tools are found in the project build directory" \
        "$(tail -n 1 "$TEST_DIR/discover.log")"
fi

sed -E 's/ length="([0-9]+)"/ length="1\1"/' "$APPCAST" > "$TEST_DIR/mutated-length.xml"
expect_reject "mutated enclosure length is rejected" "$TEST_DIR/mutated-length.xml" \
    "Appcast length is"

sed "s/Voqora-${VERSION//./\\.}\.dmg/Voqora-2.1.13.dmg/g" "$APPCAST" > "$TEST_DIR/mutated-version.xml"
expect_reject "mutated version in enclosure is rejected" "$TEST_DIR/mutated-version.xml" \
    "Appcast has no enclosure for Voqora-${VERSION}.dmg"

sed "s#/download/v${VERSION//./\\.}/#/download/#" "$APPCAST" > "$TEST_DIR/mutated-url-path.xml"
expect_reject "enclosure URL missing the release tag segment is rejected" \
    "$TEST_DIR/mutated-url-path.xml" "Appcast enclosure URL is"

sed 's#https://github.com/#https://example.invalid/#' "$APPCAST" > "$TEST_DIR/mutated-url-host.xml"
expect_reject "enclosure URL pointing off the release host is rejected" \
    "$TEST_DIR/mutated-url-host.xml" "Appcast enclosure URL is"

sed -E 's/sparkle:edSignature="[^"]*"/sparkle:edSignature="AAAA"/' "$APPCAST" > "$TEST_DIR/mutated-signature.xml"
expect_reject "mutated Sparkle signature is rejected" "$TEST_DIR/mutated-signature.xml" \
    "Sparkle signature does not match"

printf '%s passed, %s failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ] || exit 1
echo "✅ Appcast signature guards passed."
