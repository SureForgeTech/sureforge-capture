#!/usr/bin/env bash
#
# Pins that the version bump keeps one changelog section per version.
#
# The archive holds the released history, one section per released version. A
# version can be bumped twice: a release that is rebuilt takes the next build
# number and keeps its marketing version. The bump used to start a second
# section for that version, so the archive carried the same release twice and
# the entries of the two bumps sat in two separate sections.
#
# The test runs the real script against a throwaway tree, so it exercises the
# script itself and not a copy of its logic.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

# ── a throwaway tree with the files the bump touches ────────────────────────
workspace="$(mktemp -d)"
trap 'rm -rf "$workspace"' EXIT

make_tree() {
    local tree="$1"
    local version="$2"
    local build="$3"
    mkdir -p "$tree/scripts"
    cp "$ROOT_DIR/scripts/bump_version.sh" "$tree/scripts/bump_version.sh"
    cp "$ROOT_DIR/scripts/check_version_consistency.sh" "$tree/scripts/check_version_consistency.sh"
    chmod +x "$tree/scripts/bump_version.sh" "$tree/scripts/check_version_consistency.sh"

    printf '%s\n' "$version" >"$tree/VERSION"
    cat >"$tree/project.yml" <<YAML
name: BugNarrator
options:
  bundleIdPrefix: com.abdenterprises
settings:
  base:
    MARKETING_VERSION: $version
    CURRENT_PROJECT_VERSION: $build
YAML
    cat >"$tree/CHANGELOG.md" <<'MARKDOWN'
# Changelog

## Unreleased

- [FIX] Something that is not released yet.
MARKDOWN
    cat >"$tree/CHANGELOG-archive.md" <<MARKDOWN
# Changelog archive

## $version - 2026-01-01

- The released version.
MARKDOWN

    # The calls are made with the git environment cleared, so an inherited
    # GIT_DIR or GIT_WORK_TREE cannot make the fixture write into another
    # repository.
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$tree" init --quiet
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$tree" add --all
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$tree" \
        -c user.name='Version Bump Test' \
        -c user.email='bump@example.invalid' \
        commit --quiet -m 'the tree the bump runs against'
}

# The bump refuses to run on a tree that carries changes, so a tree that is
# bumped more than once is committed between the bumps.
commit_tree() {
    local tree="$1"
    local message="$2"
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$tree" add --all
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$tree" \
        -c user.name='Version Bump Test' \
        -c user.email='bump@example.invalid' \
        commit --quiet -m "$message"
}

run_bump() {
    local tree="$1"
    local version="$2"
    local build="$3"
    local output="$4"
    env -u GIT_DIR -u GIT_WORK_TREE "$tree/scripts/bump_version.sh" "$version" "$build" >"$output" 2>&1
}

# The number of sections the archive holds for one version. The version is
# escaped, so 1.1.0 does not also count 1x1y0.
count_headings() {
    local archive="$1"
    local version="$2"
    local pattern="${version//./\\.}"
    grep -c "^## ${pattern} " "$archive" || true
}

# ── 1. the same version bumped twice keeps one section ─────────────────────
repeat="$workspace/repeat"
make_tree "$repeat" 1.1.0 47
if ! run_bump "$repeat" 1.1.0 48 "$workspace/repeat-first.out"; then
    cat "$workspace/repeat-first.out" >&2
    fail 'the first bump of an already released version was refused'
fi
commit_tree "$repeat" 'the first bump of the released version'

cat >"$repeat/CHANGELOG.md" <<'MARKDOWN'
# Changelog

## Unreleased

- [FIX] Something else that is not released yet.
MARKDOWN
commit_tree "$repeat" 'a second entry for the same version'

if ! run_bump "$repeat" 1.1.0 49 "$workspace/repeat-second.out"; then
    cat "$workspace/repeat-second.out" >&2
    fail 'the second bump of the same version was refused'
fi

