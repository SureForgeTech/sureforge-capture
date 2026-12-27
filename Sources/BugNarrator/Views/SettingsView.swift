import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var settingsStore: SettingsStore
    @State private var showDeleteAllLocalDataConfirmation = false
    @State private var selectedSection: SettingsSection = .general
    @State private var hasAppliedInitialSection = false

    /// The section Settings opens on. An install with no usable AI provider
    /// credential lands on `AI Engines` instead of `General` (#911), because the
    /// recording gate routes exactly that user here.
    ///
    /// Note this keys off credential presence, not full provider readiness:
    /// `hasUsableAIProviderCredential` returns `true` unconditionally for the
    /// local providers, which can still fail `aiProviderCompatibilityIssue`.
    /// Those users keep the existing `General` landing.
    ///
    /// Applied once, from `.onAppear`, guarded by `hasAppliedInitialSection`.
    ///
    /// It is deliberately NOT seeded via `State(initialValue:)` in a custom
    /// `init`. That approach shipped briefly and broke the Settings tabs
    /// outright: SwiftUI re-ran the initializer as `settingsStore` published,
    /// re-seeding the selection and snapping the segmented control back on
    /// every render, so no tab could be selected at all. Caught by
    /// `BugNarratorSettingsUITests` once #922 started running the UI suite.
    ///
    /// `hasProviderCompatibilityIssue` was added by #357: the welcome tour's
    /// provider step routes here, and a provider that has a credential but
    /// fails `aiProviderCompatibilityIssue` (whisper-1 on a local provider, an
    /// empty compatible-base-URL) would otherwise land on `General`, which
    /// cannot resolve it. It defaults to `false` so the #911 call sites and
    /// their meaning are unchanged.
    /// Pure, so the tests can call it without the main actor.
    nonisolated static func initialSection(
        hasUsableAIProviderCredential: Bool,
        hasProviderCompatibilityIssue: Bool = false
    ) -> SettingsSection {
        hasUsableAIProviderCredential && !hasProviderCompatibilityIssue ? .general : .aiEngines
    }

    /// The tabbed sections of Settings. A segmented `Picker` drives selection —
    /// macOS `TabView` does not expose addressable tab controls in this window,
    /// so a segmented control is the native, UI-testable equivalent (#355).
    enum SettingsSection: String, CaseIterable, Identifiable {
        case general = "General"
        case aiEngines = "AI Engines"
        case audio = "Audio"
        case integrations = "Integrations"
        case diagnostics = "Privacy"

        var id: String { rawValue }
        var title: String { rawValue }
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("SureForge Capture Settings")
                        .font(.title2.weight(.semibold))
                        .accessibilityIdentifier("settings.heading")

                    Text("Set up your AI provider, review workflow defaults, export destinations, and local diagnostics in one place.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                statusSummary

                Picker("Settings section", selection: $selectedSection) {
                    ForEach(SettingsSection.allCases) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("settings.tabs")
                .accessibilityLabel("Settings section")

                switch selectedSection {
                case .general:
                    generalTab
                case .aiEngines:
                    aiEnginesTab
                case .audio:
                    audioTab
                case .integrations:
                    integrationsTab
                case .diagnostics:
                    diagnosticsTab
                }

                if secureControlsDisabled {
                    Text("Credential changes are disabled while recording, transcription, extraction, or export is in progress.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .frame(minWidth: 660, minHeight: 580)
        .onAppear {
            guard !hasAppliedInitialSection else {
                return
            }

            hasAppliedInitialSection = true
            selectedSection = Self.initialSection(
                hasUsableAIProviderCredential: settingsStore.hasUsableAIProviderCredential,
                hasProviderCompatibilityIssue: settingsStore.aiProviderCompatibilityIssue != nil
            )
            applyRequestedSection()
        }
        .onChange(of: appState.requestedSettingsSection) { _, _ in
            applyRequestedSection()
        }
        .alert("Delete all local SureForge Capture data?", isPresented: $showDeleteAllLocalDataConfirmation) {
            Button("Delete All Data", role: .destructive) {
                Task {
                    await appState.deleteAllLocalData()
                }
            }

            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes local sessions, unfinished recordings, local diagnostics, and local export history from this Mac. Keychain credentials, settings, files you exported, and any temporary audio left by the local transcription helper stay until you remove them separately.")
        }
    }

    // MARK: - Tabs (pure UI grouping of the extracted panes; #355)

    private var generalTab: some View {
        settingsTabScroll {
            SettingsWorkflowDefaultsPane(settingsStore: settingsStore)

            SettingsGlobalHotkeysPane(
                settingsStore: settingsStore,
                secureControlsDisabled: secureControlsDisabled
            )
        }
    }

    /// Applies a pane another window asked for (#1504) and clears the
    /// request.
    ///
    /// The welcome tour's provider choice and the failed-issue notice both
    /// send the user to AI Engines, because that is where the provider
    /// credential and the local transcription download are. The request is
    /// applied once: a later open of Settings keeps the landing pane the
    /// rules below choose.
    private func applyRequestedSection() {
        guard let requested = appState.requestedSettingsSection else {
            return
        }

        switch requested {
        case .aiEngines:
            selectedSection = .aiEngines
        }

        appState.requestedSettingsSection = nil
    }

    private var aiEnginesTab: some View {
        settingsTabScroll {
            GroupBox("Before You Start") {
                VStack(alignment: .leading, spacing: 10) {
                    if settingsStore.aiProvider == .parakeetLocal {
                        Text("Local transcription is selected.")
                            .font(.headline)

                        Text("SureForge Capture will transcribe recordings on this Mac using Parakeet. No API key, no cloud upload, no cost. Install and start the local server below — recordings wait for transcription until it is running.")
                            .foregroundStyle(.secondary)

                        Text("Use the download controls below to install, start, or remove the local server.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } else {
                        Text("SureForge Capture requires your own AI provider configuration.")
                            .font(.headline)

                        Text("SureForge Capture does not ship with bundled AI access or credits. Configure your provider below before you transcribe a session or run issue extraction.")
                            .foregroundStyle(.secondary)

                        Text("Transcription and issue extraction use the selected provider and may incur charges on that provider account.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            AISetupSectionsView(
                appState: appState,
                settingsStore: settingsStore,
                secureControlsDisabled: secureControlsDisabled,
                localServer: appState.localTranscriptionManager
            )
        }
    }

    private var audioTab: some View {
        settingsTabScroll {
            SettingsRecordingAudioPane(
                settingsStore: settingsStore,
                secureControlsDisabled: secureControlsDisabled
            )

            SettingsPermissionsPane(
                appState: appState,
                settingsStore: settingsStore
            )
        }
    }

    private var integrationsTab: some View {
        settingsTabScroll {
            SettingsGitHubExportPane(
                appState: appState,
                settingsStore: settingsStore,
                secureControlsDisabled: secureControlsDisabled
            )

            SettingsJiraExportPane(
                appState: appState,
                settingsStore: settingsStore,
                secureControlsDisabled: secureControlsDisabled
            )
        }
    }

    private var diagnosticsTab: some View {
        settingsTabScroll {
            SettingsDiagnosticsPrivacyPane(
                appState: appState,
                settingsStore: settingsStore,
                secureControlsDisabled: secureControlsDisabled,
                showDeleteAllLocalDataConfirmation: $showDeleteAllLocalDataConfirmation
            )
        }
    }

    @ViewBuilder
    private func settingsTabScroll<Content: View>(
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    content()
                }
                .frame(width: max(0, geometry.size.width - 24), alignment: .leading)
                .padding(12)
            }
        }
        // Preserve the identifier the UI-test scroll helpers look for; only the
        // selected tab's scroll view is in the tree at a time.
        .accessibilityLabel("Settings scroll area")
    }

    private var statusSummary: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Setup Status")
                .font(.headline)

            HStack {
                settingsStatusRow(
                    title: settingsStore.aiProvider.statusTitle,
                    detail: settingsStore.supportsIssueExtraction
                        ? "Transcription and issue extraction"
                        : "Transcription only; issue extraction needs a chat provider",
                    status: openAIReadiness,
                    accessibilityLabel: "AI provider status: \(openAIReadiness.title)"
                )
                Button("Configure") {
                    selectedSection = .aiEngines
                }
                .accessibilityLabel("Configure AI provider")
            }

            Text("Optional exports — configure only the destinations you use.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button("GitHub Export: \(gitHubReadiness.title)") {
                    selectedSection = .integrations
                }
                .accessibilityLabel("GitHub export status: \(gitHubReadiness.title)")
                Button("Jira Export: \(jiraReadiness.title)") {
                    selectedSection = .integrations
                }
                .accessibilityLabel("Jira export status: \(jiraReadiness.title)")
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.quaternary, lineWidth: 1)
        )
    }

    private var secureControlsDisabled: Bool {
        appState.localServerControlsDisabled ||
            appState.issueExtractionController.issueExtractionSessionID != nil ||
            appState.exportDestinationInProgress != nil
    }

    private var openAIReadiness: SettingsReadinessStatus {
        SettingsReadiness.openAIReadiness(settingsStore)
    }

    private var gitHubReadiness: SettingsReadinessStatus {
        SettingsReadiness.gitHubReadiness(settingsStore)
    }

    private var jiraReadiness: SettingsReadinessStatus {
        SettingsReadiness.jiraReadiness(settingsStore)
    }

    @ViewBuilder
    private func labeledField<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        settingsLabeledField(title: title, content: content)
    }

    private func sectionIntro(_ text: String) -> some View {
        settingsSectionIntro(text)
    }

    private func settingsStatusRow(
        title: String,
        detail: String,
        status: SettingsReadinessStatus,
        accessibilityLabel: String
    ) -> some View {
        BugNarrator.settingsStatusRow(
            title: title,
            detail: detail,
            status: status,
            accessibilityLabel: accessibilityLabel
        )
    }
}

