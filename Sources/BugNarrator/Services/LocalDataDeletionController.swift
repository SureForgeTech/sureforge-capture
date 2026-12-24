import Foundation

struct LocalDataDeletionOutcome: Equatable {
    let deletedSessionCount: Int
    /// Ends the name of an item that is a link to a folder outside the app's own.
    static let linkedFolderNote = "(kept in another folder that a link points to)"
    /// Names of what is still on disk because it could not be deleted.
    var undeletedItems: [String] = []

    var statusMessage: String {
        guard undeletedItems.isEmpty else {
            var message = "Some local data could not be deleted: \(undeletedItems.joined(separator: ", "))."
            let linkedCount = undeletedItems.filter { $0.hasSuffix(Self.linkedFolderNote) }.count
            if linkedCount > 0 {
                message += " SureForge Capture does not delete files outside its own folder. Delete those files and the link in Finder."
            }
            if linkedCount < undeletedItems.count {
                message += " Quit and reopen SureForge Capture, then choose Delete All Local Data again."
            }
            return message
        }

        if deletedSessionCount == 0 {
            return "Cleared any unfinished recordings, local diagnostics, and export history."
        }

        if deletedSessionCount == 1 {
            return "Deleted 1 local session and cleared local diagnostics."
        }

        return "Deleted \(deletedSessionCount) local sessions and cleared local diagnostics."
    }
}

enum LocalDataDeletionResult: Equatable {
    case blocked(message: String)
    case deleted(LocalDataDeletionOutcome)
}

@MainActor
final class LocalDataDeletionController {
    private let transcriptStore: TranscriptStore
    private let sessionLibrary: SessionLibraryController
    private let supportDataController: SupportDataController
    private let exportHistoryController: ExportHistoryController

    init(
        transcriptStore: TranscriptStore,
        sessionLibrary: SessionLibraryController,
        supportDataController: SupportDataController,
        exportHistoryController: ExportHistoryController
    ) {
        self.transcriptStore = transcriptStore
        self.sessionLibrary = sessionLibrary
        self.supportDataController = supportDataController
        self.exportHistoryController = exportHistoryController
    }

    func deleteAllLocalData(
        currentTranscript: TranscriptSession?,
        statusPhase: AppStatus.Phase,
        isRecordingWorkInProgress: Bool = false
    ) async throws -> LocalDataDeletionResult {
        // The status alone misses a recording that is starting, and a mix that is
        // still running would write its file after the deletion.
        guard !isRecordingWorkInProgress, statusPhase != .recording, statusPhase != .transcribing else {
            return .blocked(message: "Stop recording or transcription before deleting local data.")
        }

        return .deleted(try await deleteAllLocalData(currentTranscript: currentTranscript))
    }

    func deleteAllLocalData(currentTranscript: TranscriptSession?) async throws -> LocalDataDeletionOutcome {
        let idsToDelete = Set(transcriptStore.allStoredSessionIDs())
            .union(currentTranscript.map { [$0.id] } ?? [])
        let deletedSessionCount: Int

        if idsToDelete.isEmpty {
            deletedSessionCount = 0
        } else {
            deletedSessionCount = try sessionLibrary.deleteSessions(withIDs: idsToDelete)
        }

        let undeletedItems = await supportDataController.clearLocalPrivacyArtifacts()
        await exportHistoryController.refreshExportHistory()

        return LocalDataDeletionOutcome(deletedSessionCount: deletedSessionCount, undeletedItems: undeletedItems)
    }
}
