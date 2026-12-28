#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_PATH="${PROJECT_PATH:-$ROOT_DIR/BugNarrator.xcodeproj}"
SCHEME="${SCHEME:-BugNarrator}"
CONFIGURATION="${CONFIGURATION:-Release}"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$ROOT_DIR/build/DerivedData}"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/dist}"
STAGING_DIR="${STAGING_DIR:-$ROOT_DIR/build/dmg-staging}"
HOST_ARCH="$(uname -m)"
MACOS_DESTINATION="${MACOS_DESTINATION:-platform=macOS,arch=$HOST_ARCH}"
CODE_SIGNING_ALLOWED="${CODE_SIGNING_ALLOWED:-NO}"
CODE_SIGN_STYLE="${CODE_SIGN_STYLE:-Automatic}"
# The signing and notarization settings are the owner's Apple account, team and
# keychain profile. This repository is public, so no value of theirs lives in
# it: the canonical copy is the machine-local file named by
# BUGNARRATOR_SIGNING_ENV (default ~/.config/bug-narrator/signing.env), which
# is untracked and outside the tree, and the environment overrides it. Read
# them from there; nothing below holds a value, so nothing below can publish
# one.
# shellcheck source=scripts/signing-settings.sh
. "$ROOT_DIR/scripts/signing-settings.sh"
DEFAULT_DEVELOPMENT_TEAM="$(bugnarrator_signing_setting BUGNARRATOR_DEVELOPMENT_TEAM)"
DEFAULT_NOTARY_PROFILE="$(bugnarrator_signing_setting BUGNARRATOR_NOTARY_PROFILE)"
CANONICAL_NOTARY_APPLE_ID="$(bugnarrator_signing_setting BUGNARRATOR_NOTARY_APPLE_ID)"
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-$DEFAULT_DEVELOPMENT_TEAM}"
# The Team ID a Developer ID-signed build MUST carry. Defaults to the canonical
# BugNarrator team; override only to intentionally sign under a different team.
EXPECTED_SIGNING_TEAM="${EXPECTED_SIGNING_TEAM:-$DEFAULT_DEVELOPMENT_TEAM}"
CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-}"
OTHER_CODE_SIGN_FLAGS="${OTHER_CODE_SIGN_FLAGS:-}"
ALLOW_PROVISIONING_UPDATES="${ALLOW_PROVISIONING_UPDATES:-NO}"
# Fail-closed switch for anything destined for GitHub Releases (#963). Off by
# default so local unsigned dev builds keep working unchanged; the documented
# publish path sets it, and with it set an unsigned, unnotarized, or
# dirty-tree artifact cannot be produced at all.
PUBLIC_RELEASE="${PUBLIC_RELEASE:-NO}"
NOTARIZE="${NOTARIZE:-NO}"
NOTARY_PROFILE="${NOTARY_PROFILE:-$DEFAULT_NOTARY_PROFILE}"
ALLOW_NOTARIZATION_FAILURE="${ALLOW_NOTARIZATION_FAILURE:-NO}"
ENTITLEMENTS_PATH="${ENTITLEMENTS_PATH:-$ROOT_DIR/Resources/BugNarrator.entitlements}"
# Provenance, recorded for every build so a DMG can be tied back to a commit.
# Previously nothing in the artifact identified what it was built from, so a
# stray uncommitted change could ship inside a notarized release undetectably.
RELEASE_COMMIT="$(git -C "$ROOT_DIR" rev-parse HEAD 2>/dev/null || echo "unknown")"
RELEASE_TAG="$(git -C "$ROOT_DIR" describe --exact-match --tags HEAD 2>/dev/null || echo "")"
if [[ -n "$(git -C "$ROOT_DIR" status --porcelain 2>/dev/null)" ]]; then
    RELEASE_TREE_STATE="dirty"
else
    RELEASE_TREE_STATE="clean"
fi

