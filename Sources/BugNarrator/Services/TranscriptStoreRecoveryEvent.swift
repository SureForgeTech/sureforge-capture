import Foundation

struct TranscriptStoreRecoveryEvent: Equatable {
    enum Source: Equatable {
        case backup
        case failed
        /// The index was missing and was rebuilt from the session files.
        case rebuiltIndex
        /// The index is missing, and a session file or the key cannot be read now.
        case rebuildPostponed
        /// The index is missing, and a session file is from a newer version of the app.
        case newerVersion
        /// The 500-session retention cap dropped older sessions. Previously
        /// this happened silently and left their screenshots and audio
        /// orphaned on disk with nothing referencing them (#960).
        case retentionEviction
    }

    let source: Source
    let recoveredSessionCount: Int
    var unreadableFileCount = 0
    /// Session files whose name is not that of their session, such as copies.
    var misnamedFileCount = 0
    /// Older sessions that a rebuild left out because of the history limit.
    var unlistedOlderCount = 0
    /// The file that postponed a rebuild. Without one, the key is missing or locked.
    var blockingFileURL: URL?

    var userMessage: String {
        switch source {
        case .backup:
            return "Session history was recovered from the local backup. \(recoveredSessionCount) session\(recoveredSessionCount == 1 ? "" : "s") restored."
        case .failed:
            return "Session history could not be read from the primary or backup store. A new empty library was opened."
        case .rebuiltIndex:
            var message = "The list of saved sessions was missing and was rebuilt from the session files. \(recoveredSessionCount) session\(recoveredSessionCount == 1 ? "" : "s") restored. A session you deleted is listed again if its file could not be deleted at the time."
            if unlistedOlderCount > 0 {
                message += " Only the newest \(recoveredSessionCount) sessions are listed. The files of \(unlistedOlderCount) older \(unlistedOlderCount == 1 ? "session" : "sessions") are still in the app's Sessions folder."
            }
            if unreadableFileCount > 0 {
                message += unreadableFileCount == 1
                    ? " 1 session file could not be read. It was kept in the app's Sessions folder."
                    : " \(unreadableFileCount) session files could not be read. They were kept in the app's Sessions folder."
            }
            if misnamedFileCount > 0 {
                message += misnamedFileCount == 1
                    ? " 1 session file, such as a copy, has a name that does not belong to its session. It was kept in the Sessions folder and is not listed."
                    : " \(misnamedFileCount) session files, such as copies, have names that do not belong to their sessions. They were kept in the Sessions folder and are not listed."
            }
            return message
        case .rebuildPostponed:
            guard let blockingFileURL else {
                return "The list of saved sessions is missing, and the encryption key of the session files cannot be read. Nothing was changed, and nothing can be saved to the history until it can be read. Unlock the login keychain, then reopen the app."
            }
            return "The list of saved sessions is missing, and the session file \(blockingFileURL.lastPathComponent) or its encryption key cannot be read right now. Nothing was changed, and nothing can be saved to the history until it can be read. SureForge Capture tries again at the next save and the next start. If this stays, choose Reveal in Finder, move the file from the Sessions folder to another folder, then save again before you quit the app. Do not delete it."
        case .newerVersion:
            return "The list of saved sessions is missing, and a session was saved by a newer version of SureForge Capture. Nothing was changed, and nothing can be saved to the history with this version. Update the app, then open it again."
        case .retentionEviction:
            let sessionWord = recoveredSessionCount == 1 ? "session" : "sessions"
            return "SureForge Capture keeps the 500 most recent sessions. \(recoveredSessionCount) older \(sessionWord), and the screenshots and audio recorded with \(recoveredSessionCount == 1 ? "it" : "them"), were removed to stay within that limit."
        }
    }
}
