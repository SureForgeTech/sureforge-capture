import Foundation

@MainActor
struct AppServiceContainer {
    let audioRecorder: any AudioRecording
    let microphonePermissionService: any MicrophonePermissionServicing
    let screenCapturePermissionService: any ScreenCapturePermissionServicing
    let transcriptionClient: any TranscriptionServing
    let hotkeyManager: any HotkeyManaging
    let screenshotCaptureService: any ScreenshotCapturing
    let screenshotSelectionService: any ScreenshotSelecting
    let issueExtractionService: any IssueExtracting
    let exportService: any IssueExporting
    let artifactsService: any SessionArtifactsManaging
    let clipboardService: any ClipboardWriting
    let urlHandler: any URLOpening
    let debugBundleExporter: any DebugBundleExporting
    let privacyDataExporter: any PrivacyDataExporting
    let telemetryRecorder: any OperationalTelemetryRecording
    let localPrivacyDataManager: any LocalPrivacyDataManaging
    let recordingTimer: RecordingTimerViewModel

    static func production(settingsStore: SettingsStore) -> AppServiceContainer {
        AppServiceContainer(
            audioRecorder: RoutingAudioRecorder(settingsStore: settingsStore),
            microphonePermissionService: MicrophonePermissionService(),
            screenCapturePermissionService: ScreenCapturePermissionService(),
            transcriptionClient: TranscriptionClient(),
            hotkeyManager: HotkeyManager(),
            screenshotCaptureService: ScreenshotCaptureService(),
            screenshotSelectionService: ScreenshotSelectionService(),
            issueExtractionService: IssueExtractionService(),
            exportService: ExportService(),
            artifactsService: SessionArtifactsService(),
            clipboardService: SystemClipboardService(),
            urlHandler: WorkspaceURLHandler(),
            debugBundleExporter: DebugBundleExporter(),
            privacyDataExporter: PrivacyDataExporter(),
            telemetryRecorder: OperationalTelemetryRecorder(),
            localPrivacyDataManager: LocalPrivacyDataManager(
                appSupportURL: AppSupportLocation.appDirectory(),
                temporaryDirectoryURL: FileManager.default.temporaryDirectory,
                telemetryRecorder: OperationalTelemetryRecorder(),
                diagnosticsStore: BugNarratorDiagnostics.store
            ),
            recordingTimer: RecordingTimerViewModel()
        )
    }
}
