#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="2.1.12"
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/voqora-validate-release-test.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN_DIR="$TEST_DIR/bin"
mkdir -p "$BIN_DIR"

PASSED=0
FAILED=0
SKIPPED=0

KEY_LITERAL='<key>SUPublicEDKey</key><string>TESTKEY0000000000000000000000000000000000=</string>'
KEY_PLACEHOLDER='<key>SUPublicEDKey</key><string>$(SPARKLE_PUBLIC_ED_KEY)</string>'
SPARKLE_SETTING='    SPARKLE_PUBLIC_ED_KEY = TESTKEY0000000000000000000000000000000000='

cat > "$BIN_DIR/xcodebuild" <<'EOF'
#!/bin/bash
cat "$VR_BUILD_SETTINGS"
EOF

cat > "$BIN_DIR/uv" <<'EOF'
#!/bin/bash
exit 0
EOF

chmod +x "$BIN_DIR/xcodebuild" "$BIN_DIR/uv"

write_fixture() {
    local dir="$1" plist_key="$2" sparkle_setting="$3" marketing="$4" package="$5" runtime="$6"
    rm -rf "$dir"
    mkdir -p "$dir/frontend/Voqora/Voqora" "$dir/backend/app/core"
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
        '<plist version="1.0"><dict>' \
        '<key>SUFeedURL</key><string>https://himudigonda.github.io/Voqora/appcast.xml</string>' \
        "$plist_key" '</dict></plist>' > "$dir/frontend/Voqora/Voqora/Info.plist"
    printf '%s\n' '[project]' 'name = "voqora-backend"' "version = \"$package\"" \
        > "$dir/backend/pyproject.toml"
    printf '%s\n' 'class Settings:' "    VERSION: str = \"$runtime\"" \
        > "$dir/backend/app/core/config.py"
    printf '%s\n' "    MARKETING_VERSION = $marketing" '    CURRENT_PROJECT_VERSION = 219' \
        "$sparkle_setting" > "$dir/settings.txt"
}

run_preflight() {
    local dir="$1"
    shift
    (
        cd "$dir"
        env -i PATH="$BIN_DIR:/usr/bin:/bin:/usr/sbin:/sbin" VR_BUILD_SETTINGS="$dir/settings.txt" \
            "$@" bash "$ROOT_DIR/scripts/validate_release.sh" "$VERSION"
    ) > "$dir/output.txt" 2>&1
}

report() {
    if [ "$1" = PASS ]; then
        PASSED=$((PASSED + 1))
        printf 'PASS %s\n' "$2"
    else
        FAILED=$((FAILED + 1))
        printf 'FAIL %s: %s\n' "$2" "$3"
    fi
}

case_pass() {
    local name="$1" dir="$2" needle="$3"
    shift 3
    if ! run_preflight "$dir" "$@"; then
        report FAIL "$name" "exited non-zero: $(tail -n 1 "$dir/output.txt")"
    elif grep -F "$needle" "$dir/output.txt" >/dev/null; then
        report PASS "$name"
    else
        report FAIL "$name" "output lacks: $needle"
    fi
}

case_fail() {
    local name="$1" dir="$2" needle="$3"
    shift 3
    if run_preflight "$dir" "$@"; then
        report FAIL "$name" "exited 0"
    elif grep -F "$needle" "$dir/output.txt" >/dev/null; then
        report PASS "$name"
    else
        report FAIL "$name" "missing message: $needle"
    fi
}

skip_case() {
    SKIPPED=$((SKIPPED + 1))
    printf 'SKIP %s: %s\n' "$1" "$2"
}

write_fixture "$TEST_DIR/well-formed" "$KEY_LITERAL" "" "$VERSION" "$VERSION" "$VERSION"
case_pass "well-formed release passes" "$TEST_DIR/well-formed" \
    "Release preflight passed for Voqora $VERSION." ALLOW_MISSING_BACKEND_ARTIFACT=1

write_fixture "$TEST_DIR/placeholder-resolved" "$KEY_PLACEHOLDER" "$SPARKLE_SETTING" \
    "$VERSION" "$VERSION" "$VERSION"
case_pass "placeholder key resolved from project settings passes" "$TEST_DIR/placeholder-resolved" \
    "Release preflight passed" ALLOW_MISSING_BACKEND_ARTIFACT=1

