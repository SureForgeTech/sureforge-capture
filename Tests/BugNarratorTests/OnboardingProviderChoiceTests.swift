import XCTest
@testable import BugNarrator

/// #1504 point 4: the welcome tour's provider step offers a plain choice —
/// free on this Mac, or the user's own OpenAI key — instead of only a link to
/// the settings page.
final class OnboardingProviderChoiceTests: XCTestCase {
    private func snapshot(credential: Bool = false, compatible: Bool = true) -> OnboardingSnapshot {
        OnboardingSnapshot(
            hasUsableAIProviderCredential: credential,
            providerConfigurationIsCompatible: compatible,
            microphoneAuthorized: false,
            hasAnyCaptureHotkeyAssigned: false
        )
    }

    // MARK: - What the step shows

    func testAnInstallWithNoUsableProviderIsOfferedTheChoice() {
        XCTAssertEqual(
            OnboardingFlow.providerStepState(in: snapshot(), providerName: "OpenAI"),
            .chooseProvider
        )
    }

    func testAWorkingProviderIsNamedInstead() {
        XCTAssertEqual(
            OnboardingFlow.providerStepState(in: snapshot(credential: true), providerName: "Local (Parakeet)"),
            .inUse(providerName: "Local (Parakeet)"),
            "Someone who already has a working provider has to see which one is in use."
        )
    }

    func testAProviderThatFailsTheCompatibilityCheckIsNotAWorkingProvider() {
        XCTAssertEqual(
            OnboardingFlow.providerStepState(
                in: snapshot(credential: true, compatible: false),
                providerName: "OpenAI"
            ),
            .chooseProvider,
            "A credential that fails the compatibility check is not a working provider."
        )
    }

    // MARK: - The two choices

    func testTheChoicesAreTheLocalOneAndTheOpenAIOne() {
        XCTAssertEqual(
            OnboardingProviderChoice.allCases.map(\.provider),
            [.parakeetLocal, .openAI]
        )
    }

    func testTheLocalChoiceSaysThatItIsFreeAndStaysOnTheMac() {
        let local = OnboardingProviderChoice.localParakeet

        XCTAssertEqual(local.title, "Free, on this Mac")
        XCTAssertTrue(local.detail.contains("no key"), local.detail)
        XCTAssertTrue(local.detail.contains("nothing is uploaded"), local.detail)
        XCTAssertTrue(local.detail.contains("2.5 GB"), local.detail)
    }

    func testTheOpenAIChoiceSaysWhoBillsForIt() {
        let openAI = OnboardingProviderChoice.openAIKey

        XCTAssertEqual(openAI.title, "Use my OpenAI key")
        XCTAssertTrue(openAI.detail.lowercased().contains("openai"), openAI.detail)
        XCTAssertTrue(openAI.detail.lowercased().contains("bills you"), openAI.detail)
    }

    func testEveryChoiceHasAVoiceOverLabelThatCarriesTheTitleAndThePrice() {
        for choice in OnboardingProviderChoice.allCases {
            XCTAssertTrue(choice.accessibilityLabel.contains(choice.title), choice.accessibilityLabel)
            XCTAssertTrue(choice.accessibilityLabel.contains(choice.detail), choice.accessibilityLabel)
            XCTAssertFalse(choice.accessibilityHint.isEmpty, choice.accessibilityHint)
        }
    }

    // MARK: - Choosing never deletes a saved key

    func testChoosingAnotherProviderKeepsTheKeyTheUserAlreadySaved() {
        let suiteName = "BugNarrator-OnboardingProviderChoice-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        store.aiProvider = .openAI
        store.apiKey = "sk-openai-token"
        store.refreshOpenAISecretForUserInitiatedAccess()

        XCTAssertTrue(
            store.hasSelectedAIProviderCredential,
            "Precondition: an OpenAI key is saved."
        )

        // The two choices the tour offers, applied with the existing setter.
        store.aiProvider = OnboardingProviderChoice.localParakeet.provider
        store.aiProvider = OnboardingProviderChoice.openAIKey.provider

        XCTAssertTrue(
            store.hasSelectedAIProviderCredential,
            "Choosing a provider in the tour must never delete the key the user already saved."
        )
    }
}
