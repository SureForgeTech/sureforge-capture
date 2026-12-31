# Release Process

This is the canonical structured release process for BugNarrator.

Detailed companion docs:

- [Product Spec](../architecture/product-spec.md)
- [docs/Distribution.md](../Distribution.md)
- [docs/RELEASE_CHECKLIST.md](../RELEASE_CHECKLIST.md)
- [Active changelog](../../CHANGELOG.md)
- [Release history](../../CHANGELOG-archive.md)

## Release Guardrails (#963)

A build destined for GitHub Releases must set `PUBLIC_RELEASE=YES`. With it set,
`scripts/build_dmg.sh` refuses to produce an artifact unless all of the
following hold, and it verifies the finished artifact rather than trusting that
the steps ran:

| Requirement | Why |
|---|---|
| clean working tree | an uncommitted change would otherwise ship inside a notarized DMG with nothing recording it |
| `HEAD` exactly on a tag | so a download can be tied to a release |
| `CODE_SIGNING_ALLOWED=YES` | the script's default is `NO`, which produced unsigned artifacts indistinguishable downstream |
| `NOTARIZE=YES` | |
| `ALLOW_NOTARIZATION_FAILURE` unset | that flag combined with a public release is exactly how an unnotarized DMG reaches users |
| the machine-local signing settings are present | the team, notary profile and Apple account live outside this repository, so a machine without them cannot sign or notarize at all |

After building it re-checks the output: the DMG container carries a valid
signature, the DMG has a stapled ticket, the app bundle is validly signed,
and the app bundle carries the publisher team the app pins the downloaded
transcription server to. Any of those failing aborts before the artifact is
written.

Every build, not only a public one, stops before signing when the built app's `CFBundleShortVersionString` and `CFBundleVersion` differ from `VERSION` and from `project.yml`'s `CURRENT_PROJECT_VERSION`: the error names both values and says to run `xcodegen generate`, because `BugNarrator.xcodeproj` is what no longer matches `project.yml`.

Every build — public or not — writes `dist/<dmg>.provenance.txt` recording the
commit, tag, tree state, signing authority, and whether notarization ran. A
non-public build says so in its summary line.

**The DMG container is now signed.** Previously only the app inside it was;
`codesign -dv` on the shipped 1.0.41 DMG reported "not signed at all".
Notarizing and stapling an image is not the same as signing it.

The separate Local Parakeet server uses the same fail-closed model through
`local-transcription/build_standalone.sh`. With `PUBLIC_RELEASE=YES`, it requires
a clean checkout at tag `v<VERSION>`, Developer ID signing, notarization, and the
packaged transcription smoke test. It produces stable and versioned DMG assets,
SHA-256 files, and provenance under `dist/`. The server is distributed in a
signed, notarized DMG because Apple does not support stapling a ticket to a bare
Mach-O executable. PyInstaller receives the Developer ID
identity during assembly so its embedded Python framework and native libraries
share the outer executable's Team ID; signing only the finished executable is
not sufficient. The server also carries the narrow unsigned-executable-memory
entitlement required by MLX's runtime kernel compilation; the public release
gate verifies that entitlement is present after final signing.

### Recovering this process on another Mac

The build is not tied to this machine beyond credentials. Another Mac needs:

- Xcode with the matching toolchain, and `DEVELOPER_DIR` pointed at it
- the signing settings file — by default `~/.config/bug-narrator/signing.env`,
  or whatever `BUGNARRATOR_SIGNING_ENV` names — holding one `NAME="value"` per
  line for `BUGNARRATOR_DEVELOPMENT_TEAM`, `BUGNARRATOR_NOTARY_PROFILE` and
  `BUGNARRATOR_NOTARY_APPLE_ID` (an unquoted value, an `export ` prefix and
  spaces around the `=` are accepted too)
- the `Developer ID Application` certificate + private key for the team
  named in the machine-local signing settings, imported into the login keychain
- a `notarytool` keychain profile named as in the machine-local signing settings
- `python3` (the script bootstraps its own `dmgbuild` virtualenv)
- Python 3.12 and the Xcode command-line tools when building the standalone Parakeet server
- network access for an uncached Parakeet model; packaged smoke testing allows up to 10 minutes for the initial preload

With those in place `PUBLIC_RELEASE=YES CODE_SIGNING_ALLOWED=YES NOTARIZE=YES
./scripts/build_dmg.sh` reproduces a publishable artifact. The remaining
single-point-of-failure is credential custody, not the script.


## Current Release Model

BugNarrator is currently released as a macOS DMG through GitHub Releases.

The authoritative production release path is the locally controlled signing and packaging flow described in `scripts/build_dmg.sh` and the detailed companion docs. macOS build, signing, notarization, and packaging are intentionally local-only so release work does not consume GitHub Actions runner minutes.

## Release Decision Gates

Do not release unless all of these are true:

- smoke validation passes
- relevant tests pass
- manual high-risk QA is complete
- accessibility checks for touched surfaces are complete
- touched user-facing behavior and terminology match the canonical product spec, or the spec is updated in the same change
- signing/notarization inputs are present for a public build
- no unapproved critical or high-severity risk remains

## Windows Release Environment Gate

The two Windows release workflows — `.github/workflows/windows-tester-release.yml` and the release path of `.github/workflows/local-transcription-windows.yml` — publish signed Windows artifacts from GitHub Actions. Both publish through the `windows-release` environment, which requires a named reviewer and admits only `refs/heads/main`.

