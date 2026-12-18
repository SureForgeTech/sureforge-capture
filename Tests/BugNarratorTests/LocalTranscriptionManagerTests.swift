import AppKit
import CryptoKit
import Darwin
import Security
import XCTest
@testable import BugNarrator

final class LocalTranscriptionManagerTests: XCTestCase {
    func testManagedHelperRequirementCanAuthenticateRunningCode() {
        var requirement: SecRequirement?
        let expression = LocalTranscriptionManager.publisherRequirement + " and identifier \"bugnarrator-transcription\""
        XCTAssertEqual(SecRequirementCreateWithString(expression as CFString, [], &requirement), errSecSuccess)
        XCTAssertNotNil(requirement)
    }

    func testUpgradeRetiresOldManagedHelperAndPreservesModelsAndToken() throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        let files = FileManager.default
        try files.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        let binary = fixture.destination.appendingPathComponent("bugnarrator-transcription")
        try files.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: binary)
        try signExecutableFixture(binary)
        let models = fixture.destination.appendingPathComponent("Models")
        try files.createDirectory(at: models, withIntermediateDirectories: true)
        let sentinel = models.appendingPathComponent("fixture-model")
        try Data("model fixture".utf8).write(to: sentinel)
        let token = fixture.destination.appendingPathComponent(LocalServerTokenStore.tokenFileName)
        try Data("fixture-token".utf8).write(to: token)
        let old = Process()
        old.executableURL = binary
        old.arguments = ["60"]
        try old.run()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(old.isRunning, "Legacy stand-in must be alive before the upgrade")
        defer { if old.isRunning { old.terminate(); old.waitUntilExit() } }
        let receipt = fixture.destination.appendingPathComponent(LocalTranscriptionManager.protocolReceipt)
        try Data("1\n".utf8).write(to: receipt)
        XCTAssertTrue(LocalTranscriptionManager.requiresUpgrade(fixture.destination))
        try fixture.install { path in
            try LocalTranscriptionManager.retireVerifiedProcesses(path, authenticate: { $0 == old.processIdentifier })
        }
        old.waitUntilExit()
        XCTAssertFalse(old.isRunning)
        XCTAssertEqual(old.terminationReason, .uncaughtSignal)
        XCTAssertEqual(old.terminationStatus, SIGTERM, "Upgrade must retire the old helper, not wait for its natural exit")
        XCTAssertEqual(try String(contentsOf: binary, encoding: .utf8), "verified server")
        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "model fixture")
        XCTAssertEqual(try String(contentsOf: token, encoding: .utf8), "fixture-token")
        XCTAssertEqual(try String(contentsOf: fixture.destination.appendingPathComponent(LocalTranscriptionManager.protocolReceipt), encoding: .utf8), "2\n")
    }

    func testUpgradeThatCannotRetireHelperPreservesInstallationAndExplainsRecovery() throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        let files = FileManager.default
        try files.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        let binary = fixture.destination.appendingPathComponent("bugnarrator-transcription")
        try files.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: binary)
        try signExecutableFixture(binary)
        let originalBinary = try Data(contentsOf: binary)
        let models = fixture.destination.appendingPathComponent("Models")
        try files.createDirectory(at: models, withIntermediateDirectories: true)
        let model = models.appendingPathComponent("fixture-model")
        try Data("model fixture".utf8).write(to: model)
        let token = fixture.destination.appendingPathComponent(LocalServerTokenStore.tokenFileName)
        try Data("fixture-token".utf8).write(to: token)
        let receipt = fixture.destination.appendingPathComponent(LocalTranscriptionManager.protocolReceipt)
        try Data("0\n".utf8).write(to: receipt)

        // Ignored signals survive exec, so the native managed-path fixture
        // stays alive through SIGTERM without relying on Python startup.
        let old = Process()
        old.executableURL = URL(fileURLWithPath: "/bin/sh")
        old.arguments = ["-c", "trap '' TERM; exec \"$1\" 60", "fixture", binary.path]
        try old.run()
        defer {
            if old.isRunning { _ = kill(old.processIdentifier, SIGKILL) }
            old.waitUntilExit()
        }
        let expectedPath = binary.resolvingSymlinksInPath().standardizedFileURL.path
        func fixtureIsReady() -> Bool {
            var path = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(old.processIdentifier, &path, UInt32(path.count)) > 0 else { return false }
            let reported = String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return URL(fileURLWithPath: reported).resolvingSymlinksInPath().standardizedFileURL.path == expectedPath
        }
        let deadline = Date().addingTimeInterval(5)
        while !fixtureIsReady(), old.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertTrue(fixtureIsReady(), "The shell must exec the native helper before retirement")
        guard fixtureIsReady() else { return }
        let oldPID = old.processIdentifier
        XCTAssertThrowsError(try fixture.install { path in
            try LocalTranscriptionManager.retireVerifiedProcesses(path, authenticate: { $0 == oldPID })
        }) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("Activity Monitor"))
            XCTAssertTrue(message.contains("bugnarrator-transcription"))
            XCTAssertTrue(message.contains("Force Quit"))
            XCTAssertTrue(message.contains("retry local setup"))
        }
        XCTAssertTrue(old.isRunning, "Automatic retirement must not escalate to SIGKILL")
        XCTAssertEqual(try Data(contentsOf: binary), originalBinary)
        XCTAssertEqual(try String(contentsOf: model, encoding: .utf8), "model fixture")
        XCTAssertEqual(try String(contentsOf: token, encoding: .utf8), "fixture-token")
        XCTAssertEqual(try String(contentsOf: receipt, encoding: .utf8), "0\n")
        XCTAssertFalse(try files.contentsOfDirectory(atPath: fixture.destination.path).contains { $0.hasPrefix(".install-") })
    }

    func testUpgradeDoesNotStopAnUnverifiedProcessAtManagedPath() throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        let binary = fixture.destination.appendingPathComponent("bugnarrator-transcription")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: binary)
        try signExecutableFixture(binary)
        let other = Process()
        other.executableURL = binary
        other.arguments = ["60"]
        try other.run()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(other.isRunning)
        defer { other.terminate(); other.waitUntilExit() }
        try LocalTranscriptionManager.retireVerifiedProcesses(binary, orphanedOnly: true) { _ in
            XCTFail("Startup must leave helpers still owned by another process alone")
            return true
        }
        XCTAssertThrowsError(try fixture.install { path in
            try LocalTranscriptionManager.retireVerifiedProcesses(path, authenticate: { _ in false })
        }) { error in
            XCTAssertTrue(error.localizedDescription.contains("Could not verify the previous local helper"))
        }
        XCTAssertTrue(other.isRunning)
        XCTAssertTrue(LocalTranscriptionManager.requiresUpgrade(fixture.destination))
    }

    func testStartupRetiresVerifiedOrphanAtManagedPath() throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        let binary = fixture.destination.appendingPathComponent("bugnarrator-transcription")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: binary)
        try signExecutableFixture(binary)

        let launcher = Process()
        let pidFile = fixture.destination.appendingPathComponent("orphan-pid")
        let startupInput = fixture.destination.appendingPathComponent("startup-input")
        try Data("ready\n".utf8).write(to: startupInput)
        launcher.executableURL = LocalServerLaunchCommand.shell
        // Exit the launching controller while the real lifecycle shell waits
        // for its managed process, just like an abruptly terminated Capture.
        launcher.arguments = [
            "-c", #"input="$1"; output="$2"; shift 2; /bin/sh "$@" <"$input" >"$output" 2>/dev/null &"#,
            "fixture", startupInput.path, pidFile.path,
        ] + LocalServerLaunchCommand.arguments(executable: binary.path, arguments: ["60"])
        try launcher.run()
        launcher.waitUntilExit()
        XCTAssertEqual(launcher.terminationStatus, 0)
        func reportedPID() -> pid_t? {
            guard let text = try? String(contentsOf: pidFile, encoding: .utf8) else { return nil }
            return pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let deadline = Date().addingTimeInterval(5)
        while reportedPID() == nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        let child = try XCTUnwrap(reportedPID())
        defer {
            // Retire a surviving fixture even if the orphan filter fails.
            try? LocalTranscriptionManager.retireVerifiedProcesses(binary, authenticate: { $0 == child })
        }
        var info = proc_bsdinfo()
        var parent = proc_bsdinfo()
        var runningAtManagedPath = false
        repeat {
            _ = proc_pidinfo(child, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout.size(ofValue: info)))
            if info.pbi_ppid > 1,
               proc_pidinfo(pid_t(info.pbi_ppid), PROC_PIDTBSDINFO, 0, &parent, Int32(MemoryLayout.size(ofValue: parent))) > 0,
               parent.pbi_ppid == 1 {
                var path = [CChar](repeating: 0, count: 4096)
                if proc_pidpath(child, &path, UInt32(path.count)) > 0 {
                    let pathBytes = path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                    runningAtManagedPath = String(decoding: pathBytes, as: UTF8.self).hasSuffix("/bugnarrator-transcription")
                    if runningAtManagedPath { break }
                }
            }
            Thread.sleep(forTimeInterval: 0.01)
        } while Date() < deadline
        XCTAssertTrue(runningAtManagedPath)
        XCTAssertEqual(parent.pbi_ppid, 1)
        XCTAssertNotEqual(info.pbi_ppid, 1)

        var checked = false
        try LocalTranscriptionManager.retireVerifiedProcesses(binary, orphanedOnly: true) { pid in
            checked = pid == child
            return checked
        }
        XCTAssertTrue(checked, "The orphan must pass running-process verification before retirement")
    }

    private func signExecutableFixture(_ url: URL) throws {
        // Re-sign the copied platform binary so macOS does not kill the fixture
        // for retaining Apple's platform signature at a different path.
        let signer = Process()
        signer.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        signer.arguments = ["--force", "--sign", "-", url.path]
        signer.standardOutput = FileHandle.nullDevice
        signer.standardError = FileHandle.nullDevice
        try signer.run()
        signer.waitUntilExit()
        XCTAssertEqual(signer.terminationStatus, 0)
    }

    @MainActor
    func testStartupWaitingForInstallationLaunchesCompatibleHelperOnce() async throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        MockURLProtocol.requestHandler = { request in
            let data: Data
            if request.url!.host == "api.github.com" {
                data = try JSONSerialization.data(withJSONObject: [["tag_name": "v1.2.1", "draft": false, "prerelease": false, "assets": [
                    ["name": LocalTranscriptionManager.assetName, "size": 5, "browser_download_url": "https://github.com/ABD-Enterprises/bug-narrator/releases/download/v1.2.1/image"],
                    ["name": LocalTranscriptionManager.assetName + ".sha256", "size": 64, "browser_download_url": "https://github.com/ABD-Enterprises/bug-narrator/releases/download/v1.2.1/checksum"]
                ]]])
            } else { data = Data("image".utf8) }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        let gate = ShutdownTestGate()
        let entered = expectation(description: "Installer is busy")
        let launched = expectation(description: "Helper launches after installation")
        var launches = 0
        let process = FakeLocalServerProcess()
        var dependencies = LocalTranscriptionManager.Dependencies.live
        dependencies.install = { _, _, _, destination in
            entered.fulfill()
            await gate.wait()
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try Data("server fixture".utf8).write(to: destination.appendingPathComponent("bugnarrator-transcription"))
        }
        dependencies.verify = { _ in }
        dependencies.launch = { _, _, _, _ in
            launches += 1
            launched.fulfill()
            return process
        }
        let manager = LocalTranscriptionManager(directory: fixture.destination, session: makeMockURLSession(), dependencies: dependencies)
        try XCTSkipUnless(manager.supported, "Server packages require Apple Silicon")
        await manager.discover()
        manager.installAndStart()
        await fulfillment(of: [entered], timeout: 3)
        manager.ensureInstalledAndStarted()
        await gate.release()
        await fulfillment(of: [launched], timeout: 3)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(manager.running)
        XCTAssertEqual(launches, 1)
        process.completeExit()
        await manager.shutdown()
    }

    @MainActor
    func testPendingQuitBlocksActualRecordingStartAndReleasesOnRejection() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let gate = ShutdownTestGate()
        var allowed = true
        let replied = expectation(description: "Rejected quit releases admission")
        let coordinator = AppTerminationCoordinator(
            shouldTerminate: { allowed ? harness.appState.applicationShouldTerminate() : .terminateCancel },
            shutdown: { await gate.wait() },
            setTerminationPending: { harness.appState.setTerminationPending($0) }
        )
        XCTAssertEqual(coordinator.request { result in
            XCTAssertFalse(result)
            replied.fulfill()
        }, .terminateLater)
        // This attempt occurs before the cleanup Task even gets a turn.
        await harness.appState.startSession()
        XCTAssertEqual(harness.audioRecorder.startCallCount, 0)
        XCTAssertTrue(harness.appState.localServerControlsDisabled)
        allowed = false
        await gate.release()
        await fulfillment(of: [replied], timeout: 2)
        XCTAssertFalse(harness.appState.localServerControlsDisabled)
        await harness.appState.startSession()
        XCTAssertEqual(harness.audioRecorder.startCallCount, 1)
    }

    @MainActor
    func testRecordingStartupAndTranscriptionGuardServerActionsAndQuit() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: fixture.destination.appendingPathComponent("bugnarrator-transcription"))
        let process = FakeLocalServerProcess()
        var dependencies = LocalTranscriptionManager.Dependencies.live
        dependencies.verify = { _ in }
        dependencies.launch = { _, _, _, onExit in process.onExit = onExit; return process }
        let manager = LocalTranscriptionManager(directory: fixture.destination, dependencies: dependencies)
        manager.start()
        await waitUntil { manager.running }
        XCTAssertTrue(manager.running)
        harness.audioRecorder.suspendStart = true
        let start = Task { await harness.appState.startSession() }
        await waitUntil { harness.audioRecorder.startCallCount == 1 }
        XCTAssertNil(harness.appState.activeRecordingSession)
        XCTAssertEqual(harness.appState.status.phase, .idle)
        XCTAssertEqual(harness.appState.applicationShouldTerminate(), .terminateCancel)
        harness.appState.stopLocalServer(manager)
        XCTAssertFalse(process.terminated)
        // Remove is guarded even if a process exits naturally during startup.
        process.onExit?(0, "")
        harness.appState.removeLocalServer(manager)
        XCTAssertTrue(manager.installed)
        harness.audioRecorder.resumeStart()
        await start.value
        XCTAssertEqual(harness.appState.applicationShouldTerminate(), .terminateCancel)
        harness.appState.presentationState.setStatus(.transcribing(), error: nil)
        XCTAssertTrue(harness.appState.localServerControlsDisabled)
        XCTAssertEqual(harness.appState.applicationShouldTerminate(), .terminateCancel)
        harness.appState.removeLocalServer(manager)
        XCTAssertTrue(manager.installed)
        harness.appState.presentationState.setStatus(.idle(), error: nil)
        harness.appState.removeLocalServer(manager)
        XCTAssertFalse(manager.installed)
    }

    @MainActor
    func testRetryRemainsProtectedAfterScreenshotChangesPresentationStatus() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI
        harness.audioRecorder.stopResults = [.success(try harness.makeRecordedAudio(fileName: "retry-admission"))]
        await harness.appState.startSession()
        harness.settingsStore.removeAPIKey()
        await harness.appState.stopSession()
        let session = try XCTUnwrap(harness.transcriptStore.sessions.first)
        harness.settingsStore.apiKey = "restored-key"
        await harness.transcriptionClient.enqueue(.success(TranscriptionResult(text: "Recovered transcript", segments: [])))
        await harness.transcriptionClient.holdTranscription()
        let retry = Task { await harness.appState.retryPendingTranscription(for: session.id) }
        await waitUntil { harness.appState.retryingSessionID != nil }
        await harness.appState.captureScreenshot()
        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertTrue(harness.appState.localServerControlsDisabled)
        XCTAssertEqual(harness.appState.applicationShouldTerminate(), .terminateCancel)
        await harness.appState.startSession()
        XCTAssertEqual(harness.audioRecorder.startCallCount, 1)
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: fixture.destination.appendingPathComponent("bugnarrator-transcription"))
        let process = FakeLocalServerProcess()
        var dependencies = LocalTranscriptionManager.Dependencies.live
        dependencies.verify = { _ in }
        dependencies.launch = { _, _, _, onExit in process.onExit = onExit; return process }
        let manager = LocalTranscriptionManager(directory: fixture.destination, dependencies: dependencies)
        manager.start()
        await waitUntil { manager.running }
        harness.appState.stopLocalServer(manager)
        XCTAssertFalse(process.terminated)
        process.onExit?(0, "")
        harness.appState.removeLocalServer(manager)
        XCTAssertTrue(manager.installed)
        await harness.transcriptionClient.resumeTranscription()
        await retry.value
        XCTAssertFalse(harness.appState.localServerControlsDisabled)
    }

    @MainActor
    func testTerminationVetoDoesNotStartCleanup() {
        let coordinator = AppTerminationCoordinator(shouldTerminate: { .terminateCancel }, shutdown: {
            XCTFail("Recording/transcription veto must precede cleanup")
        })
        XCTAssertEqual(coordinator.request { _ in XCTFail("No deferred reply on veto") }, .terminateCancel)
    }

    @MainActor
    func testAllowedQuitRepliesOnlyAfterCleanup() async {
        let gate = ShutdownTestGate()
        var replyCount = 0
        let replied = expectation(description: "Allowed deferred termination")
        let coordinator = AppTerminationCoordinator(shouldTerminate: { .terminateNow }, shutdown: { await gate.wait() })
        XCTAssertEqual(coordinator.request { allowed in
            XCTAssertTrue(allowed)
            replyCount += 1
            replied.fulfill()
        }, .terminateLater)
        await Task.yield()
        XCTAssertEqual(replyCount, 0)
        await gate.release()
        await fulfillment(of: [replied], timeout: 2)
        XCTAssertEqual(replyCount, 1)
    }

    @MainActor
    func testDuplicateQuitWaitsForCleanupAndRechecksVeto() async {
        let gate = ShutdownTestGate()
        var allowed = true
        var cleanups = 0
        let replied = expectation(description: "One deferred termination reply")
        replied.assertForOverFulfill = true
        let coordinator = AppTerminationCoordinator(shouldTerminate: { allowed ? .terminateNow : .terminateCancel }, shutdown: {
            cleanups += 1
            await gate.wait()
        })
        XCTAssertEqual(coordinator.request { result in
            XCTAssertFalse(result, "Late recording/transcription must veto termination")
            replied.fulfill()
        }, .terminateLater)
        XCTAssertEqual(coordinator.request { _ in XCTFail("Duplicate quit must not reply twice") }, .terminateLater)
        allowed = false
        await gate.release()
        await fulfillment(of: [replied], timeout: 2)
        XCTAssertEqual(cleanups, 1)
    }

    @MainActor
    func testUpdateRefreshesCachedReleaseBeforeDownloadingHelper() async throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove(); MockURLProtocol.requestHandler = nil }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        try Data("old helper".utf8).write(to: fixture.destination.appendingPathComponent("bugnarrator-transcription"))

        let assetName = LocalTranscriptionManager.assetName
        let template = "https://github.com/SureForgeTech/sureforge-capture/releases/download/"
        let manifest = fixture.manifest
        @Sendable func reply(for request: URLRequest, tag: String) throws -> (HTTPURLResponse, Data) {
            let url = try XCTUnwrap(request.url)
            let data: Data
            if url.host == "api.github.com" {
                data = try JSONSerialization.data(withJSONObject: [["tag_name": tag, "draft": false, "prerelease": false, "assets": [
                    ["name": assetName, "size": 5, "browser_download_url": template + tag + "/image"],
                    ["name": assetName + ".sha256", "size": 64, "browser_download_url": template + tag + "/checksum"]
                ]]])
            } else {
                XCTAssertTrue(url.path.contains("/" + tag + "/"))
                data = url.path.hasSuffix("checksum") ? manifest : Data("image".utf8)
            }
            return (try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)), data)
        }

        MockURLProtocol.requestHandler = { try reply(for: $0, tag: "v1.2.1") }
        let installed = expectation(description: "Selected release reaches the installer")
        let gate = ShutdownTestGate()
        let launched = expectation(description: "Only the updated helper launches")
        var launches = 0
        var dependencies = LocalTranscriptionManager.Dependencies.live
        dependencies.install = { _, _, _, _ in
            installed.fulfill()
            await gate.wait()
        }
        dependencies.verify = { _ in }
        let process = FakeLocalServerProcess()
        dependencies.launch = { _, _, _, _ in
            launches += 1
            launched.fulfill()
            return process
        }
        let manager = LocalTranscriptionManager(directory: fixture.destination, session: makeMockURLSession(), dependencies: dependencies)
        try XCTSkipUnless(manager.supported, "Server packages require Apple Silicon")

        await manager.discover()
        XCTAssertTrue(manager.package?.image.browser_download_url.path.contains("/v1.2.1/") == true)
        MockURLProtocol.requestHandler = { try reply(for: $0, tag: "v1.2.2") }

        await manager.updateLocalHelper()

        XCTAssertTrue(manager.package?.image.browser_download_url.path.contains("/v1.2.2/") == true)
        await fulfillment(of: [installed], timeout: 3)
        manager.start()
        await waitUntil { manager.running }
        XCTAssertFalse(manager.running, "The old helper cannot launch during replacement")
        await gate.release()
        await fulfillment(of: [launched], timeout: 3)
        XCTAssertEqual(launches, 1)
        process.completeExit()
        await manager.shutdown()
    }

    @MainActor
    func testShutdownWaitsForCanceledInstallerCleanup() async throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove(); MockURLProtocol.requestHandler = nil }
        let assetName = LocalTranscriptionManager.assetName
        let manifest = fixture.manifest
        MockURLProtocol.requestHandler = { @Sendable request in
            let data: Data
            if request.url!.path.contains("releases/download") {
                data = request.url!.path.hasSuffix("checksum") ? manifest : Data("image".utf8)
            } else {
                data = try JSONSerialization.data(withJSONObject: [["tag_name": "v1.2.1", "draft": false, "prerelease": false, "assets": [
                    ["name": assetName, "size": 5, "browser_download_url": "https://github.com/ABD-Enterprises/bug-narrator/releases/download/v1/image"],
                    ["name": assetName + ".sha256", "size": 64, "browser_download_url": "https://github.com/ABD-Enterprises/bug-narrator/releases/download/v1/checksum"]
                ]]])
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        let gate = ShutdownTestGate()
        let installing = expectation(description: "Installer entered")
        let shutdownEntered = expectation(description: "Shutdown entered")
        var dependencies = LocalTranscriptionManager.Dependencies.live
        dependencies.install = { _, _, _, _ in
            installing.fulfill()
            await gate.wait()
            try Task.checkCancellation()
        }
        dependencies.launch = { _, _, _, _ in XCTFail("Canceled install must not launch"); return FakeLocalServerProcess() }
        let manager = LocalTranscriptionManager(directory: fixture.destination, session: makeMockURLSession(), dependencies: dependencies)
        try XCTSkipUnless(manager.supported, "Server packages require Apple Silicon")
        await manager.discover()
        manager.installAndStart()
        await fulfillment(of: [installing], timeout: 2)
        var finished = false
        let shutdown = Task { shutdownEntered.fulfill(); await manager.shutdown(); finished = true }
        await fulfillment(of: [shutdownEntered], timeout: 2)
        XCTAssertFalse(finished)
        await gate.release()
        await shutdown.value
        XCTAssertTrue(finished)
        XCTAssertFalse(manager.installed)
        XCTAssertFalse(manager.running)
        XCTAssertFalse(manager.busy)
    }

    @MainActor
    func testShutdownWaitsForCanceledStartAndPreventsLaunch() async throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        try Data("server".utf8).write(to: fixture.destination.appendingPathComponent("bugnarrator-transcription"))
        let gate = ShutdownTestGate()
        let entered = expectation(description: "Verification entered")
        var dependencies = LocalTranscriptionManager.Dependencies.live
        dependencies.verify = { _ in entered.fulfill(); await gate.wait() }
        dependencies.launch = { _, _, _, _ in XCTFail("Canceled start must not launch"); return FakeLocalServerProcess() }
        let manager = LocalTranscriptionManager(directory: fixture.destination, dependencies: dependencies)
        manager.start()
        await fulfillment(of: [entered], timeout: 2)
        var finished = false
        let shutdown = Task { await manager.shutdown(); finished = true }
        await Task.yield()
        XCTAssertFalse(finished)
        await gate.release()
        await shutdown.value
        XCTAssertTrue(finished)
        XCTAssertFalse(manager.running)
        XCTAssertFalse(manager.busy)
    }

    @MainActor
    func testShutdownWaitsForProcessExitAndAllowsAlreadyExitedWaiters() async throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        try Data("server".utf8).write(to: fixture.destination.appendingPathComponent("bugnarrator-transcription"))
        let process = FakeLocalServerProcess()
        var dependencies = LocalTranscriptionManager.Dependencies.live
        dependencies.verify = { _ in }
        dependencies.launch = { _, _, _, onExit in process.onExit = onExit; return process }
        let manager = LocalTranscriptionManager(directory: fixture.destination, dependencies: dependencies)
        manager.start()
        for _ in 0..<100 where manager.busy { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(manager.running)
        var finished = false
        let shutdown = Task { await manager.shutdown(); finished = true }
        for _ in 0..<100 where !process.terminated { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(process.terminated)
        XCTAssertFalse(finished)
        process.completeExit()
        process.onExit?(0, "")
        await shutdown.value
        await process.waitForExit()
        XCTAssertTrue(finished)
        XCTAssertFalse(manager.running)
    }

    @MainActor
    func testReleaseSelectionSkipsAppOnlyReleaseAndRequiresChecksum() throws {
        let image = LocalTranscriptionManager.Asset(name: LocalTranscriptionManager.assetName, size: 135_684_157,
            browser_download_url: URL(string: "https://github.com/ABD-Enterprises/bug-narrator/releases/download/v1/server.dmg")!)
        let checksum = LocalTranscriptionManager.Asset(name: LocalTranscriptionManager.assetName + ".sha256", size: 100,
            browser_download_url: URL(string: "https://github.com/ABD-Enterprises/bug-narrator/releases/download/v1/server.dmg.sha256")!)
        let releases = [
            LocalTranscriptionManager.Release(draft: false, prerelease: false, assets: [], tag_name: "v1.2.1"),
            LocalTranscriptionManager.Release(draft: true, prerelease: false, assets: [image, checksum], tag_name: "v1.2.1"),
            LocalTranscriptionManager.Release(draft: false, prerelease: false, assets: [image], tag_name: "v1.2.1"),
            LocalTranscriptionManager.Release(draft: false, prerelease: false, assets: [image, checksum], tag_name: "v1.2.0"),
            LocalTranscriptionManager.Release(draft: false, prerelease: false, assets: [image, checksum], tag_name: "v1.2.1")
        ]
        XCTAssertEqual(LocalTranscriptionManager.selectPackage(from: releases)?.image, image)
        XCTAssertNil(LocalTranscriptionManager.selectPackage(from: Array(releases.prefix(4))))
    }

    @MainActor
    func testAssetURLFromTheMovedRepositoryIsTrusted() {
        // GitHub reports assets under SureForgeTech/sureforge-capture since the 2026-11-14 move; the old path stays trusted.
        for address in ["https://github.com/SureForgeTech/sureforge-capture/releases/download/v1.1.2/server.dmg",
                        "https://github.com/ABD-Enterprises/bug-narrator/releases/download/v1.1.2/server.dmg"] {
            XCTAssertTrue(LocalTranscriptionManager.trustedAssetURL(URL(string: address)!), address)
        }
        for address in ["https://github.com/SureForgeTech/sureforge-capture-fork/releases/download/v1/a",
                        "https://github.com/SureForgeTech/other/releases/download/v1/a",
                        "https://github.com/SureForgeTech/sureforge-capture/archive/v1/a"] {
            XCTAssertFalse(LocalTranscriptionManager.trustedAssetURL(URL(string: address)!), address)
        }
    }

    @MainActor
    func testAssetURLMustBelongToTheRepository() {
        for address in ["http://github.com/ABD-Enterprises/bug-narrator/releases/download/v1/a",
                        "https://example.com/ABD-Enterprises/bug-narrator/releases/download/v1/a",
                        "https://github.com/other/project/releases/download/v1/a",
                        "https://user@github.com/ABD-Enterprises/bug-narrator/releases/download/v1/a"] {
            XCTAssertFalse(LocalTranscriptionManager.trustedAssetURL(URL(string: address)!))
        }
    }

    @MainActor
    func testAssetURLIsJudgedAsWrittenSoNothingEscapesTheReleasePath() {
        let prefixes = ["https://github.com/SureForgeTech/sureforge-capture/releases/download/",
                        "https://github.com/ABD-Enterprises/bug-narrator/releases/download/"]
        for prefix in prefixes {
            for accepted in ["v1.1.2/server.dmg", "v1.1.2/server.dmg.sha256", "server/v1.1.2/server.dmg"] {
                XCTAssertTrue(LocalTranscriptionManager.trustedAssetURL(URL(string: prefix + accepted)!), prefix + accepted)
            }
            for rejected in ["../../../../other/project/releases/download/v1/a",
                             "v1/../../../../../other/project/a",
                             "v1/./a",
                             "%2e%2e/%2e%2e/%2e%2e/%2e%2e/other/project/a",
                             "%2E%2E/%2E%2E/a",
                             "%2e%2E/.%2e/%2E./a",
                             "v1/..%2f..%2f..%2fother/a",
                             "v1/..%2F..%2Fa",
                             "v1/..%5c..%5ca",
                             "v1/%61",
                             "v1/a%00",
                             "v1//a",
                             "v1/",
                             "v1",
                             ""] {
                guard let url = URL(string: prefix + rejected) else { continue }
                XCTAssertFalse(LocalTranscriptionManager.trustedAssetURL(url), prefix + rejected)
            }
        }
        // A query or fragment cannot smuggle a path, and does not hide one either.
        XCTAssertFalse(LocalTranscriptionManager.trustedAssetURL(
            URL(string: "https://github.com/other/project/a?/SureForgeTech/sureforge-capture/releases/download/v1/a")!))
        XCTAssertFalse(LocalTranscriptionManager.trustedAssetURL(
            URL(string: "https://github.com/SureForgeTech/sureforge-capture/releases/download/v1/..?x=1")!))
    }

    @MainActor
    func testAssetURLRejectsAPortUserInfoAndOtherOrigins() {
        let path = "/SureForgeTech/sureforge-capture/releases/download/v1.1.2/server.dmg"
        for origin in ["https://github.com:443", "https://github.com:8443", "https://github.com:80", "https://github.com:",
                       "https://user@github.com", "https://user:secret@github.com", "https://:secret@github.com", "https://@github.com",
                       "https://github.com@example.com", "https://github.com.", "https://github.com.example.com",
                       "https://GitHub.com", "https://www.github.com", "HTTPS://github.com", "http://github.com"] {
            guard let url = URL(string: origin + path) else { continue }
            XCTAssertFalse(LocalTranscriptionManager.trustedAssetURL(url), origin)
        }
        XCTAssertFalse(LocalTranscriptionManager.trustedAssetURL(
            URL(string: "https://github.com\\@example.com" + path) ?? URL(string: "https://example.com" + path)!))
        // A relative address is judged by where it resolves, not by how it is spelled.
        let base = URL(string: "https://example.com/")!
        XCTAssertFalse(LocalTranscriptionManager.trustedAssetURL(URL(string: path, relativeTo: base)!))
    }

    func testChecksumRejectsTamperingAndWrongSize() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data("test server".utf8)
        try data.write(to: file)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let manifest = Data("\(hash)  server.dmg\n".utf8)
        XCTAssertNoThrow(try LocalTranscriptionManager.verifyChecksum(file: file, manifest: manifest, expectedSize: Int64(data.count)))
        XCTAssertThrowsError(try LocalTranscriptionManager.verifyChecksum(file: file, manifest: manifest, expectedSize: 1))
        XCTAssertThrowsError(try LocalTranscriptionManager.verifyChecksum(file: file, manifest: Data("not a hash".utf8), expectedSize: Int64(data.count)))
        try Data("bad! server".utf8).write(to: file)
        XCTAssertThrowsError(try LocalTranscriptionManager.verifyChecksum(file: file, manifest: manifest, expectedSize: Int64(data.count)))
    }

    @MainActor
    func testRemovalOnlyDeletesManagedDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let managed = root.appendingPathComponent("managed")
        try FileManager.default.createDirectory(at: managed, withIntermediateDirectories: true)
        let unrelated = root.appendingPathComponent("unrelated")
        try Data("keep".utf8).write(to: unrelated)
        try Data("fixture".utf8).write(to: managed.appendingPathComponent("bugnarrator-transcription"))
        let manager = LocalTranscriptionManager(directory: managed)
        XCTAssertTrue(manager.installed)
        manager.remove()
        XCTAssertFalse(manager.installed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: managed.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }
    @MainActor
    func testDiscoveryFindsServerOnSecondPage() async throws {
        let image = LocalTranscriptionManager.assetName
        MockURLProtocol.requestHandler = { @Sendable request in
            let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "page" }!.value!
            let releases: [[String: Any]] = page == "1"
                ? Array(repeating: ["tag_name": "v1.2.1", "draft": false, "prerelease": false, "assets": []], count: 30)
                : [["tag_name": "v1.2.1", "draft": false, "prerelease": false, "assets": [
                    ["name": image, "size": 100, "browser_download_url": "https://github.com/ABD-Enterprises/bug-narrator/releases/download/server/a"],
                    ["name": image + ".sha256", "size": 64, "browser_download_url": "https://github.com/ABD-Enterprises/bug-narrator/releases/download/server/b"]
                ]]]
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, try JSONSerialization.data(withJSONObject: releases))
        }
        defer { MockURLProtocol.requestHandler = nil }
        let manager = LocalTranscriptionManager(session: makeMockURLSession())
        try XCTSkipUnless(manager.supported, "Server packages require Apple Silicon")
        await manager.discover()
        XCTAssertNotNil(manager.package)
        XCTAssertFalse(manager.busy)
    }

    @MainActor
    func testStartVerifiesBeforeLaunchAndStopTracksExit() async throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        try Data("server".utf8).write(to: fixture.destination.appendingPathComponent("bugnarrator-transcription"))
        let process = FakeLocalServerProcess()
        var dependencies = LocalTranscriptionManager.Dependencies.live
        dependencies.verify = { _ in }
        dependencies.launch = { _, _, _, onExit in
            process.onExit = onExit
            return process
        }
        let manager = LocalTranscriptionManager(directory: fixture.destination, dependencies: dependencies)
        manager.start()
        for _ in 0..<100 where manager.busy { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(manager.running)
        manager.stop()
        XCTAssertTrue(process.terminated)
        process.onExit?(1, "Model download failed: disk full")
        XCTAssertFalse(manager.running)
        XCTAssertTrue(manager.message.contains("disk full"))
        manager.remove()
        XCTAssertFalse(manager.installed)
    }

    @MainActor
    func testSignatureRejectionDoesNotLaunch() async throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: true)
        try Data("unsigned".utf8).write(to: fixture.destination.appendingPathComponent("bugnarrator-transcription"))
        var dependencies = LocalTranscriptionManager.Dependencies.live
        dependencies.launch = { _, _, _, _ in
            XCTFail("Unverified binary must never launch")
            return FakeLocalServerProcess()
        }
        let manager = LocalTranscriptionManager(directory: fixture.destination, dependencies: dependencies)
        manager.start()
        for _ in 0..<200 where manager.busy { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(manager.busy)
        XCTAssertFalse(manager.running)
        XCTAssertTrue(manager.message.contains("Could not start"))
    }

    func testInstallerCommitsVerifiedBinaryAndDetaches() async throws {
        let fixture = try InstallerFixture()
        defer { fixture.remove() }
        try await LocalTranscriptionManager.background {
            try fixture.install()
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.destination.appendingPathComponent("bugnarrator-transcription").path))
        XCTAssertTrue(fixture.detached)
    }

    func testInstallerSignatureRejectionCleansMountWithoutCommitting() async throws {
        let fixture = try InstallerFixture(rejectBinary: true)
        defer { fixture.remove() }
        do {
            try await LocalTranscriptionManager.background { try fixture.install() }
            XCTFail("Expected signature rejection")
        } catch { XCTAssertTrue(error.localizedDescription.contains("signature")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.destination.appendingPathComponent("bugnarrator-transcription").path))
        XCTAssertTrue(fixture.detached)
    }

    func testInstallerCancellationBeforeCommitCleansStagingAndMount() async throws {
        let fixture = try InstallerFixture(pauseBeforeCommit: true)
        defer { fixture.remove() }
        let worker = Task { try await LocalTranscriptionManager.background { try fixture.install() } }
        // The command double pauses at staging verification, immediately before commit.
        for _ in 0..<200 where !fixture.paused { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(fixture.paused)
        worker.cancel()
        fixture.resume.signal()
        do { try await worker.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.destination.appendingPathComponent("bugnarrator-transcription").path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [])
        XCTAssertTrue(fixture.detached)
    }

    @MainActor
    func testRealProcessReportsStartupStderr() async throws {
        let exited = expectation(description: "CLI process exits with diagnostics")
        // ls is a terminal-only fixture; --preload is deliberately invalid.
        let process = try LocalTranscriptionManager.Dependencies.live.launch(
            URL(fileURLWithPath: "/bin/ls"), FileManager.default.temporaryDirectory, nil
        ) { status, detail in
            XCTAssertNotEqual(status, 0)
            XCTAssertFalse(detail.isEmpty)
            XCTAssertLessThanOrEqual(detail.utf8.count, 2054)
            exited.fulfill()
        }
        await fulfillment(of: [exited], timeout: 3)
        withExtendedLifetime(process) {}
    }

    /// Writes an executable Python stand-in for the server binary (`--preload` is
    /// ignored). Python, not sh: bash 3.2 exits 143 when a child it is waiting on
    /// dies of the same TERM the shell received, before any trap runs, so a shell
    /// script cannot model a server that drains after a process-group TERM.
    private func makeServerStandIn(_ body: String) throws -> (binary: URL, ready: URL) {
        // The script lives in its own fresh directory: Python puts the script's
        // directory first on sys.path and lists it on the first import, and a
        // developer's temp directory can hold tens of thousands of entries —
        // enough that the stand-in was still importing `signal` seconds later
        // and died of the TERM. The stand-in signals readiness through a file
        // so the test terminates it only once the handler is installed.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("bug-narrator-server-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("server.py")
        let ready = directory.appendingPathComponent("ready")
        try """
        #!/usr/bin/python3
        import signal, sys, time
        \(body)
        open(\"\(ready.path)\", "w").close()
        while True:
            time.sleep(0.05)

        """.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return (url, ready)
    }

    @MainActor
    private func waitForReady(_ ready: URL) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !FileManager.default.fileExists(atPath: ready.path) {
            XCTAssertLessThan(Date(), deadline, "stand-in server never became ready")
            guard Date() < deadline else { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @MainActor
    func testServerThatNeedsASecondToDrainAfterTermExitsCleanly() async throws {
        // #1124 cut the grace to 0.5 s, so this child was KILLed (137) mid-drain.
        let (binary, ready) = try makeServerStandIn("signal.signal(signal.SIGTERM, lambda *_: (time.sleep(1), sys.exit(0)))")
        defer { try? FileManager.default.removeItem(at: binary.deletingLastPathComponent()) }
        let exited = expectation(description: "server exits")
        nonisolated(unsafe) var result: (Int32, String)?
        let process = try LocalTranscriptionManager.Dependencies.live.launch(binary, FileManager.default.temporaryDirectory, nil) { status, detail in
            result = (status, detail)
            exited.fulfill()
        }
        try await waitForReady(ready)
        process.terminate()
        await fulfillment(of: [exited], timeout: 5)
        let (status, detail) = try XCTUnwrap(result)
        XCTAssertEqual(status, 0, "a TERM-honouring server that drains within the grace must not be KILLed: \(detail)")
        XCTAssertFalse(detail.contains("bug-narrator-process-lifecycle:"), detail)
    }

    @MainActor
    func testWrapperJobControlNoiseNeverReachesTheExitMessage() async throws {
        // The shell wrapper reports a signalled child on ITS stderr ("line 1:
        // NNN Killed: 9 …"). That path is only reachable when the child dies on
        // its own — the app's terminate() KILLs the wrapper right after the
        // group — so the stand-in kills itself once it is ready.
        let (binary, ready) = try makeServerStandIn("import os\nsignal.signal(signal.SIGALRM, lambda *_: os.kill(os.getpid(), signal.SIGKILL))\nsignal.setitimer(signal.ITIMER_REAL, 0.3)")
        defer { try? FileManager.default.removeItem(at: binary.deletingLastPathComponent()) }
        let exited = expectation(description: "server exits")
        nonisolated(unsafe) var result: (Int32, String)?
        let process = try LocalTranscriptionManager.Dependencies.live.launch(binary, FileManager.default.temporaryDirectory, nil) { status, detail in
            result = (status, detail)
            exited.fulfill()
        }
        try await waitForReady(ready)
        await fulfillment(of: [exited], timeout: 6)
        let (status, detail) = try XCTUnwrap(result)
        XCTAssertEqual(status, 137, "the wrapper must report the child's own death, not its own")
        XCTAssertFalse(detail.contains("bug-narrator-process-lifecycle:"), detail)
        XCTAssertFalse(detail.contains("Killed: 9"), detail)
        withExtendedLifetime(process) {}
    }

    func testCommandTimeoutAndCancellationAreBounded() async throws {
        let start = Date()
        do {
            try await LocalTranscriptionManager.background {
                // This process ignores TERM, so completion proves the lifecycle
                // escalates to KILL instead of leaving an installer helper alive.
                try LocalTranscriptionManager.runCommand("/bin/sh", ["-c", "trap '' TERM; while :; do :; done"], timeout: 0.05)
            }
            XCTFail("Expected timeout")
        } catch { XCTAssertTrue(error.localizedDescription.contains("timed out")) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        let worker = Task { try await LocalTranscriptionManager.background {
            try LocalTranscriptionManager.runCommand("/bin/sleep", ["10"], timeout: 60)
        } }
        try await Task.sleep(for: .milliseconds(30))
        worker.cancel()
        do { try await worker.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}

        let childPIDFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("bug-narrator-child-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: childPIDFile) }
        let command = "spawn_child() { trap '' TERM; while :; do sleep 1; done; }; trap 'spawn_child & echo $! > \"\(childPIDFile.path)\"; exit 0' TERM; while :; do sleep 1; done"
        do {
            try await LocalTranscriptionManager.background {
                try LocalTranscriptionManager.runCommand("/bin/sh", ["-c", command], timeout: 0.1)
            }
            XCTFail("Expected process-tree timeout")
        } catch { XCTAssertTrue(error.localizedDescription.contains("timed out")) }
        let childPID = try XCTUnwrap(
            Int32(String(contentsOf: childPIDFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
        )
        defer { if kill(childPID, 0) == 0 { kill(childPID, SIGKILL) } }
        for _ in 0..<100 where kill(childPID, 0) == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotEqual(kill(childPID, 0), 0, "TERM-resistant child survived forced process-tree termination")
    }

}

@MainActor
private final class FakeLocalServerProcess: LocalServerProcess {
    var terminated = false
    var onExit: (@MainActor @Sendable (Int32, String) -> Void)?
    private var exited = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func terminate() { terminated = true }
    func waitForExit() async {
        if exited { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func completeExit() {
        exited = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

private final class InstallerFixture: @unchecked Sendable {
    let root: URL
    let destination: URL
    let image: URL
    let manifest: Data
    let resume = DispatchSemaphore(value: 0)
    private let pauseBeforeCommit: Bool
    private let rejectBinary: Bool
    private let lock = NSLock()
    private var didPause = false
    private var didDetach = false
    var paused: Bool { lock.withLock { didPause } }
    var detached: Bool { lock.withLock { didDetach } }

    init(pauseBeforeCommit: Bool = false, rejectBinary: Bool = false) throws {
        self.rejectBinary = rejectBinary
        self.pauseBeforeCommit = pauseBeforeCommit
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        destination = root.appendingPathComponent("installed")
        image = root.appendingPathComponent("image")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let data = Data("image".utf8)
        try data.write(to: image)
        manifest = Data(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().utf8)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
    func install(retire: @escaping @Sendable (URL) throws -> Void = { try LocalTranscriptionManager.retireVerifiedProcesses($0) }) throws {
        try LocalTranscriptionManager.installImage(image, checksum: manifest, expectedSize: 5, directory: destination, command: { command, args in
            if command == "/usr/bin/hdiutil", args.first == "attach" {
                let mount = URL(fileURLWithPath: args[4])
                try Data("verified server".utf8).write(to: mount.appendingPathComponent("bugnarrator-transcription"))
            } else if command == "/usr/bin/hdiutil", args.first == "detach" {
                self.lock.withLock { self.didDetach = true }
            } else if command == "/usr/bin/codesign", args.last!.hasSuffix("bugnarrator-transcription"), self.rejectBinary {
                throw LocalTranscriptionManager.Failure("Rejected binary signature")
            } else if command == "/usr/bin/codesign", args.last!.contains(".install-"), self.pauseBeforeCommit {
                self.lock.withLock { self.didPause = true }
                guard self.resume.wait(timeout: .now() + 3) == .success else {
                    throw LocalTranscriptionManager.Failure("Test installer was not resumed")
                }
            }
        }, retire: retire)
    }
}

private actor ShutdownTestGate {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