if [[ "$PUBLIC_RELEASE" == "YES" ]]; then
    if [[ "$RELEASE_TREE_STATE" != "clean" ]]; then
        echo "error: PUBLIC_RELEASE=YES requires a clean working tree; uncommitted changes would ship inside a notarized artifact with nothing recording them." >&2
        git -C "$ROOT_DIR" status --porcelain >&2
        exit 1
    fi

    if [[ "$RELEASE_COMMIT" == "unknown" ]]; then
        echo "error: PUBLIC_RELEASE=YES requires a git checkout so the artifact can be tied to a commit." >&2
        exit 1
    fi

    if [[ -z "$RELEASE_TAG" ]]; then
        echo "error: PUBLIC_RELEASE=YES requires HEAD to be exactly on a tag, so a download can be tied to a release." >&2
        echo "hint: tag the release commit first, or build without PUBLIC_RELEASE for an internal artifact." >&2
        exit 1
    fi

    if [[ "$CODE_SIGNING_ALLOWED" != "YES" ]]; then
        echo "error: PUBLIC_RELEASE=YES requires CODE_SIGNING_ALLOWED=YES. The default is NO, which produced unsigned artifacts indistinguishable from signed ones downstream." >&2
        exit 1
    fi

    # The signing settings live outside this repository, so a release build on
    # a machine that does not have them cannot be signed at all. Say that
    # plainly instead of producing an unsigned artifact.
    if [[ -z "$DEFAULT_DEVELOPMENT_TEAM" || -z "$DEFAULT_NOTARY_PROFILE" || -z "$CANONICAL_NOTARY_APPLE_ID" ]]; then
        echo "error: PUBLIC_RELEASE=YES needs the signing settings, and none were found." >&2
        echo "hint: set BUGNARRATOR_DEVELOPMENT_TEAM, BUGNARRATOR_NOTARY_PROFILE and BUGNARRATOR_NOTARY_APPLE_ID in the environment, or in $BUGNARRATOR_SIGNING_ENV (one NAME=\"value\" per line; an unquoted value, an export prefix and spaces around the = are accepted too)." >&2
        exit 1
    fi

    if [[ "$NOTARIZE" != "YES" ]]; then
        echo "error: PUBLIC_RELEASE=YES requires NOTARIZE=YES." >&2
        exit 1
    fi

    if [[ "$ALLOW_NOTARIZATION_FAILURE" == "YES" ]]; then
        echo "error: ALLOW_NOTARIZATION_FAILURE=YES cannot be combined with PUBLIC_RELEASE=YES — that combination is exactly how an unnotarized DMG reaches users." >&2
        exit 1
    fi
fi

VOLUME_NAME="${VOLUME_NAME:-BugNarrator}"
APP_NAME="${APP_NAME:-BugNarrator}"
BACKGROUND_DIR_NAME=".background"
BACKGROUND_IMAGE_NAME="dmg-background.png"
BACKGROUND_RENDER_SCRIPT="${BACKGROUND_RENDER_SCRIPT:-$ROOT_DIR/scripts/render_dmg_background.swift}"
DMGBUILD_PYTHON_BIN="${DMGBUILD_PYTHON_BIN:-$ROOT_DIR/build/dmg-venv/bin/python}"
DMGBUILD_SETTINGS_PATH="${DMGBUILD_SETTINGS_PATH:-$ROOT_DIR/scripts/dmgbuild_settings.py}"
DMG_WINDOW_LEFT="${DMG_WINDOW_LEFT:-180}"
DMG_WINDOW_TOP="${DMG_WINDOW_TOP:-120}"
DMG_WINDOW_WIDTH="${DMG_WINDOW_WIDTH:-680}"
DMG_WINDOW_HEIGHT="${DMG_WINDOW_HEIGHT:-420}"
DMG_ICON_SIZE="${DMG_ICON_SIZE:-148}"
DMG_TEXT_SIZE="${DMG_TEXT_SIZE:-16}"
DMG_APP_ICON_X="${DMG_APP_ICON_X:-170}"
DMG_APP_ICON_Y="${DMG_APP_ICON_Y:-190}"
DMG_APPLICATIONS_ICON_X="${DMG_APPLICATIONS_ICON_X:-510}"
DMG_APPLICATIONS_ICON_Y="${DMG_APPLICATIONS_ICON_Y:-190}"
REQUIRE_RELEASE_SMOKE_TEST="${REQUIRE_RELEASE_SMOKE_TEST:-YES}"
RUN_STARTUP_KEYCHAIN_SMOKE="${RUN_STARTUP_KEYCHAIN_SMOKE:-YES}"
RELEASE_SMOKE_TEST_SCRIPT="${RELEASE_SMOKE_TEST_SCRIPT:-$ROOT_DIR/scripts/release_smoke_test.sh}"
MANUAL_DISTRIBUTION_SIGNING="NO"
VERIFY_MOUNTPOINT=""
VERIFY_DEVICE=""

detach_attachment() {
    local target="$1"
    local mountpoint="$2"

    if [[ -n "$target" || -n "$mountpoint" ]]; then
        if [[ -z "$target" ]]; then
            target="$mountpoint"
        fi

        if [[ -n "$mountpoint" && -d "$mountpoint" ]] && grep -Fq "on $mountpoint " <<<"$(mount)"; then
            for _ in 1 2 3; do
                if hdiutil detach "$target" -quiet >/dev/null 2>&1; then
                    break
                fi
                sleep 1
            done

            if grep -Fq "on $mountpoint " <<<"$(mount)"; then
                hdiutil detach "$target" -force -quiet >/dev/null 2>&1 || true
                sleep 1
            fi
        fi
    fi

    if [[ -n "$mountpoint" && -d "$mountpoint" ]]; then
        rmdir "$mountpoint" 2>/dev/null || true
    fi
}

cleanup_mountpoints() {
    detach_attachment "$VERIFY_DEVICE" "$VERIFY_MOUNTPOINT"
}

