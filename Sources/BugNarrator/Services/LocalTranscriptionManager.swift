import AppKit
import Combine
import CryptoKit
import Darwin
import Foundation

@MainActor
final class LocalTranscriptionManager: ObservableObject {
    static let assetName = "bugnarrator-transcription-macos-arm64.dmg"
    /// The team the app itself is signed with, injected into the bundle by
    /// the build from the owner's machine-local signing settings. The team is
    /// not written into this repository: it is public in every released
    /// artifact's signature, but it must not be published here.
    nonisolated static let publisherTeam: String? = {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "BugNarratorPublisherTeam") as? String else {
            return nil
        }
        let team = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // An unset build setting leaves the unexpanded placeholder behind.
        guard !team.isEmpty, !team.hasPrefix("$(") else { return nil }
        return team
    }()

    /// The requirement the downloaded transcription server must satisfy.
    ///
    /// Pinned to the team that publishes the transcription server, which the
    /// build injects into this bundle. The checksum manifest that accompanies
    /// the download is published with the same release, so it does not stand
    /// on its own: the publisher pin is what tells the owner's server apart
    /// from one signed by a different Apple developer.
    ///
    /// A build that is not made by scripts/build_dmg.sh carries no team: the
    /// value lives only in the owner's machine-local signing settings, which
    /// this repository does not hold. Such a build - a plain Xcode build, or a
    /// self-build from this public repository - pins nothing, and the
    /// requirement there is the Apple anchor alone. The release build asserts
    /// that the team reached the bundle, so a published artifact always
    /// carries the pin.
    nonisolated static var publisherRequirement: String {
        let anchor = "anchor apple generic"
        guard let team = publisherTeam else { return anchor }
        return anchor + " and certificate leaf[subject.OU] = \"\(team)\""
    }

    struct Asset: Decodable, Equatable, Sendable {
        let name: String
        let size: Int64
        let browser_download_url: URL
    }
    struct Release: Decodable, Sendable {
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
        var tag_name: String? = nil
    }
    struct Package: Equatable, Sendable {
        let image: Asset
        let checksum: Asset
    }

    @Published private(set) var package: Package?
    var onHelperLaunch: (() -> Void)?

    @Published private(set) var progress: Double?
    @Published private(set) var busy = false
    @Published private(set) var installed: Bool
    @Published private(set) var running = false
    @Published private(set) var message = ""
    let directory: URL
    private var server: (any LocalServerProcess)?
    private var operation: Task<Void, Never>?
    private var startOperation: Task<Void, Never>?
    private var provisioningTask: Task<Void, Never>?
    private var helperUpdate: Task<Void, Never>?
    private var shuttingDown = false
    private var retryModelAfterExit = false
    private var terminationObserver: AnyCancellable?
    private let session: URLSession
    private let dependencies: Dependencies

    var executable: URL { directory.appendingPathComponent("bugnarrator-transcription") }
    /// The size of the package to download, when it is known. The fallback is
    /// the size of the shipped macOS bundle in v1.1.2 (177,401,257 bytes, the
    /// figure this app renders), used when the release could not be reached to
    /// read the real size.
    var downloadSize: String {
        package.map { ByteCountFormatter.string(fromByteCount: $0.image.size, countStyle: .file) } ?? "about 177 MB"
    }
    var supported: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }

    init(directory: URL? = nil, session: URLSession = .shared, dependencies: Dependencies = .live) {
        self.directory = directory ?? LocalServerPaths.defaultInstallDirectory
        self.session = session
        self.dependencies = dependencies
        installed = FileManager.default.fileExists(atPath: self.directory.appendingPathComponent("bugnarrator-transcription").path)
        terminationObserver = NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            }
    }

    static func isolated(directory: URL) -> LocalTranscriptionManager {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [IsolatedLocalServerURLProtocol.self]
        return LocalTranscriptionManager(directory: directory, session: URLSession(configuration: configuration), dependencies: .isolated)
    }

    static func selectPackage(from releases: [Release]) -> Package? {
        for release in releases where !release.draft && !release.prerelease {
            // v1.1.1 is the first published authenticated-proof server. Never
            // mark an older signed package as upgraded merely because it installs.
            guard let tag = release.tag_name, tag.hasPrefix("v") else { continue }
            let parts = tag.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
            let version = parts.compactMap { Int($0) }
            guard parts.count == 3, version.count == 3, version.allSatisfy({ $0 >= 0 }),
                  version[0] > 1 || (version[0] == 1 && version[1] > 1) ||
                    (version[0] == 1 && version[1] == 1 && version[2] >= 1) else { continue }
            if let image = release.assets.first(where: { $0.name == assetName }),
               let checksum = release.assets.first(where: { $0.name == assetName + ".sha256" }),
               image.size > 0, image.size < 1_000_000_000,
               checksum.size > 0, checksum.size < 4096,
               trustedAssetURL(image.browser_download_url), trustedAssetURL(checksum.browser_download_url) {
                return Package(image: image, checksum: checksum)
            }
        }
        return nil
    }

    /// The repository moved from ABD-Enterprises/bug-narrator to SureForgeTech/sureforge-capture on 2026-11-14.
    /// GitHub now reports release assets under the new path; the old path stays trusted for older listings.
    /// Pure URL validation on purpose and therefore `nonisolated`: the update checker shares this
    /// one trust list from its own nonisolated code (#1265).
    nonisolated static let trustedReleasePathPrefixes = [
        "/SureForgeTech/sureforge-capture/releases/download/",
        "/ABD-Enterprises/bug-narrator/releases/download/",
    ]

    /// Judges the address as written, not as parsed. `URL.path` decodes percent escapes, so an
    /// encoded `..` or `/` used to pass the prefix test and then name a different path once the
    /// client or the server normalized it. The written form must begin with the exact origin
    /// (no user, no port, not even `:443`), and the path must hold no escape, no backslash and no
    /// empty, `.` or `..` segment. Release tags and the asset names this app asks for need none of those.
    nonisolated static func trustedAssetURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host == "github.com", url.port == nil,
              url.user == nil, url.password == nil else { return false }
        let written = url.absoluteString
        let origin = "https://github.com"
        guard written.hasPrefix(origin + "/") else { return false }
        let afterOrigin = written.dropFirst(origin.count)
        let path = afterOrigin.prefix(while: { $0 != "?" && $0 != "#" })
        guard let prefix = trustedReleasePathPrefixes.first(where: { path.hasPrefix($0) }) else { return false }
        guard !path.contains("%"), !path.contains("\\"),
              path.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F }) else { return false }
        let segments = path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        return segments.count >= 2 && segments.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    func discover(refresh: Bool = false) async {
        guard refresh || package == nil, !busy, supported, !shuttingDown else { return }
        busy = true
        if refresh { package = nil }
        defer { busy = false }
        do {
            // App and server releases have independent cadences. Search bounded pages.
            for page in 1...20 {
                try Task.checkCancellation()
                let url = URL(string: "https://api.github.com/repos/SureForgeTech/sureforge-capture/releases?per_page=30&page=\(page)")!
                let (data, response) = try await BoundedHTTPResponseReader.data(from: url, using: session)
                try Self.requireSuccess(response)
                let releases = try JSONDecoder().decode([Release].self, from: data)
                if let found = Self.selectPackage(from: releases) {
                    package = found
                    message = ""
                    return
                }
                if releases.count < 30 {
                    message = "No compatible signed server release was found. Try again later or choose OpenAI."
                    return
                }
            }
            message = "Server release search reached its limit. Check the project releases or choose OpenAI."

        } catch {
            message = "Could not check server downloads. Check your internet connection and try again."
        }
    }

    func updateLocalHelper() async {
        guard installed, !running, !busy, helperUpdate == nil, !shuttingDown else { return }
        let update = Task { [weak self] in
            guard let self else { return }
            await self.discover(refresh: true)
            self.helperUpdate = nil
            guard !Task.isCancelled else { return }
            self.installAndStart()
        }
        helperUpdate = update
        await update.value
    }

    func installAndStart() {
        guard let package, supported, !busy, server == nil, !shuttingDown else { return }
        busy = true
        progress = 0
        message = "Downloading the local server…"
        operation = Task { [weak self] in
            guard let self else { return }
            var shouldStart = false
            defer {
                self.busy = false
                self.progress = nil
                self.operation = nil
                if shouldStart { self.start() }
            }
            do {
                let delegate = LocalServerDownloadProgress { [weak self] fraction in
                    Task { @MainActor in self?.progress = fraction }
                }
                let (checksum, checksumResponse) = try await BoundedHTTPResponseReader.data(from: package.checksum.browser_download_url, using: self.session, maximumBytes: 4_096)
                try Self.requireSuccess(checksumResponse)
                guard checksum.count < 4096 else { throw Failure("Invalid checksum manifest") }
                let (temporary, response) = try await self.session.download(from: package.image.browser_download_url, delegate: delegate)
                defer { try? FileManager.default.removeItem(at: temporary) }
                try Self.requireSuccess(response)
                try Task.checkCancellation()
                self.message = "Verifying and installing the signed server…"
                let destination = self.directory
                try await self.dependencies.install(temporary, checksum, package.image.size, destination)
                self.installed = true
                try Task.checkCancellation()
                shouldStart = true
            } catch is CancellationError {
                self.message = "Installation canceled. You can retry."
            } catch { self.message = "Installation failed: \(error.localizedDescription). You can retry." }
        }
    }

    func start() {
        guard supported, installed, server == nil, operation == nil, startOperation == nil,
              helperUpdate == nil, !shuttingDown else { return }
        if Self.requiresUpgrade(directory) {
            guard provisioningTask == nil else { return }
            message = "Updating the local server for this app. Models and recordings will be kept."
            provisioningTask = Task { [weak self] in
                guard let self else { return }
                defer { self.provisioningTask = nil }
                while self.busy, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard !Task.isCancelled, !self.shuttingDown else { return }
                await self.discover()
                guard !Task.isCancelled, !self.shuttingDown else { return }
                self.installAndStart()
            }
            return
        }
        busy = true
        let binary = executable
        startOperation = Task {
            defer { busy = false; startOperation = nil }
            do {
                try await dependencies.verify(binary)
                try Task.checkCancellation()
                launchVerifiedServer()
            } catch is CancellationError {
                message = "Server start canceled."
            } catch { message = "Could not start the server. \(error.localizedDescription)" }
        }
    }

    func ensureInstalledAndStarted() {
        guard supported, !shuttingDown, provisioningTask == nil else { return }
        if installed {
            start()
            return
        }
        provisioningTask = Task { [weak self] in
            guard let self else { return }
            defer { self.provisioningTask = nil }
            while self.busy, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled, !self.shuttingDown else { return }
            if !self.installed, self.package == nil { await self.discover() }
            guard !Task.isCancelled, !self.shuttingDown else { return }
            if self.installed {
                self.start()
            } else if self.package != nil {
                self.installAndStart()
            }
        }
    }

    private func launchVerifiedServer() {
        do {
            // The server refuses every request that does not carry the token,
            // so it has to be handed the same token the app presents (the
            // health check's proof challenge is the one exception, and it
            // carries no token). It goes through the environment rather than
            // the command line, where it would be visible in the process list.
            let token = LocalServerTokenStore.token(installDirectory: directory)
            let process = try dependencies.launch(
                executable,
                directory.appendingPathComponent("Models"),
                token
            ) { [weak self] status, detail in
                guard let self else { return }
                self.server = nil
                self.running = false
                if self.retryModelAfterExit {
                    self.retryModelAfterExit = false
                    self.busy = false
                    self.start()
                } else {
                    self.message = status == 0 ? "Local server stopped." : "Local server exited (\(status)). \(detail.isEmpty ? "Try starting it again." : detail)"
                }
            }
            server = process
            onHelperLaunch?()
            running = true
            message = "Starting the local helper. The first start may download model files before transcription is ready."
        } catch { message = "Could not start the server: \(error.localizedDescription). Remove and reinstall it if verification failed." }
    }

    func retryModelSetup() {
        guard let server, !busy, !retryModelAfterExit, !shuttingDown else { return }
        retryModelAfterExit = true
        busy = true
        message = "Restarting local model setup…"
        server.terminate()
    }

    func stop() {
        if retryModelAfterExit {
            retryModelAfterExit = false
            busy = false
        }
        provisioningTask?.cancel()
        provisioningTask = nil
        helperUpdate?.cancel()
        operation?.cancel()
        startOperation?.cancel()
        server?.terminate()
    }

    func shutdown() async {
        shuttingDown = true
        defer { shuttingDown = false }
        let installing = operation
        let starting = startOperation
        let process = server
        stop()
        // Cancellation requests alone are insufficient: await detach/staging cleanup
        // and the bounded SIGTERM/SIGKILL process shutdown before the OS exits.
        await installing?.value
        await starting?.value
        await process?.waitForExit()
    }

    func remove() {
        guard !busy, server == nil, startOperation == nil else { return }
        do {
            try FileManager.default.removeItem(at: directory)
            installed = false
            message = "Local server and its managed model cache removed."
        } catch { message = "Could not remove the local server: \(error.localizedDescription)" }
    }

    private static func requireSuccess(_ response: URLResponse) throws {
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure("The download server returned an unsuccessful response")
        }
    }

    nonisolated static func verifyChecksum(file: URL, manifest: Data, expectedSize: Int64) throws {
        guard manifest.count < 4096,
              let text = String(data: manifest, encoding: .utf8),
              let expected = text.split(whereSeparator: \.isWhitespace).first,
              expected.count == 64, expected.allSatisfy({ $0.isHexDigit }),
              (try file.resourceValues(forKeys: [.fileSizeKey])).fileSize == Int(expectedSize) else {
            throw Failure("Invalid checksum manifest or download size")
        }
        let contents = try Data(contentsOf: file, options: .mappedIfSafe)
        let actual = SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
        guard actual == expected.lowercased() else { throw Failure("The server download failed its SHA-256 check") }
    }

    nonisolated static func verifyBinary(_ binary: URL, command: Command = run) throws {
        let values = try binary.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Failure("Invalid server executable") }
        try command("/usr/bin/codesign", ["--verify", "--strict", "-R", "=" + publisherRequirement + " and identifier \"bugnarrator-transcription\"", binary.path])
    }

    nonisolated static func installImage(_ image: URL, checksum: Data, expectedSize: Int64, directory: URL, command: Command = run, retire: @Sendable (URL) throws -> Void = { try retireVerifiedProcesses($0) }) throws {
        try Task.checkCancellation()
        try verifyChecksum(file: image, manifest: checksum, expectedSize: expectedSize)
        try command("/usr/bin/codesign", ["--verify", "--strict", "-R", "=" + publisherRequirement, image.path])
        try Task.checkCancellation()
        let files = FileManager.default
        let mount = files.temporaryDirectory.appendingPathComponent("BugNarrator-Server-\(UUID().uuidString)")
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        // Even an interrupted attach can have mounted the image. Cleanup ignores task
        // cancellation, has its own timeout, and must detach before removing the path.
        var detached = false
        defer {
            if !detached {
                detached = (try? command("/usr/bin/hdiutil", ["detach", "-force", mount.path])) != nil
            }
            if detached { try? files.removeItem(at: mount) }
        }
        try command("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-mountpoint", mount.path, image.path])
        try Task.checkCancellation()
        let source = mount.appendingPathComponent("bugnarrator-transcription")
        try verifyBinary(source, command: command)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw Failure("Install directory must not be a symbolic link")
        }
        let staging = directory.appendingPathComponent(".install-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staging) }
        try Task.checkCancellation()
        try files.copyItem(at: source, to: staging)
        try verifyBinary(staging, command: command)
        try command("/usr/bin/hdiutil", ["detach", mount.path])
        detached = true
        try Task.checkCancellation()
        let target = directory.appendingPathComponent("bugnarrator-transcription")
        try retire(target)
        try Task.checkCancellation()
        guard Darwin.rename(staging.path, target.path) == 0 else { throw Failure("Could not replace the local server. Try updating again.") }
        try Data("1\n".utf8).write(to: directory.appendingPathComponent(protocolReceipt), options: .atomic)
    }

    typealias Command = @Sendable (String, [String]) throws -> Void

    nonisolated static func run(_ executable: String, _ arguments: [String]) throws {
        try runCommand(executable, arguments, timeout: 60)
    }

    nonisolated static func runCommand(_ executable: String, _ arguments: [String], timeout: TimeInterval) throws {
        let cleanup = executable == "/usr/bin/hdiutil" && arguments.first == "detach"
        if !cleanup { try Task.checkCancellation() }
        let lifecycle = LocalServerProcessLifecycle(executable: executable, arguments: arguments)
        let process = lifecycle.process
        defer { lifecycle.finishDiagnostics() }
        try lifecycle.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if (!cleanup && Task.isCancelled) || Date() >= deadline {
                lifecycle.terminateAndWait()
                if !cleanup && Task.isCancelled { throw CancellationError() }
                throw Failure("\(URL(fileURLWithPath: executable).lastPathComponent) timed out. Retry installation.")
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        lifecycle.finishDiagnostics()
        guard process.terminationStatus == 0 else {
            throw Failure("\(URL(fileURLWithPath: executable).lastPathComponent) failed: \(lifecycle.diagnosticText)")
        }
    }

    nonisolated static func background(_ action: @escaping @Sendable () throws -> Void) async throws {
        let worker = Task.detached { try action() }
        try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    struct Dependencies: Sendable {
        var install: @Sendable (URL, Data, Int64, URL) async throws -> Void
        var verify: @Sendable (URL) async throws -> Void
        var launch: @MainActor @Sendable (URL, URL, String?, @escaping @MainActor @Sendable (Int32, String) -> Void) throws -> any LocalServerProcess

        static let isolated = Dependencies(
            install: { _, _, _, _ in throw Failure("Server installation is disabled in the isolated runtime.") },
            verify: { _ in throw Failure("Server launch is disabled in the isolated runtime.") },
            launch: { _, _, _, _ in throw Failure("Server launch is disabled in the isolated runtime.") }
        )

        static let live = Dependencies(
            install: { image, checksum, size, directory in
                try await background { try installImage(image, checksum: checksum, expectedSize: size, directory: directory) }
            },
            verify: { binary in
                try await background {
                    try verifyBinary(binary)
                    try retireVerifiedProcesses(binary, orphanedOnly: true)
                }
            },
            launch: { binary, models, token, onExit in
                try ManagedLocalServerProcess(binary: binary, models: models, token: token, onExit: onExit)
            }
        )
    }

    struct Failure: LocalizedError {
        let description: String
        init(_ description: String) { self.description = description }
        var errorDescription: String? { description }
    }
}

// Thread-safety invariant: the only stored property is `progress`, an immutable
// `@Sendable` closure, so there is no mutable state to race on. The delegate
// callbacks arrive on URLSession's delegate queue and only invoke that closure.
// `@unchecked` exists solely because NSObject subclasses cannot be checked
// structurally; nothing here needs a lock.
private final class LocalServerDownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let progress: @Sendable (Double) -> Void
    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }
}

