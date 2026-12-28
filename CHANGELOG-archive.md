# Changelog Archive

## 1.2.2 - 2026-12-28

- [FIX] One table decides what every provider failure says: a refused request keeps the provider's reason on the menu bar, the recording panel, the notice, the session list and the session library, never says that the provider is configured now, and opens Settings on the AI Engines pane (#1504).
- [FIX] A rejected key that is still saved is no longer called "configured now": the app says so only after the provider, its key or its address changed (#1504).
- [FIX] When the provider refuses a transcription, its reason stays visible after the recording is saved and after a retry, instead of "is ready; retry" (#1504).
- [FIX] The welcome tour cannot change the provider while a recording, a transcription or an issue extraction is in progress, so a recording cannot be sent to another service than the one it was started with (#1504).
- [SECURITY] The docs site dependency lockfile now resolves `domutils` 4.1.0 through a local compatibility wrapper that restores the legacy `isTag` helper for older Cheerio/RenderKid consumers, and `parse5` 8.1.1, to clear the open Dependabot alerts (#1508).
- [FEATURE] Each extracted issue shows whether its export to GitHub or Jira is confirmed, not confirmed or refused, or that you marked it as a duplicate afterwards, with a link to the tracker issue or what to do next, also after the app is reopened (#1482).
- [FIX] An issue that was already sent is also recognized when the repository's or project's ID became known only later, so sending it again does not create a second one. When earlier exports of an issue are still open, each of them is looked for in the tracker first (#1482).
- [FIX] After you switch to another Jira server, an issue that was sent to the old one is no longer shown as already sent when both have a project with the same key. It is looked for on the new server and created there when it is missing. If the server only got a new address, the issue is found again and its link is updated (#1482).
- [FIX] Exporting to GitHub and to Jira in the same run no longer drops the saved results of the other one. A dropped result lost its link, and sending that issue again after a restart could create a second copy in the tracker. Deleting the local data now also clears the export history of the running app (#1482).
- [FIX] When GitHub or Jira refuses an issue, the export receipt keeps that result instead of being deleted. Exporting it again first looks for the issue in the tracker, and a refusal that follows an unclear reply no longer hides that the issue may already exist. A rate limit or a timeout is not taken for a refusal. When GitHub cannot finish that search, the export stops instead of risking a second issue (#1482).
- [FIX] When a transcript is ready but issue extraction failed, the session says so at the top, with a retry, and a way to Settings when the AI provider rejected the key. It still says so after the app is reopened. The note goes away once an extraction succeeds (#1481).
- [INTERNAL] A unit test takes a synthetic session from recording through review, an edited draft issue and export, and `docs/testing/review-rehearsal.md` walks a maintainer through the same steps without an AI provider or issue tracker (#1483).
- [FEATURE] The OpenAI key field now links to OpenAI's key page with the three steps to a key and the note that a ChatGPT subscription is not API use, and it shows what a 10-minute recording costs with the selected transcription model, read from that model's own OpenAI page (#1504).
- [FIX] The welcome tour's provider step now offers "Free, on this Mac" and "Use my OpenAI key" before the link to the settings, and a failed issue extraction caused by a refused key leads to the AI provider settings instead of only a retry (#1504).
- [FIX] The AI provider setup no longer tells a Local-Compatible endpoint that it charges the account and no longer shows OpenAI's prices for another provider, and a provider that refuses a request is reported as a refusal with what to check instead of as a wrong key (#1504).
- [FIX] The failed-issue notice and the pending-transcription banner now decide from the saved failure reason and from the credential that is available right now: a session that failed for another reason with no key saved still leads to the AI Engines pane instead of a retry that cannot work, and a refusal never says the key is wrong (#1504).
- [FIX] The menu bar's recovery card for a refused request now says what the main window says and opens the AI Engines pane, instead of telling the person to add or replace a key that works; the card for a missing, invalid or revoked key keeps the key text and opens the same pane (#1504).
- [FIX] A 403 that says the quota is used up is reported as an exhausted quota again, and a refusal while the issues are being extracted is no longer titled "Transcription Failed" (#1504).
- [FIX] A DMG build stops before signing when the built app's version or build number differs from `VERSION` or from `project.yml`, and the error names both values and says to run `xcodegen generate`, so a stale `BugNarrator.xcodeproj` can no longer be signed and notarized as the wrong release.
- [FIX] When the combined audio file is missing or empty and the original microphone and system audio files are still there, for example on a full disk, a failed transcription no longer deletes the originals. They stay as an unfinished recording with Retry.
- [FIX] Retrying a transcription no longer deletes the recording when the session was never saved, for example because the history could not be written. The transcript is now saved with the retry, the recording is deleted only once the transcript is in the history, and the message says so when it is not saved yet.
- [FIX] An error about another session, such as a failed Save to History, no longer deletes the recording that is being transcribed at that moment. A recording kept because its transcript looked unreliable is also safe from later errors.
- [FIX] Retry under an unfinished recording updates the unsaved copy of the same session instead of leaving an older one in front, and is refused while a finished transcript of it is still unsaved.
- [INTERNAL] The product spec, user manual, security notes and release checks describe unfinished recordings, and the help site uses a patched `postcss-selector-parser`. The remaining build-time alerts are recorded in the security notes.
- [INTERNAL] The DCO `sign-off` workflow now also reports on `push` to `main` and `merge_group` events so default-branch required-check readiness sees `sign-off` on `main` (#1495).
- [FIX] If the app stops during the very first save of a transcript, the session history opens again: its missing list is rebuilt from the session files. Before, every later save was refused, and only Delete All Local Data helped. If a file or its encryption key cannot be read at that moment, nothing is changed and it is tried again. Saving never creates a new encryption key while encrypted session files exist. If a session was saved by a newer version of the app, the message says to update. Saving no longer deletes session files, screenshots or audio that the list does not know. Older leftover files that could not be deleted at the time stay until Delete All Local Data (#1484).
- [FIX] Deleting a session no longer reports success when its file, screenshots or audio could not be deleted, and says where they are. Delete All Local Data keeps the advice to try again when that can help, and Delete All Local Data says what to do about a folder that is a link (#1484).
- [FIX] Delete All Local Data also removes unfinished recordings with their screenshots and markers, recordings that no session lists, session files that could not be read, and temporary audio the app left behind. If something cannot be deleted, it says what is left instead of reporting success, and it waits while a recording is starting or finishing (#1484).
- [FIX] An unfinished recording in the session library has a Delete button, with a confirmation, also when its audio is missing or cannot be read (#1484).
- [FIX] The published help site is built for its current address, so its styling, scripts and navigation load again, and its GitHub links point at the current repository.
- [FIX] A recording is no longer deleted when stopping it fails. If the microphone or system audio cannot be stopped, or combining them fails or takes too long, the audio, screenshots and markers stay in the session library as an unfinished recording with a Retry, and the message says so. The time allowed for combining now grows with the recording instead of ending at 30 seconds, and the separate files are removed only after the combined one has been checked. Retry works when one of the two tracks is empty and says which one is missing, and reads interrupted recordings larger than 4 GB in full or says that it cannot.
- [FIX] When a finished transcript cannot be saved, for example on a full disk, the audio is kept and the message says how to try again; saving or deleting the transcript takes the audio with it, unless the disk was too full to note which recording the audio belongs to; it then stays in the RecoveredRecordings folder. While the app combines the tracks after Stop, the status reads "Finishing the recording..." instead of "Recording in progress" (#1484).
- [FIX] A recording interrupted before Stop can be recovered: its unfinished recording entry finds the audio, Retry repairs a copy and transcribes it, and the original is kept with the session. Microphone audio is now recorded as WAV (about 5 MB a minute), because an interrupted M4A file cannot be read. A failed Retry says what went wrong and what to do.
- [INTERNAL] The session library lists unfinished recordings left by an interrupted run: whether the saved audio can still be transcribed, how many screenshots and markers were kept, and an explicit Retry that transcribes the audio, keeps the draft when it fails, and retires it on success (#1480).
- [INTERNAL] An in-progress recording now persists its draft (timeline markers and screenshot references) inside its artifacts directory, and a recovery helper reconstructs it after an interrupted run with whether its audio is still on disk; a failed retry keeps the draft (#1480).
- [INTERNAL] The effort-leak audit reports an unlinked draft pull request as a note instead of a failure; the rule is written in `AGENTS.md` (#1471).
- [INTERNAL] The local helper hint no longer says Update local helper is only for a newer signed helper: the button installs the latest compatible one whenever the helper is installed and stopped (#1474).
- [INTERNAL] The user manual and the detailed user guide each state what they are authoritative for, and the guide names both Update local helper and Update local server as the app shows them (#1470).
- [INTERNAL] The development setup guide uses the right folder name and lists every tool the validator needs, `scripts/validate.sh` names a missing PyYAML and passes with shellcheck 0.12, and `SECURITY.md` links to private vulnerability reporting.
- [INTERNAL] The architecture overview's macOS sequence shows extracted issues and the summary as conditional on extraction, matching its Note (#1469).

## 1.2.1 - 2026-12-18

- [FIX] The macOS Parakeet helper decodes Capture recordings without a separately installed copy of ffmpeg.
- [INTERNAL] The docs site's links to the user guide and onboarding guide point at this repository rather than an older name, and the user manual names the Update local helper button as the app labels it and says that Update local server appears for a helper that needs an upgrade (#1469).
- [INTERNAL] The architecture overview describes the current repository layout, the native .NET 10 Windows port, and the per-monitor screenshot overlay. The parity row and the Windows validation notes say the 2026-12-15 overlay defects are fixed in code by #1458, with real-desktop evidence still required (#1133). The README and user manual describe the in-app Parakeet setup and its Apple silicon requirement (#1440), and the user manual says when the start shortcut keeps focus on the app being tested.
- [INTERNAL] The architecture overview has Mermaid diagrams of the system context, the macOS recording-to-review sequence, and the Windows screenshot selection flow, each checked against the code that implements it.
- [SECURITY] Keep detailed issue extraction preflight errors in the app and use a fixed summary in diagnostic logs.
- [FIX] Local Parakeet startup recovers from a verified orphaned helper. Updates keep the installed helper in place if Capture cannot safely stop the previous process.

## 1.2.0 - 2026-12-17

- [FEATURE] macOS recording controls shrink to a timer, screenshot button, and Stop Recording while a session is active. Opening the controls from the start shortcut or restoring them after screenshot selection leaves keyboard focus with the app under test.
- [FEATURE] macOS local transcription setup shows Parakeet's model size, license, download progress, and readiness. The managed helper verifies the pinned model files, keeps resumable downloads in its cache, and can retry model setup without reinstalling the helper.

- [FIX] The Windows screenshot overlay now works on every monitor and across monitors (#1133): the windows are shown without a modal dialog, so a drag can start on any of them; each window is placed on its own monitor in physical pixels, so a scaled secondary no longer gets an overlay at `origin × scale`; and the drag is measured in physical pixels end to end, so a cross-monitor capture is the region the user selected rather than one mapped through the starting monitor's scale. Closing the overlay directly now ends the selection, and the dead code and stale comments the review found are gone.
- [INTERNAL] The menu bar's start-recording hint no longer keeps an unreachable branch: since #959/#985 made the start gate unconditional (28ed553), the idle, success and error phases always take the startable path, so the two provider strings in the default branch have been dead code since then (#1403 only reworded them). The switch now names those phases and says why. No behaviour changes.
- [INTERNAL] The Windows implementation roadmap's Outcomes list no longer says ".NET 8 solution builds": the retarget to .NET 10 landed in #1455 and this line was the one it did not take.
- [FIX] Swift code scanning uses the standard Intel macOS runner and builds with the external Swift compiler driver and build caches disabled so CodeQL can trace every compile.

- [INTERNAL] Capture CI reuses macOS build products when retrying the same revision and retains Windows NuGet downloads.
- [INTERNAL] The macOS and Windows test jobs publish coverage reports with their build results.
- [SECURITY] Capture for Windows builds and tests with the supported .NET 10 LTS runtime.
- [FIX] Swift code scanning uses the Mac destination that Xcode detects on the runner.

- [SECURITY] Capture's automated tests install the transcription server dependencies from the same hash-checked lock file as developer setup.

- [INTERNAL] The app icon PNGs are recompressed: the eleven files in `Resources/` shrink from 1,417,512 to 1,016,062 bytes (401 KB, 28.3 %) with every pixel and every ancillary chunk unchanged — the embedded colour profile, EXIF and XMP blocks are carried across rather than dropped. `scripts/recompress_icons.py` does the work, writes the file whole rather than in place, and refuses to write a file that does not decode to the same pixels with the same non-image chunks, so the claim is re-checkable; re-running it is a no-op.
- [FIX] The menu bar setup banner no longer tells the user to finish setup "to start recording" when only the AI provider is missing: recording does not wait for a provider (#1401), so the banner says setup is needed to transcribe, and the detail for a missing microphone and provider names what each one blocks. A test message that still called readiness the gate on recording now says which assertion the stop and retry boundaries actually read.
- [FIX] The local transcription server's `--max-memory-mb` help and comments no longer promise an error at the smallest window: the job keeps going at the floor, and only a job that starts with the process already over the ceiling is refused. The server also warns at startup when a ceiling is set on the ONNX backend, which transcribes in fixed windows and does not enforce one.
- [INTERNAL] Two statements a second look at the last 14 days found wrong. The cross-platform parity matrix no longer says both ports record and defer in every state: with Local (Parakeet) selected and the server unreachable, Windows refuses before capture while macOS records and defers. And `local-transcription/relock.sh` now says what each lock was compiled for; its closing line claimed all four were regenerated for macOS arm64, when the server lock is universal and the other two are Windows x64 and arm64. The compiles are unchanged.
- [INTERNAL] `scripts/recompress_icons.py` can now gate a script: `--check` exits non-zero when an icon would change, where it always exited 0. The temporary file it writes has a unique name, so two runs on the same icon can no longer leave a truncated PNG in a tracked file, and a file that is only a PNG signature is reported as `not a PNG (no chunks)` instead of `list index out of range`. A write run also removes a `*.recompress-tmp` file that a killed run left beside an icon once it is more than an hour old, and a failure to close the temporary file's descriptor no longer strands it in the asset catalog.
- [INTERNAL] The Windows validation checklist (`docs/validation/win-014-checklist.md`) no longer calls the mixed-scale screenshot case an automation gap, and no longer calls a cross-scale capture that lands where the user did not drag "expected, not a defect": a second look on 2026-12-15 found three defects in the one-window-per-monitor overlay (#1407), derived from the code and WPF's source and recorded on #1133.
- [SECURITY] The local transcription profiling script (`local-transcription/profile_memory.py`) no longer puts the server's bearer token on a command line. It was passed to `curl` as an argument, where any local process could read it from `ps` for the length of the request, and `--token` put it in the script's own arguments; the token is now read from `--token-file` and handed to `curl` through a private header file, and `--token` is refused. The usage example also names the token file the server actually writes and expands a quoted `~`.

- [INTERNAL] `contract/archive/` says what its seven files are: machine-written contract snapshots in the `orc.contract-archive.v1` schema that nothing in the repository reads, with the counts the archiving process recorded rather than a status — task state stays on the external board. The directory also sits next to `contract-fixtures/`, which *is* read by both platforms' tests, and the two are easy to mistake for each other.

- [INTERNAL] `local-transcription/relock.sh` now compiles the standalone lock for macOS arm64 explicitly and prints what each lock moved against the committed state. Without the target a regeneration from another machine resolves a Linux closure and drops the Apple-only packages the bundle needs — the failure this change exists to prevent — and an unpinned transitive dependency can move with a refresh, which is a change to review rather than a mechanical one. The server's tests now require the standalone lock to keep those packages.

- [INTERNAL] Two pieces of code nothing references are gone: the macOS `ExportHistorySummaryView`, which no view ever presented, and the Windows `PermissionState` enum, which the port never used. The export receipts the view would have rendered are still stored and still reachable — in the privacy-export data, in the export-reveal toast and in the duplicate matches the export review shows; only the unused summary view was removed.

- [INTERNAL] The server's own input file is now checked against `requirements.txt`: `requirements-server.in` must carry the same four pins `requirements.txt` carries, so a bump to `requirements.txt` that does not reach the server input fails the server's tests instead of leaving the hash-locked server file on the old versions.

- [INTERNAL] Two tests wait for what they need instead of sleeping a fixed span: the macOS recording-timer test waits for the timer's tick with the repository's own monotonic wait helper (up to ten seconds) rather than sleeping 1.3 seconds, and the Windows job-object test waits for the killed children to leave the job on a monotonic stopwatch rather than sleeping 500 milliseconds. A fixed wait is longer than the test needs when the machine is quick and too short when it is loaded.

- [SECURITY] The transcription server's own dependencies are now hash-locked for every platform. `local-transcription/requirements-server.in` and its universal lock carry the four packages the server imports, and the developer setup installs them with `--require-hashes`, so the bytes that are installed are the bytes that were reviewed. `parakeet-mlx` stays a pinned version on its own: it is Apple-only and cannot be in a lock that also covers Linux, and the setup reads that pin from `requirements.txt` so it cannot drift from it. The lock is covered by the freshness gate the other locks have, so a pin that moves without the lock fails the server's tests.

- [INTERNAL] Dependabot can propose major updates again. Every ecosystem ignored `version-update:semver-major` for every dependency, so a major — where the breaking changes and many of the fixes live — was never proposed. Actions and the server's pins can now move a major on their own; only Docusaurus and React keep the ignore: a major of Docusaurus rewrites the site, and React moves with it.

- [INTERNAL] The local server's download hints no longer quote a size that is not the shipped one. The macOS fallback says "about 177 MB", the size of the v1.1.2 bundle the app ships, instead of "about 136 MB". The Windows hint drops the size altogether: no Windows server package has been published, so the figure it quoted was the macOS bundle's, and the panel now says what is true of the Windows build — the model weights download on first start and need additional disk space.

- [INTERNAL] The architecture document's size for the standalone transcription server is corrected: the shipped asset is 177.4 MB (177,401,257 bytes, the figure the app's own download hint shows; measured from the v1.1.2 release asset on 2026-12-08), not the ~136 MB the document and the Windows size plan still quoted.

- [FIX] The version gate's nested validation now runs without the live board audit, so its outcome depends on the version contract alone. When the nested run gets past the version gate — a committed validator that swallows the version failure — it would carry on into the board audit, which talks to the live GitHub board, and a board hiccup inside the clone would fail it for a reason that has nothing to do with the version contract; the gate decides from the nested run's failure line, so such an unrelated failure is read as proof and the gate would pass although the version contract was broken. The repository's own rule is that no merge gate depends on live board state, and the board audit runs as its own advisory job.

- [FIX] The validation now prints the Swift parse check's status. The check writes its result to a status file and prints nothing itself, so a run without a Swift toolchain looked exactly like a clean parse of every source file; every other status in the validation is echoed for the same reason. A parse failure is echoed before the validation stops, so its reason is in the log too.

- [FIX] Swift code scanning uses Xcode 26 and builds the macOS app without signing.

- [FIX] The version gate's proof now runs one drift per version source: one fixture drifts `VERSION` alone and another drifts the app version alone, and each keeps the shape of the good fixture, so a check that had rotted into one that stopped reading either of them is caught instead of passing the gate. The gate also fails with its own failure line when the depth marker is not a regular file, and its comments no longer claim a limit it does not have — a validator that stopped running the gate is caught by the proof, and only a validator that prints the version gate's failure line and then fails for its own reason can still satisfy it.

- [INTERNAL] The deployment runbook now says how to recover code scanning when the repository's own CodeQL workflow is switched off: where the failing Swift job's log is, why the Swift job needs the same Xcode toolchain the macOS job selects, and that re-enabling the workflow is an administrative step. The flow already told the reader to check that the workflow is `active`; the recovery path itself was written down nowhere.

- [INTERNAL] The WIN-014 checklist no longer says that a `contract-fixtures/`-only change runs neither platform suite: since #1140 landed in #1151, both the macOS and the Windows gate in `.github/workflows/ci.yml` include `^contract-fixtures/`, so a fixture-only change re-proves the named tests. The status of every item still lives on #1133.

- [INTERNAL] The user guide now explains how SureForge Capture runs alongside the OpenWhispr dictation app (hotkeys, shared microphone, dictating into its text fields, permissions, and why its local transcription server is not an OpenWhispr backend), and a test pins that every suggested shortcut includes a modifier so none can collide with a bare-key dictation hotkey such as the Globe key.

- [FIX] The first-run tour's step copy no longer calls the microphone step simply skippable while the microphone preflight refuses a recording start on both ports. The copy now says the tour steps can be skipped there while recording still needs microphone access when its audio source uses the microphone, matching the preflight the parity matrix's first-run row records (#1133).

- [INTERNAL] The WIN-014 checklist's automation claims are current again. Every item that used to say the behaviour itself was missing now names the test that covers it: the elapsed-time clock (#1142), the Retry Needed filter (#1144), the Summary fallback (#1145), the bundled manifest and fixture binding (#1137), the retry-transcription action (#1146), the system-audio flag (#1147), the tray recovery and update entries (#1160, #1161) and the auto-extraction follow (#1172) all landed since the checklist was written. The parity matrix no longer lists the signed local-server asset as outstanding (#1133 keeps the human evidence).

- [FIX] `summary.md`'s `- Recorded:` line is pinned in the shared contract fixture now. The macOS renderer takes the same `timestampOptions` seam as the transcript renderer, so the line goes through the invariant timestamp path (machine-independent, ASCII) and both platforms' fixtures match byte for byte outside UTC; the shared-subset reducer includes the line instead of only asserting it exists, and a machine-independence pin guards the regression the UTC-only CI runners could not see. The bare property keeps today's local rendering for product callers (#1133).

- [FIX] The Windows screenshot overlay is one window per monitor now that the app declares PerMonitorV2 (#1192): each window measures drags in its own monitor's DPI space, one drag crosses monitor boundaries through a shared session, and the captured selection is the per-monitor pieces' bounding rectangle in physical virtual-screen coordinates — a secondary monitor at 150 % is captured in its native pixels instead of the system scale's virtualization. The manifest and the overlay rework ship together; mixed-DPI physical validation is assigned to #1133.

- [INTERNAL] The Windows real-desktop validation checklist (WIN-014) is complete against the current matrix: every `In Progress` Windows row now names #1133 as its validation owner, the rows that joined the matrix since the checklist was written have their own evidence items and classifications, and the Screenshot row carries the PerMonitorV2 regression baseline (`secondary-monitor 150 percent layout, cross-boundary interaction, native-pixel screenshot correctness`) to be captured on the current app before WIN-042 lands (#1133).


- [FIX] The local transcription server gains a configurable memory ceiling (`--max-memory-mb`): the transcription window shrinks while the process is over the limit, and a job whose baseline already busts it stops with a clear error naming the flag — so a long recording stays within a bounded footprint instead of driving a small Mac toward swap (#1229). A profiling script (`local-transcription/profile_memory.py`) measures peak and post-job resident memory on the target machine, and the user guide documents the model-resident baseline and the knob.
- [FIX] The Settings readiness row no longer claims "Needs setup" while the bundled local transcription server is still warming up: while its reachability probe is pending, the AI provider status reads "Starting…" instead, so a fresh launch never looks misconfigured while the server boots (#1402). The launch warm-up itself was already in place — the provider observer starts the bundled server at app start — and a genuine compatibility issue still reads "Needs setup" however the server is doing.
- [FIX] Recording no longer requires a configured AI provider on macOS. `AppState.startSession` used to refuse the recording outright when the provider was unusable or incompatible and bounce the user to Settings — while the record control, the first-run tour and the Windows port all promised record-and-save. The start now records, and the stop preserves the session as a retryable pending transcription until the provider is usable; the refusal to transcribe still happens at the stop and retry boundaries, before any network work, so the plaintext-endpoint protection is unchanged. The setup copy and the parity-matrix first-run row now describe the deferred arrangement (#1401).
- [INTERNAL] The first-run gating rule is now named for what it does on both ports — `OnboardingStep.blocksTranscription` and `OnboardingFlow.transcriptionBlockingIncompleteSteps` on macOS, `FirstRunFunnel.BlocksTranscription` and `FirstRunFunnel.TranscriptionBlockingIncompleteSteps` on Windows — replacing names that said "recording" while the rule gates transcription only: only the provider step blocks transcription, in the rule names, the comments and the tour's step copy alike. The parity matrix gains the contract row, which also recorded the one place the issue's premise did not hold at head — macOS's start gate refused recording without a provider while Windows deferred it — since closed by the record-and-defer change above (#1270).
- [FIX] "Check for Updates" on macOS now searches the published releases for this app's own macOS package instead of trusting `releases/latest`, which answered "could not check" whenever the repository published a transcription-server or Windows-tester release — including for security fixes — and would have offered a v-tagged tester release to every macOS user as an app update. The search skips drafts and prereleases, qualifies a release by an uploaded `BugNarrator-*-macOS.dmg` of a sane size behind a trusted download link, selects the highest version in the same bounded search the Windows port uses, and answers "could not check", never "up to date", when the package is missing or the search is incomplete (#1265).
- [FIX] The review workspace's Screenshots section no longer disappears when issue extraction runs. The card rendered only while `issueExtraction` was nil, so a user who recorded screenshots to document a problem lost access to them the moment the extraction results arrived — with no signal that the section had been conditional. The card now renders unconditionally, with the section's own empty state for sessions that have no screenshots, and a wiring test fails if the gate comes back (#1264).

- [FIX] The version gate's depth-marker check keeps its pattern in a variable, so an unpatched bash 3.2 cannot abort the gate at the check's syntax before the marker is read, and the watchdog pin turns termination signals into exits and sweeps its storm three times with SIGKILL, so its cleanup stops what it started even when a fork slips past one snapshot. These close the two follow-ups the independent reviews of the gate's hardening recorded (#1383).
- [INTERNAL] The dead tab model is gone from the review workspace: `ReviewWorkspaceTab`, `ReviewWorkspace.availableTabs` and `ReviewWorkspace.clampedTab` had no production caller — the model existed only in its own code and in the tests that covered it, which made it look exercised while it could be changed without anyone noticing. The tests that only covered it are removed with it; the live timeline, summary-group and selected-issue helpers keep their tests (#1277).

- [INTERNAL] The settings screen's single-render decision is now made in one place and pinned: the store exposes the text to render (`aiProviderCompatibilityIssueToRender`), the view renders it with no render decision in its own code, and a test fails if the view consults the raw compatibility issue again — restoring the pre-#1273 condition used to leave the whole suite green (#1291).

- [INTERNAL] The CodeQL documentation now names the repository's own workflow file (`.github/workflows/codeql.yml`) instead of the workflow name it shares with GitHub's default code-scanning setup, says what it analyzes and when (Actions, Python, JavaScript/TypeScript and C# on every run; Swift monthly or on a manual run with `include_swift`), and tells maintainers to confirm its state before reading its silence as a clean result — the previous wording claimed the workflow was enabled without checking, and GitHub's default entry can show a `CodeQL` state that is not this workflow's (#1287).

- [FIX] The version gate's watchdog now stops every process it can see before it kills any of them, deepest first, and repeats the walk in up to five passes, so a process in the nested tree cannot fork or exit behind the walk and outlive the watchdog. What the walk cannot reach is stated and bounded elsewhere: a process that exits before the walk stops it can leave a child that reparents out of the tree (the child need not have been forked in that instant), and a process that cannot be stopped within five seconds cannot be frozen; either is bounded by its own level's watchdog and the depth marker rather than by the gate. The gate also fails cleanly when `pgrep` or `ps` is missing instead of silently walking one process while the whole-tree claim stood, and a depth marker that is not a plain decimal depth fails with the gate's own failure line instead of a raw shell arithmetic error. These close the findings of the independent reviews of the gate's earlier hardening (#1383).

- [FIX] Align the README contribution policy with the DCO sign-off requirement for pull requests.
- [FIX] The classifier's own documentation now says what the code does. A `.local` name is answered over mDNS and a single-label name through the resolver's search list, so both are answered by the network rather than by the app - the wording the user was already given. A parsed address the app does not trust is called a remote host rather than a public address: the special-purpose ranges, the shared address space and the documentation ranges, are not addresses on the public internet either, and the app treats them as remote hosts. The comments on both ports and in their tests were corrected; no behaviour changes.
- [FIX] The fast Swift parse gate now parses the test sources as well as the product sources. It only walked `Sources/`, so a syntax error in a test file passed the local gate and was only found by the full build, which is slower and runs in CI. A new gate pins that the parse gate covers both trees.
- [FIX] The Windows diagnostics redactor no longer rewrites ordinary prose that follows the word "Basic": a Basic credential is the base64 of "user:secret", so the candidate is decoded and only a decoded text that is text and has a colon in it, with text on both sides of the colon, is redacted, as the macOS redactor already does. A debug bundle is what a user opens to read the error they hit, and the error was the one thing the redaction removed.
- [FIX] The shared plaintext-endpoint tables are now pinned: the validation checks that the host and URL tables keep their size and keep the rows that pin the security decisions, so deleting a row fails the build on both ports instead of silently weakening the contract the tables exist for.
- [FIX] The version bump script now refuses to run on a tree with uncommitted changes, and writes every file it changes through a temporary file and a rename, so each file is replaced whole rather than truncated in place and a reader never sees half of one. The bump also no longer needs BSD sed, so it runs the same way on every platform. An interrupt (SIGINT) does not stop the bump: it runs to the end and leaves the tree fully bumped.
- [FIX] The version gate now bounds its own nesting with a depth limit instead of relying on the version check's behaviour, so a check that had rotted into tolerating the proof's drift fails the gate cleanly instead of cloning without limit. The depth travels in a file inside the tree rather than in the environment, so a validator that runs the gate under a clean environment cannot reset the count, the nested validation runs under a watchdog that stops the whole nested tree, descendants included, so the nesting cannot spend the runner's time and disk without limit, and every nested clone is reclaimed with the tree it belongs to, and the nested failure is attributed by the exact failure line the version gate itself prints rather than by any mention of the phrase. The limit is not tamper-proof either: a committed validator that rewrites the depth marker can reset the count, and the watchdog on the nested validation is the backstop that holds then, so the nesting still cannot spend the runner's time and disk without limit. The gate also pins that the check still compares the released changelog heading, the build-number rule is now described the same way in every script that enforces it, and every document that lists the checks the validation runs names the version contract.
- [FIX] The validation gate now checks that the app version agrees across `VERSION`, `project.yml` and the latest released changelog heading, and that the build number is a number. Only the release-time scripts compared them, so a version drift was found while a release was being cut rather than on the push that caused it, and CI reported green while the version contract was broken. The gate proves by running that the validation fails when the version sources are inconsistent: it validates a clone of the repository whose version sources are deliberately broken, so a check that has rotted into one that always agrees cannot pass it.
- [FIX] The Windows error and settings messages now say SureForge Capture, like the rest of the shipped product surfaces: the recovery, connection, upload-limit, reply-size, local-server-signature, local-provider-hint and storage-root messages. The storage folder name, the token service name, the signing-publisher pin, the exported-bundle identifiers and the tracker headers are unchanged.
- [FIX] Keep Windows Session Library navigation and actions reachable in smaller windows, and align visible product names and guidance with SureForge Capture. The no-results message no longer repeats the whole search query, so a long pasted query can no longer push the session-library actions out of the window.
- [INTERNAL] Windows local-server shutdown tests reset the Ctrl+C-ignore flag inherited from Git shells, preserving the graceful-exit timing check during pre-push validation.
- [INTERNAL] Prepare the corrupt-audio test fixture before its finalization timer starts, keeping the timeout and error checks unchanged.
- [INTERNAL] Pull requests are now welcome with a DCO sign-off (`git commit -s`): `CONTRIBUTING.md` says so, and a new `dco` workflow checks the sign-off on pull requests from outside contributors.
- [INTERNAL] The copyright holder is now SureForgeTech in `NOTICE`, the notice at the end of `LICENSE`, the app's About copyright line (`NSHumanReadableCopyright` and its built-in default) and the docs site footer; the Apache 2.0 licence text is unchanged.

- [INTERNAL] CONTRIBUTING.md now says issues are welcome and outside pull requests are not accepted for now, links the SureForgeTech guide for writing a good issue, and points issue links at the SureForgeTech repository.
- [FIX] Windows local transcription discovers packages from the moved repository and selects the native ARM64 or x64 server with its matching checksum.

- [FIX] Local transcription setup again finds its signed server download after the repository moved to SureForgeTech/sureforge-capture: GitHub now reports downloads under the new address, which the app had refused. The app's update check, help links and release search point at the new repository; the old address is still accepted.
- [CHANGE] The macOS app now shows its new name, SureForge Capture (formerly BugNarrator), in its windows, menus, About, Settings, onboarding, alerts, permission prompts, update-check messages, export footers and user docs. The app file, bundle name and identifier, download names, Keychain items, saved settings and data folders keep the old name, so an installed copy keeps its permissions, settings and updates. Because of that, macOS still lists the app as BugNarrator in Privacy & Security and Login Items, and every instruction to turn it on there now says so. Exported transcript headings, tracker truncation markers and the Windows app (apart from its export footers) keep the old name for now.
- [SECURITY] No model- or transcript-derived field reaches a tracker with a live mention or cross-reference in it any more, with the two exceptions named below. A tracker's title and summary, a Jira description and a GitHub issue body are all shown to other people — GitHub autolinks mentions in a title and in a body, and notifies on mentions in the body, resolves `#123` cross-references there too, and a tracker can show the same text again in notifications and activity feeds — so anyone who only controls what is on the recorded screen could have had the user's export ping arbitrary accounts in their repository, or forge a cross-reference to an unrelated issue. Every untrusted field that can carry a live trigger is now neutralized on the way out (a zero-width space after `@`, `#` and `GH-`, which leaves the text visually identical — including when a combining mark or a variation selector hides the trigger inside a character cluster), the Windows session title included. The first exception is the deduplication hint in the GitHub body: it is not neutralized, but it is rendered inside a code span that markdown shows inert, and it can no longer break out of that span. The second is the cross-reference the deduplication policy itself wrote — the matched issue the tracker context links to — which is restored after the neutralization; it is anchored to a fixed prefix, carries digits only, and the remote title and the model's reasoning around it stay neutralized. The GitHub body escapes its markdown too, and it now escapes inside a character cluster as well: a `[` that is part of a larger cluster opened a live link or image label, and a backtick that is part of one closed the deduplication hint's code span early, because a literal search matches whole character clusters and never reached them. Both ports work on code units there now, so the neutralizer produces the same output on both; the exported bodies still differ in structure, as they did before. The neutralization runs before the length cap, and the cap counts UTF-16 code units — how Jira counts its characters, and never more permissive than counting code points — so the field the tracker receives fits GitHub's 256 and Jira's 255 characters even when the title is dense in astral-plane characters; both ports now collapse and cut a title the same way, so they send the same title.
- [SECURITY] The local transcription server now accepts only the model it was configured to load. The model id in a transcription request used to pass through to the model loader, where it is either a Hugging Face repository or a local directory — the loader turns any download error into a local path — so a caller holding the bearer token could make the server read local files and load weights from a repository of its own choosing, at a revision that is not pinned to a digest.
- [FIX] A decode that hangs no longer takes the local transcription provider down with it. ffmpeg is given one window of the recording, so it cannot legitimately take longer than the window is long, but it ran without a timeout: a wedged ffmpeg held the single inference worker for ever, every later transcription waited behind it, and the window it was writing was never removed. The decode now has a timeout, and the partial window is removed.
- [SECURITY] The health check no longer hands a local path to every account on the machine. The route answers the app's proof challenge without a token, so any local user can read its answer, and the model-load failure it reported carried the absolute path of the managed models directory — a home directory on macOS and a %LocalAppData% profile path on Windows. The answer now carries one of the server's own fixed messages and none of the loader's text, and only the model ids the server knows are published as the model name: a model that lives in a local directory is published as a placeholder rather than as its path. The full detail stays in the server's own log.
- [INTERNAL] The local transcription notes claimed that every route requires the bearer token, including the health check. The proof challenge is the one exception: the app sends a nonce and accepts the answer only when the server returns the proof that only a holder of the token can produce. The architecture notes, the README, the user guide, and the comments in the macOS app, the Windows port, the server and the smoke tests now say so.
- [FIX] A refused local transcription request now carries a readable reason. A request without the bearer token, a request with a token the server does not accept, an upload over the ceiling, a body it cannot read, a request that is not the upload it expects, an unknown route and a method the route does not accept all answered with a bare `detail` field, and both shipped clients read `error.message` and fall back to a status-derived message when they cannot find one, so those refusals came back with no reason at all. Every refusal the server sends now answers with `error.message` and `error.type`.
- [FIX] A model id the server refuses no longer takes the server down with a traceback. A refused `--model` is the operator's own argument rather than a runtime failure, so a server that was asked to preload it now names what was wrong and stops; a server that was not stays up and reports the model as unavailable.
- [FIX] The local transcription failure message no longer points at a log file the user cannot open. It told the user to check the local transcription server logs, but the server writes to its own output — `server.stderr.log` in the install directory on Windows, the terminal when the user started the server by hand — so it now says the details are in the local transcription server's output. On macOS the app drains that output and does not keep it as a file, so the pointer is weaker there than it is on Windows.
- [FIX] Explain how to stop a leftover local transcription helper in Activity Monitor when a server update cannot retire it safely.
- [CHANGE] The Windows app's GitHub and Jira export footers now read "Exported from SureForge Capture session …" instead of naming BugNarrator, matching the macOS app's name. The rest of the Windows app keeps the old name for now.
- [SECURITY] The macOS app is stricter about which address it will download its signed local transcription server from. It used to compare the decoded path with the project's release-download path, so an address that began correctly but then climbed back out with `..`, an encoded dot (`%2e`) or an encoded slash was accepted, as was an address naming a port (`github.com:8443`). The address is now judged as written: it must begin with `https://github.com` and one of the two release-download paths, with no user name and no port (not even `:443`), and the path must contain no percent escape, no backslash, no empty segment and no `.` or `..` segment, and must name a tag and a file. The trusted host and the two trusted paths are unchanged, and the download is still checked against its checksum and signature afterwards.
- [INTERNAL] The Windows local transcription server's release notes now say the app picks the x64 or arm64 package for its processor, as it has since the native package selection change, instead of saying it always picks x64.

## 1.1.2 - 2026-11-12

- [FIX] Upgrade older managed local transcription helpers before starting them, safely stop verified leftover helper processes, and preserve downloaded models and authentication during replacement. Add regression coverage for a legacy helper still running and refusal to stop unverified processes.

- [SECURITY] Stop publishing the owner's notarization identifiers: the Apple ID, development team ID, notary keychain profile name and password-manager item name are out of the published documentation, and a new audit wired into `./scripts/validate.sh` keeps them out of every tracked file (#1275)

- [SECURITY] The signing and notarization settings no longer live in this public repository at all: `scripts/build_dmg.sh` and `local-transcription/build_standalone.sh` read them from the machine-local signing settings (the environment overrides the file), the app pins its server publisher from the team the build injects into the bundle, the release build refuses an artifact whose bundle carries no publisher team, and the documentation audit no longer needs to know the values to keep them out: it scans every tracked file for the exact values when this machine holds them, and every published file - the tracked markdown, plus everything under .github, docs and site - for the shape of an e-mail address everywhere else, and for a literal value after a credential flag (#1275)

## 1.1.1 - 2026-11-11

- [FIX] Settings separates optional exports from recording setup, shows provider-specific capabilities and privacy controls, and reduces crowded field layouts and irrelevant local-provider actions.
- [INTERNAL] Local server build provenance records the installed Parakeet dependency version instead of a stale hard-coded version.

- [SECURITY] Windows session storage refuses linked paths and whole-library deletion, and saved metadata cannot redirect one session to another session’s folder.

- [SECURITY] Windows support logs omit exception details and tracker error bodies that may echo private session text.

- [SECURITY] Windows logs and support bundles remove complete Bearer credentials, including valid tilde characters and trailing punctuation.

- [SECURITY] Mac session cleanup resolves folder links before deletion, refusing paths that lead outside managed storage or back to its root.
- [SECURITY] Mac AI and GitHub requests refuse automatic redirects, preventing credentials, transcripts and recordings from being forwarded to an address the user did not choose.

- [SECURITY] Release safety checks recognize inline permission maps and write-all permissions, including explicit job overrides.

- [SECURITY] Mac tracker and update links open only web addresses, refusing local files, application commands and addresses containing embedded credentials.
- [SECURITY] Mac diagnostic logs redact Basic authentication credentials and Atlassian API tokens, while preserving ordinary prose about basic configuration.
- [SECURITY] Diagnostic filtering combines complete known-secret and pattern matches before replacement and covers the full Bearer credential alphabet, preventing exposed credential tails.
- [SECURITY] Build checkouts discard their GitHub credentials before later steps run; validation prevents credential persistence from returning.
- [SECURITY] Timeline labels safely handle enormous finite timestamps on Mac and Windows; extreme tracker retry delays stop for a later manual retry instead of overflowing sleep conversions.
- [SECURITY] Mac provider failures use generic diagnostic summaries rather than server-supplied private details; malformed retry headers cannot crash error presentation.
- [SECURITY] Windows blocks remote unencrypted AI endpoints before sending credentials, audio or transcripts. Default AI clients refuse redirects.

- [INTERNAL] GitHub's automatic CodeQL setup (default setup) no longer scans Swift. Its Swift job ran on a hosted macOS runner and failed twice (2026-11-09 and 2026-11-10 UTC, after about 70 to 85 minutes each, "hosted runner lost communication"), which left a failed `Analyze (swift)` check on `main`; it now scans actions, C#, JavaScript/TypeScript and Python. **Swift has no CodeQL scan at the moment:** `.github/workflows/codeql.yml`, which analyzes Swift monthly and on demand, has shown as `disabled_manually` since 2026-11-09 02:22 UTC (it coincides with a default-setup run that session; the cause is not established). Restoring Swift coverage needs an owner choice: run `codeql.yml` again in place of default setup, or put `swift` back into the default setup's languages (`gh api -X PATCH repos/ABD-Enterprises/bug-narrator/code-scanning/default-setup -f state=configured -f runner_type=standard -f query_suite=default` plus a `-F 'languages[]=...'` flag for each of actions, csharp, javascript-typescript, python and swift).
- [SECURITY] Windows update and server-package feeds enforce the streaming reply ceiling before parsing, preventing eager buffering from bypassing it.
- [SECURITY] Structured server replies have streaming size limits on Mac and Windows, including successful and lengthless replies, so an endpoint cannot keep growing response buffers without a ceiling.
- [SECURITY] Security scans use a reviewed local rules snapshot and a container locked by digest; host scans require the same scanner version.
- [SECURITY] Transcription model identifiers reject control characters and excessive length before logging or loading.
- [SECURITY] Mac local-server tokens are written inside private staging folders to prevent inherited sharing permissions from exposing secrets, and the app repairs shared tokens even when their ordinary mode is already owner-only.
- [SECURITY] Local transcription logs omit uploaded filenames so client-controlled names cannot forge log lines or inject terminal commands.
- [SECURITY] PCM decoding windows have an independent byte budget, and invalid WAV encodings are refused before sample allocation, so forged rate/channel headers cannot force whole-upload reads.
- [SECURITY] Local audio decoding accepts self-contained media containers only, refusing playlists and indirect references to other local files or network resources.
- [SECURITY] The local transcription server now requires a bearer token on every route, including health requests without a proof challenge, so no process that cannot read the user's own token file can drive the model or receive the recording. The token is created when there is none and kept in a per-user file next to the managed install; the app and the server agree on it through that file, and the app hands it to the server it starts through the environment rather than the command line. The token file is replaced in one step by one only its owner can read, so a reader never sees it missing or empty and the token is never readable by anyone else; a file that was already there with wider permissions is given the new file's permissions rather than keeping its own, so a token file with overly broad permissions from any cause does not stay readable by everyone; on Windows, which has no POSIX permission bits, the file is written back so that it inherits the access control of the directory it lives in. Except for token-free health proof challenges, a request without the token, or with the wrong one, is refused before its body is read: the check runs in front of the router, so a caller that is not allowed to send an upload never gets one written to disk, and a declared length over the upload ceiling is refused with 413 before the body is read, and a body that does not declare its length is capped as it arrives. The health check now also requires the server to report that its model is loaded, so a stub that answers `{"status":"ok"}` is no longer mistaken for a Parakeet server, and the server loads its model at startup so that it can reach that state without waiting for a request it would not be sent; the servers the apps start load it in the foreground and stop when that fails, so a server that cannot load its model is never a server the app talks to, and a server started without that flag reports the failure as degraded instead of as a load that is still going on. The health check now also has to prove that the peer is the server: the app asks with a fresh random nonce and no token, and the server answers with an endpoint-bound HMAC of the nonce, a newline and the lowercase host with an explicit port that only a peer that knows the token can produce, so a listener that answers on the port is neither mistaken for the server nor able to learn the token from the first request the app sends. The default Parakeet URL is now `http://127.0.0.1:8422`, including for saved settings using the old `http://localhost:8422` default. A listener on another endpoint cannot reuse the proof by relaying the challenge. The app sends the token on later requests only once that proof checks out, and the nonce, the header names and a proof every port has to compute the same way are pinned by the contract fixture. When the token file is the reason the app cannot talk to the server, the message says so: the server may be running and healthy, and telling the user it could not be reached would send them looking for a server that is there. After updating the app, a previously installed local server shows as not reachable because it lacks the new proof; remove the installed server in AI Engines settings and install it again. Managed installs are a one-time download and do not upgrade automatically. If you run this repository's `server.py` by hand, restart it on the new code. macOS issue export now refuses with a message unless a fresh health check verifies the local server's proof.
- [SECURITY] Windows bounds failed server replies and health responses, and limits error messages while removing log-control characters.
- [SECURITY] Exported bundles are created in owner-only directories and their files are restricted to owner-only access before publication. This also protects privacy and debug exports using the shared bundle writer.
- [SECURITY] The Jira export path now refuses a plaintext remote base URL. A self-hosted Jira on plain HTTP is common, so the field accepts it, but the account email, the API token and the issue content would have crossed the network in the clear for the hosts App Transport Security does not cover — a `.local` name, a single-label name such as `jira`, or an address on the local network — and the only control was a label in Settings that nothing acted on. A `.local` or single-label host is refused now, because the network answers for it and the app cannot check where it points. A Jira on a private-range address is still trusted, the way a local provider on this machine is: the address is one the app can check, so the app sends the credentials to it over plaintext, and neither the app nor App Transport Security stands in the way. A public host over plaintext HTTP is refused by the app before the request is made - and would in any case be refused by App Transport Security - so what the user is told now is the refusal rather than an opaque transport error. The export is refused with a message that names the fix, and the request builder refuses to put Basic-auth credentials on a plaintext host it cannot check. The refusal and the warning in Settings are the same sentence, and both name what would cross the network in the clear: the account email, the API token and the issue content. A redirect that leaves the origin the user configured is refused as well, and so is one to a plaintext remote host, so an `https` base URL cannot send the account email, the API token and the issue content to another host on the next hop. The plaintext check comes first, so an `https` answer that redirects to the same host over `http` is reported as a plaintext host, and any other redirect that leaves the configured origin as another host. The error says which of the two it was, so the user is told what would have happened rather than being handed a guess.
- [INTERNAL] Regenerates the hash-locked local transcription requirements (`local-transcription/relock.sh`) for the fastapi, uvicorn, numpy, pip, mlx and parakeet-mlx pin bumps, which Dependabot made in the `.in` files and `requirements.txt` only.
- [SECURITY] The docs site pins `joi` 17.13.9 (was 17.13.8) through its `overrides`, clearing GHSA-4528-x5fx-h6hg (quadratic-time split in `string().email({ multiple: true })`, high). The remaining `npm audit` finding, `minimatch` 3.1.5 (GHSA-g3hv-75wg-m249, moderate), has no fixed release before 11.0.1, a different major that the site's dependencies do not accept, so it is left as is.
- [SECURITY] The docs site's dependency overrides move `qs` to 6.16.1 and `serialize-javascript` to 7.1.3, the first releases that close two Dependabot alerts against the Docusaurus build (`site/package-lock.json`); the `deepmerge` alert against the same build has no fixed release yet and stays open.
- [INTERNAL] Every workflow job has a `timeout-minutes` sized from its recorded run times, so a hung job ends instead of holding a runner: 10 min for the short Linux jobs, 15 for the Windows build and the non-Swift CodeQL languages, 30 for the Windows server and tester release builds, and 60 for the Swift CodeQL analysis (one failed run had held a macOS runner for 71 min).
- [INTERNAL] Regenerates the fleet-core block of `AGENTS.md` to the current fleet standard (brew-sync `fleet-agent-docs.py`); the repository-specific rules below the markers are unchanged.
- [SECURITY] The Windows port now reads a plaintext host the way the macOS app does: only an address the app can check is trusted, and the Jira export refuses any other host. A `.local` name is resolved over mDNS, which any device on the local network can answer, and a single-label name such as `lmstudio` is answered by the network's resolver, so a name that looks local could point anywhere and carry the API key, the transcript text and the issue content in the clear. The exemption now covers `localhost` and the names under it, the loopback, private-range and link-local IPv4 addresses written the way an address is written, the unspecified address (`0.0.0.0`, `::` and `::ffff:0.0.0.0`), and the IPv6 loopback, link-local and IPv4-mapped forms in every way an address can be written. A trailing dot makes a name absolute rather than different, so `nas.local.` is refused the way `nas.local` is and `localhost.` is trusted the way `localhost` is, while an address with a trailing dot is not an address any more and stays refused. Brackets belong to an IPv6 literal and to nothing else, so `[localhost]` is not the reserved name, `[[::1]]` is not a literal, and `[::1]:8080` is not a host: a port does not belong to the host. The Jira export refuses any other host, and the refusal says what to do: use `https://`, or point the setting at an address the app can check. A host the app can parse and finds to be public is called a remote host; one it will not use as a local address is called a host it cannot use as a local address. The AI provider endpoint is read the same way, but the Windows port does not refuse it yet and does not show the warning; that is #1285. The Windows port has its own copy of the classifier, and the two ports have to agree about which host is safe, or the same secret goes out in the clear on one of them. .NET rewrites a host that is a number written in another notation (`http://127.1/`, `http://0x7f000001/`) into the address it stands for, so the Windows port read a host the macOS port refused; it reads the host as it was written now, and the same URL is refused on both ports. The table of hosts the two ports have to agree about is shared, so a change to one port that the other does not follow fails a build. The two ports read the host out of a URL differently as well: Foundation takes the brackets off whatever is in them, so `http://[localhost]:1234/v1` read as the reserved name on macOS and as a bracketed name on Windows, and the same URL was trusted on one port and refused on the other. Both ports read the host as it was written now, and a table of URLs is shared as well, so that disagreement fails a build too. A URL .NET cannot parse at all - `http://[localhost]:1234/v1`, where the brackets are around a name and not around an IPv6 literal - is refused rather than trusted, because a secret must not go out to a host the app cannot check just because the URL is malformed. The host is read out of the text the user wrote on both ports, so a URL Foundation cannot build a URL from is judged as well, and the shared table of URLs pins the host as well as the answer. A port belongs to a name and not to an address, so an authority that carries more than one colon is an address written without brackets and the whole of it is the host: `::1:8080` is the address it names, not the loopback `::1` with a port. The macOS copy read an IPv6 literal with a group longer than four digits (`0fe80::1`) by truncating it to `fe80::1`, which the Windows port refuses outright; the spelling is refused on both ports now, because an address has to be written the way an address is written. The refusal for a name that is answered by the network points at that host's own IP address, which is the address to point at for a server as well as for a local provider.
- [SECURITY] On macOS, plaintext HTTP to a local provider is only allowed to an address the app can check. A `.local` name is resolved over mDNS, which any device on the local network can answer, and a single-label name such as `lmstudio` is answered by the network's resolver, so a name that looks local could point anywhere and carry the API key and the recordings in the clear; App Transport Security does not cover unqualified host names or `.local` domains, so it gives them no protection either. The exemption now covers `localhost` and the names under it, the loopback, private-range and link-local IPv4 addresses written the way an address is written, the unspecified address in any spelling (`0.0.0.0`, `::` and `::ffff:0.0.0.0`), and the IPv6 loopback (`::1`), link-local (`fe80:`) and IPv4-mapped (`::ffff:127.0.0.1`) forms. A host the app cannot read the same way the network will read it is not trusted either: a leading zero (`010.0.0.1`), a trailing dot on an address (`127.0.0.1.`) or a short form (`127.1`) are all refused. A trailing dot on a name does not change the answer: `nas.local.` is refused the way `nas.local` is, and `localhost.` is trusted the way `localhost` is. Every other host is refused for the AI provider endpoint, and the refusal says what to do: use `https://`, or point the setting at an address the app can check. The export review sends the API key and the issue content to the same endpoint, so a refused endpoint refuses that too. The Jira base URL is a separate surface: it warns the same way, but refusing the export is a separate change (#1259). The Windows port has its own copy of the classifier and is tightened separately (#1268).
- [SECURITY] Windows Jira export refuses remote plaintext HTTP before attaching credentials or calling the export service, including direct provider requests. HTTPS and the existing local-endpoint exceptions remain supported. The default Jira client no longer follows redirects, preventing an allowed endpoint from forwarding issue content to another destination; redirect failures point to Settings.
- [SECURITY] The repository's CodeQL workflow is enabled again after five months of `disabled_manually`, and the release and deployment checklists now name the workflow that is actually active: code scanning covers JavaScript/TypeScript, Python, Actions and C# on every run — C# on a Windows runner — and Swift on the monthly schedule or on an on-demand run with `include_swift` enabled. The checklists also say how to confirm the workflow is enabled instead of leaving a maintainer to guess, because two workflows are named `CodeQL` and only one of them is this repository's file. `AGENTS.md` no longer claims CodeQL runs on a schedule only.
- [SECURITY] The Windows release environment gate is harder to fool with the tree as it stands. The reviewer count is read with the error output kept apart from the payload and compared as a number, so a warning `gh` writes to stderr on a successful call can no longer turn "the environment names no reviewer" into a pass. The wiring check recognises a publishing job by what it does, not only by the commands it happened to know: a job that publishes with `gh release edit`, with a line continued command or with a path split across quotes is a publishing job, and so is a job that delegates to a release-publishing action or that can write to the repository at all — the last one catches a publisher the check cannot see inside, such as a script in the repository or a reusable workflow. Every publishing job has to declare its environment and run the gate. The environment the gate checks is read from the gate step itself rather than from anywhere in the job, so a decoy step cannot stand in for a gate step that checks a different environment. The check accepts the legitimate shapes it used to reject — the object form of the `environment:` key, a quoted environment name and a quoted `continue-on-error: "false"` — and it reads only the workflow files themselves, not the copies it makes of them while it proves itself. The publish step checks the release tag once more before it creates the release, because `gh release create --target` is ignored when the tag already exists. `scripts/check-release-environment-gate.sh` drives the gate against the recorded responses the environment API can answer with, so the gate itself cannot rot into a script that always says yes.

- [FIX] The signed Windows tester release can now update a release it already published, which is what its own input promises. The publish step only knew how to create a release, so a re-dispatch — a repaired or re-signed build under the same tag — failed with "already exists" and left the old assets in place. It now replaces the assets of the same tag when the tag still points at the commit the run built, refuses to touch a tag that points anywhere else, and refreshes the title, the notes and the draft or prerelease state, so a re-dispatch is what publishes a release that was created as a draft.
- [FIX] The Windows release gate now runs at all. GitHub's Windows runners check out shell scripts with CRLF endings, and bash cannot parse them — `set -euo pipefail` becomes `set -euo pipefail\r` and the script dies on its first line — so the signed Windows tester release could never publish, while every check stayed green because the release path cannot be exercised from CI. `.gitattributes` now pins `*.sh` to LF endings, and the gate steps name the shell they use instead of relying on the runner's default. The gate also stopped treating any error that merely mentions a 404 as proof that the release tag does not exist: only GitHub's own answer, with its HTTP status, means the tag is absent, and the message is read apart from the response body, so a body that quotes someone else's 404 — or one that happens to carry a `status` field — can no longer be read as absence and let a release publish under a tag pointing at another commit. The wiring check compares the environment job by job, so a publishing job that loses its `environment:` key is caught even when another job in the same file still declares one. It also requires the gate to run as a command (a comment that names the script does not run it), to run before the release is published (a gate that runs afterwards cannot retract the release), to be the gate and nothing else (a step that swallowed the gate's exit status would stay green when the gate failed), to be a step that can fail the job at all (`continue-on-error` or a condition would let the release publish after the gate said no), and to run in the preflight as well as in the publishing job, so a broken environment is caught before a Windows runner is reserved.
- [SECURITY] The Windows signing release gate now names the environment it checks instead of defaulting to one, so a renamed environment can no longer be checked under the old name while the release published into an environment with no protection rules; `scripts/check-release-environment-wiring.sh`, run by `scripts/validate.sh`, keeps the name the check is given and the release job's `environment:` key from drifting apart, and proves it catches a drifted name. The gate also verifies that the environment declares `prevent_self_review` explicitly instead of leaving the platform default in force — this repository has one maintainer, so the value is reported rather than required to be true, because requiring it would leave every release unapprovable. A failed annotated-tag peel now stops the release with an error instead of a raw command failure, and `windows-tester-release.yml` gained a concurrency group so a second dispatch for the same tag waits instead of building again and failing on a release that already exists.
- [SECURITY] The Windows signing release workflows now publish only after a human approval in the `windows-release` environment, whose deployment branch policy admits only `refs/heads/main` and which no longer lets administrators bypass its protection rules; both preflights refuse a dispatch from any other branch, and the environment is checked again inside the publishing job — it has to exist, still require a reviewer, still name one, still carry a branch policy and still admit exactly `main` — so an environment that was deleted or unprotected in between cannot turn the gate into a no-op. `windows-tester-release.yml` validates its own `windows-tester-v<semver>` tag namespace and creates its release with `--target "$GITHUB_SHA"` — refusing when a tag of that name already points at a different commit — so the tag points at the commit that was actually built; `local-transcription-windows.yml` now refuses a pre-existing `transcription-windows-v<semver>` tag that points elsewhere the same way, instead of attaching the release to it. The preflights run with read-only permissions; only the publishing jobs get `contents: write`.
- [SECURITY] `scripts/validate.sh` now fails closed when it cannot diff against the base ref. The changed-file list comes from `scripts/changed-files.sh`, where git's exit status is no longer discarded by a process substitution, so a stale, missing or unrelated base ref can no longer produce a green Semgrep PASS while the scanner looked at no files; the shell and Python lint listings are captured with the same explicit error check. The helper falls back to a direct tree comparison when a shallow checkout has no merge base, so the gate keeps working in CI's shallow clones, and it keeps non-ASCII paths scannable. `scripts/check-changed-files.sh` pins the behaviour — the gate itself, not just the helper — and runs as part of the gate.
- [INTERNAL] The update-check parity matrix documents Windows-specific package selection and search limits instead of incorrectly claiming both ports still use the same latest-release endpoint.
- [FIX] Windows update checks search published releases for an uploaded app package matching the running x64 or ARM64 process, ignoring macOS and transcription-server releases, drafts and prereleases. Windows tester tags compare correctly; links stay on this repository, and missing packages or incomplete searches report an unknown result rather than claiming the app is up to date.
- [SECURITY] Windows encrypts saved session metadata, transcripts, review summaries and recording drafts using AES-GCM with per-file keys wrapped by current-user DPAPI. Legacy plaintext/BOM sessions remain readable and upgrade on save, including retained draft notes; explicit exports remain plaintext. Encryption failures do not fall back to plaintext writes.
- [FIX] Windows Jira exports preserve configured context paths, with or without a trailing slash, in both issue-creation requests and returned issue links.
- [FIX] Windows issue review now previews screenshot highlights and lets reviewers reposition them by dragging or keyboard arrows and remove them before saving or exporting. Edits preserve annotation metadata and stay inside the image bounds; missing images retain their annotations and offer named removal controls. Session bundles render the current annotations instead of copying stale cached highlights.
- [INTERNAL] Adds `docs/reviews/2026-10-29-critical-review.md`, a point-in-time audit of the repository (Swift app, Windows port, local transcription server, CI and release automation): 6 P1, 8 P2 and 11 P3 findings, each with file-level evidence, impact and a specific fix, plus the areas that were checked and found sound. It is a work queue for follow-up, not a product document; identifiers that `AGENTS.md` keeps out of public files are redacted. Three findings are recorded as already fixed by later work: the Windows at-rest encryption gap (#1249), the Windows Jira context path (#1245) and, in part, the local transcription upload bound (#1239).
- [INTERNAL] Corrects a citation error in the review: the P2-2 regression tests for the Windows Jira context-path fix live in `windows/tests/BugNarrator.Windows.Tests/IssueExportProviderTests.cs`, not under an `Export/` subdirectory, and the P2 tally now reads one fixed, one partly fixed and six open.
- [FIX] Windows recording controls show saved recordings that still need transcription, offer Retry Transcription and Open Settings, and restore recovery after reopening the controls. Retry uses the same saved-session service as the library and refuses duplicate requests for the same session.
- [FIX] Local transcription bounds its memory on long recordings (#1229): uploads are streamed to disk in 1 MB pieces instead of read whole, each backend decodes one 120 s window at a time (ffmpeg seek windows on macOS, windowed WAV reads elsewhere), and the MLX Metal cache is released after every window and when a job finishes or fails, so peak resident memory no longer grows with recording length.
- [INTERNAL] Agent files follow the fleet standard: `AGENTS.md` is the single copy of the agent rules, `CLAUDE.md` only imports it and `.agent/rules.md` points at it; `scripts/check-agent-rules-sync.sh` now checks that layout instead of identical bodies, and the old ORC adapter text is gone.
- [SECURITY] The local transcription server's hash-locked builds (standalone, Windows x64 and Windows ARM64) move `certifi` from 2026.7.22 to 2026.10.19, which drops the emSign root CAs whose intermediate CA keys were compromised (GHSA-6q48-6c7w-9gw2, CWE-295, critical); no other pin changes.
- [SECURITY] The docs site (`/site`) dependency tree is updated to patched versions of `proxy-addr`, `shell-quote`, `compression`, `webpack-dev-middleware`, `http-cache-semantics`, `postcss-selector-parser`, `serialize-javascript`, `sirv` and `source-map-js`; `npm audit` for the site drops from 47 to 29 vulnerabilities (the rest need a Docusaurus migration or have no upstream fix).
- [SECURITY] The docs site (`/site`) now resolves `tinypool` 2.2.0 (root npm override; was 1.1.1, which carries a critical advisory); its only call site is Docusaurus's SSG worker pool behind `future.faster.ssgWorkerThreads`, which the site does not enable, and the site build is unchanged.
- [FIX] Audio recording: guarantee probe cleanup and reset active recording state on failed start, stop, or cancel to prevent temporary file leaks and zombie session locks.
- [SECURITY] The docs site (`/site`) no longer ships a vulnerable `brace-expansion`: a stale npm override pinned 1.1.18, which three newer advisories (high) affect; it now pins 1.1.21, and `fast-uri` moves to 3.1.8. `npm audit` for the site reports 0 vulnerabilities.
- [INTERNAL] Removed the unused Gemini Code Assist GitHub App configuration files.
- [INTERNAL] Removed the empty Terraform placeholder directory (no resources, providers or modules) and the docs and `.gitignore` entries that referred to it.
- [INTERNAL] Dependabot now also covers npm (`/site`) and pip (`/local-transcription`), monthly and grouped with a 7-day cooldown and semver-major held for review.
- A long recording with a silent stretch now transcribes: an empty chunk is skipped instead of failing the whole transcription (and every retry).
- Windows: recordings longer than about 13 minutes now transcribe — the WAV is uploaded in 8-minute chunks instead of failing at the provider's 25 MB limit after the upload.
- Windows: an issue whose primary field is null but carries an alias (e.g. `"title": null, "issueTitle": …`) or whose primary field is the wrong kind (`"confidence": "high"` beside `"score"`) is now read like macOS reads it, instead of failing the whole extraction or losing the field.
- Windows: untrusted text in exported GitHub issues can no longer render masked links, images, indented headings or forged list items (the macOS hardening, ported), and issue titles are normalised to one line and capped at Jira (255) / GitHub (256) limits before export.
- Windows session summaries no longer cut the lead sentence at a decimal point or a dot inside a word ("Version 1.2 crashed" summarised as "Version 1.").
- Windows: a model reply carrying a non-finite timestamp or confidence ("NaN", "1e999") no longer crashes the session library; such values are treated as absent, and time labels render 0:00 for any non-finite value already saved.
- Windows screenshot geometry can map a selection piecewise into each monitor's native pixels (groundwork for per-monitor DPI capture; behaviour unchanged until the PerMonitorV2 switch in #1192).
- [SECURITY] Tests that set a Jira base URL now use a placeholder site name instead of a real one.

## 1.1.0 - 2026-09-13

- [FEATURE] Local (Parakeet) is now the default transcription provider for new installs, so recording can begin without an API key once the signed local server is installed and reachable (#1028).
- [FEATURE] BugNarrator can discover, download, verify, install, start, stop, and remove the signed local transcription server and its managed model cache from Settings (#1051, #1059).
- [FEATURE] Windows session review now renders screenshot-marker links and shares the expanded `summary.md` bundle contract with macOS (#1020, #1045, #1052).

- [FIX] Existing provider selections and legacy OpenAI credentials survive upgrades without being overwritten or migrated to the wrong owner (#1050, #1056).
- [FIX] Recording admission is serialized with quit and local-server controls, and app termination waits for bounded server cleanup (#1060, #1065).
- [FIX] Transcript recovery and legacy index migration preserve recorded audio, screenshots, and recoverable sessions instead of risking data loss (#1064).
- [FIX] Local server health refreshes asynchronously, test construction stays network-free, and isolated bootstrap paths retain their intended server ownership (#1049, #1057, #1066).
- [FIX] Debug WAV recordings near the upload limit are re-encoded before upload, and sub-second transcription tails are folded into the preceding chunk (#1098, #1101).
- [FIX] Near-zero marker intervals no longer duplicate the full transcript, and markers beyond the stopped recording clock no longer crash section building (#1108, #1110).
- [FIX] Non-finite model numbers in confidence, timestamps, and screenshot annotations are rejected before integer conversion instead of crashing the app, and malformed timestamps such as `01:xx:00` are rejected instead of being reinterpreted (#1126, #1129).
- [FIX] GitHub and Jira issue titles are normalized and capped to tracker limits, and exported GitHub bodies neutralize untrusted Markdown links, images, block syntax, and deduplication-hint escapes (#1112, #1118).
- [FIX] Local helper shutdown now owns the complete process group, preserves the server's two-second graceful shutdown window, kills TERM-resistant descendants, and keeps wrapper diagnostics out of user-facing errors (#1124, #1130).
- [FIX] Release smoke packaging runs the startup Keychain probe by default, Semgrep reports Docker-invisible mounts accurately, and the docs-site dependency graph pins patched `qs` and `joi` releases (#1032, #1034, #1131).
- [FIX] Session export grammar now reads “Exported 1 issue” for a single issue (#1106).

- [INTERNAL] Settings credential persistence, hotkey coordination, the issue-review workspace, and AppState runtime construction now have focused owners with their existing behavior preserved (#1073, #1075, #1122, #1123).
- [INTERNAL] Validation now gates shell scripts with ShellCheck, Python scripts with ruff, the local transcription Python suite, source and test warnings, accessibility checks, shared bundle fixtures, and pinned Windows release actions (#1083, #1089, #1100, #1104, #1114, #1116).
- [INTERNAL] Board audit state handling no longer deadlocks repair work for a red PR that is already in review (#1042).
- [INTERNAL] Session-library filters and selection, Settings readiness, extraction budgets, display masking, export review policy, and local-first first-run behavior have focused regression coverage (#1040, #1041, #1092, #1096, #1106).
- [INTERNAL] The docs-site `qs` and `joi` Dependabot alerts are resolved with patched transitive overrides; the remaining `image-size` build-only advisory remains documented as an accepted exception (#1131).

## 1.0.46 - 2026-08-25

- [FIX] A session library stored in the oldest index format no longer opens empty. That index named its sessions only by id, which the current code refused to parse — so the library appeared empty while every session file sat intact on disk, and the recovery path written for exactly that format could never run. Worse, the empty read could then let a later save delete the very files that would have restored it (#1017).

- [FIX] **A failed transcription no longer deletes your recording.** If transcription failed for the most common reason — an unparseable provider response, exhausted retries, an audio export error — the session's audio and screenshots were deleted instead of being kept for retry. A dropped network connection preserved the session; a malformed response destroyed it. Local-model users were most exposed. The recording is now preserved and retryable in every case where the audio still exists (#1015).

- [INTERNAL] The semgrep scan's outcome now appears in CI output. It was written only to `.validation-artifacts/semgrep-status.txt`, which CI neither prints nor uploads — so a scan that reported "NOT RUN: neither docker nor a local semgrep on PATH is available" looked exactly like a clean scan in every log (#1012).
- [INTERNAL] The accessibility regression check runs in the blocking validation path again. It was written for OPS-004, wired into CI, then orphaned when `1b8f3e2` removed that wiring in May — leaving a working, hermetic gate referenced by nothing. Verified it fails the build when broken (#1012).
- [INTERNAL] Removed dead code: the unreferenced `clickWhenHittable` UI-test helper, orphaned when #949 dropped the typing assertions, and the `generate_app_icon.sh` / `render_app_icon.swift` scripts, which no workflow, script, or doc referenced (#1012).
- [INTERNAL] Dropped a no-op `@preconcurrency` on `AudioRecorder`'s `AVAudioRecorderDelegate` conformance, which the compiler reported as having no effect (#1012).

- [DOCS] The site, its tagline, and the README now lead with what actually distinguishes BugNarrator — a whole exploratory session rather than one clip per ticket, desktop-wide rather than browser-bound, and local-first with an option where audio never leaves the Mac — instead of a feature list that reads like every other capture tool (#967).
- [INTERNAL] The product spec is now enforced by a machine check instead of prose. The session-bundle layout is generated from the spec into `contract-fixtures/session-bundle-layout.json`, verified by `scripts/validate.sh`, and bound to the real exporter by a test that runs `TranscriptExporter.writeBundle` and compares the bundle's actual contents. A spec claim that stops being true now fails a build (#966).
- [DOCS] The spec covers what shipped: the first-run welcome tour, the bundled sample session, the issue-extraction offer, recording without a configured provider, and the `summary.md` / `manifest.json` bundle contract. Two roadmap entries that reported CI wiring as complete are corrected — commit `1b8f3e2` removed it in May and `scripts/accessibility_regression_check.sh` and `scripts/generate_release_summary.py` were left referenced by no workflow (#966).

- [INTERNAL] macOS and Windows now share committed contract fixtures for `transcript.md`, so a parity break fails a build instead of surviving as two green suites. Each side previously asserted against its own retyped literal — which is how the Windows test came to pin a macOS output macOS produces nowhere outside UTC (#1000).
- [INTERNAL] Session timestamp rendering in exports is now injectable. The default is unchanged (the user's locale and timezone); fixtures pin `en_US_POSIX`/UTC with ASCII spaces, because Apple's formatter uses U+202F before AM/PM while .NET uses ASCII — two byte-different strings that look identical (#1000).

## 1.0.45 - 2026-08-14

- [FIX] The standalone Parakeet download now ships in a Developer ID-signed, notarized, stapled DMG instead of a ZIP. Apple accepted the ZIP and its exact executable hash, but a bare Mach-O cannot carry a stapled ticket and Gatekeeper continued to reject it; the DMG keeps the notarization ticket available online and offline (#993).

## 1.0.44 - 2026-08-14 (not published)

- [FIX] Signed standalone Parakeet builds now apply the Developer ID identity to PyInstaller's embedded Python framework and native libraries, not only the outer executable, and retain the executable-memory entitlement required by MLX's compiled kernels. macOS previously rejected the extracted runtime for a Team ID mismatch and then killed model loading under hardened runtime (#991).

## 1.0.43 - 2026-08-14 (not published)

- [FIX] The standalone Parakeet release now completes smoke testing, packaging, and notarization after code signing. Its signing-authority probe previously exited its pipeline early under `pipefail`, aborting every public server release immediately after a valid signature was applied (#989).

## 1.0.42 - 2026-08-14 (not published)

- [FIX] Local Parakeet transcription now allows up to 15 minutes for each on-device request instead of timing out after 3 minutes. A timed-out local inference is no longer retried automatically because the server cannot cancel the original MLX job; retrying it only duplicated work and made the server less responsive (#987).
- [FIX] The local server now processes every upload in bounded 120-second Parakeet chunks using the supported `chunk_duration` API. The previous `chunk_duration_sec` keyword failed every upload over 10 MB, while unbounded shorter uploads could produce repeated-word transcripts on long audio (#987).
- [INTERNAL] Parakeet release builds now use a hash-locked dependency graph in a clean Python 3.12 environment, transcribe generated speech through the packaged executable, and fail closed unless public zip assets are Developer ID signed, notarized, checksummed, and tied to a clean tagged commit (#987).
- [FIX] Local Parakeet server shutdown now terminates active MLX inference immediately instead of waiting for an uncancellable worker thread (#987).
- [SECURITY] The standalone Parakeet dependency graph now pins MLX 0.29.4, resolving the published advisories affecting MLX 0.29.3 (#987).
- [INTERNAL] Release hardening updates the docs-site dependency tree to patched Docusaurus, Babel, PostCSS, Joi, proxy middleware, and brace-expansion versions; the CodeQL workflow now defaults to no token permissions; and the headless release smoke gate explicitly excludes the separately gated UI-test target (#987).

- [NEW] The local Parakeet transcription server is now a signed, notarized download published with each release (`bugnarrator-transcription-macos-arm64.dmg`). Every in-app instruction previously named `local-transcription/venv/...` — a path only a source checkout has — so the free, no-upload transcription option was unreachable for anyone who installed from the app DMG. Settings > AI Engines now links straight to it (#959).

- [CHANGE] You can now record before configuring an AI provider. Recording was blocked until a provider was set up, walling the entire first run behind a paid API key — even though the record-now/transcribe-later path already existed and preserves the session for retry. The start button now says the session will be saved and kept ready to transcribe (#959).
- [NEW] The menu bar offers the bundled sample session while your library is empty. The sample shipped with a button in the session library's empty state, but a new install opens the menu bar, not that window — so the one surface a first-time user sees had no route to it (#959).

- [DOCS] At-rest encryption is now described exactly as shipped. Session bodies and the search index are encrypted; screenshots, recorded audio, and the operational log are not. SECURITY.md carries a per-file table, and the previous broader wording ("your sessions are encrypted on disk") is corrected in the README and User Guide. The asymmetry is a deliberate decision — screenshots have to stay openable by Finder and Preview, audio has to stay re-readable for retry — and FileVault is named as the control that covers the rest (#954).

- [DOCS] Backups and machine migration are now documented. Session bodies are encrypted with a this-device-only Keychain key, so a Time Machine restore, a Migration Assistant move, or a dead Mac leaves the library unreadable — the files return, the key does not. README, SECURITY.md, and the User Guide now say so and point at Export Data as the key-independent escape hatch to run *before* migrating (#955).

- [INTERNAL] Release builds destined for GitHub Releases now fail closed. `PUBLIC_RELEASE=YES` refuses a dirty tree, an untagged HEAD, unsigned builds, skipped notarization, and the fail-open notarization flag — then re-verifies the finished artifact instead of trusting that the steps ran. The DMG container is now signed; previously only the app inside it was, and `codesign -dv` on the shipped 1.0.41 image reported "not signed at all" (#963).
- [INTERNAL] Every DMG build writes a `.provenance.txt` recording the commit, tag, tree state, signing authority, and notarization status, so a download can be tied back to what produced it (#963).

- [INTERNAL] `BugNarratorUITests` now gates merges. It was wired into CI as advisory in #922 and failed 2 of 7 on every run since, so it read as coverage while proving nothing. The two assertions that could not pass on a hosted runner were removed — deleted with the reason recorded, not weakened — and the leg is blocking (#949).

- [NEW] "Check for Updates" now tells you whether a newer version exists instead of just opening the releases page. It reads the public releases feed, compares it to your build, and opens the new release if there is one — or says you are current and opens nothing. A failed check says so and still opens the releases page. The request is unauthenticated and carries no identifiers (#961).

- [CHANGE] The system-audio consent notice now names the obligation rather than just the fact: it reads "I am responsible for getting everyone's consent before recording system audio", and the explanation says outright that many places require every participant's agreement and that BugNarrator cannot obtain it for you (#951).
- [DOCS] The User Guide has a Recording Consent section, and the product spec documents system-audio capture in its evidence-capture, privacy, and experimental-features contracts — the capability shipped without appearing in any of them (#951).

- [FIX] Issue extraction now works against local models. Every request carried `image_url` screenshot parts and forced `response_format: json_object`, both of which standard Ollama / LM Studio models reject with a 400 — so extraction failed outright for the Local-Compatible provider the README recommends. Requests are now shaped to the provider's actual capabilities (#956).
- [FIX] Extraction no longer gives up after 10 seconds. The application cap discarded slow-but-valid answers even though the transport allowed 120s. Hosted providers now get 60s and local providers 120s (#956).

- [INTERNAL] A PR that breaks the build can no longer merge. Branch protection required only two ubuntu jobs that never compile Swift, so the 797-test macOS suite ran and gated nothing. A `required-checks` job now aggregates every CI job and is the required context (#962).
- [INTERNAL] The blocking CI gate is hermetic. It ran the board-state audit, which queries the live GitHub board, so a board hiccup or one mislabeled issue could fail every open PR. That audit now runs as its own advisory job; local `validate.sh` still runs it by default (#962).

- [CHANGE] **Screenshots are no longer uploaded to your AI provider by default.** Issue extraction embedded up to four screenshot images in every request, while the README listed screenshots under "Data that stays local on your Mac". Uploading is now opt-in via Settings > Diagnostics & Privacy > "Send screenshots to the AI provider"; filenames and timestamps still travel so the model can tie narration to a capture (#950).
- [FIX] README, SECURITY.md, and the User Guide now list exactly what leaves the machine per feature, including screenshot images and the tracker issue text used for duplicate review — the latter was disclosed nowhere (#950).
- [FIX] Issue titles and summaries fetched from GitHub or Jira are now delimited and labeled untrusted in the duplicate-review prompt. Anyone able to file an issue in a configured tracker could otherwise place instructions into a prompt sent to your AI provider (#950).

- [FIX] Reaching the 500-session retention limit no longer strands data. The evicted session's screenshots and preserved audio used to stay on disk with nothing referencing them — invisible, unreachable, and never cleaned up. They are now removed with the session, and BugNarrator says how many sessions the limit dropped instead of doing it silently. The limit is now documented (#960).
- [FIX] A failed artifacts deletion is no longer logged as a success. The error was swallowed and the "removed" line was written regardless, so the logs claimed screenshots were deleted while they were still on disk (#960).

- [INTERNAL] The docs site now deploys from CI (`.github/workflows/docs-site.yml`) on pushes to `main` that touch `site/` or `docs/`. It was published by hand and had not been republished since 2026-05-11, so the live pages served pre-transfer repository links for three months while the repo was correct. The build refuses to publish when a generated doc mirror is stale (#964).

- [FIX] Library search now searches the **whole** transcript. It only ever indexed the first 160 characters, so anything said after the opening sentence was unfindable — in the feature the product is built around (#957).
- [CHANGE] The session index (`sessions.index.json`) is now encrypted at rest like session bodies are. It previously held transcript text in the clear beside encrypted session files; making search full-text without this would have widened that from a 160-character preview to entire transcripts. Indexes written by older builds still load and are re-written protected on the next save (#957, part of #954).

- [FIX] QUICKSTART no longer tells you to click past a Gatekeeper warning. Releases are signed, notarized, and stapled, so that warning means the download is not the release — verify the checksum instead. This is the guidance #909 corrected in the README; QUICKSTART had been left behind (#964).
- [FIX] The docs-site publish runbook pointed at the pre-transfer `deffenda.github.io` URL and hardcoded a maintainer username (#964).
- [INTERNAL] `site/docs/user/user-manual.md` is now generated from the canonical `docs/user/user-manual.md` by `scripts/sync_site_docs.py`, and `validate.sh` fails when it drifts. It previously claimed to mirror the canonical manual while being a separately written document that had diverged (#964).

<!-- orc-allow-local-ref: historical release note documents the intended loopback default -->
- [FIX] A remote `http://` AI endpoint is now rejected instead of warned about. Previously the warning was advisory and nothing consumed it as a gate, so one mistyped scheme could send your API key and your recordings across the network unencrypted. Loopback, private-range, `.local`, and single-label hosts are unaffected — the local LM Studio / Ollama / Parakeet paths and the shipped `http://localhost` defaults all still work (#953).

- [CHANGE] **Transcripts are no longer copied to the clipboard automatically.** "Auto-copy transcript to clipboard" (Settings > General) now defaults to off — it put the full transcript on the system pasteboard after every save, where clipboard managers retain it, and that was never disclosed. If you deliberately turned it on, your choice is preserved; if you never touched it and want the old behavior, turn it on (#952).
- [FIX] The README no longer claims BugNarrator "does not include automatic telemetry" while writing `operational-telemetry.jsonl`. Nothing is transmitted — that part was true — but the local log, what it records, where it lives, and how to turn it off are now stated plainly (#952).

- [FIX] An OpenAI account with no credits left now says so, instead of reporting a rate limit and retrying three times. New OpenAI accounts start with no credits, so this was the likeliest outcome of a fresh key's first transcription. Genuine rate limits still back off and retry, and the recording is still preserved for retry either way (#958).

- [NEW] First-run welcome tour. A new install is walked through choosing an AI provider, granting microphone access, and assigning the three capture hotkeys, instead of landing in a blank menu bar. It is skippable at every step, reopenable from Help > Show Welcome Tour, and never appears for someone who already has recorded sessions. Nothing is bound or configured without an explicit press (#357).
- [FIX] Settings now also opens on the AI Engines pane when a provider has a credential but fails its compatibility check, rather than landing on General — which cannot resolve it (#357, extending #911).
- [FIX] What's New now appears after an update for users whose session history is stored in the partitioned format. The check read a cache that loads lazily and is empty at launch, so an established library looked like a brand-new install and the release notes were skipped (#357).

## 1.0.41 - 2026-08-05

- [FIX] Settings now opens on the AI Engines pane when no usable AI provider credential is configured, instead of General — the pane a new user is sent to Settings to fix is the one they land on (#911).
- [FIX] The menu bar and empty session library no longer invite you to start a recording while the record control is disabled. Setup copy now names the prerequisite instead of promising recording works without it (#910).
- [CHANGE] Exported session bundles now include `summary.md` — the review summary and extracted issues — alongside `transcript.md` and `screenshots/`, plus a `manifest.json` describing the bundle's contents (#914).
- [FIX] Exporting a session bundle no longer fails outright when a referenced screenshot file has been moved or deleted. The bundle exports with the screenshots that remain, and the missing files are listed in `manifest.json` (#914).
- [FIX] Install instructions no longer tell you to Control-click past a Gatekeeper warning. Releases are Developer ID signed, notarized, and stapled, so that warning does not appear (#909).

### Internal

- [INTERNAL] Corrected the 1.0.40 release date, restored the missing 1.0.37 entry, and separated internal notes from user-facing ones in this changelog (#915).
- [INTERNAL] CodeQL now analyzes Swift — the `include_swift` dispatch input never reached the language matrix, so Swift was silently unscanned (#919).
- [INTERNAL] `BugNarratorUITests` are now executed by CI; the target existed but no workflow ran it (#922).
- [INTERNAL] Stopped tracking agent scratch logs that had been committed to the repo (#923).
- [INTERNAL] Extracted the seven permission and configuration recovery sections out of `MenuBarView.swift` into `MenuBarView+RecoverySections.swift`, 873 → 724 lines (#433).

## 1.0.40 - 2026-07-23

- [FIX] Clarified the failure paths when starting a system-audio recording — reason-labelled diagnostic logs distinguish the experimental-feature-flag gate, the consent-acknowledgement gate, and macOS TCC audio-capture permission; the TCC failure path now names the exact System Settings pane to open (#856).
- [FIX] Updated the Settings > Recording Audio > Audio Source hint to name both prerequisites (consent toggle + System Settings > Privacy & Security > Screen & System Audio Recording) so users can preempt the "first-time capture" macOS prompt.
- [FIX] Made the recording-controls transcription progress copy provider-aware, so Local (Parakeet) sessions no longer claim audio is being uploaded to OpenAI.
- [FIX] Report zero-frame system-audio recordings as system-audio capture/setup failures with recovery guidance, show the active recording source in the controls window, and avoid making Local (Parakeet) look responsible for an empty system-audio file.

### Internal

- [INTERNAL] Updated the accessibility regression guardrail to follow the extracted transcript and settings view files.
- [INTERNAL] Decomposed `SettingsStore.swift` by 338 lines (1963 → 1625) across seven byte-preserving extension slices — `+Display`, `+DisplayMask`, `+Normalization`, `+Models`, `+Tokens`, `+Placeholders`, `+TranscriptionInput`.
- [INTERNAL] Extracted `ReviewWorkspaceShell` and `IssueExportTargetEditors` (`IssueGitHubTargetEditor` + `IssueJiraTargetEditor`) from `TranscriptView`, shrinking that file by 239 lines (1882 → 1643).
- [INTERNAL] Extracted `RawTranscriptSection` from `TranscriptView` into a dedicated view file.
- [INTERNAL] Added a non-blocking CI probe job that dual-runs `runtime-guardrails` on the `[self-hosted, Linux, ARM64]` org runner alongside `ubuntu-latest`, so a subsequent PR can flip the workflow's portable jobs once the probe reports green.

## 1.0.39 - 2026-06-11

- [FIX] Stopped the menu bar microphone level meter from crashing when CoreAudio delivers level updates on its realtime callback queue.

## 1.0.38 - 2026-06-11

- [FIX] Refreshed menu-bar AI setup state when the saved OpenAI credential changes, so Settings and the menu no longer disagree about a usable key.
- [FIX] Blocked recording starts until AI transcription setup is usable, defaulted fresh installs to English transcription hints, and added transcript quality warnings for wrong-script output.

### Internal

- [INTERNAL] Split AI setup, transcription defaults, and issue extraction settings into an encapsulated SwiftUI section with UI coverage.
- [INTERNAL] Added a repository docs audit to keep maintainer docs aligned with the local-first validation path and CI unit-test scope.
- [INTERNAL] Added a cheap Windows tester release preflight so missing signing secrets fail before reserving a Windows runner.
- [INTERNAL] Moved Swift/project change detection ahead of the self-hosted macOS CI job so config-only PRs no longer reserve macOS runner slots.
- [INTERNAL] Added the EAS auto-merge trusted-author allowlist so eligible green PRs do not repeatedly fail on missing gate configuration.
- [INTERNAL] Added effort-leak guardrails so stale AI issue states, duplicate PR claims, and superseded CI runs are caught before agents spend more time.

## 1.0.37 - 2026-06-01

- [FIX] Refreshed the menu-bar AI setup state when saved OpenAI credential readiness changes, so Settings and the menu no longer disagree about a usable key.

### Internal

- [INTERNAL] Added UI regression coverage proving a saved OpenAI key shows Settings as ready and keeps the Validate and Remove actions enabled.

## 1.0.36 - 2026-05-27

- [FIX] Isolated AI provider credentials so OpenAI-compatible, local-compatible, and Local (Parakeet) setup states no longer reuse or display credentials saved for another provider.
- [FIX] Clarified Local (Parakeet) setup status to show that no API key is required, and automatically disabled automatic issue extraction when switching to or loading the transcription-only Parakeet provider.
- [FIX] Hid local transcription server exception details from HTTP error responses while keeping full diagnostics in the server logs, resolving the open CodeQL stack-trace exposure alert.
- [FIX] Cleared the docs-site `ws` dependency advisory by updating the locked `webpack-dev-server` dependency path.
- [FIX] Replaced a shellcheck-flagged Xcode discovery pattern in CI with `find` while preserving the existing Xcode 26 selection behavior.
- [CHANGE] Removed the launch-time unexpected-quit recording recovery importer and its recovered-recording prompts; leftover crash audio is no longer surfaced as a persistent transcription failure or retry action.
- [FIX] Logged a diagnostics error when the transcription retry attempt count cannot be saved durably, so operators can see when recovery state is in memory only instead of silently disappearing on the next launch.
- [FIX] Respected task cancellation between resolving displays and writing the screenshot file, so cancelling a region screenshot mid-flight no longer drops a PNG on disk after the user dismissed the selection.
- [CHANGE] Repointed the default GitHub export repository and in-app project links from `deffenda/bug-narrator` to `ABD-Enterprises/bug-narrator`. Fresh installs and UI-test seeded settings now resolve to the canonical organization repo; existing installs keep whatever owner/repo the user previously configured.
- [FIX] Cleared in-flight issue-extraction/export progress when an issue mutation (toggle selection, edit) write fails, so the extraction progress spinner no longer keeps running on top of an unrelated error toast.
- [FIX] Restored the auto-open of Settings on credential-failure recording starts and the in-flight progress cleanup on any recording-start failure, so a missing/invalid API key surface still directs the user to Settings and stale issue-extraction/export badges from a prior pipeline no longer linger.
- [FIX] Rendered the "Transcription Pending" timeline entry in the review workspace using the active AI provider's recovery guidance, so Local (Parakeet) sessions no longer surface OpenAI-specific text in the review surface.
- [FIX] Removed the successful side's leftover audio file when only one of the microphone or system-audio recorders fails to stop a mixed recording, so the abandoned file is no longer picked up as a crash-recovery candidate on the next launch.
- [FIX] Removed the zero-byte preserved retry audio file when transcription preservation rejects an empty recording, so the session artifacts directory no longer keeps an unusable audio file behind.
- [FIX] Removed the partial mixed-recording output file when the export or post-export size check fails, so a corrupt artifact is no longer left in the recovered-recordings directory to be imported as a crash recovery on the next launch.

## 1.0.35 - 2026-05-19

- Added local Parakeet transcription server for offline, zero-cost speech-to-text on Apple Silicon via MLX.
<!-- orc-allow-local-ref: historical release note documents the intended loopback server -->
- Added Local (Parakeet) AI provider in Settings that auto-configures to localhost:8422 with no API key required.
- Added standalone binary builder so the transcription server runs without a Python installation.
- Fixed Keychain access in debug builds to avoid a stuck modal dialog when the signing identity differs from production.

## 1.0.34 - 2026-05-19

- Split the remaining `AppState` execution paths into dedicated recording, screenshot, transcription recovery, and session-library controllers so the release build is easier to reason about and maintain.
- Centralized `AppState` error normalization and typed event names so diagnostics and UI state transitions stay consistent across recording, recovery, and export flows.
- Added release-signing hardening carried forward from the local packaging pipeline so the shipped DMG remains notarized, stapled, and aligned with the current source version.

## 1.0.33 - 2026-05-06

- Added concurrent retry guard to prevent duplicate transcription retry attempts from compounding failures.
- Added retry attempt counting to preserved sessions so repeated failures surface clearer guidance instead of silently accepting infinite retries.
- Added exponential backoff with Retry-After header support for OpenAI 429 rate-limit responses in the transcription client.
- Fixed DMG packaging to staple the notarization ticket to the app bundle before packaging, so users who drag BugNarrator out of the DMG get an app that passes Gatekeeper even offline. Previously only the DMG carried the stapled ticket, which caused "BugNarrator is damaged" alerts when the online notarization check failed or timed out.

## 1.0.32 - 2026-04-29

- Hardened screenshot region capture so an abandoned selection cannot leave future screenshot attempts stuck in a busy state, and stopping or discarding a recording now cancels any pending screenshot selection cleanly.

## 1.0.31 - 2026-04-28

- Hardened recording startup so duplicate start actions while a draft is already active restore the active recording state instead of failing or discarding in-progress artifacts.
- Scoped the active recording banner in the Session Library to the active draft session only, so unrelated saved sessions no longer show the current recording at the top.
- Moved live recorder output into BugNarrator's recoverable recordings directory and allowed oversized source recordings to transcribe through validated chunks, improving resilience for long sessions.

## 1.0.30 - 2026-04-27

- Added deterministic local UI regression coverage for Settings, Session Library issue export, and Recording Controls so token fields, export buttons, per-issue tracker targets, and recording controls are exercised without touching production Keychain, microphone, GitHub, Jira, or OpenAI services.
- Hardened UI accessibility targets for the main app dialogs with stable scroll-region labels and protected those labels in the accessibility regression check.
- Routed extracted issues to GitHub and Jira using per-issue repository, project, issue-type, and label targets from the Session Library, with local regression coverage for grouped GitHub and Jira exports.
- Improved Settings setup guidance with explicit OpenAI, GitHub, and Jira readiness status rows and clearer credential prerequisites.

## 1.0.29 - 2026-04-27

- Restored the Open BugNarrator at Startup control when macOS reports the login item is not registered yet, so the signed app can register itself instead of showing the control as unavailable.
- Added isolated Settings UI regression coverage for the startup toggle and GitHub/Jira token fields so field lockups and disabled Settings controls are caught locally before release.

## 1.0.28 - 2026-04-27

- Replaced Settings token inputs with AppKit-backed credential fields that avoid macOS password/autofill UI while keeping saved tokens masked at rest.
- Limited Jira issue-type refreshes to explicit project picker changes so Settings field focus and scrolling cannot trigger repeated metadata reloads.

## 1.0.27 - 2026-04-27

- Switched Jira project discovery to Jira Cloud project search and issue-type discovery to the project issue-type APIs instead of relying on brittle create-metadata project listing responses.
- Hardened Jira metadata decoding so malformed or partial rows are skipped and unexpected metadata formats surface a useful Jira error instead of Swift's generic missing-data decode message.

## 1.0.26 - 2026-04-27

- Fixed tracker setup readiness so Jira project loading is enabled after entering only the Jira URL, email, and API token, before any project or issue type has been loaded.
- Fixed Jira Cloud URL normalization for pasted `https://...atlassian.net` values and added regression coverage for loading Jira projects before a project selection exists.
- Fixed GitHub setup readiness so repository validation can use typed owner/name values without requiring a picker-loaded repository ID, and replaced the misleading token placeholder that looked like a saved token.

## 1.0.25 - 2026-04-27

- Added launch recovery for crash-left recordings so recovered audio and matching transcript files are imported into the session library instead of staying hidden in Application Support.
- Added transcript quality findings for empty, suspiciously short, abruptly cut off, or repeated-loop transcript output so users can review risky transcripts before relying on them.
- Added local audio upload and issue-extraction request budgets to reject oversized audio before upload and cap long transcript/screenshot payloads before OpenAI issue extraction.
- Surfaced session-store backup recovery and recent tracker export receipt history in the session library review surface.
- Hardened release validation with bundle identifier, microphone usage, and audio-input entitlement checks, and moved CodeQL to manual/scheduled runs to avoid automatic Swift analysis on every PR or push.

## 1.0.24 - 2026-04-27

- Blocked app termination while a recording is active so BugNarrator no longer strands in-progress call audio in temporary storage when the app receives Quit.
- Stopped secure settings fields from persisting to Keychain on every edit and moved those saves to explicit user actions so settings changes no longer trigger prompt storms.
- Fixed the Jira API token field so it no longer re-locks itself while you type after the deferred secure-save change.
- Hardened the local release path so DMG packaging bootstraps its own `dmgbuild` environment, pins the host macOS build destination explicitly, and keeps the startup keychain smoke probe opt-in instead of default.

## 1.0.23 - 2026-04-17

- Fixed long-form transcription reliability by chunking extended recordings before upload, then stitching the returned transcript text and segment timestamps back together so BugNarrator no longer truncates or loops repeated sections on longer sessions.

## 1.0.22 - 2026-03-28

- Preserved finished recordings when transcription cannot start because the OpenAI API key is missing, invalid, or revoked, and surfaced retry-needed sessions more clearly in the menu bar and session library so recovery is easier after relaunch.
- Hardened keyboard and VoiceOver behavior across the menu bar, recording controls, session library, extracted issues, and settings, and added a lightweight accessibility regression check for the most accessibility-sensitive app surfaces.
- Added a canonical product spec, a cross-platform parity matrix, synced the docs site to the main onboarding, user, and product pages, and seeded internal release-summary automation to tighten future release execution.
- Expanded the Windows validation baseline so CI now runs on `phase/*` branches, executes both Windows test projects, packages the Windows workspace, validates the packaged zip contents, and launches the packaged Windows app in a headless smoke mode before treating the artifact as healthy.

## 1.0.21 - 2026-03-16

- Trimmed `Export Session Bundle` so it now writes only `transcript.md` and the `screenshots/` folder.
- Refreshed the README, quickstart, user guide, testing notes, QA checklist, and release checklist so they match the current control-window, screenshot-first, and debug-support workflow.
- Hardened the session-library review pane so the right-hand workspace adapts more cleanly to narrow widths instead of collapsing metadata, actions, and review rows into unreadable vertical fragments.

## 1.0.20 - 2026-03-16

- Tightened the review workspace so the tab strip uses less vertical space and no longer leaves a large dead zone above extracted issues content.
- Simplified menu bar and settings surfaces by removing duplicate About/debug actions, hiding unset hotkeys, and promoting the session library as a first-class action.
- Kept debug bundle export out of the normal session export flow and hid the menu bar debug-bundle action behind the Option key.
- Hardened region screenshot capture against intermittent white frames by excluding BugNarrator's own windows from capture and waiting briefly for the selection overlay to leave the compositor.
- Moved Jira export email persistence out of plain preferences storage, migrated legacy saved values into secure storage, and added regression coverage for the secure Jira-email path.

## 1.0.19 - 2026-03-15

- Hardened session and debug bundle export so BugNarrator now writes bundles through an atomic staging directory, adds `recent-log.txt` to exported session bundles, and avoids overwriting duplicate screenshot filenames inside an export.
- Added launch-time permission and session-store diagnostics plus shutdown cleanup for timers, process activity, and hotkey registrations so menu bar lifecycle issues are easier to diagnose and recover.
- Added `./scripts/release_smoke_test.sh` and `./scripts/cleanup_local_build_apps.sh` to tighten pre-release validation and keep local build copies from polluting macOS permissions or Spotlight results after release testing.
- Tightened screenshot artifact validation and DMG packaging checks so BugNarrator now verifies non-empty screenshot files and confirms the microphone entitlement survives the signed app and mounted DMG flow.
- Added a tester narration guide and refreshed QA, release, and distribution docs so external testers have clearer recording and release validation instructions.

## 1.0.18 - 2026-03-15

- Hardened OpenAI issue extraction decoding so BugNarrator now accepts array-based message content, fenced JSON, and a few schema variations instead of failing on valid structured responses with a generic format error.
- Fixed the Screen Recording permission request path for the menu bar app by activating BugNarrator before asking macOS for screenshot access, which improves first-run and post-reset screenshot prompting.
- Tightened the review workspace so the `Extracted Issues` tab only appears when extraction actually returned issues, and empty extractions now fall back to the summary view instead of leaving the user on a dead-end issues screen.
- Marked GitHub and Jira issue export as experimental across the app and docs so the current maturity of those integrations is explicit before setup or use.

## 1.0.17 - 2026-03-15

- Fixed the signed DMG packaging flow so BugNarrator keeps the macOS audio-input entitlement when the release app is re-signed for Developer ID distribution.
- Added the BugNarrator entitlements file to the project so the shipped app retains microphone capability in notarized public builds instead of losing it during packaging.

## 1.0.16 - 2026-03-15

- Fixed the signed app's microphone prompt path again by using macOS media-capture authorization to trigger the system microphone prompt, then resolving the final state from both app-level and capture-device permission APIs.
- Improved microphone permission recovery when one macOS permission API stayed stale or disagreed with the other after resets or repeated local testing.

## 1.0.15 - 2026-03-15

- Fixed another microphone permission recovery bug where BugNarrator could stay stuck in a blocked state after a TCC reset or stale app-level permission read instead of refreshing and retrying the macOS prompt path.
- Added regression coverage for blocked microphone states that refresh into a grant during recording preflight.
- Clarified the public repo policy so BugNarrator is not currently accepting outside code contributions or pull requests.

## 1.0.14 - 2026-03-15

- Fixed a microphone permission state bug where BugNarrator could mix the older capture-device authorization API with the modern app-level microphone permission API and incorrectly conclude that access was denied before macOS had shown the prompt.
- Switched microphone prompting and preflight state on macOS 14+ to the modern app-level permission API so first-run and post-reset permission requests behave more reliably for the signed app.

## 1.0.13 - 2026-03-15

- Fixed a microphone permission prompt path bug for the menu bar app so BugNarrator now activates itself before requesting microphone access from macOS.
- Improved first-run and post-reset microphone behavior for the signed app when macOS had a mismatched not-determined vs denied permission state and was failing to surface the system prompt.

## 1.0.12 - 2026-03-15

- Fixed a microphone permission regression where BugNarrator could enter a fake recording state and produce silent sessions even though macOS still had microphone access blocked.
- Tightened recording preflight so denied or restricted microphone permission now blocks recording immediately instead of letting a recorder activation probe override the system privacy state.
- Added regression coverage to keep blocked microphone states from starting a session or silently recording nothing.

## 1.0.11 - 2026-03-15

- Simplified the recording controls window by removing the standalone marker button and making screenshot capture the primary way to mark important moments during a session.
- Tightened the right-hand review workspace so the header, actions, tabs, and content use less vertical space and start reading immediately.
- Removed the separate `Markers` tab from the review workspace while keeping older marker-only sessions readable in the transcript timeline.
- Unified screenshot and marker timeline entries so screenshot captures create one cleaner combined review event instead of duplicate marker and screenshot rows.
- Removed built-in hotkey defaults so recording and screenshot shortcuts now start unassigned until the user explicitly chooses them.
- Removed shortcut suggestions and the `Default` hotkey button, and changed duplicate-assignment behavior so conflicts are rejected with a clear message instead of silently overriding another action.
- Removed the obsolete standalone marker hotkey runtime and settings path, and now clear any legacy stored marker shortcut during settings load.
- Polished the drag-to-select screenshot overlay with clearer visual feedback, a lightweight hint, and a cleaner cancellation path.
- Refined the `Screenshots` tab so captured images show cleaner thumbnails, timestamps, linked markers, and direct-open behavior.
- Replaced full-display screenshot capture with a drag-to-select region overlay so BugNarrator saves only the area the tester chooses.
- Kept screenshot captures attached to the active session with the same timestamp and automatic marker behavior, while treating `Esc` and zero-size selections as clean cancellations.
- Added screenshot capture regression coverage for region cropping, off-display selections, and cancelled selections.
- Refreshed the release and QA docs to match the compact screenshot-driven workflow, and revalidated the current workspace with passing debug tests, a clean Release build, and a successful local DMG package build.

## 1.0.10 - 2026-03-15

- Centralized microphone and screenshot permission preflight so recording and screenshot actions validate permissions and real capture capability before starting.
- Fixed a false-denied microphone path where recording preflight could pass but the recorder immediately re-ran permission checks and blocked the same session start anyway.
- Added screenshot-specific preflight so denied Screen Recording access no longer leaks into the main recording flow.
- Added targeted automated coverage for microphone preflight, screenshot preflight, stale permission recovery, and capture-setup failures.

## 1.0.9 - 2026-03-15

- Added a dedicated microphone permission service with structured recording preflight, clearer denied vs restricted vs unavailable states, and better local-testing guidance for unsigned Xcode builds.
- Fixed review-workspace tab selection so switching between sessions with different content does not leave the right-hand pane on an invalid or stale tab.
- Switched screenshot previews in the review workspace to cached thumbnails instead of repeatedly decoding full-size images, which reduces lag and memory waste in screenshot-heavy sessions.
- Fixed a single-instance regression that could terminate the XCTest app host when another BugNarrator copy was already running during local validation.
- Added targeted automated coverage for review-workspace state rules, session-bundle export contents, and the XCTest single-instance bypass path.

## 1.0.8 - 2026-03-15

- Simplified the menu bar so recording actions now live only in the BugNarrator controls window, with the menu focusing that window instead of duplicating start or stop actions.
- Reduced the controls window size, preserved its position between launches, and stopped it from jumping across the screen when starting a session or capturing screenshots.
- Added clearer microphone recovery guidance for local unsigned builds so testing from DerivedData explains why macOS may ask for permission again for different app bundle paths.

## 1.0.7 - 2026-03-15

- Replaced the floating recording HUD with a persistent recording controls window and configurable start, stop, marker, and screenshot shortcuts.
- Added structured local diagnostics, debug bundle export, and copyable debug info for safer GitHub issue reporting without exposing credentials.
- Added single-instance enforcement plus session-library and detail-view performance improvements for larger local histories.
- Polished the menu bar, settings, session review workspace, and product copy to make BugNarrator feel more focused and easier to use daily.
- Upgraded the DMG packaging flow so the mounted disk uses the BugNarrator icon and opens to a cleaner drag-to-Applications Finder window.
- Removed the duplicate microphone recovery prompt from the menu bar while keeping the direct microphone settings recovery action.

## 1.0.6 - 2026-03-14

- Added a compact floating recording HUD so marker and screenshot controls stay available without reopening the menu bar window.
- Changed screenshot capture to auto-insert a marker so screenshots stay anchored to the session timeline.
- Updated the start-session flow so recording can begin without an OpenAI API key, while still requiring the key before transcription.

## 1.0.5 - 2026-03-14

- Rebuilt and republished BugNarrator from the current stabilized main branch as a fresh signed, notarized, and stapled macOS release.

## 1.0.4 - 2026-03-14

- Fixed microphone permission detection on macOS 14+ so BugNarrator reads the app's actual granted microphone state and no longer stays blocked after access has been enabled in System Settings.

## 1.0.3 - 2026-03-14

- Fixed a microphone-permission recovery bug where BugNarrator could keep showing a stale “microphone denied” error even after access had been granted in System Settings.

## 1.0.2 - 2026-03-14

- Migrated screenshot capture from the deprecated CoreGraphics screenshot path to ScreenCaptureKit on macOS 14+, while preserving session associations, marker proximity, and screenshot-specific permission recovery.
- Added direct recovery guidance and an `Open Microphone Settings` action when microphone permission is denied.
- Updated the menu bar status card to wrap longer error text and expand for recovery messaging instead of truncating it.
- Hardened post-transcription persistence so a completed transcript stays open as an unsaved session if local history storage fails after transcription.
- Updated the session library to prefer the latest in-memory session snapshot when persistence falls behind, preventing stale issue edits and summaries from disappearing out of the detail view.
- Prevented GitHub and Jira exports from running against deleted or stale sessions and added date-bucket regression coverage around midnight in local timezones.
- Hardened the DMG packaging script to verify branded icon resources, DMG contents, and public-release validation steps before publishing.
- Added regression coverage for deferred interactive secret loading and the menu bar status presentation rules behind the permission and error fixes.

## 1.0.1 - 2026-03-14

- Fixed the app icon pipeline so BugNarrator ships with branded app icon assets instead of a generic fallback.
- Simplified Support Development to a single PayPal action and aligned the app UI, documentation, and tests with that flow.
- Fixed the initial install experience by avoiding an unexpected credential prompt on first launch before the user explicitly uses a key-dependent feature.

## 1.0.0 - 2026-03-14

- Renamed the app to BugNarrator and aligned the product identity across the project.
- Added a scalable session library with date filters, search, sorting, and session deletion.
- Added markers, screenshot capture, extracted issues, and GitHub or Jira export workflows.
- Added a polished About BugNarrator window, project links, support-development action, and in-app changelog viewer.
- Added a repeatable DMG packaging workflow, release documentation, and clearer download or support guidance for end users.

## 0.9.0 - 2026-03-13

- Added transcript capture, local session history, and clipboard copy after transcription.
- Added OpenAI API key management with Keychain storage and validation.
- Added issue extraction and structured export foundations for developer tooling.

## 0.8.0 - 2026-03-12

- Added the initial macOS menu bar recording workflow for narrated software testing sessions.
- Added background microphone capture, Whisper transcription, and a transcript review window.