ensure_dmgbuild_python() {
    local dmgbuild_venv_dir

    dmgbuild_venv_dir="$(dirname "$(dirname "$DMGBUILD_PYTHON_BIN")")"

    if [[ ! -x "$DMGBUILD_PYTHON_BIN" ]]; then
        if ! command -v python3 >/dev/null 2>&1; then
            echo "error: python3 is required to bootstrap dmgbuild at $DMGBUILD_PYTHON_BIN" >&2
            exit 1
        fi

        echo "Bootstrapping dmgbuild virtualenv at $dmgbuild_venv_dir..."
        python3 -m venv "$dmgbuild_venv_dir"
    fi

    if ! "$DMGBUILD_PYTHON_BIN" -c 'import dmgbuild' >/dev/null 2>&1; then
        echo "Installing dmgbuild into $DMGBUILD_PYTHON_BIN..."
        "$DMGBUILD_PYTHON_BIN" -m pip install --upgrade pip >/dev/null
        "$DMGBUILD_PYTHON_BIN" -m pip install dmgbuild >/dev/null
    fi
}

verify_notarization_access() {
    local notarization_check_output
    local notarization_check_status

    set +e
    notarization_check_output="$(xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" --output-format json 2>&1)"
    notarization_check_status=$?
    set -e

    if [[ "$notarization_check_status" -ne 0 ]]; then
        printf '%s\n' "$notarization_check_output" >&2
        echo "error: notarization preflight failed before building release artifacts." >&2

        if [[ "$notarization_check_output" == *"required agreement is missing or has expired"* ]]; then
            echo "error: Apple Developer Program agreements must be accepted before BugNarrator can be notarized for distribution." >&2
        fi

        echo "hint: canonical BugNarrator notarization is configured through BUGNARRATOR_NOTARY_APPLE_ID, BUGNARRATOR_DEVELOPMENT_TEAM and BUGNARRATOR_NOTARY_PROFILE (environment, or $BUGNARRATOR_SIGNING_ENV)." >&2
        echo "hint: resolve the Apple notarization account problem first, or rerun with NOTARIZE=NO for a non-distributable signed-only internal build." >&2
        exit 1
    fi
}

# The DMG container itself was never signed — only the app inside it was, then
# the image was notarized and stapled. `codesign -dv` on a shipped 1.0.41 DMG
# reported "not signed at all" (#963). Notarization is not a container
# signature, and Gatekeeper treats them differently.
sign_dmg_container() {
    local dmg_path="$1"

    if [[ "$CODE_SIGNING_ALLOWED" != "YES" || -z "$CODE_SIGN_IDENTITY" ]]; then
        return 0
    fi

    echo "Signing DMG container with '$CODE_SIGN_IDENTITY'..."
    codesign --force --sign "$CODE_SIGN_IDENTITY" --timestamp "$dmg_path"
    codesign --verify --strict --verbose=2 "$dmg_path"
}

write_release_artifacts() {
    cp "$VERSIONED_DMG_PATH" "$STABLE_DMG_PATH"

    (
        cd "$OUTPUT_DIR"
        shasum -a 256 "$VERSIONED_DMG_NAME" >"$(basename "$VERSIONED_DMG_CHECKSUM_PATH")"
        shasum -a 256 "$STABLE_DMG_NAME" >"$(basename "$STABLE_DMG_CHECKSUM_PATH")"
    )

    # Provenance travels with the artifact so a download can be tied to a commit
    # and a tag without trusting the uploader's memory (#963).
    {
        echo "app: $APP_NAME"
        echo "version: $VERSION"
        echo "build: $BUILD_NUMBER"
        echo "commit: $RELEASE_COMMIT"
        echo "tag: ${RELEASE_TAG:-<none>}"
        echo "tree_state: $RELEASE_TREE_STATE"
        echo "public_release: $PUBLIC_RELEASE"
        echo "code_signing_allowed: $CODE_SIGNING_ALLOWED"
        echo "signing_authority: ${SIGNING_AUTHORITY:-<unsigned>}"
        echo "notarized: $NOTARIZE"
        echo "built_by: $(uname -s) $(uname -m)"
    } >"$RELEASE_PROVENANCE_PATH"
}

emit_release_summary() {
    echo "Built $APP_NAME $VERSION ($BUILD_NUMBER)"
    if [[ -n "$SIGNING_AUTHORITY" ]]; then
        echo "Signing authority: $SIGNING_AUTHORITY"
    fi
    echo "Release app: $APP_PATH"
    echo "Versioned DMG: $VERSIONED_DMG_PATH"
    if [[ -f "$STABLE_DMG_PATH" ]]; then
        echo "Stable DMG: $STABLE_DMG_PATH"
    fi
    if [[ -f "$VERSIONED_DMG_CHECKSUM_PATH" ]]; then
        echo "Versioned DMG checksum: $VERSIONED_DMG_CHECKSUM_PATH"
    fi
    if [[ -f "$STABLE_DMG_CHECKSUM_PATH" ]]; then
        echo "Stable DMG checksum: $STABLE_DMG_CHECKSUM_PATH"
    fi
    if [[ -f "$RELEASE_PROVENANCE_PATH" ]]; then
        echo "Provenance: $RELEASE_PROVENANCE_PATH"
    fi
    echo "Built from commit $RELEASE_COMMIT (${RELEASE_TAG:-no tag}, tree $RELEASE_TREE_STATE)"
    if [[ "$PUBLIC_RELEASE" != "YES" ]]; then
        echo "note: PUBLIC_RELEASE is not set — this artifact is NOT cleared for GitHub Releases."
    fi
}

