import XCTest
@testable import BugNarrator

/// #953: a remote plaintext-HTTP endpoint must fail provider readiness, not
/// merely warn. Warning was the prior behavior and nothing consumed it as a
/// gate, so a single mistyped scheme sent the API key and the recording over
/// the network in the clear.
@MainActor
final class RemotePlaintextEndpointReadinessTests: XCTestCase {
    private func makeStore(provider: AIProvider, baseURL: String) -> SettingsStore {
        let store = makeHermeticSettingsStore(suiteNamePrefix: "BugNarrator-PlaintextReadiness")
        store.aiProvider = provider
        store.openAIBaseURL = baseURL
        return store
    }

    private func makeHermeticSettingsStore(suiteNamePrefix: String) -> SettingsStore {
        let suiteName = "\(suiteNamePrefix)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        // Capture only the suite NAME here: addTeardownBlock takes a @Sendable
        // closure and UserDefaults is not Sendable, so capturing `defaults`
        // is a data-race error under strict concurrency.
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suiteName) }

        return makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            launchAtLoginService: MockLaunchAtLoginService()
        )
    }


    func testRemotePlaintextEndpointBlocksReadiness() {
        let store = makeStore(provider: .openAICompatible, baseURL: "http://api.example.com/v1")

        let issue = store.remotePlaintextEndpointIssue
        XCTAssertNotNil(issue, "A remote http:// endpoint must be rejected.")
        XCTAssertEqual(store.aiProviderCompatibilityIssue, issue, "The block must surface as the compatibility issue.")
        XCTAssertFalse(
            store.aiProviderConfigurationIsReady,
            "A refused endpoint must not leave the configuration ready; the compatibility issue asserted above is what the stop and retry boundaries read."
        )
    }

    /// The message has to name the fix, because the user is looking at a field
    /// they believe is correct.
    func testRejectionMessageNamesTheFixAndTheHost() {
        let store = makeStore(provider: .openAICompatible, baseURL: "http://api.example.com/v1")
        let issue = store.remotePlaintextEndpointIssue ?? ""

        XCTAssertTrue(issue.contains("https://"), issue)
        XCTAssertTrue(issue.contains("api.example.com"), issue)
    }

    func testRemotePlaintextBlocksLocalCompatibleProviderToo() {
        let store = makeStore(provider: .localCompatible, baseURL: "http://models.example.net:1234/v1")
        XCTAssertNotNil(
            store.remotePlaintextEndpointIssue,
            "Choosing the Local-Compatible provider does not make a remote host local."
        )
    }

    /// Security precedence: the plaintext block must win over the ordinary
    /// configuration complaints, or the user fixes the model name and ships
    /// their key in the clear anyway.
    func testPlaintextBlockTakesPrecedenceOverModelCompatibilityIssue() {
        let store = makeStore(provider: .localCompatible, baseURL: "http://models.example.net:1234/v1")
        store.preferredModel = "whisper-1"

        XCTAssertEqual(store.aiProviderCompatibilityIssue, store.remotePlaintextEndpointIssue)
    }

    // MARK: - Still allowed (no regression for local providers)

    func testLoopbackAndPrivateHostsRemainAllowed() {
        for baseURL in [
            "http://localhost:1234/v1",
            "http://127.0.0.1:8422",
            "http://192.168.1.50:1234/v1",
            "http://10.0.0.5:8080/v1",
            "http://172.16.4.4:1234/v1"
        ] {
            let store = makeStore(provider: .localCompatible, baseURL: baseURL)
            XCTAssertNil(
                store.remotePlaintextEndpointIssue,
                "\(baseURL) is the local-provider path this feature must not break."
            )
        }
    }

    /// A `.local` name or a single-label name is answered by the network
    /// rather than by the app, and either answer can come from anywhere, so it
    /// is refused for plaintext HTTP even though it looks local.
    func testUnqualifiedLocalNamesAreRefused() {
        for baseURL in [
            "http://lmstudio:1234/v1",
            "http://nas.local:1234/v1",
            "http://myserver.local:8080/v1"
        ] {
            let store = makeStore(provider: .localCompatible, baseURL: baseURL)
            let issue = store.remotePlaintextEndpointIssue

            XCTAssertNotNil(issue, "\(baseURL) must not be trusted for plaintext HTTP.")
            XCTAssertFalse(
                store.aiProviderConfigurationIsReady,
                "\(baseURL) must not be ready: the API key would cross the network in the clear."
            )
            XCTAssertTrue(
                issue?.contains("192.168.1.20") ?? false,
                "The message has to name the fix, because the user is looking at a field they believe is correct: \(issue ?? "")"
            )
        }
    }

    /// The field the user types the URL into and the message that blocks the
    /// request have to describe the same host the same way. The user is
    /// looking at both on the same screen, and two different descriptions of
    /// one host means one of them is wrong.
    func testTheWarningAndTheBlockingIssueDescribeTheSameHostTheSameWay() {
        for baseURL in [
            "http://8.8.8.8/v1",         // a parsed public address
            "http://134744072/v1",       // an address the app cannot parse
            "http://nas.local:8080/v1"   // a name any device on the network can claim
        ] {
            let store = makeStore(provider: .openAICompatible, baseURL: baseURL)

            XCTAssertNotNil(store.aiBaseURLPlaintextWarning, "expected a warning for \(baseURL)")
            XCTAssertNotNil(store.remotePlaintextEndpointIssue, "expected a blocking issue for \(baseURL)")
            XCTAssertEqual(
                store.aiBaseURLPlaintextWarning,
                store.remotePlaintextEndpointIssue,
                "the field and the blocking message have to describe \(baseURL) the same way"
            )
        }
    }

    func testRemoteHTTPSIsAllowed() {
        let store = makeStore(provider: .openAICompatible, baseURL: "https://api.example.com/v1")
        XCTAssertNil(store.remotePlaintextEndpointIssue)
    }

    /// The shipped defaults are themselves `http://localhost`, so an empty
    /// field must never trip the block.
    func testDefaultsAreNotBlocked() {
        for provider in AIProvider.allCases {
            let store = makeStore(provider: provider, baseURL: "")
            XCTAssertNil(
                store.remotePlaintextEndpointIssue,
                "\(provider.rawValue) default base URL must not be rejected."
            )
        }
    }

    /// Parakeet ignores the typed base URL entirely, so a stale value left in
    /// the field must not block it.
    func testParakeetIsUnaffectedByAStaleTypedBaseURL() {
        let store = makeStore(provider: .parakeetLocal, baseURL: "http://api.example.com/v1")
        XCTAssertNil(store.remotePlaintextEndpointIssue)
    }
}
