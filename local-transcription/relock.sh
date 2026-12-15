#!/usr/bin/env bash
set -euo pipefail

# BugNarrator Local Transcription Server — regenerate the hash-locked builds
#
# Run after changing any pin in requirements.txt, requirements-standalone.in,
# requirements-server.in or requirements-windows.in. Dependabot bumps those pins
# but not the locks below, and the packaged runtimes install only from the
# locks. The uv version that produced the locks is printed at the end, because
# a different resolver can produce a different lock from the same pins.
#
# Each command matches the one uv records in that lock's header, run from the
# same directory; the standalone lock's committed header still records the
# command without the platform flag and picks it up the first time it is
# regenerated. The standalone bundle is a macOS arm64 artifact and the
# server's model stack is Apple-only, so that lock is compiled for macOS
# explicitly: without the target, a regeneration from another machine resolves
# a Linux closure and drops the packages the bundle needs. What each lock
# moved is printed afterwards, because the pins are not the whole closure —
# an unpinned transitive dependency can move with a refresh, and that is a
# change to review rather than a mechanical one.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if ! command -v uv >/dev/null 2>&1; then
    echo "error: uv is required. Install it with: brew install uv" >&2
    exit 1
fi

cd "$ROOT_DIR"

# project.yml's macOS deployment target: the wheels of the Apple-only stack
# (mlx, mlx-metal) start at the version it names, so a compile that targets an
# older macOS cannot match them.
MACOSX_DEPLOYMENT_TARGET="$(sed -n 's/^[[:space:]]*deploymentTarget:[[:space:]]*"\{0,1\}\([0-9.]*\)"\{0,1\}.*/\1/p' "$ROOT_DIR/project.yml" | head -1 | tr -d '[:space:]')"
if [[ -z "$MACOSX_DEPLOYMENT_TARGET" ]]; then
    echo "error: no macOS deployment target found in project.yml" >&2
    exit 1
fi
export MACOSX_DEPLOYMENT_TARGET

uv pip compile local-transcription/requirements-standalone.in \
    --output-file local-transcription/requirements-standalone.lock \
    --python-version 3.12 --python-platform aarch64-apple-darwin \
    --generate-hashes --only-binary=:all: --quiet

uv pip compile local-transcription/requirements-server.in \
    --output-file local-transcription/requirements-server.lock \
    --python-version 3.12 --universal \
    --generate-hashes --only-binary=:all: --quiet

cd "$SCRIPT_DIR"
uv pip compile requirements-windows.in --output-file requirements-windows.lock \
    --python-version 3.12 --python-platform x86_64-pc-windows-msvc \
    --generate-hashes --only-binary=:all: --quiet
uv pip compile requirements-windows.in --output-file requirements-windows-arm64.lock \
    --python-version 3.12 --python-platform aarch64-pc-windows-msvc \
    --generate-hashes --only-binary=:all: --quiet

# The pins a lock carries, as the lines the lock records them on.
pins_of() {
    grep -oE '^[a-zA-Z0-9._-]+==[0-9][^ \\]*' "$1" 2>/dev/null | sort || true
}

# What a lock moved against the state committed in HEAD, so the diff of a
# refresh can be reviewed instead of assumed.
report_lock_changes() {
    local lock="$1"
    local committed current
    committed="$(mktemp)"
    current="$(mktemp)"
    git show "HEAD:$lock" >"$committed" 2>/dev/null || true
    pins_of "$lock" >"$current"
    if [[ ! -s "$committed" ]]; then
        echo "  $lock: nothing committed to compare against"
        rm -f "$committed" "$current"
        return 0
    fi
    local moved
    moved="$(diff <(pins_of "$committed") "$current" || true)"
    if [[ -z "$moved" ]]; then
        echo "  $lock: no package or version moved"
    else
        echo "  $lock: $(grep -c '^[<>]' <<<"$moved") package-version line(s) moved"
        sed 's/^/      /' <<<"$moved"
    fi
    rm -f "$committed" "$current"
}

# The report reads the locks by their repository-relative paths, so it runs
# from the root: the Windows compiles above cd'd into local-transcription/ and
# never came back, and a path that does not resolve greps nothing, which would
# report every committed pin as deleted.
cd "$ROOT_DIR"

echo "What moved, against what is committed:"
report_lock_changes "local-transcription/requirements-standalone.lock"
report_lock_changes "local-transcription/requirements-server.lock"
report_lock_changes "local-transcription/requirements-windows.lock"
report_lock_changes "local-transcription/requirements-windows-arm64.lock"

echo "Regenerated the four locks with $(uv --version):"
echo "  requirements-standalone.lock     macOS arm64 (MACOSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET)"
echo "  requirements-server.lock         universal (one closure for every platform)"
echo "  requirements-windows.lock        Windows x64"
echo "  requirements-windows-arm64.lock  Windows arm64"
echo "MACOSX_DEPLOYMENT_TARGET was exported for all four compiles; only the standalone one passes a macOS platform."
