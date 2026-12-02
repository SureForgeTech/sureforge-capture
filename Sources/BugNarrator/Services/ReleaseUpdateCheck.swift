import Foundation

/// Learning that a newer build exists, without the user going to look (#961).
///
/// Before this, "Check for Updates" opened the releases web page and nothing
/// else existed — no appcast, no launch-time check. An installed user kept
/// their bugs, and any future security fix, until they happened to re-download.
///
/// Deliberately small: a read of the public releases endpoint and a version
/// comparison. No Sparkle, no background polling, no identifiers — the request
/// carries nothing about the user, so the check cannot become telemetry.
struct ReleaseVersion: Comparable, Equatable, CustomStringConvertible {
    let components: [Int]
    let raw: String

    var description: String { raw }

    /// Accepts `1.0.41`, `v1.0.41`, and trailing suffixes like `1.0.41-beta.2`
    /// (the suffix is ignored for ordering — a prerelease of the same numbers
    /// is not treated as newer, which keeps a `-beta` tag from nagging users on
    /// the matching stable build).
    init?(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutPrefix = trimmed.hasPrefix("v") || trimmed.hasPrefix("V")
            ? String(trimmed.dropFirst())
            : trimmed
        let numericPart = withoutPrefix.prefix { $0.isNumber || $0 == "." }
        let parsed = numericPart
            .split(separator: ".", omittingEmptySubsequences: true)
            .compactMap { Int($0) }

        guard !parsed.isEmpty else { return nil }
        components = parsed
        raw = trimmed
    }

    /// Compares the numbers, not the text. `1.0.0` and `v1.0.0` are the same
    /// release; `raw` is kept only so messages echo the tag the user will see.
    static func == (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        let width = max(lhs.components.count, rhs.components.count)
        for index in 0..<width {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }
}

enum ReleaseUpdateOutcome: Equatable {
    case upToDate(current: String)
    case updateAvailable(latest: String, current: String, releaseURL: URL)
    /// The check could not be completed. Never rendered as "up to date" — not
    /// knowing and being current are different answers.
    case undetermined(reason: String)

    /// Which page, if any, the check should open. Kept here rather than in the
    /// controller so the "never dead-ends" rule is a pure, tested decision
    /// instead of a side effect buried next to NSWorkspace.
    ///
    /// - up to date: nothing. The old button launched a browser even when
    ///   there was nothing to do.
    /// - update available: that release.
    /// - undetermined: the releases page, preserving the pre-#961 behavior so
    ///   a failed check still gives the user somewhere to go.
    func urlToOpen(fallback: URL) -> URL? {
        switch self {
        case .upToDate:
            return nil
        case .updateAvailable(_, _, let releaseURL):
            return ExternalWebLinkPolicy.allowedURL(releaseURL) ?? ExternalWebLinkPolicy.allowedURL(fallback)
        case .undetermined:
            return ExternalWebLinkPolicy.allowedURL(fallback)
        }
    }

    var userMessage: String {
        switch self {
        case .upToDate(let current):
            return "SureForge Capture \(current) is the latest release."
        case .updateAvailable(let latest, let current, _):
            return "SureForge Capture \(latest) is available — you are on \(current). Opening the download page."
        case .undetermined(let reason):
            return "SureForge Capture could not check for updates: \(reason)"
        }
    }
}

struct LatestRelease: Equatable {
    let tag: String
    let releaseURL: URL
}

protocol LatestReleaseFeeding: Sendable {
    func latestRelease() async throws -> LatestRelease
}

struct GitHubReleasePayload: Codable, Equatable {
    let tagName: String
    let htmlURL: String
    let draft: Bool
    let prerelease: Bool
    let assets: [GitHubAssetPayload]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }
}

struct GitHubAssetPayload: Codable, Equatable {
    let name: String
    let size: Int64
    let state: String
    let browserDownloadURL: String

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case state
        case browserDownloadURL = "browser_download_url"
    }

    var downloadURL: URL? { URL(string: browserDownloadURL) }
}

