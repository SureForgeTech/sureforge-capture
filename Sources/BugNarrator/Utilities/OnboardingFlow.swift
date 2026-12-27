import Foundation

/// The steps a first-run user is walked through (#357).
///
/// Order is the order they are presented in, and it is deliberate: the provider
/// step comes first because it is the only one that gates transcription
/// (`AppState.needsAPIKeySetup`). Microphone and hotkeys improve the experience
/// and do not block transcription — the microphone still gates the recording
/// start itself, on both ports (#1270, recorded in the parity matrix).
enum OnboardingStep: String, CaseIterable, Identifiable, Sendable {
    case provider
    case microphone
    case hotkeys

    var id: String { rawValue }

    var title: String {
        switch self {
        case .provider: return "Choose an AI provider"
        case .microphone: return "Allow microphone access"
        case .hotkeys: return "Set capture hotkeys"
        }
    }

    /// Whether skipping this step leaves the user unable to transcribe.
    ///
    /// Only the provider step does. This is what keeps the flow honest about
    /// which steps are genuinely required versus merely recommended — this
    /// rule gates transcription only (#1270). What gates the recording start
    /// is a separate decision, recorded in the parity matrix's first-run row.
    var blocksTranscription: Bool {
        self == .provider
    }
}

/// A snapshot of everything the flow needs, as plain values.
///
/// Deliberately not a reference to `SettingsStore`/`AppState`: keeping the
/// inputs primitive is what makes the gating logic testable without standing up
/// an app, and it forces the caller to be explicit about how it maps ambiguous
/// system state (notably `AVAuthorizationStatus.notDetermined`).
struct OnboardingSnapshot: Equatable, Sendable {
    /// Mirrors `SettingsStore.hasUsableAIProviderCredential`.
    let hasUsableAIProviderCredential: Bool
    /// Mirrors `SettingsStore.aiProviderCompatibilityIssue == nil`.
    let providerConfigurationIsCompatible: Bool
    /// True only for an explicit grant. `notDetermined` should map to `false`
    /// here — during onboarding we are asking, not reacting to a failure.
    let microphoneAuthorized: Bool
    /// True when at least one capture hotkey is assigned.
    let hasAnyCaptureHotkeyAssigned: Bool

    init(
        hasUsableAIProviderCredential: Bool,
        providerConfigurationIsCompatible: Bool,
        microphoneAuthorized: Bool,
        hasAnyCaptureHotkeyAssigned: Bool
    ) {
        self.hasUsableAIProviderCredential = hasUsableAIProviderCredential
        self.providerConfigurationIsCompatible = providerConfigurationIsCompatible
        self.microphoneAuthorized = microphoneAuthorized
        self.hasAnyCaptureHotkeyAssigned = hasAnyCaptureHotkeyAssigned
    }
}

/// What a launch is allowed to open unprompted — at most one thing (#357).
enum LaunchPresentation: Equatable, Sendable {
    case welcome
    case changelog
    case none
}

/// Pure step-gating for the first-run flow (#357).
///
/// Every decision the welcome sheet makes lives here so it can be tested
/// without SwiftUI. A previous change on this surface (#918) shipped a
/// SwiftUI-only decision that unit tests could not reach and that broke the
/// Settings tabs; keeping the logic pure is the direct response to that.
enum OnboardingFlow {
    /// Whether a given step is already satisfied.
    static func isComplete(_ step: OnboardingStep, in snapshot: OnboardingSnapshot) -> Bool {
        switch step {
        case .provider:
            // Both halves matter: a credential that fails compatibility (for
            // example whisper-1 selected on a local provider) is not a usable
            // setup even though the credential check passes.
            return snapshot.hasUsableAIProviderCredential && snapshot.providerConfigurationIsCompatible
        case .microphone:
            return snapshot.microphoneAuthorized
        case .hotkeys:
            return snapshot.hasAnyCaptureHotkeyAssigned
        }
    }

    /// The first step still needing attention, or `nil` when everything is set.
    static func firstIncompleteStep(in snapshot: OnboardingSnapshot) -> OnboardingStep? {
        OnboardingStep.allCases.first { !isComplete($0, in: snapshot) }
    }

    /// Every step satisfied — the "you're all set" terminal state, so a
    /// returning user who reopens the tour is not walked through fields they
    /// have already filled in.
    static func isFullyConfigured(_ snapshot: OnboardingSnapshot) -> Bool {
        firstIncompleteStep(in: snapshot) == nil
    }

