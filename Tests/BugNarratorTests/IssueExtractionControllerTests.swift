import XCTest
@testable import BugNarrator

@MainActor
final class IssueExtractionControllerTests: XCTestCase {
    func testStatusPresenterMapsManualExtractionStatuses() {
        XCTAssertEqual(
            IssueExtractionStatusPresenter.manualProgressStatus,
            .transcribing("Running issue extraction with a 10-second time limit...")
        )
        XCTAssertEqual(
            IssueExtractionStatusPresenter.manualCompletionStatus(issueCount: 3),
            .success("Extracted 3 review issues.")
        )
    }

    func testManualIssueExtractionPresenterSetsProgressStatus() {
        let harness = makeManualIssueExtractionPresenter()

        harness.presenter.presentRequestStarted(sessionID: UUID())

        XCTAssertEqual(harness.presentationState.status, IssueExtractionStatusPresenter.manualProgressStatus)
        XCTAssertNil(harness.presentationState.currentError)
        XCTAssertEqual(harness.transcriptWindowOpenCount(), 0)
        XCTAssertEqual(harness.settingsWindowOpenCount(), 0)
        XCTAssertTrue(harness.telemetryRecorder.recordedEvents.isEmpty)
    }

    func testManualIssueExtractionPresenterSetsCompletionStatusAndShowsTranscriptWindow() {
        let harness = makeManualIssueExtractionPresenter(status: .transcribing("Running extraction."))

        harness.presenter.presentCompletion(issueCount: 2)

        XCTAssertEqual(
            harness.presentationState.status,
            IssueExtractionStatusPresenter.manualCompletionStatus(issueCount: 2)
        )
        XCTAssertNil(harness.presentationState.currentError)
        XCTAssertEqual(harness.transcriptWindowOpenCount(), 1)
        XCTAssertEqual(harness.settingsWindowOpenCount(), 0)
        XCTAssertTrue(harness.telemetryRecorder.recordedEvents.isEmpty)
    }

    func testManualIssueExtractionPresenterPresentsPreflightFailure() {
        let harness = makeManualIssueExtractionPresenter()
        let expectedError = AppError.missingAPIKey

        harness.presenter.presentPreflightFailure(expectedError, sessionID: UUID())

        XCTAssertEqual(harness.presentationState.status, .error(expectedError.userMessage))
        XCTAssertEqual(harness.presentationState.currentError, expectedError)
        XCTAssertEqual(harness.transcriptWindowOpenCount(), 0)
        XCTAssertEqual(harness.settingsWindowOpenCount(), 1)
        XCTAssertEqual(harness.telemetryRecorder.recordedEvents.first?.name, "app_error")
        XCTAssertEqual(harness.telemetryRecorder.recordedEvents.first?.metadata["operation"], "post_transcription")
    }

    func testManualPreflightKeepsEndpointDetailsOutOfDiagnostics() async throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("IssueExtractionDiagnostics-\(UUID().uuidString).json")
        let store = DiagnosticsLogStore(storageURL: storageURL)
        let harness = makeManualIssueExtractionPresenter(
            logger: DiagnosticsLogger(category: .transcription, store: store)
        )
        let sessionID = UUID()
        let detail = "Cannot send the API key and transcript to .local over HTTP."
        let error = AppError.transcriptionFailure(detail)

        harness.presenter.presentPreflightFailure(error, sessionID: sessionID)

