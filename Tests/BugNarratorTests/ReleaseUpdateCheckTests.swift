import Foundation
import XCTest
@testable import BugNarrator

/// #961: an installed app must learn a newer release exists without the user
/// going to GitHub to look. "Check for Updates" previously just opened a web
/// page, so every installed user kept their bugs until they happened to
/// re-download.
final class ReleaseUpdateCheckTests: XCTestCase {
    private struct StubFeed: LatestReleaseFeeding {
        let result: Result<LatestRelease, Error>

        func latestRelease() async throws -> LatestRelease {
            try result.get()
        }
    }

    private struct StubError: Error, LocalizedError {
        let errorDescription: String? = "the network is down"
    }

    private func release(_ tag: String) -> LatestRelease {
        LatestRelease(tag: tag, releaseURL: URL(string: "https://example.com/releases/\(tag)")!)
    }

    private func check(current: String, feed: Result<LatestRelease, Error>) async -> ReleaseUpdateOutcome {
        await ReleaseUpdateChecker(feed: StubFeed(result: feed)).check(currentVersion: current)
    }

    // MARK: - Version ordering

    func testUntrustedReleaseLinkCannotLaunchAnApplication() {
        for text in ["file:///tmp/fixture.command", "custom-app://run", "https://user:password@example.com/release"] {
            let outcome = ReleaseUpdateOutcome.updateAvailable(
                latest: "2.0", current: "1.0", releaseURL: URL(string: text)!
            )
            XCTAssertEqual(outcome.urlToOpen(fallback: BugNarratorLinks.releases), BugNarratorLinks.releases)
            XCTAssertNil(outcome.urlToOpen(fallback: URL(string: "file:///tmp/fixture")!))
        }
    }

    func testVersionOrderingHandlesTagPrefixAndUnevenComponentCounts() {
        XCTAssertLessThan(ReleaseVersion("1.0.41")!, ReleaseVersion("v1.0.42")!)
        XCTAssertLessThan(ReleaseVersion("1.0.9")!, ReleaseVersion("1.0.10")!, "String comparison would get this backwards.")
        XCTAssertLessThan(ReleaseVersion("1.0")!, ReleaseVersion("1.0.1")!)
        XCTAssertEqual(ReleaseVersion("1.0.0")!, ReleaseVersion("v1.0.0")!)
        XCTAssertLessThan(ReleaseVersion("1.2.0")!, ReleaseVersion("1.10.0")!)
    }

    func testUnparseableVersionsAreRejectedRatherThanCoercedToZero() {
        XCTAssertNil(ReleaseVersion(""))
        XCTAssertNil(ReleaseVersion("nightly"))
        XCTAssertNotNil(ReleaseVersion("1.0.41-beta.2"), "A suffixed tag still has a usable numeric prefix.")
    }

    /// A prerelease of the same numbers must not read as newer, or a `-beta`
    /// tag would nag every user on the matching stable build.
    func testPrereleaseOfTheSameNumbersIsNotNewer() async {
        let outcome = await check(current: "1.0.42", feed: .success(release("v1.0.42-beta.1")))
        XCTAssertEqual(outcome, .upToDate(current: "1.0.42"))
    }

    // MARK: - Outcomes

    func testNewerReleaseIsReportedWithBothVersionsAndADownloadLink() async {
        let outcome = await check(current: "1.0.41", feed: .success(release("v1.0.42")))

        guard case .updateAvailable(let latest, let current, let url) = outcome else {
            return XCTFail("Expected an available update, got \(outcome)")
        }
        XCTAssertEqual(latest, "v1.0.42")
        XCTAssertEqual(current, "1.0.41")
        XCTAssertEqual(url, URL(string: "https://example.com/releases/v1.0.42")!)
        XCTAssertTrue(outcome.userMessage.contains("1.0.41"), outcome.userMessage)
    }

    func testCurrentBuildReportsUpToDate() async {
        let outcome = await check(current: "1.0.42", feed: .success(release("v1.0.42")))
        XCTAssertEqual(outcome, .upToDate(current: "1.0.42"))
    }

    /// Running ahead of the published release (a local build) is not an update.
    func testBuildNewerThanTheFeedIsNotOfferedADowngrade() async {
        let outcome = await check(current: "1.1.0", feed: .success(release("v1.0.42")))
        XCTAssertEqual(outcome, .upToDate(current: "1.1.0"))
    }