headings="$(count_headings "$repeat/CHANGELOG-archive.md" 1.1.0)"
if [[ "$headings" != "1" ]]; then
    printf '%s\n' "----- $repeat/CHANGELOG-archive.md -----" >&2
    cat "$repeat/CHANGELOG-archive.md" >&2
    fail "the archive holds $headings sections for version 1.1.0; it must hold one"
fi

# The entries of both bumps belong to that one section: none is lost and
# none is written twice.
for entry in \
    'The released version.' \
    'Something that is not released yet.' \
    'Something else that is not released yet.'; do
    count="$(grep -cF "$entry" "$repeat/CHANGELOG-archive.md" || true)"
    if [[ "$count" != "1" ]]; then
        printf '%s\n' "----- $repeat/CHANGELOG-archive.md -----" >&2
        cat "$repeat/CHANGELOG-archive.md" >&2
        fail "the entry '$entry' is in the archive $count times; it must be there once"
    fi
done

# The section is still the newest one, so the version consistency check that
# the bump runs at the end reads the version it just wrote.
first_heading="$(grep -m1 '^## ' "$repeat/CHANGELOG-archive.md")"
if [[ "$first_heading" != "## 1.1.0 - "* ]]; then
    fail "the newest archived section is '$first_heading'; it must be the bumped version"
fi

# ── 2. a new version still gets a section of its own ───────────────────────
fresh="$workspace/fresh"
make_tree "$fresh" 1.1.0 47
if ! run_bump "$fresh" 1.2.0 48 "$workspace/fresh.out"; then
    cat "$workspace/fresh.out" >&2
    fail 'the bump of a new version was refused'
fi

headings="$(count_headings "$fresh/CHANGELOG-archive.md" 1.2.0)"
if [[ "$headings" != "1" ]]; then
    fail "the archive holds $headings sections for the new version 1.2.0; it must hold one"
fi
headings="$(count_headings "$fresh/CHANGELOG-archive.md" 1.1.0)"
if [[ "$headings" != "1" ]]; then
    fail "the archive holds $headings sections for the previous version 1.1.0; it must hold one"
fi

# The layout of the archive does not change: the new section comes first, the
# released one keeps its place, and the entries are where they were.
today="$(date +%Y-%m-%d)"
expected_archive="# Changelog archive

## 1.2.0 - $today

- [FIX] Something that is not released yet.

## 1.1.0 - 2026-01-01

- The released version."
if [[ "$(cat "$fresh/CHANGELOG-archive.md")" != "$expected_archive" ]]; then
    printf '%s\n' "----- $fresh/CHANGELOG-archive.md -----" >&2
    cat "$fresh/CHANGELOG-archive.md" >&2
    fail 'the archive of a first bump does not have the expected layout'
fi

# ── 3. a version that is released but not the newest is refused ────────────
older="$workspace/older"
make_tree "$older" 1.2.0 50
cat >"$older/CHANGELOG-archive.md" <<'MARKDOWN'
# Changelog archive

## 1.2.0 - 2026-02-02

- The newest released version.

## 1.1.0 - 2026-01-01

- An older released version.
MARKDOWN
commit_tree "$older" 'an archive with two released versions'

before_version="$(cat "$older/VERSION")"
before_archive="$(cat "$older/CHANGELOG-archive.md")"
if run_bump "$older" 1.1.0 51 "$workspace/older.out"; then
    fail 'the bump of an older released version was not refused'
fi
if ! grep -q '1.1.0' "$workspace/older.out"; then
    cat "$workspace/older.out" >&2
    fail 'the refused bump did not name the version it refused'
fi
if [[ "$(cat "$older/VERSION")" != "$before_version" ]]; then
    fail 'the refused bump still wrote VERSION'
fi
if [[ "$(cat "$older/CHANGELOG-archive.md")" != "$before_archive" ]]; then
    fail 'the refused bump still wrote the changelog archive'
fi

printf 'PASS: the version bump keeps one changelog section per version\n'