        let deadline = ContinuousClock.now + .seconds(2)
        var entries = await store.recentEntries()
        while entries.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            entries = await store.recentEntries()
        }

        XCTAssertEqual(harness.presentationState.status, .error(error.userMessage))
        XCTAssertEqual(entries.first?.event, "issue_extraction_preflight_failed")
        XCTAssertEqual(entries.first?.message, "Issue extraction could not start. See the in-app error for details.")
        XCTAssertEqual(entries.first?.metadata["session_id"], sessionID.uuidString)
        await store.clear()
    }

    func testManualIssueExtractionPresenterNormalizesExtractionFailure() {
        let harness = makeManualIssueExtractionPresenter(status: .transcribing("Running extraction."))
        let error = NSError(
            domain: "BugNarratorTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Extraction timed out"]
        )
        let expectedError = AppError.issueExtractionFailure("Extraction timed out")

        harness.presenter.presentFailure(error)

        XCTAssertEqual(harness.presentationState.status, .error(expectedError.userMessage))
        XCTAssertEqual(harness.presentationState.currentError, expectedError)
        XCTAssertEqual(harness.transcriptWindowOpenCount(), 0)
        XCTAssertEqual(harness.settingsWindowOpenCount(), 0)
        XCTAssertEqual(harness.telemetryRecorder.recordedEvents.first?.name, "app_error")
        XCTAssertEqual(harness.telemetryRecorder.recordedEvents.first?.metadata["operation"], "post_transcription")
    }

    func testIssueExtractionFailurePresenterNormalizesStorageFailure() {
        let harness = makeIssueExtractionFailurePresenter()
        let error = NSError(
            domain: "BugNarratorTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Could not save issue"]
        )
        let expectedError = AppError.storageFailure("Could not save issue")

        harness.presenter.presentFailure(error)

        XCTAssertEqual(harness.presentationState.status, .error(expectedError.userMessage))
        XCTAssertEqual(harness.presentationState.currentError, expectedError)
        XCTAssertEqual(harness.telemetryRecorder.recordedEvents.first?.name, "app_error")
        XCTAssertEqual(harness.telemetryRecorder.recordedEvents.first?.metadata["operation"], "issue_extraction")
    }

    func testIssueExtractionFailurePresenterRunsCleanupHookOnFailure() {
        var cleanupCallCount = 0
        let harness = makeIssueExtractionFailurePresenter(
            prepareErrorPresentationSideEffects: { cleanupCallCount += 1 }
        )

        harness.presenter.presentFailure(AppError.storageFailure("Could not save."))

        XCTAssertEqual(cleanupCallCount, 1, "presentFailure must run the cleanup hook before delegating to errorPresenter.")
    }

    func testPreflightMapsCredentialTranscriptAndRecordingFailures() throws {
        let harness = try IssueExtractionControllerHarness()
        defer { harness.cleanup() }

        let session = harness.makeSession(transcript: "Transcript")
        XCTAssertEqual(
            harness.controller.preflightIssueExtraction(
                for: session,
                hasUsableAIProviderCredential: false,
                aiProviderCompatibilityIssue: nil,
                statusPhase: .idle
            ),
            .missingAPIKey
        )
        XCTAssertEqual(
            harness.controller.preflightIssueExtraction(
                for: harness.makeSession(transcript: "  \n"),
                hasUsableAIProviderCredential: true,
                aiProviderCompatibilityIssue: nil,
                statusPhase: .idle
            ),
            .emptyTranscript
        )
        XCTAssertEqual(
            harness.controller.preflightIssueExtraction(
                for: session,
                hasUsableAIProviderCredential: true,
                aiProviderCompatibilityIssue: nil,
                statusPhase: .recording
            ),
            .recordingFailure("Stop the current recording before extracting issues.")
        )
        XCTAssertEqual(
            harness.controller.preflightIssueExtraction(
                for: session,
                hasUsableAIProviderCredential: true,
                aiProviderCompatibilityIssue: "Provider unavailable.",
                statusPhase: .idle
            ),
            .transcriptionFailure("Provider unavailable.")
        )
    }

    func testExtractIssuesPersistsResultAndClearsProgress() async throws {
        let harness = try IssueExtractionControllerHarness()
        defer { harness.cleanup() }

        let session = harness.makeSession(transcript: "The save button fails.")
        try harness.transcriptStore.add(session)
        let issue = harness.makeIssue(title: "Save button fails")
        await harness.issueExtractionService.setResult(
            IssueExtractionResult(summary: "One bug.", issues: [issue])
        )

        let extraction = try await harness.controller.extractIssues(
            for: session,
            apiKey: "test-key",
            model: "gpt-test",
            apiBaseURL: URL(string: "https://api.example.test")!,
            includeScreenshots: false,
            capabilities: .hosted,
            completionLog: .manual
        )

        XCTAssertEqual(extraction.issues.map(\.title), ["Save button fails"])
        XCTAssertNil(harness.controller.issueExtractionSessionID)
        XCTAssertEqual(harness.transcriptStore.session(with: session.id)?.issueExtraction?.summary, "One bug.")
        XCTAssertEqual(harness.sessionLibrary.currentTranscript?.id, session.id)
    }

    func testUpdateExtractedIssuePersistsEditedIssue() throws {
        let harness = try IssueExtractionControllerHarness()
        defer { harness.cleanup() }

        let issue = harness.makeIssue(title: "Original title")
        let session = harness.makeSession(
            transcript: "Transcript",
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )
        try harness.transcriptStore.add(session)

        var updatedIssue = issue
        updatedIssue.title = "Updated title"

        XCTAssertTrue(try harness.controller.updateExtractedIssue(updatedIssue, in: session.id))
        XCTAssertEqual(
            harness.transcriptStore.session(with: session.id)?.issueExtraction?.issues.first?.title,
            "Updated title"
        )
    }

    func testSetIssueSelectionPersistsSingleIssueSelection() throws {
        let harness = try IssueExtractionControllerHarness()
        defer { harness.cleanup() }

        let issue = harness.makeIssue(title: "Selectable", isSelectedForExport: false)
        let session = harness.makeSession(
            transcript: "Transcript",
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )
        try harness.transcriptStore.add(session)

        XCTAssertTrue(try harness.controller.setIssueSelection(true, issueID: issue.id, in: session.id))
        XCTAssertEqual(
            harness.transcriptStore.session(with: session.id)?.issueExtraction?.issues.first?.isSelectedForExport,
            true
        )
    }

    func testSetAllIssuesSelectedPersistsBulkSelection() throws {
        let harness = try IssueExtractionControllerHarness()
        defer { harness.cleanup() }

        let firstIssue = harness.makeIssue(title: "First", isSelectedForExport: false)
        let secondIssue = harness.makeIssue(title: "Second", isSelectedForExport: true)
        let session = harness.makeSession(
            transcript: "Transcript",
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [firstIssue, secondIssue])
        )
        try harness.transcriptStore.add(session)

        XCTAssertTrue(try harness.controller.setAllIssuesSelected(false, in: session.id))
        XCTAssertEqual(
            harness.transcriptStore.session(with: session.id)?.issueExtraction?.issues.map(\.isSelectedForExport),
            [false, false]
        )
    }

    // MARK: - attempt(_:) helper (#578)

    func testAttemptDiscardsSuccessResultAndSkipsPresentFailure() {
        let harness = makeIssueExtractionFailurePresenter()

        harness.presenter.attempt { true }

        XCTAssertNil(harness.presentationState.currentError)
        XCTAssertTrue(harness.telemetryRecorder.recordedEvents.isEmpty)
    }

    func testAttemptWithVoidOperationRunsAndSkipsPresentFailure() {
        let harness = makeIssueExtractionFailurePresenter()
        var ran = false

        harness.presenter.attempt { () -> Void in ran = true }

        XCTAssertTrue(ran)
        XCTAssertNil(harness.presentationState.currentError)
        XCTAssertTrue(harness.telemetryRecorder.recordedEvents.isEmpty)
    }

    func testAttemptDelegatesThrownErrorToPresentFailure() {
        let harness = makeIssueExtractionFailurePresenter()
        let error = NSError(
            domain: "BugNarratorTests",
            code: 9,
            userInfo: [NSLocalizedDescriptionKey: "Mutation blocked"]
        )

        harness.presenter.attempt { () throws -> Bool in throw error }

        XCTAssertEqual(harness.presentationState.currentError, AppError.storageFailure("Mutation blocked"))
        XCTAssertEqual(harness.telemetryRecorder.recordedEvents.first?.name, "app_error")
    }

    private func makeIssueExtractionFailurePresenter(
        status: AppStatus = .idle(),
        prepareErrorPresentationSideEffects: @escaping () -> Void = {}
    ) -> (
        presenter: IssueExtractionFailurePresenter,
        presentationState: AppPresentationState,
        telemetryRecorder: MockOperationalTelemetryRecorder
    ) {
        let presentationState = AppPresentationState(status: status)
        let telemetryRecorder = MockOperationalTelemetryRecorder()
        let presenter = IssueExtractionFailurePresenter(
            errorPresenter: AppErrorPresenter(
                presentationState: presentationState,
                telemetryRecorder: telemetryRecorder
            ),
            prepareErrorPresentationSideEffects: prepareErrorPresentationSideEffects
        )

        return (
            presenter: presenter,
            presentationState: presentationState,
            telemetryRecorder: telemetryRecorder
        )
    }

    private func makeManualIssueExtractionPresenter(
        status: AppStatus = .idle(),
        logger: DiagnosticsLogger = DiagnosticsLogger(category: .transcription)
    ) -> (
        presenter: ManualIssueExtractionStatusPresenter,
        presentationState: AppPresentationState,
        telemetryRecorder: MockOperationalTelemetryRecorder,
        transcriptWindowOpenCount: () -> Int,
        settingsWindowOpenCount: () -> Int
    ) {
        let presentationState = AppPresentationState(status: status)
        let telemetryRecorder = MockOperationalTelemetryRecorder()
        var transcriptWindowOpenCount = 0
        var settingsWindowOpenCount = 0
        let presenter = ManualIssueExtractionStatusPresenter(
            errorPresenter: AppErrorPresenter(
                presentationState: presentationState,
                telemetryRecorder: telemetryRecorder
            ),
            showTranscriptWindow: {
                transcriptWindowOpenCount += 1
            },
            showSettingsWindow: {
                settingsWindowOpenCount += 1
            },
            logger: logger
        )

        return (
            presenter: presenter,
            presentationState: presentationState,
            telemetryRecorder: telemetryRecorder,
            transcriptWindowOpenCount: { transcriptWindowOpenCount },
            settingsWindowOpenCount: { settingsWindowOpenCount }
        )
    }
}