/// Reads the repository's published releases and finds the newest app package
/// among them. Unauthenticated and header-free on purpose: no token, no
/// install id, nothing that identifies who asked.
///
/// `releases/latest` used to answer this, and it was wrong twice over: the
/// repository publishes transcription-server and Windows-tester releases
/// whose tags do not parse as versions, so the check answered "could not
/// check for updates" instead of offering a security fix; and a tester
/// release tagged `v1.2.0` would have been offered to every macOS user as an
/// app update (#1265). A release now qualifies by carrying this app's own
/// macOS package — the same shape as the Windows port's checker (#1257) and
/// the transcription-server discovery: no drafts, no prereleases, an uploaded
/// package asset of a sane size behind a trusted download link. The highest
/// version among the qualifying releases is selected — a qualifying release
/// whose tag does not parse as a version is only taken when no parseable one
/// exists — and an incomplete search answers "could not check", never
/// "up to date".
struct GitHubLatestReleaseFeed: LatestReleaseFeeding {
    static let defaultPageSize = 30
    static let defaultMaxPages = 20
    static let defaultSearchDeadline: TimeInterval = 10

    /// The app's macOS package: the stable alias and the versioned build both
    /// start with `BugNarrator-` and end in `-macOS.dmg`. The checksum and
    /// provenance sidecars end elsewhere, and the transcription-server
    /// packages spell the name in lowercase.
    static func isAppPackageAssetName(_ name: String) -> Bool {
        name.hasPrefix("BugNarrator-") && name.hasSuffix("-macOS.dmg")
    }

    /// A release qualifies only if it is published, carries an uploaded app
    /// package of a sane size behind a trusted download link, and its release
    /// page passes the link policy. The trust list for asset URLs is the one
    /// the transcription-server discovery already enforces, so both download
    /// paths agree on what this repository's release assets look like.
    /// The uploaded app package of a sane size behind a trusted download
    /// link — the transcription discovery's trust list, so both download
    /// paths agree on what this repository's release assets look like.
    static func isAppPackageAsset(_ asset: GitHubAssetPayload) -> Bool {
        guard isAppPackageAssetName(asset.name),
              asset.state == "uploaded",
              asset.size > 0,
              asset.size < 1_000_000_000,
              let url = asset.downloadURL else {
            return false
        }
        return LocalTranscriptionManager.trustedAssetURL(url)
    }

    static func qualifiesAsAppRelease(_ payload: GitHubReleasePayload) -> Bool {
        guard !payload.draft, !payload.prerelease else { return false }
        guard payload.assets.contains(where: isAppPackageAsset) else { return false }
        return ExternalWebLinkPolicy.allowedURL(URL(string: payload.htmlURL)) != nil
    }

    /// The highest version among the qualifying releases. A qualifying
    /// release whose tag does not parse as a version is only chosen when no
    /// parseable one exists, so the checker reports the unreadable tag
    /// instead of hiding an app release.
    static func selectAppRelease(from payloads: [GitHubReleasePayload]) -> LatestRelease? {
        var best: (payload: GitHubReleasePayload, version: ReleaseVersion)?
        var unparseable: GitHubReleasePayload?
        for payload in payloads where qualifiesAsAppRelease(payload) {
            if let version = ReleaseVersion(payload.tagName) {
                if let current = best, current.version >= version { continue }
                best = (payload, version)
            } else if unparseable == nil {
                unparseable = payload
            }
        }
        guard let chosen = best?.payload ?? unparseable,
              let releaseURL = ExternalWebLinkPolicy.allowedURL(URL(string: chosen.htmlURL)) else {
            return nil
        }
        return LatestRelease(tag: chosen.tagName, releaseURL: releaseURL)
    }

    private let endpoint: URL
    private let session: URLSession
    private let pageSize: Int
    private let maxPages: Int
    private let searchDeadline: TimeInterval