has_boolean_entitlement() {
    local app_path="$1"
    local entitlement_key="$2"
    local entitlements_file

    entitlements_file="$(mktemp "${TMPDIR:-/tmp}/bugnarrator-entitlements.XXXXXX.plist")"

    if ! codesign -d --entitlements :- "$app_path" >"$entitlements_file" 2>/dev/null; then
        rm -f "$entitlements_file"
        return 1
    fi

    if /usr/bin/python3 - "$entitlements_file" "$entitlement_key" <<'PY'
import plistlib
import sys

entitlements_path = sys.argv[1]
entitlement_key = sys.argv[2]

with open(entitlements_path, "rb") as handle:
    entitlements = plistlib.load(handle)

sys.exit(0 if entitlements.get(entitlement_key) is True else 1)
PY
    then
        rm -f "$entitlements_file"
        return 0
    fi

    rm -f "$entitlements_file"
    return 1
}

trap cleanup_mountpoints EXIT

if [[ "$CODE_SIGN_IDENTITY" == Developer\ ID\ Application* && "$CODE_SIGN_STYLE" == "Automatic" ]]; then
    # Developer ID builds are direct-distribution builds and should not use
    # the development-targeted automatic signing mode from the project.
    CODE_SIGN_STYLE="Manual"
fi

if [[ "$CODE_SIGNING_ALLOWED" == "YES" && "$CODE_SIGN_IDENTITY" == Developer\ ID\ Application* ]]; then
    # Xcode's normal app signing path injects development entitlements such as
    # get-task-allow into this project. For public distribution builds, produce
    # an unsigned Release app and then re-sign it explicitly for Developer ID.
    MANUAL_DISTRIBUTION_SIGNING="YES"
fi

if [[ ! -d "$PROJECT_PATH" ]]; then
    echo "error: Xcode project not found at $PROJECT_PATH" >&2
    exit 1
fi

if [[ "$ROOT_DIR/project.yml" -nt "$PROJECT_PATH/project.pbxproj" ]]; then
    echo "Regenerating Xcode project with xcodegen..."
    (cd "$ROOT_DIR" && xcodegen generate)
fi

if [[ "$NOTARIZE" == "YES" && "$CODE_SIGNING_ALLOWED" != "YES" ]]; then
    echo "error: notarization requires CODE_SIGNING_ALLOWED=YES" >&2
    exit 1
fi

if [[ "$NOTARIZE" == "YES" && -z "$NOTARY_PROFILE" ]]; then
    echo "error: notarization requires NOTARY_PROFILE to be set" >&2
    exit 1
fi

if [[ "$NOTARIZE" == "YES" && "$ALLOW_NOTARIZATION_FAILURE" != "YES" ]]; then
    echo "Running notarization preflight..."
    verify_notarization_access
fi

if [[ "$REQUIRE_RELEASE_SMOKE_TEST" == "YES" ]]; then
    if [[ ! -f "$RELEASE_SMOKE_TEST_SCRIPT" ]]; then
        echo "error: release smoke test script not found at $RELEASE_SMOKE_TEST_SCRIPT" >&2
        exit 1
    fi

    echo "Running release smoke preflight..."
    PROJECT_PATH="$PROJECT_PATH" \
    SCHEME="$SCHEME" \
    DERIVED_DATA_PATH="$DERIVED_DATA_PATH" \
    RUN_STARTUP_KEYCHAIN_SMOKE="$RUN_STARTUP_KEYCHAIN_SMOKE" \
    bash "$RELEASE_SMOKE_TEST_SCRIPT"
fi

rm -rf "$STAGING_DIR"
mkdir -p "$OUTPUT_DIR" "$STAGING_DIR"

xcodebuild_args=(
    -project "$PROJECT_PATH"
    -scheme "$SCHEME"
    -configuration "$CONFIGURATION"
    -derivedDataPath "$DERIVED_DATA_PATH"
    -destination "$MACOS_DESTINATION"
    CODE_SIGNING_ALLOWED="$([[ "$MANUAL_DISTRIBUTION_SIGNING" == "YES" ]] && echo NO || echo "$CODE_SIGNING_ALLOWED")"
    CODE_SIGN_STYLE="$CODE_SIGN_STYLE"
)

if [[ "$CODE_SIGN_STYLE" == "Manual" ]]; then
    xcodebuild_args+=(
        PROVISIONING_PROFILE_SPECIFIER=
        PROVISIONING_PROFILE=
    )
fi

if [[ -n "$DEVELOPMENT_TEAM" ]]; then
    xcodebuild_args+=(
        DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM"
    )
fi

# The app pins the publisher of the transcription server it downloads. That
# publisher is always the canonical team, whoever signs the app, so the team
# that goes into the bundle is the canonical one and not an overridden
# DEVELOPMENT_TEAM. The team goes into the bundle from here, so it never has
# to be written into this repository.
if [[ -n "$DEFAULT_DEVELOPMENT_TEAM" ]]; then
    xcodebuild_args+=(
        BUGNARRATOR_PUBLISHER_TEAM="$DEFAULT_DEVELOPMENT_TEAM"
    )