    /// Whether to present the flow unprompted on launch.
    ///
    /// Three independent reasons not to: the user has already been through it
    /// (or skipped it), there is nothing left to tell them, or they already
    /// have recorded sessions.
    ///
    /// That last gate is load-bearing, not belt-and-braces. Capture hotkeys
    /// ship unbound by the 1.0.11 decision — `migrateLegacyBuiltInHotkeysIfNeeded`
    /// strips the old built-ins — so `isFullyConfigured` is false for very
    /// nearly every existing install. Without `hasExistingUserState`, upgrading
    /// into this feature would greet every long-time user with a setup tour,
    /// which is exactly what this ticket forbids.
    ///
    /// It also keeps this flow and the What's New sheet (#386) mutually
    /// exclusive by construction: the changelog auto-shows only when there *is*
    /// existing user state, and this one only when there is not, so a launch can
    /// never open both windows at once.
    static func shouldPresentOnLaunch(
        hasCompletedFirstRunOnboarding: Bool,
        hasExistingUserState: Bool,
        snapshot: OnboardingSnapshot
    ) -> Bool {
        guard !hasCompletedFirstRunOnboarding else { return false }
        guard !hasExistingUserState else { return false }
        return !isFullyConfigured(snapshot)
    }

    /// The single window a launch may open unprompted.
    ///
    /// Originally the tour and the What's New sheet (#386) were argued to be
    /// mutually exclusive because their gates are opposites. A review of #357
    /// broke that reasoning: a pre-#357 user who saw the changelog (so a version
    /// is recorded), then deleted all local data (so there is no user state),
    /// then upgraded, satisfies both gates and gets two windows. Rather than
    /// patch that path, the precedence is made explicit here — the tour wins,
    /// because someone who still needs setup does not need release notes.
    static func launchPresentation(
        shouldPresentWelcome: Bool,
        shouldAutoShowChangelog: Bool
    ) -> LaunchPresentation {
        if shouldPresentWelcome {
            return .welcome
        }

        return shouldAutoShowChangelog ? .changelog : .none
    }

    /// Steps that still block transcription if left undone — what a skip
    /// warning should name, rather than warning about every incomplete step.
    static func transcriptionBlockingIncompleteSteps(in snapshot: OnboardingSnapshot) -> [OnboardingStep] {
        OnboardingStep.allCases.filter { $0.blocksTranscription && !isComplete($0, in: snapshot) }
    }

    // MARK: - The provider choice (#1504)

    /// What the provider step of the tour shows.
    ///
    /// A person who already has a working provider must be able to see which
    /// one is in use; a person without one must be offered a choice. The two
    /// are different states, so the state is decided here and the view only
    /// renders it.
    enum ProviderStepState: Equatable, Sendable {
        /// A working provider is already configured.
        case inUse(providerName: String)
        /// Nothing usable is configured yet, so the choice is offered.
        case chooseProvider
    }

    /// The provider step's state, decided from the same snapshot every other
    /// decision in this file reads.
    ///
    /// `providerName` is only the display name of the configured provider; it
    /// never decides the state, so a caller cannot make a configured install
    /// look unconfigured by passing the wrong name.
    static func providerStepState(in snapshot: OnboardingSnapshot, providerName: String) -> ProviderStepState {
        guard isComplete(.provider, in: snapshot) else {
            return .chooseProvider
        }

        return .inUse(providerName: providerName)
    }
}

/// The two ways a first-run user can get a working provider (#1504).
///
/// Both choices are plain provider selections: they set the provider with the
/// existing setter and open the AI Engines pane, where the download (Local
/// Parakeet) or the key field (OpenAI) is. Nothing is downloaded and nothing
/// is sent by choosing one — that needs a further click in the pane.
enum OnboardingProviderChoice: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// Free transcription on this Mac: no key, nothing uploaded, a model download.
    case localParakeet
    /// The user's own OpenAI key: the audio goes to OpenAI, and OpenAI bills them.
    case openAIKey

    var id: String { rawValue }

    /// The button title.
    var title: String {
        switch self {
        case .localParakeet:
            return "Free, on this Mac"
        case .openAIKey:
            return "Use my OpenAI key"
        }
    }

    /// The one-line explanation under the title. It says what the choice costs
    /// and what happens to the recording, because that is what the tour has to
    /// answer before anyone picks.
    var detail: String {
        switch self {
        case .localParakeet:
            return "Local Parakeet: no key, nothing is uploaded, about 2.5 GB download."
        case .openAIKey:
            return "Audio goes to OpenAI, and OpenAI bills you."
        }
    }

    /// The provider this choice selects.
    var provider: AIProvider {
        switch self {
        case .localParakeet:
            return .parakeetLocal
        case .openAIKey:
            return .openAI
        }
    }

    /// What VoiceOver reads for the choice: the title and the cost, in one
    /// label, so the price of the choice is never only visual.
    var accessibilityLabel: String {
        "\(title). \(detail)"
    }

    /// What VoiceOver says the choice does.
    var accessibilityHint: String {
        switch self {
        case .localParakeet:
            return "Selects Local Parakeet and opens Settings on the AI Engines pane, where the download is. Nothing is downloaded until you click it there."
        case .openAIKey:
            return "Selects OpenAI and opens Settings on the AI Engines pane, where the API key field is. Nothing is sent until you enter a key there."
        }
    }
}
