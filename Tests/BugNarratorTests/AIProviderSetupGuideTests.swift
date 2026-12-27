import Foundation
import XCTest
@testable import BugNarrator

/// #1504: the OpenAI key field has to tell a new user how to get a key. The
/// rule is pure, so it is checked here without a window, and the view test
/// below pins that the view asks this rule instead of deciding for itself.
@MainActor
final class AIProviderSetupGuideTests: XCTestCase {
    func testGuideIsOnlyForOpenAIWhileNoKeyIsSaved() {
        XCTAssertTrue(
            AIProviderSetupGuide.showsGuide(for: .openAI, hasCredential: false),
            "OpenAI without a key is the one case that needs the guide."
        )
        XCTAssertFalse(
            AIProviderSetupGuide.showsGuide(for: .openAI, hasCredential: true),
            "A saved key means the guide has done its job and must not come back."
        )

        for provider in AIProvider.allCases where provider != .openAI {
            XCTAssertFalse(
                AIProviderSetupGuide.showsGuide(for: provider, hasCredential: false),
                "\(provider.displayName) is not OpenAI, so it must not offer an OpenAI key."
            )
        }
    }

    func testTheKeyLinkIsTheFixedOpenAIAddress() {
        XCTAssertEqual(
            AIProviderSetupGuide.keyCreationURL.absoluteString,
            "https://platform.openai.com/api-keys"
        )
    }

    func testTheStepsSaySignInCreditAndCreateAKey() {
        let steps = AIProviderSetupGuide.steps
        XCTAssertEqual(steps.count, 3, "The guide has three short steps.")

        XCTAssertTrue(steps[0].localizedCaseInsensitiveContains("sign in"))
        XCTAssertTrue(steps[1].localizedCaseInsensitiveContains("credit"))
        XCTAssertTrue(steps[2].localizedCaseInsensitiveContains("key"))
        XCTAssertTrue(steps[2].localizedCaseInsensitiveContains("paste"))
    }

    /// The whole sentence is pinned. A check for "ChatGPT" and one for
    /// "API" would pass "A ChatGPT subscription includes API use.", which says
    /// the opposite of what #1504 asked for.
    func testTheNoteSaysAChatGPTSubscriptionIsNotAPIUse() {
        XCTAssertEqual(
            AIProviderSetupGuide.subscriptionNote,
            "A ChatGPT subscription does not include API use.",
            "The sentence is pinned whole: substrings would not pin its meaning."
        )
    }

    /// A key that is saved in a locked Keychain is still saved. If it looked
    /// missing, the guide would come back and ask for a key the user already
    /// has (#1504).
    func testASavedKeyDoesNotLookMissingWhileTheKeychainIsLocked() throws {
        let suiteName = "BugNarrator-AIProviderSetupGuideTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        keychain.values["BugNarrator.OpenAI::openai-api-key"] = "locked-fixture-key"
        keychain.interactionRequiredKeys = ["BugNarrator.OpenAI::openai-api-key"]

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        store.aiProvider = .openAI

        XCTAssertEqual(
            store.apiKeyPersistenceState,
            .keychainLocked,
            "The Keychain is locked, so the key cannot be read at startup."
        )
        XCTAssertTrue(
            store.hasSelectedAIProviderCredential,
            "The key is saved, so it must not look missing while the Keychain is locked."
        )
        XCTAssertFalse(
            AIProviderSetupGuide.showsGuide(for: .openAI, hasCredential: store.hasSelectedAIProviderCredential),
            "A saved key behind a locked Keychain must not bring the guide back."
        )
    }

    /// The view must ask the shared rule rather than re-deciding "OpenAI only,
    /// no key yet" on its own, so the two cannot drift apart.
    func testTheSettingsViewAsksTheSharedRule() throws {
        let source = try String(
            contentsOf: aiSetupViewURL(),
            encoding: .utf8
        )
        XCTAssertTrue(
            source.contains("AIProviderSetupGuide.showsGuide"),
            "The key field must use the shared rule for showing the guide (#1504)."
        )
    }

    private func aiSetupViewURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BugNarrator/Views/AISetupSectionsView.swift")
    }
}