fi

if [[ -n "$CODE_SIGN_IDENTITY" && "$MANUAL_DISTRIBUTION_SIGNING" != "YES" ]]; then
    xcodebuild_args+=(
        CODE_SIGN_IDENTITY="$CODE_SIGN_IDENTITY"
    )
fi

if [[ -n "$OTHER_CODE_SIGN_FLAGS" ]]; then
    xcodebuild_args+=(
        OTHER_CODE_SIGN_FLAGS="$OTHER_CODE_SIGN_FLAGS"
    )
fi

if [[ "$ALLOW_PROVISIONING_UPDATES" == "YES" ]]; then
    xcodebuild_args+=(
        -allowProvisioningUpdates
    )
fi

xcodebuild "${xcodebuild_args[@]}" build

APP_PATH="$DERIVED_DATA_PATH/Build/Products/$CONFIGURATION/$APP_NAME.app"

if [[ ! -d "$APP_PATH" ]]; then
    echo "error: built app not found at $APP_PATH" >&2
    exit 1
fi

# The built bundle has to say what the version sources say it is, on every
# build and not only on a public one. project.pbxproj is generated from
# project.yml, and the xcodegen run above only happens when project.yml has
# the newer file date — a fresh clone does not guarantee that — so a stale
# project file builds an app that calls itself the previous release and would
# be signed and notarized as such. Read the bundle itself, straight after the
# build and before anything is signed, and stop here when it disagrees.
INFO_PLIST="$APP_PATH/Contents/Info.plist"
EXPECTED_VERSION="$(tr -d '[:space:]' <"$ROOT_DIR/VERSION")"
EXPECTED_BUILD_NUMBER="$(awk -F': *' '/^[[:space:]]*CURRENT_PROJECT_VERSION:/ {print $2; exit}' "$ROOT_DIR/project.yml" | tr -d '[:space:]')"
BUILT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST")"
BUILT_BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INFO_PLIST")"
if ! "$ROOT_DIR/scripts/check_built_app_version.sh" \
    "$BUILT_VERSION" "$EXPECTED_VERSION" "$BUILT_BUILD_NUMBER" "$EXPECTED_BUILD_NUMBER"; then
    exit 1
fi

SIGNING_AUTHORITY=""
if [[ "$CODE_SIGNING_ALLOWED" == "YES" ]]; then
    if [[ "$MANUAL_DISTRIBUTION_SIGNING" == "YES" ]]; then
        codesign_args=(
            --force
            --deep
            --options runtime
            --timestamp
            --sign "$CODE_SIGN_IDENTITY"
        )

        if [[ -f "$ENTITLEMENTS_PATH" ]]; then
            codesign_args+=(
                --entitlements "$ENTITLEMENTS_PATH"
            )
        fi

        codesign "${codesign_args[@]}" "$APP_PATH"
    fi

    CODESIGN_DETAILS="$(codesign -dv --verbose=4 "$APP_PATH" 2>&1)"
    SIGNING_AUTHORITY="$(printf '%s\n' "$CODESIGN_DETAILS" | awk -F= '/^Authority=/{print $2; exit}')"
    SIGNING_TEAM="$(printf '%s\n' "$CODESIGN_DETAILS" | awk -F= '/^TeamIdentifier=/{print $2; exit}')"

    if [[ -z "$SIGNING_AUTHORITY" ]]; then
        echo "error: expected a signed app build, but could not determine the signing authority" >&2
        exit 1
    fi

    # A Developer ID signature proves "signed by *some* Apple developer", not
    # "signed by us". Pin the Team ID so a stray/foreign Developer ID certificate
    # in the keychain cannot silently ship a release under the wrong identity.
    if [[ "$SIGNING_AUTHORITY" == Developer\ ID\ Application:* ]]; then
        if [[ -z "$SIGNING_TEAM" ]]; then
            echo "error: could not determine the signing TeamIdentifier for a Developer ID build" >&2
            exit 1
        fi
        if [[ "$SIGNING_TEAM" != "$EXPECTED_SIGNING_TEAM" ]]; then
            echo "error: app is signed by team '$SIGNING_TEAM' ($SIGNING_AUTHORITY), but the approved canonical team is '$EXPECTED_SIGNING_TEAM'. Set EXPECTED_SIGNING_TEAM to sign under a different team intentionally." >&2
            exit 1
        fi
        echo "Verified Developer ID signing team: $SIGNING_TEAM ($SIGNING_AUTHORITY)"
    fi

    if [[ "$NOTARIZE" == "YES" && "$SIGNING_AUTHORITY" != Developer\ ID\ Application:* ]]; then
        echo "error: notarization requires a Developer ID Application signature, but the app is signed as: $SIGNING_AUTHORITY" >&2
        exit 1
    fi

    if [[ "$NOTARIZE" != "YES" && "$SIGNING_AUTHORITY" != Developer\ ID\ Application:* ]]; then
        echo "warning: app is signed as '$SIGNING_AUTHORITY'. Gatekeeper will still reject broad public distribution without Developer ID Application signing and notarization." >&2
    fi

    if ! has_boolean_entitlement "$APP_PATH" "com.apple.security.device.audio-input"; then
        echo "error: expected microphone entitlement com.apple.security.device.audio-input=true on the signed app at $APP_PATH" >&2
        exit 1
    fi
