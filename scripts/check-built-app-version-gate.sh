#!/usr/bin/env bash
#
# Pins the built-app version guard: build_dmg.sh has to compare the built
# bundle against VERSION and project.yml's CURRENT_PROJECT_VERSION, and has to
# do it after xcodebuild and before signing.
#
# What the guard stops: BugNarrator.xcodeproj is generated from project.yml,
# and build_dmg.sh runs xcodegen only when project.yml has the newer file
# date, which a fresh clone does not guarantee. A stale project file then
# builds an app that calls itself the previous release (seen 2026-12-28: an
# app reporting 1.1.2 (49) while VERSION and project.yml said 1.2.2 (52)),
# and that app was signed and notarized as such.
#
# The comparison lives in scripts/check_built_app_version.sh and takes its
# values as arguments, so the three cases below run on any machine: no
# PlistBuddy, no xcodebuild, no macOS. The last section pins the call site in
# build_dmg.sh, because the three cases would still pass if build_dmg.sh
# stopped calling the guard or called it after signing — a guard that never
# runs cannot fail.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CHECK="$ROOT_DIR/scripts/check_built_app_version.sh"
BUILD_DMG="$ROOT_DIR/scripts/build_dmg.sh"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

[[ -x "$CHECK" ]] || fail 'scripts/check_built_app_version.sh is missing or not executable'
[[ -f "$BUILD_DMG" ]] || fail 'scripts/build_dmg.sh is missing'

workspace="$(mktemp -d)"
trap 'rm -rf "$workspace"' EXIT

# ── 1. the same version and build number pass ──────────────────────────────
if ! "$CHECK" 1.2.2 1.2.2 52 52 >"$workspace/same.out" 2>&1; then
    cat "$workspace/same.out" >&2
    fail 'the guard rejected a built app that agrees with the version sources'
fi
printf 'PASS: a built app whose version and build number agree passes\n'

# ── 2. another version stops, naming both values ───────────────────────────
# The shape of the reported defect: the app said 1.1.2 while VERSION said
# 1.2.2, and the build number differed too.
if "$CHECK" 1.1.2 1.2.2 49 52 >"$workspace/version.out" 2>&1; then
    fail 'the guard passed a built app whose version does not match VERSION'
fi
for needle in 'says version 1.1.2' 'VERSION says 1.2.2' 'xcodegen generate'; do
    if ! grep -Fq -- "$needle" "$workspace/version.out"; then
        cat "$workspace/version.out" >&2
        fail "the guard's error for a wrong version does not say '$needle'"
    fi
done
printf 'PASS: another version stops, and the error names both versions and xcodegen generate\n'

# ── 3. another build number stops, naming both values ──────────────────────
if "$CHECK" 1.2.2 1.2.2 49 52 >"$workspace/build.out" 2>&1; then
    fail 'the guard passed a built app whose build number does not match project.yml'
fi
for needle in 'says build 49' 'CURRENT_PROJECT_VERSION says 52' 'xcodegen generate'; do
    if ! grep -Fq -- "$needle" "$workspace/build.out"; then
        cat "$workspace/build.out" >&2
        fail "the guard's error for a wrong build number does not say '$needle'"
    fi
done
# The version agreed here, so only the build number may be blamed.
if grep -Fq -- 'says version' "$workspace/build.out"; then
    cat "$workspace/build.out" >&2
    fail 'the guard blamed the version although only the build number differed'
fi
printf 'PASS: another build number stops, and the error names both build numbers\n'

# ── 4. build_dmg.sh runs the guard on the built app, before signing ────────
# The line number of the first line carrying a fixed string, or nothing when
# the line is gone. awk, not grep: a missing match has to reach the tests
# below as an empty value instead of as a failing pipeline under pipefail.
line_of() {
    awk -v needle="$1" 'index($0, needle) { print NR; exit }' "$BUILD_DMG"
}

# The needle is the build line as build_dmg.sh writes it, so the dollar
# sign stays literal here.
# shellcheck disable=SC2016
xcodebuild_line="$(line_of 'xcodebuild "${xcodebuild_args[@]}" build')"
guard_line="$(line_of 'check_built_app_version.sh')"
signing_line="$(line_of 'SIGNING_AUTHORITY=""')"

[[ -n "$xcodebuild_line" ]] || fail 'build_dmg.sh no longer builds the app with xcodebuild'
[[ -n "$signing_line" ]] || fail 'build_dmg.sh no longer has the signing step'
[[ -n "$guard_line" ]] || fail 'build_dmg.sh does not run scripts/check_built_app_version.sh at all'

if (( guard_line <= xcodebuild_line )); then
    fail 'the version guard runs before xcodebuild, so it cannot see the built app'
fi
if (( guard_line >= signing_line )); then
    fail 'the version guard runs at or after signing, so a wrong-version app would be signed first'
fi

# The guard has to be fed the two values read from the built bundle, in the
# same window: a guard called with anything else compares nothing that the
# build produced.
bundle_reads="$(awk -v start="$xcodebuild_line" -v end="$signing_line" \
    'NR > start && NR < end && /CFBundleShortVersionString|CFBundleVersion/ { print }' "$BUILD_DMG")"
if ! grep -Fq -- 'CFBundleShortVersionString' <<<"$bundle_reads"; then
    fail 'build_dmg.sh does not read CFBundleShortVersionString from the built app before signing'
fi
if ! grep -Fq -- 'CFBundleVersion' <<<"$bundle_reads"; then
    fail 'build_dmg.sh does not read CFBundleVersion from the built app before signing'
fi

printf 'PASS: build_dmg.sh checks the built app after xcodebuild and before signing\n'
