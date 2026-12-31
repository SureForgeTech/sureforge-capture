#!/usr/bin/env bash
#
# Pins the XcodeGen version the Xcode project is generated with.
#
# The Xcode project is generated from project.yml with XcodeGen, and two
# XcodeGen releases do not have to write the same project. The version is
# therefore pinned in XCODEGEN_VERSION, and this check keeps the pin, the
# documentation that tells a maintainer what to install, and the installed
# XcodeGen in agreement.
#
# XcodeGen runs on macOS only. Where it is not installed the check reports
# NOT RUN for the installed version and still checks the pin itself.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

[[ -f XCODEGEN_VERSION ]] || fail "XCODEGEN_VERSION is missing; the XcodeGen version has to be pinned"
PINNED_VERSION="$(tr -d '[:space:]' < XCODEGEN_VERSION)"
if ! [[ "$PINNED_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    fail "XCODEGEN_VERSION holds '$PINNED_VERSION'; it must hold a version like 2.49.1"
fi

# The documentation names the version a maintainer installs. A guide that
# names another version sends people to a different XcodeGen than the one the
# project is pinned to.
for document in docs/development/setup.md docs/RELEASE_CHECKLIST.md; do
    if ! grep -i 'xcodegen' "$document" | grep -q "$PINNED_VERSION"; then
        fail "$document does not name the pinned XcodeGen version $PINNED_VERSION"
    fi
done

if ! command -v xcodegen >/dev/null 2>&1; then
    printf 'NOT RUN: xcodegen is not on PATH; the installed XcodeGen was not compared with the pinned version %s\n' \
        "$PINNED_VERSION"
    exit 0
fi

installed="$(xcodegen --version 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -1 || true)"
if [[ "$installed" != "$PINNED_VERSION" ]]; then
    fail "the installed XcodeGen is '${installed:-unknown}'; the pinned version is $PINNED_VERSION"
fi

printf 'PASS: the XcodeGen version is pinned to %s\n' "$PINNED_VERSION"
