import Foundation

@MainActor
final class RecordingSessionController: ObservableObject {
    @Published private(set) var activeRecordingSession: RecordingSessionDraft?

    private let audioRecorder: any AudioRecording
    private let microphonePermissionService: any MicrophonePermissionServicing
    private let artifactsService: any SessionArtifactsManaging
    private let recordingTimer: RecordingTimerViewModel
    private let recordingLogger: DiagnosticsLogger
    private let fileManager: FileManager

    private var processActivity: NSObjectProtocol?
    private var pendingRecordedAudio: RecordedAudio?
    @Published private var transition: RecordingTransition = .idle

    @Published private(set) var terminationPending = false

    func setTerminationPending(_ pending: Bool) {
        terminationPending = pending
    }

    func hasInFlightRecordingWork(statusPhase: AppStatus.Phase) -> Bool {
        transition != .idle || statusPhase == .recording || statusPhase == .transcribing
    }

    init(
        audioRecorder: any AudioRecording,
        microphonePermissionService: any MicrophonePermissionServicing,
        artifactsService: any SessionArtifactsManaging,
        recordingTimer: RecordingTimerViewModel,
        recordingLogger: DiagnosticsLogger = DiagnosticsLogger(category: .recording),
        fileManager: FileManager = .default
    ) {
        self.audioRecorder = audioRecorder
        self.microphonePermissionService = microphonePermissionService
        self.artifactsService = artifactsService
        self.recordingTimer = recordingTimer
        self.recordingLogger = recordingLogger
        self.fileManager = fileManager
    }

    var currentDuration: TimeInterval {
        audioRecorder.currentDuration
    }

    var pendingRecordedAudioSnapshot: RecordedAudio? {
        pendingRecordedAudio
    }

    /// From Stop until the recording is transcribed, saved or kept. The finished audio
    /// may be the only copy during this time.
    var isStoppingSession: Bool {
        transition == .stopping
    }

    var hasActiveProcessActivity: Bool {
        processActivity != nil
    }

    func startSession(
        statusPhase: AppStatus.Phase,
        activityReason: String
    ) async -> RecordingSessionStartOutcome {
        guard !terminationPending, transition == .idle else {
            return .transitionInProgress
        }

        transition = .starting
        defer { transition = .idle }

        guard statusPhase != .recording, statusPhase != .transcribing else {
            return .busy
        }

        if let activeRecordingSession {
            beginActivity(reason: activityReason)
            startTimer()
            return .restored(activeRecordingSession)
        }

        let preflightResult = await microphonePermissionService.preflightForRecordingStart(audioRecorder: audioRecorder)
        if let preflightError = preflightResult.error {
            return .preflightFailure(preflightError)
        }

        do {
            let sessionID = UUID()
            let artifactsDirectoryURL = try artifactsService.createArtifactsDirectory(for: sessionID)

            do {
                try await audioRecorder.startRecording()
                pendingRecordedAudio = nil
                stopTimer(resetElapsed: true)
                let recordingSession = RecordingSessionDraft(
                    sessionID: sessionID,
                    artifactsDirectoryURL: artifactsDirectoryURL,
                    audioFileNames: audioRecorder.activeRecordingFileURLs.map(\.lastPathComponent)
                )
                activeRecordingSession = recordingSession
                // Persist the draft so an interrupted run can be recovered from the
                // session library. A failure here must not block the recording.
                saveDraft(recordingSession)
                beginActivity(reason: activityReason)
                startTimer()
                return .started(recordingSession)
            } catch {
                artifactsService.removeArtifactsDirectory(at: artifactsDirectoryURL)
                throw error
            }
        } catch {
            return .failure(error)
        }
    }

    func beginStoppingSession(statusPhase: AppStatus.Phase) -> RecordingSessionStopReadiness {
        guard transition == .idle else {
            return .transitionInProgress
        }

        guard statusPhase == .recording else {
            return .noActiveRecording
        }

        guard let activeRecordingSession else {
            return .missingSessionMetadata
        }

        transition = .stopping
        return .ready(activeRecordingSession)
    }

    func prepareForStopSession() {
        stopTimer(resetElapsed: false)
    }

