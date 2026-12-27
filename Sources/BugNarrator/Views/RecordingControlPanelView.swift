import AppKit
import SwiftUI

struct RecordingControlPanelView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var recordingTimer: RecordingTimerViewModel

    let onStartSession: () -> Void
    let onStopSession: () -> Void
    let onCaptureScreenshot: () -> Void
    let onClose: () -> Void
    let onCompactModeChanged: (Bool) -> Void

    var body: some View {
        Group {
            if isCompact {
                VStack(alignment: .leading, spacing: 8) {
                    liveControls
                    if let toast = appState.transientToast {
                        Label(toast.message, systemImage: toast.style.symbolName)
                            .font(.caption)
                            .lineLimit(1)
                    } else if let error = appState.currentError {
                        HStack {
                            Text(error.userMessage(for: appState.settingsStore.aiProvider))
                                .font(.caption)
                                .lineLimit(2)
                                .help(error.userMessage(for: appState.settingsStore.aiProvider))
                            if showsRecoveryButton {
                                recoveryButton
                            }
                        }
                    } else {
                        Text("\(appState.activeTimelineMomentCount) timeline moments · \(appState.activeScreenshotCount) screenshots")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    statusSummary
                    controlGrid
                    footer
                }
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) {
            if !isCompact, let transientToast = appState.transientToast {
                transientToastView(transientToast)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: appState.transientToast)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording controls dialog")
        .onChange(of: isCompact, initial: true) { _, compact in
            onCompactModeChanged(compact)
        }
        .onChange(of: appState.transientToast?.message) { _, newMessage in
            announceAccessibilityMessage(newMessage)
        }
        .sheet(isPresented: $appState.isPresentingSystemAudioExplainer) {
            SystemAudioExplainerView(appState: appState)
        }
    }

    private var isCompact: Bool {
        appState.status.phase == .recording
    }

    private var liveControls: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Label("Recording", systemImage: "record.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                Text(recordingTimer.elapsedTimeString)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            Button(action: onCaptureScreenshot) {
                Label("Capture Screenshot", systemImage: "camera")
                    .labelStyle(.iconOnly)
            }
            .help(captureScreenshotHint)
            .disabled(!canUseLiveControls)

            Button("Stop Recording", action: onStopSession)
                .buttonStyle(.borderedProminent)
                .help(stopRecordingHint)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("SureForge Capture Controls")
                    .font(.headline)

                Text("Recording actions live here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(statusBadgeTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusTint)
        }
    }

    private func transientToastView(_ transientToast: TransientToast) -> some View {
        HStack(spacing: 8) {
            Label(transientToast.message, systemImage: transientToast.style.symbolName)

            if let action = transientToast.action {
                Divider()
                    .frame(height: 14)

                Button(action.title) {
                    action.perform()
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(action.accessibilityLabel)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(transientToast.style == .success ? .green : .secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(.quaternary.opacity(0.55), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .padding(.top, 10)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var statusSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(statusHeadline)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            Text(statusMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let localTestingNote {
                Text(localTestingNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if showsRecoveryButton {
                recoveryButton
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Recording status")
        .accessibilityValue(statusSummaryAccessibilityValue)
    }

    private var controlGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                actionButton(
                    title: "Start Recording",
                    shortcut: appState.settingsStore.startRecordingHotkeyShortcut.displayStringIfEnabled,
                    prominence: .primary,
                    enabled: canStartSession,
                    action: onStartSession
                )
                .help(startRecordingHint)

                actionButton(
                    title: "Stop Recording",
                    shortcut: appState.settingsStore.stopRecordingHotkeyShortcut.displayStringIfEnabled,
                    prominence: .secondary,
                    enabled: canStopSession,
                    action: onStopSession
                )
                .help(stopRecordingHint)
            }

            actionButton(
                title: "Capture Screenshot",
                shortcut: appState.settingsStore.screenshotHotkeyShortcut.displayStringIfEnabled,
                prominence: .secondary,
                enabled: canUseLiveControls,
                action: onCaptureScreenshot
            )
            .help(captureScreenshotHint)
        }
    }

    private var footer: some View {
        HStack {
            Text(footerMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()

            Button("Close", action: onClose)
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                .accessibilityHint("Closes the recording controls window.")
        }
    }

    private var footerMessage: String {
        let source = appState.settingsStore.recordingAudioSource.title

        if appState.status.phase != .recording && appState.needsAPIKeySetup {
            let provider = appState.settingsStore.aiProvider
            if provider.requiresAPIKey {
                return "Recording source: \(source). Record now — the session waits for transcription until you add and validate your \(provider.displayName) API key."
            }
            return "Recording source: \(source). Record now — the session waits for transcription until \(provider.displayName) setup is finished."
        }

        if appState.status.phase == .recording && appState.needsAPIKeySetup {
            let provider = appState.settingsStore.aiProvider
            if provider.requiresAPIKey {
                return "Recording source: \(source). You can keep recording without an API key. Add your \(provider.displayName) key in Settings before stopping if you want transcription."
            }
            return "Recording source: \(source). You can keep recording without finishing \(provider.displayName) setup. Open Settings before stopping if you want transcription."
        }

        if appState.settingsStore.aiProvider == .parakeetLocal && appState.status.phase != .recording {
            return "Recording source: \(source). Transcription will use the local Parakeet server. Make sure it is running before you stop recording."
        }
        return "Recording source: \(source). The controls stay open until you close them."
    }

    private var canStartSession: Bool {
        switch appState.status.phase {
        case .idle, .success, .error:
            // A provider is needed to transcribe, not to record (#959). A stop
            // without one preserves the session as a retryable pending
            // transcription, so blocking the start only cost the user the
            // recording.
            return FirstRunFunnel.canStartRecording(phaseAllowsStart: true)
        case .recording, .transcribing:
            return FirstRunFunnel.canStartRecording(phaseAllowsStart: false)
        }
    }

    private var startRecordingHint: String {
        if canStartSession {
            guard !appState.needsAPIKeySetup else {
                return FirstRunFunnel.startWithoutProviderNotice(
                    providerName: appState.settingsStore.aiProvider.displayName
                )
            }
            return "Start a narrated recording session."
        }
        switch appState.status.phase {
        case .recording:
            return "A recording is already in progress."
        case .transcribing:
            return "Wait for the current transcription to finish before starting a new recording."
        case .idle, .success, .error:
            // Unreachable: canStartSession is FirstRunFunnel.canStartRecording(phaseAllowsStart: true),
            // which is true for these three phases, so the branch above has already returned. The
            // switch still has to be exhaustive, so it returns the hint the enabled path returns. The
            // provider strings that used to live here died when #959/#985 made that gate
            // unconditional (28ed553); #1403 only reworded them.
            return "Start a narrated recording session."
        }
    }

    private var canStopSession: Bool {
        appState.status.phase == .recording
    }

    private var stopRecordingHint: String {
        switch appState.status.phase {
        case .recording:
            return "Stop the current recording and start transcription."
        case .transcribing:
            return "The recording has already stopped. Wait for transcription to finish."
        default:
            return "Start a recording before stopping one."
        }
    }

    private var canUseLiveControls: Bool {
        appState.status.phase == .recording && !appState.isScreenshotCaptureInProgress
    }

    private var captureScreenshotHint: String {
        if appState.status.phase == .recording {
            return appState.isScreenshotCaptureInProgress
                ? "Finish or cancel the current screenshot selection before capturing another screenshot."
                : "Capture a screenshot and add it to the current recording timeline."
        }

        if appState.status.phase == .transcribing {
            return "Wait for transcription to finish before capturing screenshots."
        }

        return "Start a recording before capturing screenshots."
    }

    private var statusHeadline: String {
        switch appState.status.phase {
        case .idle:
            return "Ready for the next feedback session."
        case .recording:
            return "Recording is active."
        case .transcribing:
            return "Preparing the transcript."
        case .success:
            return "Latest session ready."
        case .error:
            if appState.transcriptStore.latestPendingTranscriptionSession != nil,
               !appState.needsAPIKeySetup {
                return "Recording saved. Ready to retry transcription."
            }
            if let guidance = appState.currentProviderFailureGuidance {
                // The one table decides the words (#1504). A refused request
                // keeps the provider's reason here; it never says that the
                // provider is configured now.
                return guidance.headline
            }
            if let currentError = appState.currentError {
                return currentError.recoveryHeadline(for: appState.settingsStore.aiProvider) ?? "Action needed before you continue."
            }
            return "Action needed before you continue."
        }
    }

    private var statusMessage: String {
        if let detail = appState.userFacingStatusMessage, !detail.isEmpty {
            return detail
        }

        switch appState.status.phase {
        case .idle:
            return "Start a feedback session when you are ready to narrate the current walkthrough."
        case .recording:
            return "Use these controls or any global hotkeys you assigned to capture screenshots whenever you want to mark an important moment."
        case .transcribing:
            return "The recording is finished. SureForge Capture is uploading audio and waiting for transcription."
        case .success:
            return "Review the transcript in the session library, then start the next session from here."
        case .error:
            return "Resolve the current issue, then use these controls to continue the workflow."
        }
    }

    private var localTestingNote: String? {
        switch appState.currentError {
        case .microphonePermissionDenied, .microphonePermissionRestricted, .microphoneUnavailable:
            return appState.microphoneRecoveryLocalTestingNote
        default:
            return nil
        }
    }

    private var showsRecoveryButton: Bool {
        if appState.status.phase != .recording,
           appState.status.phase != .transcribing,
           appState.transcriptStore.latestPendingTranscriptionSession != nil {
            return true
        }

        switch appState.currentError {
        case .microphonePermissionDenied, .microphonePermissionRestricted, .screenRecordingPermissionDenied:
            return true
        case let error? where error.suggestsSystemAudioSettings || error.suggestsSystemAudioPrivacySettings:
            return true
        case let error?:
            return appState.currentProviderFailureGuidance?.mainAction != nil
        case nil:
            return false
        }
    }

    @ViewBuilder
    private var recoveryButton: some View {
        if let pendingSession = appState.transcriptStore.latestPendingTranscriptionSession {
            if appState.needsAPIKeySetup {
                Button("Open Settings") {
                    appState.openSettings(onSection: .aiEngines)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button(appState.retryingSessionID == pendingSession.id ? "Retrying Transcription…" : "Retry Transcription") {
                    Task {
                        await appState.retryPendingTranscription(for: pendingSession.id)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(appState.retryingSessionID != nil)
            }
        } else {
            switch appState.currentError {
            case .microphonePermissionDenied, .microphonePermissionRestricted:
                Button("Open Microphone Settings") {
                    appState.openMicrophonePrivacySettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            case .screenRecordingPermissionDenied:
                Button("Open Screen Recording Settings") {
                    appState.openScreenRecordingPrivacySettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            case let error? where error.suggestsSystemAudioSettings:
                Button("Open Settings") {
                    appState.openSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            case let error? where error.suggestsSystemAudioPrivacySettings:
                Button("Open Screen & System Audio Settings") {
                    appState.openSystemAudioPrivacySettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            case let error? where appState.providerFailureSettingsPane != nil:
                Button("Open Settings") {
                    appState.openSettings(onSection: appState.providerFailureSettingsPane ?? .aiEngines)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            default:
                EmptyView()
            }
        }
    }

    private var statusTint: Color {
        switch appState.status.phase {
        case .idle:
            return .secondary
        case .recording:
            return .red
        case .transcribing:
            return .orange
        case .success:
            return .green
        case .error:
            return .red
        }
    }

    private var statusBadgeTitle: String {
        if appState.status.phase == .error, let currentError = appState.currentError {
            if appState.transcriptStore.latestPendingTranscriptionSession != nil,
               !appState.needsAPIKeySetup {
                return "Ready to Retry"
            }
            if let guidance = appState.currentProviderFailureGuidance {
                return guidance.title
            }
            return currentError.statusTitle(for: appState.settingsStore.aiProvider)
        }

        return appState.status.title
    }

    @ViewBuilder
    private func actionButton(
        title: String,
        shortcut: String?,
        prominence: ButtonProminence,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let button = Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let shortcut {
                    Text(shortcut)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        }

        if prominence == .primary {
            if enabled {
                button
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel(title)
                    .accessibilityHint(actionButtonAccessibilityHint(shortcut: shortcut, enabled: enabled))
            } else {
                button
                    .buttonStyle(.borderedProminent)
                    .disabled(true)
                    .accessibilityLabel(title)
                    .accessibilityHint(actionButtonAccessibilityHint(shortcut: shortcut, enabled: enabled))
            }
        } else {
            button
                .buttonStyle(.bordered)
                .disabled(!enabled)
                .accessibilityLabel(title)
                .accessibilityHint(actionButtonAccessibilityHint(shortcut: shortcut, enabled: enabled))
        }
    }

    private var statusSummaryAccessibilityValue: String {
        var components = [statusHeadline]

        if appState.status.phase == .recording {
            components.append("Elapsed time \(recordingTimer.elapsedTimeString)")
        }

        components.append(statusMessage)

        if let localTestingNote {
            components.append(localTestingNote)
        }

        if appState.status.phase == .recording {
            components.append("\(appState.activeTimelineMomentCount) timeline moments")
            components.append("\(appState.activeScreenshotCount) screenshots")
        }

        return components.joined(separator: ". ")
    }

    private func actionButtonAccessibilityHint(shortcut: String?, enabled: Bool) -> String {
        if !enabled {
            return "Currently unavailable."
        }

        if let shortcut, !shortcut.isEmpty {
            return "Keyboard shortcut: \(shortcut)."
        }

        return "Available from the recording controls window."
    }

    private func announceAccessibilityMessage(_ message: String?) {
        guard let message, !message.isEmpty else {
            return
        }

        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }
}

private enum ButtonProminence {
    case primary
    case secondary
}
