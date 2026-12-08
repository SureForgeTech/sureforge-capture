#!/usr/bin/env bash
#
# Pins that the validation gate fails when the version contract is broken.
#
# The version sources (VERSION, project.yml's MARKETING_VERSION and
# CURRENT_PROJECT_VERSION, and the latest released heading in the changelog
# archive) were only compared by the release-time scripts, so a drift was
# found while a release was being cut rather than on the push that caused it,
# and CI reported green while the version contract was broken.
#
# This gate has to answer three questions, and it answers them by running
# things rather than by reading them:
#
#   1. Is the version contract true of the tree right now? The check is run
#      against the real sources, and a disagreement fails the gate. This step
#      is unconditional: nothing in the environment can stand in for the real
#      check, so a drifted tree cannot be hidden.
#   2. Does the check actually catch drift, or has it rotted into one that
#      always agrees? The check is run against a throwaway set of version
#      sources that are deliberately wrong.
#   3. Does the validation actually fail when the contract is broken? A gate
#      that silently stopped running the check would look exactly like a gate
#      that passes, so the validation is run against a genuinely broken tree —
#      a clone whose VERSION disagrees with project.yml — and has to fail, and
#      has to fail with the version gate's own failure line.
#
# What question 3 does not establish: that no committed change can make the
# validation swallow the failure. A validator that prints the version gate's
# failure line and then fails for its own reason would satisfy the proof. A
# validator that stopped running the gate is not one of those: the proof
# catches that, because the clone's validation would then pass and the gate
# says the validation passed although the contract was broken. The one that
# remains is a committed change, visible in the diff that introduced it, and
# the independent review of that change is what catches it — the same way it
# catches any other committed change that weakens a check.
#
# The third question is answered by running the validation in a clone whose
# version sources are broken. The clone's own gate then stops at its
# real-tree check — the clone's VERSION disagrees with its project.yml — and
# never reaches a proof of its own, so the nesting is one level deep.
#
# That depends on the version check failing, so the gate also carries its own
# limit. How deep the nesting already is travels in a file inside the tree
# rather than in the environment, so a validator that runs the gate under a
# clean environment cannot reset the count and make the limit unreachable.
# Past MAX_PROOF_DEPTH the gate fails loudly: a version check that had rotted
# into tolerating the clone's drift would otherwise make each clone's
# validation pass and the gate clone again, without limit.
#
# The limit is not tamper-proof either: a validator that rewrites the depth
# marker can reset the count, and that too is a committed change. The
# watchdog on the nested validation is the backstop that holds in every case:
# the nesting cannot spend the runner's time and disk without limit, because
# the gate stops the whole tree when the watchdog fires. It stops every
# process it can see before it kills any of them, deepest first, and repeats
# the walk in up to five passes, so a process in the tree cannot fork or exit
# behind the walk, and it does not depend on how the nested levels group
# their processes. Two process cases stay outside that guarantee and are
# bounded elsewhere rather than by this gate: a process that exits before the
# walk stops it can leave a child that reparents out of the tree — the child
# need not have been forked in that instant — and a process that cannot be
# stopped within five seconds cannot be frozen. Both are bounded by its own
# level's watchdog and the depth marker.
#
# What the third step proves is that the validation fails when the version
# check fails. The validation runs under "set -euo pipefail", so a failing
# check that is not swallowed stops the run; the forms that swallow a failure
# — "|| true", a discarded status, an inverted test — are all caught,
# because the broken tree would then pass.
#
# What no gate can do is survive its own deletion: removing this script from
# scripts/validate.sh removes the check with it. Every check in this
# repository has that property.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

# The watchdog stops the whole nested tree by walking it, and the walk needs
# pgrep and ps. Without them the walk would silently stop only one process
# while the claim above stood, so the gate fails instead of weakening.
if ! command -v pgrep >/dev/null 2>&1 || ! command -v ps >/dev/null 2>&1; then
    fail 'pgrep and ps are required to stop the whole nested tree'
fi

CHECK="$ROOT/scripts/check_version_consistency.sh"

# How many levels of proof may be nested. Each level clones the repository, so
# the limit is also what bounds the cost and the temporary disk a broken
# version check can cost.
readonly MAX_PROOF_DEPTH=2
# How long the nested validation may run before the gate gives up on it. It is
# the backstop that bounds the nesting when the depth is lost.
readonly PROOF_TIMEOUT_SECONDS=300


# How deep the tree this gate runs in already is. It is carried by a file
# inside the tree rather than by the environment, because a validator that
# runs the gate under a clean environment would otherwise reset the count at
# every level and the limit would never be reached. The file lives under the
# gitignored artifacts directory, so a clone never inherits one.
readonly DEPTH_MARKER="artifacts/validation/version-gate-depth"




