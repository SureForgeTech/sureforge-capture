import AVFoundation
import CoreGraphics
import SwiftUI

/// The first-run welcome tour (#357).
///
/// Every decision this view makes about *what* to show lives in `OnboardingFlow`
/// so it can be unit tested; this file is presentation only. That split is a
/// direct response to #918, where a SwiftUI-only decision no test could reach
/// broke the Settings tabs.
///
/// The tour never configures anything itself. The provider step routes into the
/// existing AI Engines pane rather than duplicating provider UI, and the hotkey
/// step applies suggestions only on an explicit press — nothing here rebinds a
/// shortcut or spends a credential on the user's behalf.
struct WelcomeView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss

    /// Read from `AVCaptureDevice` rather than plumbed through a service, which
    /// is how `MenuBarView+SetupBanner` already reads it in this layer.
    ///
    /// Held as state and refreshed on re-activation because the user leaves the
    /// app to answer the system prompt, and macOS does not publish the change.
    @State private var microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var screenshotAccessGranted = CGPreflightScreenCaptureAccess()
    @State private var stepIndex = 0
    @State private var showSkipConfirmation = false

    private let steps = OnboardingStep.allCases

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Divider()

            ScrollView {
                Group {
                    if OnboardingFlow.isFullyConfigured(snapshot) {
                        allSetPanel
                    } else {
                        stepPanel
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            footer
        }
        .frame(minWidth: 520, minHeight: 460)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            refreshMicrophoneStatus()
            screenshotAccessGranted = CGPreflightScreenCaptureAccess()
            advanceToFirstIncompleteStep()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshMicrophoneStatus()
            screenshotAccessGranted = CGPreflightScreenCaptureAccess()
        }
        .confirmationDialog(
            skipConfirmationTitle,
            isPresented: $showSkipConfirmation,
            titleVisibility: .visible
        ) {
            Button("Skip Setup", role: .destructive) {
                finish()
            }
            Button("Keep Setting Up", role: .cancel) {}
        } message: {
            Text(skipConfirmationMessage)
        }
    }

    // MARK: - Snapshot

    /// The plain-value view of readiness that every decision below reads from.
    ///
    /// `notDetermined` maps to `false`: during onboarding we are asking, not
    /// reacting to a failure, so "not yet answered" is not "granted".
    var snapshot: OnboardingSnapshot {
        OnboardingSnapshot(
            hasUsableAIProviderCredential: settingsStore.hasUsableAIProviderCredential,
            providerConfigurationIsCompatible: settingsStore.aiProviderCompatibilityIssue == nil,
            microphoneAuthorized: microphoneStatus == .authorized,
            hasAnyCaptureHotkeyAssigned: settingsStore.hasAnyCaptureHotkeyAssigned
        )
    }

    private var currentStep: OnboardingStep {
        steps[min(max(stepIndex, 0), steps.count - 1)]
    }

    /// Whether a working provider is already in use, or the choice has to be
    /// offered (#1504). The decision lives in OnboardingFlow; this view only
    /// renders it.
    private var providerStepState: OnboardingFlow.ProviderStepState {
        OnboardingFlow.providerStepState(
            in: snapshot,
            providerName: settingsStore.aiProvider.displayName
        )
    }

    /// The name of the provider already in use, when there is one.
    private var inUseProviderName: String? {
        if case .inUse(let providerName) = providerStepState {
            return providerName
        }

        return nil
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Welcome to SureForge Capture")
                .font(.largeTitle.weight(.bold))

            Text("Record what you are testing, narrate the problem out loud, and get a written transcript with the issues already pulled out. Three quick things and you are recording.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            stepIndicator
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stepIndicator: some View {
        HStack(spacing: 14) {
            ForEach(steps) { step in
                let complete = OnboardingFlow.isComplete(step, in: snapshot)
                Label {
                    Text(step.title)
                        .font(.caption)
                        .foregroundStyle(step == currentStep ? .primary : .secondary)
                } icon: {
                    Image(systemName: complete ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(complete ? Color.green : Color.secondary)
                }
                .accessibilityLabel("\(step.title): \(complete ? "done" : "not done yet")")
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Terminal state

    private var allSetPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("You are all set", systemImage: "checkmark.seal.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.green)

            Text("Your AI provider, microphone access, and capture hotkeys are all configured. Start a session from the menu bar whenever you are ready.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Steps

    @ViewBuilder
    private var stepPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(currentStep.title)
                .font(.title3.weight(.semibold))

            switch currentStep {
            case .provider:
                providerStep
            case .microphone:
                microphoneStep
            case .hotkeys:
                hotkeyStep
            }
        }
    }

    @ViewBuilder
    private var providerStep: some View {
        stepBody(
            detail: "Choose a provider for transcription. Each choice below selects that provider and opens the AI Engines pane, where the download or the key field is. Nothing is downloaded and nothing is sent until you click it there.",
            isComplete: OnboardingFlow.isComplete(.provider, in: snapshot),
            completeMessage: "Provider ready."
        )

        if let providerName = inUseProviderName {
            Label("You are using \(providerName).", systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.green)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let compatibilityIssue = settingsStore.aiProviderCompatibilityIssue {
            Label(compatibilityIssue, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }

        if appState.providerSettingsControlsDisabled {
            Text("The provider cannot be changed while a recording, a transcription or an issue extraction is in progress.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        VStack(alignment: .leading, spacing: 10) {
            ForEach(OnboardingProviderChoice.allCases) { choice in
                providerChoiceButton(choice)
            }
        }

        Button("Other providers") {
            openAIEnginesSettings()
        }
        .buttonStyle(.link)
        .help("Opens the AI Engines pane, where every provider is listed.")
        .accessibilityHint("Opens Settings on the AI Engines pane, where the other providers are listed.")

        Text("This is the only step that gates transcription. The other two make SureForge Capture nicer to use, and you can skip them here — recording still needs microphone access when its audio source uses the microphone, and hotkeys are optional.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// One provider choice, with its price in the same control so the cost is
    /// never only visual.
    private func providerChoiceButton(_ choice: OnboardingProviderChoice) -> some View {
        Button {
            choose(choice)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.title)
                    .font(.headline)
                Text(choice.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .disabled(appState.providerSettingsControlsDisabled)
        .accessibilityLabel(choice.accessibilityLabel)
        .accessibilityHint(choice.accessibilityHint)
    }

    @ViewBuilder
    private var microphoneStep: some View {
        stepBody(
            detail: "SureForge Capture records your narration, so macOS needs to grant it microphone access.",
            isComplete: OnboardingFlow.isComplete(.microphone, in: snapshot),
            completeMessage: "Microphone access granted."
        )

        switch microphoneStatus {
        case .notDetermined:
            Button("Allow Microphone Access") {
                requestMicrophoneAccess()
            }
            .help("Asks macOS for microphone access. You can also grant it later, the first time you record.")
        case .denied, .restricted:
            VStack(alignment: .leading, spacing: 8) {
                Text("macOS is currently blocking microphone access for SureForge Capture. Turn on BugNarrator (SureForge Capture) in System Settings, then return here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Open Microphone Settings") {
                    appState.openMicrophonePrivacySettings()
                }
            }
        default:
            EmptyView()
        }

        Divider()

        Label("Screen Recording for screenshots", systemImage: "camera.viewfinder")
            .font(.subheadline.weight(.semibold))
        if screenshotAccessGranted {
            Label("Screen Recording access granted.", systemImage: "checkmark.circle")
                .font(.footnote)
        } else {
            Text("Optional. Grant Screen Recording access if you want to add screenshots while narrating a session.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Screen Recording Settings") {
                appState.openScreenRecordingPrivacySettings()
            }
        }
    }

    @ViewBuilder
    private var hotkeyStep: some View {
        stepBody(
            detail: "Global shortcuts let you start, stop, and grab a screenshot without leaving the app you are testing. SureForge Capture ships with none bound, so nothing of yours is overwritten.",
            isComplete: OnboardingFlow.isComplete(.hotkeys, in: snapshot),
            completeMessage: "At least one capture hotkey is assigned."
        )

        VStack(alignment: .leading, spacing: 6) {
            ForEach(settingsStore.hotkeyAssignments, id: \.action) { assignment in
                HStack {
                    Text(assignment.action.title)
                        .font(.footnote)
                    Spacer()
                    Text(assignment.shortcut.isEnabled ? assignment.shortcut.displayString : "Not assigned")
                        .font(.footnote.monospaced())
                        .foregroundStyle(assignment.shortcut.isEnabled ? .primary : .secondary)
                }
            }
        }

        if !availableSuggestions.isEmpty {
            Button("Use Suggested Shortcuts") {
                applySuggestedShortcuts()
            }
            .help("Applies the recommended shortcut to every capture action that is still unassigned.")
        }

        Text("Nothing is bound until you press the button, and you can change any of these later in Settings › General.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func stepBody(detail: String, isComplete: Bool, completeMessage: String) -> some View {
        Text(detail)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        if isComplete {
            Label(completeMessage, systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.green)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Button("Skip Setup") {
                skip()
            }
            .buttonStyle(.borderless)
            .accessibilityHint("Closes the tour. Anything left unconfigured stays unconfigured.")

            Spacer()

            if !OnboardingFlow.isFullyConfigured(snapshot) {
                Button("Back") {
                    stepIndex = max(stepIndex - 1, 0)
                }
                .disabled(stepIndex == 0)
            }

            Button(primaryButtonTitle) {
                if isOnLastStep || OnboardingFlow.isFullyConfigured(snapshot) {
                    finish()
                } else {
                    stepIndex = min(stepIndex + 1, steps.count - 1)
                }
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var isOnLastStep: Bool {
        stepIndex >= steps.count - 1
    }

    private var primaryButtonTitle: String {
        isOnLastStep || OnboardingFlow.isFullyConfigured(snapshot) ? "Done" : "Next"
    }

    // MARK: - Skip copy

    private var skipConfirmationTitle: String {
        "Skip setup?"
    }

    /// Names only the steps that actually block transcription, rather than warning
    /// about every incomplete one — skipping the hotkey step costs nothing.
    private var skipConfirmationMessage: String {
        let blocking = OnboardingFlow.transcriptionBlockingIncompleteSteps(in: snapshot)
        guard !blocking.isEmpty else {
            return "You can reopen this tour any time from Help › Show Welcome Tour."
        }

        let names = blocking.map(\.title).joined(separator: ", ")
        return "SureForge Capture cannot transcribe a recording until this is done: \(names). You can finish it later in Settings, or reopen this tour from Help › Show Welcome Tour."
    }

    // MARK: - Actions

    /// Opens on the first thing the user actually still needs, so a partially
    /// configured install is not walked through fields it has already filled in.
    private func advanceToFirstIncompleteStep() {
        guard let first = OnboardingFlow.firstIncompleteStep(in: snapshot),
              let index = steps.firstIndex(of: first) else {
            return
        }

        stepIndex = index
    }

    /// Selects the provider and sends the user to the pane where the rest of
    /// the setup is (#1504).
    ///
    /// Choosing never deletes a saved key: the provider is set with the
    /// existing setter, which leaves the stored credential alone, so a person
    /// who picks the other provider can come back to the one they had.
    ///
    /// Nothing is downloaded and nothing is sent from here — the download and
    /// the key field are in the pane this opens.
    private func choose(_ choice: OnboardingProviderChoice) {
        // The mutation itself is guarded, not only the button that starts it:
        // a recording that is running must go to the provider it was started
        // with (#1504).
        guard appState.selectAIProvider(choice.provider) else {
            return
        }

        openAIEnginesSettings()
    }

    /// Opens Settings on the AI Engines pane, where the provider setup is.
    private func openAIEnginesSettings() {
        appState.openSettings(onSection: .aiEngines)
    }

    private func refreshMicrophoneStatus() {
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    }

    private func requestMicrophoneAccess() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            Task { @MainActor in
                refreshMicrophoneStatus()
            }
        }
    }

    private var availableSuggestions: [(action: HotkeyAction, shortcut: HotkeyShortcut)] {
        settingsStore.hotkeyAssignments.compactMap { assignment in
            guard !assignment.shortcut.isEnabled,
                  let suggestion = settingsStore.suggestedShortcutIfAvailable(for: assignment.action) else {
                return nil
            }

            return (assignment.action, suggestion)
        }
    }

    /// Only fills empty slots. A shortcut the user already chose is never
    /// replaced, and `migrateLegacyBuiltInHotkeysIfNeeded` is untouched — this
    /// is an offer, not a restoration of the 1.0.11 built-in defaults.
    private func applySuggestedShortcuts() {
        for suggestion in availableSuggestions {
            switch suggestion.action {
            case .startRecording:
                settingsStore.startRecordingHotkeyShortcut = suggestion.shortcut
            case .stopRecording:
                settingsStore.stopRecordingHotkeyShortcut = suggestion.shortcut
            case .captureScreenshot:
                settingsStore.screenshotHotkeyShortcut = suggestion.shortcut
            }
        }
    }

    private func skip() {
        if OnboardingFlow.transcriptionBlockingIncompleteSteps(in: snapshot).isEmpty {
            finish()
        } else {
            showSkipConfirmation = true
        }
    }

    /// Skipping and completing are the same thing on purpose: dismissing the
    /// tour has to be durable, or an unconfigured user is re-prompted on every
    /// launch. The launch path already stamps the flag when it presents the
    /// window, which is what makes the close box equivalent too; this call is
    /// what covers the Help-menu reopen. Neither fabricates readiness — the
    /// finish-setup banner (#378) and the recording gate still see real state.
    private func finish() {
        settingsStore.markFirstRunOnboardingCompleted()
        dismiss()
    }
}