    /// The distinction that matters: a failed check is "we do not know", never
    /// "you are current". Reporting up-to-date on a network error would tell a
    /// user with a security fix waiting that they have nothing to do.
    func testUnreachableFeedIsUndeterminedNotUpToDate() async {
        let outcome = await check(current: "1.0.41", feed: .failure(StubError()))

        guard case .undetermined(let reason) = outcome else {
            return XCTFail("Expected undetermined, got \(outcome)")
        }
        XCTAssertTrue(reason.contains("network"), reason)
    }

    // MARK: - What the button opens

    private var fallback: URL { BugNarratorLinks.releases }

    /// The guarantee the pre-#961 behavior provided: the button never
    /// dead-ends. A check that cannot complete still opens the releases page.
    func testFailedCheckStillOffersTheReleasesPage() async {
        let outcome = await check(current: "1.0.41", feed: .failure(StubError()))
        XCTAssertEqual(outcome.urlToOpen(fallback: fallback), fallback)
        XCTAssertTrue(outcome.userMessage.contains("could not check"), outcome.userMessage)
    }

    func testAvailableUpdateOpensThatReleaseNotTheGenericPage() async {
        let outcome = await check(current: "1.0.41", feed: .success(release("v1.0.42")))
        XCTAssertEqual(
            outcome.urlToOpen(fallback: fallback),
            URL(string: "https://example.com/releases/v1.0.42")!
        )
    }

    /// Nothing opens when there is nothing to do — the old button launched a
    /// browser even on the latest build.
    func testUpToDateOpensNothing() async {
        let outcome = await check(current: "1.0.41", feed: .success(release("v1.0.41")))
        XCTAssertNil(outcome.urlToOpen(fallback: fallback))
        XCTAssertEqual(outcome.userMessage, "SureForge Capture 1.0.41 is the latest release.")
    }

    func testUnparseableTagIsUndetermined() async {
        let outcome = await check(current: "1.0.41", feed: .success(release("nightly")))

        guard case .undetermined = outcome else {
            return XCTFail("Expected undetermined, got \(outcome)")
        }
    }

    // MARK: - Release selection (#1265)

    private func asset(
        _ name: String,
        size: Int64 = 200_000_000,
        state: String = "uploaded",
        url: String? = nil
    ) -> GitHubAssetPayload {
        GitHubAssetPayload(
            name: name,
            size: size,
            state: state,
            browserDownloadURL: url
                ?? "https://github.com/SureForgeTech/sureforge-capture/releases/download/v1.1.2/\(name)"
        )
    }

    private func payload(
        tag: String,
        assets: [GitHubAssetPayload],
        draft: Bool = false,
        prerelease: Bool = false
    ) -> GitHubReleasePayload {
        GitHubReleasePayload(
            tagName: tag,
            htmlURL: "https://github.com/SureForgeTech/sureforge-capture/releases/tag/\(tag)",
            draft: draft,
            prerelease: prerelease,
            assets: assets
        )
    }

    /// #1265: the app's own macOS package is what makes a release an app
    /// release. The repository publishes transcription-server and
    /// Windows-tester releases; a tester release tagged v1.2.0 must not be
    /// offered to macOS users as an app update, and a release whose only
    /// packages are transcription ones must not end the search.
    func testTheAppPackageIsWhatMakesAReleaseAnAppRelease() {
        let feed = [
            payload(tag: "transcription-windows-v1.0.0", assets: [
                asset("bugnarrator-transcription-windows-amd64.zip"),
                asset("bugnarrator-transcription-windows-amd64.zip.sha256", size: 300),
            ]),
            payload(tag: "windows-tester-v0.1.0", assets: [
                asset("BugNarrator-windows-tester-win-x64.zip"),
            ]),
            payload(tag: "v1.2.0", assets: [
                asset("BugNarrator-windows-win-x64.zip"),
                asset("BugNarrator-windows-win-arm64.zip"),
            ]),
            payload(tag: "v1.1.2", assets: [
                asset("BugNarrator-v1.1.2-macOS.dmg"),
                asset("BugNarrator-v1.1.2-macOS.dmg.sha256", size: 320),
            ]),
        ]

        XCTAssertEqual(
            GitHubLatestReleaseFeed.selectAppRelease(from: feed)?.tag,
            "v1.1.2",
            "the release carrying the macOS package is the app release, whatever else the newer tags claim"
        )
    }

    func testDraftAndPrereleaseAppReleasesDoNotQualify() {
        let feed = [
            payload(tag: "v1.3.0", assets: [asset("BugNarrator-v1.3.0-macOS.dmg")], draft: true),
            payload(tag: "v1.2.0", assets: [asset("BugNarrator-v1.2.0-macOS.dmg")], prerelease: true),
            payload(tag: "v1.1.2", assets: [asset("BugNarrator-v1.1.2-macOS.dmg")]),
        ]

        XCTAssertEqual(GitHubLatestReleaseFeed.selectAppRelease(from: feed)?.tag, "v1.1.2")
    }

