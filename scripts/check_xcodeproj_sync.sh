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

# Removes the directories that hold no file.
#
# Git cannot hold an empty directory, so neither side of a real difference is
# ever one. XcodeGen writes an empty xcshareddata directory into the project
# it generates, and a developer who ran XcodeGen has that directory in the
# working tree as well. The directories are removed from copies of the two
# projects, so the working tree itself is not touched.
remove_empty_directories() {
    local directory="$1"
    local child
    local removed
    # The loop repeats until a pass removes nothing, so a directory that only
    # holds empty directories goes as well, whatever order the walk finds them
    # in.
    while true; do
        removed=0
        while IFS= read -r -d '' child; do
            if rmdir "$child" 2>/dev/null; then
                removed=1
            fi
        done < <(find "$directory" -depth -mindepth 1 -type d -print0)
        [[ "$removed" == "1" ]] || break
    done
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
if [[ -z "$(git ls-files -- 'BugNarrator.xcodeproj')" ]]; then
    fail "the committed Xcode project BugNarrator.xcodeproj is missing from the repository"
fi
git ls-files -z | tar --null -T - -cf - | tar -xf - -C "$workdir"

# The committed side of the comparison is the copy of the tracked files,
# taken before the project is generated. A copy of the project in the
# working tree carried the files git does not track - Xcode writes
# xcuserdata into the project when it opens it - so the check counted those
# files as a difference between the committed project and the generated one
# and failed on an ordinary checkout. The committed side holds the files git
# tracks and the generated side holds those files plus the ones XcodeGen
# writes, so a file that is not tracked counts on neither side while a
# committed change still fails the check.
committed_project="$workdir/committed/BugNarrator.xcodeproj"
generated_project="$workdir/generated/BugNarrator.xcodeproj"
mkdir -p "$workdir/committed" "$workdir/generated"
cp -R "$workdir/BugNarrator.xcodeproj" "$committed_project"

if ! (cd "$workdir" && xcodegen generate --spec project.yml) >"$workdir/generate.log" 2>&1; then
    cat "$workdir/generate.log" >&2
    fail "xcodegen could not generate a project from project.yml"
fi

# The two projects are compared through copies that carry no empty
# directory. A plain 'diff -r' of the two projects reports an empty directory
# that only one of them has as a difference, and XcodeGen creates an empty
# xcshareddata directory in the project it generates, so the check failed on a
# clone nobody had changed. An empty directory counts on neither side now; a
# file that was added, a file that was removed and a file whose content
# changed still fail the check.
cp -R "$workdir/BugNarrator.xcodeproj" "$generated_project"
remove_empty_directories "$committed_project"
remove_empty_directories "$generated_project"

if diff -r "$committed_project" "$generated_project" >"$workdir/diff.txt" 2>&1; then
    printf 'PASS: the committed Xcode project matches the one project.yml generates\n'
    exit 0
fi

printf '%s\n' '----- the committed project differs from the generated one -----' >&2
head -40 "$workdir/diff.txt" >&2
fail "BugNarrator.xcodeproj does not match project.yml; run 'xcodegen generate' with XcodeGen $PINNED_VERSION and commit the result"
