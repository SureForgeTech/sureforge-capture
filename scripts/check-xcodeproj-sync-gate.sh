#!/usr/bin/env bash
#
# Pins that the Xcode project sync check fails only on a real file difference.
#
# XcodeGen writes an empty xcshareddata directory into the project it
# generates, and git cannot hold an empty directory, so the committed project
# never carries one. The check compared the two projects with 'diff -r',
# which reported that empty directory as a difference, and the check then
# failed on a clone nobody had changed. An empty directory must count on
# neither side - a developer who ran XcodeGen has that directory in the
# working tree as well - while a committed scheme, an added file and a changed
# file still have to fail the check.
#
# The same holds for a file the working tree carries and git does not track:
# Xcode writes xcuserdata into the project when it opens it, so the check
# copied it out of the working tree and counted it as a difference, and the
# check failed on an ordinary checkout. A file that is not tracked counts on
# neither side, and it does not hide a committed change either.
#
# The test runs the real check against a stub XcodeGen, so it exercises the
# script itself and not a copy of its logic.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

workspace="$(mktemp -d)"
trap 'rm -rf "$workspace"' EXIT

# ── a throwaway tree with the tracked files the check needs ────────────────
#
# The check copies the tracked files into a work directory and generates the
# project there, so the tree has to be a repository of its own. It holds the
# tracked files only: an empty directory is not a tracked file, so the cases
# below add what they need themselves.
make_tree() {
    local tree="$1"
    mkdir -p "$tree"
    git ls-files -z -- scripts XCODEGEN_VERSION project.yml BugNarrator.xcodeproj \
        | tar --null -T - -cf - | tar -xf - -C "$tree"
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$tree" init --quiet
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$tree" add --all
}

# ── a stub XcodeGen ────────────────────────────────────────────────────────
#
# The stub reports the pinned version and writes the project the tracked files
# carry, which is what XcodeGen writes when project.yml did not change. Each
# case appends the one change it describes.
write_stub() {
    local directory="$1"
    mkdir -p "$directory"
    cat >"$directory/xcodegen" <<'STUB'
#!/usr/bin/env bash
#
# A stub XcodeGen for the project sync check.

set -euo pipefail

case "${1:-}" in
    --version)
        printf 'XcodeGen %s\n' "$(tr -d '[:space:]' < XCODEGEN_VERSION)"
        exit 0
        ;;
    generate)
        ;;
    *)
        printf 'the stub XcodeGen does not know the command %s\n' "${1:-}" >&2
        exit 2
        ;;
esac

# A real XcodeGen writes the project from the spec. The stub keeps the
# project the tracked files carry, which is what XcodeGen writes when
# project.yml did not change, and the case below appends the one change it
# describes.
STUB
    chmod +x "$directory/xcodegen"
}

# ── the cases ──────────────────────────────────────────────────────────────
#
# The check has to pass on a project nobody changed and to fail on a project
# that really differs, so both outcomes are pinned here.
run_case() {
    local name="$1"
    local expectation="$2"
    local tree="$3"
    local stub="$4"
    local expected="$5"
    local output="$workspace/case.out"
    local status=0

    PATH="$stub:$PATH" "$tree/scripts/check_xcodeproj_sync.sh" >"$output" 2>&1 || status=$?

    if [[ "$expectation" == "pass" ]]; then
        if [[ "$status" != "0" ]]; then
            cat "$output" >&2
            fail "$name: the check failed on a project that matches; it has to pass"
        fi
        if ! grep -q 'PASS: the committed Xcode project matches' "$output"; then
            cat "$output" >&2
            fail "$name: the check did not report the project as matching"
        fi
        return 0
    fi

    if [[ "$status" == "0" ]]; then
        cat "$output" >&2
        fail "$name: the check passed on a project that differs in a file; it has to fail"
    fi
    if ! grep -q 'does not match project.yml' "$output"; then
        cat "$output" >&2
        fail "$name: the check failed for another reason than the project difference"
    fi
    if [[ -n "$expected" ]] && ! grep -q "$expected" "$output"; then
        cat "$output" >&2
        fail "$name: the check did not report the difference in '$expected'"
    fi
}

# 1. The generated project carries an empty directory. That is what XcodeGen
#    2.49.1 leaves behind, and git cannot hold it, so the check failed on an
#    untouched clone.
tree="$workspace/generated-empty-directory"
make_tree "$tree"
stub="$workspace/stub-generated-empty-directory"
write_stub "$stub"
cat >>"$stub/xcodegen" <<'STEP'
# The shared data directory is empty when the project has no shared scheme.
mkdir -p BugNarrator.xcodeproj/xcshareddata
STEP
run_case 'the generated project carries an empty directory' pass "$tree" "$stub" ''

# 2. The working tree carries an empty directory, because a developer ran
#    XcodeGen there. An empty directory counts on neither side.
tree="$workspace/working-tree-empty-directory"
make_tree "$tree"
mkdir -p "$tree/BugNarrator.xcodeproj/xcshareddata"
stub="$workspace/stub-unchanged"
write_stub "$stub"
run_case 'the working tree carries an empty directory' pass "$tree" "$stub" ''