struct CredentialTokenField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    let isDisabled: Bool
    let accessibilityLabel: String
    var revealWhenNotEditing: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> CredentialTokenTextField {
        let textField = CredentialTokenTextField()
        textField.configureCredentialInput()
        textField.delegate = context.coordinator
        textField.placeholderString = placeholder
        textField.setAccessibilityLabel(accessibilityLabel)
        return textField
    }

    func updateNSView(_ textField: CredentialTokenTextField, context: Context) {
        context.coordinator.parent = self
        textField.configureCredentialInput()
        textField.placeholderString = placeholder
        textField.setAccessibilityLabel(accessibilityLabel)
        textField.isEnabled = !isDisabled

        let displayValue = (context.coordinator.isEditing || revealWhenNotEditing)
            ? text
            : Self.maskedDisplayValue(for: text)
        if textField.stringValue != displayValue {
            textField.stringValue = displayValue
        }
    }

    /// Pure, so the tests can call it without the main actor.
    nonisolated static func maskedDisplayValue(for value: String) -> String {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty else {
            return ""
        }

        let suffix = trimmedValue.suffix(min(4, trimmedValue.count))
        return "••••••••\(suffix)"
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CredentialTokenField
        var isEditing = false

        init(_ parent: CredentialTokenField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            isEditing = true
            guard let textField = notification.object as? NSTextField else {
                return
            }

            if let editor = textField.currentEditor() {
                editor.string = parent.text
                editor.selectedRange = NSRange(location: parent.text.count, length: 0)
            } else {
                textField.stringValue = parent.text
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let textField = notification.object as? NSTextField else {
                return
            }

            parent.text = textField.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            isEditing = false
            guard let textField = notification.object as? NSTextField else {
                return
            }

            parent.text = textField.stringValue
            textField.stringValue = CredentialTokenField.maskedDisplayValue(for: parent.text)
        }
    }
}

final class CredentialTokenTextField: NSTextField {
    func configureCredentialInput() {
        isBezeled = true
        bezelStyle = .roundedBezel
        drawsBackground = true
        isEditable = true
        isSelectable = true
        usesSingleLineMode = true
        lineBreakMode = .byTruncatingMiddle
        isAutomaticTextCompletionEnabled = false

        if #available(macOS 11.0, *) {
            contentType = nil
        }

        cell?.isScrollable = true
        cell?.lineBreakMode = .byTruncatingMiddle
    }

    override func becomeFirstResponder() -> Bool {
        configureCredentialInput()
        let didBecomeFirstResponder = super.becomeFirstResponder()
        disableEditorAssistance()
        return didBecomeFirstResponder
    }

    override func textDidBeginEditing(_ notification: Notification) {
        super.textDidBeginEditing(notification)
        disableEditorAssistance()
    }

    private func disableEditorAssistance() {
        guard let textView = currentEditor() as? NSTextView else {
            return
        }

        textView.isAutomaticTextCompletionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
    }
}
