import XCTest
@testable import BugNarrator

/// #1504: the OpenAI key field has to tell a new user how to get a key. The
/// rule is pure, so it is checked here without a window, and the view test
/// below pins that the view asks this rule instead of deciding for itself.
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

    func testTheNoteSaysAChatGPTSubscriptionIsNotAPIUse() {
        let note = AIProviderSetupGuide.subscriptionNote
        XCTAssertTrue(note.contains("ChatGPT"))
        XCTAssertTrue(note.localizedCaseInsensitiveContains("API"))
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