fi

# The app pins the publisher of the transcription server it downloads, and
# that pin travels in the bundle: the build injects the team into
# Resources/Info.plist. A release whose publisher team never reached the
# plist would ship an app that accepts a server signed by any Apple
# developer, and nothing downstream would notice, so the release path
# checks the bundle instead of trusting the build setting.
PUBLISHER_TEAM_IN_BUNDLE=""
if [[ -f "$INFO_PLIST" ]]; then
    PUBLISHER_TEAM_IN_BUNDLE="$(plutil -extract BugNarratorPublisherTeam raw -o - "$INFO_PLIST" 2>/dev/null || true)"
fi
# The Info.plist source holds a build-setting placeholder. When the build
# setting never reached the build, the placeholder is still there, unexpanded,
# so the bundle is checked for a value that is not a placeholder.
unexpanded_prefix='$'
if [[ -z "$PUBLISHER_TEAM_IN_BUNDLE" || "$PUBLISHER_TEAM_IN_BUNDLE" == "$unexpanded_prefix"* ]]; then
    if [[ "$PUBLIC_RELEASE" == "YES" ]]; then
        echo "error: the built app carries no publisher team, so it cannot pin the publisher of the transcription server it downloads." >&2
        echo "hint: check that the signing settings are readable and that BUGNARRATOR_PUBLISHER_TEAM reaches the build." >&2
        exit 1
    fi
    echo "warning: the built app carries no publisher team, so it cannot pin the publisher of the transcription server it downloads. Only a public release build needs this." >&2
elif [[ "$PUBLIC_RELEASE" == "YES" && "$PUBLISHER_TEAM_IN_BUNDLE" != "$DEFAULT_DEVELOPMENT_TEAM" ]]; then
    echo "error: the built app pins publisher team '$PUBLISHER_TEAM_IN_BUNDLE', but the canonical publisher team is '$DEFAULT_DEVELOPMENT_TEAM'." >&2
    exit 1
fi
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST")"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INFO_PLIST")"
APP_ICON_ICNS_PATH="$APP_PATH/Contents/Resources/AppIcon.icns"
APP_ASSETS_CAR_PATH="$APP_PATH/Contents/Resources/Assets.car"
STAGING_BACKGROUND_DIR="$STAGING_DIR/$BACKGROUND_DIR_NAME"
STAGING_BACKGROUND_PATH="$STAGING_BACKGROUND_DIR/$BACKGROUND_IMAGE_NAME"

if [[ ! -f "$APP_ICON_ICNS_PATH" ]]; then
    echo "error: expected app icon resource at $APP_ICON_ICNS_PATH" >&2
    exit 1
fi

if [[ ! -f "$APP_ASSETS_CAR_PATH" ]]; then
    echo "error: expected asset catalog resource at $APP_ASSETS_CAR_PATH" >&2
    exit 1
fi

ensure_dmgbuild_python

if [[ ! -f "$DMGBUILD_SETTINGS_PATH" ]]; then
    echo "error: dmgbuild settings file not found at $DMGBUILD_SETTINGS_PATH" >&2
    exit 1
fi

VERSIONED_DMG_NAME="${APP_NAME}-v${VERSION}-macOS.dmg"
STABLE_DMG_NAME="${APP_NAME}-macOS.dmg"
VERSIONED_DMG_PATH="$OUTPUT_DIR/$VERSIONED_DMG_NAME"
STABLE_DMG_PATH="$OUTPUT_DIR/$STABLE_DMG_NAME"
VERSIONED_DMG_CHECKSUM_PATH="$OUTPUT_DIR/${VERSIONED_DMG_NAME}.sha256"
STABLE_DMG_CHECKSUM_PATH="$OUTPUT_DIR/${STABLE_DMG_NAME}.sha256"
RELEASE_PROVENANCE_PATH="$OUTPUT_DIR/${VERSIONED_DMG_NAME}.provenance.txt"

rm -f "$VERSIONED_DMG_PATH" "$STABLE_DMG_PATH" "$VERSIONED_DMG_CHECKSUM_PATH" "$STABLE_DMG_CHECKSUM_PATH" "$RELEASE_PROVENANCE_PATH"

mkdir -p "$STAGING_BACKGROUND_DIR"
swift "$BACKGROUND_RENDER_SCRIPT" "$STAGING_BACKGROUND_PATH"

