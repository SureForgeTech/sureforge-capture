# WIN-014: Real-Desktop Validation of the Windows Parity Rows

Owner ticket: #1133. This checklist is the Windows counterpart of [QA_CHECKLIST.md](../QA_CHECKLIST.md). The fourteen rows detailed below are the hardware-heavy ones from [parity-matrix.md](../architecture/parity-matrix.md); the matrix's other `In Progress` Windows rows also name #1133 as their validation owner and are listed in the appendix at the end.

Those rows used to cite #44 (`RR-002`) as the home of their remaining validation. #44 was closed as completed on 2026-05-13 on the strength of a packaged launch probe — the app stayed alive through initialization with one process running. That is a liveness check, not feature validation, and the ticket's own closing comment deferred the rest to #75, which is also closed. Nothing below is therefore assumed done because #44 is closed.

## Where status lives

This file is a procedure, not a status board. It says what each item requires and what automated coverage exists in the codebase as of the commit it landed in; it does not say whether an item is done. **The status of every item lives on #1133**, per the repository rule that task state stays on the external board and never in repository Markdown. When this file and a comment on #1133 disagree, the comment is current and this file is stale.

## What counts as evidence

The two classifications are proven differently, because their evidence differs in kind: a test on `main` is continuous proof that re-runs on every commit touching Windows code, while a screenshot is a snapshot of one build on one machine.

A **`[human]`** item is satisfied only by an `orc add-evidence` comment on #1133 that names, in this order:

1. the artifact (screenshot, log excerpt, bundle listing, exported body);
2. the commit SHA of `main` the build under test came from;
3. the host id it ran on.

Evidence that could carry a credential (provider status text, export bodies, debug bundles) passes a redaction review before upload; credentials never appear in a comment. Evidence is pinned to a SHA and is not carried forward silently: a later Windows change to a row's implementation means that row needs fresh evidence, recorded on #1133.

An **`[automation]`** item is satisfied by a test that exists on `main` and runs in `dotnet test` under the `windows-build-and-test` CI job. Where such a test exists today, this file names it as a fact about the codebase. One honest limit: that job is path-gated in `.github/workflows/ci.yml` to `windows/**`, `contract-fixtures/**` and `.github/workflows/ci.yml`, so it re-proves the item on every commit *that touches Windows code* — not on every commit. A change to `contract-fixtures/` alone runs both platform suites, because #1140 landed in #1151 and added `^contract-fixtures/` to the macOS and the Windows gate, so a fixture-only change is proof that the named tests still pass. If a named test is later deleted or skipped, the item needs a replacement, recorded on #1133.

A matrix row moves to `Shipped` only in a PR that cites the evidence for every item under it — the comment for each `[human]` item and the test name for each `[automation]` item.

## Classification

- **`[human]`** — needs a person at a real Windows desktop, real hardware, or a real credential. Automation cannot satisfy it. Their status is tracked on #1133.
- **`[automation]`** — can be proven by a test, a scripted run, or an emulated environment. If the checklist shows the proof is missing, a separate small implementation ticket is filed; it is not done here.

Most rows carry both kinds. A row moves to `Shipped` only when every item under it has evidence on #1133.

## The fourteen rows

### 1. Durable workflow: `record -> review -> refine -> export`

- `[human]` One end-to-end session on a real desktop: start recording from the tray, capture at least two screenshots (each capture is what creates a timeline marker on Windows — `ScreenshotCapturePlanner` is the only producer of `SessionTimelineMoment`; there is no standalone marker action), stop, open the session in the review workspace, edit at least one extracted issue (title and severity), export the session bundle. Evidence: the bundle folder listing matching the layout in row 8, and the `windows-shell.log` lines from `recording started` through `recording stopped and review session saved`.
- `[automation]` Covered today. Each transition is pinned in `BugNarrator.Windows.Tests`: start by `AudioInputDeviceSelectionTests.StartRecordingAsync_WithMixedAudioAndConsent_StartsMixedCaptureWithMicrophone`, stop → save by `RecordingLifecycleServiceMilestone5Tests.StopRecordingAsync_WithConfiguredApiKey_TranscribesAndPersistsCompletedSession`, refine by `ReviewSessionActionServiceTests.ExtractIssuesAsync_WithConfiguredApiKey_SavesUpdatedSession`, export by `BundleExporterTests.FileSessionBundleExporter_ExportsTranscriptAndScreenshots`. No single test runs the whole chain; the human item above is what proves it end to end.