    init(
        endpoint: URL = URL(string: "https://api.github.com/repos/SureForgeTech/sureforge-capture/releases")!,
        session: URLSession? = nil,
        pageSize: Int = GitHubLatestReleaseFeed.defaultPageSize,
        maxPages: Int = GitHubLatestReleaseFeed.defaultMaxPages,
        searchDeadline: TimeInterval = GitHubLatestReleaseFeed.defaultSearchDeadline
    ) {
        self.endpoint = endpoint
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 10
            self.session = URLSession(configuration: configuration)
        }
        self.pageSize = pageSize
        self.maxPages = maxPages
        self.searchDeadline = searchDeadline
    }

    func latestRelease() async throws -> LatestRelease {
        let deadline = Date().addingTimeInterval(searchDeadline)
        var seen: [GitHubReleasePayload] = []
        for page in 1...maxPages {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else {
                // Bound the whole search, not just each request: never answer
                // "up to date" from a search that did not finish.
                throw AppError.networkFailure
                    .asUpdateCheckFailure("the releases feed search reached its time limit")
            }
            // The deadline applies to the request in flight too, the way the
            // Windows port cancels its search: the page fetch races the
            // remaining time and is cancelled when the time runs out.
            let batch = try await withThrowingTaskGroup(of: [GitHubReleasePayload].self) { group in
                group.addTask { try await self.releasesPage(page: page) }
                group.addTask { () async throws -> [GitHubReleasePayload] in
                    try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                    throw AppError.networkFailure
                        .asUpdateCheckFailure("the releases feed search reached its time limit")
                }
                guard let first = try await group.next() else {
                    throw AppError.networkFailure
                        .asUpdateCheckFailure("the releases feed search reached its time limit")
                }
                group.cancelAll()
                return first
            }
            seen.append(contentsOf: batch)
            if batch.count < pageSize {
                guard let release = Self.selectAppRelease(from: seen) else {
                    throw AppError.networkFailure
                        .asUpdateCheckFailure("the releases feed has no SureForge Capture macOS package")
                }
                return release
            }
        }
        throw AppError.networkFailure
            .asUpdateCheckFailure("the releases feed search reached its page limit")
    }

    private func releasesPage(page: Int) async throws -> [GitHubReleasePayload] {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "per_page", value: String(pageSize)),
            URLQueryItem(name: "page", value: String(page)),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("BugNarrator", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await BoundedHTTPResponseReader.data(for: request, using: session)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw AppError.networkFailure
                .asUpdateCheckFailure("the releases feed answered \(code)")
        }

        return try JSONDecoder().decode([GitHubReleasePayload].self, from: data)
    }
}

extension AppError {
    func asUpdateCheckFailure(_ reason: String) -> AppError {
        .diagnosticsFailure(reason)
    }
}

/// The testable half: everything except opening a browser.
struct ReleaseUpdateChecker {
    private let feed: any LatestReleaseFeeding

    init(feed: any LatestReleaseFeeding = GitHubLatestReleaseFeed()) {
        self.feed = feed
    }

    func check(currentVersion: String) async -> ReleaseUpdateOutcome {
        guard let current = ReleaseVersion(currentVersion) else {
            return .undetermined(reason: "this build does not report a readable version")
        }

        let latest: LatestRelease
        do {
            latest = try await feed.latestRelease()
        } catch let error as AppError {
            return .undetermined(reason: error.errorDescription ?? "the releases feed is unreachable")
        } catch {
            return .undetermined(reason: error.localizedDescription)
        }

        guard let latestVersion = ReleaseVersion(latest.tag) else {
            return .undetermined(reason: "the latest release tag '\(latest.tag)' is not a version")
        }

        guard current < latestVersion else {
            return .upToDate(current: current.raw)
        }

        return .updateAvailable(
            latest: latestVersion.raw,
            current: current.raw,
            releaseURL: latest.releaseURL
        )
    }
}
