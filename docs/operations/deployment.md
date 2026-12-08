# Deployment

BugNarrator is currently distributed as a signed macOS desktop application through GitHub Releases.

There is no hosted backend deployment at this time. Deployment therefore means packaging, signing, notarizing, validating, and publishing the app DMG and the optional Local Parakeet server artifacts.

## Current Environments

- `dev`
  local maintainer builds and branch validation
- `test`
  manual release-candidate validation on signed or unsigned candidate builds
- `prod`
  public GitHub Releases artifacts

## Current Deployment Flow

1. Validate the current workspace with:
   - `./scripts/release_smoke_test.sh`
   - any focused manual QA from [docs/QA_CHECKLIST.md](../QA_CHECKLIST.md)
2. Confirm the separately gated UI tests pass in CI or a usable interactive window-server session; the release smoke script remains headless
3. Review Dependabot, CodeQL, and secret-scanning alerts; fix or formally document every finding. Code scanning runs through the repository's own workflow file, `.github/workflows/codeql.yml`: Actions, Python, JavaScript/TypeScript and C# on every run (C# on `windows-latest`), and Swift on `macos-latest` only on the monthly run or a manual run with `include_swift` enabled, under weekly and monthly schedules plus `workflow_dispatch`. The Actions tab lists a second entry also named `CodeQL`, GitHub's default code-scanning setup, which is a different workflow with its own runs and state — name the file when checking. Confirm the repository workflow's state before reading its silence as a clean result: `gh api repos/SureForgeTech/sureforge-capture/actions/workflows/codeql.yml --jq .state` must answer `active`, and a workflow that is `disabled_manually` produces no runs and no new alerts.
4. If the local transcription server changed, build and behavior-test it with `local-transcription/build_standalone.sh`
5. Build the DMG with `./scripts/build_dmg.sh`
6. For public distribution, Developer ID sign and notarize both artifact families; staple the app and DMG
7. Publish the app and local-server artifacts, checksums, and provenance to GitHub Releases
8. Validate the public downloads on a second Mac when practical

## Code Scanning Recovery

Code scanning runs from the repository's own workflow file, `.github/workflows/codeql.yml`. When `gh api repos/SureForgeTech/sureforge-capture/actions/workflows/codeql.yml --jq .state` answers anything other than `active`, that workflow is switched off: it produces no runs and no new alerts, and the Swift code is not analysed at all. GitHub's default code-scanning setup — the second entry in the Actions tab, also named `CodeQL` — does not cover Swift, so it cannot stand in for it.

Recover the Swift scan without losing the other language checks:

1. **Read why the last run failed.** The Swift job uses Xcode 26 on `macos-26` and has a 60-minute limit. It resolves Swift packages and explicitly builds the macOS app without signing under CodeQL. The failing step is in the run log: `gh run list --repo SureForgeTech/sureforge-capture --workflow codeql.yml` names the run, and `gh run view <run-id> --repo SureForgeTech/sureforge-capture --log` prints it. `--log-failed` prints nothing for a job that the time budget cancelled rather than failed, so read the whole log when the job was cancelled. Both need a credential with `actions: read`.
2. **Switch from default to advanced setup.** In the repository's advanced security settings, check whether CodeQL default setup is active. GitHub blocks uploads from custom CodeQL workflows while default setup is enabled. Once the replacement workflow is on `main`, an administrator can switch to advanced setup and re-enable the workflow with `gh workflow enable .github/workflows/codeql.yml --repo SureForgeTech/sureforge-capture`. The workflow scans the other languages on pull requests to `main` and weekly.
3. **Run a Swift scan.** Dispatch the workflow with `include_swift=true` and check that the Swift analysis uploads its results.

The evidence that the gap is closed is a completed run of the repository's own workflow in which an `Analyze (swift)` job concluded successfully. The silence of the default setup says nothing about Swift.

## Production Artifact Targets

Current production artifacts:

- `BugNarrator-macOS.dmg`
- `BugNarrator-vX.Y.Z-macOS.dmg`
- `bugnarrator-transcription-macos-arm64.dmg`
- `bugnarrator-transcription-vX.Y.Z-macos-arm64.dmg`
- SHA-256 and provenance files for each published artifact family

The app DMGs are produced by `scripts/build_dmg.sh`; the server DMGs are produced by `local-transcription/build_standalone.sh`.

## Deployment Controls

- do not publish an unsigned DMG as the production artifact
- do not publish if microphone entitlement validation fails
- do not publish if smoke validation or targeted regression checks fail
- do not publish a local-server DMG unless its packaged generated-speech transcription passes and its stapled ticket validates
- do not publish if secrets or signing credentials are missing and the release is intended to be public

## GitHub Workflow Support

The repo now includes lightweight GitHub workflow support for non-release automation:

- `.github/workflows/ci.yml`
- `.github/workflows/codeql.yml` (code scanning; weekly and monthly schedules plus a manual run with `include_swift`. Whether it is running is a state to confirm, not an assumption — see step 3 above)

The production release path remains locally controlled and documented. GitHub Actions do not compile, sign, notarize, or package the macOS app.

## Docs Site Publication

The Docusaurus docs site publishes automatically. `.github/workflows/docs-site.yml`
builds and deploys to GitHub Pages on every push to `main` that touches `site/`,
`docs/`, or the workflow itself, and can also be run on demand with
`workflow_dispatch`.

The build fails rather than publishing if a generated site mirror is stale, so
the live pages cannot silently disagree with the canonical repo docs. Regenerate
with:

```
python3 scripts/sync_site_docs.py
```

Pages is served from the **GitHub Actions** source. The legacy `gh-pages` branch
is no longer the publish target; it is left in place as a historical artifact.

Manual fallback, if the workflow is unavailable:

1. `npm ci --prefix site && npm run build --prefix site`
2. publish `site/build` to the Pages source

Before this workflow existed, publication was manual and had not run since
2026-05-11 — the live site served pre-transfer repository links for three
months while `main` was correct. That is the failure mode automating this
removes.

## Update Channel

Installed copies check for updates by reading the repository's public
`releases/latest` endpoint when the user picks **Check for Updates**. There is
no appcast, no background polling, and no launch-time check — the read happens
only on that explicit action.

The request is unauthenticated and carries no identifiers: no token, no install
id, no version reporting. Nothing about the user is transmitted; the app reads
a public JSON document and compares tag to bundle version locally.

Behavior:

- newer release published → opens that release's page
- already current → says so, opens nothing
- check fails → says the check failed and opens the releases page, so the
  action never dead-ends

Because the channel is the GitHub releases feed, **publishing a release is what
ships an update notice**. A build that is never released is invisible to
installed users.

## Related Docs

- [Rollback](rollback.md)
- [Release Process](../release/release-process.md)
- [Distribution Companion](../Distribution.md)
