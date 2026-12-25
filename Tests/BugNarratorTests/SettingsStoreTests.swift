import AppKit
import Combine
import XCTest
@testable import BugNarrator

final class SettingsStoreTests: XCTestCase {
    func testIsolatedSettingsFactoryNeverStartsHealthRequests() async throws {
        let name = "BugNarrator-IsolatedFactory-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer {
            defaults.removePersistentDomain(forName: name)
            MockURLProtocol.requestHandler = nil
        }
        let session = makeMockURLSession()
        defer { session.invalidateAndCancel() }
        // Positive control: this session intercepts requests without changing the
        // app host's shared session or observing unrelated background traffic.
        MockURLProtocol.requestHandler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("intercepted".utf8))
        }
        let (control, _) = try await session.data(from: URL(string: "http://127.0.0.1:9999/health")!)
        XCTAssertEqual(String(decoding: control, as: UTF8.self), "intercepted")
        let request = expectation(description: "No health requests from isolated store")
        request.isInverted = true
        MockURLProtocol.requestHandler = { _ in
            request.fulfill()
            throw URLError(.notConnectedToInternet)
        }
        let store = makeIsolatedSettingsStore(defaults: defaults, localProviderSession: session)
        XCTAssertEqual(store.aiProvider, .parakeetLocal)
        XCTAssertEqual(store.currentLocalProviderReachability(), .unreachable)
        store.openAIBaseURL = "http://127.0.0.1:9999"
        XCTAssertEqual(store.currentLocalProviderReachability(), .unreachable)
        await fulfillment(of: [request], timeout: 0.1)
    }

    func testUntaggedCredentialCannotBeClaimedByCompatibleProvider() {
        for locked in [false, true] {
            let name = "BugNarrator-CredentialOwnership-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            defaults.set(AIProvider.openAICompatible.rawValue, forKey: "settings.aiProvider")
            let keychain = MockKeychainService()
            let key = "BugNarrator.OpenAI::openai-api-key"
            keychain.values[key] = "legacy-openai-key"
            if locked { keychain.interactionRequiredKeys = [key] }
            let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain,
                                      localProviderReachabilityProbe: { _ in false })

            XCTAssertFalse(store.aiProviderCredentialIsAvailableForCurrentProvider(allowsLegacyOpenAICredential: false))
            XCTAssertNil(store.aiProviderCredentialForUserInitiatedAccess())
            XCTAssertNil(defaults.string(forKey: "settings.aiProviderCredentialProvider"))
            XCTAssertFalse(keychain.readRequests.contains { $0.allowInteraction })

            store.aiProvider = .openAI
            XCTAssertEqual(store.aiProviderCredentialForUserInitiatedAccess(), "legacy-openai-key")
            store.aiProvider = .openAICompatible
            XCTAssertNil(store.aiProviderCredentialForUserInitiatedAccess())
        }
    }

    func testLegacyProfileWithoutProviderPreservesOpenAIAndExtraction() {
        let name = "BugNarrator-LegacyProvider-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "settings.didMigrateLegacyBuiltInHotkeys")
        defaults.set(true, forKey: "settings.autoExtractIssues")
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService(),
                                  localProviderReachabilityProbe: { _ in false })
        XCTAssertEqual(store.aiProvider, .openAI)
        XCTAssertEqual(store.preferredModel, "whisper-1")
        XCTAssertTrue(store.autoExtractIssues)
        XCTAssertEqual(defaults.string(forKey: "settings.aiProvider"), AIProvider.openAI.rawValue)
    }

    func testFreshProviderChoiceRemainsLocalAcrossLaunches() {
        let name = "BugNarrator-FreshProvider-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let first = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService(),
                                  localProviderReachabilityProbe: { _ in false })
        XCTAssertEqual(first.aiProvider, .parakeetLocal)
        let second = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService(),
                                   localProviderReachabilityProbe: { _ in false })
        XCTAssertEqual(second.aiProvider, .parakeetLocal)
    }

    func testDefaultLegacyDefaultsDomainsOnlyIncludeSessionMic() {
        XCTAssertEqual(
            SettingsStore.defaultLegacyDefaultsDomains,
            ["com.abdenterprises.sessionmic"]
        )
    }

    func testShouldAutoShowChangelogDefersOnBrandNewInstall() {
        let suiteName = "BugNarrator-ChangelogAutoShow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        // Brand-new install: no recorded version, no existing user state -> defer to onboarding.
        XCTAssertFalse(store.shouldAutoShowChangelog(currentVersion: "1.0.40", hasExistingUserState: false))
        // Upgrade from a pre-feature version (existing sessions, no recorded version) -> show once.
        XCTAssertTrue(store.shouldAutoShowChangelog(currentVersion: "1.0.40", hasExistingUserState: true))
    }

    func testShouldAutoShowChangelogTracksVersionAndOptOut() {
        let suiteName = "BugNarrator-ChangelogAutoShow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        store.markChangelogShown(version: "1.0.40")
        // Same version after shown -> no re-show.
        XCTAssertFalse(store.shouldAutoShowChangelog(currentVersion: "1.0.40", hasExistingUserState: true))
        // New version -> show again.
        XCTAssertTrue(store.shouldAutoShowChangelog(currentVersion: "1.0.41", hasExistingUserState: true))

        // Opt-out suppresses all auto-shows regardless of version.
        store.autoShowChangelogOnUpdate = false
        XCTAssertFalse(store.shouldAutoShowChangelog(currentVersion: "1.0.41", hasExistingUserState: true))
    }

    func testAutoShowChangelogPreferencePersists() {
        let suiteName = "BugNarrator-ChangelogAutoShowPersist-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertTrue(first.autoShowChangelogOnUpdate)
        first.autoShowChangelogOnUpdate = false

        let second = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertFalse(second.autoShowChangelogOnUpdate)
    }

    func testSuggestedShortcutAvailableWhenUnassignedAndHiddenWhenTaken() {
        let suiteName = "BugNarrator-HotkeySuggestion-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        // On a fresh install every row is empty, so each action offers its suggestion.
        let startSuggestion = store.suggestedShortcutIfAvailable(for: .startRecording)
        XCTAssertEqual(startSuggestion, HotkeyAction.startRecording.suggestedShortcut)

        // Assigning Start's suggested shortcut to Stop must hide it from Start.
        if let suggestion = HotkeyAction.startRecording.suggestedShortcut {
            store.stopRecordingHotkeyShortcut = suggestion
            XCTAssertNil(store.suggestedShortcutIfAvailable(for: .startRecording))
        }

        // An action that already has a binding still computes its own suggestion
        // availability independent of its current value; once Start is bound it
        // is no longer "empty" — the row gate (`!isEnabled`) handles that in the view.
        store.startRecordingHotkeyShortcut = .disabled
        XCTAssertNotNil(store.suggestedShortcutIfAvailable(for: .captureScreenshot))
    }

    func testSystemAudioExplainerGating() {
        let suiteName = "BugNarrator-SystemAudioExplainer-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        // Microphone-only never shows the explainer.
        XCTAssertFalse(store.shouldShowSystemAudioExplainer(for: .microphone, acknowledged: false))
        // System-audio sources show it on the first, un-acknowledged attempt.
        XCTAssertTrue(store.shouldShowSystemAudioExplainer(for: .systemAudio, acknowledged: false))
        XCTAssertTrue(store.shouldShowSystemAudioExplainer(for: .microphoneAndSystemAudio, acknowledged: false))
        // Once acknowledged for this attempt, it does not re-show (prevents a loop).
        XCTAssertFalse(store.shouldShowSystemAudioExplainer(for: .systemAudio, acknowledged: true))
        // Suppressing it persists and disables future shows.
        store.suppressSystemAudioExplainer = true
        XCTAssertFalse(store.shouldShowSystemAudioExplainer(for: .systemAudio, acknowledged: false))

        let reloaded = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertTrue(reloaded.suppressSystemAudioExplainer)
    }

    func testFirstLaunchStartsWithAllHotkeysDisabled() {
        let suiteName = "BugNarrator-SettingsNoHotkeyDefaultsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            localProviderReachabilityProbe: { _ in false }
        )

        XCTAssertEqual(store.aiProvider, .parakeetLocal)
        XCTAssertEqual(store.startRecordingHotkeyShortcut, .disabled)
        XCTAssertEqual(store.stopRecordingHotkeyShortcut, .disabled)
        XCTAssertEqual(store.screenshotHotkeyShortcut, .disabled)
        XCTAssertEqual(store.jiraIssueType, "")
        XCTAssertEqual(store.languageHint, "en")
        XCTAssertEqual(store.transcriptionRequest.languageHint, "en")
        XCTAssertFalse(store.systemAudioCaptureEnabled)
        XCTAssertEqual(store.recordingAudioSource, .microphone)
        XCTAssertFalse(store.hasAcceptedSystemAudioRecordingConsent)
    }

    func testClearedLanguageHintPersistsAsNoLanguageHint() {
        let suiteName = "BugNarrator-SettingsClearedLanguageHintTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let firstStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertEqual(firstStore.languageHint, "en")
        firstStore.languageHint = ""

        let secondStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertEqual(secondStore.languageHint, "")
        XCTAssertNil(secondStore.transcriptionRequest.languageHint)
    }

    func testSettingsPersistAcrossReloads() {
        let suiteName = "BugNarrator-SettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let launchAtLoginService = MockLaunchAtLoginService()
        let firstStore = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: keychain,
            launchAtLoginService: launchAtLoginService
        )
        firstStore.apiKey = "persisted-api-key"
        firstStore.aiProvider = .localCompatible
        firstStore.openAIBaseURL = "http://localhost:1234/v1"
        firstStore.preferredModel = "whisper-1"
        firstStore.languageHint = "en"
        firstStore.transcriptionPrompt = "Focus on bugs."
        firstStore.issueExtractionModel = "gpt-4.1-mini"
        firstStore.autoCopyTranscript = false
        firstStore.autoSaveTranscript = false
        firstStore.autoExtractIssues = true
        firstStore.systemAudioCaptureEnabled = true
        firstStore.recordingAudioSource = .microphoneAndSystemAudio
        firstStore.hasAcceptedSystemAudioRecordingConsent = true
        firstStore.openAtStartup = true
        firstStore.debugMode = true
        firstStore.startRecordingHotkeyShortcut = HotkeyShortcut(
            keyCode: 1,
            modifiers: NSEvent.ModifierFlags.command.union(.shift).rawValue
        )
        firstStore.stopRecordingHotkeyShortcut = HotkeyShortcut(
            keyCode: 3,
            modifiers: NSEvent.ModifierFlags.command.union(.option).rawValue
        )
        firstStore.screenshotHotkeyShortcut = HotkeyShortcut(
            keyCode: 1,
            modifiers: NSEvent.ModifierFlags.command.union(.option).union(.control).rawValue
        )
        firstStore.githubToken = "fixture-github-token"
        firstStore.githubRepositoryOwner = "acme"
        firstStore.githubRepositoryName = "bugnarrator"
        firstStore.githubRepositoryID = "R_kgDOFixture"
        firstStore.githubDefaultLabels = "bug,triage"
        firstStore.jiraBaseURL = "acme.atlassian.net"
        firstStore.jiraEmail = "you@example.com"
        firstStore.jiraAPIToken = "fixture-jira-token"
        firstStore.jiraProjectKey = "FM"
        firstStore.jiraProjectID = "10000"
        firstStore.jiraIssueType = "Task"
        firstStore.jiraIssueTypeID = "10001"
        firstStore.refreshOpenAISecretForUserInitiatedAccess()
        firstStore.refreshExportSecretsForUserInitiatedAccess()

        let secondStore = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: keychain,
            launchAtLoginService: launchAtLoginService
        )

        XCTAssertEqual(secondStore.apiKey, "")
        XCTAssertEqual(secondStore.openAIAPIKeyForUserInitiatedAccess(), "persisted-api-key")
        XCTAssertEqual(secondStore.aiProvider, .localCompatible)
        XCTAssertEqual(secondStore.openAIBaseURL, "http://localhost:1234/v1")
        XCTAssertEqual(secondStore.preferredModel, "whisper-1")
        XCTAssertEqual(secondStore.languageHint, "en")
        XCTAssertEqual(secondStore.transcriptionPrompt, "Focus on bugs.")
        XCTAssertEqual(secondStore.issueExtractionModel, "gpt-4.1-mini")
        XCTAssertFalse(secondStore.autoCopyTranscript)
        XCTAssertFalse(secondStore.autoSaveTranscript)
        XCTAssertTrue(secondStore.autoExtractIssues)
        XCTAssertTrue(secondStore.systemAudioCaptureEnabled)
        XCTAssertEqual(secondStore.recordingAudioSource, .microphoneAndSystemAudio)
        XCTAssertTrue(secondStore.hasAcceptedSystemAudioRecordingConsent)
        XCTAssertTrue(secondStore.openAtStartup)
        XCTAssertTrue(secondStore.debugMode)
        XCTAssertEqual(secondStore.startRecordingHotkeyShortcut.keyCode, 1)
        XCTAssertEqual(
            secondStore.startRecordingHotkeyShortcut.modifiers,
            NSEvent.ModifierFlags.command.union(.shift).rawValue
        )
        XCTAssertEqual(secondStore.stopRecordingHotkeyShortcut.keyCode, 3)
        XCTAssertEqual(
            secondStore.stopRecordingHotkeyShortcut.modifiers,
            NSEvent.ModifierFlags.command.union(.option).rawValue
        )
        XCTAssertEqual(secondStore.screenshotHotkeyShortcut.keyCode, 1)
        XCTAssertEqual(
            secondStore.screenshotHotkeyShortcut.modifiers,
            NSEvent.ModifierFlags.command.union(.option).union(.control).rawValue
        )
        XCTAssertEqual(secondStore.githubToken, "fixture-github-token")
        XCTAssertEqual(secondStore.githubRepositoryOwner, "acme")
        XCTAssertEqual(secondStore.githubRepositoryName, "bugnarrator")
        XCTAssertEqual(secondStore.githubRepositoryID, "R_kgDOFixture")
        XCTAssertEqual(secondStore.githubDefaultLabelsList, ["bug", "triage"])
        XCTAssertEqual(secondStore.jiraBaseURL, "acme.atlassian.net")
        XCTAssertEqual(secondStore.jiraEmail, "you@example.com")
        XCTAssertEqual(secondStore.jiraAPIToken, "fixture-jira-token")
        XCTAssertEqual(secondStore.jiraProjectKey, "FM")
        XCTAssertEqual(secondStore.jiraProjectID, "10000")
        XCTAssertEqual(secondStore.jiraIssueType, "Task")
        XCTAssertEqual(secondStore.jiraIssueTypeID, "10001")
    }

    func testAPIKeyStaysOutOfUserDefaultsWhenKeychainSucceeds() {
        let suiteName = "BugNarrator-SettingsNoDefaultsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        store.apiKey = "saved-in-keychain"

        XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.localizedCaseInsensitiveContains("apikey") })
        XCTAssertEqual(store.apiKeyPersistenceState, .pendingSave)
        XCTAssertTrue(keychain.values.isEmpty)

        store.refreshOpenAISecretForUserInitiatedAccess()

        XCTAssertEqual(store.apiKeyPersistenceState, .keychain)
    }

    func testRemovingAPIKeyReportsKeychainStillPresentWhenDeleteFails() {
        let suiteName = "BugNarrator-SettingsDeleteFailTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        store.apiKey = "saved-in-keychain"
        store.refreshOpenAISecretForUserInitiatedAccess()
        XCTAssertEqual(store.apiKeyPersistenceState, .keychain)
        XCTAssertFalse(keychain.values.isEmpty)

        // The Keychain delete fails (e.g. errSecInteractionNotAllowed). The
        // secret is therefore still resident and must not be reported cleared.
        keychain.deleteError = KeychainError.unhandledStatus(-25308)
        store.removeAPIKey()

        XCTAssertEqual(store.apiKeyPersistenceState, .keychain)
        XCTAssertFalse(keychain.values.isEmpty)
    }

    func testJiraEmailStaysOutOfUserDefaultsWhenKeychainSucceeds() {
        let suiteName = "BugNarrator-SettingsJiraEmailNoDefaultsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        store.jiraEmail = "secure@example.com"

        XCTAssertNil(defaults.string(forKey: "settings.jiraEmail"))
        XCTAssertEqual(store.jiraEmailPersistenceState, .pendingSave)
        XCTAssertTrue(keychain.values.isEmpty)

        store.refreshExportSecretsForUserInitiatedAccess()

        XCTAssertEqual(store.jiraEmailPersistenceState, .keychain)
        XCTAssertEqual(
            keychain.values["BugNarrator.Jira::jira-email"],
            "secure@example.com"
        )
    }

    func testAPIKeyFallsBackToSessionOnlyWhenKeychainWriteFails() {
        let suiteName = "BugNarrator-SettingsFallbackTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        keychain.setError = AppError.storageFailure("Keychain unavailable")

        let firstStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        firstStore.apiKey = "fallback-key"
        firstStore.refreshOpenAISecretForUserInitiatedAccess()

        let secondStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)

        XCTAssertEqual(firstStore.apiKeyPersistenceState, .sessionOnly)
        XCTAssertEqual(secondStore.apiKey, "")
    }

    func testMaskedAPIKeyOnlyExposesSuffix() {
        let suiteName = "BugNarrator-SettingsMaskTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.apiKey = "fixture-openai-key-1234"

        XCTAssertEqual(store.maskedAPIKey, "••••••••1234")
    }

    func testOpenAIBaseURLNormalizesEnterpriseEndpoint() {
        XCTAssertEqual(
            SettingsStore.normalizedOpenAIBaseURL(from: "proxy.example.com/openai/").absoluteString,
            "https://proxy.example.com/openai"
        )
        XCTAssertEqual(
            SettingsStore.normalizedOpenAIBaseURL(from: "").absoluteString,
            "https://api.openai.com"
        )
    }

    func testLocalProviderBaseURLDefaultsToHTTPWhenSchemeIsOmitted() {
        XCTAssertEqual(
            SettingsStore.normalizedOpenAIBaseURL(
                from: "localhost:1234/v1",
                provider: .localCompatible
            ).absoluteString,
            "http://localhost:1234/v1"
        )
        XCTAssertEqual(
            SettingsStore.normalizedOpenAIBaseURL(
                from: "localhost:8422",
                provider: .parakeetLocal
            ).absoluteString,
            "http://127.0.0.1:8422"
        )
    }

    func testBaseURLWarnsOnlyForPlaintextRemoteHost() {
        // Remote HTTPS and local HTTP must not warn (supported workflows).
        XCTAssertNil(SettingsStore.plaintextRemoteBaseURLWarning(from: "https://api.example.com/v1"))
        XCTAssertNil(SettingsStore.plaintextRemoteBaseURLWarning(from: "http://localhost:1234/v1"))
        XCTAssertNil(SettingsStore.plaintextRemoteBaseURLWarning(from: "http://127.0.0.1:8422"))
        XCTAssertNil(SettingsStore.plaintextRemoteBaseURLWarning(from: "http://192.168.1.50:1234"))
        XCTAssertNil(SettingsStore.plaintextRemoteBaseURLWarning(from: "http://10.0.0.5:8080"))
        XCTAssertNil(SettingsStore.plaintextRemoteBaseURLWarning(from: ""))

        // A name that the network answers for is not a trusted local
        // endpoint, so it warns like a remote host does.
        XCTAssertNotNil(SettingsStore.plaintextRemoteBaseURLWarning(from: "http://lmstudio:1234"))
        XCTAssertNotNil(SettingsStore.plaintextRemoteBaseURLWarning(from: "http://nas.local:1234"))

        // Plaintext HTTP to a host the app does not trust must warn, whether
        // the address is on the public internet or in one of the ranges that
        // are not.
        XCTAssertNotNil(SettingsStore.plaintextRemoteBaseURLWarning(from: "http://api.example.com/v1"))
        XCTAssertNotNil(SettingsStore.plaintextRemoteBaseURLWarning(from: "http://203.0.113.10:8080"))
    }

    func testJiraBaseURLWarnsOnlyForPlaintextRemoteHost() {
        let suiteName = "BugNarrator-JiraPlaintextTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        for allowed in [
            "https://acme.atlassian.net",   // remote HTTPS
            "http://localhost:8080",         // loopback HTTP
            "http://192.168.1.10",           // private network
            "acme.atlassian.net",            // no scheme → defaults to https
            ""
        ] {
            store.jiraBaseURL = allowed
            XCTAssertNil(store.jiraBaseURLPlaintextWarning, "expected no warning for \(allowed)")
        }

        store.jiraBaseURL = "http://jira.example.com"
        XCTAssertNotNil(store.jiraBaseURLPlaintextWarning)
    }

    /// The refusal for a plaintext remote Jira URL has to say what the user
    /// loses if they accept it: the account email and the API token cross the
    /// network in the clear. A refusal that only names the host says nothing
    /// about the risk, and the two refusals differ in why the host was refused
    /// — one the app knows to be remote, one it cannot check at all.
    func testTheJiraRefusalNamesTheCredentialsItWouldSendInTheClear() {
        let suiteName = "BugNarrator-JiraPlaintextMessageTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        // A public address: the app parsed it and knows it is remote.
        store.jiraBaseURL = "http://8.8.8.8:8080"
        let remote = store.jiraBaseURLPlaintextWarning
        XCTAssertNotNil(remote)
        XCTAssertTrue(
            remote?.contains("remote host") ?? false,
            "expected a parsed public address to be called remote, got: \(remote ?? "nil")"
        )
        XCTAssertTrue(
            remote?.contains("email, API token and issue content would be sent unencrypted") ?? false,
            "expected the refusal to name the credentials at risk, got: \(remote ?? "nil")"
        )

        // A host in another notation: the app cannot say where it points.
        store.jiraBaseURL = "http://134744072:8080"
        let uncheckable = store.jiraBaseURLPlaintextWarning
        XCTAssertNotNil(uncheckable)
        XCTAssertTrue(
            uncheckable?.contains("cannot use as a local address") ?? false,
            "expected the refusal to say the host is not checkable, got: \(uncheckable ?? "nil")"
        )
        XCTAssertTrue(
            uncheckable?.contains("email, API token and issue content would be sent unencrypted") ?? false,
            "expected the refusal to name the credentials at risk, got: \(uncheckable ?? "nil")"
        )
    }

    func testJiraBaseURLCompatibilityIssueBlocksOnlyPlaintextRemoteHost() {
        let suiteName = "BugNarrator-JiraPlaintextCompatibilityTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        for allowed in [
            "https://acme.atlassian.net",   // remote HTTPS
            "http://localhost:8080",         // loopback HTTP
            "http://192.168.1.10",           // private network
            "http://jira.localhost",         // loopback by name
            "acme.atlassian.net",            // no scheme → defaults to https
            ""
        ] {
            store.jiraBaseURL = allowed
            XCTAssertNil(store.jiraBaseURLCompatibilityIssue, "expected no issue for \(allowed)")
        }

        store.jiraBaseURL = "http://jira.example.com"
        let issue = store.jiraBaseURLCompatibilityIssue
        XCTAssertNotNil(issue)
        XCTAssertTrue(issue?.contains("jira.example.com") == true)
        XCTAssertTrue(issue?.contains("https://") == true)
    }

    /// One host gets one answer. The refusal that blocks the export and the
    /// warning shown next to the setting describe the same host, so they have
    /// to be the same sentence: a user who reads one and acts on it must not
    /// be told something different by the other.
    func testTheExportRefusalAndTheSettingsWarningAreTheSameSentence() {
        let suiteName = "BugNarrator-JiraPlaintextOneSentenceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        for base in [
            "http://jira.example.com",   // a name on the network
            "http://8.8.8.8:8080",       // a parsed public address
            "http://nas.local",          // a name the network answers over mDNS
            "http://jira",               // a single-label name
            "http://134744072",          // an address in another notation
            "http://010.0.0.1"           // an address with a leading zero
        ] {
            store.jiraBaseURL = base
            XCTAssertEqual(
                store.jiraBaseURLCompatibilityIssue,
                store.jiraBaseURLPlaintextWarning,
                "expected one sentence for one host, got the refusal "
                    + "\(store.jiraBaseURLCompatibilityIssue ?? "nil") and the warning "
                    + "\(store.jiraBaseURLPlaintextWarning ?? "nil")"
            )
        }
    }

    /// One host gets one answer, on every surface that refuses it: the
    /// warning next to the setting, the issue that blocks the export, and the
    /// refusal the request builder raises.
    func testEverySurfaceThatRefusesAHostSaysTheSameThing() async throws {
        let suiteName = "BugNarrator-JiraPlaintextOneSurfaceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        let provider = JiraExportProvider()

        for endpoint in [
            "http://8.8.8.8:8080/jira",
            "http://jira.example.com:8080/jira",
            "http://nas.local:8080/jira",
            "http://134744072:8080/jira"
        ] {
            store.jiraBaseURL = endpoint
            let warning = store.jiraBaseURLPlaintextWarning
            XCTAssertNotNil(warning, "expected a refusal for \(endpoint)")
            XCTAssertEqual(store.jiraBaseURLCompatibilityIssue, warning)

            do {
                _ = try await provider.authenticatedRequest(
                    url: URL(string: endpoint)!,
                    httpMethod: "POST",
                    email: "you@example.com",
                    apiToken: "fixture-jira-token",
                    includesJSONContentType: true
                )
                XCTFail("expected the request builder to refuse \(endpoint)")
            } catch let error as AppError {
                guard case .exportConfigurationIncompatible(let message) = error else {
                    return XCTFail("expected an incompatible-configuration error, got \(error)")
                }
                XCTAssertEqual(message, warning)
            }
        }
    }

    func testIsLocalEndpointHostClassification() {
        for local in ["localhost", "127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.1",
                      "192.168.0.1", "169.254.1.1", "::1", "app.localhost"] {
            XCTAssertTrue(SettingsStore.isLocalEndpointHost(local), "expected \(local) to be local")
        }
        for remote in ["api.openai.com", "8.8.8.8", "172.32.0.1", "example.com",
                       // A `.local` or single-label name is answered by the
                       // network rather than by the app, so it is not an
                       // address the app can check.
                       "myserver.local", "nas.local", "lmstudio",
                       // An address written in another notation is not parsed as
                       // an address either, so it is not trusted.
                       "134744072", "0x7f000001"] {
            XCTAssertFalse(SettingsStore.isLocalEndpointHost(remote), "expected \(remote) to be remote")
        }
    }

    /// The two ports have their own copy of the classifier, and they have to
    /// agree: the same host has to be trusted on both, or the same secret
    /// goes out in the clear on one of them. The table is shared, so a change
    /// to one port that the other does not follow fails a build.
    func testTheClassifierAgreesWithTheSharedHostTable() throws {
        let fixturesDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // BugNarratorTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent("contract-fixtures", isDirectory: true)
        let fixtureURL = fixturesDirectory.appendingPathComponent("plaintext-endpoint-hosts.json")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: fixtureURL.path),
            "the shared host table is missing: \(fixtureURL.path)"
        )

        let hosts = try JSONDecoder().decode(
            [PlaintextEndpointHostTableEntry].self,
            from: Data(contentsOf: fixtureURL)
        )
        XCTAssertFalse(hosts.isEmpty, "the shared host table is empty")
        // The row count is pinned so that a deleted row fails here and not
        // only on the port that happens to read the table.
        XCTAssertEqual(hosts.count, 73, "the shared host table lost or gained a row")

        for entry in hosts {
            XCTAssertEqual(
                SettingsStore.isLocalEndpointHost(entry.host),
                entry.trusted,
                "\(entry.host): \(entry.note)"
            )
        }
    }

    /// The two ports read the host out of a URL differently — Foundation takes
    /// the brackets off whatever is in them, .NET keeps them — so the same URL
    /// could be trusted on one port and refused on the other. The table of
    /// URLs is shared, so a change to one port that the other does not follow
    /// fails a build.
    func testTheRefusalAgreesWithTheSharedURLTable() throws {
        let fixturesDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // BugNarratorTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent("contract-fixtures", isDirectory: true)
        let fixtureURL = fixturesDirectory.appendingPathComponent("plaintext-endpoint-urls.json")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: fixtureURL.path),
            "the shared URL table is missing: \(fixtureURL.path)"
        )

        let urls = try JSONDecoder().decode(
            [PlaintextEndpointURLTableEntry].self,
            from: Data(contentsOf: fixtureURL)
        )
        XCTAssertFalse(urls.isEmpty, "the shared URL table is empty")
        XCTAssertEqual(urls.count, 21, "the shared URL table lost or gained a row")

        for entry in urls {
            // The host is read out of the URL as it was written: Foundation
            // takes the brackets off whatever is in them, and .NET keeps
            // them, so the two ports would answer differently about the same
            // URL.
            XCTAssertEqual(
                SettingsStore.hostAsWritten(entry.url),
                entry.host,
                "\(entry.url): the host is read as it was written"
            )

            // No refusal means the app may send a secret to that URL over
            // plaintext HTTP.
            let refusal = SettingsStore.plaintextRemoteBaseURLWarning(from: entry.url)
            XCTAssertEqual(
                refusal == nil,
                entry.trusted,
                "\(entry.url): \(entry.note)"
            )
        }
    }

    /// The trusted names are the ones the standards reserve for the loopback:
    /// `localhost` and the names under it. A name that merely *looks* like it
    /// points at this machine is not one of them.
    ///
    /// `localhost.localdomain` is the obvious example. It is a Debian
    /// convention that lives in `/etc/hosts`, not a reserved name: a resolver
    /// on the network can answer it with any address it likes, so the app
    /// cannot tell where it points and must not treat it as local.
    func testOnlyTheReservedLocalhostNamesAreTrusted() {
        for trusted in ["localhost", "app.localhost", "LOCALHOST", "App.LocalHost"] {
            XCTAssertTrue(
                SettingsStore.isLocalEndpointHost(trusted),
                "expected \(trusted) to be trusted: the standards reserve it for the loopback"
            )
        }

        for untrusted in ["localhost.localdomain", "myhost.localhost.example.com", "notlocalhost"] {
            XCTAssertFalse(
                SettingsStore.isLocalEndpointHost(untrusted),
                "expected \(untrusted) not to be trusted: it is not a reserved name"
            )
        }
    }

    /// A trailing dot makes a name absolute rather than different: a resolver
    /// answers the same name either way, so `nas.local.` is the same host as
    /// `nas.local` and has to be classified the same way.
    ///
    /// The same is true of a reserved name: `localhost.` is the absolute form
    /// of `localhost`, and a resolver answers it with the loopback address.
    ///
    /// An address is not a name. `127.0.0.1.` is not the address any more —
    /// it is a name the app cannot check — so it stays refused.
    func testATrailingDotDoesNotChangeWhichClassAHostIsIn() {
        XCTAssertTrue(
            SettingsStore.isUnqualifiedLocalName("nas.local."),
            "a trailing dot does not make a claimable name a different host"
        )
        XCTAssertTrue(
            SettingsStore.isUnqualifiedLocalName("lmstudio."),
            "a trailing dot does not make a claimable name a different host"
        )
        XCTAssertFalse(
            SettingsStore.isUnqualifiedLocalName("localhost."),
            "localhost is reserved, however it is written"
        )
        for reserved in ["localhost.", "app.localhost."] {
            XCTAssertTrue(
                SettingsStore.isLocalEndpointHost(reserved),
                "expected \(reserved) to be trusted: it is the absolute form of a reserved name"
            )
        }
        XCTAssertFalse(
            SettingsStore.isLocalEndpointHost("127.0.0.1."),
            "a trailing dot turns an address into a name the app cannot check"
        )
        XCTAssertFalse(
            SettingsStore.isLocalEndpointHost("[localhost]"),
            "brackets belong to an IPv6 literal; a bracketed name is not one"
        )
    }

    /// `::ffff:0.0.0.0` is `0.0.0.0` written as an IPv6 address, so it reaches
    /// this machine the same way `0.0.0.0` and `::ffff:127.0.0.1` do.
    func testTheMappedUnspecifiedAddressIsThisMachineToo() {
        XCTAssertTrue(
            SettingsStore.isLocalEndpointHost("::ffff:0.0.0.0"),
            "the mapped unspecified address reaches this machine"
        )
    }

    /// The settings screen shows the refusal once. For a refused plaintext
    /// endpoint the warning next to the base URL field and the compatibility
    /// issue are the same sentence, so rendering both would show it twice.
    func testTheSettingsScreenShowsTheRefusalOnce() {
        let suiteName = "BugNarrator-SingleRefusal-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        store.aiProvider = .openAICompatible
        store.openAIBaseURL = "http://nas.local/v1"

        XCTAssertNotNil(store.aiBaseURLPlaintextWarning)
        XCTAssertNotNil(store.aiProviderCompatibilityIssue)
        XCTAssertFalse(
            store.shouldRenderCompatibilityIssue,
            "the warning next to the field already says it"
        )
        XCTAssertNil(
            store.aiProviderCompatibilityIssueToRender,
            "the screen renders nothing there: the warning next to the field says it"
        )

        // A different compatibility issue is a different sentence, so it is
        // shown.
        store.openAIBaseURL = "https://api.example.com/v1"
        store.aiProvider = .openAICompatible
        store.openAIBaseURL = ""
        XCTAssertNotNil(store.aiProviderCompatibilityIssue)
        XCTAssertTrue(
            store.shouldRenderCompatibilityIssue,
            "a missing base URL is not the same sentence as the warning"
        )
        XCTAssertEqual(
            store.aiProviderCompatibilityIssueToRender,
            store.aiProviderCompatibilityIssue,
            "the screen renders the sentence the store hands it"
        )
    }

    /// The refusal for a name the network answers has to say so. The message
    /// used to claim that any device on the local network can claim the name,
    /// which is only true for a `.local` name: a single-label name is answered
    /// through the resolver's search list, which is not always mDNS.
    func testTheNetworkAnsweredRefusalDoesNotClaimMdns() {
        let suiteName = "BugNarrator-NetworkAnswered-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        store.aiProvider = .openAICompatible
        store.openAIBaseURL = "http://lmstudio/v1"

        let issue = store.aiProviderCompatibilityIssue

        XCTAssertNotNil(issue)
        XCTAssertTrue(
            issue?.contains("answered by the network rather than by the app") ?? false,
            "the refusal has to say who answers the name: \(issue ?? "nil")"
        )
        XCTAssertFalse(
            issue?.contains("mDNS") ?? false,
            "the refusal must not claim mDNS answers a single-label name: \(issue ?? "nil")"
        )
    }

    /// A character is a number in more than one script. A name written in one
    /// of them is a name, not an address.
    func testOnlyASCIIDigitsAreAnAddressLiteral() {
        XCTAssertFalse(
            SettingsStore.isNumericAddressLiteral("\u{FF11}\u{FF12}\u{FF13}"),
            "fullwidth digits are a name, not an address"
        )
        XCTAssertTrue(
            SettingsStore.isNumericAddressLiteral("134744072"),
            "an ASCII number is an address literal"
        )
    }

    /// The IPv6 loopback and link-local addresses can be written in more than
    /// one way, and the app has to recognise all of them: `0:0:0:0:0:0:0:1`
    /// is the same address as `::1`, and `::ffff:127.0.0.1` is the loopback
    /// written as an IPv4-mapped IPv6 address. Comparing the strings would
    /// refuse a local endpoint the user can reach.
    func testEverySpellingOfTheIPv6LocalAddressesIsTrusted() {
        for trusted in [
            "::1",
            "0:0:0:0:0:0:0:1",
            "::0001",
            "fe80::1",
            "fe80::1%en0",
            "::ffff:127.0.0.1",
            "::ffff:10.1.2.3"
        ] {
            XCTAssertTrue(
                SettingsStore.isLocalEndpointHost(trusted),
                "expected \(trusted) to be trusted: it is a loopback or link-local address"
            )
        }

        for untrusted in [
            "::2",                       // another host on the internet
            "::ffff:8.8.8.8",           // a public address, mapped
            "2001:db8::1"               // a documentation address
        ] {
            XCTAssertFalse(
                SettingsStore.isLocalEndpointHost(untrusted),
                "expected \(untrusted) not to be trusted"
            )
        }
    }

    /// A zone id names the interface, not the address. The address is parsed
    /// without it, so the comparison is not made against bytes the parser
    /// filled in with an interface index.
    func testAZoneIdDoesNotChangeTheAddress() {
        XCTAssertTrue(
            SettingsStore.isLocalEndpointHost("fe80::1%en0"),
            "a scoped link-local address is still a link-local address"
        )
        XCTAssertFalse(
            SettingsStore.isLocalEndpointHost("fe80::1%en0".replacingOccurrences(of: "fe80", with: "2001")),
            "the zone id must not make a non-local address local"
        )
    }

    /// A string that only starts like a link-local address is not one. The
    /// prefix is not a shortcut: the address has to parse.
    func testAStringThatOnlyLooksLikeALinkLocalAddressIsRefused() {
        for untrusted in [
            "fe80:evil.example.com",
            "fe80:1:2:3:4:5:6:7:8",
            "fe80:"
        ] {
            XCTAssertFalse(
                SettingsStore.isLocalEndpointHost(untrusted),
                "expected \(untrusted) not to be trusted: it is not an address"
            )
        }
    }

    /// A hex group is written with at most four digits. The parser silently
    /// truncates a longer one, so `0fe80::1` would be read as `fe80::1` — an
    /// address the app did not check, and one the Windows port refuses
    /// outright. An address has to be written the way an address is written.
    func testAnIPv6GroupLongerThanFourDigitsIsRefused() {
        for untrusted in [
            "::000000",       // the unspecified address, written with a long group
            "0fe80::1",       // the link-local address, written with a long group
            "0c0a8::1"        // a private address, written with a long group
        ] {
            XCTAssertFalse(
                SettingsStore.isLocalEndpointHost(untrusted),
                "expected \(untrusted) not to be trusted: the group is not written the way a group is written"
            )
        }
    }

    /// A host that starts with a zone id has nothing before it, and the text
    /// after the `%` is not an address the app checked.
    func testAHostThatOnlyHasAZoneIdIsRefused() {
        for untrusted in [
            "%::",          // the unspecified address, after an empty host
            "%::1",         // the loopback, after an empty host
            "%fe80::1"      // the link-local address, after an empty host
        ] {
            XCTAssertFalse(
                SettingsStore.isLocalEndpointHost(untrusted),
                "expected \(untrusted) not to be trusted: there is no host before the zone id"
            )
        }
    }

    /// The canonical spelling rule applies to the IPv4 address an IPv4-mapped
    /// IPv6 literal carries too. The mapped form is another way to write the
    /// same address, so a leading zero in it is the same ambiguity.
    func testAMappedAddressHasToSpellItsIPv4AddressCanonically() {
        XCTAssertTrue(
            SettingsStore.isLocalEndpointHost("::ffff:127.0.0.1"),
            "the canonical mapped form of the loopback is the loopback"
        )
        for untrusted in [
            "::ffff:127.000.000.001",
            "::ffff:010.0.0.1"
        ] {
            XCTAssertFalse(
                SettingsStore.isLocalEndpointHost(untrusted),
                "expected \(untrusted) not to be trusted: the embedded address is not written canonically"
            )
        }
    }

    /// `0.0.0.0` is this machine, not a remote host: a connection to it
    /// reaches the loopback interface. Calling it remote would be a claim
    /// the app cannot make, and refusing it would block a setup that works.
    func testTheUnspecifiedAddressIsThisMachine() {
        XCTAssertTrue(
            SettingsStore.isLocalEndpointHost("0.0.0.0"),
            "0.0.0.0 reaches this machine"
        )
        XCTAssertFalse(
            SettingsStore.isPublicAddress("0.0.0.0"),
            "0.0.0.0 is not a remote host"
        )
    }

    /// `::` is the IPv6 spelling of `0.0.0.0`: a connection to it reaches the
    /// loopback interface, the same way a connection to `0.0.0.0` does. The
    /// two spellings of "this machine" have to be trusted together — refusing
    /// one of them is refusing an endpoint the user can reach.
    func testTheIPv6UnspecifiedAddressIsThisMachineToo() {
        XCTAssertTrue(
            SettingsStore.isLocalEndpointHost("::"),
            ":: reaches this machine, the same way 0.0.0.0 does"
        )
        XCTAssertTrue(
            SettingsStore.isLocalEndpointHost("0:0:0:0:0:0:0:0"),
            "the unspecified address in its long form reaches this machine"
        )
        XCTAssertFalse(
            SettingsStore.isPublicAddress("::"),
            "the unspecified address is not a remote host"
        )
    }

    /// The multicast and broadcast addresses are not addressed to a host on
    /// the public internet either, so the app must not call them remote.
    func testTheMulticastAndBroadcastAddressesAreNotCalledRemote() {
        for special in ["224.0.0.1", "239.255.255.250", "255.255.255.255"] {
            XCTAssertFalse(
                SettingsStore.isPublicAddress(special),
                "expected \(special) not to be called a remote host"
            )
        }
    }

    /// An address has to be spelled the way an address is written, because the
    /// app and the network have to read the host the same way.
    ///
    /// A leading zero is a different octet to a resolver that reads it as
    /// octal — `010.0.0.1` is eight to one reading and ten to another — and a
    /// trailing dot turns the host into an absolute DNS name that a resolver
    /// anywhere on the network can answer with any address it likes. A host
    /// whose reading the app cannot pin down is not one it can call local.
    func testOnlyACanonicalDottedQuadIsTrusted() {
        for untrusted in [
            "010.0.0.1",          // a leading zero
            "10.00.0.1",
            "127.000.000.001",
            "192.168.001.010",
            "127.0.0.1.",         // a trailing dot
            ".127.0.0.1",         // a leading dot
            "127..0.1",           // an empty part
            "127.0.0.256",        // not an octet
            "2130706433"          // one number, not four
        ] {
            XCTAssertFalse(
                SettingsStore.isLocalEndpointHost(untrusted),
                "expected \(untrusted) not to be trusted: the app cannot pin down how it is read"
            )
        }

        // The canonical spellings of the same addresses stay trusted.
        for trusted in ["10.0.0.1", "127.0.0.1", "192.168.1.10"] {
            XCTAssertTrue(
                SettingsStore.isLocalEndpointHost(trusted),
                "expected \(trusted) to be trusted: it is an address written the way an address is written"
            )
        }
    }

    /// A `.local` name and a single-label name are answered by the network
    /// rather than by the app, and either answer can come from anywhere, so
    /// they are the names the app refuses for plaintext HTTP.
    func testUnqualifiedLocalNamesAreRecognised() {
        for unqualified in ["myserver.local", "nas.local", "lmstudio", "server"] {
            XCTAssertTrue(
                SettingsStore.isUnqualifiedLocalName(unqualified),
                "expected \(unqualified) to be unqualified"
            )
        }
        for qualified in ["api.openai.com", "8.8.8.8", "192.168.1.10", "::1", "fe80::1",
                          "localhost", "app.localhost", "134744072", "0x7f000001", ""] {
            XCTAssertFalse(
                SettingsStore.isUnqualifiedLocalName(qualified),
                "expected \(qualified) to be qualified"
            )
        }
    }

    /// An IPv4 literal written in another notation is an address, not a name
    /// that any device on the local network could answer for.
    func testNumericAddressLiteralsAreNotTreatedAsNames() {
        for literal in ["134744072", "0x7f000001", "0X08080808", "2130706433"] {
            XCTAssertTrue(
                SettingsStore.isNumericAddressLiteral(literal),
                "expected \(literal) to be an address literal"
            )
            XCTAssertFalse(
                SettingsStore.isUnqualifiedLocalName(literal),
                "expected \(literal) not to be treated as a claimable name"
            )
        }
        for name in ["lmstudio", "nas.local", "8.8.8.8", "example.com"] {
            XCTAssertFalse(
                SettingsStore.isNumericAddressLiteral(name),
                "expected \(name) not to be an address literal"
            )
        }
    }

    /// The refusal for a host the app cannot check as local says so, instead of
    /// calling every refused host a remote one: a loopback address written in
    /// another notation is not remote, it is simply not checkable. An address
    /// the app can parse and finds to be public still is remote, and is called
    /// that.
    func testTheRefusalDistinguishesAPublicAddressFromAnUncheckableHost() {
        let uncheckable = SettingsStore.plaintextRemoteBaseURLWarning(from: "http://134744072:1234/v1")
        XCTAssertNotNil(uncheckable)
        XCTAssertTrue(
            uncheckable?.contains("cannot use as a local address") ?? false,
            "expected the refusal to say the host is not checkable, got: \(uncheckable ?? "nil")"
        )
        XCTAssertFalse(
            uncheckable?.contains("remote host") ?? true,
            "a host in another notation is not known to be remote, got: \(uncheckable ?? "nil")"
        )

        let publicAddress = SettingsStore.plaintextRemoteBaseURLWarning(from: "http://8.8.8.8:1234/v1")
        XCTAssertNotNil(publicAddress)
        XCTAssertTrue(
            publicAddress?.contains("remote host") ?? false,
            "expected a parsed public address to be called remote, got: \(publicAddress ?? "nil")"
        )
    }

    /// The empty host is not a numeric address literal.
    func testTheEmptyHostIsNotAnAddressLiteral() {
        XCTAssertFalse(SettingsStore.isNumericAddressLiteral(""))
        XCTAssertFalse(SettingsStore.isPublicAddress(""))
    }

    func testTranscriptionRequestUsesNormalizedTranscriptionSettings() {
        let suiteName = "BugNarrator-TranscriptionRequestSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        // Pinned: asserts OpenAI-shaped defaults, so it must name the provider
        // rather than inherit whatever the global default is (#1026).
        store.aiProvider = .openAI
        store.preferredModel = "  gpt-4o-transcribe  "
        store.languageHint = "  en  "
        store.transcriptionPrompt = "  Focus on tester narration.  "
        store.openAIBaseURL = "gateway.example.com/openai/"

        let request = store.transcriptionRequest

        XCTAssertEqual(request.model, "gpt-4o-transcribe")
        XCTAssertEqual(request.languageHint, "en")
        XCTAssertEqual(request.prompt, "Focus on tester narration.")
        XCTAssertEqual(request.apiBaseURL.absoluteString, "https://gateway.example.com/openai")
    }

    func testOpenAIProviderDoesNotUsePersistedParakeetTranscriptionModel() {
        let suiteName = "BugNarrator-SettingsOpenAIParakeetModelTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(AIProvider.openAI.rawValue, forKey: "settings.aiProvider")
        defaults.set("parakeet-tdt-0.6b-v3", forKey: "settings.preferredModel")

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertEqual(store.preferredModel, "whisper-1")
        XCTAssertEqual(store.transcriptionRequest.model, "whisper-1")
        XCTAssertEqual(defaults.string(forKey: "settings.preferredModel"), "whisper-1")
    }

    func testParakeetProviderIgnoresPersistedOpenAIEndpointAndWhisperModel() {
        let suiteName = "BugNarrator-SettingsParakeetEndpointTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(AIProvider.parakeetLocal.rawValue, forKey: "settings.aiProvider")
        defaults.set("whisper-1", forKey: "settings.preferredModel")
        defaults.set("https://api.openai.com", forKey: "settings.openAIBaseURL")

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertEqual(store.preferredModel, "parakeet-tdt-0.6b-v3")
        XCTAssertEqual(store.transcriptionRequest.model, "parakeet-tdt-0.6b-v3")
        XCTAssertEqual(store.transcriptionRequest.apiBaseURL.absoluteString, "http://127.0.0.1:8422")
        XCTAssertEqual(defaults.string(forKey: "settings.preferredModel"), "parakeet-tdt-0.6b-v3")
    }

    func testParakeetProviderUsesLiteralLoopbackForPersistedOldDefault() {
        let suiteName = "BugNarrator-ParakeetOldDefault-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(AIProvider.parakeetLocal.rawValue, forKey: "settings.aiProvider")
        defaults.set("http://localhost:8422", forKey: "settings.openAIBaseURL")

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertEqual(store.openAIBaseURLValue.absoluteString, "http://127.0.0.1:8422")
        XCTAssertEqual(store.transcriptionRequest.apiBaseURL.absoluteString, "http://127.0.0.1:8422")
    }

    func testOpenAIProviderUsesCuratedTranscriptionModelChoices() {
        let suiteName = "BugNarrator-SettingsOpenAIModelChoicesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.aiProvider = .openAI

        XCTAssertEqual(
            store.transcriptionModelChoices.map(\.id),
            [
                "whisper-1",
                "gpt-4o-mini-transcribe",
                "gpt-4o-transcribe",
                "gpt-4o-transcribe-diarize"
            ]
        )

        store.preferredModel = "not-an-openai-transcription-model"

        XCTAssertEqual(store.transcriptionRequest.model, "whisper-1")
    }

    func testOpenAIProviderUsesCuratedIssueExtractionModelChoices() {
        let suiteName = "BugNarrator-SettingsOpenAIIssueModelChoicesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(AIProvider.openAI.rawValue, forKey: "settings.aiProvider")
        defaults.set("not-a-chat-model", forKey: "settings.issueExtractionModel")

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertEqual(
            store.issueExtractionModelChoices.map(\.id),
            [
                "gpt-4.1-mini",
                "gpt-4.1-nano",
                "gpt-4.1"
            ]
        )
        XCTAssertEqual(store.issueExtractionModel, "gpt-4.1-mini")
        XCTAssertEqual(defaults.string(forKey: "settings.issueExtractionModel"), "gpt-4.1-mini")
    }

    func testSwitchingBackToOpenAIResetsParakeetTranscriptionModel() {
        let suiteName = "BugNarrator-SettingsProviderModelSwitchTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.aiProvider = .parakeetLocal

        XCTAssertEqual(store.preferredModel, "parakeet-tdt-0.6b-v3")

        store.aiProvider = .openAI

        XCTAssertEqual(store.preferredModel, "whisper-1")
        XCTAssertEqual(store.transcriptionRequest.model, "whisper-1")
        XCTAssertEqual(defaults.string(forKey: "settings.preferredModel"), "whisper-1")
    }

    func testLocalCompatibleProviderCanUseSafeDefaultBaseURLButRequiresLocalModels() {
        let suiteName = "BugNarrator-SettingsProviderCompatibility-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        // This test verifies that Local-Compatible REJECTS remote model ids. It
        // used to inherit whisper-1/gpt-4.1-mini from the global default; with a
        // local-first default those ids are no longer what a fresh store holds,
        // so the test now names the values it is actually about (#1026).
        store.preferredModel = "whisper-1"
        store.issueExtractionModel = "gpt-4.1-mini"
        store.aiProvider = .localCompatible

        XCTAssertEqual(
            store.aiProviderCompatibilityIssue,
            "Choose a local transcription model instead of whisper-1 for the Local-Compatible provider."
        )
        XCTAssertEqual(store.openAIBaseURLValue.absoluteString, "http://localhost:1234/v1")

        store.preferredModel = "whisper-large-v3"
        XCTAssertEqual(
            store.aiProviderCompatibilityIssue,
            "Choose a local issue extraction model instead of gpt-4.1-mini for the Local-Compatible provider."
        )

        store.issueExtractionModel = "llama3.1:8b"
        XCTAssertNil(store.aiProviderCompatibilityIssue)
        XCTAssertEqual(store.aiProviderCredentialForUserInitiatedAccess(), "")
    }

    func testOpenAICompatibleProviderRequiresNonDefaultBaseURL() {
        let suiteName = "BugNarrator-SettingsOpenAICompatible-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.aiProvider = .openAICompatible
        store.apiKey = "enterprise-token"

        XCTAssertEqual(
            store.aiProviderCompatibilityIssue,
            "Choose a non-default API base URL for the OpenAI-Compatible provider."
        )

        store.openAIBaseURL = "https://gateway.example.com/openai"
        XCTAssertNil(store.aiProviderCompatibilityIssue)
        XCTAssertTrue(store.hasUsableAIProviderCredential)
    }

    @MainActor
    func testParakeetProviderCanUseSafeDefaultBaseURLWithoutAPIKey() async throws {
        let suiteName = "BugNarrator-SettingsParakeet-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            localProviderReachabilityProbe: { _ in true }
        )
        store.aiProvider = .parakeetLocal
        store.openAIBaseURL = ""

        XCTAssertNil(store.aiProviderCompatibilityIssue)
        XCTAssertTrue(store.hasUsableAIProviderCredential)
        XCTAssertTrue(store.aiProviderConfigurationIsReady)
        XCTAssertEqual(store.openAIBaseURLValue.absoluteString, "http://127.0.0.1:8422")
        // The local server checks a bearer token on every route except the
        // health check's proof challenge, so the credential the app presents
        // is that token rather than an empty string (#1270).
        XCTAssertNil(store.aiProviderCredentialForUserInitiatedAccess())
        let credential = try await store.verifiedAIProviderCredentialForUserInitiatedAccess()
        XCTAssertFalse(credential?.isEmpty ?? true)
        XCTAssertEqual(
            credential,
            LocalServerTokenStore.storedToken(installDirectory: isolatedLocalServerInstallDirectory)
        )
    }

    @MainActor
    func testLocalCredentialAccessRequiresFreshHealthProof() async throws {
        let name = "BugNarrator-CredentialProof-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let session = makeMockURLSession()
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
            session.invalidateAndCancel()
            MockURLProtocol.requestHandler = nil
        }
        var suppliesProof = false
        var challengeCount = 0
        MockURLProtocol.requestHandler = { request in
            challengeCount += 1
            XCTAssertEqual(request.url?.path, "/health")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.httpBody)
            let nonce = try XCTUnwrap(request.value(forHTTPHeaderField: LocalServerTokenStore.challengeHeader))
            let token = try XCTUnwrap(LocalServerTokenStore.storedToken(installDirectory: directory))
            let headers = suppliesProof ? [LocalServerTokenStore.proofHeader: LocalServerTokenStore.proof(
                nonce: nonce, token: token, authority: LocalServerTokenStore.authority(for: request.url!)
            )] : [:]
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!,
                    Data(#"{"status":"ok","model_loaded":true}"#.utf8))
        }
        let store = makeIsolatedSettingsStore(
            defaults: defaults, localProviderSession: session,
            localServerInstallDirectory: directory, usesTheStoresOwnReachabilityProbe: true
        )
        XCTAssertNil(store.aiProviderCredentialForUserInitiatedAccess())
        do {
            _ = try await store.verifiedAIProviderCredentialForUserInitiatedAccess()
            XCTFail("A healthy listener without proof must not receive a credential")
        } catch {
            XCTAssertTrue((error as? AppError)?.userMessage.contains("could not verify") == true)
        }
        suppliesProof = true
        let credential = try await store.verifiedAIProviderCredentialForUserInitiatedAccess()
        XCTAssertEqual(credential, LocalServerTokenStore.storedToken(installDirectory: directory))
        XCTAssertFalse(credential?.isEmpty ?? true)
        let previousChallenges = challengeCount
        suppliesProof = false
        do {
            _ = try await store.verifiedAIProviderCredentialForUserInitiatedAccess()
            XCTFail("Cached readiness must not replace a fresh proof")
        } catch {
            XCTAssertTrue((error as? AppError)?.userMessage.contains("could not verify") == true)
        }
        XCTAssertGreaterThan(challengeCount, previousChallenges)
    }

    func testAutomaticParakeetProbeRecoversWithoutChangingProvider() {
        let suiteName = "BugNarrator-AutomaticReadiness-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            MockURLProtocol.requestHandler = nil
        }
        var requests = 0
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/health")
            requests += 1
            let code = requests == 1 ? 503 : 200
            // The peer has to prove that it is the server: the app only
            // trusts a health answer that carries the proof (#1270).
            let nonce = request.value(forHTTPHeaderField: LocalServerTokenStore.challengeHeader) ?? ""
            let token = LocalServerTokenStore.token(installDirectory: isolatedLocalServerInstallDirectory) ?? ""
            let headers = [LocalServerTokenStore.proofHeader: LocalServerTokenStore.proof(nonce: nonce, token: token, authority: LocalServerTokenStore.authority(for: request.url!))]
            return (HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!,
                    Data(#"{"status":"ok","model_loaded":true}"#.utf8))
        }
        // The isolated store keeps the probe the test is about: its own
        // health check over the mock session. The default probe refuses every
        // host, which would stop the recovery this test is watching for.
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService(),
                                  localProviderSession: makeMockURLSession(),
                                  usesTheStoresOwnReachabilityProbe: true)
        XCTAssertEqual(store.localProviderReachability, .unknown)
        let unavailable = expectation(description: "Server initially unavailable")
        let recovered = expectation(description: "Server becomes ready without another user action")
        let observation = store.$localProviderReachability.dropFirst().sink { state in
            if state == .unreachable { unavailable.fulfill() }
            if state == .reachable { recovered.fulfill() }
        }
        wait(for: [unavailable, recovered], timeout: 6, enforceOrder: true)
        observation.cancel()
        XCTAssertTrue(store.aiProviderConfigurationIsReady)
        store.aiProvider = .openAI
    }

    /// A token file that cannot be secured leaves the server running and
    /// healthy while the app sends no token, so the message has to name that
    /// cause rather than sending the user looking for a server that is there.
    func testTheUnreachableMessageNamesATokenFileItCannotSecure() throws {
        let suiteName = "BugNarrator-TokenProblem-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarratorTests-TokenProblem-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let tokenURL = LocalServerTokenStore.tokenFileURL(installDirectory: directory)
        FileManager.default.createFile(
            atPath: tokenURL.path,
            contents: Data("an-old-token".utf8),
            attributes: [.posixPermissions: NSNumber(value: 0o644)]
        )
        // A directory that cannot be written to is a file that cannot be
        // replaced, so the repair fails.
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o500)],
            ofItemAtPath: directory.path
        )
        addTeardownBlock {
            try? FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: 0o700)],
                ofItemAtPath: directory.path
            )
            try? FileManager.default.removeItem(at: directory)
        }

        // The server is running and refuses the request, because the app
        // sends no token.
        MockURLProtocol.requestHandler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!,
             Data())
        }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService(),
                                  localProviderSession: makeMockURLSession(),
                                  localServerInstallDirectory: directory,
                                  usesTheStoresOwnReachabilityProbe: true)

        let unreachable = expectation(description: "The server refuses the request without the token")
        let observation = store.$localProviderReachability.dropFirst().sink { state in
            if state == .unreachable { unreachable.fulfill() }
        }
        wait(for: [unreachable], timeout: 6)
        observation.cancel()

        XCTAssertEqual(
            store.localProviderUnreachableMessage,
            "SureForge Capture cannot use the local transcription server's token file. The access token file could not be secured, so SureForge Capture did not send it. The server may already be running; fix the token file, or choose another provider."
        )
    }

    func testParakeetReadinessRecoversAtTheSameURL() {
        let suiteName = "BugNarrator-ReadinessRecovery-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var reachable = false
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService(),
                                  localProviderReachabilityProbe: { _ in reachable })
        XCTAssertFalse(store.aiProviderConfigurationIsReady)
        reachable = true
        XCTAssertTrue(store.aiProviderConfigurationIsReady)
        reachable = false
        XCTAssertFalse(store.aiProviderConfigurationIsReady)
    }

    func testParakeetHealthRequiresSuccessfulStructuredResponse() {
        let url = URL(string: "http://localhost:8422/health")!
        let healthy = Data(#"{"status":"ok","model_loaded":true}"#.utf8)
        let proof = LocalServerTokenStore.proof(nonce: "the-nonce", token: "the-token", authority: LocalServerTokenStore.authority(for: url))
        for status in [404, 500] {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
            XCTAssertFalse(SettingsStore.isHealthyLocalProvider(data: healthy, response: response, expectedProof: proof))
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
            LocalServerTokenStore.proofHeader: proof
        ])
        XCTAssertTrue(SettingsStore.isHealthyLocalProvider(data: healthy, response: response, expectedProof: proof))
        // A listener that answers the health check with the right body is
        // still not the server: it cannot produce the proof, so the app must
        // not hand it the user's audio (#1270).
        let impostor = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        XCTAssertFalse(SettingsStore.isHealthyLocalProvider(data: healthy, response: impostor, expectedProof: proof))
        let wrongProof = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
            LocalServerTokenStore.proofHeader: "not-the-proof"
        ])
        XCTAssertFalse(SettingsStore.isHealthyLocalProvider(data: healthy, response: wrongProof, expectedProof: proof))
        let relayedProof = LocalServerTokenStore.proof(
            nonce: "the-nonce", token: "the-token", authority: "127.0.0.1:8422"
        )
        let relay = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
            LocalServerTokenStore.proofHeader: relayedProof
        ])
        XCTAssertFalse(SettingsStore.isHealthyLocalProvider(data: healthy, response: relay, expectedProof: proof))
        // A server that has not loaded its model is not ready: the app must not
        // hand the user's audio to it (#1270).
        for body in [
            "OK",
            #"{"status":"ok"}"#,
            #"{"status":"ok","model_loaded":false}"#,
            #"{"status":"error","model_loaded":true}"#
        ] {
            XCTAssertFalse(SettingsStore.isHealthyLocalProvider(data: Data(body.utf8), response: response, expectedProof: proof))
        }
    }

    func testParakeetHealthReportsTheServersOwnReasonWhenItCannotLoadItsModel() {
        let url = URL(string: "http://localhost:8422/health")!
        let proof = LocalServerTokenStore.proof(nonce: "the-nonce", token: "the-token", authority: LocalServerTokenStore.authority(for: url))
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
            LocalServerTokenStore.proofHeader: proof
        ])

        // A server that is running but has no model says why, so the app can
        // say something true instead of "could not reach the server".
        let degraded = Data(#"{"status":"degraded","model_loaded":false,"model_error":"model file missing"}"#.utf8)
        let report = SettingsStore.localProviderHealthReport(data: degraded, response: response, expectedProof: proof)
        XCTAssertFalse(report.isHealthy)
        XCTAssertEqual(report.modelError, "model file missing")

        // A healthy server has no error to report.
        let healthy = Data(#"{"status":"ok","model_loaded":true}"#.utf8)
        XCTAssertNil(SettingsStore.localProviderHealthReport(data: healthy, response: response, expectedProof: proof).modelError)

        // A server that is still loading its model is not an error.
        let loading = Data(#"{"status":"loading","model_loaded":false}"#.utf8)
        XCTAssertNil(SettingsStore.localProviderHealthReport(data: loading, response: response, expectedProof: proof).modelError)

        // A response that is not the server's health check says nothing.
        XCTAssertNil(SettingsStore.localProviderHealthReport(data: nil, response: response, expectedProof: proof).modelError)
    }

    func testParakeetModelProgressRequiresProofAndDoesNotChangeReadiness() {
        let url = URL(string: "http://localhost:8422/health")!
        let proof = LocalServerTokenStore.proof(nonce: "the-nonce", token: "the-token", authority: LocalServerTokenStore.authority(for: url))
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
            LocalServerTokenStore.proofHeader: proof
        ])
        let downloading = Data("""
        {"status":"loading","model_loaded":false,"model_install_supported":true,"model_install":{
          "stage":"downloading","received_bytes":120,"total_bytes":200,"bytes_per_second":40}}
        """.utf8)

        let report = SettingsStore.localProviderHealthReport(data: downloading, response: response, expectedProof: proof)
        XCTAssertFalse(report.isHealthy)
        XCTAssertEqual(report.modelInstallSupported, true)
        XCTAssertEqual(report.modelInstall?.stage, .downloading)
        XCTAssertEqual(report.modelInstall?.received_bytes, 120)
        let untrusted = SettingsStore.localProviderHealthReport(data: downloading, response: response, expectedProof: "wrong")
        XCTAssertNil(untrusted.modelInstall)
        XCTAssertNil(untrusted.modelInstallSupported)

        let legacy = Data(#"{"status":"ok","model_loaded":true}"#.utf8)
        let legacyReport = SettingsStore.localProviderHealthReport(data: legacy, response: response, expectedProof: proof)
        XCTAssertTrue(legacyReport.isHealthy)
        XCTAssertEqual(legacyReport.modelInstallSupported, false)

        let ready = Data(#"{"status":"ok","model_loaded":true,"model_install":{"stage":"unknown"}}"#.utf8)
        let readyReport = SettingsStore.localProviderHealthReport(data: ready, response: response, expectedProof: proof)
        XCTAssertTrue(readyReport.isHealthy)
        XCTAssertNil(readyReport.modelInstall)
    }

    /// The health check must not hand the token to whatever answers on the
    /// port, and the peer has to prove that it is the server before the app
    /// uploads anything to it (#1270).
    func testTheHealthCheckCarriesNoTokenAndThePeerHasToProveItself() {
        let suiteName = "BugNarrator-Challenge-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            MockURLProtocol.requestHandler = nil
        }

        var presentedAuthorization: String?
        var presentedNonce: String?
        MockURLProtocol.requestHandler = { request in
            presentedAuthorization = request.value(forHTTPHeaderField: "Authorization")
            presentedNonce = request.value(forHTTPHeaderField: LocalServerTokenStore.challengeHeader)
            // A listener that answers the health check with the right body is
            // still not the server: it cannot produce the proof.
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data(#"{"status":"ok","model_loaded":true}"#.utf8))
        }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService(),
                                  localProviderSession: makeMockURLSession(),
                                  usesTheStoresOwnReachabilityProbe: true)

        let unreachable = expectation(description: "The listener cannot prove that it is the server")
        unreachable.assertForOverFulfill = false
        let observation = store.$localProviderReachability.dropFirst().sink { state in
            if state == .unreachable { unreachable.fulfill() }
        }
        wait(for: [unreachable], timeout: 6)
        observation.cancel()

        XCTAssertNil(presentedAuthorization, "the challenge must not carry the token")
        XCTAssertNotNil(presentedNonce, "the challenge has to carry a nonce")
        XCTAssertEqual(store.localProviderReachability, .unreachable)
    }

    func testParakeetProviderReportsUnreachableServerBeforeRecordingStarts() {
        let suiteName = "BugNarrator-SettingsParakeetUnreachable-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            localProviderReachabilityProbe: { _ in false }
        )
        store.aiProvider = .parakeetLocal

        XCTAssertFalse(store.aiProviderConfigurationIsReady)
        XCTAssertEqual(
            store.aiProviderCompatibilityIssue,
            "SureForge Capture could not verify the local transcription server at http://127.0.0.1:8422. Install and start the local server in AI Engines settings, or choose another provider."
        )
    }

    /// The point of the local-first default (#1026): a fresh install with NO API
    /// key is a fully ready configuration. Both reviewers on the D3 decision
    /// asked for this explicitly — the unreachable case was covered, the SUCCESS
    /// path was not, so nothing proved the feature's actual claim.
    func testFreshInstallWithNoAPIKeyIsReadyWhenTheLocalServerIsReachable() {
        let suiteName = "BugNarrator-SettingsParakeetReady-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            localProviderReachabilityProbe: { _ in true }
        )

        // Nothing is configured: no provider chosen, no key entered.
        XCTAssertEqual(store.aiProvider, .parakeetLocal)
        XCTAssertFalse(store.hasAPIKey)

        // ...and that is a ready configuration, with no credential demanded.
        XCTAssertTrue(store.aiProviderConfigurationIsReady)
        XCTAssertNil(store.aiProviderCompatibilityIssue)
        XCTAssertTrue(store.hasUsableAIProviderCredential)
    }

    func testOpenAIProviderConfigurationRequiresUsableCredential() {
        let suiteName = "BugNarrator-SettingsOpenAIReadiness-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.aiProvider = .openAI

        XCTAssertFalse(store.aiProviderConfigurationIsReady)

        store.apiKey = "sk-fixture"

        XCTAssertTrue(store.aiProviderConfigurationIsReady)
    }

    func testOpenAIProviderConfigurationTreatsSavedKeychainCredentialAsReady() {
        let suiteName = "BugNarrator-SettingsOpenAIKeychainReadiness-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let firstStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        firstStore.aiProvider = .openAI
        firstStore.apiKey = "sk-fixture"
        firstStore.refreshOpenAISecretForUserInitiatedAccess()

        let secondStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        secondStore.aiProvider = .openAI

        XCTAssertEqual(secondStore.apiKey, "")
        XCTAssertEqual(secondStore.apiKeyPersistenceState, .keychain)
        XCTAssertTrue(secondStore.hasAPIKey)
        XCTAssertTrue(secondStore.aiProviderConfigurationIsReady)
    }

    func testLocalProviderConfigurationReadinessDoesNotRequireAPIKeyState() {
        let suiteName = "BugNarrator-SettingsLocalProviderReadiness-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.aiProvider = .localCompatible

        XCTAssertFalse(store.aiProviderConfigurationIsReady)

        store.preferredModel = "whisper-large-v3"
        store.issueExtractionModel = "llama3.1:8b"

        XCTAssertEqual(store.apiKeyPersistenceState, .empty)
        XCTAssertNil(store.aiProviderCompatibilityIssue)
        XCTAssertTrue(store.hasUsableAIProviderCredential)
        XCTAssertTrue(store.aiProviderConfigurationIsReady)
    }

    func testLocalCompatibleProviderForwardsCredentialSavedForLocalProvider() {
        let suiteName = "BugNarrator-SettingsLocalProviderCredential-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let firstStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        firstStore.aiProvider = .localCompatible
        firstStore.preferredModel = "whisper-large-v3"
        firstStore.issueExtractionModel = "llama3.1:8b"
        firstStore.apiKey = "local-provider-token"

        XCTAssertEqual(
            firstStore.aiProviderCredentialForUserInitiatedAccess(),
            "local-provider-token"
        )

        let secondStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)

        XCTAssertEqual(secondStore.aiProvider, .localCompatible)
        XCTAssertEqual(
            secondStore.aiProviderCredentialForUserInitiatedAccess(),
            "local-provider-token"
        )
    }

    func testHostedProvidersDoNotReuseCredentialSavedForLocalProvider() {
        let suiteName = "BugNarrator-SettingsHostedProviderCredentialIsolation-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let firstStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        firstStore.aiProvider = .localCompatible
        firstStore.preferredModel = "whisper-large-v3"
        firstStore.issueExtractionModel = "llama3.1:8b"
        firstStore.apiKey = "local-provider-token"
        _ = firstStore.aiProviderCredentialForUserInitiatedAccess()

        let secondStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        secondStore.aiProvider = .openAI

        XCTAssertFalse(secondStore.hasUsableAIProviderCredential)
        XCTAssertNil(secondStore.aiProviderCredentialForUserInitiatedAccess())

        secondStore.aiProvider = .openAICompatible
        secondStore.openAIBaseURL = "https://gateway.example.com/openai"

        XCTAssertFalse(secondStore.hasUsableAIProviderCredential)
        XCTAssertNil(secondStore.aiProviderCredentialForUserInitiatedAccess())
    }

    func testOpenAICompatibleProviderDoesNotReuseSavedOpenAICredential() {
        let suiteName = "BugNarrator-SettingsCompatibleProviderCredentialIsolation-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let firstStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        firstStore.aiProvider = .openAI
        firstStore.apiKey = "sk-openai-token"
        firstStore.refreshOpenAISecretForUserInitiatedAccess()

        let secondStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        secondStore.aiProvider = .openAICompatible
        secondStore.openAIBaseURL = "https://gateway.example.com/openai"

        XCTAssertFalse(secondStore.hasUsableAIProviderCredential)
        XCTAssertNil(secondStore.aiProviderCredentialForUserInitiatedAccess())
    }

    func testSelectedProviderCredentialStatusIgnoresCredentialsSavedForOtherProviders() {
        let suiteName = "BugNarrator-SettingsSelectedProviderCredentialStatus-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let firstStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        firstStore.aiProvider = .openAI
        firstStore.apiKey = "sk-openai-token"
        firstStore.refreshOpenAISecretForUserInitiatedAccess()

        let secondStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        secondStore.aiProvider = .openAICompatible

        XCTAssertTrue(secondStore.hasAPIKey)
        XCTAssertFalse(secondStore.hasSelectedAIProviderCredential)
        XCTAssertEqual(secondStore.selectedAIProviderCredentialPersistenceState, .empty)
        XCTAssertEqual(secondStore.maskedSelectedAIProviderCredential, "No key saved")
        XCTAssertEqual(
            secondStore.selectedAIProviderCredentialStorageDescription,
            "SureForge Capture never ships with an API key. Paste your own OpenAI-Compatible credential to enable transcription."
        )
    }

    func testSelectedProviderCredentialStatusIncludesLocalProviderCredential() {
        let suiteName = "BugNarrator-SettingsSelectedLocalProviderCredentialStatus-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let firstStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        firstStore.aiProvider = .localCompatible
        firstStore.apiKey = "local-provider-token"
        _ = firstStore.aiProviderCredentialForUserInitiatedAccess()

        let secondStore = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        secondStore.aiProvider = .localCompatible

        XCTAssertTrue(secondStore.hasSelectedAIProviderCredential)
        XCTAssertEqual(secondStore.selectedAIProviderCredentialPersistenceState, .keychain)
        XCTAssertEqual(secondStore.maskedSelectedAIProviderCredential, "Saved key")
    }

    func testSelectedProviderCredentialStatusIgnoresDraftCredentialForParakeetProvider() {
        let suiteName = "BugNarrator-SettingsSelectedParakeetProviderCredentialStatus-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.apiKey = "sk-draft-openai-key"
        store.aiProvider = .parakeetLocal

        XCTAssertEqual(store.selectedAIProviderCredentialPersistenceState, .empty)
        XCTAssertFalse(store.hasSelectedAIProviderCredential)
        XCTAssertEqual(store.maskedSelectedAIProviderCredential, "No key required")
        XCTAssertEqual(
            store.selectedAIProviderCredentialStorageDescription,
            "Local Parakeet does not use an API key. Check the local server connection before transcribing."
        )
    }

    func testParakeetProviderRejectsAutomaticIssueExtraction() {
        let suiteName = "BugNarrator-SettingsParakeetAutoExtraction-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            localProviderReachabilityProbe: { _ in false }
        )
        store.aiProvider = .parakeetLocal
        store.openAIBaseURL = "http://localhost:8422"
        store.autoExtractIssues = true

        XCTAssertFalse(store.supportsIssueExtraction)
        XCTAssertEqual(
            store.aiProviderCompatibilityIssue,
            "Turn off automatic issue extraction or choose a provider with a chat completion model."
        )
        XCTAssertFalse(store.aiProviderConfigurationIsReady)
    }

    func testSwitchingToParakeetDisablesAutomaticIssueExtraction() {
        let suiteName = "BugNarrator-SettingsParakeetDisablesAutoExtraction-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            localProviderReachabilityProbe: { _ in true }
        )
        store.aiProvider = .openAI
        store.autoExtractIssues = true

        store.aiProvider = .parakeetLocal

        XCTAssertFalse(store.autoExtractIssues)
        XCTAssertFalse(store.supportsIssueExtraction)
        XCTAssertNil(store.aiProviderCompatibilityIssue)
        XCTAssertTrue(store.aiProviderConfigurationIsReady)
        XCTAssertFalse(defaults.bool(forKey: "settings.autoExtractIssues"))
    }

    func testLoadingParakeetDisablesPersistedAutomaticIssueExtraction() {
        let suiteName = "BugNarrator-SettingsParakeetLoadAutoExtraction-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(AIProvider.parakeetLocal.rawValue, forKey: "settings.aiProvider")
        defaults.set(true, forKey: "settings.autoExtractIssues")

        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            localProviderReachabilityProbe: { _ in true }
        )

        XCTAssertFalse(store.autoExtractIssues)
        XCTAssertFalse(store.supportsIssueExtraction)
        XCTAssertNil(store.aiProviderCompatibilityIssue)
        XCTAssertTrue(store.aiProviderConfigurationIsReady)
        XCTAssertFalse(defaults.bool(forKey: "settings.autoExtractIssues"))
    }

    func testNonAPIKeyProviderDoesNotForwardSavedOpenAIKey() {
        let suiteName = "BugNarrator-SettingsNonAPIKeyProviderLeak-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.aiProvider = .openAI
        store.apiKey = "sk-saved-openai-key"
        XCTAssertEqual(store.aiProviderCredentialForUserInitiatedAccess(), "sk-saved-openai-key")

        store.aiProvider = .parakeetLocal
        store.openAIBaseURL = "http://localhost:8422"

        // Synchronous access must never expose a local bearer token.
        XCTAssertNil(store.aiProviderCredentialForUserInitiatedAccess())

        store.aiProvider = .localCompatible
        store.openAIBaseURL = "http://localhost:1234/v1"
        XCTAssertEqual(
            store.aiProviderCredentialForUserInitiatedAccess(),
            "",
            "A non-requiresAPIKey provider must never forward a saved OpenAI key."
        )
    }

    func testSettingsLoadFromLegacyDefaultsDomain() throws {
        let suiteName = "BugNarrator-SettingsLegacyDefaultsTests-\(UUID().uuidString)"
        let legacyDomainName = "com.abdenterprises.sessionmic.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.removePersistentDomain(forName: legacyDomainName)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            defaults.removePersistentDomain(forName: legacyDomainName)
        }

        let shortcut = HotkeyShortcut(
            keyCode: 2,
            modifiers: NSEvent.ModifierFlags.command.union(.option).rawValue
        )
        let shortcutData = try XCTUnwrap(try? JSONEncoder().encode(shortcut))

        defaults.setPersistentDomain(
            [
                "settings.preferredModel": "whisper-1",
                "settings.autoSaveTranscript": false,
                "settings.githubRepositoryName": "bugnarrator",
                "settings.recordingHotkeyShortcut": shortcutData
            ],
            forName: legacyDomainName
        )

        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            legacyDefaultsDomains: [legacyDomainName]
        )

        // Pinned: asserts OpenAI-shaped defaults, so it must name the provider
        // rather than inherit whatever the global default is (#1026).
        store.aiProvider = .openAI

        XCTAssertEqual(store.preferredModel, "whisper-1")
        XCTAssertFalse(store.autoSaveTranscript)
        XCTAssertEqual(store.githubRepositoryName, "bugnarrator")
        XCTAssertEqual(store.startRecordingHotkeyShortcut.keyCode, 2)
        XCTAssertEqual(
            defaults.string(forKey: "settings.githubRepositoryName"),
            "bugnarrator"
        )
    }

    func testLegacyPlaintextJiraEmailIsMigratedToSecureStorage() {
        let suiteName = "BugNarrator-SettingsLegacyJiraEmailTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("legacy@example.com", forKey: "settings.jiraEmail")

        let keychain = MockKeychainService()
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)

        XCTAssertEqual(store.jiraEmail, "legacy@example.com")
        XCTAssertEqual(store.jiraEmailPersistenceState, .keychain)
        XCTAssertNil(defaults.string(forKey: "settings.jiraEmail"))
        XCTAssertEqual(
            keychain.values["BugNarrator.Jira::jira-email"],
            "legacy@example.com"
        )
    }

    func testSecureDraftEditsDoNotTouchKeychainUntilUserInitiatesSave() {
        let suiteName = "BugNarrator-SettingsDeferredSecretWriteTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        store.apiKey = "draft-openai-key"
        store.jiraAPIToken = "draft-jira-token"

        XCTAssertEqual(store.apiKeyPersistenceState, .pendingSave)
        XCTAssertEqual(store.jiraTokenPersistenceState, .pendingSave)
        XCTAssertTrue(keychain.values.isEmpty)

        store.refreshOpenAISecretForUserInitiatedAccess()
        store.refreshExportSecretsForUserInitiatedAccess()

        XCTAssertEqual(store.apiKeyPersistenceState, .keychain)
        XCTAssertEqual(store.jiraTokenPersistenceState, .keychain)
        XCTAssertEqual(keychain.values["BugNarrator.OpenAI::openai-api-key"], "draft-openai-key")
        XCTAssertEqual(keychain.values["BugNarrator.Jira::jira-api-token"], "draft-jira-token")
    }

    func testInvalidRecordingAudioSourceFallsBackToMicrophone() {
        let suiteName = "BugNarrator-RecordingAudioSourceInvalidTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "settings.systemAudioCaptureEnabled")
        defaults.set("not-a-source", forKey: "settings.recordingAudioSource")

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertEqual(store.recordingAudioSource, .microphone)
    }

    func testSystemAudioSourceResetsWhenFeatureFlagIsDisabled() {
        let suiteName = "BugNarrator-RecordingAudioSourceFlagTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(false, forKey: "settings.systemAudioCaptureEnabled")
        defaults.set(RecordingAudioSource.systemAudio.rawValue, forKey: "settings.recordingAudioSource")

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertEqual(store.recordingAudioSource, .microphone)
        XCTAssertEqual(defaults.string(forKey: "settings.recordingAudioSource"), RecordingAudioSource.microphone.rawValue)
    }

    func testTrackerSetupReadinessDoesNotRequireLoadedPickerSelections() {
        let suiteName = "BugNarrator-SettingsTrackerSetupReadinessTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertFalse(store.gitHubRepositoryDiscoveryIsReady)
        XCTAssertFalse(store.gitHubConfigurationValidationIsReady)
        XCTAssertFalse(store.jiraProjectDiscoveryIsReady)

        store.githubToken = "fixture-github-token"
        XCTAssertTrue(store.gitHubRepositoryDiscoveryIsReady)
        XCTAssertFalse(store.gitHubConfigurationValidationIsReady)

        store.githubRepositoryOwner = "acme"
        store.githubRepositoryName = "bugnarrator"
        XCTAssertTrue(store.gitHubConfigurationValidationIsReady)
        XCTAssertNotNil(store.githubExportConfiguration)

        store.jiraBaseURL = "https://example-site.atlassian.net/"
        store.jiraEmail = "alan.deffenderfer@gdit.com"
        store.jiraAPIToken = "fixture-jira-token"

        XCTAssertTrue(store.jiraProjectDiscoveryIsReady)
        XCTAssertEqual(store.jiraConnectionConfiguration?.baseURL.scheme, "https")
        XCTAssertEqual(store.jiraConnectionConfiguration?.baseURL.host, "example-site.atlassian.net")
        XCTAssertNil(store.jiraExportConfiguration)
    }

    func testExportConfigurationsMatchProviderSelectionRequirements() {
        let suiteName = "BugNarrator-SettingsVerifiedTrackerSelectionTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.githubToken = "fixture-github-token"
        store.githubRepositoryOwner = "acme"
        store.githubRepositoryName = "bugnarrator"
        store.jiraBaseURL = "acme.atlassian.net"
        store.jiraEmail = "you@example.com"
        store.jiraAPIToken = "fixture-jira-token"
        store.jiraProjectKey = "FM"
        store.jiraIssueType = "Task"

        XCTAssertNotNil(store.githubExportConfiguration)
        XCTAssertNil(store.githubExportConfiguration?.repositoryID)
        XCTAssertNotNil(store.jiraExportConfiguration)
        XCTAssertNil(store.jiraExportConfiguration?.projectID)
        XCTAssertEqual(store.jiraExportConfiguration?.issueTypeID, "")
        XCTAssertEqual(store.jiraExportConfiguration?.issueTypeName, "Task")

        store.githubRepositoryID = "R_kgDOFixture"
        store.jiraProjectID = "10000"
        store.jiraIssueTypeID = "10001"

        XCTAssertNotNil(store.githubExportConfiguration)
        XCTAssertNotNil(store.jiraExportConfiguration)
    }

    func testJiraTokenDraftOnlyPublishesPendingSaveTransitionOnce() {
        let suiteName = "BugNarrator-JiraTokenPendingSavePublisherTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        var observedStates: [APIKeyPersistenceState] = []
        let cancellable = store.$jiraTokenPersistenceState.sink { observedStates.append($0) }
        defer { cancellable.cancel() }

        store.jiraAPIToken = "a"
        store.jiraAPIToken = "ab"
        store.jiraAPIToken = "abc"

        XCTAssertEqual(observedStates, [.empty, .pendingSave])
    }

    func testDuplicateHotkeyAssignmentsAreRejectedAndKeepExistingAction() {
        let suiteName = "BugNarrator-SettingsHotkeyConflictTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        let duplicateShortcut = HotkeyShortcut(
            keyCode: 7,
            modifiers: NSEvent.ModifierFlags.command.union(.option).rawValue
        )

        store.startRecordingHotkeyShortcut = duplicateShortcut
        store.stopRecordingHotkeyShortcut = duplicateShortcut

        XCTAssertEqual(store.startRecordingHotkeyShortcut, duplicateShortcut)
        XCTAssertEqual(store.stopRecordingHotkeyShortcut, .disabled)
        XCTAssertEqual(
            store.hotkeyConflictMessage,
            "\(duplicateShortcut.displayString) is already assigned to Start Recording. Clear it first or choose a different shortcut."
        )
    }

    func testLegacyBuiltInShortcutsAreClearedDuringMigration() throws {
        let suiteName = "BugNarrator-SettingsHotkeyMigrationTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let encoder = JSONEncoder()
        try defaults.set(
            encoder.encode(try XCTUnwrap(HotkeyAction.startRecording.legacyBuiltInShortcut)),
            forKey: "settings.startRecordingHotkeyShortcut"
        )
        try defaults.set(
            encoder.encode(try XCTUnwrap(HotkeyAction.stopRecording.legacyBuiltInShortcut)),
            forKey: "settings.stopRecordingHotkeyShortcut"
        )
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertEqual(store.startRecordingHotkeyShortcut, .disabled)
        XCTAssertEqual(store.stopRecordingHotkeyShortcut, .disabled)
        XCTAssertEqual(defaults.bool(forKey: "settings.didMigrateLegacyBuiltInHotkeys"), true)
    }

    func testObsoleteMarkerHotkeyIsRemovedDuringLoad() throws {
        let suiteName = "BugNarrator-SettingsObsoleteMarkerHotkeyTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        try defaults.set(
            JSONEncoder().encode(
                HotkeyShortcut(
                    keyCode: 46,
                    modifiers: NSEvent.ModifierFlags.command.union(.shift).rawValue
                )
            ),
            forKey: "settings.markerHotkeyShortcut"
        )

        _ = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertNil(defaults.object(forKey: "settings.markerHotkeyShortcut"))
    }

    func testSettingsLoadLegacyKeychainServiceAndMigrateToBugNarratorNamespace() {
        let suiteName = "BugNarrator-SettingsLegacyKeychainTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        keychain.values["SessionMic.OpenAI::openai-api-key"] = "legacy-api-key"

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)

        XCTAssertEqual(store.apiKey, "")
        XCTAssertEqual(store.openAIAPIKeyForUserInitiatedAccess(), "legacy-api-key")
        XCTAssertEqual(
            keychain.values["BugNarrator.OpenAI::openai-api-key"],
            "legacy-api-key"
        )
        XCTAssertNil(keychain.values["SessionMic.OpenAI::openai-api-key"])
    }

    func testStartupShowsKeychainLockedStateWithoutUnlockPrompt() {
        let suiteName = "BugNarrator-SettingsKeychainLockedTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        keychain.values["BugNarrator.OpenAI::openai-api-key"] = "locked-api-key"
        keychain.interactionRequiredKeys = ["BugNarrator.OpenAI::openai-api-key"]

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)

        XCTAssertEqual(store.apiKey, "")
        XCTAssertEqual(store.apiKeyPersistenceState, .keychainLocked)
        XCTAssertEqual(store.maskedAPIKey, "Saved key locked")
        XCTAssertEqual(
            store.apiKeyStorageDescription,
            "Stored in your macOS Keychain. SureForge Capture will only prompt to unlock it when you validate the key or run an action that needs it."
        )
        XCTAssertTrue(
            keychain.readRequests.contains {
                $0.service == "BugNarrator.OpenAI" && !$0.allowInteraction
            }
        )
    }

    func testStartupSkipsInteractiveLegacyKeychainPromptUntilUserInitiatesAccess() {
        let suiteName = "BugNarrator-SettingsDeferredLegacyKeychainTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let legacyKey = "SessionMic.OpenAI::openai-api-key"
        keychain.values[legacyKey] = "legacy-api-key"
        keychain.interactionRequiredKeys = [legacyKey]

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)

        XCTAssertEqual(store.apiKey, "")
        XCTAssertEqual(store.apiKeyPersistenceState, .keychainLocked)
        XCTAssertTrue(
            keychain.readRequests.contains {
                $0.service == "SessionMic.OpenAI" && !$0.allowInteraction
            }
        )
        XCTAssertNil(keychain.values["BugNarrator.OpenAI::openai-api-key"])

        let resolvedAPIKey = store.openAIAPIKeyForUserInitiatedAccess()

        XCTAssertEqual(resolvedAPIKey, "legacy-api-key")
        XCTAssertEqual(store.apiKey, "")
        XCTAssertTrue(
            keychain.readRequests.contains {
                $0.service == "SessionMic.OpenAI" && $0.allowInteraction
            }
        )
        XCTAssertEqual(
            keychain.values["BugNarrator.OpenAI::openai-api-key"],
            "legacy-api-key"
        )
    }

    func testStartupSkipsInteractiveLegacyExportKeychainPromptsUntilUserInitiatesAccess() {
        let suiteName = "BugNarrator-SettingsDeferredExportKeychainTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let legacyGitHubKey = "SessionMic.GitHub::github-token"
        let legacyJiraKey = "SessionMic.Jira::jira-api-token"
        keychain.values[legacyGitHubKey] = "legacy-fixture-github-token"
        keychain.values[legacyJiraKey] = "legacy-fixture-jira-token"
        keychain.interactionRequiredKeys = [legacyGitHubKey, legacyJiraKey]

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)

        XCTAssertEqual(store.githubToken, "")
        XCTAssertEqual(store.jiraAPIToken, "")
        XCTAssertEqual(store.githubTokenPersistenceState, .keychainLocked)
        XCTAssertEqual(store.jiraTokenPersistenceState, .keychainLocked)
        XCTAssertTrue(
            keychain.readRequests.contains {
                $0.service == "SessionMic.GitHub" && !$0.allowInteraction
            }
        )
        XCTAssertTrue(
            keychain.readRequests.contains {
                $0.service == "SessionMic.Jira" && !$0.allowInteraction
            }
        )

        store.refreshExportSecretsForUserInitiatedAccess()

        XCTAssertEqual(store.githubToken, "legacy-fixture-github-token")
        XCTAssertEqual(store.jiraAPIToken, "legacy-fixture-jira-token")
        XCTAssertTrue(
            keychain.readRequests.contains {
                $0.service == "SessionMic.GitHub" && $0.allowInteraction
            }
        )
        XCTAssertTrue(
            keychain.readRequests.contains {
                $0.service == "SessionMic.Jira" && $0.allowInteraction
            }
        )
        XCTAssertEqual(
            keychain.values["BugNarrator.GitHub::github-token"],
            "legacy-fixture-github-token"
        )
        XCTAssertEqual(
            keychain.values["BugNarrator.Jira::jira-api-token"],
            "legacy-fixture-jira-token"
        )
    }

    func testMaskedExportTokensOnlyExposeSuffix() {
        let suiteName = "BugNarrator-SettingsExportMaskTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.githubToken = "fixture-github-token-9876"
        store.jiraAPIToken = "fixture-jira-token-4321"

        XCTAssertEqual(store.maskedGitHubToken, "••••••••9876")
        XCTAssertEqual(store.maskedJiraAPIToken, "••••••••4321")
    }

    func testRemoveAPIKeyClearsStoredValue() {
        let suiteName = "BugNarrator-SettingsRemoveTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        store.apiKey = "to-be-removed"

        store.removeAPIKey()

        XCTAssertEqual(store.apiKey, "")
        XCTAssertEqual(store.apiKeyPersistenceState, .empty)
        XCTAssertTrue(keychain.values.isEmpty)
    }

    func testRemoveExportTokensClearsStoredValues() {
        let suiteName = "BugNarrator-SettingsRemoveExportTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = MockKeychainService()
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: keychain)
        store.githubToken = "github-remove"
        store.jiraAPIToken = "jira-remove"

        store.removeGitHubToken()
        store.removeJiraAPIToken()

        XCTAssertEqual(store.githubToken, "")
        XCTAssertEqual(store.jiraAPIToken, "")
        XCTAssertEqual(store.githubTokenPersistenceState, .empty)
        XCTAssertEqual(store.jiraTokenPersistenceState, .empty)
    }

    func testLaunchAtLoginRequiresApprovalSurfacesWarningState() {
        let suiteName = "BugNarrator-SettingsLaunchAtLoginApprovalTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let launchAtLoginService = MockLaunchAtLoginService(status: .requiresApproval)
        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            launchAtLoginService: launchAtLoginService
        )

        XCTAssertTrue(store.openAtStartup)
        XCTAssertEqual(store.openAtStartupStatusTone, .warning)
        XCTAssertEqual(
            store.openAtStartupStatusMessage,
            "SureForge Capture is enabled to open at login, but macOS still requires approval in System Settings > General > Login Items, where it is listed as BugNarrator."
        )
    }

    func testLaunchAtLoginNotFoundKeepsToggleAvailableForRegistrationRetry() {
        let suiteName = "BugNarrator-SettingsLaunchAtLoginNotFoundTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let launchAtLoginService = MockLaunchAtLoginService(status: .notFound)
        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            launchAtLoginService: launchAtLoginService
        )

        XCTAssertFalse(store.openAtStartup)
        XCTAssertTrue(store.openAtStartupSupported)
        XCTAssertTrue(store.openAtStartupControlIsEnabled)
        XCTAssertEqual(store.openAtStartupStatusTone, .warning)
        XCTAssertEqual(
            store.openAtStartupStatusMessage,
            "Open at Startup is not registered with macOS yet. Turn it on to register BugNarrator (SureForge Capture) as a Login Item."
        )
    }

    func testLaunchAtLoginUnavailableDisablesStartupControl() {
        let suiteName = "BugNarrator-SettingsLaunchAtLoginUnavailableTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let launchAtLoginService = MockLaunchAtLoginService(status: .unavailable)
        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            launchAtLoginService: launchAtLoginService
        )

        XCTAssertFalse(store.openAtStartup)
        XCTAssertFalse(store.openAtStartupSupported)
        XCTAssertFalse(store.openAtStartupControlIsEnabled)
        XCTAssertEqual(store.openAtStartupStatusTone, .warning)
        XCTAssertEqual(
            store.openAtStartupStatusMessage,
            "Open at Startup is unavailable for this app copy. Install BugNarrator.app (SureForge Capture) in Applications and use a signed build if you want SureForge Capture to launch automatically."
        )
    }

    func testLaunchAtLoginFailureRestoresActualStateAndShowsError() {
        let suiteName = "BugNarrator-SettingsLaunchAtLoginFailureTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let launchAtLoginService = MockLaunchAtLoginService()
        launchAtLoginService.setEnabledError = NSError(
            domain: "LaunchAtLoginTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "The login item could not be registered."]
        )
        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            launchAtLoginService: launchAtLoginService
        )

        store.openAtStartup = true

        XCTAssertFalse(store.openAtStartup)
        XCTAssertEqual(store.openAtStartupStatusTone, .error)
        XCTAssertEqual(
            store.openAtStartupStatusMessage,
            "SureForge Capture couldn't update the Open at Startup setting. The login item could not be registered."
        )
    }

    func testLaunchAtLoginFailurePreservesStatusMessageWhenServiceProvidesOne() {
        let suiteName = "BugNarrator-SettingsLaunchAtLoginFailureStatusTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let launchAtLoginService = MockLaunchAtLoginService(status: .requiresApproval)
        launchAtLoginService.setEnabledError = NSError(
            domain: "LaunchAtLoginTests",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "The login item could not be updated."]
        )
        let store = makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            launchAtLoginService: launchAtLoginService
        )

        store.openAtStartup = false

        XCTAssertTrue(store.openAtStartup)
        XCTAssertEqual(store.openAtStartupStatusTone, .error)
        XCTAssertEqual(
            store.openAtStartupStatusMessage,
            "SureForge Capture is enabled to open at login, but macOS still requires approval in System Settings > General > Login Items, where it is listed as BugNarrator. Details: The login item could not be updated."
        )
    }

    func testProviderFallbackBaseURLsCoverEveryAIProviderCase() {
        for provider in AIProvider.allCases {
            XCTAssertNotNil(
                SettingsStore.providerFallbackBaseURLs[provider],
                "Missing fallback URL for AIProvider.\(provider.rawValue); update SettingsStore.providerFallbackBaseURLs."
            )
        }
        XCTAssertEqual(
            SettingsStore.providerFallbackBaseURLs.count,
            AIProvider.allCases.count,
            "providerFallbackBaseURLs must contain exactly one entry per AIProvider case."
        )
    }

    func testFallbackBaseURLReturnsParseableURLForEveryProvider() {
        for provider in AIProvider.allCases {
            let url = SettingsStore.fallbackBaseURL(for: provider)
            XCTAssertFalse(url.absoluteString.isEmpty, "fallbackBaseURL produced an empty URL for \(provider.rawValue).")
            XCTAssertNotNil(url.host, "fallbackBaseURL for \(provider.rawValue) has no host: \(url.absoluteString).")
        }
    }

    func testDisablingSystemAudioCaptureAtRuntimeResetsSystemAudioSource() {
        let suiteName = "BugNarrator-RecordingAudioRuntimeResetTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.systemAudioCaptureEnabled = true
        store.recordingAudioSource = .microphoneAndSystemAudio
        XCTAssertEqual(store.recordingAudioSource, .microphoneAndSystemAudio)

        // Disabling capture at runtime must reset a system-audio source to
        // microphone and write that normalized value back (the didSet rule).
        store.systemAudioCaptureEnabled = false

        XCTAssertEqual(store.recordingAudioSource, .microphone)
        XCTAssertEqual(defaults.string(forKey: "settings.recordingAudioSource"), RecordingAudioSource.microphone.rawValue)
        XCTAssertFalse(defaults.bool(forKey: "settings.systemAudioCaptureEnabled"))
    }

    func testRecordingAudioPreferencesUseUnchangedDefaultsKeys() {
        let suiteName = "BugNarrator-RecordingAudioKeyStabilityTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Seed the exact persisted keys as older builds wrote them; the store must
        // still load them (no rename) after the RecordingPreferencesStore extraction.
        defaults.set(true, forKey: "settings.systemAudioCaptureEnabled")
        defaults.set(RecordingAudioSource.microphoneAndSystemAudio.rawValue, forKey: "settings.recordingAudioSource")
        defaults.set(true, forKey: "settings.hasAcceptedSystemAudioRecordingConsent")
        defaults.set(true, forKey: "settings.suppressSystemAudioExplainer")

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertTrue(store.systemAudioCaptureEnabled)
        XCTAssertEqual(store.recordingAudioSource, .microphoneAndSystemAudio)
        XCTAssertTrue(store.hasAcceptedSystemAudioRecordingConsent)
        XCTAssertTrue(store.suppressSystemAudioExplainer)

        // Mutations write back to the identical keys and survive a reload.
        store.hasAcceptedSystemAudioRecordingConsent = false
        store.suppressSystemAudioExplainer = false
        XCTAssertFalse(defaults.bool(forKey: "settings.hasAcceptedSystemAudioRecordingConsent"))
        XCTAssertFalse(defaults.bool(forKey: "settings.suppressSystemAudioExplainer"))

        let reloaded = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertTrue(reloaded.systemAudioCaptureEnabled)
        XCTAssertEqual(reloaded.recordingAudioSource, .microphoneAndSystemAudio)
        XCTAssertFalse(reloaded.hasAcceptedSystemAudioRecordingConsent)
        XCTAssertFalse(reloaded.suppressSystemAudioExplainer)

        XCTAssertEqual(RecordingPreferencesStore.Keys.systemAudioCaptureEnabled, "settings.systemAudioCaptureEnabled")
        XCTAssertEqual(RecordingPreferencesStore.Keys.recordingAudioSource, "settings.recordingAudioSource")
        XCTAssertEqual(RecordingPreferencesStore.Keys.hasAcceptedSystemAudioRecordingConsent, "settings.hasAcceptedSystemAudioRecordingConsent")
        XCTAssertEqual(RecordingPreferencesStore.Keys.suppressSystemAudioExplainer, "settings.suppressSystemAudioExplainer")
    }

    func testLoadDoesNotWriteRecordingAudioSourceWhenNoNormalizationIsNeeded() {
        let suiteName = "BugNarrator-RecordingAudioNoSpuriousWriteTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Fresh install: nothing stored, so the source defaults to microphone and
        // needs no normalization. load() must NOT write the key back (mirrors the
        // old code, which only persisted inside the normalization branch).
        _ = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertNil(defaults.object(forKey: "settings.recordingAudioSource"))
    }

    func testRecordingPreferencesStorePersistsAndNormalizesDirectly() {
        let suiteName = "BugNarrator-RecordingPreferencesStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = RecordingPreferencesStore(defaults: defaults)

        // Normalization: a system-audio source with capture disabled -> microphone;
        // otherwise the source (and microphone) is kept as-is.
        XCTAssertEqual(store.normalizedRecordingAudioSource(.systemAudio, systemAudioCaptureEnabled: false), .microphone)
        XCTAssertEqual(store.normalizedRecordingAudioSource(.microphoneAndSystemAudio, systemAudioCaptureEnabled: false), .microphone)
        XCTAssertEqual(store.normalizedRecordingAudioSource(.systemAudio, systemAudioCaptureEnabled: true), .systemAudio)
        XCTAssertEqual(store.normalizedRecordingAudioSource(.microphone, systemAudioCaptureEnabled: false), .microphone)

        // Persist round-trips to the exact keys.
        store.persist(systemAudioCaptureEnabled: true)
        store.persist(recordingAudioSource: .microphoneAndSystemAudio)
        store.persist(hasAcceptedSystemAudioRecordingConsent: true)
        store.persist(suppressSystemAudioExplainer: true)
        XCTAssertTrue(defaults.bool(forKey: "settings.systemAudioCaptureEnabled"))
        XCTAssertEqual(defaults.string(forKey: "settings.recordingAudioSource"), RecordingAudioSource.microphoneAndSystemAudio.rawValue)
        XCTAssertTrue(defaults.bool(forKey: "settings.hasAcceptedSystemAudioRecordingConsent"))
        XCTAssertTrue(defaults.bool(forKey: "settings.suppressSystemAudioExplainer"))
    }

    func testGitHubRepositoryOwnerNameChangesCascadeToClearRepositoryID() {
        let suiteName = "BugNarrator-GitHubTrackerCascadeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.githubRepositoryOwner = "acme"
        store.githubRepositoryName = "bugnarrator"
        store.githubRepositoryID = "repo-123"

        // A case/diacritic-only owner change must NOT clear the repository id.
        store.githubRepositoryOwner = "ACME"
        XCTAssertEqual(store.githubRepositoryID, "repo-123")

        // A material owner change clears the id and persists the empty value.
        store.githubRepositoryOwner = "other-org"
        XCTAssertEqual(store.githubRepositoryID, "")
        XCTAssertEqual(defaults.string(forKey: "settings.githubRepositoryID"), "")

        // Same for the repository name: case-only keeps the id, material clears it.
        store.githubRepositoryID = "repo-456"
        store.githubRepositoryName = "BUGNARRATOR"
        XCTAssertEqual(store.githubRepositoryID, "repo-456")
        store.githubRepositoryName = "different-repo"
        XCTAssertEqual(store.githubRepositoryID, "")
        XCTAssertEqual(defaults.string(forKey: "settings.githubRepositoryID"), "")
    }

    func testSelectingATrackerTargetKeepsItsID() {
        let suiteName = "BugNarrator-TrackerSelectionTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        store.selectGitHubRepository(GitHubRepositoryOption(repositoryID: "repo-1", owner: "acme", name: "app", description: nil))
        store.selectJiraProject(JiraProjectOption(projectID: "10000", key: "FM", name: "FileMaker"))
        store.selectJiraIssueType(JiraIssueTypeOption(id: "10001", name: "Task"))

        XCTAssertEqual(store.githubRepositoryID, "repo-1")
        XCTAssertEqual(store.jiraProjectID, "10000")
        XCTAssertEqual(store.jiraIssueTypeID, "10001")
    }

    func testJiraProjectKeyAndIssueTypeChangesCascadeToClearIDs() {
        let suiteName = "BugNarrator-JiraTrackerCascadeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        store.jiraProjectKey = "UCAP"
        store.jiraProjectID = "10001"
        // A normalized-equal project-key change (case/whitespace) keeps the id.
        store.jiraProjectKey = " ucap "
        XCTAssertEqual(store.jiraProjectID, "10001")
        // A material project-key change clears the id and persists empty.
        store.jiraProjectKey = "OPS"
        XCTAssertEqual(store.jiraProjectID, "")
        XCTAssertEqual(defaults.string(forKey: "settings.jiraProjectID"), "")

        store.jiraIssueType = "Task"
        store.jiraIssueTypeID = "10100"
        // A case-only issue-type change keeps the type id.
        store.jiraIssueType = "task"
        XCTAssertEqual(store.jiraIssueTypeID, "10100")
        // A material issue-type change clears the id and persists empty.
        store.jiraIssueType = "Bug"
        XCTAssertEqual(store.jiraIssueTypeID, "")
        XCTAssertEqual(defaults.string(forKey: "settings.jiraIssueTypeID"), "")
    }

    func testTrackerExportSettingsUseUnchangedDefaultsKeys() {
        let suiteName = "BugNarrator-TrackerExportKeyStabilityTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Seed the exact literal keys as older builds wrote them.
        defaults.set("acme", forKey: "settings.githubRepositoryOwner")
        defaults.set("bugnarrator", forKey: "settings.githubRepositoryName")
        defaults.set("repo-1", forKey: "settings.githubRepositoryID")
        defaults.set("bug, ui", forKey: "settings.githubDefaultLabels")
        defaults.set("https://example.atlassian.net", forKey: "settings.jiraBaseURL")
        defaults.set("UCAP", forKey: "settings.jiraProjectKey")
        defaults.set("10001", forKey: "settings.jiraProjectID")
        defaults.set("Task", forKey: "settings.jiraIssueType")
        defaults.set("10100", forKey: "settings.jiraIssueTypeID")

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertEqual(store.githubRepositoryOwner, "acme")
        XCTAssertEqual(store.githubRepositoryName, "bugnarrator")
        XCTAssertEqual(store.githubRepositoryID, "repo-1")
        XCTAssertEqual(store.githubDefaultLabels, "bug, ui")
        XCTAssertEqual(store.jiraBaseURL, "https://example.atlassian.net")
        XCTAssertEqual(store.jiraProjectKey, "UCAP")
        XCTAssertEqual(store.jiraProjectID, "10001")
        XCTAssertEqual(store.jiraIssueType, "Task")
        XCTAssertEqual(store.jiraIssueTypeID, "10100")

        // Mutations write back to the identical keys and survive a reload.
        store.githubDefaultLabels = "bug"
        store.jiraBaseURL = "https://other.atlassian.net"
        let reloaded = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertEqual(reloaded.githubDefaultLabels, "bug")
        XCTAssertEqual(reloaded.jiraBaseURL, "https://other.atlassian.net")
        XCTAssertEqual(reloaded.githubRepositoryOwner, "acme")
        XCTAssertEqual(reloaded.jiraProjectKey, "UCAP")

        XCTAssertEqual(TrackerExportSettingsStore.Keys.githubRepositoryOwner, "settings.githubRepositoryOwner")
        XCTAssertEqual(TrackerExportSettingsStore.Keys.githubRepositoryName, "settings.githubRepositoryName")
        XCTAssertEqual(TrackerExportSettingsStore.Keys.githubRepositoryID, "settings.githubRepositoryID")
        XCTAssertEqual(TrackerExportSettingsStore.Keys.githubDefaultLabels, "settings.githubDefaultLabels")
        XCTAssertEqual(TrackerExportSettingsStore.Keys.jiraBaseURL, "settings.jiraBaseURL")
        XCTAssertEqual(TrackerExportSettingsStore.Keys.jiraProjectKey, "settings.jiraProjectKey")
        XCTAssertEqual(TrackerExportSettingsStore.Keys.jiraProjectID, "settings.jiraProjectID")
        XCTAssertEqual(TrackerExportSettingsStore.Keys.jiraIssueType, "settings.jiraIssueType")
        XCTAssertEqual(TrackerExportSettingsStore.Keys.jiraIssueTypeID, "settings.jiraIssueTypeID")
    }

    func testTrackerExportSettingsStorePersistsDirectly() {
        let suiteName = "BugNarrator-TrackerExportSettingsStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = TrackerExportSettingsStore(defaults: defaults)
        store.persist(githubRepositoryOwner: "acme")
        store.persist(githubRepositoryName: "bugnarrator")
        store.persist(githubRepositoryID: "r1")
        store.persist(githubDefaultLabels: "bug")
        store.persist(jiraBaseURL: "https://x.atlassian.net")
        store.persist(jiraProjectKey: "UCAP")
        store.persist(jiraProjectID: "p1")
        store.persist(jiraIssueType: "Task")
        store.persist(jiraIssueTypeID: "t1")

        XCTAssertEqual(defaults.string(forKey: "settings.githubRepositoryOwner"), "acme")
        XCTAssertEqual(defaults.string(forKey: "settings.githubRepositoryName"), "bugnarrator")
        XCTAssertEqual(defaults.string(forKey: "settings.githubRepositoryID"), "r1")
        XCTAssertEqual(defaults.string(forKey: "settings.githubDefaultLabels"), "bug")
        XCTAssertEqual(defaults.string(forKey: "settings.jiraBaseURL"), "https://x.atlassian.net")
        XCTAssertEqual(defaults.string(forKey: "settings.jiraProjectKey"), "UCAP")
        XCTAssertEqual(defaults.string(forKey: "settings.jiraProjectID"), "p1")
        XCTAssertEqual(defaults.string(forKey: "settings.jiraIssueType"), "Task")
        XCTAssertEqual(defaults.string(forKey: "settings.jiraIssueTypeID"), "t1")
    }

    // MARK: - First-run onboarding (#357)

    func testFirstRunOnboardingFlagStartsFalseAndPersists() {
        let suiteName = "BugNarrator-FirstRunOnboarding-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertFalse(
            first.hasCompletedFirstRunOnboarding,
            "A fresh install has not been through the tour."
        )

        first.markFirstRunOnboardingCompleted()
        XCTAssertTrue(first.hasCompletedFirstRunOnboarding)

        let second = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertTrue(
            second.hasCompletedFirstRunOnboarding,
            "Skipping has to survive a relaunch, or an unconfigured user is re-prompted every launch."
        )
    }

    /// Reads the live assignments rather than a stored flag, so it stays honest
    /// after `migrateLegacyBuiltInHotkeysIfNeeded` strips the 1.0.11 built-ins.
    func testHasAnyCaptureHotkeyAssignedTracksLiveAssignments() {
        let suiteName = "BugNarrator-CaptureHotkeyAssigned-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertFalse(
            store.hasAnyCaptureHotkeyAssigned,
            "Capture hotkeys ship unbound by the 1.0.11 decision."
        )

        guard let suggestion = store.suggestedShortcutIfAvailable(for: .captureScreenshot) else {
            return XCTFail("Expected a suggested shortcut for the screenshot action.")
        }

        store.screenshotHotkeyShortcut = suggestion
        XCTAssertTrue(store.hasAnyCaptureHotkeyAssigned)

        store.screenshotHotkeyShortcut = .disabled
        XCTAssertFalse(
            store.hasAnyCaptureHotkeyAssigned,
            "Clearing the last binding must report unassigned again, not latch on."
        )
    }


    // MARK: - Privacy defaults (#952)

    /// Copying a full transcript to the system pasteboard on every save is a
    /// privacy-adjacent side effect, so it is opt-in. Pinned because a silent
    /// flip back to `true` would re-introduce undisclosed clipboard exposure.
    func testAutoCopyTranscriptIsOffByDefault() {
        let suiteName = "BugNarrator-AutoCopyDefault-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())

        XCTAssertFalse(
            store.autoCopyTranscript,
            "A fresh install must not put transcripts on the clipboard without being asked."
        )
    }

    /// The other half of the default flip: someone who deliberately turned
    /// auto-copy ON keeps it. Only users who never touched the toggle move.
    func testExplicitAutoCopyChoiceSurvivesTheNewDefault() {
        let suiteName = "BugNarrator-AutoCopyExplicit-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        first.autoCopyTranscript = true

        let second = makeIsolatedSettingsStore(defaults: defaults, keychainService: MockKeychainService())
        XCTAssertTrue(
            second.autoCopyTranscript,
            "An explicit opt-in must outlive the default change."
        )
    }

}

/// One row of the shared URL table the two ports have to agree about.
private struct PlaintextEndpointURLTableEntry: Decodable {
    /// The URL, as the app can be given it.
    let url: String

    /// The host of the URL, as it was written.
    let host: String

    /// Whether the app may send a secret to it over plaintext HTTP.
    let trusted: Bool

    /// Why the answer is what it is.
    let note: String
}

/// One row of the shared host table the two classifiers have to agree about.
private struct PlaintextEndpointHostTableEntry: Decodable {
    /// The host, as the app can be given it.
    let host: String

    /// Whether the app may send a secret to it over plaintext HTTP.
    let trusted: Bool

    /// Why the answer is what it is.
    let note: String
}