### 2. Compact launch surface (tray shell)

- `[human]` After launch, the tray icon is visible (or reachable through the overflow chevron) and its context menu shows the entries `TrayShell.BuildMenu` creates, which are also the canonical terms in `product-spec.md`: a `Status: …` line, `Start Recording`, `Stop Recording`, `Capture Screenshot`, `Show Recording Controls`, `Open Session Library`, `Settings`, `About`, `Quit`. Evidence: one screenshot of the open menu, and one with the icon in the overflow flyout if Windows placed it there.
- `[automation]` Partly covered today. `TrayPresentationStateTests.SupportEntries_MatchTheMacProductInfoMenuInOrder` and `Links_EqualTheMacConstants` (#1143) pin the entry *data* — labels, order, and the macOS destinations — not the WinForms menu that renders it; `TrayShell.BuildMenu` has no test harness, so the rendered menu is what the human item above checks. The two entries this item used to list as missing have landed: the recovery-guidance entry (#1160) is pinned by `TrayPresentationStateTests.FromRecordingState_OffersARecoveryEntryForEachBlockerCategory` and `…NeverOffersRecoveryWhileIdleOrRecording`, and Check for Updates (#1161) by `ReleaseUpdateCheckerTests.CheckForUpdatesEntry_IsAnActionAfterSupportDevelopment`.
- `[human]` `Quit` from the tray exits cleanly: no `BugNarrator.Windows` process remains and the log ends with `app exit`. Evidence: the log tail and a process-list line.

### 3. Recording Controls surface

- `[human]` `Show Recording Controls` opens the window; it shows the idle state, transitions to recording on `Start` with the elapsed time advancing, and returns to idle on `Stop`. Evidence: three screenshots (idle, recording with the clock visible, idle again) on the same SHA.
- `[automation]` Covered: `RecordingElapsedTimePresenterTests` pins the elapsed clock and its edge cases — `Recording_DerivesElapsedFromTheDraftStartInTheMacShape`, `Recording_DoesNotDriftWhenTicksAreMissed`, and the freeze-at-stop cases (`StoppingBetweenTicks_FreezesAtTheDraftStopTimestampNotTheLastTick`). Landed with #1142 (WIN-021) in #1152.
- `[human]` Closing the window while recording does not stop the recording; reopening it shows the live state. Evidence: screenshot after reopen plus the log showing no `recording stopped` between close and reopen.

### 4. Single active recording session

- `[human]` Launch the packaged app a second time while it is running: the second process exits 0, one `BugNarrator.Windows` process remains, and the log shows `focus request received from secondary instance`. #44's packaged probe observed exactly this, but its comment names neither a SHA nor a host, so it does not meet the evidence rule above and is prior art, not evidence. Evidence: the process-list line and the log excerpt, re-captured.
- `[automation]` Covered today. `SingleInstanceTests.SecondInstance_IsRefusedAndSignalsTheFirstToFocus` and `PrimaryInstance_IsReleasedOnDispose_SoTheNextLaunchCanOwnIt` pin the process half with two instances on separate threads (the mutex is re-entrant per thread, so same-thread would prove nothing); `AudioInputDeviceSelectionTests.StartRecordingAsync_WhileAlreadyRecording_IsRefusedWithoutStartingASecondCapture` pins the second-Start half (#1136).
- `[human]` While recording, choosing `Start Recording` again from the tray is refused or is a no-op — the log shows no second `recording started`, and the session saved at stop contains one audio track. Evidence: the log excerpt and the bundle listing.

### 5. Screenshot evidence during recording

This is the least-validated row and the most hardware-dependent.

Windows captures a *dragged region*, not a whole monitor: one `ScreenshotSelectionOverlayWindow` covers each monitor (PerMonitorV2, since WIN-042 / #1192), all sharing one drag through `ScreenshotSelectionSession`, and the PNG is the bounding box, in physical virtual-screen coordinates, of the parts of the dragged region that land on a monitor. The items test that design, not a whole-screen one.

- `[human]` On a machine with two monitors where the secondary runs at a non-100 % scale (125 % or 150 %), drag a region entirely on the secondary monitor during recording. The saved PNG's pixel dimensions equal the dragged region in *physical* pixels — the logical size the overlay showed multiplied by the scale factor — and the content is what was under the region, not a blurred or offset capture. Evidence: the PNG's dimensions (Explorer properties or `magick identify`), the overlay's reported region size if it shows one, the display settings screenshot showing the scale factor, and the capture itself.
- `[human]` The same on the primary monitor at 100 %: PNG dimensions equal the dragged region exactly. Evidence: as above.
- `[human]` The overlay covers every monitor at once, and a region dragged *across* the boundary between two monitors of different scale captures both halves correctly aligned. A cross-scale drag captures the bounding box of the two native pieces, so the PNG's pixel dimensions exceed the gesture's DIP size — expected from physical-pixel capture. The pieces must also land where the user dragged them (see the note below). Evidence: the capture and a screenshot of the overlay spanning both displays.
  - **2026-12-15: three defects in the overlay this item exercises, recorded on #1133; fixed in code by #1458, merged 2026-12-17 as `88a00fd`.** The defects were derived from the code at `b197db26` and WPF's source and were not observed on hardware: the overlay was disabled on every monitor but the first; a scaled secondary was placed at its origin multiplied by its scale; and a cross-boundary drag was mapped through the starting monitor's scale. The fix makes the overlay non-modal, places each window from its monitor's physical bounds, and measures the drag in physical pixels end to end. Review of the fix found a shutdown-ordering defect that would have reported every completed selection as cancelled, plus two smaller issues; those are fixed too. The fix is checked by reading and by the Windows CI build and tests. It has not been run on two monitors, so the human items above remain the evidence. Status lives on #1133. Evidence and the original defect description: [the comment on #1133](https://github.com/SureForgeTech/sureforge-capture/issues/1133#issuecomment-7749690987).

- `[human]` **PerMonitorV2 regression baseline (WIN-042 / #1192).** On the *current* app — before any PerMonitorV2 change lands — capture the `secondary-monitor 150 percent layout, cross-boundary interaction, native-pixel screenshot correctness` evidence on one machine whose secondary monitor runs at 150 %: the 150 % layout as the overlay presents it, a drag that crosses the boundary between the two scales, and PNG pixel dimensions equal to the region's native physical resolution. This baseline exists so a regression from PerMonitorV2 is detectable by the same person on the same hardware afterwards; the PerMonitorV2 build must be compared against it, not judged alone. Evidence: the same artifacts as the items above, on a named commit SHA.
- `[automation]` The overlay and capture plumbing under emulated DPI — closed by #1134 (WIN-015) and #1186 (WIN-041), and by the per-monitor overlay of #1192 (WIN-042). Covered: `ScreenshotCaptureGeometryTests.Overlay_UnderEmulatedScale_ReportsTheDraggedRegionInPhysicalPixels` drives the production session with a monitor emulated at 1.25 and 1.5 and asserts the physical-pixel selection the capture service receives; `OverlaySpansTheFullVirtualScreen_AndARegionAcrossTheBoundaryMapsConsistentlyOnBothSides` emulates primary 100 % beside secondary 150 % — each monitor in its own DPI space — drags across the boundary, and asserts each half is mapped by its own scale with the seam on the monitors' physical edges and the selection in physical virtual-screen coordinates; `OverlayWindows_CoverEachMonitorInItsOwnDpiSpace` pins the window construction. What remains is the real-hardware capture itself — the human items above and the PerMonitorV2 regression baseline. Do not close this item on the human evidence alone. The cross-boundary test drives the session with hand-picked logical points, so it does not go through a window's own point mapping. #1458 added tests for the physical placement, the clamp and the shutdown ordering, but none of the automated tests shows an overlay window on a real desktop, so the overlay as a whole still needs the human items.

### 6. Session Library archive

- `[human]` The library lists every session under `%LOCALAPPDATA%\BugNarrator\Sessions`, newest first, with title, date, and duration matching each `session.json`. Opening one lands in the review workspace. Evidence: a screenshot beside a directory listing with the same count.
- `[human]` Deleting a session removes it from the list and from disk. Evidence: before/after directory listing.
- `[human]` Every date filter the spec names is offered — `Today`, `Yesterday`, `Last 7 Days`, `Last 30 Days`, `Retry Needed`, `All Sessions`, `Custom Date Range` — and `Retry Needed` shows only sessions whose transcription failed. Evidence: a screenshot of the filter list and one of `Retry Needed` applied to a library containing one failed session.
- `[human]` Search narrows the list by a word that appears only in one session (title or transcript), and the sort control flips between newest-first and oldest-first with the order visibly reversing. Evidence: two screenshots of the search result and two of each sort order.
- `[automation]` Covered: `SessionLibraryFilterTests.RetryNeeded_SelectsExactlyTheSessionsWhoseTranscriptionDidNotComplete` pins the filter's selection rule, and `RetryNeeded_SitsBetweenLast30DaysAndTheCustomRange` pins its ordering among the date ranges in the enum. The rendered menu's order is listed by the window itself and is what the human item above checks. Landed with #1144 (WIN-023) in #1156.

### 7. Review Workspace tabs

- `[human]` The four tabs the product spec names (`docs/architecture/product-spec.md`, "Session Library And Review Workspace") are present and switch without error: `Transcript`, `Screenshots`, `Extracted Issues`, `Summary`. Export is an action on the workspace, not a tab. Evidence: one screenshot per tab on the same session.
- `[human]` An edit made on the `Extracted Issues` tab survives closing and reopening the session. Evidence: `session.json` diff showing the edited field.
- `[human]` Run extraction on a session whose transcript yields no issues (a few words of small talk): the workspace lands on `Summary`, not an empty `Extracted Issues` list, as product-spec.md requires. Evidence: a screenshot after extraction.
- `[automation]` Covered: `ReviewWorkspaceTabPolicyTests.AfterExtraction_WithNoDraftIssues_FallsBackToSummary` and `…AfterExtraction_WithDraftIssues_LandsOnExtractedIssues` pin the tab policy the window consults. Landed with #1145 (WIN-024) in #1153.

### 8. Session Bundle export

- `[automation]` Covered today. `transcript.md` is byte-compared against `contract-fixtures/transcript.golden.md` on both platforms (#1003). `summary.md` is pinned on its shared subset by `contract-fixtures/summary.golden.md` (#1020); the structure differences outside that subset are deliberate and listed in the matrix's "Current Deliberate Differences" section, so they are not a validation gap. Evidence: `TranscriptMarkdown_MatchesTheCommittedGolden` and `SummaryMarkdownSharedSubset_MatchesTheCommittedGolden` in `BugNarrator.Core.Tests`.
- `[automation]` Covered: the bundle *layout* is a shared contract — `contract-fixtures/session-bundle-layout.json` says `manifest.json`, `screenshots/`, and `transcript.md` are always present and `summary.md` only when extraction has run — and both platforms now write it and bind the fixture: macOS in `TranscriptExporterTests.swift`, Windows in `BundleExporterTests` (whose exporter writes the `manifest.json` #1137 identified as missing).
- `[human]` An exported bundle on disk matches the shared layout: `manifest.json`, `transcript.md`, a `screenshots/` directory holding the session's captures, `summary.md` only when extraction has run, and — Windows-only, allowed by the row's parity decision — `annotated-exports/` when annotated images were rendered. `session.json` and `session.wav` are internal session storage and must *not* be in the bundle. Evidence: the directory listing, captured after #1137 lands. Anything outside that list is a stray file.

### 9. Debug Bundle support export

- `[human]` With a provider key configured — any value works; the app does not need to reach a provider for this — export a debug bundle. It contains `system-info.json`, `app-version.txt`, `windows-version.txt`, `recent-log.txt`, `session-metadata.json`. Configure distinct AI-provider, GitHub, and Jira credentials first (any values); none of the three appears in any file — search the whole bundle for the first eight characters of each. Evidence: the file listing and the (empty) search result. This item is itself the proof that redaction works; do not upload the bundle.
- `[automation]` Covered today. `FileDebugBundleExporter_WritesExpectedFilesWithoutSecrets` in `BundleExporterTests` exports a bundle with a configured credential and asserts it appears in none of the written files. The redactor is covered through the exporter, not by a test of its own; that is accepted here because the exporter is the only caller that reaches disk. `FileDebugBundleExporter_LeaksNoneOfTheThreeCredentialTypesIntoAnyFile` (#1148) carries AI, GitHub, and Jira canaries — bare and as a Basic pair — and scans every file the bundle wrote; it caught a bare Atlassian token leaking before the redactor learned that shape.

### 10. Missing or invalid AI provider recovery

- `[human]` With a completed session on disk, remove the provider key and attempt extraction. The app reports the missing provider and the session is unchanged on disk. Evidence: the status text screenshot and an unchanged `session.json` hash. (The transcription side of this path is already pinned by `RecordingLifecycleServiceMilestone5Tests.StopRecordingAsync_WithoutApiKey_SavesSessionAsNotConfigured`; the extraction side is not, which is why this item and #1135 exist.)
- `[human]` Stop a recording with no provider configured, then restore the key and retry transcription from the library; the session gains a transcript. The spec requires this later retry. Evidence: the `Retry Needed` filter before, the retry action, and the transcript after.
- `[automation]` Covered: `ReviewSessionActionServiceTests.RetryTranscriptionAsync_*` pins the action end to end — success with a provider now, guidance when the provider is still missing, a failed transcription staying retryable, cancellation saving nothing, and concurrent or stale requests refused. Landed with #1146 (WIN-025) in #1158.
- `[automation]` Covered today. `OpenAiIssueExtractionServiceTests.ExtractAsync_WhenTheProviderRejectsTheRequest_ThrowsTheMappedMessage` (401, 403, 500) and `ExtractAsync_WhenTheProviderReturnsAnErrorEnvelope_PrefersItsMessage` pin the user-facing text and the exception type that keeps the session unsaved (#1135). The session-on-disk guarantee itself is structural in `ReviewSessionActionService`, which saves only after `ExtractAsync` returns.

### 11. Configurable AI provider setup

- `[human]` Each of the three provider modes reaches a real endpoint: OpenAI with a real key, one OpenAI-compatible hosted endpoint, one local-compatible endpoint. `Validate` reports success for each, one transcription completes through each, **and one issue extraction completes through each** — transcription (`OpenAiTranscriptionClient`, `audio/transcriptions`) and extraction (`OpenAiIssueExtractionService`, `chat/completions`) are separate consumers, and an endpoint can serve one and not the other. Evidence: the masked status text per mode, the resulting `transcript.md` line count, and the extracted issue count per mode. Never the key.
- `[human]` A wrong key produces a clear failure, not a hang. Evidence: the status text and the log line.

### 12. Recording audio source selection

- `[human]` Record three short sessions on real hardware — microphone only, WASAPI loopback only while audio is playing, and mixed — and play back each `session.wav`. Microphone-only contains the narration and not the playback; loopback-only contains the playback and not the narration; mixed contains both at intelligible levels. Evidence: the three WAV durations and a one-line listening note per file. Do not upload the audio.
- `[human]` Selecting loopback when no output device is active fails with guidance, not a silent empty file. Evidence: the status text.
- `[human]` System-audio and mixed capture start only when all three of the spec gate hold — experimental flag on, system-audio source selected, consent ticked — and are refused with a consent-style error when any one is missing. Evidence: the refusal text for each missing condition.
- `[automation]` Covered: `AudioInputDeviceSelectionTests.StartRecordingAsync_SystemAudioStartsOnlyWhenFlagAndSourceAndConsentAllHold` and `…WithSystemAudioAndFlagOff_FailsWithTheMacMessage` pin the three-way gate (flag, source, consent) and its refusal message. Landed with #1147 (WIN-026).

### 13. Experimental GitHub and Jira export

- `[human]` With a real GitHub token, export one issue that carries severity, component, reproduction steps, and a screenshot annotation. The created issue's body has the same sections in the same order as the macOS export. Evidence: the issue URL on a scratch repo.
- `[human]` The same against a real Jira project. Evidence: the issue key on a scratch project.
- `[automation]` Covered today. Body rendering is pinned in `IssueExportProviderTests` (`BugNarrator.Windows.Tests`) by `GitHubBuildRequest_IncludesSeverityComponentAndDeduplicationHint`, `JiraBuildRequest_IncludesSeverityComponentAndDeduplicationHint`, `GitHubBuildRequest_RendersReproductionStepsLikeMac`, `JiraBuildRequest_RendersReproductionStepsInTheMacTextShape`, `GitHubBuildRequest_RendersAnnotatedScreenshotsLikeMac`, and `GitHubBuildRequest_CapsReproductionStepsAtTheTrackerBudget`.

### 14. Keyboard-first accessibility

The matrix row's parity decision is "native implementation allowed": the contract is keyboard and assistive-technology support, not identical widgets. macOS validated its baseline in RR-005 with Accessibility API snapshots of Settings, Recording Controls, and Session Library plus a keyboard-only traversal. Windows has no equivalent yet — no automation names appear in the XAML and nothing in `windows/tests` exercises keyboard or screen-reader behaviour.

The product spec's Accessibility Contract names five surfaces: the compact launch surface, recording controls, session library, review workspace, and settings. On Windows the compact launch surface is the tray icon and its menu.

- `[human]` Keyboard-only use of the tray: with the mouse unplugged, reach the tray icon (Win+B, then arrow keys), open its menu with Enter or the menu key, move through every entry with the arrow keys, and activate `Show Recording Controls`. Evidence: a screenshot of the open menu with keyboard focus on an entry, and the log line for the window it opened.
- `[human]` Keyboard-only traversal of Settings, Recording Controls, Session Library, and the review workspace's four tabs: every control is reachable with Tab/Shift+Tab in a sensible order, every action is operable with Enter/Space, tabs switch with the arrow keys, the selected tab and any selected filter announce as selected, dialogs close with Esc, and focus is visible at each step. Evidence: a short screen recording or a numbered list of the focus order per window with a screenshot of the focus ring on at least one control per window.
- `[human]` Narrator reads each control on those surfaces with a meaningful name and role — not "button" with no label — and announces transient status changes (recording started, recording stopped, export finished). Evidence: the spoken names transcribed per window, or an Accessibility Insights for Windows snapshot of each.
- `[automation]` Covered today. `AccessibleNameAuditTests.EveryInteractiveControlHasAnAccessibleName` (#1141) constructs each of the five windows on an STA thread — never shown — and walks them with `AccessibleNameAudit`; every input now carries `LabeledBy` from its visible label (or an explicit name), and `TrayMenu_EveryItemHasVisibleText` audits the tray. Limit: controls realized only by templates at show time are out of reach; that is what the Narrator item above covers.

## Blocked on a human

Every `[human]` item above. The specific inputs a person must bring:

| Need | Rows |
| --- | --- |
| A real Windows desktop with the app built from a named SHA | all |
| Narrator (built in) and, ideally, Accessibility Insights for Windows | 14 |
| Two monitors, one at 125 % or 150 % scale | 5 |
| A microphone and an active audio output | 12, 21 |
| A real OpenAI key, one compatible hosted endpoint, one local endpoint | 11, 17, 18, 19, 21 |
| A previously recorded session on disk, with no provider configured | 10 |
| A GitHub token and a scratch repository | 13, 22 |
| A Jira token and a scratch project | 13, 22 |
| A sign-out and back-in cycle (or a reboot) | 15 |
| A fresh user profile | 16, 18, 20 |
| A machine whose storage can be filled | 21 |
| A Local (Parakeet) server install on real hardware | 23 |
| A recording longer than fifteen minutes | 24 |

This table is the stated missing input; the ticket state that reflects it lives on #1133. Automation is not permitted to satisfy a `[human]` item.

## Automation gaps, verified and filed

Status of each is on its own ticket, not here.

Checked on the commit this file landed in, by searching `windows/tests` for the coverage each item names:

- **Row 2** — the four help entries landed in #1143; recovery guidance closed with #1160 (`TrayPresentationStateTests`) and Check for Updates with #1161 (`ReleaseUpdateCheckerTests.CheckForUpdatesEntry_IsAnActionAfterSupportDevelopment`).
- **Row 3** — `RecordingControlsWindow` showed no elapsed time at all; macOS did. A behaviour gap, not just a coverage gap. Closed by #1142 (WIN-021) in #1152 (`RecordingElapsedTimePresenterTests`), see the row.
- **Row 4** — was a gap; closed by #1136, see the row.
- **Row 6** — no `Retry Needed` filter. Closed by #1144 (WIN-023) in #1156 (`SessionLibraryFilterTests`), see the row.
- **Row 7** — no fallback to `Summary` after an empty extraction. Closed by #1145 (WIN-024) in #1153 (`ReviewWorkspaceTabPolicyTests`), see the row.
- **Row 5** — #1134 (WIN-015) pinned the DIP → physical mapping through the production overlay at 1.25 / 1.5 and across a two-monitor boundary under one system scale. The mixed-scale secondary-monitor case now runs on the per-monitor overlay of #1192 (#1407); a second look on 2026-12-15 found three defects in that overlay which the existing test does not exercise. They were fixed in code by #1458 (merged `88a00fd`); real-hardware evidence is still required.
- **Row 8** — Windows wrote no `manifest.json` and no Windows test bound `contract-fixtures/session-bundle-layout.json`, which macOS both wrote and tested. This one was a defect, not just a coverage gap: the bundle was below the shared floor. Closed by #1137 (WIN-018) (`BundleExporterTests` binds the fixture), see the row.
- **Row 14** — was a gap (28 unlabeled inputs); closed by #1141, see the row.
- **Row 9** — was a gap (no Jira canary, two files checked); closed by #1148, which also found and fixed a real bare-token leak.
- **Row 10** — no retry-transcription action existed. Closed by #1146 (WIN-025) in #1158 (`ReviewSessionActionServiceTests.RetryTranscriptionAsync_*`), see the row.
- **Row 12** — no experimental system-audio flag; the gate was two of three. Closed by #1147 (WIN-026) (`AudioInputDeviceSelectionTests`), see the row.
- **Row 10 (401/403/500)** — was a gap; closed by #1135, see the row.


## Appendix: rows that joined the matrix after the fourteen

The matrix grew after this checklist was written. These rows also name #1133 as their validation owner; their automation work is tracked on their own implementation tickets first, and their items here state only what real-hardware evidence flips them. Numbering continues the rows above.

### 15. Launch at login (#1164)

- `[human]` Enable Launch at login, sign out and back in once (or reboot), and confirm the app appears on the Windows Settings Startup page and launches at the next sign-in. Evidence: the Startup-page screenshot and the app window after sign-in, on a named SHA.
- `[automation]` Covered by `LaunchAtLoginServiceTests`, which drives the registry seam. The real Startup page and the real sign-in are the human item.

### 16. Bundled Sample session (#1165)

- `[human]` On a fresh profile the sample session appears in the library and is offered from the tray only while the library is empty; the row shows the `Sample  •` prefix; deleting it removes it like any session; the offers stop once a real session exists. Evidence: the library screenshot, the tray screenshot while empty, and the library again after recording a real session.
- `[automation]` The sample's contents are pinned to the Swift source by a test; the rendered offers are the human item.

### 17. Automatic issue extraction after transcription (#1172)

- `[human]` With a real provider key and automatic extraction on, transcribe a recording and confirm extraction follows the saved transcript; then make extraction fail (an unreachable endpoint) and confirm the transcribed session is kept. Evidence: the session listing before and after, the masked provider status text, and the HTTP status observed.
- `[automation]` Covered: `RecordingLifecycleServiceMilestone5Tests.StopRecordingAsync_WithAutoExtractOn_ExtractsOnceAndPersistsTheResult` and its three siblings (off, no-provider, failure-keeps-the-session) pin the auto-extraction follow. Landed with #1172 in #1173.

### 18. Issue extraction offer (once) (#1166)

- `[human]` On a fresh profile, the one-time offer appears once; answering either way makes it permanent and it never reappears. Evidence: the two screenshots (offer shown, offer gone after answering) on a named SHA.
- `[automation]` The offer rule is pinned on both ports: Windows by `IssueExtractionOfferPolicyTests` (BugNarrator.Core.Tests) against `IssueExtractionOfferPolicy`, macOS by `IssueExtractionOfferTests` against `SettingsStore.shouldShowIssueExtractionOfferBanner`. The rendered offer and its permanence are the human item.

### 19. Transcription-only provider rule (Local Parakeet) (#1168)

- `[human]` With Local (Parakeet) selected, manual extraction, automatic extraction and the one-time offer are each refused before any request with the guidance sentence; transcription of the same recording still works. Evidence: the UI state, and the server log showing no extraction request arrived.
- `[automation]` `WindowsAiProviderProfile.SupportsIssueExtraction` is pinned to the Swift source by a test; the end-to-end refusal is the human item.

### 20. First-run welcome tour (#1167)

- `[human]` On a fresh profile the tour opens at the first incomplete step; Skip Setup confirms with the provider step named; the close box counts as a skip; Show Welcome Tour reopens it. Evidence: one screenshot per state on a named SHA.
- `[automation]` Step titles and the pure rule are pinned by tests (`FirstRunFunnel`); the rendered tour is the human item.

### 21. Recovery guidance from the launch surface (#1160)

- `[human]` Put the app in each blocked state (mic denied, provider unusable, storage full) and confirm the tray shows a `Fix: …` entry that routes to the right surface, and that none shows while Idle or Recording. Evidence: the tray screenshots per state.
- `[automation]` `RecordingControlState.Blocker` mapping is Core-side; the rendered menu entry is the human item.

### 22. Check for Updates (#1161, #1256)

- `[human]` Against a repository carrying mixed releases, run Check for Updates on real hardware and confirm the three outcomes (up to date opens nothing, an update opens its release, a failed check opens the releases page) and that only the app's own package qualifies. Evidence: the three screenshots and the masked HTTP status.
- `[automation]` The release-selection rules are unit-tested on both ports; the live-network run is the human item.

### 23. Managed local transcription server (Parakeet) (#1178–#1181)

- `[human]` On real hardware: install the signed asset (#1178 must land first), confirm publisher verification passes at install and again at launch, the health probe reaches green, a recording transcribes locally, and stop/exit leaves no process behind. Evidence: the Settings section screenshots, the health-probe log lines, and a process-list line after exit.
- `[automation]` Selection rules, manifest checks and the state machine are unit-tested; the real Authenticode chain and real inference are the human item.

### 24. Long-recording transcription (chunked upload) (#1202)

- `[human]` Record past 15 minutes and confirm the chunks upload in order and the joined transcript reads continuously across the chunk boundaries. Evidence: the transcript and the upload log lines with chunk sizes.
- `[automation]` `WavUploadChunking` is unit-tested for span planning and sample-count cuts; the long real recording is the human item.

The human items above draw from the same Blocked on a human inputs table; the rows that add to it are: a sign-out and back-in cycle (15), a fresh user profile (16), a machine whose storage can be filled (21), a Local (Parakeet) server install on real hardware (23), and a recording longer than fifteen minutes (24).