@MainActor
protocol LocalServerProcess: AnyObject {
    func waitForExit() async
    func terminate()
}

// Thread-safety invariant: every access to the mutable state (`data`, `finished`)
// is serialized through `lock` — `append` and `text` take it directly,
// `finishReading` uses `withLock`. `ended` is a DispatchSemaphore, safe by
// construction. The readability handler runs on a background queue and only
// calls the locked `append`, clears its own handler, and signals `ended` — none
// of which touches the buffer unlocked — so the pipe reader and the caller of
// `text` never race on it. Hence the `@unchecked` is sound.
private final class LocalServerDiagnostic: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let ended = DispatchSemaphore(value: 0)
    private var finished = false
    func read(from pipe: Pipe) {
        pipe.fileHandleForReading.readabilityHandler = { [self] handle in
            let next = handle.availableData
            if next.isEmpty {
                handle.readabilityHandler = nil
                ended.signal()
            } else { append(next) }
        }
    }
    func finishReading(_ pipe: Pipe) {
        let first = lock.withLock {
            if finished { return false }
            finished = true
            return true
        }
        guard first else { return }
        _ = ended.wait(timeout: .now() + 0.2)
        pipe.fileHandleForReading.readabilityHandler = nil
    }
    func append(_ next: Data) {
        lock.lock()
        defer { lock.unlock() }
        data.append(next)
        if data.count > 2048 { data = Data(data.suffix(2048)) }
    }
    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// Every locally launched process follows this lifecycle: start its bounded stderr
