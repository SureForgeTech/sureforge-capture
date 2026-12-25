import Combine
import Foundation

enum DisplayedTranscriptCopyResult: Equatable {
    case noDisplayedTranscript
    case transcriptUnavailable
    case copied
}

enum DisplayedTranscriptCopyStatusPresenter {
    static func status(for result: DisplayedTranscriptCopyResult) -> AppStatus? {
        switch result {
        case .noDisplayedTranscript:
            return nil
        case .transcriptUnavailable:
            return .error("Transcription is not available yet. Retry the preserved session first.")
        case .copied:
            return .success("Transcript copied to the clipboard.")
        }
    }
}

enum TranscriptSaveStatusPresenter {
    static func status(savedSession: TranscriptSession?) -> AppStatus? {
        guard savedSession != nil else {
            return nil
        }

        return .success("Transcript saved to session history.")
    }
}

enum SessionDeletionStatusPresenter {
    static func status(
        deletedCount: Int, leftAudio: Bool = false, leftFiles: Bool = false, leftFolders: [URL] = []
    ) -> AppStatus? {
        var problems: [String] = []
        if leftAudio {
            problems.append("Some audio could not be deleted. Its recording is listed as unfinished again; choose Delete there to try again.")
        }
        if leftFiles {
            problems.append("A deleted session is no longer listed, but its file could not be deleted. SureForge Capture tries again at the next save and the next start.")
        }
        if let folder = leftFolders.first {
            let others = leftFolders.count - 1
            let more = others == 0 ? "" : " and \(others) other folder\(others == 1 ? "" : "s")"
            problems.append("Some screenshots or audio of a deleted session could not be deleted. They are still in \((folder.path as NSString).abbreviatingWithTildeInPath)\(more). Delete them there in Finder.")
        }
        guard problems.isEmpty else {
            return .error(problems.joined(separator: " "))
        }
        guard deletedCount > 0 else {
            return nil
        }
        return .success(deletedCount == 1 ? "Deleted 1 session." : "Deleted \(deletedCount) sessions.")
    }
}

@MainActor
final class SessionLibraryStatusPresenter {
    private let errorPresenter: AppErrorPresenter
    var prepareErrorPresentationSideEffects: () -> Void

    init(
        errorPresenter: AppErrorPresenter,
        prepareErrorPresentationSideEffects: @escaping () -> Void = {}
    ) {
        self.errorPresenter = errorPresenter
        self.prepareErrorPresentationSideEffects = prepareErrorPresentationSideEffects
    }

    func presentDisplayedTranscriptCopyResult(_ result: DisplayedTranscriptCopyResult) {
        if let status = DisplayedTranscriptCopyStatusPresenter.status(for: result) {
            errorPresenter.setStatus(status)
        }
    }

    func presentSavedSession(_ savedSession: TranscriptSession?) {
        if let status = TranscriptSaveStatusPresenter.status(savedSession: savedSession) {
            errorPresenter.setStatus(status)
        }
    }

    func presentDeletedCount(
        _ deletedCount: Int, leftAudio: Bool = false, leftFiles: Bool = false, leftFolders: [URL] = []
    ) {
        if let status = SessionDeletionStatusPresenter.status(
            deletedCount: deletedCount, leftAudio: leftAudio, leftFiles: leftFiles, leftFolders: leftFolders
        ) {
            errorPresenter.setStatus(status)
        }
    }

    func presentDeletedUnfinishedRecording() {
        errorPresenter.setStatus(.success("Deleted the unfinished recording."))
    }

    func presentUnfinishedRecordingHasUnsavedTranscript() {
        errorPresenter.setStatus(.error("This recording has a transcript that is not saved yet, and it uses the same screenshots. Save or delete that transcript first."))
    }

    func presentUnfinishedRecordingAlreadyTranscribed() {
        errorPresenter.setStatus(.error("This recording has a transcript that is not saved yet. Choose Save to History first. Deleting that transcript also deletes the recording."))
    }

    func presentUnfinishedRecordingDeletionFailure(_ error: Error) {
        errorPresenter.setStatus(.error("The unfinished recording could not be deleted completely. \(error.localizedDescription)"))
    }

    func presentFailure(_ error: Error) {
        prepareErrorPresentationSideEffects()
        _ = errorPresenter.presentError(error, operation: .sessionLibrary, fallback: { .storageFailure($0) })
    }
}

