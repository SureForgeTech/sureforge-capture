import Foundation

extension AppState {
    // MARK: - Methods

    func copyDisplayedTranscript() {
        sessionLibraryStatusPresenter.presentDisplayedTranscriptCopyResult(sessionLibrary.copyDisplayedTranscript())
    }

    func saveCurrentTranscriptToHistory() {
        sessionLibraryStatusPresenter.present(
            { try sessionLibrary.saveCurrentTranscriptToHistory() },
            success: { sessionLibraryStatusPresenter.presentSavedSession($0) }
        )
    }

    func deleteDisplayedTranscript() {
        sessionLibraryStatusPresenter.present(
            { try sessionLibrary.deleteDisplayedTranscript() },
            success: { sessionLibraryStatusPresenter.presentDeletedCount(
                $0,
                leftAudio: sessionLibrary.lastDeletionLeftAudio,
                leftFiles: sessionLibrary.lastDeletionLeftFiles,
                leftFolders: sessionLibrary.lastDeletionLeftFolders
            ) }
        )
    }

    func deleteSessions(withIDs ids: Set<UUID>) {
        sessionLibraryStatusPresenter.present(
            { try sessionLibrary.deleteSessions(withIDs: ids) },
            success: { sessionLibraryStatusPresenter.presentDeletedCount(
                $0,
                leftAudio: sessionLibrary.lastDeletionLeftAudio,
                leftFiles: sessionLibrary.lastDeletionLeftFiles,
                leftFolders: sessionLibrary.lastDeletionLeftFolders
            ) }
        )
    }

    func isUnsaved(_ sessionID: UUID) -> Bool {
        currentTranscript?.id == sessionID && !currentTranscriptIsPersisted
    }

    // MARK: - Computed properties

    var currentTranscript: TranscriptSession? {
        get { sessionLibrary.currentTranscript }
        set { sessionLibrary.currentTranscript = newValue }
    }

    var selectedTranscriptID: UUID? {
        get { sessionLibrary.selectedTranscriptID }
        set { sessionLibrary.selectedTranscriptID = newValue }
    }

    var displayedTranscript: TranscriptSession? {
        sessionLibrary.displayedTranscript
    }

    var currentTranscriptIsPersisted: Bool {
        sessionLibrary.currentTranscriptIsPersisted
    }
}