write_fixture "$TEST_DIR/placeholder-unresolved" "$KEY_PLACEHOLDER" "" \
    "$VERSION" "$VERSION" "$VERSION"
case_fail "unresolved placeholder public key fails" "$TEST_DIR/placeholder-unresolved" \
    "SPARKLE_PUBLIC_ED_KEY is not resolved" ALLOW_MISSING_BACKEND_ARTIFACT=1

write_fixture "$TEST_DIR/key-missing" "" "" "$VERSION" "$VERSION" "$VERSION"
case_fail "missing SUPublicEDKey fails" "$TEST_DIR/key-missing" \
    "SUPublicEDKey is missing" ALLOW_MISSING_BACKEND_ARTIFACT=1

write_fixture "$TEST_DIR/package-mismatch" "$KEY_LITERAL" "" "$VERSION" "2.1.11" "$VERSION"
case_fail "pyproject version mismatch fails" "$TEST_DIR/package-mismatch" \
    "Backend package version is 2.1.11, expected $VERSION" ALLOW_MISSING_BACKEND_ARTIFACT=1

write_fixture "$TEST_DIR/runtime-mismatch" "$KEY_LITERAL" "" "$VERSION" "$VERSION" "2.1.11"
case_fail "config.py runtime version mismatch fails" "$TEST_DIR/runtime-mismatch" \
    "Backend runtime version is 2.1.11, expected $VERSION" ALLOW_MISSING_BACKEND_ARTIFACT=1

write_fixture "$TEST_DIR/marketing-mismatch" "$KEY_LITERAL" "" "2.1.11" "$VERSION" "$VERSION"
case_fail "Xcode MARKETING_VERSION mismatch fails" "$TEST_DIR/marketing-mismatch" \
    "Xcode MARKETING_VERSION is 2.1.11, expected $VERSION" ALLOW_MISSING_BACKEND_ARTIFACT=1

write_fixture "$TEST_DIR/no-backend-archive" "$KEY_LITERAL" "" "$VERSION" "$VERSION" "$VERSION"
case_fail "missing backend archive fails without ALLOW_MISSING_BACKEND_ARTIFACT" \
    "$TEST_DIR/no-backend-archive" "Backend archive is missing"

write_fixture "$TEST_DIR/manifest-only" "$KEY_LITERAL" "" "$VERSION" "$VERSION" "$VERSION"
mkdir -p "$TEST_DIR/manifest-only/frontend/Voqora/Voqora/Resources"
printf '{}\n' > "$TEST_DIR/manifest-only/frontend/Voqora/Voqora/Resources/VoqoraServer.manifest.json"
case_pass "tracked manifest alone passes when the archive is optional" \
    "$TEST_DIR/manifest-only" "Release preflight passed" ALLOW_MISSING_BACKEND_ARTIFACT=1
case_fail "tracked manifest without an archive fails a release" \
    "$TEST_DIR/manifest-only" "Backend archive is missing"

write_fixture "$TEST_DIR/archive-only" "$KEY_LITERAL" "" "$VERSION" "$VERSION" "$VERSION"
mkdir -p "$TEST_DIR/archive-only/frontend/Voqora/Voqora/Resources"
printf 'zip\n' > "$TEST_DIR/archive-only/frontend/Voqora/Voqora/Resources/VoqoraServer.zip"
case_fail "backend archive without its manifest fails" \
    "$TEST_DIR/archive-only" "Backend manifest is missing" ALLOW_MISSING_BACKEND_ARTIFACT=1

write_fixture "$TEST_DIR/distribution-no-identity" "$KEY_LITERAL" "" "$VERSION" "$VERSION" "$VERSION"
case_fail "distribution signing without DEVELOPER_ID_APPLICATION fails" \
    "$TEST_DIR/distribution-no-identity" "Set DEVELOPER_ID_APPLICATION" \
    ALLOW_MISSING_BACKEND_ARTIFACT=1 REQUIRE_DISTRIBUTION_SIGNING=1

skip_case "ad-hoc signature under REQUIRE_DISTRIBUTION_SIGNING=1" \
    "the cdhash check runs only after mounting the DMG at /Volumes/*, which is root-owned and not writable here; no fixture mount point can be created without touching /Volumes"

printf '%s passed, %s failed, %s skipped\n' "$PASSED" "$FAILED" "$SKIPPED"
[ "$FAILED" -eq 0 ] || exit 1
echo "✅ Release preflight guards passed."
