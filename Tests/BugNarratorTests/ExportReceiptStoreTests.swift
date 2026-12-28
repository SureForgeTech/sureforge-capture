import Foundation
import XCTest
@testable import BugNarrator

final class ExportReceiptStoreTests: XCTestCase {
    private func makeTempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportReceiptStoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testAbsentFileReturnsNoReceipts() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ExportReceiptStore(storageURL: dir.appendingPathComponent("export-receipts.json"))

        let receipts = try await store.allReceipts()
        XCTAssertTrue(receipts.isEmpty)
    }

    func testCorruptFileFailsClosedAndPreservesCorruptSnapshot() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storageURL = dir.appendingPathComponent("export-receipts.json")
        try Data("{ this is not valid json".utf8).write(to: storageURL)

        let store = ExportReceiptStore(storageURL: storageURL)

        // Reads fail closed rather than reporting "no receipts" (which would let an
        // already-exported issue be duplicated).
        do {
            _ = try await store.receipt(for: "bnexp-deadbeef")
            XCTFail("Expected the corrupt store to fail closed")
        } catch is AppError {
            // expected
        }

        // The corrupt bytes are preserved for forensics, and the original is untouched.
        let backupURL = dir.appendingPathComponent("export-receipts.corrupt.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertEqual(try Data(contentsOf: backupURL), try Data(contentsOf: storageURL))
    }

    func testValidFileLoadsReceipts() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storageURL = dir.appendingPathComponent("export-receipts.json")
        let store = ExportReceiptStore(storageURL: storageURL)

        try await store.markSucceeded(
            fingerprint: "bnexp-1",
            sourceIssueID: UUID(),
            destination: .github,
            targetIdentity: "acme/bugnarrator",
            remoteIdentifier: "#1",
            remoteURL: URL(string: "https://github.com/acme/bugnarrator/issues/1")
        )

        let reloaded = ExportReceiptStore(storageURL: storageURL)
        let receipts = try await reloaded.allReceipts()
        XCTAssertEqual(receipts.count, 1)
        XCTAssertEqual(receipts.first?.remoteIdentifier, "#1")
    }

    func testARefusedExportIsKeptAndStillReadsAsPending() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storageURL = dir.appendingPathComponent("export-receipts.json")
        let store = ExportReceiptStore(storageURL: storageURL)
        try await store.markPending(
            fingerprint: "bnexp-2", sourceIssueID: UUID(), destination: .jira, targetIdentity: "FM"
        )
        let beforeRefusal = try await store.receipt(for: "bnexp-2")
        XCTAssertEqual(beforeRefusal?.outcome, .uncertain)

        try await store.markRefused(for: "bnexp-2")
        try await store.markRefused(for: "bnexp-unknown")

        let receipts = try await ExportReceiptStore(storageURL: storageURL).allReceipts()
        XCTAssertEqual(receipts.map(\.outcome), [.failed])
        // An older version of the app reads only this value. It must look for the issue
        // before it creates one, and it must not take the file for a corrupt one.
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: storageURL)) as? [String: [String: Any]]
        XCTAssertEqual(json?["bnexp-2"]?["state"] as? String, "pending")
    }

    func testARefusalNeverChangesAConfirmedExport() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ExportReceiptStore(storageURL: dir.appendingPathComponent("export-receipts.json"))
        try await store.markSucceeded(
            fingerprint: "bnexp-3", sourceIssueID: UUID(), destination: .github,
            targetIdentity: "acme/app", remoteIdentifier: "#3", remoteURL: nil
        )

        try await store.markRefused(for: "bnexp-3")

        let receipt = try await store.receipt(for: "bnexp-3")
        XCTAssertEqual(receipt?.outcome, .confirmed)
        XCTAssertNil(receipt?.wasRefused)
    }

    func testReceiptsSavedBeforeRefusalsWereKeptStillLoad() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storageURL = dir.appendingPathComponent("export-receipts.json")
        try Data("""
        {"bnexp-4": {"fingerprint": "bnexp-4", "sourceIssueID": "\(UUID().uuidString)", "destination": "\(ExportDestination.github.rawValue)",
          "targetIdentity": "acme/app", "state": "pending", "updatedAt": 0}}
        """.utf8).write(to: storageURL)

        let receipts = try await ExportReceiptStore(storageURL: storageURL).allReceipts()

        XCTAssertEqual(receipts.map(\.outcome), [.uncertain])
    }

    func testDeletingTheFileAlsoForgetsTheHistoryInMemory() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storageURL = dir.appendingPathComponent("export-receipts.json")
        let store = ExportReceiptStore(storageURL: storageURL)
        try await store.markPending(fingerprint: "old", sourceIssueID: UUID(), destination: .github, targetIdentity: "acme/app")

        // What Delete Local Data does while the app keeps running.
        try FileManager.default.removeItem(at: storageURL)

        let afterDeletion = try await store.allReceipts()
        XCTAssertEqual(afterDeletion, [])
        try await store.markPending(fingerprint: "new", sourceIssueID: UUID(), destination: .github, targetIdentity: "acme/app")
        let saved = try await ExportReceiptStore(storageURL: storageURL).allReceipts()
        XCTAssertEqual(saved.map(\.fingerprint), ["new"])
    }

    func testExportsToBothTrackersKeepEachOthersReceiptsAcrossARestart() async throws {
        let dir = makeTempDir()
        let trackerSession = makeMockURLSession()
        defer {
            MockURLProtocol.requestHandler = nil
            trackerSession.invalidateAndCancel()
            try? FileManager.default.removeItem(at: dir)
        }
        let trackers = answerWithNewTrackerIssues()
        let storageURL = dir.appendingPathComponent("export-receipts.json")
        let issues = [makeExportIssue("First"), makeExportIssue("Second")]
        let session = makeExportSession(issues: issues)
        let service = ExportService(receiptStorageURL: storageURL, trackerSession: trackerSession)

        _ = try await service.exportToGitHub(issues: [issues[0]], session: session, configuration: gitHubConfiguration)
        let sentToJira = try await service.exportToJira(issues: [issues[0]], session: session, configuration: jiraConfiguration)
        _ = try await service.exportToGitHub(issues: [issues[1]], session: session, configuration: gitHubConfiguration)

        let saved = try await ExportReceiptStore(storageURL: storageURL).allReceipts()
        XCTAssertEqual(saved.filter { $0.destination == .github }.count, 2)
        XCTAssertEqual(saved.filter { $0.destination == .jira }.map(\.sourceIssueID), [issues[0].id])

        let reopened = ExportService(receiptStorageURL: storageURL, trackerSession: trackerSession)
        let sentAgain = try await reopened.exportToJira(issues: [issues[0]], session: session, configuration: jiraConfiguration)

        XCTAssertEqual(sentAgain.map(\.remoteIdentifier), sentToJira.map(\.remoteIdentifier))
        XCTAssertEqual(trackers.createCount(.jira), 1, "Sending the issue again must not create a second one.")
    }

    func testSavedReceiptsAreFoundUnderEveryIdentityOfTheSameTarget() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ExportReceiptStore(storageURL: dir.appendingPathComponent("export-receipts.json"))
        let issueID = UUID()
        func jira(projectID: String?, key: String = "FM", typeID: String) -> TrackerExportTarget {
            JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!, email: "you@example.com", apiToken: "fixture-jira-token",
                projectID: projectID, projectKey: key, issueTypeID: typeID, issueTypeName: "Task"
            ).exportTarget
        }
        func save(_ fingerprint: String, _ target: TrackerExportTarget) async throws {
            try await store.markPending(
                fingerprint: fingerprint, sourceIssueID: issueID, destination: target.destination,
                targetIdentity: target.identity, targetName: target.name
            )
        }
        func found(_ target: TrackerExportTarget) async throws -> [String] {
            try await store.savedReceipts(for: issueID, target: target).map(\.fingerprint)
        }

        try await save("by-name", jira(projectID: nil, typeID: ""))
        let afterIDsBecameKnown = try await found(jira(projectID: "10000", typeID: "10001"))
        XCTAssertEqual(afterIDsBecameKnown, ["by-name"])
        let inAnotherProject = try await found(jira(projectID: "20000", key: "OPS", typeID: "10001"))
        XCTAssertEqual(inAnotherProject, [])

        try await save("by-id", jira(projectID: "20000", key: "OPS", typeID: "10001"))
        let afterIDsWereCleared = try await found(jira(projectID: nil, key: "OPS", typeID: ""))
        XCTAssertEqual(afterIDsWereCleared, ["by-id"])
        let withAnotherID = try await found(jira(projectID: "30000", key: "OPS", typeID: "10001"))
        XCTAssertEqual(withAnotherID, [], "Another project can have taken over the key.")

        try await store.markRefused(for: "by-id")
        try await save("open", jira(projectID: nil, key: "OPS", typeID: ""))
        let mostUsefulFirst = try await found(jira(projectID: "20000", key: "OPS", typeID: "10001"))
        XCTAssertEqual(mostUsefulFirst, ["open", "by-id"])
    }

    func testAConfirmedReceiptWithoutATargetNameIsFoundByWhereItsIssueIs() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ExportReceiptStore(storageURL: dir.appendingPathComponent("export-receipts.json"))
        let issueID = UUID()
        // As version 1.2.1 saved them, under the trackers' own IDs.
        try await store.markSucceeded(
            fingerprint: "github", sourceIssueID: issueID, destination: .github, targetIdentity: "R_kgDOFixture",
            remoteIdentifier: "#5", remoteURL: URL(string: "https://github.com/Acme/app/issues/5")
        )
        try await store.markSucceeded(
            fingerprint: "jira", sourceIssueID: issueID, destination: .jira, targetIdentity: "10000::10001",
            remoteIdentifier: "FM-5", remoteURL: URL(string: "https://acme.atlassian.net/browse/FM-5")
        )
        func found(_ target: TrackerExportTarget) async throws -> [String] {
            try await store.savedReceipts(for: issueID, target: target).map(\.fingerprint)
        }

        let inGitHub = try await found(gitHubConfiguration.exportTarget)
        XCTAssertEqual(inGitHub, ["github"])
        let inJira = try await found(jiraConfiguration.exportTarget)
        XCTAssertEqual(inJira, ["jira"])
        let inAnotherRepository = try await found(
            GitHubExportConfiguration(token: "fixture-github-token", owner: "acme", repository: "app-2", labels: []).exportTarget
        )
        XCTAssertEqual(inAnotherRepository, [])
    }

    func testAnIssueSentToOneJiraServerIsNotTakenAsSentToAnother() async throws {
        let trackerSession = makeMockURLSession()
        let dir = makeTempDir()
        defer {
            MockURLProtocol.requestHandler = nil
            trackerSession.invalidateAndCancel()
            try? FileManager.default.removeItem(at: dir)
        }
        let service = ExportService(
            receiptStorageURL: dir.appendingPathComponent("export-receipts.json"), trackerSession: trackerSession
        )
        let session = makeExportSession(issues: [makeExportIssue("Sent to all")])
        let jira = FakeJiraServers()

        // Changing the address in Settings keeps the saved IDs, so nothing else differs.
        let addresses = ["https://old.example.com", "https://new.example.com", "https://new.example.com:8443"]
        for address in addresses {
            let link = try await sendToJira(session, address: address, with: service)
            XCTAssertEqual(link, "\(address)/browse/FM-1")
        }
        XCTAssertEqual(jira.createCounts, ["old.example.com": 1, "new.example.com": 1, "new.example.com:8443": 1])

        let searchesBefore = jira.searchCount
        for address in addresses {
            for withIDs in [true, false] {
                let link = try await sendToJira(session, address: address, withIDs: withIDs, with: service)
                XCTAssertEqual(link, "\(address)/browse/FM-1")
            }
        }
        let withDefaultPort = try await sendToJira(session, address: "https://old.example.com:443/", with: service)
        XCTAssertEqual(withDefaultPort, "https://old.example.com/browse/FM-1")
        XCTAssertEqual(jira.searchCount, searchesBefore, "A confirmed issue on this server needs no lookup.")
        XCTAssertEqual(jira.createCounts.values.reduce(0, +), 3, "Each server gets the issue once.")
        let links = try await service.exportHistory().compactMap(\.remoteURL?.host)
        XCTAssertEqual(links.sorted(), ["new.example.com", "new.example.com", "old.example.com"])
    }

    func testAnUnclearExportToOneJiraServerIsKeptWhenAnotherServerGetsTheIssue() async throws {
        let trackerSession = makeMockURLSession()
        let dir = makeTempDir()
        defer {
            MockURLProtocol.requestHandler = nil
            trackerSession.invalidateAndCancel()
            try? FileManager.default.removeItem(at: dir)
        }
        let service = ExportService(
            receiptStorageURL: dir.appendingPathComponent("export-receipts.json"), trackerSession: trackerSession
        )
        let session = makeExportSession(issues: [makeExportIssue("Unclear on one")])
        let jira = FakeJiraServers()
        jira.setSilentServer("old.example.com")
        do {
            _ = try await sendToJira(session, address: "https://old.example.com", with: service)
            XCTFail("The export has to fail.")
        } catch is AppError {}

        for _ in 1...2 {
            let link = try await sendToJira(session, address: "https://new.example.com", with: service)
            XCTAssertEqual(link, "https://new.example.com/browse/FM-1")
            let outcomes = try await service.exportHistory().map(\.outcome)
            XCTAssertEqual(outcomes.count, 2)
            XCTAssertTrue(outcomes.contains(.uncertain), "The old server can still have the issue.")
        }

        jira.setSilentServer(nil)
        let onTheFirstServer = try await sendToJira(session, address: "https://old.example.com", with: service)
        XCTAssertEqual(onTheFirstServer, "https://old.example.com/browse/FM-1")
        XCTAssertEqual(jira.createCounts, ["old.example.com": 1, "new.example.com": 1])
        let links = try await service.exportHistory().compactMap(\.remoteURL?.host)
        XCTAssertEqual(links.sorted(), ["new.example.com", "old.example.com"])
    }

    /// The link of the session's first issue after sending it.
    private func sendToJira(
        _ session: TranscriptSession, address: String, withIDs: Bool = true, with service: ExportService
    ) async throws -> String? {
        let results = try await service.exportToJira(
            issues: session.issueExtraction?.issues ?? [], session: session,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: address)!, email: "you@example.com", apiToken: "fixture-jira-token",
                projectID: withIDs ? "10000" : nil, projectKey: "FM", issueTypeID: withIDs ? "10001" : "", issueTypeName: "Task"
            )
        )
        return results.first?.remoteURL?.absoluteString
    }

    func testAnIssueIsFoundAgainAfterItsJiraServerGotANewAddress() async throws {
        let dir = makeTempDir()
        let trackerSession = makeMockURLSession()
        defer {
            MockURLProtocol.requestHandler = nil
            trackerSession.invalidateAndCancel()
            try? FileManager.default.removeItem(at: dir)
        }
        let issue = makeExportIssue("Sent before")
        let session = makeExportSession(issues: [issue])
        let storageURL = dir.appendingPathComponent("export-receipts.json")
        let store = ExportReceiptStore(storageURL: storageURL)
        try await store.markSucceeded(
            fingerprint: "bnexp-before", sourceIssueID: issue.id, destination: .jira,
            targetIdentity: jiraConfiguration.targetIdentity, remoteIdentifier: "FM-77",
            remoteURL: URL(string: "https://former-name.atlassian.net/browse/FM-77")
        )
        let tracker = FakeTracker(existingFingerprint: "bnexp-before")
        let service = ExportService(receiptStorageURL: storageURL, trackerSession: trackerSession)

        let results = try await service.exportToJira(issues: [issue], session: session, configuration: jiraConfiguration)

        XCTAssertEqual(results.first?.remoteURL?.absoluteString, "https://acme.atlassian.net/browse/FM-77")
        XCTAssertEqual(tracker.createdCount, 0)
        let links = try await service.exportHistory().map(\.remoteURL?.host)
        XCTAssertEqual(links, ["acme.atlassian.net"], "The saved link has to follow the server.")
    }

    func testEveryOpenExportOfAnIssueIsLookedForBeforeItIsCreated() async throws {
        let dir = makeTempDir()
        let trackerSession = makeMockURLSession()
        defer {
            MockURLProtocol.requestHandler = nil
            trackerSession.invalidateAndCancel()
            try? FileManager.default.removeItem(at: dir)
        }
        let issues = [makeExportIssue("Already there"), makeExportIssue("Not there")]
        let session = makeExportSession(issues: issues)
        let gitHub = GitHubExportConfiguration(
            token: "fixture-github-token", repositoryID: "R_kgDOFixture", owner: "acme", repository: "app", labels: []
        )
        let jira = JiraExportConfiguration(
            baseURL: jiraConfiguration.baseURL, email: "you@example.com", apiToken: "fixture-jira-token",
            projectID: "10000", projectKey: "FM", issueTypeID: "10001", issueTypeName: "Task"
        )
        for (name, newer, older) in [
            ("github", gitHub.exportTarget, gitHubConfiguration.exportTarget), ("jira", jira.exportTarget, jiraConfiguration.exportTarget)
        ] {
            // Only the older of two unclear exports reached the tracker.
            let storageURL = dir.appendingPathComponent("\(name).json")
            let store = ExportReceiptStore(storageURL: storageURL)
            for issue in issues {
                for (age, target) in [("older", older), ("newer", newer)] {
                    try await store.markPending(
                        fingerprint: "\(age)-\(issue.title)", sourceIssueID: issue.id, destination: target.destination,
                        targetIdentity: target.identity, targetName: target.name
                    )
                }
            }
            let tracker = FakeTracker(existingFingerprint: "older-Already")
            let service = ExportService(receiptStorageURL: storageURL, trackerSession: trackerSession)

            let results = try await name == "github"
                ? service.exportToGitHub(issues: issues, session: session, configuration: gitHub)
                : service.exportToJira(issues: issues, session: session, configuration: jira)

            XCTAssertEqual(results.map(\.remoteIdentifier), name == "github" ? ["#77", "#88"] : ["FM-77", "FM-88"])
            XCTAssertEqual(tracker.createdCount, 1, "The issue that is already there must not be created again.")
            let receipts = try await service.exportHistory()
            XCTAssertEqual(receipts.map(\.outcome), Array(repeating: .confirmed, count: 4))
            for issue in issues {
                XCTAssertEqual(ReviewWorkspace.exportStatuses(for: issue.id, in: receipts).count, 1, "One tracker issue is shown once.")
            }
        }
    }

    func testAnAttemptThatCouldNotBeSavedIsNotInTheHistoryButASuccessIs() async throws {
        let dir = makeTempDir()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let store = ExportReceiptStore(storageURL: dir.appendingPathComponent("export-receipts.json"))
        try await store.markPending(fingerprint: "bnexp-1", sourceIssueID: UUID(), destination: .github, targetIdentity: "acme/app")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)

        do {
            try await store.markPending(fingerprint: "bnexp-2", sourceIssueID: UUID(), destination: .github, targetIdentity: "acme/app")
            XCTFail("The save has to fail for this test.")
        } catch {}
        do {
            try await store.markRefused(for: "bnexp-1")
            XCTFail("The save has to fail for this test.")
        } catch {}
        let unsaved = try await store.allReceipts()
        XCTAssertEqual(unsaved.map(\.fingerprint), ["bnexp-1"])
        XCTAssertEqual(unsaved.map(\.outcome), [.uncertain])

        do {
            try await store.markSucceeded(
                fingerprint: "bnexp-1", sourceIssueID: UUID(), destination: .github, targetIdentity: "acme/app",
                remoteIdentifier: "#1", remoteURL: nil
            )
            XCTFail("The save has to fail for this test.")
        } catch {}
        let created = try await store.receipt(for: "bnexp-1")
        XCTAssertEqual(created?.outcome, .confirmed, "Forgetting it would create the issue a second time.")
    }

    private let gitHubConfiguration = GitHubExportConfiguration(
        token: "fixture-github-token", owner: "acme", repository: "app", labels: []
    )
    private let jiraConfiguration = JiraExportConfiguration(
        baseURL: URL(string: "https://acme.atlassian.net")!, email: "you@example.com", apiToken: "fixture-jira-token",
        projectKey: "FM", issueType: "Task"
    )

    private func makeExportIssue(_ title: String) -> ExtractedIssue {
        ExtractedIssue(title: title, category: .bug, summary: "Summary", evidenceExcerpt: "Evidence", timestamp: nil)
    }

    private func makeExportSession(issues: [ExtractedIssue]) -> TranscriptSession {
        TranscriptSession(
            createdAt: Date(), transcript: "Transcript", duration: 6, model: "whisper-1", languageHint: nil, prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: issues)
        )
    }

    /// Accepts every create with a new number, and finds nothing in a search.
    private func answerWithNewTrackerIssues() -> TrackerCreates {
        let creates = TrackerCreates()
        MockURLProtocol.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            let destination: ExportDestination = url.host == "api.github.com" ? .github : .jira
            let body: String
            if url.path.contains("/search/") {
                body = #"{"items":[],"issues":[]}"#
            } else {
                let number = creates.add(destination)
                body = #"{"id":"1","number":\#(number),"html_url":"https://github.com/acme/app/issues/\#(number)","key":"FM-\#(number)"}"#
            }
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        return creates
    }
}

private final class TrackerCreates: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [ExportDestination: Int] = [:]

    func add(_ destination: ExportDestination) -> Int {
        lock.withLock {
            counts[destination, default: 0] += 1
            return counts[destination, default: 0]
        }
    }

    func createCount(_ destination: ExportDestination) -> Int {
        lock.withLock { counts[destination, default: 0] }
    }
}
