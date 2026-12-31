#!/usr/bin/env bash
# Local + CI guardrails entry point.
#
# Runs semgrep against the changed files (Docker first, then a locally
# installed `semgrep` on PATH — pip / pipx / Homebrew — as a fallback so cloud
# / phone development sessions without Docker still produce a non-trivial
# signal). Then runs swift-parse-check.sh which is cheap and portable across
# macOS Xcode, Linux swift.org toolchains, and cloud sandboxes.
#
# Status outputs land under artifacts/validation/ so the source of each
# check is visible in CI artifacts:
#   semgrep-status.txt      PASS / NOT RUN with the runner that produced it
#   swift-parse-status.txt  PASS / NOT RUN from swift-parse-check.sh
#   shell-lint-status.txt   PASS / NOT RUN from the shell script lint (see below)
#   python-lint-status.txt  PASS / NOT RUN from ruff over scripts/*.py and local-transcription/*.py
#   doc-identifiers-status.txt  PASS from the owner-identifier documentation audit

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if ! command -v python3 >/dev/null 2>&1; then
  printf 'FAIL: python3 is required to check the product-spec contract\n' >&2
  exit 1
fi
python3 "$ROOT/scripts/sync_product_spec_contract.py" --check
python3 "$ROOT/scripts/check_security_scanner.py"
SEMGREP_IMAGE="$(python3 -c 'import json; print(json.load(open("security/semgrep/lock.json"))["image"])')"
SEMGREP_VERSION="$(python3 -c 'import json; print(json.load(open("security/semgrep/lock.json"))["version"])')"
export SEMGREP_ENABLE_VERSION_CHECK=0
python3 "$ROOT/scripts/check_checkout_credentials.py"

BASE_REF="${AI_VALIDATOR_BASE_REF:-${1:-}}"
if [[ -z "$BASE_REF" && -n "${GITHUB_BASE_REF:-}" ]]; then
  BASE_REF="origin/${GITHUB_BASE_REF}"
fi
if [[ -z "$BASE_REF" ]] && git rev-parse --verify origin/main >/dev/null 2>&1; then
  BASE_REF="origin/main"
fi

VALIDATION_ARTIFACT_DIR="artifacts/validation"
SEMGREP_STATUS_FILE="${VALIDATION_ARTIFACT_DIR}/semgrep-status.txt"
SEMGREP_OUTPUT_FILE="${VALIDATION_ARTIFACT_DIR}/semgrep-output.txt"
LOCAL_TRANSCRIPTION_STATUS_FILE="${VALIDATION_ARTIFACT_DIR}/local-transcription-status.txt"
LOCAL_TRANSCRIPTION_OUTPUT_FILE="${VALIDATION_ARTIFACT_DIR}/local-transcription-output.txt"
EFFORT_LEAK_STATUS_FILE="${VALIDATION_ARTIFACT_DIR}/effort-leak-status.txt"
EFFORT_LEAK_OUTPUT_FILE="${VALIDATION_ARTIFACT_DIR}/effort-leak-output.txt"
REPO_DOCS_STATUS_FILE="${VALIDATION_ARTIFACT_DIR}/repo-docs-status.txt"
DOC_IDENTIFIERS_STATUS_FILE="${VALIDATION_ARTIFACT_DIR}/doc-identifiers-status.txt"
DOC_IDENTIFIERS_OUTPUT_FILE="${VALIDATION_ARTIFACT_DIR}/doc-identifiers-output.txt"
SHELLCHECK_STATUS_FILE="${VALIDATION_ARTIFACT_DIR}/shell-lint-status.txt"
RUFF_STATUS_FILE="${VALIDATION_ARTIFACT_DIR}/python-lint-status.txt"
REPO_DOCS_OUTPUT_FILE="${VALIDATION_ARTIFACT_DIR}/repo-docs-output.txt"
mkdir -p "$VALIDATION_ARTIFACT_DIR"
rm -f \
  "$SEMGREP_STATUS_FILE" \
  "$SEMGREP_OUTPUT_FILE" \
  "$LOCAL_TRANSCRIPTION_STATUS_FILE" \
  "$LOCAL_TRANSCRIPTION_OUTPUT_FILE" \
  "$EFFORT_LEAK_STATUS_FILE" \
  "$EFFORT_LEAK_OUTPUT_FILE" \
  "$REPO_DOCS_STATUS_FILE" \
  "$REPO_DOCS_OUTPUT_FILE" \
  "$DOC_IDENTIFIERS_STATUS_FILE" \
  "$DOC_IDENTIFIERS_OUTPUT_FILE" \
  "${VALIDATION_ARTIFACT_DIR}/plaintext-tables-status.txt" \
  "$SHELLCHECK_STATUS_FILE" \
  "$RUFF_STATUS_FILE"