@MainActor
private final class IssueExtractionControllerHarness {
    let rootDirectoryURL: URL
    let transcriptStore: TranscriptStore
    let issueExtractionService: MockIssueExtractionService
    let sessionLibrary: SessionLibraryController
    let controller: IssueExtractionController

    init() throws {
        let fileManager = FileManager.default
        rootDirectoryURL = fileManager.temporaryDirectory
            .appendingPathComponent("BugNarratorIssueExtractionControllerTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)

        transcriptStore = TranscriptStore(
            fileManager: fileManager,
            storageURL: rootDirectoryURL.appendingPathComponent("sessions.json")
        )
        issueExtractionService = MockIssueExtractionService()
        let artifactsService = MockArtifactsService(
            rootDirectoryURL: rootDirectoryURL.appendingPathComponent("artifacts", isDirectory: true)
        )
        sessionLibrary = SessionLibraryController(
            transcriptStore: transcriptStore,
            artifactsService: artifactsService,
            clipboardService: MockClipboardService()
        )
        controller = IssueExtractionController(
            sessionLibrary: sessionLibrary,
            issueExtractionService: issueExtractionService
        )
    }

    func makeSession(
        transcript: String,
        issueExtraction: IssueExtractionResult? = nil
    ) -> TranscriptSession {
        TranscriptSession(
            createdAt: Date(),
            transcript: transcript,
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: issueExtraction
        )
    }

    func makeIssue(
        title: String,
        isSelectedForExport: Bool = true
    ) -> ExtractedIssue {
        ExtractedIssue(
            title: title,
            category: .bug,
            summary: "Summary for \(title)",
            evidenceExcerpt: "Evidence for \(title)",
            timestamp: 2,
            requiresReview: true,
            isSelectedForExport: isSelectedForExport
        )
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: rootDirectoryURL)
    }
}