    func stopRecording() async throws -> RecordedAudio {
        let recordedAudio = try await audioRecorder.stopRecording()
        pendingRecordedAudio = recordedAudio
        // Mixing replaces the source files, so point the draft at the finished one
        // in case the app stops again before the transcript is saved.
        if var recordingSession = activeRecordingSession {
            recordingSession.audioFileNames = [recordedAudio.fileURL.lastPathComponent]
            activeRecordingSession = recordingSession
            // Without a saved draft the old one still names the source files, so
            // they stay until the pending audio is cleaned up.
            guard saveDraft(recordingSession) else { return recordedAudio }
        }
        recordedAudio.replacedFileURLs.forEach { try? fileManager.removeItem(at: $0) }
        pendingRecordedAudio?.replacedFileURLs = []
        return recordedAudio
    }

    func finishStoppingSession() {
        transition = .idle
    }

    func cancelSession(
        preserveFile: Bool,
        onCancelWillBegin: () -> Void
    ) async -> RecordingSessionCancelOutcome {
        guard transition == .idle else {
            return .transitionInProgress
        }

        transition = .cancelling
        defer { transition = .idle }

        onCancelWillBegin()
        stopTimer(resetElapsed: true)
        endActivity()
        await audioRecorder.cancelRecording(preserveFile: preserveFile)

        let cancelledSession = activeRecordingSession
        if let cancelledSession {
            if !preserveFile {
                // A recorder that already failed no longer knows its file.
                for url in artifactsService.interruptedAudioURLs(for: cancelledSession) {
                    try? fileManager.removeItem(at: url)
                }
            }
            artifactsService.removeDraft(for: cancelledSession.sessionID)
            artifactsService.removeArtifactsDirectory(at: cancelledSession.artifactsDirectoryURL)
            activeRecordingSession = nil
        }

        pendingRecordedAudio = nil
        return .cancelled(cancelledSession)
    }

    func updateActiveRecordingSession(_ recordingSession: RecordingSessionDraft) {
        activeRecordingSession = recordingSession
        saveDraft(recordingSession)
    }

    func clearActiveRecordingSession() {
        // The draft is left in place: the session may only be staged in memory at
        // this point, and the recovery slice decides when a draft is retired.
        activeRecordingSession = nil
    }

    func startTimer() {
        recordingTimer.start()
    }

    func stopTimer(resetElapsed: Bool) {
        recordingTimer.stop(resetElapsed: resetElapsed)
    }

    func beginActivity(reason: String) {
        endActivity()
        processActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: reason
        )
    }

    func swapActivity(reason: String) {
        beginActivity(reason: reason)
    }

    func endActivity() {
        if let processActivity {
            ProcessInfo.processInfo.endActivity(processActivity)
        }

        processActivity = nil
    }

    /// Lets go of the finished audio without deleting the recording. When the draft
    /// could not be updated it still names the source files, so those are kept and
    /// the combined copy, which nothing would list, is not.
    func keepPendingRecordedAudio() {
        if let pendingRecordedAudio, !pendingRecordedAudio.replacedFileURLs.isEmpty,
           pendingRecordedAudio.replacedFileURLs.allSatisfy({ fileManager.fileExists(atPath: $0.path) }) {
            try? fileManager.removeItem(at: pendingRecordedAudio.fileURL)
        }
        pendingRecordedAudio = nil
    }

    func cleanupPendingRecordedAudioIfNeeded(debugMode: Bool) {
        guard let pendingRecordedAudio else {
            return
        }

        if !debugMode {
            for url in [pendingRecordedAudio.fileURL] + pendingRecordedAudio.replacedFileURLs {
                try? fileManager.removeItem(at: url)
            }
            recordingLogger.debug(
                "temporary_audio_removed",
                "Removed the temporary recorded audio file after use.",
                metadata: ["file_name": pendingRecordedAudio.fileURL.lastPathComponent]
            )
        } else {
            recordingLogger.debug(
                "temporary_audio_preserved",
                "Preserved the temporary recorded audio file because debug mode is enabled.",
                metadata: ["file_name": pendingRecordedAudio.fileURL.lastPathComponent]
            )
        }

        self.pendingRecordedAudio = nil
    }
}

private enum RecordingTransition {
    case idle
    case starting
    case stopping
    case cancelling
}

private extension RecordingSessionController {
    /// A draft save failure must not block a recording, but it must not be silent
    /// either: the recovery path would quietly stop working (#960's lesson).
    @discardableResult
    func saveDraft(_ draft: RecordingSessionDraft) -> Bool {
        do {
            try artifactsService.saveDraft(draft)
            return true
        } catch {
            recordingLogger.warning(
                "recording_draft_save_failed",
                "Could not persist the in-progress recording draft; interrupted-run recovery will not find it.",
                metadata: ["session_id": draft.sessionID.uuidString, "error": error.localizedDescription]
            )
            return false
        }
    }
}
