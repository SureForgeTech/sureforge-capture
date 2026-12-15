# BugNarrator Windows Workspace

This directory contains the Windows implementation workspace for BugNarrator.

Source-of-truth documents for Windows work:

- [Canonical Product Spec](../docs/architecture/product-spec.md)
- [Cross-Platform Parity Matrix](../docs/architecture/parity-matrix.md)
- [Windows Implementation Roadmap](docs/WINDOWS_IMPLEMENTATION_ROADMAP.md)
- [Windows Validation Checklist](docs/WINDOWS_VALIDATION_CHECKLIST.md)
- [Windows Signing And Release](docs/WINDOWS_SIGNING_AND_RELEASE.md)
- [Cross-Platform Guidelines](../docs/CROSS_PLATFORM_GUIDELINES.md)

## Current Workspace Status

The Windows workspace currently includes:

- solution and project scaffolding
- tray shell and single-instance wiring
- recording lifecycle scaffolding
- screenshot-capture scaffolding
- Windows validation guidance for real Windows machines or VMs

The next Windows priority is runtime validation on Windows, followed by the next roadmap milestone.

## Build Notes
This workspace targets:

- C#
- .NET 10
- WPF for the Windows UI shell

WPF restore, build, and launch validation must happen on Windows. This macOS workspace can prepare the project structure and non-Windows-specific files, but it cannot honestly validate the Windows UI project.

## Update Checks

The tray's Check for Updates action searches published, non-prerelease GitHub
releases for `BugNarrator-windows-win-x64.zip` or
`BugNarrator-windows-win-arm64.zip`, matching the running process architecture.
It ignores macOS and transcription-server packages and understands both plain
version tags and `windows-tester-v...` tags. This opens the matching repository
release page; it does not download, install or sign anything automatically.

The search is limited to 20 pages of 30 releases and ten seconds overall. A
missing compatible package, failed request or incomplete search reports that
the result could not be determined and offers the releases page, never a false
up-to-date result.

## Intended Windows Commands
Run these on a Windows machine with the .NET 10 SDK installed:

```powershell
dotnet restore windows/BugNarrator.Windows.sln
dotnet build windows/BugNarrator.Windows.sln -c Debug
dotnet test windows/BugNarrator.Windows.sln -c Debug
```

Scripted equivalents:

```powershell
powershell -ExecutionPolicy Bypass -File windows/scripts/build-windows.ps1 -Configuration Debug
powershell -ExecutionPolicy Bypass -File windows/scripts/test-windows.ps1 -Configuration Debug
powershell -ExecutionPolicy Bypass -File windows/scripts/package-windows.ps1 -Configuration Release
powershell -ExecutionPolicy Bypass -File windows/scripts/release-windows-tester.ps1 -Runtime win-x64
powershell -ExecutionPolicy Bypass -File windows/scripts/validate-windows-package.ps1 -Runtime win-x64
powershell -ExecutionPolicy Bypass -File windows/scripts/validate-windows-single-instance.ps1 -Runtime win-x64
```

Current Windows milestone status:

- Milestone 4 screenshot capture is implemented, including screenshot preflight, drag-select overlay, deterministic screenshot naming, screenshot metadata persistence, and screenshot-linked timeline moments
- Milestone 5 transcription and review is implemented, including DPAPI-backed AI provider credential storage, local provider/transcription settings, completed `session.json` plus `transcript.md` persistence, and a WPF session library with transcript, screenshot, summary, and extracted-issue review tabs
- Milestone 6 is implemented, including AI provider issue extraction, editable/selectable draft issues, local session bundle export, local debug bundle export, experimental GitHub export, experimental Jira export, packaging scripts, and Windows signing/release documentation
- `transcript.md` follows the macOS transcript contract (`WIN-011` / #995): matching section names (`## Markers`, `## Screenshots`, `## Raw Transcript`), date/duration formats, fallback text, and LF line endings. The review summary and extracted issues moved out of `transcript.md` into a `summary.md` written beside it and included in the exported session bundle, so the exported bundle is `transcript.md` + optional `summary.md` + `screenshots/`. Screenshot-to-marker linkage is rendered from recorded timeline relationships (#1043). Windows deliberately does not segment transcripts: it exports raw transcript text and timeline markers without a `## Transcript Sections` block (decision recorded in #996 and the parity matrix).
- the post-MVP macOS parity milestone for the session library is implemented, including `Today`, `Yesterday`, `Last 7 Days`, `Last 30 Days`, `All Sessions`, and `Custom Date Range` filters plus permanent local session deletion
- the post-MVP Windows global hotkey parity milestone is implemented, including optional `Start Recording`, `Stop Recording`, and `Capture Screenshot` shortcuts that start as `Not Set`, save locally, register on app startup, and surface clear conflict/unavailable status in Settings
- the post-MVP hardening milestone is implemented, including shared atomic file writes, root-bound session path validation, corrupted-secret tolerance, diagnostic redaction, safer export/session loading, friendlier network failure messages, and defensive screenshot preview handling
- stopping a recording now saves the session even when required AI provider setup is missing and preserves a clear failure state if transcription fails
- Windows AI provider setup parity is implemented, including provider selection for OpenAI, OpenAI-compatible hosted endpoints, and local-compatible endpoints, plus compatibility guidance for unsupported provider/model combinations
- Windows audio-source parity now includes microphone recording, WASAPI loopback system-audio recording, and mixed microphone + system audio recording muxed into a single 16 kHz mono track (`WIN-010` / #453); mixed capture reuses the system-audio consent gate
- automated coverage currently includes `9` core tests and `47` Windows tests
- `windows/scripts/package-windows.ps1` currently produces a zipped self-contained `dotnet publish` artifact at `windows/artifacts/packages/BugNarrator-windows-win-x64.zip`
- `windows/scripts/release-windows-tester.ps1` produces the first tester release format: a zip containing a signed `BugNarrator.Windows.exe`, plus signature, package-validation, and release-note evidence under `windows/artifacts/validation/`
- `windows/scripts/validate-windows-package.ps1` validates that the published Windows zip contains the expected executable, DLL, and runtime metadata, checks packaged-file hash parity against the publish output, then writes a structured package smoke report for CI/release evidence
- CI now uploads `bugnarrator-windows-package` and `bugnarrator-windows-validation` artifacts from the Windows runner
- manual validation is still required for live AI provider transcription, live issue extraction, system-audio capture on representative output devices, overlay/display behavior, DPI scaling, multi-monitor screenshot preview behavior, hotkey behavior under reserved shortcuts and alternate keyboard layouts, session deletion on a real desktop, corrupted-local-state recovery, and real GitHub/Jira credentials on a Windows desktop

Current follow-up parity tickets:

- `RR-002` / #44 remains the real Windows desktop validation gate.
- `WIN-009` / #75 now has the repository-side signed tester release path, including an Azure Trusted Signing flow (`windows/scripts/sign-windows-trustedsigning.ps1`, plus `release-windows-tester.ps1 -UseTrustedSigning`); the remaining external dependency is the Trusted Signing identity validation being approved so a `PublicTrust` certificate profile can be created.
