#!/usr/bin/env bash
#
# Fails when a built app does not carry the version the sources of truth say
# it is. Usage:
#
#   check_built_app_version.sh <built-version> <expected-version> <built-build> <expected-build>
#
#   <built-version>   the built app's CFBundleShortVersionString
#   <expected-version>   the VERSION file
#   <built-build>     the built app's CFBundleVersion
#   <expected-build>  project.yml's CURRENT_PROJECT_VERSION
#
# The comparison takes its values as arguments and reads no file and no
# bundle, so it runs anywhere: scripts/build_dmg.sh is the only part that
# needs macOS, because only there can it read the built Info.plist.
#
# What this catches: BugNarrator.xcodeproj is generated from project.yml, and
# build_dmg.sh regenerates it only when project.yml has the newer file date —
# which a fresh clone does not guarantee. A stale project file therefore
# builds an app that calls itself the previous release (seen 2026-12-28: an
# app reporting 1.1.2 (49) while VERSION and project.yml said 1.2.2 (52)),
# and nothing downstream compared the bundle against the sources. The guard
# names both values and points at xcodegen generate, so the fix is the one
# command that makes the project file agree again.

set -euo pipefail

if [[ "$#" -ne 4 ]]; then
    echo "usage: $0 <built-version> <expected-version> <built-build> <expected-build>" >&2
    exit 2
fi

built_version="$1"
expected_version="$2"
built_build="$3"
expected_build="$4"

errors=0

if [[ "$built_version" != "$expected_version" ]]; then
    echo "error: the built app says version $built_version, but VERSION says $expected_version" >&2
    errors=1
fi

if [[ "$built_build" != "$expected_build" ]]; then
    echo "error: the built app says build $built_build, but project.yml CURRENT_PROJECT_VERSION says $expected_build" >&2
    errors=1
fi

if [[ "$errors" -ne 0 ]]; then
    echo "hint: BugNarrator.xcodeproj does not match project.yml; run \`xcodegen generate\` and build again." >&2
    exit 1
fi

echo "built app version matches: $built_version (build $built_build)"