    func testTheStablePackageAliasQualifiesAReleaseToo() {
        let feed = [
            payload(tag: "v1.1.2", assets: [asset("BugNarrator-macOS.dmg")]),
        ]

        XCTAssertEqual(GitHubLatestReleaseFeed.selectAppRelease(from: feed)?.tag, "v1.1.2")
    }

    func testSidecarFilesAloneDoNotQualifyARelease() {
        let feed = [
            payload(tag: "v1.1.2", assets: [
                asset("BugNarrator-v1.1.2-macOS.dmg.sha256", size: 320),
                asset("BugNarrator-v1.1.2-macOS.dmg.provenance.txt", size: 512),
            ]),
        ]

        XCTAssertNil(GitHubLatestReleaseFeed.selectAppRelease(from: feed))
    }

    func testPackageSizeCapsAreEnforced() {
        let empty = [payload(tag: "v1.1.2", assets: [asset("BugNarrator-v1.1.2-macOS.dmg", size: 0)])]
        let huge = [payload(tag: "v1.1.2", assets: [asset("BugNarrator-v1.1.2-macOS.dmg", size: 1_000_000_000)])]

        XCTAssertNil(GitHubLatestReleaseFeed.selectAppRelease(from: empty))
        XCTAssertNil(GitHubLatestReleaseFeed.selectAppRelease(from: huge))
    }

    func testAnUntrustedAssetLinkDisqualifiesTheRelease() {
        let feed = [
            payload(tag: "v1.1.2", assets: [
                asset(
                    "BugNarrator-v1.1.2-macOS.dmg",
                    url: "https://evil.example/downloads/BugNarrator-v1.1.2-macOS.dmg"
                ),
            ]),
        ]

        XCTAssertNil(GitHubLatestReleaseFeed.selectAppRelease(from: feed))
    }

    func testAnUnfinishedUploadDoesNotQualify() {
        let feed = [
            payload(tag: "v1.1.2", assets: [asset("BugNarrator-v1.1.2-macOS.dmg", state: "starter")]),
        ]

        XCTAssertNil(GitHubLatestReleaseFeed.selectAppRelease(from: feed))
    }

    func testTheHighestAppVersionWinsRegardlessOfListOrder() {
        let feed = [
            payload(tag: "v1.1.1", assets: [asset("BugNarrator-v1.1.1-macOS.dmg")]),
            payload(tag: "v1.10.0", assets: [asset("BugNarrator-v1.10.0-macOS.dmg")]),
            payload(tag: "v1.9.0", assets: [asset("BugNarrator-v1.9.0-macOS.dmg")]),
        ]

        XCTAssertEqual(GitHubLatestReleaseFeed.selectAppRelease(from: feed)?.tag, "v1.10.0")
    }

    func testAQualifyingReleaseWithAnUnreadableTagIsReportedNotHidden() {
        let feed = [
            payload(tag: "mystery-build", assets: [asset("BugNarrator-macOS.dmg")]),
        ]

        XCTAssertEqual(
            GitHubLatestReleaseFeed.selectAppRelease(from: feed)?.tag,
            "mystery-build",
            "the selection must not hide the release; the checker reports its unreadable tag as 'could not check' (pinned at the checker level by testUnparseableTagIsUndetermined)"
        )
    }

    func testNoAppPackageYieldsNothing() {
        let feed = [
            payload(tag: "transcription-windows-v1.0.0", assets: [asset("bugnarrator-transcription-windows-amd64.zip")]),
        ]

        XCTAssertNil(GitHubLatestReleaseFeed.selectAppRelease(from: feed))
    }

    // MARK: - The bounded release search (#1265)

