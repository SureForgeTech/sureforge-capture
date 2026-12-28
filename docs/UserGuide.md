# SureForge Capture User Guide

Structured counterpart: [docs/user/user-manual.md](user/user-manual.md), which is authoritative for setup and the short workflow (and is the copy published on the docs site). This guide is the detailed reference, authoritative for feature detail, troubleshooting and privacy. Where they disagree, the manual's setup steps win and this file is corrected.

SureForge Capture (formerly BugNarrator) is a macOS menu bar app for narrated software testing sessions. It helps developers, testers, and product owners talk through a workflow, capture evidence, and turn that session into a transcript plus draft issues they can review or export.

SureForge Capture intentionally runs as a single-instance app. If you open it again while it is already running, the existing instance should come forward and the second copy should exit. This avoids duplicate menu bar items and protects local session integrity.

## Getting Help

- [Download the latest macOS release](https://github.com/SureForgeTech/sureforge-capture/releases/latest)
- [Report a Bug](https://github.com/SureForgeTech/sureforge-capture/issues/new)
- [Request a Feature](https://github.com/SureForgeTech/sureforge-capture/issues/new)
- [Support Development](https://www.paypal.com/donate/?hosted_button_id=FWFQ6KCZBWWH8)

## What SureForge Capture Is

SureForge Capture is built for software walkthroughs and testing passes where you want to keep reviewing the target app instead of stopping to type notes.

It helps you:

- record narrated testing sessions
- create a transcript after the session ends
- attach screenshots to the review session and turn them into timeline markers automatically
- generate a review summary
- extract draft bugs, UX issues, enhancements, and follow-up questions
- export selected issues to GitHub Issues or Jira Cloud with experimental integrations
- browse and clean up old sessions from a session library

## Download And Installation

### Install From The DMG

1. Download the latest macOS release from [GitHub Releases](https://github.com/SureForgeTech/sureforge-capture/releases/latest).
2. Open the downloaded DMG.
3. Drag `BugNarrator.app` into `Applications`.
4. Launch `BugNarrator.app` (SureForge Capture) from `Applications`.

SureForge Capture releases are signed with a `Developer ID Application` certificate, notarized by Apple, and stapled, so macOS will not show the "unidentified developer" warning. A first launch of any downloaded app still shows the standard one-time "downloaded from the Internet" confirmation. If macOS reports an unidentified developer, do not bypass it — verify the DMG against the published `.sha256` checksum and report it.

### macOS Requirements

- macOS 14 or later
- microphone permission for recording
- Screen Recording permission if you want screenshot capture
- your own AI provider configuration for transcription and issue extraction

## First Run

1. Launch SureForge Capture and confirm the menu bar icon appears.
2. Open `Settings`.
3. Choose an AI provider.
4. Enter the required API key or base URL for that provider, or leave the key blank for `Local (Parakeet)`.
5. Optionally click `Validate Key` or `Validate Connection`.
6. Optionally assign global hotkeys for `Start Recording`, `Stop Recording`, and `Capture Screenshot`. They begin as `Not Set` until you choose them.
7. Click `Show Recording Controls`.
8. Start a session with `Start Recording`.

The welcome tour walks the same setup. Its provider step offers two choices before the link to the full settings: **Free, on this Mac** (Local Parakeet: no key, nothing is uploaded, about 2.5 GB download) and **Use my OpenAI key** (the audio goes to OpenAI, and OpenAI bills you). A choice selects that provider and opens Settings on the `AI Engines` pane, where the download or the key field is; nothing is downloaded and nothing is sent without a further click there. A choice never deletes a key you already saved, and the tour names the provider in use when you already have a working one. `Other providers` stays a link to the settings.

When `OpenAI` is selected and no key is saved yet, the key field shows a **Get an OpenAI key** link that opens OpenAI's key page in your browser, plus three steps: sign in, add credit to the account, create a key and paste it here. A ChatGPT subscription does not include API use; API use is billed by OpenAI separately. The link is a fixed OpenAI address and never carries your key or anything else of yours. The key field also shows what a 10-minute recording costs with the selected transcription model, using the price published on that model's own OpenAI page, the day that price was read, and a link to [OpenAI API pricing](https://openai.com/api/pricing/). Finding issues in a transcript costs extra, because issue extraction uses a separate model.

SureForge Capture does not ship with built-in AI access or credits. `OpenAI` is the hosted default provider and requires your own API key. You can also select `OpenAI-Compatible` for an enterprise gateway or hosted compatible provider, `Local-Compatible` for local or self-hosted OpenAI-compatible endpoints, or `Local (Parakeet)` for transcription on this Mac through `http://127.0.0.1:8422`; that local server refuses every request that does not carry the private access token it shares with SureForge Capture — except the health check, which answers a proof challenge instead of the token — so no process that cannot read the user's own token file can drive the model or receive the recording. When an older managed local server needs the authenticated protocol, SureForge Capture updates it before launch, preserving downloaded models and the shared token. Settings also offers **Update local helper** for an installed helper that is stopped, and shows **Update local server** on the helper control when an installed helper needs an upgrade. A compatible download and verification must succeed before replacement; only verified, same-user managed helper processes are stopped. If the previous helper does not stop, the update leaves the installed server unchanged. Open Activity Monitor, find `bugnarrator-transcription`, stop it (Force Quit if needed), then retry the update in Settings. If another program occupies the server port, stop that program yourself. If you run this repository's `server.py` by hand, update the source and restart it.

`Local (Parakeet)` does not use an API key and does not upload audio, but the local server must be installed and running before transcription. To set up from the app, select Local (Parakeet) in Settings > AI Engines and click **Install local transcription**. First-time setup downloads the helper and roughly 2.51 GB of Parakeet model files. The updated helper reports download progress, verifies the files, and loads the model before showing **Ready for transcription**. If the download stops, retry setup to reuse cached data. AI Engines links to the model source and CC BY 4.0 license. If an older helper is running, stop it and choose **Update local helper** once an updated signed helper is available. For a manual setup, download `bugnarrator-transcription-macos-arm64.dmg` from the [latest release](https://github.com/SureForgeTech/sureforge-capture/releases/latest), verifying the published checksum, opening the disk image, copying `bugnarrator-transcription` to a local folder, and running `./bugnarrator-transcription --preload` in Terminal — it is signed and notarized, and needs no Python or source checkout. For manual setup, leave that Terminal process running while you use Parakeet. Long recordings are processed in bounded local chunks and can take several minutes; SureForge Capture waits for the active local inference instead of starting duplicate retries. The transcription window shrinks while the server is over its memory limit (`--max-memory-mb`, off by default), so a long recording stays within a bounded footprint instead of growing with its length; the server keeps the model resident after the first transcription — `--preload` only moves the loading to startup — so the resident cost is a steady baseline rather than an idle unload, and `local-transcription/profile_memory.py` measures it on the target machine. It is transcription-only; review summary and issue extraction still require an OpenAI-compatible chat provider. Hosted provider usage may incur charges on that provider account.

## Core Workflow

### Start A Narrated Testing Session

Open the recording controls window from the menu bar, or use your configured start hotkey if you assigned one. Global hotkeys are optional and start as `Not Set`, while the recording controls window remains the main control surface. SureForge Capture records in the background while you keep working in other apps. The start shortcut opens compact recording controls without taking keyboard focus from the app you are testing.

The recording controls window includes:

- `Start Recording`
- `Stop Recording`
- `Capture Screenshot`

You can keep using global hotkeys if you assign them in Settings, but the recording controls window is still the main control surface during a live review.

### Stop A Session

When you finish, stop the session from the control window or a stop hotkey you explicitly assigned. SureForge Capture then preserves the finished audio inside the session artifacts and, when your AI provider configuration is available, uploads the recorded audio to the configured provider and waits for the transcript result.

If the provider configuration is missing, invalid, or revoked at stop time, the session still stays in the library as a retryable item. Restore or replace the configuration in `Settings`, then open the session again and retry transcription from the preserved session.

### Review The Session

After transcription completes, SureForge Capture opens the session library so you can inspect the transcript timeline, screenshots, review summary, and extracted issues in one place.

The intended mental model is:

`record → review → refine → export`

## Tester Narration Guide

Good sessions come from short, factual narration. SureForge Capture can produce better transcripts, better bug summaries, cleaner repro steps, and better Codex or Claude follow-up prompts when the recording clearly states what you were testing, what you expected, and what actually happened. Unrelated chatter makes bug extraction harder.

Use this pattern during live testing:

1. Start with environment context.
   - `This is BugNarrator version [version] on macOS [version] on Apple Silicon. Installed from the DMG.`
   - `This is a fresh install.`
   - `This is an upgraded install over an older version.`
2. State the goal of the test.
   - `I'm testing first-launch microphone and screen recording permissions.`
   - `I'm testing that starting and stopping a recording creates a transcript and saved screenshots at the right moments.`
3. Narrate each action as you do it.
   - `I'm clicking Start Recording now.`
   - `I'm opening Settings.`
   - `I'm stopping the session now.`
4. State the expected behavior before or during the action.
   - `I expected a macOS permission prompt here.`
   - `I expected the transcript to appear in the session library.`
5. State the actual behavior immediately when something is wrong.
   - `The prompt did not appear.`
   - `The session stopped, but no transcript was created.`
6. Call out system state when it matters.
   - `BugNarrator is not listed under Microphone in Privacy & Security.`
   - `The microphone toggle is already enabled.`
   - `I reopened BugNarrator after changing permissions.`
   - `I'm launching the app from Applications, not from Xcode.`
7. Mention timing or responsiveness when it is relevant.
   - `I waited ten seconds and no prompt appeared.`
   - `The window lost focus after I clicked Start Recording.`
   - `The spinner stayed visible for about twenty seconds.`
8. Use screenshot capture when something looks wrong, and say why.
   - `I'm taking a screenshot here because the permission prompt is missing.`
   - `I'm taking a screenshot here because this button is disabled unexpectedly.`
9. End with a one- or two-sentence outcome summary.
   - `Ending test: recording started, but permissions were not granted correctly.`
   - `Ending test: transcript, screenshot, and summary all appeared as expected.`

### Word-For-Word Example

You can follow this script almost exactly:

- `This is BugNarrator version [version] on macOS [version] on Apple Silicon.`
- `I'm testing first-launch microphone and screen recording permissions.`
- `I'm clicking Start Recording now.`
- `I expected a macOS permission prompt here.`
- `The prompt did not appear.`
- `BugNarrator is not listed under Microphone in Privacy & Security.`
- `I'm taking a screenshot here because the prompt is missing.`
- `Ending test: recording started, but permissions were not granted correctly.`

### Do This / Avoid This

Do this:

- use short, factual sentences
- say one action at a time
- say what you expected and what actually happened
- mention version, install method, permissions state, or app location when they matter
- capture a screenshot when a visual problem or missing prompt is important

Avoid this:

- unrelated chatter or side conversations
- long theories while the problem is still happening
- vague comments like `it broke` without describing what broke
- mixing multiple issues into one sentence
- waiting until the end of the session to describe the main failure

## Core Features

### Recording Narrated Testing Sessions

Recording is designed for real software review work. You can switch apps, click, type, and navigate normally while the microphone session continues in the background.

### Transcript Generation

SureForge Capture generates the transcript only after the session ends. It does not try to type live dictation into the active app.

### Screenshot Capture

Use screenshot capture to save visual evidence during a review. On macOS 14 and later, SureForge Capture uses ScreenCaptureKit plus a drag-selection overlay that works like a lightweight macOS capture tool. Press `Capture Screenshot`, drag across the area you want, release to save it, or press `Esc` to cancel. Each screenshot is attached to the current session, automatically creates a timeline moment at the same timestamp, and appears in the `Screenshots` tab with a thumbnail, timestamp, and linked context when available.

### Review Summary

The summary view gives you a quick understanding of what the session covered before you read the full transcript.

### Issue Extraction

Issue extraction creates reviewable draft issues in categories such as:

- Bug
- UX Issue
- Enhancement
- Question / Follow-up

Each extracted item keeps evidence from the transcript and should be reviewed before export.

### Export Session Bundle

Use this when you want a portable local copy of the session. The bundle includes:

- `transcript.md`
- `summary.md` — the review summary and extracted issues, when issue extraction has run
- `screenshots/`
- `manifest.json` — what the bundle contains, including any referenced screenshot files that were no longer on disk at export time

### Export To GitHub (Experimental)

After you configure your GitHub token, repository owner, and repository name in Settings, you can export selected extracted issues as GitHub Issues. This integration is currently experimental.

### Export To Jira (Experimental)

After you configure your Jira Cloud URL, email, API token, project key, and issue type in Settings, you can export selected extracted issues as Jira issues. This integration is currently experimental.

### Export Debug Bundle

Use `Export Debug Bundle` when you need a fuller support package for a GitHub issue. Hold `Option` while the menu bar window is open to reveal the action. The bundle includes:

- `system-info.json`
- `app-version.txt`
- `macos-version.txt`
- `recent-log.txt`
- `session-metadata.json`

The bundle is local-only and intentionally excludes API keys, GitHub tokens, Jira tokens, and other raw credentials.

## Session Library

The session library is the main place to revisit earlier work.

You can:

- browse `Today`, `Yesterday`, `Last 7 Days`, `Last 30 Days`, or `All Sessions`
- use a custom date range
- search transcript text, titles, and summaries
- sort by newest first or oldest first
- open a detail pane with the transcript timeline, screenshots, summary, and extracted issues
- delete sessions you no longer need

SureForge Capture keeps lightweight session-library metadata in memory so bigger histories remain more responsive when you switch filters, search, sort, or jump between sessions quickly.

Treat the session library as an archive of review sessions rather than a plain transcript list. It is where you compare evidence, refine extracted issues, and decide what should be exported.

The right-hand review workspace is organized around clear tabs so you can move between:

- Transcript
- Screenshots
- Extracted Issues
- Review Summary

If issue extraction returns no draft issues, SureForge Capture keeps the review flow on `Summary` instead of leaving you in an empty `Extracted Issues` view.

If the transcript is ready but issue extraction failed, the session says so at the top, also after a relaunch. **Retry Issue Extraction** tries again. When the provider refused the request — an invalid or revoked key, or a refusal for another reason such as the region, the model or your organisation — or no key was set, the notice shows **Open Settings** first, which opens Settings on the `AI Engines` pane, and keeps **Retry Issue Extraction** as the second button. Other failures keep the retry alone. A refusal is not always the key's fault: the message says that the provider refused the request and what to check, not that the key is wrong. A recording that is waiting for transcription retry is decided the same way: the saved reason of the failure, not whether a key happens to be in the keychain now.

Older sessions that already contain standalone markers still render safely in the transcript timeline and exports.

Deleting a session removes it from the library immediately and also removes local screenshot files that SureForge Capture manages for that session. Exported files outside the app are not deleted.

## Support Development

SureForge Capture is free to use. Donations are optional and separate from any hosted AI-provider costs.

- [Open the PayPal support page](https://www.paypal.com/donate/?hosted_button_id=FWFQ6KCZBWWH8)

## Reporting A Bug

If you need help with a problem:

1. Reproduce the issue if you can.
2. Hold `Option` while the menu bar window is open and use `Export Debug Bundle`.
3. Attach the bundle to your GitHub issue.
4. If the problem affects a specific session, attach an exported session bundle or relevant screenshots too.

SureForge Capture keeps diagnostics local until you explicitly export or copy them for support.

## Troubleshooting

### No Transcript Generated

- confirm your AI provider configuration is valid in `Settings`
- validate the key if needed
- for hosted providers, confirm the Mac has network access
- for `Local (Parakeet)`, confirm the local transcription server is running and `Check Server` succeeds; long recordings can take several minutes to transcribe
- retry with a short test recording to rule out an empty or corrupt audio file

### Microphone Permission Problems

- use SureForge Capture's `Open Microphone Settings` button if it appears in the menu bar window
- or open `System Settings > Privacy & Security > Microphone`
- verify microphone permission is turned on for BugNarrator (SureForge Capture); System Settings lists the app as BugNarrator
- if SureForge Capture says microphone access is restricted, also check device-management, parental-control, or workplace policy restrictions
- if SureForge Capture says audio capture is unavailable even though permission is enabled, check that an input device is connected and not already failing at the macOS level
- if you are testing from Xcode or `DerivedData`, keep launching the same local app copy or switch to the signed DMG build; macOS may treat different local build paths as different apps for microphone approval
- if repeated local builds are cluttering Launch Services or permission state, run `./scripts/cleanup_local_build_apps.sh` from the repo root so only the installed `Applications` copy remains active
- restart the app after changing permission settings if needed

### SureForge Capture Opened Twice

- SureForge Capture is designed to allow only one running instance
- if you try to launch a second copy, the existing instance should become active and the new copy should exit
- if you see two SureForge Capture menu bar items at once, quit both copies and relaunch the copy in `Applications`

### Provider Credential Missing

- open `Settings`
- choose an AI provider and enter your own provider credential or base URL when that provider requires one
- for `Local (Parakeet)`, confirm the local server is running instead of adding an API key
- click `Validate Key` or `Validate Connection` if you want to check it before transcription or issue extraction
- SureForge Capture stores provider credentials in macOS Keychain when available
- if a completed session could not be transcribed because the provider configuration was missing at stop time, keep the session and retry after restoring the configuration

### Provider Credential Rejected Or Revoked

- open `Settings`
- replace the provider credential or fix the configured endpoint/model
- click `Validate Key` or `Validate Connection`
- try the preserved session again after the provider accepts the new configuration

### Screenshots Not Appearing

- confirm the session was actively recording when the screenshot was requested
- after pressing `Capture Screenshot`, drag to select a real on-screen region before releasing the mouse
- press `Esc` if you want to cancel the selection without saving anything; SureForge Capture keeps recording and shows a lightweight cancellation message instead of a blocking error
- use SureForge Capture's `Open Screen Recording Settings` button if it appears in the menu bar window
- or open `System Settings > Privacy & Security > Screen & System Audio Recording`
- confirm Screen Recording permission is turned on for BugNarrator (SureForge Capture) if macOS prompted for it; System Settings lists the app as BugNarrator
- remember that this permission is only needed for screenshots; audio recording and transcription can still continue without it
- remember that audio recording can continue even if screenshots are unavailable
- try another screenshot to rule out a temporary storage failure

### Export Errors

- for GitHub, verify the token, repository owner, and repository name
- for Jira, verify the base URL, email, API token, project key, and issue type
- confirm your Mac still has network access

## Backups And Moving To A New Mac

Your transcripts and the search index are encrypted on disk with a key that is
tied to this Mac. Screenshots and recorded audio are stored as ordinary files
and are not encrypted. If you
restore from Time Machine, move with Migration Assistant, or lose the machine,
the session files come back but the key does not — and the library cannot be
read.

Before you migrate or retire a Mac, run **Settings > Diagnostics & Privacy >
Export Data**. That writes your sessions as plain JSON that opens anywhere.
Because it is plain, keep it somewhere you would be comfortable keeping the
transcripts themselves.

## Using SureForge Capture With OpenWhispr

[OpenWhispr](https://github.com/OpenWhispr/openwhispr) is a separate dictation app for macOS and Windows: press a hotkey, speak, and the text is pasted at the cursor. It runs alongside SureForge Capture without changes. The same advice holds for other dictation apps that paste at the cursor.

- **Hotkeys do not clash by default.** OpenWhispr's default hotkey is the Globe key on macOS and Control+Windows on Windows, neither of which includes a letter key. SureForge Capture shortcuts always combine at least one modifier with a key (the suggested macOS ones are Ctrl+Opt+Cmd+F, Ctrl+Opt+Shift+Cmd+F and Ctrl+Opt+Shift+Cmd+S), and SureForge Capture refuses a shortcut with no modifier. On Windows, do not give SureForge Capture a shortcut built on Control+Windows, because pressing it would also trigger OpenWhispr. If you change OpenWhispr's hotkey, pick one that SureForge Capture does not use.
- **The microphone is shared.** Both apps can use the microphone at the same time. Do not dictate while a SureForge Capture session is recording, or your dictated words are narrated into the session and heard by the transcript. Likewise, turn off OpenWhispr's automatic meeting transcription while you record a session, so the two do not both transcribe the same call.
- **Dictating into SureForge Capture works.** OpenWhispr pastes into whichever text field has focus, including the fields in SureForge Capture's windows.
- **Permissions are separate.** Each app asks for its own Microphone approval. SureForge Capture does not need Accessibility or Input Monitoring; dictation apps do, and you grant those to them only.
- **The local transcription server is not an OpenWhispr backend.** OpenWhispr's Self-Hosted mode sends plain audio uploads with no extra headers. SureForge Capture's local transcription server answers only requests that carry its secret token, which is kept in a file only your user account can read. An upload without that token is refused, so pointing OpenWhispr's Self-Hosted mode at it does not work.

## Recording Consent

SureForge Capture records your microphone by default. It can also record **system
audio** — everything your Mac is playing, which on a call or in a meeting means
other people's voices — and a **mixed** mode that captures both.

System audio capture is off unless you turn on the experimental toggle, pick a
system-audio source, and tick the consent notice. Until you do all three,
recording is refused.

**Getting consent is your responsibility.** Many jurisdictions — including
California, Illinois, Washington, and much of the EU — require *every*
participant to agree before a conversation is recorded, not just the person
doing the recording. SureForge Capture cannot ask them for you and does not try to.
Tell people they are being recorded before you start.

Recorded audio follows the normal path: stored locally, and sent to your
configured AI provider only when transcription runs. If that provider is
`Local (Parakeet)`, the audio never leaves your Mac.

## Privacy

What stays local on your Mac:

- saved session history
- screenshot-driven timeline markers and older marker data from existing sessions
- screenshot image files, unless you turn on screenshot upload (see below)
- extracted issue drafts
- exported session bundles

What is sent to the configured AI provider:

- for hosted or compatible providers, recorded audio after you stop a session and request transcription
- for `Local (Parakeet)`, audio is processed by the local server on this Mac instead of uploaded
- transcript context used for review summary or issue extraction when a chat-capable provider is selected
- screenshot filenames and timestamps during issue extraction, so the model can tie your narration to a capture
- the screenshot images themselves, but only when Settings > Diagnostics & Privacy > "Send screenshots to the AI provider" is on. It is off by default
- when duplicate review runs, the titles and summaries of candidate issues fetched from your GitHub or Jira tracker

SureForge Capture does not continuously stream live audio to any AI provider while you are still recording.

## More Documentation

## Running The Windows Suite From macOS

If you are running the Windows test suite locally from a macOS worktree, the
normal `dotnet restore` step can fail to reach `https://api.nuget.org/v3/index.json`
on this host even when `curl` against the same URL returns HTTP 200. This does
not affect CI; it is a local-developer workaround only.

From a fresh worktree, restore from the already-populated local NuGet cache,
then build without restoring again before invoking the PowerShell test harness:

```sh
dotnet restore windows/BugNarrator.Windows.sln --source "$HOME/.nuget/packages"
dotnet build windows/BugNarrator.Windows.sln -c Debug --no-restore
pwsh -File windows/scripts/test-windows.ps1 -Configuration Debug -NoBuild
```

If you need a release build, switch both commands to `Release` and keep
`-NoBuild` on the PowerShell step so it reuses the offline-restored build
output.

- [Quickstart](../QUICKSTART.md)
- [Distribution and DMG packaging](Distribution.md)
- [Security Notes](../SECURITY.md)
- [Project release history](../CHANGELOG-archive.md)
