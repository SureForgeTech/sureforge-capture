<!-- GENERATED FILE — DO NOT EDIT.
     Source: docs/user/user-manual.md
     Regenerate with: scripts/sync_site_docs.py
     Checked by scripts/validate.sh; edit the source instead. -->

# User Manual

This is the canonical structured user manual for SureForge Capture, authoritative for setup and the short workflow. It is the copy published on the docs site. The companion guide is authoritative for feature detail, troubleshooting and privacy; when the two disagree, this manual's setup steps win and the guide is corrected.

Detailed companion guide:

- [docs/UserGuide.md](https://github.com/SureForgeTech/sureforge-capture/blob/main/docs/UserGuide.md)

## What SureForge Capture Is

SureForge Capture (formerly BugNarrator) is a macOS menu bar app for narrated software testing sessions. It helps you:

- record a spoken review session
- capture screenshots as evidence during the session
- transcribe the session
- review transcript, screenshots, summary, and extracted issues
- export a session bundle or selected issues

## Before You Start

You need:

- a macOS 14 or later Mac
- your own AI provider configuration for transcription and issue extraction
- microphone permission for recording
- Screen Recording permission if you want screenshots

System Settings lists the app as BugNarrator (in Privacy & Security and Login Items), so turn on BugNarrator there.

## Install

1. Download the latest DMG from GitHub Releases.
2. Open the DMG.
3. Drag `BugNarrator.app` into `Applications`.
4. Launch the installed app from `Applications`.

## First-Run Setup

1. Open the menu bar item.
2. Open `Settings`.
3. Choose an AI provider.
4. Enter the required API key or base URL, or leave the key blank for `Local (Parakeet)`.
5. Optionally validate the key or connection.

The welcome tour walks the same setup. Its provider step offers two choices before the link to the full settings:

- **Free, on this Mac** — Local Parakeet: no key, nothing is uploaded, about 2.5 GB download.
- **Use my OpenAI key** — the audio goes to OpenAI, and OpenAI bills you.

A choice selects that provider and opens `Settings` on the `AI Engines` pane, where the download or the key field is. Nothing is downloaded and nothing is sent until you click it there. A choice never deletes a key you already saved, and the tour says which provider is in use when you already have a working one. `Other providers` links to the same pane for every other provider.

When `OpenAI` is selected and no key is saved yet, the key field shows a **Get an OpenAI key** link that opens OpenAI's key page in your browser, plus three steps: sign in, add credit to the account, create a key and paste it here. A ChatGPT subscription does not include API use; API use is billed by OpenAI separately. The link is a fixed OpenAI address and never carries your key or anything else of yours. The key field also shows what a 10-minute recording costs with the selected transcription model, using the price published on that model's own OpenAI page, the day that price was read, and a link to [OpenAI API pricing](https://openai.com/api/pricing/). Finding issues in a transcript costs extra, because issue extraction uses a separate model.

SureForge Capture does not ship with built-in AI access or credits. `OpenAI` remains the hosted default provider and requires your own API key. `OpenAI-Compatible` and `Local-Compatible` endpoints can also be configured when they expose the APIs SureForge Capture needs. `Local (Parakeet)` transcribes on this Mac through `http://127.0.0.1:8422`, does not use an API key, and does not upload audio. SureForge Capture and that local server share a private access token, so no process that cannot read the user's own token file can drive the model or receive the recording. When an older managed local server needs the authenticated protocol, SureForge Capture updates it before launch, preserving downloaded models and the shared token. Settings also offers Update local helper. A compatible download and verification must succeed before replacement; only verified, same-user managed helper processes are stopped. If the previous helper does not stop, the update leaves the installed server unchanged. Open Activity Monitor, find `bugnarrator-transcription`, stop it (Force Quit if needed), then retry **Update local helper** in Settings. If another program occupies the server port, stop that program yourself. If you run this repository's `server.py` by hand, update the source and restart it.

`Local (Parakeet)` is transcription-only. Review summary and issue extraction still require an OpenAI-compatible chat provider.

To set up `Local (Parakeet)` from the app, open `Settings` > `AI Engines`, choose `Local (Parakeet)`, and click **Install local transcription**. First-time setup downloads the helper and about 2.51 GB of model files. The app shows **Ready for transcription** once the model is loaded. If an older helper is running, stop it and choose **Update local helper** to install the latest compatible signed helper, keeping your model files. Settings can also show **Update local server** for a helper that needs an upgrade. The local server requires an Apple silicon Mac; on other Macs, choose another provider.

## Recording Workflow

1. Click `Show Recording Controls`.
2. Click `Start Recording`.
3. Speak while you continue using the app you are reviewing.
4. Use `Capture Screenshot` when something important or broken appears.
5. Click `Stop Recording`.

The recording controls window stays open until you close it. Once microphone access is granted, a session started from the start shortcut opens the compact recording controls without taking keyboard focus from the app you are testing. The first microphone prompt, a blocked microphone state, and a start that needs attention bring SureForge Capture forward.

If the AI provider configuration is missing, invalid, or revoked when the recording finishes, SureForge Capture preserves the finished session in the library so you can restore the configuration and retry transcription later.

If the app stops during a recording, or a recording cannot be finished, the session library lists it as an unfinished recording, as long as the app could save its record of the recording. On a full disk it may not be able to; the audio is then still in the app's `RecoveredRecordings` folder, but without an entry in the library. Choose `Retry` to transcribe the audio that was kept, or `Delete` to remove it with its screenshots and markers.

Finished sessions waiting for transcription retry are surfaced in the menu bar window and at the top of the session-library list after relaunch.

If the transcript is ready but issue extraction failed, the session says so at the top, also after a relaunch. Choose `Retry Issue Extraction` to try again. The notice also offers `Open Settings`, which opens `Settings` on the `AI Engines` pane, when the failure was about the provider — a missing, invalid or revoked key, or a request the provider refused — and it offers `Open Settings` instead of the retry when no key is saved right now, because a retry cannot work without one. Other failures keep the retry alone. A refusal is not always the key's fault: the message says that the provider refused the request and what to check, not that the key is wrong.

## Review Workflow

After transcription finishes, SureForge Capture opens the session library so you can review:

- Transcript
- Screenshots
- Extracted Issues
- Summary

## Export Options

Current export options:

- `Export Session Bundle`
  creates `transcript.md`, a `screenshots/` folder, and `manifest.json`, plus
  `summary.md` (review summary and extracted issues) when issue extraction has run
- `Export to GitHub (Experimental)`
- `Export to Jira (Experimental)`

Under each extracted issue you sent to GitHub or Jira, the review shows the result, also after a relaunch:

- exported, with a link to the issue in the tracker
- not confirmed: no clear reply came, so the issue may already be there. Send it again with the target named there; SureForge Capture looks for it first
- refused: check the target and your access to it, then send it again
- marked as duplicate, with a link to the issue you matched it to: shown when an export was refused or not confirmed and you then chose Mark as Duplicate. You can still send it again and choose Export as New

No result under an issue means that it was not sent. An issue you only marked as a duplicate shows none either, unless you had sent it before. Deleting the local data clears all results. If the saved results cannot be read, a note above the issues says so.

## Accessibility

SureForge Capture supports keyboard-first use across the menu bar window, recording controls, session library, and settings.

- the recording controls window exposes a default action for the main enabled recording button and uses `Esc` to close
- custom session-library filters, tabs, and export controls announce labels and selected state for VoiceOver
- settings fields and hotkey controls use explicit labels instead of relying only on placeholder text

Accessibility validation is still an active maintenance area. If a screen reader or keyboard-only flow feels unclear, export a debug bundle and report the issue so the exact surface can be audited.

## Troubleshooting

Common fixes:

- microphone blocked: use `Open Microphone Settings`
- screenshot blocked: use `Open Screen Recording Settings`
- invalid AI provider setup: open `Settings`, replace the credential or fix the endpoint/model, and retry

For support, hold `Option` while the menu bar window is open to reveal `Export Debug Bundle`.

## Related Docs

- [Detailed User Guide](https://github.com/SureForgeTech/sureforge-capture/blob/main/docs/UserGuide.md)
- [Tester Narration Guide](https://github.com/SureForgeTech/sureforge-capture/blob/main/docs/UserGuide.md#tester-narration-guide)
- [Onboarding Guide](https://github.com/SureForgeTech/sureforge-capture/blob/main/docs/onboarding/getting-started.md)
