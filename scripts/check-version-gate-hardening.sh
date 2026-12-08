#!/usr/bin/env bash
#
# Pins the hardening the independent post-merge review of the version gate
# asked for:
#
#   - the watchdog's tree walk stops a process before counting that process's
#     children and leaves nothing alive, even under a process tree that forks
#     continuously while it is being stopped;
#   - the gate fails cleanly when pgrep is missing instead of silently walking
#     only one process while the whole-tree claim stood;
#   - a depth marker that is not a plain decimal depth (leading zeros, too many
#     digits) fails with the gate's own failure line instead of a raw shell
#     arithmetic error;
#   - a depth marker that is not a regular file at all fails with the gate's
#     own failure line instead of a raw shell redirection error;
#   - the nested validation runs without the live board audit, so its outcome
#     depends on the version contract alone.
#
# The tests run the real gate and its real helpers, not a copy of their logic.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

GATE="$ROOT_DIR/scripts/check-version-consistency-gate.sh"
[[ -x "$GATE" ]] || fail 'scripts/check-version-consistency-gate.sh is missing or not executable'

workspace="$(mktemp -d)"
# Every process this test starts carries this run's unique token in its
# command line, so the survivor count and the cleanup can only touch processes
# this run created, even when two validations run on the same machine.
token="gatepin$$_$RANDOM$RANDOM"
storm_pid=""

cleanup() {
    if [[ -n "$storm_pid" ]]; then
        kill -KILL "$storm_pid" 2>/dev/null || true
    fi
    # Sweep more than once and with SIGKILL: a fork already in flight when the
    # first sweep runs is caught by a later one, and a caught process gets no
    # chance to fork again.
    for _ in 1 2 3; do
        pkill -KILL -f "$token" 2>/dev/null || true
        sleep 0.2
    done
    rm -rf "$workspace"
}
trap cleanup EXIT
# An uncaught signal ends the shell without running the EXIT trap, which would
# leave the storm forking after the pin died. These turn the signals into exits
# so the cleanup above always runs.
trap 'exit 143' TERM
trap 'exit 130' INT

# ── 1. the watchdog's walk leaves nothing alive under a forking tree ────────
# The gate's own helpers are taken verbatim from the gate, so this pins the
# code the gate runs rather than a copy of its logic.
awk '/^confirm_stopped\(\) \{/,/^\}/' "$GATE" >"$workspace/kill_tree.sh"
awk '/^kill_tree\(\) \{/,/^\}/' "$GATE" >>"$workspace/kill_tree.sh"
awk '/^kill_tree_all\(\) \{/,/^\}/' "$GATE" >>"$workspace/kill_tree.sh"
grep -q '^confirm_stopped()' "$workspace/kill_tree.sh" || fail 'could not take confirm_stopped from the gate'
grep -q '^kill_tree()' "$workspace/kill_tree.sh" || fail 'could not take kill_tree from the gate'
grep -q '^kill_tree_all()' "$workspace/kill_tree.sh" || fail 'could not take kill_tree_all from the gate'

cat >"$workspace/storm-child.sh" <<'SH'
#!/usr/bin/env bash
# argv[0] carries the run's unique token, so the survivor count sees the
# grandchildren too and can only see processes this run created.
exec -a "$1" sleep 3.10101010
SH
chmod +x "$workspace/storm-child.sh"

for _ in 1 2 3 4 5 6 7 8 9 10; do
    # A tree that forks a new child every ten milliseconds, so forks are in
    # flight exactly while the walk is stopping it.
    bash -c 'while :; do bash "$1" "$2" & sleep 0.01; done' storm \
        "$workspace/storm-child.sh" "$token" >/dev/null 2>&1 &
    storm_pid=$!
    # Detach the storm from the job table: its SIGKILL is the test's success,
    # and the shell's "Killed" job notice would read like a failure in the log.
    disown "$storm_pid" 2>/dev/null || true
    sleep 0.4
    bash -c 'set -euo pipefail; source "$1"; kill_tree_all "$2"' walk "$workspace/kill_tree.sh" "$storm_pid"
    sleep 0.5
    survivors="$(pgrep -f "$token" 2>/dev/null | wc -l | tr -d '[:space:]' || true)"
    if [[ "$survivors" != "0" ]]; then
        fail "the watchdog's tree walk left $survivors process(es) alive under a forking tree"
    fi
    storm_pid=""
done
printf 'PASS: the watchdog stops the whole tree, nothing survives the walk\n'

# ── 2. a missing pgrep fails the gate instead of weakening the walk ─────────
shim="$workspace/shim"
mkdir -p "$shim"
ln -s "$(command -v dirname)" "$shim/dirname"
BASH_BIN="$(command -v bash)"
if PATH="$shim" "$BASH_BIN" "$GATE" >"$workspace/no-pgrep.out" 2>&1; then
    fail 'the gate passed although pgrep was missing'
