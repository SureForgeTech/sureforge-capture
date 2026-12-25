import Foundation

@MainActor
protocol AudioRecording: AnyObject {
    var currentDuration: TimeInterval { get }
    var requiresMicrophonePermission: Bool { get }
    /// The files the running recording is being written to, so an interrupted run
    /// can find them again. Empty when nothing is recording.
    var activeRecordingFileURLs: [URL] { get }
    func validateRecordingPrerequisites() async -> AppError?
    func validateRecordingActivation() async -> AppError?
    func startRecording() async throws
    func stopRecording() async throws -> RecordedAudio
    func cancelRecording(preserveFile: Bool) async
}

extension AudioRecording {
    var requiresMicrophonePermission: Bool {
        true
    }

    var activeRecordingFileURLs: [URL] {
        []
    }
}

@MainActor
protocol MicrophonePermissionAccessing {
    func currentPermissionState() -> MicrophonePermissionState
    func requestPermissionIfNeeded() async -> MicrophonePermissionState
}

@MainActor
protocol ScreenCapturePermissionAccessing {
    func currentPermissionState() -> ScreenCapturePermissionState
    func requestPermissionIfNeeded() async -> ScreenCapturePermissionState
}

@MainActor
protocol MicrophonePermissionServicing {
    func currentStatus() -> MicrophonePermissionStatus
    func recoveryGuidance(
        for status: MicrophonePermissionStatus,
        runtimeEnvironment: AppRuntimeEnvironment
    ) -> MicrophoneRecoveryGuidance
    func preflightForRecordingStart(audioRecorder: any AudioRecording) async -> RecordingStartPreflightResult
}

@MainActor
protocol ScreenCapturePermissionServicing {
    func currentStatus() -> ScreenCapturePermissionStatus
    func recoveryGuidance(
        for status: ScreenCapturePermissionStatus,
        runtimeEnvironment: AppRuntimeEnvironment
    ) -> ScreenCaptureRecoveryGuidance
    func preflightForScreenshotCapture(
        screenshotCaptureService: any ScreenshotCapturing,
        hasActiveRecordingSession: Bool
    ) async -> ScreenshotCapturePreflightResult
}

protocol TranscriptionServing: Sendable {
    func transcribe(fileURL: URL, apiKey: String, request: TranscriptionRequest) async throws -> TranscriptionResult
    func validateAPIKey(_ apiKey: String, apiBaseURL: URL) async throws
}

protocol HotkeyManaging: AnyObject {
    var onHotKeyPressed: ((HotkeyAction) -> Void)? { get set }
    func register(shortcut: HotkeyShortcut, for action: HotkeyAction)
    func unregisterAll()
}

protocol ScreenshotCapturing {
    @MainActor
    func validateCaptureAvailability() async -> AppError?
    @MainActor
    func captureScreenshot(in rect: CGRect, to url: URL) async throws
}

@MainActor
protocol ScreenshotSelecting {
    func selectRegion() async throws -> ScreenshotSelectionResult
    func cancelActiveSelection()
}

protocol IssueExtracting: Sendable {
    func extractIssues(
        from reviewSession: TranscriptSession,
        apiKey: String,
        model: String,
        apiBaseURL: URL,
        includeScreenshots: Bool,
        capabilities: IssueExtractionCapabilities
    ) async throws -> IssueExtractionResult
}

protocol IssueExporting: Sendable {
    func fetchGitHubRepositories(
        token: String
    ) async throws -> [GitHubRepositoryOption]

    func fetchJiraProjects(
        _ configuration: JiraConnectionConfiguration
    ) async throws -> [JiraProjectOption]

    func fetchJiraIssueTypes(
        for projectKey: String,
        projectID: String?,
        configuration: JiraConnectionConfiguration
    ) async throws -> [JiraIssueTypeOption]

    func validateGitHubConfiguration(
        _ configuration: GitHubExportConfiguration
    ) async throws

    func validateJiraConfiguration(
        _ configuration: JiraExportConfiguration
    ) async throws

