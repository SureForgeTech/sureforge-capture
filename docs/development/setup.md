# Development Setup

This document is the canonical development setup guide for BugNarrator maintainers.

## Repository Prerequisites

macOS development prerequisites:

- macOS 14 or later
- Xcode
- `xcodebuild`
- `xcodegen` 2.49.1 (the pinned version, in `XCODEGEN_VERSION`)
- Python 3.9 or later for the validator and DMG packaging helpers

`scripts/validate.sh` also needs:

- PyYAML
- Docker running, for the pinned Semgrep image
- `shellcheck` and `ruff` (without them those two checks report `NOT RUN` locally, but CI runs them)

Windows workspace prerequisites:

- .NET 10 SDK
- Windows for honest WPF build and runtime validation
- Visual Studio 2026 with `.NET desktop development` for the easiest local workflow

Optional local tools:

- `dmgbuild` inside `build/dmg-venv`
- GitHub CLI for release work

## Clone And Inspect

```bash
git clone https://github.com/SureForgeTech/sureforge-capture.git
cd sureforge-capture
git status
```

## macOS App Setup

If `project.yml` changed, regenerate the Xcode project with the pinned XcodeGen version:

```bash
xcodegen generate
```

Install the validator's tools once. The virtual environment is gitignored; activate it in each new terminal:

```bash
brew install shellcheck
python3 -m venv build/tooling/validate-venv
source build/tooling/validate-venv/bin/activate
python3 -m pip install pyyaml 'ruff==0.16.6'
```

Run the cheap local-first validator before opening a PR or spending GitHub Actions runner time:

```bash
VALIDATE_SKIP_BOARD_AUDIT=1 ./scripts/validate.sh origin/main
```

The setting skips a check of the project's open issues and pull requests. That check can fail for reasons that have nothing to do with your change, and CI runs it separately.

This is the portable validation entry point used by CI runtime guardrails. It records status files under `artifacts/validation/` and runs, in execution order: the session-bundle contract fixture against the product spec, changed-file Semgrep (Docker, or a local install) when available, the version contract (VERSION, `project.yml` and the latest released changelog heading agree, and the build number is a number), Swift parse checks, the effort-leak board audit (skippable with `VALIDATE_SKIP_BOARD_AUDIT=1`), repository docs drift checks, the agent-file check (CLAUDE.md is exactly the `@AGENTS.md` import, `.agent/rules.md` points at AGENTS.md), shellcheck at info severity over `scripts/` and `local-transcription/`, ruff (pyflakes rules) over the Python scripts, the accessibility regression check, site doc mirrors, and the local-transcription syntax check plus its unit suite (reported `NOT RUN` when no interpreter has the server's dependencies).

Build the app locally:

```bash
xcodebuild -project BugNarrator.xcodeproj -scheme BugNarrator -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

Run the CI-aligned macOS unit-test scope:

```bash
xcodebuild -project BugNarrator.xcodeproj -scheme BugNarrator -configuration Debug -destination 'platform=macOS' -only-testing:BugNarratorTests CODE_SIGNING_ALLOWED=NO test
```

## Local Release Validation

Recommended release-readiness baseline:

```bash
./scripts/release_smoke_test.sh
```

When the Local Parakeet server changes, build it from its hash-locked Python 3.12 environment
and run its packaged speech-transcription gate:

```bash
local-transcription/build_standalone.sh
```

Unsigned DMG packaging:

```bash
./scripts/build_dmg.sh
```

If local build copies are cluttering macOS permissions or Launch Services:

```bash
./scripts/cleanup_local_build_apps.sh
```

## Windows Workspace Setup

The Windows workspace is intentionally isolated under `windows/`.

On a Windows machine:

```powershell
dotnet restore windows/BugNarrator.Windows.sln
dotnet build windows/BugNarrator.Windows.sln -c Debug
dotnet test windows/tests/BugNarrator.Core.Tests/BugNarrator.Core.Tests.csproj -c Debug
```

On macOS, you can prepare or edit the Windows workspace, but you cannot honestly validate the WPF app shell.

## Development Rules

- keep the macOS app stable while Windows work evolves
- follow [docs/architecture/product-spec.md](../architecture/product-spec.md) for product behavior and terminology
- follow [docs/CROSS_PLATFORM_GUIDELINES.md](../CROSS_PLATFORM_GUIDELINES.md) for parity decisions
- prefer secure local secret storage patterns
- never commit real API keys, tokens, or notarization credentials
- update GitHub Issues when phase decisions, risks, or opportunities change

## Related Docs

- [Product Spec](../architecture/product-spec.md)
- [Architecture Overview](../architecture/overview.md)
- [Testing Guide](../testing/testing.md)
- [Release Process](../release/release-process.md)
- [Windows Workspace README](../../windows/README.md)
