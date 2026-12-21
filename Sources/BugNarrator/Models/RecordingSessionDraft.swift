import Foundation

/// An in-progress recording. It is persisted inside its artifacts directory
/// (`draft.json`) so an interrupted run can be recovered from the session library
/// instead of being lost with the process (#1480). It carries the timeline markers
/// and screenshots captured so far, which are the transcript and screenshot
/// references of the unfinished session.
struct RecordingSessionDraft: Codable, Equatable {
    let sessionID: UUID
    let artifactsDirectoryURL: URL
    var markers: [SessionMarker]
    var screenshots: [SessionScreenshot]

    init(
        sessionID: UUID,
        artifactsDirectoryURL: URL,
        markers: [SessionMarker] = [],
        screenshots: [SessionScreenshot] = []
    ) {
        self.sessionID = sessionID
        self.artifactsDirectoryURL = artifactsDirectoryURL
        self.markers = markers
        self.screenshots = screenshots
    }
}

/// A persisted draft found after an interrupted run, with what is still on disk.
/// The draft keeps its timeline markers and screenshot references either way; only
/// the audio can be missing, because it is written to a temporary location while
/// recording (#1480).
struct RecoveredRecordingDraft: Equatable {
    let draft: RecordingSessionDraft
    let audioFileURL: URL?

    var audioAvailable: Bool {
        audioFileURL != nil
    }
}

/// What an explicit retry of a recovered draft can do.
enum RecordingRecoveryRetry: Equatable {
    case ready(audioFileURL: URL)
    case missingAudio
}

enum RecordingRecoveryRetryOutcome: Equatable {
    case succeeded
    case failed
}

enum InterruptedRecordingRecovery {
    /// Drafts whose session has not completed, in a stable order. A draft is kept
    /// even when its audio is gone: the screenshots and markers are still the
    /// evidence the tester collected.
    static func recover(
        drafts: [RecordingSessionDraft],
        completedSessionIDs: Set<UUID>,
        audioFileURL: (RecordingSessionDraft) -> URL?
    ) -> [RecoveredRecordingDraft] {
        drafts
            .filter { !completedSessionIDs.contains($0.sessionID) }
            .map { RecoveredRecordingDraft(draft: $0, audioFileURL: audioFileURL($0)) }
            .sorted { $0.draft.sessionID.uuidString < $1.draft.sessionID.uuidString }
    }

    static func retry(for recovered: RecoveredRecordingDraft) -> RecordingRecoveryRetry {
        guard let audioFileURL = recovered.audioFileURL else {
            return .missingAudio
        }
        return .ready(audioFileURL: audioFileURL)
    }

    /// Only a successful retry retires the draft. A failed attempt keeps it, so the
    /// tester can retry again or read the screenshots.
    static func keepsDraft(after outcome: RecordingRecoveryRetryOutcome) -> Bool {
        outcome != .succeeded
    }
}

/// Reconstructs the drafts an interrupted run left in storage and runs an
/// explicit retry of one. Completed sessions' drafts are retired when the
/// library reads them, and a retry retires the draft only on success (#1480).
@MainActor
struct RecoveredRecordingDraftRecovery {
    let artifactsService: any SessionArtifactsManaging

    func recoveredDrafts(completedSessionIDs: Set<UUID>) -> [RecoveredRecordingDraft] {
        let drafts = artifactsService.loadDrafts()
        for draft in drafts where completedSessionIDs.contains(draft.sessionID) {
            artifactsService.removeDraft(for: draft.sessionID)
        }
        return InterruptedRecordingRecovery.recover(
            drafts: drafts,
            completedSessionIDs: completedSessionIDs,
            audioFileURL: { draft in
                artifactsService.recordedAudioURL(in: draft.artifactsDirectoryURL)
            }
        )
    }

    func retry(
        _ recovered: RecoveredRecordingDraft,
        using operation: (URL) async throws -> Void
    ) async -> RecordingRecoveryRetryOutcome {
        switch InterruptedRecordingRecovery.retry(for: recovered) {
        case .missingAudio:
            return .failed
        case .ready(let audioFileURL):
            do {
                try await operation(audioFileURL)
            } catch {
                return .failed
            }
            if !InterruptedRecordingRecovery.keepsDraft(after: .succeeded) {
                artifactsService.removeDraft(for: recovered.draft.sessionID)
            }
            return .succeeded
        }
    }
}