// drain, wait for normal completion, and on cancellation or timeout send TERM,
// allow a short grace period, then send KILL and wait for exit. Keeping that
// policy here prevents either installer helpers or the long-lived server from
// acquiring a different shutdown contract.
private enum LocalServerProcessLifecycleError: LocalizedError {
    case processIsolationFailed

    var errorDescription: String? { "Could not isolate the local helper process lifecycle" }
}

enum LocalServerLaunchCommand {
    static let shell = URL(fileURLWithPath: "/bin/sh")
    // macOS's /bin/sh executes one of these system shells via /var/select/sh.
    // Include all choices because orphan recovery may follow a selection change.
    static let shellImages: Set<String> = [shell.path, "/bin/bash", "/bin/dash", "/bin/zsh"]

    static func arguments(executable: String, arguments: [String]) -> [String] {
        [
            "-c",
            "set -m; ( read ready && exec \"$@\" ) >/dev/null & child=$!; set +m; trap '' TERM; printf '%s\\n' \"$child\"; exec 1>/dev/null 2>/dev/null; wait \"$child\"",
            "bug-narrator-process-lifecycle",
            executable,
        ] + arguments
    }
}

private final class LocalServerProcessLifecycle: @unchecked Sendable {
    let process = Process()
    private let errors = Pipe()
    private let startupInput = Pipe()
    private let processGroupOutput = Pipe()
    private let diagnostic = LocalServerDiagnostic()
    private var processGroup: pid_t?
    /// Seconds between TERM and KILL. Installer helpers get the short default;
    /// the long-lived server needs long enough for uvicorn to finish an
    /// in-flight request, or a clean stop turns into a KILL (#1128).
    private let terminationGrace: TimeInterval