"$DMGBUILD_PYTHON_BIN" -m dmgbuild \
    -s "$DMGBUILD_SETTINGS_PATH" \
    -D "app_path=$APP_PATH" \
    -D "background_path=$STAGING_BACKGROUND_PATH" \
    -D "volume_icon_path=$APP_ICON_ICNS_PATH" \
    -D "window_left=$DMG_WINDOW_LEFT" \
    -D "window_top=$DMG_WINDOW_TOP" \
    -D "window_width=$DMG_WINDOW_WIDTH" \
    -D "window_height=$DMG_WINDOW_HEIGHT" \
    -D "icon_size=$DMG_ICON_SIZE" \
    -D "text_size=$DMG_TEXT_SIZE" \
    -D "app_icon_x=$DMG_APP_ICON_X" \
    -D "app_icon_y=$DMG_APP_ICON_Y" \
    -D "applications_icon_x=$DMG_APPLICATIONS_ICON_X" \
    -D "applications_icon_y=$DMG_APPLICATIONS_ICON_Y" \
    "$VOLUME_NAME" \
    "$VERSIONED_DMG_PATH"

rm -rf "$STAGING_DIR"

sign_dmg_container "$VERSIONED_DMG_PATH"

VERIFY_MOUNTPOINT="$(mktemp -d "${TMPDIR:-/tmp}/${APP_NAME}-dmg-check.XXXXXX")"
VERIFY_MOUNTPOINT="$(cd "$VERIFY_MOUNTPOINT" && pwd -P)"
verify_attach_output="$(hdiutil attach "$VERSIONED_DMG_PATH" -readonly -nobrowse -mountpoint "$VERIFY_MOUNTPOINT")"
VERIFY_DEVICE="$(printf '%s\n' "$verify_attach_output" | awk -v mountpoint="$VERIFY_MOUNTPOINT" '$NF == mountpoint {print $1; exit}')"

if [[ -z "$VERIFY_DEVICE" ]]; then
    echo "error: could not determine the mounted device for DMG verification" >&2
    exit 1
fi

MOUNTED_APP_PATH="$VERIFY_MOUNTPOINT/$APP_NAME.app"
MOUNTED_APPLICATIONS_LINK="$VERIFY_MOUNTPOINT/Applications"

if [[ ! -d "$MOUNTED_APP_PATH" ]]; then
    echo "error: mounted DMG does not contain $APP_NAME.app" >&2
    exit 1
fi

if [[ ! -L "$MOUNTED_APPLICATIONS_LINK" ]]; then
    echo "error: mounted DMG does not contain an Applications shortcut" >&2
    exit 1
fi

if [[ ! -f "$MOUNTED_APP_PATH/Contents/Resources/AppIcon.icns" ]]; then
    echo "error: mounted DMG app is missing AppIcon.icns" >&2
    exit 1
fi

if [[ ! -f "$MOUNTED_APP_PATH/Contents/Resources/Assets.car" ]]; then
    echo "error: mounted DMG app is missing Assets.car" >&2
    exit 1
fi

if [[ "$CODE_SIGNING_ALLOWED" == "YES" ]] && ! has_boolean_entitlement "$MOUNTED_APP_PATH" "com.apple.security.device.audio-input"; then
    echo "error: expected microphone entitlement com.apple.security.device.audio-input=true on the mounted DMG app at $MOUNTED_APP_PATH" >&2
    exit 1
fi

if [[ ! -f "$VERIFY_MOUNTPOINT/.VolumeIcon.icns" ]]; then
    echo "error: mounted DMG is missing .VolumeIcon.icns" >&2
    exit 1
fi

if [[ ! -f "$VERIFY_MOUNTPOINT/.background.png" ]]; then
    echo "error: mounted DMG is missing the custom Finder background image" >&2
    exit 1
fi

if [[ "$(GetFileInfo -a "$VERIFY_MOUNTPOINT" 2>/dev/null || true)" != *"C"* ]]; then
    echo "warning: mounted DMG volume is missing the custom icon flag" >&2
fi

detach_attachment "$VERIFY_DEVICE" "$VERIFY_MOUNTPOINT"
VERIFY_MOUNTPOINT=""
VERIFY_DEVICE=""