# 3. The generated project carries a real file. A shared scheme is a file, so
#    the check has to fail.
tree="$workspace/generated-extra-file"
make_tree "$tree"
stub="$workspace/stub-generated-extra-file"
write_stub "$stub"
cat >>"$stub/xcodegen" <<'STEP'
# A shared scheme is a real file, so it is a real difference.
mkdir -p BugNarrator.xcodeproj/xcshareddata/schemes
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
    >BugNarrator.xcodeproj/xcshareddata/schemes/BugNarrator.xcscheme
STEP
run_case 'the generated project carries a real file' fail "$tree" "$stub" 'xcshareddata'

# 4. The committed project carries a scheme that the generated project does
#    not have. XcodeGen writes the schemes it knows about and leaves the
#    others out, so a scheme of the committed project that the generator
#    does not write is a real difference and the check has to fail. The
#    scheme is added to the index of the throwaway repository, so it is a
#    file of the committed project and not a file the working tree happens
#    to carry.
tree="$workspace/committed-scheme"
make_tree "$tree"
mkdir -p "$tree/BugNarrator.xcodeproj/xcshareddata/schemes"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
    >"$tree/BugNarrator.xcodeproj/xcshareddata/schemes/BugNarrator.xcscheme"
env -u GIT_DIR -u GIT_WORK_TREE git -C "$tree" add --all
stub="$workspace/stub-generated-without-scheme"
write_stub "$stub"
cat >>"$stub/xcodegen" <<'STEP'
# XcodeGen writes the schemes it knows about; this one is not among them.
rm -f BugNarrator.xcodeproj/xcshareddata/schemes/BugNarrator.xcscheme
# The shared data directory is empty when the project has no shared scheme.
mkdir -p BugNarrator.xcodeproj/xcshareddata
STEP
run_case 'the committed project carries a scheme' fail "$tree" "$stub" 'xcshareddata'

# 5. The generated project changes the content of a file. The check has to
#    fail.
tree="$workspace/generated-changed-file"
make_tree "$tree"
stub="$workspace/stub-generated-changed-file"
write_stub "$stub"
cat >>"$stub/xcodegen" <<'STEP'
# A changed setting in the project file is a real difference.
printf '%s\n' '/* a line the committed project does not have */' \
    >>BugNarrator.xcodeproj/project.pbxproj
STEP
run_case 'the generated project changes a file' fail "$tree" "$stub" 'project.pbxproj'

# 6. The working tree carries a file that git does not track. Xcode writes
#    xcuserdata into the project when it opens it and .gitignore expects
#    that file to be ignored, so the check copied it out of the working tree
#    and reported it as a difference: the check failed on an ordinary
#    checkout, on a clone nobody had changed. A file that is not tracked
#    counts on neither side.
tree="$workspace/working-tree-ignored-file"
make_tree "$tree"
stub="$workspace/stub-unchanged"
write_stub "$stub"
mkdir -p "$tree/BugNarrator.xcodeproj/xcuserdata/fixture.xcuserdatad"
printf '%s\n' 'the state Xcode wrote' \
    >"$tree/BugNarrator.xcodeproj/xcuserdata/fixture.xcuserdatad/UserInterfaceState.xcuserstate"
# The file is ignored rather than merely untracked, so the case is the one
# the repository's own .gitignore describes.
printf '%s\n' 'BugNarrator.xcodeproj/xcuserdata/' >"$tree/.git/info/exclude"
if ! env -u GIT_DIR -u GIT_WORK_TREE git -C "$tree" check-ignore -q \
    'BugNarrator.xcodeproj/xcuserdata/fixture.xcuserdatad/UserInterfaceState.xcuserstate'; then
    fail "the fixture file is not ignored; the case would not test what it says it tests"
fi
run_case 'the working tree carries an ignored file' pass "$tree" "$stub" ''

# 7. The working tree carries an ignored file and a committed change at the
#    same time. The ignored file must not count, so the check still has to
#    fail on the committed change.
tree="$workspace/ignored-file-and-committed-change"
make_tree "$tree"
stub="$workspace/stub-generated-changed-file-ignored-file"
write_stub "$stub"
cat >>"$stub/xcodegen" <<'STEP'
# A changed setting in the project file is a real difference.
printf '%s\n' '/* a line the committed project does not have */' \
    >>BugNarrator.xcodeproj/project.pbxproj
STEP
mkdir -p "$tree/BugNarrator.xcodeproj/xcuserdata/fixture.xcuserdatad"
printf '%s\n' 'the state Xcode wrote' \
    >"$tree/BugNarrator.xcodeproj/xcuserdata/fixture.xcuserdatad/UserInterfaceState.xcuserstate"
printf '%s\n' 'BugNarrator.xcodeproj/xcuserdata/' >"$tree/.git/info/exclude"
run_case 'an ignored file next to a committed change' fail "$tree" "$stub" 'project.pbxproj'

printf 'PASS: the Xcode project sync check fails only on a real file difference\n'