    init(executable: String, arguments: [String], environment: [String: String]? = nil, terminationGrace: TimeInterval = 0.5) {
        self.terminationGrace = terminationGrace
        // A non-interactive shell with job control puts its background job in a
        // dedicated process group. The first stdout line is the owned group ID;
        // the launched program's stdout remains discarded as before. After the
        // child is forked (it has already inherited our stderr pipe) the shell
        // silences its OWN stderr, so its job-control report of a signalled
        // child ("line 1: NNN Killed: 9 …") cannot end up in the user-facing
        // exit message; the child's stderr still arrives. The shell also ignores
        // TERM from then on (the already-forked child keeps the default
        // disposition): Process.terminate() targets the shell, and a shell that
        // died of TERM reported status 15 for every stop, clean or not, instead
        // of the child's own exit status (#1128).
        process.executableURL = LocalServerLaunchCommand.shell
        process.arguments = LocalServerLaunchCommand.arguments(executable: executable, arguments: arguments)
        process.environment = environment
        process.standardInput = startupInput
        process.standardOutput = processGroupOutput
        process.standardError = errors
        diagnostic.read(from: errors)
    }

    func run() throws {
        do {
            try process.run()
            errors.fileHandleForWriting.closeFile()
            processGroupOutput.fileHandleForWriting.closeFile()
            let data = processGroupOutput.fileHandleForReading.readData(ofLength: 32)
            let value = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let group = pid_t(value), group > 1, group != getpgrp() else {
                process.terminate()
                process.waitUntilExit()
                throw LocalServerProcessLifecycleError.processIsolationFailed
            }
            guard getpgid(group) == group else {
                startupInput.fileHandleForWriting.closeFile()
                process.terminate()
                process.waitUntilExit()
                throw LocalServerProcessLifecycleError.processIsolationFailed
            }
            processGroup = group
            startupInput.fileHandleForWriting.write(Data("ready\n".utf8))
            startupInput.fileHandleForWriting.closeFile()
        } catch {
            try? startupInput.fileHandleForWriting.close()
            errors.fileHandleForReading.readabilityHandler = nil
            throw error
        }
    }

