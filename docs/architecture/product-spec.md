# BugNarrator Product Spec

This is the canonical BugNarrator product specification.

Use this document as the source of truth for:

- product behavior
- workflow and terminology
- user-facing surfaces
- artifact and export contracts
- credential, permission, privacy, and accessibility expectations
- cross-platform parity expectations

Do not use this document as the source of truth for:

- roadmap execution state or risk planning
- release history
- platform-specific implementation details

Those live in:

- [GitHub Issues](https://github.com/SureForgeTech/sureforge-capture/issues) for active delivery state, risks, incidents, and planned work
- [docs/roadmap/roadmap.md](../roadmap/roadmap.md) for historical roadmap context and completed phase history
- [CHANGELOG-archive.md](../../CHANGELOG-archive.md) for shipped change history
- [parity-matrix.md](parity-matrix.md) for deliberate cross-platform parity decisions
- platform implementation docs such as [windows/docs/WINDOWS_IMPLEMENTATION_ROADMAP.md](../../windows/docs/WINDOWS_IMPLEMENTATION_ROADMAP.md) for Windows-specific execution details

## Product Identity

BugNarrator is a local-first desktop tool for narrated software testing and software review.

Its durable product workflow is:

`record -> review -> refine -> export`

BugNarrator is designed so a tester can keep using the target app while narrating what they are doing, what they expected, and what actually happened.

## Product Status

Current shipped product scope:

- production app: macOS menu bar application
- production distribution: signed macOS DMG through GitHub Releases

In-progress platform work:

- native Windows implementation in the `windows/` workspace

The Windows work must preserve this product specification unless a platform-specific parity decision is documented.

## Target Users And Jobs To Be Done

Primary users:

- manual testers
- developers doing narrated verification passes
- product and design reviewers
- maintainers collecting high-quality repro artifacts

Core jobs:

- record a narrated testing session without stopping to type notes
- capture visual evidence at meaningful moments
- turn the session into a searchable local review artifact
- refine extracted issues before export
- export a portable session bundle or selected issues when needed

## Supported Platforms And Scope Boundaries

Current supported production platform:

- macOS 14 or later

Current scope boundaries:

- no backend or cloud sync
- no live dictation into the frontmost app
- no automatic telemetry or remote log collection
- no hidden/background system audio capture without explicit user selection and consent
- no requirement for Accessibility permission in the core workflow

## Core Workflow And Canonical Terminology

The canonical workflow is:

1. `Record`
2. `Review`
3. `Refine`
4. `Export`

Canonical product terms:

- `Menu Bar Window`
  the compact status and launch surface shown from the macOS menu bar item
- `Recording Controls`
  the persistent window used to start recording, stop recording, and capture screenshots
- `Session Library`
  the archive of recorded sessions with search, filtering, sorting, review, and deletion
- `Review Workspace`
  the right-hand session detail area inside the session library
- `Timeline Event`
  a timestamped transcript or screenshot-linked event shown during review
- `Review Summary`
  the concise synthesized summary for a session
- `Extracted Issues`
  draft bugs, UX issues, enhancements, and follow-up items derived from the session
- `Session Bundle`
  the portable local export containing `transcript.md` and `screenshots/`
- `Debug Bundle`
  the support-focused diagnostics export that intentionally excludes raw credentials

## Primary Product Surfaces

### Menu Bar Window

The menu bar window is the compact launch and recovery surface.

It must provide:

- current session status
- recovery guidance when permissions, credentials, or storage block progress
- access to `Show Recording Controls`
- access to `Open Session Library`
- access to settings, documentation, changelog, support, issue reporting, and updates

`Export Debug Bundle` is a support action, not a primary workflow action. It is intentionally hidden behind `Option` in the menu bar.

### Recording Controls

The recording controls window is the primary live-session control surface.

It must provide:

- `Start Recording`
- `Stop Recording`
- `Capture Screenshot`
- `Close`

The window remains open until the user closes it.

Global hotkeys are optional and start unassigned by default.

### Session Library And Review Workspace

The session library is the durable archive for recorded sessions.

It must support:

- date filters: `Today`, `Yesterday`, `Last 7 Days`, `Last 30 Days`, `Retry Needed`, `All Sessions`, and `Custom Date Range`
- search across session metadata and reviewable content
- newest-first and oldest-first sorting
- inline selection and review without opening a separate transcript popup
- permanent deletion of saved sessions

The review workspace is the selected-session detail surface. Its canonical tabs are:

- `Transcript`
- `Screenshots`
- `Extracted Issues`
- `Summary`

If issue extraction returns no draft issues, the review flow must fall back to `Summary` instead of leaving an empty extracted-issues view selected.

### Settings

Settings owns:

- AI provider credential and endpoint setup
- a getting-started guide for the OpenAI key, shown only for the OpenAI provider and only while no key is saved: a link to OpenAI's key page, the three steps to a pasted key, and the note that a ChatGPT subscription does not include API use. The link is a fixed OpenAI address and never carries anything of the user
- a cost estimate for the selected transcription model, for a 10-minute recording, read from that model's own OpenAI page, with the date the price was read, a sentence that finding issues costs extra, and a link to OpenAI's pricing. A model whose page states no per-minute price, and an endpoint of the user's own, show no number
- transcription defaults
- issue-extraction defaults
- workflow defaults
- launch-at-login preference
- permission guidance
- optional hotkey assignment
- experimental GitHub and Jira export configuration
- diagnostics snapshot information

### About / Changelog / Support

BugNarrator includes product-information surfaces for:

- About
- What’s New / changelog
- documentation
- issue reporting
- support development
- release-page updates

### First-Run Surfaces

A new install is not left to discover the setup contract on its own.

- A one-time welcome sheet walks provider, microphone, and capture hotkeys. It
  is skippable at every step, reopenable from Help, and never shown to someone
  who already has recorded sessions. Skipping is durable and does not fabricate
  readiness — the finish-setup banner still reflects real state.
- The welcome sheet's provider step offers two choices before it links to the
  full settings: `Free, on this Mac` (Local Parakeet — no key, nothing is
  uploaded, about 2.5 GB of model files to download) and `Use my OpenAI key`
  (the audio goes to OpenAI, and OpenAI bills the user). A choice selects that
  provider and opens the AI Engines pane, where the download or the key field
  is; nothing is downloaded and nothing is sent without a further click there.
  A choice never deletes a saved credential, and someone who already has a
  working provider is told which one is in use.
- A bundled sample session is reachable from the menu bar while the library is
  empty, and from the session library's empty state. It is a text-only fixture
  and is labelled `Sample` wherever it appears, so it can never be mistaken for
  a real capture.
- Recording does not require a configured AI provider. A session recorded
  without one is preserved as a retryable pending transcription; the provider
  gates transcription, not capture.

### Issue Extraction Offer

Automatic issue extraction is offered once, from the session library, and only
when the active provider can actually perform it. Local transcription-only
providers are not offered a capability they cannot deliver.

## Session Lifecycle And Recovery Rules

### Recording

BugNarrator records microphone audio in the background while the tester continues working in other apps.

The app must:

- prevent overlapping recording sessions
- avoid fake recording states when microphone setup fails
- keep screenshot capture from interrupting audio recording
- remain single-instance so duplicate app launches do not create competing session state

### Transcription

BugNarrator generates transcripts after recording ends.

It does not continuously stream live audio to the configured AI provider while the user is still recording.

OpenAI remains the hosted default provider. OpenAI-compatible enterprise gateways and local-compatible endpoints are supported when they expose the transcription and chat APIs BugNarrator needs. Local Parakeet transcription is supported through the local server at `http://127.0.0.1:8422`; it requires no API key and must not upload audio. The server authenticates every request with a bearer token that only this app and the server share, and refuses a request without it, so no other process on the machine can drive the model or receive the recording. The health check is the one exception: it answers a proof challenge with a proof only a peer that knows the token can produce, and it publishes the server's own status and nothing about the machine it runs on. Because Parakeet is transcription-only, review summary and issue extraction must stay disabled until an OpenAI-compatible chat provider is selected. Unsupported provider/model combinations must fail before transcription or issue extraction starts with clear setup guidance.

### Recovery

If the AI provider configuration is missing, invalid, or revoked when a session finishes recording:

- the completed session must remain preserved locally
- the library must expose that the session needs transcription retry
- the user must be able to restore or replace the key and retry transcription later

On macOS, if issue extraction fails after the transcript is ready, the saved session must show that the transcript is ready and extraction failed, and offer a retry, until an extraction succeeds. Only the kind of failure is saved, never the provider's error text.

When that saved kind of failure is the provider refusing the request — an
invalid or revoked key, or a refusal for another reason such as the region,
the model or the organisation — the notice must offer the AI provider settings
first and keep the retry as its second button; every other failure keeps the
retry alone. When no credential is saved at all, the notice offers the AI
provider settings alone, because a retry without a credential cannot work. The
decision comes from the saved kind of failure together with whether a
credential is saved now, never from whether a credential was present when the
failure happened: a revoked key is still saved. A refusal that is not about the
credential must not tell the person that the credential is wrong, and must
never be presented as a provider that is configured now: the message says that
the provider refused the request and what to check. A recording whose
transcription failed for that reason is decided the same way.

A saved key that was rejected is not enough to call the provider configured.
The app says that the provider is configured now only after the provider, its
key or its base URL has changed since the failure (#1504).

Every surface that shows a provider failure — the menu bar popover, the
recording panel, the notice, the session-list banner, the session-library card
and the automatic opening of Settings — must read one table of provider
failures, so that the same failure cannot be described one way on one surface
and another way on another. A refused request must keep the provider's reason
visible on every surface, during transcription and during issue extraction, and
must open Settings on the AI Engines pane, where the credential, the model and
the endpoint are.

On macOS, a recording that was interrupted or could not be finished or saved must not be lost:

- if the app stops during a recording, or stopping or combining the audio fails, the audio, screenshots and markers stay on this Mac and the session library lists them as an unfinished recording
- an unfinished recording offers an explicit Retry, which transcribes the audio that can be read and says when a track is missing, and a confirmed Delete
- recorded audio is deleted after transcription only once its transcript is in the session history, unless the user discards or deletes it
- a missing library index is rebuilt from the session files, and no session file is changed or deleted by the rebuild
- Delete All Local Data must include unfinished recordings, and must name what it could not delete

### Legacy Compatibility

Older sessions with legacy standalone marker data must remain readable in the current review and export flow.

## Evidence Capture Contract

### Audio Sources

BugNarrator records the microphone by default. Two additional sources are
available behind the experimental system-audio capture flag:

- system audio — what the Mac is playing, including other participants in a
  call or meeting
- mixed — microphone and system audio together

Both are off unless the user enables the experimental flag AND selects a
system-audio source AND ticks the recording-notice consent toggle. All three
are required; recording is refused with a consent error otherwise.

### Narration

BugNarrator is optimized for short, factual spoken narration during live testing.

The tester narration guidance is part of the supported workflow because better narration improves:

- transcript quality
- issue extraction quality
- screenshot correlation
- follow-up AI prompts for fixes

### Screenshot Capture

Screenshots are explicit user actions, not continuous capture.

Current macOS product behavior:

- screenshot capture is available only during an active session
- screenshot capture uses a drag-select overlay on macOS 14+
- `Esc` cancels screenshot selection without ending the recording
- each saved screenshot is attached to the active session
- each saved screenshot creates a linked timeline event at the same timestamp

## Review Workspace And Session Library Contract

The review experience must let the user inspect and refine a session before export.

The transcript view must preserve readable timestamped events.

The screenshots view must act as both:

- visual evidence list
- important-moments index

Extracted issues are drafts:

- they remain editable before export
- they preserve transcript evidence and timestamp context when available
- selection state for export must persist while the user refines them
- on macOS, each exported issue shows whether its export is confirmed (with a link), not confirmed or refused, and what to do next, or that the user marked it as a duplicate afterwards (with a link to the match); exporting again stays an explicit choice and looks for the issue in the tracker before it creates one

The session library is an archive of review sessions, not only a transcript list.

Deleting a session:

- removes it from the local library
- removes managed local screenshot files for that session
- does not remove files the user already exported outside BugNarrator

## Export And Artifact Contract

### Session Bundle

The canonical session bundle export always contains:

<!-- BEGIN SESSION-BUNDLE-LAYOUT always -->
- `transcript.md`
- `manifest.json`
- `screenshots/`
<!-- END SESSION-BUNDLE-LAYOUT always -->

The exact rendering of `transcript.md` is bound by
`contract-fixtures/transcript.golden.md` and byte-compared by both platforms.
`manifest.json` records what the bundle contains, including any screenshot the
export could not copy.

When issue extraction has run, the bundle also contains:

<!-- BEGIN SESSION-BUNDLE-LAYOUT whenIssueExtractionHasRun -->
- `summary.md` — the review summary and extracted issues
<!-- END SESSION-BUNDLE-LAYOUT whenIssueExtractionHasRun -->

A screenshot whose file has been moved or deleted degrades the export rather
than failing it: the bundle is written with the screenshots that remain and the
missing ones are named in `manifest.json`.

### Issue Export

BugNarrator supports selected-issue export to:

- GitHub Issues
- Jira Cloud

These integrations are explicitly experimental in the current product.

### Debug Bundle

The debug bundle is a support artifact.

It may include:

- app and macOS version information
- recent local logs
- safe session metadata

It must not include:

- raw AI provider credentials
- raw GitHub tokens
- raw Jira tokens
- other raw credentials

## Credentials, Permissions, And Privacy Model

### At-Rest Protection Scope

Encryption at rest is partial by decision (#954). On macOS, session bodies and the
library index are AES-GCM encrypted with a device-scoped Keychain key;
screenshots, preserved recording audio, and the operational log are plaintext
files.

Windows protects newly saved session metadata, transcript/review text and draft
notes with AES-GCM and current-user DPAPI-wrapped per-file keys. Legacy Windows
plaintext files remain readable and upgrade on save, not in a background
migration. Explicit exports remain plaintext on both platforms. See
[SECURITY.md](../../SECURITY.md#at-rest-encryption-and-recoverability) for the
exact scope and platform-specific recovery limits.

The asymmetry is deliberate: screenshots must remain openable by Finder and
Preview and renderable by the thumbnail cache, and preserved audio must be
re-readable for retry transcription. A decrypt-to-temp scheme would place a
plaintext copy on disk during use anyway.

The contract this sets: **no BugNarrator surface may claim encryption broader
than the table in SECURITY.md.** Whole-directory protection is FileVault's job,
and the docs say so rather than implying the app provides it.

### Recording Consent

System-audio and mixed capture record voices other than the operator's. Whether
that is lawful depends on where every participant is, and in all-party-consent
jurisdictions it requires everyone's agreement — not just the person running
BugNarrator.

The product's contract is therefore:

- the capability is off by default and gated behind an experimental flag
- selecting a system-audio source surfaces a consent notice naming other
  people's voices explicitly
- the acknowledgment is persisted per user, and capture is refused until it is
  given (`AppError.systemAudioConsentRequired`)
- the acknowledgment is an acknowledgment of the operator's responsibility.
  BugNarrator cannot obtain consent from the other participants and does not
  claim to

Captured audio follows the same egress rules as any other recording: local
until transcription runs, then sent to the configured AI provider unless that
provider is local.

### Credentials

BugNarrator does not ship with built-in AI access or credits.

Users must provide their own credentials for:

- AI-provider transcription and issue extraction
- GitHub export
- Jira export

Credential expectations:

- store secrets in secure platform storage when available
- otherwise keep them only for the active run
- never bundle them in source code, logs, debug bundles, or release artifacts

### Permissions

BugNarrator requests permissions only when required by the user action.

Current product behavior:

- microphone permission is requested when starting recording
- screen-recording permission is requested when capturing screenshots
- screenshot permission failure does not invalidate the recording session
- Accessibility permission is not required for the core workflow

### Privacy And Data Handling

Data that remains local unless the user explicitly exports it:

- session history
- transcript results returned from the configured AI provider
- screenshots and screenshot metadata
- extracted issue drafts
- debug bundles
- session bundles

Data sent off-device only when the user invokes the relevant workflow:

- recorded audio for configured-provider transcription
- transcript context for summary or issue extraction
- selected issue payloads for GitHub or Jira export

BugNarrator does not include automatic telemetry or remote log shipping.

## Accessibility Contract

BugNarrator must support keyboard-first use across the core product surfaces.

At minimum, the product contract requires:

- keyboard navigation across the menu bar window, recording controls, session library, review workspace, and settings
- visible and logical focus behavior
- explicit labels for controls that are not self-describing from visible text alone
- selected-state semantics for custom filters, tabs, and selection controls
- meaningful status and feedback announcements for transient but important workflow changes
- readable error and recovery messaging

Validation remains partly manual, but these expectations are product requirements, not optional polish.

## Experimental Features, Limitations, And Parity Notes

Current experimental areas:

- system-audio and mixed audio capture (off by default; requires an explicit
  recording-consent acknowledgment — see Recording Consent above)
- GitHub issue export
- Jira issue export

Current platform parity note:

- macOS is the shipped product today
- Windows is an in-progress native implementation that must preserve this spec’s workflow, terminology, and artifact contracts unless an explicit parity decision says otherwise

Cross-platform decisions must also follow [docs/CROSS_PLATFORM_GUIDELINES.md](../CROSS_PLATFORM_GUIDELINES.md).