A workflow that names an environment that does not exist makes GitHub create it with no protection rules at all, so the release would publish with no approval and no branch restriction, and nothing would say so. `scripts/check-release-environment.sh` refuses to publish in that case. It runs twice on purpose: in the preflight, before a Windows runner is reserved, and again as the first step of the publishing job, because GitHub resolves the environment when the job starts — an environment deleted or unprotected in between would otherwise be auto-created with no rules.

The check reads the environment live and refuses unless all of these hold:

- the environment exists and can be read
- it requires a reviewer and names at least one
- it declares `prevent_self_review` explicitly
- administrators cannot bypass its protection rules
- its deployment branch policy admits exactly `main`

The environment name is not defaulted in the script: each workflow passes the environment it deploys to through `RELEASE_ENVIRONMENT`, and `scripts/check-release-environment-wiring.sh` — part of `./scripts/validate.sh` — keeps that name and the release job's `environment:` key from drifting apart.

**Known limitation:** this repository has one maintainer, so the environment's approval can be self-issued. `prevent_self_review` is therefore verified and reported in the release log rather than required to be true, because requiring it would leave every release unapprovable. The gate still stops an ungated, unapproved or wrongly-targeted release. When a second maintainer is added, turn on "Prevent self-review" for the `windows-release` environment; the check then reports that the release blocks self-approval.

## Current Maintainer Flow

1. Review [GitHub Issues](https://github.com/SureForgeTech/sureforge-capture/issues) for unresolved risks and active release blockers.
2. Review [Product Spec](../architecture/product-spec.md) for the intended product behavior, terminology, and artifact contract.
3. Add release entries to `CHANGELOG.md`, commit them, then run `scripts/bump_version.sh` to archive them under the release version. The bump refuses to run on a tree with uncommitted changes, so the entries have to be committed before it runs; it replaces the files it writes rather than truncating them in place. The archive keeps one section per version, so a version that is bumped again adds its entries to the section that version already has instead of opening a second one, and a version that is released but is not the newest one is refused, because it cannot become the current version again. Commit the result too: `scripts/build_dmg.sh` with `PUBLIC_RELEASE=YES` needs a clean tree and `HEAD` exactly on the release tag.
4. Run `./scripts/release_smoke_test.sh`; this is the headless unit-test and Release-build gate. Confirm the separately gated UI-test target passes in CI or a usable interactive window-server session.
5. Run `./scripts/accessibility_regression_check.sh`.
6. Review open Dependabot, CodeQL, and secret-scanning alerts; fix or formally document every finding before publishing. Code scanning runs through the repository's own workflow file, `.github/workflows/codeql.yml`: Actions, Python, JavaScript/TypeScript and C# on every run (C# on `windows-latest`), and Swift on `macos-latest` only on the monthly run or a manual run with `include_swift` enabled, under weekly and monthly schedules plus `workflow_dispatch`. The Actions tab lists a second entry also named `CodeQL`, GitHub's default code-scanning setup, which is a different workflow with its own runs and state — name the file when checking. Confirm the repository workflow's state before reading its silence as a clean result: `gh api repos/SureForgeTech/sureforge-capture/actions/workflows/codeql.yml --jq .state` must answer `active`, and a workflow that is `disabled_manually` produces no runs and no new alerts.
7. If the local server changed, run `local-transcription/build_standalone.sh`; its packaged speech transcription must pass.
8. Run any targeted manual QA from [docs/QA_CHECKLIST.md](../QA_CHECKLIST.md).
9. Generate or review the internal release summary seed before publishing.
10. Build the DMG with `./scripts/build_dmg.sh`.
11. For public releases, sign and notarize both artifacts; staple the app and DMG. The bare server executable cannot be stapled.
12. Publish the app DMG, local-server DMG, checksum, and provenance assets to GitHub Releases.
13. Validate the published downloads on a second Mac when practical.

## Versioning

BugNarrator uses semantic versioning:

- major for breaking changes
- minor for meaningful new features
- patch for fixes and internal hardening

The current production application version lives in `VERSION` and the latest GitHub Release.

## GitHub Workflow Scope

The repo now contains:

- `.github/workflows/ci.yml`
- `.github/workflows/codeql.yml`

These workflows support:

- runtime guardrails validation
- lightweight accessibility regression checks for the most accessibility-sensitive macOS surfaces
- docs-site build validation
- code scanning through `.github/workflows/codeql.yml`, which runs on a weekly and a monthly schedule and can be run on demand; the Swift analysis is included on the monthly schedule and on an on-demand run with `include_swift` enabled, while the non-macOS languages are covered on every run

They do not build, sign, notarize, or package the macOS app. Release packaging remains local-only.

## Release Notes Source Of Truth

Use:

- [Product Spec](../architecture/product-spec.md) for intended product behavior and terminology
- `CHANGELOG.md` for changes awaiting a release
- `CHANGELOG-archive.md` for shipped change history
- [GitHub Issues](https://github.com/SureForgeTech/sureforge-capture/issues) for open risks, active release blockers, and task state
- [docs/roadmap/roadmap.md](../roadmap/roadmap.md) for historical roadmap context and completed phase history

Release notes should match the actual implemented changes and should not contradict the canonical product spec.

The release-summary seed generated by `scripts/generate_release_summary.py` is an internal maintainer aid. It must still be reviewed and edited before it is used in public release notes.

## Related Docs

- [Deployment](../operations/deployment.md)
- [Rollback](../operations/rollback.md)