    func terminateAndWait() {
        let group = processGroup
        guard process.isRunning || group.map(Self.isGroupAlive) == true else { return }
        if let group, Self.isGroupAlive(group) { kill(-group, SIGTERM) }
        process.terminate()
        let deadline = Date().addingTimeInterval(terminationGrace)
        while Date() < deadline,
              process.isRunning || group.map(Self.isGroupAlive) == true {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if let group, Self.isGroupAlive(group) { kill(-group, SIGKILL) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }

    private static func isGroupAlive(_ group: pid_t) -> Bool {
        kill(-group, 0) == 0 || errno == EPERM
    }

    func finishDiagnostics() { diagnostic.finishReading(errors) }
    var diagnosticText: String { diagnostic.text }
}

@MainActor
private final class ManagedLocalServerProcess: LocalServerProcess {
    /// The pre-#1124 contract: TERM, then two seconds for uvicorn to drain
    /// in-flight requests, then KILL.
    static let terminationGrace: TimeInterval = 2
    private let lifecycle: LocalServerProcessLifecycle
    private var terminationTask: Task<Void, Never>?
    init(binary: URL, models: URL, token: String?, onExit: @escaping @MainActor @Sendable (Int32, String) -> Void) throws {
        var environment = ProcessInfo.processInfo.environment
        environment["HF_HOME"] = models.path
        environment["BUGNARRATOR_MANAGED_MODEL"] = "1"
        if let token {
            environment[LocalServerTokenStore.environmentVariable] = token
        }
        let lifecycle = LocalServerProcessLifecycle(
            executable: binary.path,
            arguments: ["--preload"],
            environment: environment,
            terminationGrace: Self.terminationGrace
        )
        self.lifecycle = lifecycle
        let process = lifecycle.process
        process.terminationHandler = { [weak lifecycle] process in
            guard let lifecycle else { return }
            lifecycle.finishDiagnostics()
            let status = process.terminationStatus
            let detail = lifecycle.diagnosticText
            Task { @MainActor in onExit(status, detail) }
        }
        try lifecycle.run()
    }
    func waitForExit() async {
        while lifecycle.process.isRunning {
            try? await Task.sleep(for: .milliseconds(10))
        }
        await terminationTask?.value
    }

    func terminate() {
        guard terminationTask == nil else { return }
        let lifecycle = lifecycle
        terminationTask = Task.detached { lifecycle.terminateAndWait() }
    }
}

/// An instance-scoped transport barrier: test controls never open a real connection.
private final class IsolatedLocalServerURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}