fi
if ! grep -q '^FAIL: pgrep and ps are required to stop the whole nested tree$' "$workspace/no-pgrep.out"; then
    cat "$workspace/no-pgrep.out" >&2
    fail 'a missing pgrep did not fail the gate with its own failure line'
fi
printf 'PASS: the gate fails cleanly when pgrep is missing\n'

# ── 3. a depth marker that is not a plain decimal depth fails cleanly ───────
# Each run uses a throwaway tree with a consistent set of version sources and
# the tampered marker, so the gate reaches the marker and fails there before
# any clone is made. "2" is the control: it parses, and fails with the
# nesting-limit line rather than the parsing line.
make_tree() {
    local tree="$1"
    mkdir -p "$tree/scripts" "$tree/artifacts/validation"
    cp "$GATE" "$tree/scripts/check-version-consistency-gate.sh"
    cp "$ROOT_DIR/scripts/check_version_consistency.sh" "$tree/scripts/check_version_consistency.sh"
    chmod +x "$tree/scripts/check-version-consistency-gate.sh" "$tree/scripts/check_version_consistency.sh"
    printf '1.1.0\n' >"$tree/VERSION"
    printf 'options:\n  bundleIdPrefix: com.example\nsettings:\n  base:\n    MARKETING_VERSION: 1.1.0\n    CURRENT_PROJECT_VERSION: 47\n' >"$tree/project.yml"
    printf '# Changelog archive\n\n## 1.1.0\n\n- The released version.\n' >"$tree/CHANGELOG-archive.md"
}

for marker in 08 007 100 0000000000000000000000009; do
    tree="$workspace/marker-$marker"
    make_tree "$tree"
    printf '%s\n' "$marker" >"$tree/artifacts/validation/version-gate-depth"
    if "$tree/scripts/check-version-consistency-gate.sh" >"$workspace/marker-$marker.out" 2>&1; then
        fail "the gate accepted a depth marker of '$marker'"
    fi
    if ! grep -q "^FAIL: the version-gate depth marker is not a usable depth: '$marker'\$" "$workspace/marker-$marker.out"; then
        cat "$workspace/marker-$marker.out" >&2
        fail "a depth marker of '$marker' did not fail the gate with its own failure line"
    fi
done

tree="$workspace/marker-control"
make_tree "$tree"
printf '2\n' >"$tree/artifacts/validation/version-gate-depth"
if "$tree/scripts/check-version-consistency-gate.sh" >"$workspace/marker-control.out" 2>&1; then
    fail 'the gate passed at the nesting limit'
fi
if ! grep -q 'the nesting limit was reached' "$workspace/marker-control.out"; then
    cat "$workspace/marker-control.out" >&2
    fail 'a usable depth marker did not reach the nesting limit cleanly'
fi
printf 'PASS: a depth marker that is not a plain decimal depth fails the gate cleanly\n'

# A marker that is not a regular file cannot be read as a depth at all. The
# gate has to say so in its own words: reading it with a redirection would
# otherwise abort the run with a raw shell error that names neither the marker
# nor the gate.
tree="$workspace/marker-directory"
make_tree "$tree"
mkdir -p "$tree/artifacts/validation/version-gate-depth"
if "$tree/scripts/check-version-consistency-gate.sh" >"$workspace/marker-directory.out" 2>&1; then
    fail 'the gate accepted a depth marker that is not a regular file'
fi
if ! grep -q '^FAIL: the version-gate depth marker is not a regular file$' "$workspace/marker-directory.out"; then
    cat "$workspace/marker-directory.out" >&2
    fail 'a depth marker that is not a regular file did not fail the gate with its own failure line'
fi
printf 'PASS: a depth marker that is not a regular file fails the gate cleanly\n'

# ── 4. the nested validation runs without the live board audit ─────────────
# The gate reads the nested validation's failure line to decide that the
# validation failed for the version contract. When the nested run gets past
# the version gate — a committed validator that swallows the version failure —
# it carries on into the board audit, which talks to the live GitHub board, and
# a board hiccup inside the clone would fail it for a reason that has nothing
# to do with the version contract. The repository's own rule is that no merge
# gate depends on live board state (#962), and the board audit runs as an
# advisory job.
#
# This pins that the nested run is started without it. The pin is anchored to
# the invocation itself — the flag on the line that starts the nested
# validation — so a mention of the flag in a comment, or the flag on some
# other command, does not satisfy it. It is a pin on the invocation, not a
# reproduction of a board hiccup: the nested run's own behaviour is proved by
# the gate's step 3, which requires the exact version failure line.
if ! awk '
    /^env -u AI_VALIDATOR_BASE_REF VALIDATE_SKIP_BOARD_AUDIT=1 \\$/ {
        if ((getline line) > 0 && line ~ /"\$clone\/scripts\/validate\.sh" HEAD/) { found = 1 }
    }
    END { exit(found ? 0 : 1) }
' "$GATE"; then
    fail 'the gate does not keep the nested validation off the live board audit'
fi
printf 'PASS: the nested validation runs without the live board audit\n' 
