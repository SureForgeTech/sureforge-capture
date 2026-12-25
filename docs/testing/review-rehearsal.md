# Review Rehearsal

A start-to-finish pass through SureForge Capture on synthetic data: record, review, refine, export, and find the session again later. It needs no AI provider account, no GitHub or Jira project and no microphone or Screen Recording permission. Use it to show a new tester the whole workflow, or to check that the workflow still holds together after a change.

There are two forms. They cover the same steps.

## Automated Rehearsal

`ReviewRehearsalTests` records a synthetic session with two screenshots and three draft issues, edits a draft, reads the session back the way the next launch does, exports it, and checks every file in the bundle. It runs with the rest of the unit tests in CI. To run it alone:

```bash
xcodebuild -project BugNarrator.xcodeproj -scheme BugNarrator -configuration Debug -destination 'platform=macOS' -only-testing:BugNarratorTests/ReviewRehearsalTests CODE_SIGNING_ALLOWED=NO test
```

## Hands-On Rehearsal

This runs a Debug build in the isolated mode the UI tests use. The recorder, the screenshots, the AI provider and the trackers are stand-ins with fixed answers. Sessions live in a temporary folder that is emptied at each launch, settings in a separate preferences domain, and credentials in memory, so your own library is not touched. The diagnostics log is the exception: the rehearsal writes its entries to your normal one.

Only a Debug build has the stand-ins, and only with all the variables below. Do not try this with a Release build or the installed app. Quit the installed app first, or you will see two identical menu bar icons.

```bash
xcodebuild -project BugNarrator.xcodeproj -scheme BugNarrator -configuration Debug -derivedDataPath build/rehearsal CODE_SIGNING_ALLOWED=NO build

env BUGNARRATOR_UI_TEST_MODE=1 \
  BUGNARRATOR_UI_TEST_SAFE_SERVICES=1 \
  BUGNARRATOR_SEED_SESSION_LIBRARY_UI_TEST_DATA=1 \
  BUGNARRATOR_TEST_AI_PROVIDER=openAI \
  BUGNARRATOR_SETTINGS_UI_SMOKE_SCOPE=review-rehearsal \
  BUGNARRATOR_OPEN_RECORDING_CONTROLS_ON_LAUNCH=1 \
  build/rehearsal/Build/Products/Debug/BugNarrator.app/Contents/MacOS/BugNarrator
```

### Record

1. In the recording controls window, click `Start Recording`. macOS must not ask for the microphone. If it does, a variable is missing: quit and check the command.
2. Click the camera button (`Capture Screenshot`) twice. No selection overlay appears, because the stand-in picks the region. After the short confirmation fades, the count reads `2 timeline moments · 2 screenshots`.
3. Click `Stop Recording`.

### Review

The `SureForge Capture Sessions` window opens on the new session, whose title starts with `UI smoke recording transcript`. The second session in the list comes from the test data; leave it alone. Check that:

- `Review Summary` and `Extracted Issues` show one draft bug, `Recording controls smoke issue`.
- `Screenshots` lists two entries, linked to `Screenshot 1` and `Screenshot 2`. The previews say `[preview unavailable]`, because the stand-in files are not real pictures.
- `Transcript Timeline` shows the transcript with both screenshot markers.

### Refine

1. Change the draft's title, and set its severity to `High`.
2. Clear its checkbox. This leaves the issue out of a GitHub or Jira export. It stays in the session and in the session bundle.
3. Select the other session in the list, then come back. Both changes must still be there.

### Export

1. Choose `Export` > `Export Session Bundle` and pick an empty folder. The stand-ins do not cover this step: the files are really written.
2. Open the new `bugnarrator-session-<date>-<time>.session` folder and check it:

| File | What to look for |
| --- | --- |
| `transcript.md` | the transcript, and both screenshots linked to their markers |
| `summary.md` | the draft issue with your new title and severity |
| `screenshots/` | two files, with the names used in `transcript.md` |
| `manifest.json` | `exportedFiles` names every file above and itself, and `missingScreenshots` is empty |

The GitHub and Jira buttons answer with made-up issue numbers in this mode and are not part of the rehearsal.

### Find The Session Later

1. Close the sessions window. Click the menu bar icon, then `Open Session Library`. The menu's level meter may show real input if Terminal is allowed to use the microphone; nothing is recorded from it. The session is under `Today` and `All Sessions`, and the search field finds it by any word of its transcript, summary or issue titles.
2. Quit the app and delete the exported folder. The next launch empties the temporary library and starts fresh.

In the installed app, a session stays in the library after a restart. It moves from `Today` to the wider date filters as it ages, and `All Sessions` always lists it, until you delete it or 500 newer sessions push it out. The library keeps its files in `~/Library/Application Support/BugNarrator`: `Sessions` holds the encrypted sessions and `SessionAssets` holds their screenshots. To hand a session to someone else, export a bundle instead of copying those files.

## Looking At A Finished Session Only

With an empty library, the installed app offers `See a Sample Session` in the menu bar window and in the session library. It opens a finished text-only session with three draft issues, which can be reviewed, refined and exported in the same way. It carries a fixed date in October 2025, so look for it under `All Sessions`, not `Today`.

## Related Docs

- [Testing Guide](testing.md)
- [QA Checklist](../QA_CHECKLIST.md)
- [User Manual](../user/user-manual.md)