    func prepareGitHubExportReview(
        issues: [ExtractedIssue],
        session: TranscriptSession,
        configuration: GitHubExportConfiguration,
        apiKey: String,
        model: String,
        apiBaseURL: URL
    ) async throws -> IssueExportReview

    func prepareJiraExportReview(
        issues: [ExtractedIssue],
        session: TranscriptSession,
        configuration: JiraExportConfiguration,
        apiKey: String,
        model: String,
        apiBaseURL: URL
    ) async throws -> IssueExportReview

    func exportToGitHub(
        issues: [ExtractedIssue],
        session: TranscriptSession,
        configuration: GitHubExportConfiguration
    ) async throws -> [ExportResult]

    func exportToJira(
        issues: [ExtractedIssue],
        session: TranscriptSession,
        configuration: JiraExportConfiguration
    ) async throws -> [ExportResult]

    func exportHistory() async throws -> [ExportReceipt]

    /// Confirms what earlier exports of an issue left open, once the user matched the issue
    /// to one in the tracker. Saves nothing for an issue that was never sent.
    func confirmOpenExports(as result: ExportResult, target: TrackerExportTarget) async throws
}

protocol SessionArtifactsManaging {
    func createArtifactsDirectory(for sessionID: UUID) throws -> URL
    func makeRecordedAudioURL(
        in directoryURL: URL,
        sourceFileURL: URL
    ) -> URL
    func makeScreenshotURL(
        in directoryURL: URL,
        prefix: String,
        index: Int,
        elapsedTime: TimeInterval
    ) -> URL
    @discardableResult
    func removeArtifactsDirectory(at directoryURL: URL) -> ArtifactsRemovalOutcome
    /// Persists the in-progress recording inside its artifacts directory so an
    /// interrupted run can be recovered later (#1480).
    func saveDraft(_ draft: RecordingSessionDraft) throws
    /// Every persisted draft, in a stable order.
    func loadDrafts() -> [RecordingSessionDraft]
    /// Removes only the persisted draft, keeping the artifacts (screenshots, audio).
    func removeDraft(for sessionID: UUID)
    /// Deletes a draft with its screenshots and every audio file it names. Throws
    /// when something is left; the draft then stays listed if possible.
    func deleteDraft(_ draft: RecordingSessionDraft) throws
    /// The recorded audio file of a session, if one was preserved on disk.
    func recordedAudioURL(in directoryURL: URL) -> URL?
    /// The files an interrupted recording was being written to that are still on disk.
    func interruptedAudioURLs(for draft: RecordingSessionDraft) -> [URL]
}

protocol ClipboardWriting {
    func copy(_ string: String)
}

@MainActor
protocol DebugBundleExporting {
    func export(snapshot: DebugBundleSnapshot) throws -> URL?
}

@MainActor
protocol PrivacyDataExporting {
    func export(
        sessions: PrivacyDataSessionStream,
        settings: PrivacyDataExportSettingsSnapshot,
        diagnostics: PrivacyDataExportDiagnosticsSnapshot
    ) throws -> URL?
}

protocol OperationalTelemetryRecording {
    func record(_ name: String, metadata: [String: String])
    func recentEvents(limit: Int) -> [OperationalTelemetryEvent]
    func clear() throws
}

extension OperationalTelemetryRecording {
    func record(_ event: TelemetryEventName, metadata: [String: String] = [:]) {
        record(event.rawValue, metadata: metadata)
    }
}

@MainActor
protocol LocalPrivacyDataManaging {
    /// Returns the names of what could not be deleted.
    func clearLocalSupportArtifacts() async -> [String]
}

protocol KeychainServicing {
    func string(forService service: String, account: String, allowInteraction: Bool) throws -> String?
    func setString(_ value: String, service: String, account: String) throws
    func deleteValue(service: String, account: String) throws
}

extension KeychainServicing {
    func string(forService service: String, account: String) throws -> String? {
        try string(forService: service, account: account, allowInteraction: true)
    }
}

protocol URLOpening {
    @discardableResult
    func open(_ url: URL) -> Bool
}
