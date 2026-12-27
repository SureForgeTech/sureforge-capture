import Foundation
import XCTest
@testable import BugNarrator

/// #1504 point 3: a failure caused by a refused key has to lead to the AI
/// provider settings, and every other failure keeps the retry alone.
///
/// The decision is made from the saved reason of the failure. The old rule
/// asked whether a key happened to be in the keychain right now, which hid the
/// Settings button exactly when it was needed — a revoked key is still saved —
/// and sent a session that failed for another reason to Settings merely
/// because the user had no key.
final class ProviderSetupRecoveryTests: XCTestCase {
    // MARK: - The issue-extraction notice

    func testARefusedCredentialLeadsToSettingsAndKeepsTheRetry() {
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: .providerSetup),
            [.openSettings, .retryIssueExtraction],
            "Open Settings comes first; the retry stays as the second button."
        )
    }

    func testEveryOtherFailureKeepsTheRetryAlone() {
        for reason in [
            IssueExtractionFailureReason.providerQuotaExhausted,
            .rateLimited,
            .connection,
            .other
        ] {
            XCTAssertEqual(
                IssueExtractionFailureNotice.actions(for: reason),
                [.retryIssueExtraction],
                "\(reason.rawValue) is not a credential failure."
            )
        }
    }

    func testTheSavedReasonCoversAMissingRefusedOrRevokedKey() {
        XCTAssertEqual(IssueExtractionFailureReason(AppError.missingAPIKey), .providerSetup)
        XCTAssertEqual(IssueExtractionFailureReason(AppError.invalidAPIKey), .providerSetup)
        XCTAssertEqual(IssueExtractionFailureReason(AppError.revokedAPIKey), .providerSetup)
    }

    /// A provider that refuses the key because it has no permission answers
    /// 403. That is a refusal of the credential, so it has to reach the same
    /// saved reason as an invalid or revoked key.
    func testAKeyRefusedForPermissionMapsToTheSameSavedReason() {
        let body = """
        {"error":{"message":"Your API key does not have permission to use this model."}}
        """
        let mapped = OpenAIErrorMapper.mapResponse(
            statusCode: 403,
            data: Data(body.utf8),
            fallback: AppError.issueExtractionFailure
        )

        XCTAssertEqual(
            mapped,
            .invalidAPIKey,
            "A 403 that is not a revocation refused the credential."
        )
        XCTAssertEqual(
            IssueExtractionFailureReason(mapped),
            .providerSetup,
            "So the saved reason sends the user to the provider settings."
        )
    }

    func testARevokedKeyIsStillARefusedCredential() {
        let body = """
        {"error":{"message":"Your key was revoked."}}
        """
        let mapped = OpenAIErrorMapper.mapResponse(
            statusCode: 403,
            data: Data(body.utf8),
            fallback: AppError.issueExtractionFailure
        )

        XCTAssertEqual(mapped, .revokedAPIKey)
        XCTAssertEqual(IssueExtractionFailureReason(mapped), .providerSetup)
    }

    // MARK: - Sessions saved before this change

    /// A session saved before this change carries the coarse reason it was
    /// saved with. It has to stay readable, and it has to keep leading to the
    /// provider settings.
    func testASessionSavedBeforeThisChangeStillReadsAndStillLeadsToSettings() throws {
        let saved = """
        {"reason":"providerSetup","failedAt":700000000}
        """
        let failure = try JSONDecoder().decode(IssueExtractionFailure.self, from: Data(saved.utf8))

        XCTAssertEqual(failure.reason, .providerSetup)
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: failure.reason),
            [.openSettings, .retryIssueExtraction],
            "A session saved before this change must still lead to the provider settings."
        )
    }

    func testAReasonFromANewerVersionStaysReadable() throws {
        let saved = """
        {"reason":"somethingFromTheFuture","failedAt":700000000}
        """
        let failure = try JSONDecoder().decode(IssueExtractionFailure.self, from: Data(saved.utf8))

        XCTAssertEqual(failure.reason, .other)
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: failure.reason),
            [.retryIssueExtraction]
        )
    }

    // MARK: - The recording that never got a transcript

    func testARecordingThatFailedForAKeyReasonOffersTheSettings() {
        for reason in [
            PendingTranscriptionFailureReason.missingAPIKey,
            .invalidAPIKey,
            .revokedAPIKey,
            .providerSetup
        ] {
            XCTAssertTrue(
                PendingTranscriptionBanner.needsProviderSetup(for: [reason]),
                "\(reason.rawValue) is fixed in the provider setup."
            )
        }
    }

    func testARecordingThatFailedForAnotherReasonDoesNot() {
        for reason in [
            PendingTranscriptionFailureReason.networkTimeout,
            .networkFailure,
            .rateLimited,
            .providerQuotaExhausted,
            .providerRejected,
            .transcriptionFailure,
            .emptyTranscript,
            .crashRecovery
        ] {
            XCTAssertFalse(
                PendingTranscriptionBanner.needsProviderSetup(for: [reason]),
                "\(reason.rawValue) is not a credential failure."
            )
        }
    }

    func testOneRefusedKeyAmongThePendingRecordingsIsEnough() {
        XCTAssertTrue(
            PendingTranscriptionBanner.needsProviderSetup(for: [.networkTimeout, .revokedAPIKey]),
            "One refused key among the pending recordings is a setup problem."
        )
    }

    func testNoPendingRecordingsNeedNoSettings() {
        XCTAssertFalse(PendingTranscriptionBanner.needsProviderSetup(for: []))
    }

    // MARK: - The decision does not read the keychain

    /// Pins the signal, not just the rule: a view that asked the keychain
    /// again would pass every mapping test above while still hiding the
    /// Settings button for a session whose key was refused.
    func testTheNoticeDoesNotAskWhetherAKeyIsPresent() throws {
        let viewURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BugNarrator/Views/TranscriptRecoveryAndHistoryViews.swift")
        let source = try String(contentsOf: viewURL, encoding: .utf8)

        XCTAssertFalse(
            source.contains("needsAPIKeySetup"),
            "The notice must decide from the saved failure reason, not from the keychain (#1504)."
        )
    }
}
