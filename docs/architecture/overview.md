# Architecture Overview

BugNarrator is a local-first narrated testing tool with a production macOS app and an in-progress native Windows workspace.

The canonical product behavior and terminology contract lives in [product-spec.md](product-spec.md). This overview focuses on implementation shape rather than product requirements.

## Product Model

The product workflow is intentionally stable across platforms:

`record -> review -> refine -> export`

Core product concepts:

- narrated session capture
- screenshot-backed evidence collection
- transcript and summary generation
- extracted issue drafting
- local session history
- optional export to GitHub or Jira

## Repository Layout

- `Sources/BugNarrator`
  macOS app source, SwiftUI/AppKit views, services, models, and utilities
- `Tests/BugNarratorTests`
  macOS-focused unit and integration-style tests
- `windows/`
  native Windows port (C# on .NET 10: `BugNarrator.Core`, `BugNarrator.Windows.Services`, and the WPF `BugNarrator.Windows` shell)
- `local-transcription/`
  the local transcription server (`server.py`, FastAPI on `127.0.0.1:8422`) behind the Parakeet provider, with its build and packaging scripts
- `docs/`
  canonical architecture, development, testing, security, release, user, and roadmap docs
- `scripts/`
  local build, smoke-test, packaging, documentation-sync, and cleanup automation
- `site/`
  Docusaurus documentation site, deployed to GitHub Pages on pushes to `main` that touch `site/**` or `docs/**`; `docs/user/user-manual.md` is mirrored into it by `scripts/sync_site_docs.py`

## macOS Runtime Architecture

Key runtime areas in the macOS app:

- `AppState`
  central session, status, and workflow orchestration
- `Services`
  microphone permissions, screen capture permissions, recording, transcription, the local transcription helper (`LocalTranscriptionManager`, with its upgrade code in `LocalServerUpgrade.swift`), issue extraction, exports, diagnostics, and persistence
- `Views`
  menu bar UI, recording controls, settings, about/changelog, and review workspace
- `Utilities`
  session library, single-instance control, review-workspace shaping, diagnostics, and metadata helpers

## macOS Data Flow

1. User starts recording from the recording controls window.
2. `MicrophonePermissionService` validates microphone access and recorder readiness.
3. `AudioRecorder` records session audio locally.
4. Screenshot capture is optional during recording and creates both evidence and timeline context.
5. Stopping the session triggers transcription through `TranscriptionClient`.
6. `AppState`, `TranscriptStore`, and related services persist the completed session into local history.
7. The review workspace surfaces transcript, screenshots, extracted issues, and summary.
8. Export services produce local bundles or issue exports on explicit user action.

## Windows Architecture Direction

The Windows implementation is intentionally native rather than cross-platform UI reuse:

- `windows/src/BugNarrator.Core`
  platform-neutral session and workflow models
- `windows/src/BugNarrator.Windows.Services`
  Windows-specific recording, capture, storage, diagnostics, and shell services
- `windows/src/BugNarrator.Windows`
  WPF shell, tray integration, and the screenshot overlay: one `ScreenshotSelectionOverlayWindow` per monitor, placed in physical pixels and shown without a modal dialog (`WpfScreenshotSelectionOverlayService`, #1458)

The Windows work follows [docs/CROSS_PLATFORM_GUIDELINES.md](../CROSS_PLATFORM_GUIDELINES.md), [parity-matrix.md](parity-matrix.md), and [windows/docs/WINDOWS_IMPLEMENTATION_ROADMAP.md](../../windows/docs/WINDOWS_IMPLEMENTATION_ROADMAP.md).

## Diagrams

### System Context

The apps keep recordings on the device. Transcription goes either to the tester's own AI provider or to the local server on `127.0.0.1`, which requires the private token the app shares with it, except for its health check, which answers a challenge instead.

```mermaid
flowchart LR
    tester(["Tester"])
    mac["macOS app<br/>SureForge Capture"]
    win["Windows app<br/>WPF, .NET 10"]
    local["Local transcription server<br/>local-transcription/server.py<br/>127.0.0.1, bearer token on transcription"]
    ai["AI provider<br/>OpenAI, OpenAI-Compatible or Local-Compatible<br/>tester's own key where the provider needs one"]
    trackers["GitHub or Jira<br/>explicit export, experimental"]
    store[("Session library<br/>local storage")]

    tester --> mac
    tester --> win
    mac --> store
    win --> store
    mac -->|"transcription, Parakeet provider"| local
    win -->|"transcription, Local Parakeet"| local
    mac -->|"transcription and issue extraction"| ai
    win -->|"transcription and issue extraction"| ai
    mac -->|"export on user action"| trackers
    win -->|"export on user action"| trackers
```

### macOS Recording To Review

```mermaid
sequenceDiagram
    actor T as Tester
    participant UI as Recording controls
    participant App as AppState
    participant Rec as AudioRecorder
    participant Ctl as ScreenshotCaptureController
    participant Coord as ScreenshotCoordinator
    participant Sel as ScreenshotSelectionService
    participant Shot as ScreenshotCaptureService
    participant Tx as TranscriptionClient
    participant Store as TranscriptStore
    participant Rev as Review workspace

    T->>UI: Start Recording
    UI->>App: start session
    App->>Rec: record audio locally
    T->>UI: Capture Screenshot
    UI->>App: request a screenshot
    App->>Ctl: captureScreenshot
    Ctl->>Coord: capture in the active session
    Coord->>Sel: select a region, dragged by the tester
    Sel-->>Coord: selected rectangle
    Coord->>Shot: write the rectangle to a PNG
    Shot-->>Coord: PNG written
    Coord-->>Ctl: captured screenshot with its elapsed time
    Ctl->>App: update the active recording session with the screenshot and a timeline marker
    Note over App: Happy path only. Failure, cancellation and optional issue extraction branches are not drawn.
    T->>UI: Stop Recording
    App->>Tx: transcribe, in bounded chunks when long
    Tx-->>App: transcript
    App->>Store: persist the completed session
    App->>Rev: transcript and screenshots, plus extracted issues and summary when extraction is on
```

### Windows Screenshot Selection

A drag is measured in physical pixels end to end, so a region that crosses monitors of different scale is captured where the user dragged it. Cancelling never stops the recording.

```mermaid
flowchart TD
    start["Capture Screenshot during a recording, after the readiness check"]
    select["RecordingLifecycleService calls SelectRegionAsync"]
    overlays["One non-modal overlay window per monitor"]
    drag["Drag measured in physical pixels, read with GetCursorPos"]
    release{"Button released"}
    cancelled["Cancelled: no image, recording continues"]
    clamp{"Clamped to the monitors, at least 6 physical pixels each way"}
    publish["Fix the Selected result, close the overlays, then return it"]
    capture["DesktopScreenshotImageCaptureService writes the PNG"]

    start --> select --> overlays --> drag --> release
    drag -->|"Esc, Alt+F4 or token cancelled at any point"| cancelled
    release -->|"button up, cursor unreadable"| cancelled
    release -->|"button up"| clamp
    clamp -->|"no"| cancelled
    clamp -->|"yes"| publish --> capture
```

## Operational Model

BugNarrator is currently distributed as a signed macOS app through GitHub Releases.

- build and packaging are driven by `xcodebuild` plus `scripts/build_dmg.sh`
- release readiness is validated with `scripts/release_smoke_test.sh`
- signed/notarized distribution remains a release-manager workflow, not a cloud-hosted runtime deployment

There is no live backend today. Infrastructure work is therefore focused on release automation, documentation delivery, and future reproducibility rather than service hosting.

## Current Architectural Risks

- Windows WPF runtime behavior has not yet been validated on real Windows hardware
- accessibility validation for the live macOS UI is still heavily manual

Track active risks in [GitHub Issues](https://github.com/SureForgeTech/sureforge-capture/issues). Use [docs/roadmap/roadmap.md](../roadmap/roadmap.md) for historical roadmap context only.