if [[ "$NOTARIZE" == "YES" ]]; then
    echo "Submitting DMG for notarization with profile '$NOTARY_PROFILE'..."
    set +e
    notarize_output="$(xcrun notarytool submit "$VERSIONED_DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)"
    notarize_status=$?
    set -e

    if [[ "$notarize_status" -ne 0 ]]; then
        printf '%s\n' "$notarize_output" >&2
        echo "error: app signing succeeded, but notarization failed for $VERSIONED_DMG_PATH" >&2

        if [[ "$notarize_output" == *"required agreement is missing or has expired"* ]]; then
            echo "error: Apple Developer Program agreements must be accepted before notarization can continue." >&2
        fi

        if [[ "$ALLOW_NOTARIZATION_FAILURE" == "YES" ]]; then
            write_release_artifacts
            echo "warning: continuing because ALLOW_NOTARIZATION_FAILURE=YES. The generated DMG is signed but not notarized and must not be used as a public release artifact." >&2
            emit_release_summary
            exit 0
        fi

        echo "hint: resolve the notarization error and rerun, or use NOTARIZE=NO for a signed-only internal build." >&2
        echo "hint: if you need the script to preserve the signed DMG when notarization fails, rerun with ALLOW_NOTARIZATION_FAILURE=YES." >&2
        echo "Signed DMG path: $VERSIONED_DMG_PATH" >&2
        exit 1
    fi

    printf '%s\n' "$notarize_output"

    # Staple the notarization ticket to the .app before rebuilding the DMG.
    # Without this, users who drag BugNarrator.app out of the DMG get an app
    # without a stapled ticket. Gatekeeper then requires an online check and
    # shows a "damaged" alert when the check fails or times out.
    echo "Stapling notarization ticket to the app bundle..."
    xcrun stapler staple -v "$APP_PATH"
    xcrun stapler validate "$APP_PATH"

    # Rebuild the DMG with the now-stapled .app inside it.
    echo "Rebuilding DMG with stapled app bundle..."
    rm -f "$VERSIONED_DMG_PATH"

    mkdir -p "$STAGING_BACKGROUND_DIR"
    swift "$BACKGROUND_RENDER_SCRIPT" "$STAGING_BACKGROUND_PATH"

    "$DMGBUILD_PYTHON_BIN" -m dmgbuild \
        -s "$DMGBUILD_SETTINGS_PATH" \
        -D "app_path=$APP_PATH" \
        -D "background_path=$STAGING_BACKGROUND_PATH" \
        -D "volume_icon_path=$APP_ICON_ICNS_PATH" \
        -D "window_left=$DMG_WINDOW_LEFT" \
        -D "window_top=$DMG_WINDOW_TOP" \
        -D "window_width=$DMG_WINDOW_WIDTH" \
        -D "window_height=$DMG_WINDOW_HEIGHT" \
        -D "icon_size=$DMG_ICON_SIZE" \
        -D "text_size=$DMG_TEXT_SIZE" \
        -D "app_icon_x=$DMG_APP_ICON_X" \
        -D "app_icon_y=$DMG_APP_ICON_Y" \
        -D "applications_icon_x=$DMG_APPLICATIONS_ICON_X" \
        -D "applications_icon_y=$DMG_APPLICATIONS_ICON_Y" \
        "$VOLUME_NAME" \
        "$VERSIONED_DMG_PATH"

    rm -rf "$STAGING_DIR"

    sign_dmg_container "$VERSIONED_DMG_PATH"

    # The rebuilt DMG has a different hash than the originally notarized one,
    # so it must be submitted for notarization separately.
    echo "Submitting rebuilt DMG for notarization..."
    set +e
    rebuilt_notarize_output="$(xcrun notarytool submit "$VERSIONED_DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)"
    rebuilt_notarize_status=$?
    set -e

    if [[ "$rebuilt_notarize_status" -ne 0 ]]; then
        printf '%s\n' "$rebuilt_notarize_output" >&2
        echo "error: rebuilt DMG notarization failed for $VERSIONED_DMG_PATH" >&2
        exit 1
    fi

    printf '%s\n' "$rebuilt_notarize_output"

    # Staple the DMG itself as well so both layers carry the ticket.
    echo "Stapling notarization ticket to the rebuilt DMG..."
    xcrun stapler staple -v "$VERSIONED_DMG_PATH"
    xcrun stapler validate "$VERSIONED_DMG_PATH"
    if ! dmg_spctl_output="$(spctl -a -vv -t open "$VERSIONED_DMG_PATH" 2>&1)"; then
        if [[ "$dmg_spctl_output" == *"Insufficient Context"* ]]; then
            echo "warning: spctl could not fully assess the local DMG (Insufficient Context). This is expected for some locally built, non-quarantined disk images. Rely on stapler validation here and do a second-Mac download smoke test before publishing." >&2
        else
            printf '%s\n' "$dmg_spctl_output" >&2
            exit 1
        fi
    else
        printf '%s\n' "$dmg_spctl_output"
    fi

    spctl -a -vv "$APP_PATH"
fi

if [[ "$PUBLIC_RELEASE" == "YES" ]]; then
    # Verify the artifact we are about to hand over, rather than trusting that
    # the steps above all ran. Every one of these was silently skippable before.
    if ! codesign --verify --strict "$VERSIONED_DMG_PATH" 2>/dev/null; then
        echo "error: PUBLIC_RELEASE=YES but the DMG container is not validly signed: $VERSIONED_DMG_PATH" >&2
        exit 1
    fi

    if ! xcrun stapler validate "$VERSIONED_DMG_PATH" >/dev/null 2>&1; then
        echo "error: PUBLIC_RELEASE=YES but the DMG carries no stapled notarization ticket: $VERSIONED_DMG_PATH" >&2
        exit 1
    fi

    if ! codesign --verify --strict --deep "$APP_PATH" 2>/dev/null; then
        echo "error: PUBLIC_RELEASE=YES but the app bundle is not validly signed: $APP_PATH" >&2
        exit 1
    fi

    echo "PUBLIC_RELEASE checks passed: signed container, stapled ticket, signed app."
fi

write_release_artifacts
emit_release_summary