    private func stubbedFeed(pageSize: Int, maxPages: Int) -> GitHubLatestReleaseFeed {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseFeedStubProtocol.self]
        return GitHubLatestReleaseFeed(
            session: URLSession(configuration: configuration),
            pageSize: pageSize,
            maxPages: maxPages,
            searchDeadline: 10
        )
    }

    private func pageJSON(_ releases: [GitHubReleasePayload]) throws -> Data {
        try JSONEncoder().encode(releases)
    }

    func testTheSearchPagesPastFullPagesOfUnrelatedReleases() async throws {
        let pageOne = try pageJSON([
            payload(tag: "transcription-windows-v1.0.0", assets: [asset("bugnarrator-transcription-windows-amd64.zip")]),
            payload(tag: "windows-tester-v0.1.0", assets: [asset("BugNarrator-windows-tester-win-x64.zip")]),
        ])
        let pageTwo = try pageJSON([
            payload(tag: "v1.1.2", assets: [asset("BugNarrator-v1.1.2-macOS.dmg")]),
        ])
        ReleaseFeedStubProtocol.statusCode = 200
        ReleaseFeedStubProtocol.pages = [1: pageOne, 2: pageTwo]

        let release = try await stubbedFeed(pageSize: 2, maxPages: 2).latestRelease()
        XCTAssertEqual(release.tag, "v1.1.2")
    }

    func testACompletedSearchWithNoAppPackageIsUndeterminedNotUpToDate() async throws {
        // The last page is short but full of non-qualifying releases: the
        // search completes having SEEN releases, and still must not invent
        // an app release out of them.
        let pageOne = try pageJSON([
            payload(tag: "transcription-windows-v1.0.0", assets: [asset("bugnarrator-transcription-windows-amd64.zip")]),
        ])
        ReleaseFeedStubProtocol.statusCode = 200
        ReleaseFeedStubProtocol.pages = [1: pageOne]

        let feed = stubbedFeed(pageSize: 2, maxPages: 2)
        let outcome = await ReleaseUpdateChecker(feed: feed).check(currentVersion: "1.1.2")
        guard case .undetermined = outcome else {
            return XCTFail("Expected undetermined, got \(outcome)")
        }
    }

    func testASearchThatReachesItsPageLimitIsUndeterminedNotUpToDate() async throws {
        let pageOne = try pageJSON([payload(tag: "windows-tester-v0.1.0", assets: [asset("BugNarrator-windows-tester-win-x64.zip")])])
        let pageTwo = try pageJSON([payload(tag: "transcription-windows-v1.0.0", assets: [asset("bugnarrator-transcription-windows-amd64.zip")])])
        ReleaseFeedStubProtocol.statusCode = 200
        ReleaseFeedStubProtocol.pages = [1: pageOne, 2: pageTwo]

        let feed = stubbedFeed(pageSize: 1, maxPages: 2)
        let outcome = await ReleaseUpdateChecker(feed: feed).check(currentVersion: "1.1.2")
        guard case .undetermined = outcome else {
            return XCTFail("Expected undetermined, got \(outcome)")
        }
    }

    func testAFeedFailureIsUndeterminedNotUpToDate() async {
        ReleaseFeedStubProtocol.statusCode = 500
        ReleaseFeedStubProtocol.pages = [:]

        let feed = stubbedFeed(pageSize: 2, maxPages: 2)
        let outcome = await ReleaseUpdateChecker(feed: feed).check(currentVersion: "1.1.2")
        guard case .undetermined = outcome else {
            return XCTFail("Expected undetermined, got \(outcome)")
        }
    }

    func testASearchThatRunsOutOfTimeIsUndeterminedNotUpToDate() async throws {
        let pageOne = try pageJSON([payload(tag: "v1.1.2", assets: [asset("BugNarrator-v1.1.2-macOS.dmg")])])
        ReleaseFeedStubProtocol.statusCode = 200
        ReleaseFeedStubProtocol.delaySeconds = 0.5
        ReleaseFeedStubProtocol.pages = [1: pageOne]
        defer { ReleaseFeedStubProtocol.delaySeconds = 0 }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseFeedStubProtocol.self]
        let feed = GitHubLatestReleaseFeed(
            session: URLSession(configuration: configuration),
            pageSize: 2,
            maxPages: 2,
            searchDeadline: 0.1
        )
        let outcome = await ReleaseUpdateChecker(feed: feed).check(currentVersion: "1.1.2")
        guard case .undetermined = outcome else {
            return XCTFail("Expected undetermined when the search runs out of time, got \(outcome)")
        }
    }
}

/// Serves canned release pages per requested page number. The static state is
/// marked the way `MockURLProtocol` marks its own: Swift 6 rejects bare shared
/// mutable statics.
private final class ReleaseFeedStubProtocol: URLProtocol {
    nonisolated(unsafe) static var pages: [Int: Data] = [:]
    nonisolated(unsafe) static var statusCode = 200
    nonisolated(unsafe) static var delaySeconds: TimeInterval = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if Self.delaySeconds > 0 {
            Thread.sleep(forTimeInterval: Self.delaySeconds)
        }
        let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "page" })?
            .value
            .flatMap(Int.init) ?? 1
        let body = Self.pages[page] ?? Data("[]".utf8)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: Self.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Length": "\(body.count)"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if (200...299).contains(Self.statusCode) {
            client?.urlProtocol(self, didLoad: body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