should_skip_semgrep_target() {
  local target="$1"

  case "$target" in
    tools/validators/*|security/semgrep/*)
      return 0
      ;;
  esac

  return 1
}

if [[ "${VALIDATE_SKIP_CHANGED_FILES_SELF_CHECK:-0}" != "1" ]]; then
  # The scan list below depends on this helper failing closed, so check it
  # before spending a Semgrep run on it. The check is required, not optional:
  # a missing or non-executable check would silently drop the guarantee.
  if [[ ! -x "$ROOT/scripts/check-changed-files.sh" ]]; then
    printf 'FAIL: scripts/check-changed-files.sh is missing or not executable\n' >&2
    exit 1
  fi
  if ! "$ROOT/scripts/check-changed-files.sh"; then
    exit 1
  fi
fi

# The version bump must refuse to run on a dirty tree and must replace the
# files it writes rather than truncate them in place. The gate runs the real
# script against a throwaway tree, so the behaviour cannot rot back.
# The shared plaintext-endpoint tables are read by both ports. A row that is
# edited fails on both, but a row that is deleted fails on neither, so the
# contract that says which rows have to be there lives in one place and runs
# on every pull request.
if [[ ! -x "$ROOT/scripts/check-plaintext-endpoint-tables.py" ]]; then
  printf 'FAIL: scripts/check-plaintext-endpoint-tables.py is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-plaintext-endpoint-tables.py"; then
  exit 1
fi
# Echoed, like the other checks: a check that only writes a status file leaves
# no trace in the log.
printf 'PASS: the shared plaintext-endpoint tables keep their rows\n' \
  | tee "${VALIDATION_ARTIFACT_DIR}/plaintext-tables-status.txt"

if [[ ! -x "$ROOT/scripts/check-version-bump-guard.sh" ]]; then
  printf 'FAIL: scripts/check-version-bump-guard.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-version-bump-guard.sh"; then
  exit 1
fi

# The bump keeps one changelog section per version. A version that is bumped
# twice - a rebuilt release takes the next build number and keeps its
# marketing version - must not write a second section for the same release.
if [[ ! -x "$ROOT/scripts/check-version-bump-changelog.sh" ]]; then
  printf 'FAIL: scripts/check-version-bump-changelog.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-version-bump-changelog.sh"; then
  exit 1
fi

# The XcodeGen version is pinned, so the Xcode project is generated by the
# same tool everywhere and a release does not depend on which XcodeGen a
# machine happens to have.
if [[ ! -x "$ROOT/scripts/check_xcodegen_version.sh" ]]; then
  printf 'FAIL: scripts/check_xcodegen_version.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check_xcodegen_version.sh"; then
  exit 1
fi

# The committed Xcode project has to be the one project.yml generates.
if [[ ! -x "$ROOT/scripts/check_xcodeproj_sync.sh" ]]; then
  printf 'FAIL: scripts/check_xcodeproj_sync.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check_xcodeproj_sync.sh"; then
  exit 1
fi

# The sync check has to fail on a real difference only. XcodeGen writes an
# empty xcshareddata directory into the project it generates, and git cannot
# hold an empty directory, so the check used to report that directory as a
# difference and fail on a clone nobody had changed.
if [[ ! -x "$ROOT/scripts/check-xcodeproj-sync-gate.sh" ]]; then
  printf 'FAIL: scripts/check-xcodeproj-sync-gate.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-xcodeproj-sync-gate.sh"; then
  exit 1
fi

# The release environment gate and the `environment:` key of the release jobs
# have to name the same environment: a drifted name would check one
# environment while the release deployed to another. The check is required,
# not optional, for the same reason as the one above.
if [[ ! -x "$ROOT/scripts/check-release-environment-wiring.sh" ]]; then
  printf 'FAIL: scripts/check-release-environment-wiring.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-release-environment-wiring.sh"; then
  exit 1
fi

# The wiring check proves that the gate is wired up, not that it decides
# correctly. This one drives the gate against the recorded responses the
# environment API can answer with, so the gate cannot rot into a script that
# always says yes. It is required for the same reason as the two above.
if [[ ! -x "$ROOT/scripts/check-release-environment-gate.sh" ]]; then
  printf 'FAIL: scripts/check-release-environment-gate.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-release-environment-gate.sh"; then
  exit 1
fi

# Build the changed-files target list, or fall back to scanning the whole
# tree when there is no base ref available (e.g. first push of a branch).
#
# The list is captured with an explicit error check. Inside a process
# substitution git's exit status was discarded, so a stale, missing or
# unrelated base ref produced an empty list and this script reported a green
# "no scannable changed files" PASS while the scanner had looked at nothing.
SEMGREP_TARGETS=()
if [[ -n "$BASE_REF" ]]; then
  CHANGED_FILES=""
  if ! CHANGED_FILES="$("$ROOT/scripts/changed-files.sh" "$BASE_REF")"; then
    printf 'FAIL: could not diff against %s; refusing to report a clean scan\n' "$BASE_REF" >&2
    exit 1
  fi
  while IFS= read -r target; do
    [[ -n "$target" ]] || continue
    [[ -f "$target" ]] || continue
    should_skip_semgrep_target "$target" && continue
    SEMGREP_TARGETS+=("$target")
  done <<<"$CHANGED_FILES"
fi

# Returns 0 on semgrep pass, 1 on semgrep findings, 2 on "runner unavailable".
run_semgrep_docker() {
  if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    return 2
  fi

  # Some Docker hosts cannot see this checkout path. Probe the mounted
  # snapshot before treating a missing container path as a scanner failure.
  local probe_status
  if docker run --rm -v "${ROOT}":/src -w /src --entrypoint /bin/sh \
    "$SEMGREP_IMAGE" -c 'test -f /src/security/semgrep/rules.yaml || exit 86' \
    >"$SEMGREP_OUTPUT_FILE" 2>&1; then
    :
  else
    probe_status=$?
    if [[ "$probe_status" == 86 ]]; then
      return 2
    fi
    return 1
  fi

  if docker run --rm -v "${ROOT}":/src -w /src -e SEMGREP_APP_TOKEN -e SEMGREP_ENABLE_VERSION_CHECK=0 \
    "$SEMGREP_IMAGE" semgrep scan --config=security/semgrep/rules.yaml --metrics=off --disable-version-check --error "$@" \
    >"$SEMGREP_OUTPUT_FILE" 2>&1; then
    return 0
  fi
  return 1
}

semgrep_docker_root_unavailable() {
  [[ -f "$SEMGREP_OUTPUT_FILE" ]] || return 1
  grep -Fq 'Invalid scanning root:' "$SEMGREP_OUTPUT_FILE"
}

run_semgrep_local() {
  if ! command -v semgrep >/dev/null 2>&1; then
    return 2
  fi

  if [[ "$(semgrep --version 2>/dev/null)" != "$SEMGREP_VERSION" ]]; then
    printf 'FAIL: local semgrep must be version %s\n' "$SEMGREP_VERSION" >"$SEMGREP_OUTPUT_FILE"
    return 1
  fi
  if semgrep scan --config=security/semgrep/rules.yaml --metrics=off --disable-version-check --error "$@" >"$SEMGREP_OUTPUT_FILE" 2>&1; then
    return 0
  fi
  return 1
}

if [[ ${#SEMGREP_TARGETS[@]} -eq 0 && -n "$BASE_REF" ]]; then
  printf 'PASS: no scannable changed files for semgrep\n' | tee "$SEMGREP_STATUS_FILE"
else
  if [[ ${#SEMGREP_TARGETS[@]} -eq 0 ]]; then
    SEMGREP_TARGETS=(.)
  fi

  semgrep_outcome="unknown"
  set +e
  run_semgrep_docker "${SEMGREP_TARGETS[@]}"
  docker_status=$?
  set -e

  case "$docker_status" in
    0)
      printf 'PASS: semgrep completed successfully via docker\n' >"$SEMGREP_STATUS_FILE"
      semgrep_outcome="pass"
      ;;
    1)
      if semgrep_docker_root_unavailable; then
        printf 'WARN: docker semgrep could not see repo path %s; trying local semgrep on PATH\n' "$ROOT" >&2
        set +e
        run_semgrep_local "${SEMGREP_TARGETS[@]}"
        local_status=$?
        set -e

        case "$local_status" in
          0)
            printf 'PASS: docker semgrep could not see repo path %s; local semgrep on PATH completed successfully\n' "$ROOT" \
              >"$SEMGREP_STATUS_FILE"
            semgrep_outcome="pass"
            ;;
          1)
            cat "$SEMGREP_OUTPUT_FILE" >&2
            exit 1
            ;;
          *)
            printf 'NOT RUN: docker semgrep could not see repo path %s, and no local semgrep on PATH is available\n' "$ROOT" \
              >"$SEMGREP_STATUS_FILE"
            cat "$SEMGREP_STATUS_FILE" >&2
            exit 1
            ;;
        esac
      else
        cat "$SEMGREP_OUTPUT_FILE" >&2
        exit 1
      fi
      ;;
    *)
      set +e
      run_semgrep_local "${SEMGREP_TARGETS[@]}"
      local_status=$?
      set -e

      case "$local_status" in
        0)
          printf 'PASS: semgrep completed successfully via local PATH\n' >"$SEMGREP_STATUS_FILE"
          semgrep_outcome="pass"
          ;;
        1)
          cat "$SEMGREP_OUTPUT_FILE" >&2
          exit 1
          ;;
        *)
          printf 'NOT RUN: neither docker nor a local semgrep on PATH is available\n' >"$SEMGREP_STATUS_FILE"
          cat "$SEMGREP_STATUS_FILE" >&2
          exit 1
          ;;
      esac
      ;;
  esac
  # The status file alone is invisible: CI neither prints nor uploads
  # .validation-artifacts, so a "NOT RUN" scan looked identical to a clean one
  # in every log. Echo it like the other checks do (#1012).
  cat "$SEMGREP_STATUS_FILE"
  : "$semgrep_outcome"
fi

# The version contract: VERSION, project.yml and the latest released heading
# have to agree. Only the release-time scripts compared them, so a drift was
# found while a release was being cut rather than on the push that caused it,
# and CI reported green while the version contract was broken.
#
# The gate proves by running that the validation fails when the check fails.
# It therefore sits after the diff step: a validation with an unresolvable
# base ref has to fail at the diff step first, and a gate before it would
# change what that failure looks like. The nested validation the gate runs
# uses HEAD as its base ref, so it scans no files and reaches the gate in a
# couple of seconds.
if [[ ! -x "$ROOT/scripts/check-version-consistency-gate.sh" ]]; then
  printf 'FAIL: scripts/check-version-consistency-gate.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-version-consistency-gate.sh"; then
  exit 1
fi

# The watchdog's tree walk and the depth marker's parsing are what make the
# gate's own claims true, so their hardening is pinned here: the walk leaves
# nothing alive even under a forking tree, a missing pgrep fails the gate
# instead of weakening the walk, and a malformed depth marker fails with the
# gate's own failure line.
if [[ ! -x "$ROOT/scripts/check-version-gate-hardening.sh" ]]; then
  printf 'FAIL: scripts/check-version-gate-hardening.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-version-gate-hardening.sh"; then
  exit 1
fi

# The built app, not the project file, is what says what version shipped, so
# the guard that compares them is pinned here: build_dmg.sh has to run the
# comparison on the bundle after xcodebuild and before signing, or a stale
# project.pbxproj is signed and notarized as the wrong release. The
# comparison takes its values as arguments, so the cases run without macOS.
if [[ ! -x "$ROOT/scripts/check-built-app-version-gate.sh" ]]; then
  printf 'FAIL: scripts/check-built-app-version-gate.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-built-app-version-gate.sh"; then
  exit 1
fi

# The Swift parse gate has to parse the test sources as well as the product
# sources. It is the fast feedback loop, and a syntax error in a test file
# used to pass it and was only found by the full build, which is slower and
# runs in CI.
if [[ ! -x "$ROOT/scripts/check-swift-parse-gate.sh" ]]; then
  printf 'FAIL: scripts/check-swift-parse-gate.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-swift-parse-gate.sh"; then
  exit 1
fi

# Always run the cloud-portable Swift parse check. It self-skips with a clean
# exit when no Swift toolchain is available, and fails the build only on
# syntax errors — never on missing toolchains or missing imports.
#
# The parse check writes its result to the status file and prints nothing
# itself, so a NOT RUN used to be invisible in the log and looked exactly like
# a clean run — the same defect the other statuses were fixed for (#1012).
# Echoing the status makes the outcome visible wherever the log is read, and
# the failing case is echoed before the validation stops, so the reason is in
# the log too and not only in the artifacts directory.
if ! "${ROOT}/scripts/swift-parse-check.sh"; then
    cat "${VALIDATION_ARTIFACT_DIR}/swift-parse-status.txt" >&2
    exit 1
fi
cat "${VALIDATION_ARTIFACT_DIR}/swift-parse-status.txt"

# The board audit talks to the live GitHub board, so it cannot be part of a
# hermetic merge gate: a board hiccup or a mislabeled issue would fail every
# open PR and train reviewers to read red as noise (#962). CI runs it in its own
# advisory job. It still runs by default here, so local validation is unchanged.
if [[ "${VALIDATE_SKIP_BOARD_AUDIT:-0}" == "1" ]]; then
  printf 'SKIPPED: board-state audit not run (VALIDATE_SKIP_BOARD_AUDIT=1); it runs as an advisory CI job\n' \
    >"$EFFORT_LEAK_STATUS_FILE"
elif [[ -x "$ROOT/scripts/effort-leak-audit.sh" ]]; then
  if "$ROOT/scripts/effort-leak-audit.sh" >"$EFFORT_LEAK_OUTPUT_FILE" 2>&1; then
    if grep -q '^PASS:' "$EFFORT_LEAK_OUTPUT_FILE"; then
      printf 'PASS: effort-leak audit found no duplicate, blocked-active, or unlinkable PR state\n' \
        >"$EFFORT_LEAK_STATUS_FILE"
    else
      head -n 1 "$EFFORT_LEAK_OUTPUT_FILE" \
        >"$EFFORT_LEAK_STATUS_FILE"
    fi
  else
    cat "$EFFORT_LEAK_OUTPUT_FILE" >&2
    exit 1
  fi
fi

if [[ -x "$ROOT/scripts/repo-docs-audit.sh" ]]; then
  if "$ROOT/scripts/repo-docs-audit.sh" >"$REPO_DOCS_OUTPUT_FILE" 2>&1; then
    printf 'PASS: repository docs still name canonical local validation commands\n' \
      >"$REPO_DOCS_STATUS_FILE"
  else
    cat "$REPO_DOCS_OUTPUT_FILE" >&2
    exit 1
  fi
fi

# The published documentation must not carry the owner's notarization
# identifiers: this repository is public, and a team ID, a keychain profile
# name, a password-manager item name and an Apple ID together point at exactly
# which credentials to go after (#1275). The check reads the values from the
# machine-local signing settings, and this repository holds no copy of them, so
# it falls back to a shape check on the published surface when this machine
# has no settings.
if [[ ! -x "$ROOT/scripts/check-doc-identifiers.sh" ]]; then
  printf 'FAIL: scripts/check-doc-identifiers.sh is missing or not executable\n' >&2
  exit 1
fi
if ! "$ROOT/scripts/check-doc-identifiers.sh" >"$DOC_IDENTIFIERS_OUTPUT_FILE" 2>&1; then
  cat "$DOC_IDENTIFIERS_OUTPUT_FILE" >&2
  exit 1
fi
# Echoed, not only written to the status file: CI neither prints nor uploads
# the artifacts directory, so a check that only writes a status file leaves no
# trace in the log (#1012).
printf 'PASS: the published surface carries no owner notarization identifiers\n' \
  | tee "$DOC_IDENTIFIERS_STATUS_FILE"

if [[ -x "$ROOT/scripts/check-agent-rules-sync.sh" ]]; then
  if ! "$ROOT/scripts/check-agent-rules-sync.sh"; then
    exit 1
  fi
fi

# Shell scripts gate the release path — build_dmg.sh signs and notarizes, and
# build_standalone.sh produces the Parakeet artifact — yet nothing linted them.
# Mirror the semgrep contract: a missing tool is reported as NOT RUN on stdout,
# never silently as a pass (#1031 is why).
SHELL_TARGETS=()
# The listing is captured with an explicit error check: find's exit status was
# discarded inside the process substitution, so a failed listing looked like
# "no shell scripts found to lint" and the gate passed without linting.
SHELL_FILES=""
if ! SHELL_FILES="$(find "$ROOT/scripts" "$ROOT/local-transcription" -maxdepth 1 -name '*.sh' -type f 2>&1 | sort)"; then
  printf 'FAIL: could not list the shell scripts to lint: %s\n' "$SHELL_FILES" >&2
  exit 1
fi
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  SHELL_TARGETS+=("$f")
done <<<"$SHELL_FILES"
if [[ ${#SHELL_TARGETS[@]} -eq 0 ]]; then
  printf 'PASS: no shell scripts found to lint\n' | tee "$SHELLCHECK_STATUS_FILE"
elif command -v shellcheck >/dev/null 2>&1; then
  if shellcheck --severity=info "${SHELL_TARGETS[@]}"; then
    printf 'PASS: shellcheck clean at info severity across %d script(s)\n' "${#SHELL_TARGETS[@]}" \
      | tee "$SHELLCHECK_STATUS_FILE"
  else
    printf 'FAIL: shellcheck reported findings at info severity or above\n' | tee "$SHELLCHECK_STATUS_FILE" >&2
    exit 1
  fi
else
  printf 'NOT RUN: shellcheck is not on PATH; %d shell script(s) were not linted\n' "${#SHELL_TARGETS[@]}" \
    | tee "$SHELLCHECK_STATUS_FILE"
fi

# Python scripts: same contract as the shell gate. Bug-class rules only (see
# ruff.toml); a missing tool is NOT RUN on stdout, never a silent pass.
PY_TARGETS=()
# Same explicit error check as the shell listing above: a failed listing must
# not read as "no Python scripts found to lint".
PY_FILES=""
if ! PY_FILES="$(find "$ROOT/scripts" "$ROOT/local-transcription" -maxdepth 1 -name '*.py' -type f 2>&1 | sort)"; then
  printf 'FAIL: could not list the Python scripts to lint: %s\n' "$PY_FILES" >&2
  exit 1
fi
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  PY_TARGETS+=("$f")
done <<<"$PY_FILES"
if [[ ${#PY_TARGETS[@]} -eq 0 ]]; then
  printf 'PASS: no Python scripts found to lint\n' | tee "$RUFF_STATUS_FILE"
elif command -v ruff >/dev/null 2>&1; then
  if ruff check --config "$ROOT/ruff.toml" "${PY_TARGETS[@]}"; then
    printf 'PASS: ruff clean (pyflakes rules) across %d script(s)\n' "${#PY_TARGETS[@]}" | tee "$RUFF_STATUS_FILE"
  else
    printf 'FAIL: ruff reported findings\n' | tee "$RUFF_STATUS_FILE" >&2
    exit 1
  fi
else
  printf 'NOT RUN: ruff is not on PATH; %d Python script(s) were not linted\n' "${#PY_TARGETS[@]}" | tee "$RUFF_STATUS_FILE"
fi

# Hermetic (zero network/docker calls) and fast, so it belongs in the blocking
# path. It was written for OPS-004, wired into CI, then orphaned when 1b8f3e2
# removed that wiring in May — leaving a working gate referenced by nothing
# (#1012).
if [[ -x "$ROOT/scripts/accessibility_regression_check.sh" ]]; then
  if ! "$ROOT/scripts/accessibility_regression_check.sh"; then
    exit 1
  fi
fi

if [[ -x "$ROOT/scripts/sync_site_docs.py" ]] && command -v python3 >/dev/null 2>&1; then
  if ! python3 "$ROOT/scripts/sync_site_docs.py" --check; then
    exit 1
  fi
fi

if [[ -f "$ROOT/local-transcription/server.py" ]]; then
  if command -v python3 >/dev/null 2>&1; then
    if ! python3 -m py_compile \
      "$ROOT/local-transcription/server.py" \
      "$ROOT/local-transcription/test_server.py" \
      >"$LOCAL_TRANSCRIPTION_OUTPUT_FILE" 2>&1; then
      cat "$LOCAL_TRANSCRIPTION_OUTPUT_FILE" >&2
      printf 'FAIL: local transcription server syntax check failed\n' | tee "$LOCAL_TRANSCRIPTION_STATUS_FILE" >&2
      exit 1
    fi
  else
    printf 'NOT RUN: python3 is not available for local transcription syntax checks\n' \
      >"$LOCAL_TRANSCRIPTION_STATUS_FILE"
    exit 0
  fi

  # Interpreter resolution: the repo venv when present (developer machines),
  # otherwise any python3 that already has the server's runtime deps (CI installs
  # requirements.txt minus the Apple-only parakeet-mlx; server.py imports that
  # lazily). Neither available is NOT RUN, printed to stdout like the other
  # gates — it used to be recorded as PASS in the status file only, so CI
  # skipped all 16 tests while looking green.
  local_transcription_python="$ROOT/local-transcription/venv/bin/python"
  # The probe must cover every import `server.py` needs at load time: a
  # python3 with fastapi but without python-multipart passes a narrower probe
  # and then fails inside FastAPI's Form() setup, which is a FAIL, not NOT RUN.
  if [[ ! -x "$local_transcription_python" ]] && python3 -c 'import fastapi, uvicorn, python_multipart' >/dev/null 2>&1; then
    local_transcription_python="$(command -v python3)"
  fi
  if [[ -x "$local_transcription_python" ]]; then
    if "$local_transcription_python" -m unittest discover \
      -s "$ROOT/local-transcription" \
      -p 'test_*.py' \
      >>"$LOCAL_TRANSCRIPTION_OUTPUT_FILE" 2>&1; then
      # Surface the count: CI does not upload the output file, so without this
      # a green job proves only "exit 0", not that any tests ran.
      printf 'PASS: local transcription server syntax and unit checks passed (%s; %s)\n' \
        "$local_transcription_python" \
        "$(grep -E '^Ran [0-9]+ tests?' "$LOCAL_TRANSCRIPTION_OUTPUT_FILE" | tail -1)" \
        | tee "$LOCAL_TRANSCRIPTION_STATUS_FILE"
    else
      cat "$LOCAL_TRANSCRIPTION_OUTPUT_FILE" >&2
      printf 'FAIL: local transcription server unit checks failed\n' | tee "$LOCAL_TRANSCRIPTION_STATUS_FILE" >&2
      exit 1
    fi
  else
    printf 'NOT RUN: local transcription unit checks skipped; syntax checks passed but no interpreter has fastapi+uvicorn+python-multipart (create local-transcription/venv or pip install -r local-transcription/requirements.txt)\n' \
      | tee "$LOCAL_TRANSCRIPTION_STATUS_FILE"
  fi
fi
