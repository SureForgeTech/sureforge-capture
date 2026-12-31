#!/usr/bin/env bash
#
# Compares the committed Xcode project with the one project.yml generates.
#
# BugNarrator.xcodeproj is generated from project.yml with XcodeGen and is
# committed, so a change to project.yml that nobody regenerated leaves the
# project behind its spec: the app builds with the old settings and the old
# file list, and the release ships a project that does not match the spec.
# This check regenerates the project with the pinned XcodeGen version in a
# copy of the repository and compares it with the committed one.
#
# XcodeGen runs on macOS only. Without it the check reports NOT RUN and
# changes nothing.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

[[ -f XCODEGEN_VERSION ]] || fail "XCODEGEN_VERSION is missing; the XcodeGen version has to be pinned"
PINNED_VERSION="$(tr -d '[:space:]' < XCODEGEN_VERSION)"

if ! command -v xcodegen >/dev/null 2>&1; then
    printf 'NOT RUN: xcodegen is not on PATH; the committed Xcode project was not compared with project.yml\n'
    exit 0
fi

installed="$(xcodegen --version 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -1 || true)"
if [[ "$installed" != "$PINNED_VERSION" ]]; then
    fail "the installed XcodeGen is '${installed:-unknown}'; the pinned version is $PINNED_VERSION"
fi

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT

# The project is generated from a copy of the tracked files, so the generated
# project is built from the same files in the same layout as the committed
# one, and the working tree is not touched.
git ls-files -z | tar --null -T - -cf - | tar -xf - -C "$workdir"

if ! (cd "$workdir" && xcodegen generate --spec project.yml) >"$workdir/generate.log" 2>&1; then
    cat "$workdir/generate.log" >&2
    fail "xcodegen could not generate a project from project.yml"
fi

if diff -r "$ROOT_DIR/BugNarrator.xcodeproj" "$workdir/BugNarrator.xcodeproj" >"$workdir/diff.txt" 2>&1; then
    printf 'PASS: the committed Xcode project matches the one project.yml generates\n'
    exit 0
fi

printf '%s\n' '----- the committed project differs from the generated one -----' >&2
head -40 "$workdir/diff.txt" >&2
fail "BugNarrator.xcodeproj does not match project.yml; run 'xcodegen generate' with XcodeGen $PINNED_VERSION and commit the result"