# Confirms that a signalled process has actually stopped. The stop has to
# have taken effect before the process's children are counted, or a fork
# still in flight when the signal was sent would not be visible yet. A
# process that cannot be stopped within five seconds is not one this walk
# can freeze; that limit is stated in the watchdog's claim below.
confirm_stopped() {
    local pid="$1"
    local waited=0
    local stat
    while kill -0 "$pid" 2>/dev/null; do
        stat="$(ps -o stat= -p "$pid" 2>/dev/null || true)"
        case "$stat" in
            T* | t* | Z* | X*) break ;;
        esac
        if (( waited >= 50 )); then
            break
        fi
        sleep 0.1
        waited=$((waited + 1))
    done
}

# Stops a process and everything it started. A process group is not enough:
# a nested gate may put its own children in a group of their own, so the
# descendants are walked and signalled one by one.
#
# The walk is breadth-first and stops a whole level before it confirms any of
# it, so a process in the tree cannot fork or exit behind the walk while the
# walk is deep in a subtree it has not reached yet: the earlier
# snapshot-then-kill walk missed a fork in flight when the snapshot was
# taken, and the orphan outlived the watchdog and kept cloning.
#
# What stays outside this guarantee, and is bounded elsewhere: a process that
# exits before the walk stops it can leave a child that reparents out of the
# tree — the child need not have been forked in that instant. Such a child is
# bounded by its own level's watchdog and the depth marker, not by this gate.
kill_tree() {
    local root="$1"
    local -a level
    local -a order
    local -a children
    local node child i

    level=("$root")
    order=()

    kill -STOP "$root" 2>/dev/null || true
    confirm_stopped "$root"
    order+=("$root")

    while (( ${#level[@]} > 0 )); do
        children=()
        for node in "${level[@]}"; do
            for child in $(pgrep -P "$node" 2>/dev/null || true); do
                children+=("$child")
            done
        done
        # The whole level is stopped in one pass before any of it is
        # confirmed, so none of these processes forks or exits while its
        # siblings are being processed.
        if (( ${#children[@]} > 0 )); then
            for child in "${children[@]}"; do
                kill -STOP "$child" 2>/dev/null || true
            done
            for child in "${children[@]}"; do
                confirm_stopped "$child"
                order+=("$child")
            done
            level=("${children[@]}")
        else
            # Never expand an empty array here: under "set -u" an empty
            # expansion aborts bash before 4.4 (the /bin/bash of macOS), which
            # would kill this walk before it killed the tree it stopped.
            level=()
        fi
    done

    # Leaf-first: the order lists parents before their children.
    for (( i = ${#order[@]} - 1; i >= 0; i-- )); do
        kill -KILL "${order[i]}" 2>/dev/null || true
    done
}

# Stops the tree rooted at pid, repeating the walk in up to five passes. A
# pass that finds nothing left is the clean stop; the repeats hold for a node
# whose stop could not be confirmed, since a later pass walks its children
# once it can be walked again. When every pass still finds something, the
# stated residual cases apply, and the caller fails the run regardless.
kill_tree_all() {
    local pid="$1"
    local state
    for _ in 1 2 3 4 5; do
        kill_tree "$pid"
        state="$(ps -o stat= -p "$pid" 2>/dev/null || true)"
        if ! pgrep -P "$pid" >/dev/null 2>&1; then
            case "$state" in
                '' | Z*) return 0 ;;
            esac
        fi
        sleep 1
    done
    return 0
}

# ── 1. The real tree must agree right now ─────────────────────────────────
# This is the unconditional step. The check is what the gate exists to
# enforce, so a missing one is a failure rather than a check that quietly
# does nothing, and the check always runs against the real sources.
[[ -x "$CHECK" ]] || fail 'scripts/check_version_consistency.sh is missing or not executable'

VERSION_STATUS_FILE="$ROOT/artifacts/validation/version-status.txt"
mkdir -p "$ROOT/artifacts/validation"

if ! "$CHECK"; then
    printf 'FAIL: the version sources are inconsistent\n' >"$VERSION_STATUS_FILE"
    fail 'the version sources are inconsistent'
fi

# ── 2. The check must catch drift, not merely agree ───────────────────────
# The check reads the version sources from the directory above the script, so
# a throwaway copy of it sees a throwaway set of sources.
# The workspace lives inside this tree's artifacts directory rather than in
# the system temporary directory, so that every nested clone is a descendant of
# it and this trap reclaims the whole tree, not only the top level.
mkdir -p "$ROOT/artifacts/validation"
workspace="$(mktemp -d "$ROOT/artifacts/validation/version-gate-XXXXXX")"
trap 'rm -rf "$workspace"' EXIT
mkdir -p "$workspace/scripts"
cp "$CHECK" "$workspace/scripts/check_version_consistency.sh"
chmod +x "$workspace/scripts/check_version_consistency.sh"

printf '1.1.0\n' >"$workspace/VERSION"
cat >"$workspace/project.yml" <<'YAML'
name: BugNarrator
options:
  bundleIdPrefix: com.abdenterprises
  deploymentTarget:
    macOS: "14.0"
settings:
  base:
    MARKETING_VERSION: 1.1.0
    CURRENT_PROJECT_VERSION: 47
YAML
cat >"$workspace/CHANGELOG-archive.md" <<'MARKDOWN'
# Changelog archive

## 1.1.0

- The released version.
MARKDOWN

if ! "$workspace/scripts/check_version_consistency.sh" >/dev/null 2>&1; then
    fail 'the version check rejected a consistent set of version sources'
fi

# Two drifts, one source at a time. The first leaves project.yml and the
# released heading agreeing with each other and drifts VERSION alone: a check
# that had rotted into one that stopped reading VERSION agrees with everything
# it reads, and the gate catches it. The second leaves VERSION and the
# released heading agreeing and drifts the app version alone: a check that had
# rotted into one that stopped comparing project.yml agrees with everything it
# reads, and the gate catches that one too. Each fixture keeps the shape of
# the good one — a title and a heading — so a check that rejects it has to
# reject the version, not the shape.

# VERSION drifts on its own.
printf '1.2.0\n' >"$workspace/VERSION"
if "$workspace/scripts/check_version_consistency.sh" >/dev/null 2>&1; then
    fail 'the version check accepted a VERSION that does not match the other version sources'
fi

# The app version drifts on its own: VERSION and the released heading both
# say 1.2.0, so only project.yml disagrees.
cat >"$workspace/CHANGELOG-archive.md" <<'MARKDOWN'
# Changelog archive

## 1.2.0

- The released version.
MARKDOWN
if "$workspace/scripts/check_version_consistency.sh" >/dev/null 2>&1; then
    fail 'the version check accepted an app version that does not match VERSION'
fi

printf '1.1.0\n' >"$workspace/VERSION"

# The released heading is a source too: a check that stopped comparing it
# would let a release ship a stale version heading unnoticed, so the archive
# has to drift on its own. VERSION agrees with project.yml here, so only the
# archive is wrong. The fixture keeps the shape of the good one — a title and
# a heading — so a check that rejects it has to reject the heading, not the
# shape.
cat >"$workspace/CHANGELOG-archive.md" <<'MARKDOWN'
# Changelog archive

## 9.9.9

- The released version.
MARKDOWN
if "$workspace/scripts/check_version_consistency.sh" >/dev/null 2>&1; then
    fail 'the version check accepted a released heading that does not match VERSION'
fi

cat >"$workspace/CHANGELOG-archive.md" <<'MARKDOWN'
# Changelog archive

## 1.1.0

- The released version.
MARKDOWN

# A build number that is not a number has to be caught too.
sed -i.bak 's/CURRENT_PROJECT_VERSION: 47/CURRENT_PROJECT_VERSION: forty-seven/' "$workspace/project.yml"
if "$workspace/scripts/check_version_consistency.sh" >/dev/null 2>&1; then
    fail 'the version check accepted a build number that is not a number'
fi

# ── 3. The validation has to fail when the contract is broken ──────────────
# This is the step a grep cannot do. Whether the validation runs the check and
# fails on a broken version contract is a property of running it, not of
# looking at it.
#
# The proof runs the COMMITTED validator, because that is the validator CI
# runs and the one the merge decision is about. The working tree's own version
# sources are covered by step 1, which runs against them directly.
depth=0
depth_file="$ROOT/$DEPTH_MARKER"
if [[ -e "$depth_file" ]]; then
    if git -C "$ROOT" ls-files --error-unmatch -- "$DEPTH_MARKER" >/dev/null 2>&1; then
        # The marker belongs to a throwaway clone. A tracked one would reset the
        # count in every clone and defeat the limit.
        fail "the version-gate depth marker is tracked; it must never be committed"
    fi
    # The marker is a file the gate reads a depth out of. A path that is not a
    # regular file cannot be read as one, and the redirection below would abort
    # the run with a raw shell error instead of the gate's own failure line.
    if [[ ! -f "$depth_file" ]]; then
        fail 'the version-gate depth marker is not a regular file'
    fi
    depth="$(tr -d '[:space:]' <"$depth_file")"
    # Plain decimal, no leading zeros and no more than two digits: bash
    # arithmetic reads "08" as a malformed octal literal and would abort the
    # run with a raw shell error instead of this clean failure line. The
    # pattern lives in a variable because an unpatched bash 3.2 parses the "("
    # of an inline conditional expression as a syntax error and aborts there
    # instead of checking the marker.
    depth_pattern='^(0|[1-9][0-9]?)$'
    if ! [[ "$depth" =~ $depth_pattern ]]; then
        fail "the version-gate depth marker is not a usable depth: '$depth'"
    fi
fi
if (( depth >= MAX_PROOF_DEPTH )); then
    # Reaching the limit means the version check is not failing on a broken
    # tree. That is a defect in the check, and the gate says so rather than
    # letting the nesting grow.
    fail "the version check did not fail on a broken tree at depth $depth; the nesting limit was reached"
fi

# The proof uses a genuinely broken tree rather than a simulated failure: a
# clone of the repository whose VERSION disagrees with project.yml, validated
# in the clone. The clone is what makes it a proof — the validation reads the
# version sources from the tree it is run in, so the check really fails there.
#
# The clone is validated with HEAD as its base ref, so it scans no files and
# reaches the gate quickly. The clone's gate runs one level deeper than this
# one, so the nesting stays inside the limit above.
#
# The nested validation runs under a watchdog as well. The depth limit bounds
# the nesting in the normal case; the watchdog bounds it in every case,
# including one in which the depth is lost, so a broken version check cannot
# spend the runner's time and disk without limit. The watchdog is written with
# the shell's own facilities rather than with "timeout", which macOS does not
# provide.
#
# The proof costs a clone of the repository and a validation run inside it, so
# it grows with the size of the tree.
clone="$workspace/clone"
if ! git clone --quiet --no-local "$ROOT" "$clone" 2>"$workspace/clone-error.txt"; then
    cat "$workspace/clone-error.txt" >&2
    fail 'could not clone the repository to prove the validation fails on a broken version contract'
fi

# A VERSION that disagrees with project.yml and with the released heading.
printf '0.0.0\n' >"$clone/VERSION"

validation_output="$workspace/validation-output.txt"
mkdir -p "$clone/$(dirname "$DEPTH_MARKER")"
printf '%s\n' "$((depth + 1))" >"$clone/$DEPTH_MARKER"

# The nested validation runs without the board audit. In the normal path the
# clone's version sources are broken, so the nested run stops at the version
# gate and never reaches the audit; when it does get past that gate — a
# committed validator that swallows the version failure — the run would carry
# on into the board audit, which talks to the live GitHub board, and a board
# hiccup inside this clone would then fail the nested run for a reason that
# has nothing to do with the version contract. The gate decides from the
# nested run's failure line, so an unrelated failure that leaves that line in
# place is read as proof: the gate would pass although the version contract
# was broken. The repository's own rule is that no merge gate depends on live
# board state (#962): the audit runs as its own advisory job in CI, and the
# nested run's outcome depends on the version contract alone.
env -u AI_VALIDATOR_BASE_REF VALIDATE_SKIP_BOARD_AUDIT=1 \
    "$clone/scripts/validate.sh" HEAD >"$validation_output" 2>&1 &
nested_pid=$!
nested_status=0
deadline=$((SECONDS + PROOF_TIMEOUT_SECONDS))
while kill -0 "$nested_pid" 2>/dev/null; do
    if (( SECONDS >= deadline )); then
        kill_tree_all "$nested_pid"
        wait "$nested_pid" 2>/dev/null || true
        fail "the validation did not finish within ${PROOF_TIMEOUT_SECONDS}s; the nesting is not bounded"
    fi
    sleep 1
done
wait "$nested_pid" 2>/dev/null || nested_status=$?

if (( nested_status == 0 )); then
    fail 'the validation passed although the version contract was broken'
fi

# The validation has to have failed for this reason, and not for some other
# one. The version gate's own failure line is matched exactly: the check's
# message differs ("error: version sources are inconsistent"), and a failure
# that merely mentions the phrase in passing does not match either.
if ! grep -q '^FAIL: the version sources are inconsistent$' "$validation_output"; then
    cat "$validation_output" >&2
    # The nesting limit is a real reason, not an unrelated one, and it is the
    # reason that matters when the version check has rotted.
    if grep -q 'the nesting limit was reached' "$validation_output"; then
        fail 'the version check did not fail on a broken tree; the nesting limit was reached'
    fi
    fail 'the validation failed for another reason than the version contract'
fi

printf 'PASS: VERSION, the app version and the latest release agree\n' | tee "$VERSION_STATUS_FILE"
printf 'PASS: the gate runs the version-consistency check, and the check catches drift\n'
