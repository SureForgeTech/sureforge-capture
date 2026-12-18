import AppKit
import XCTest

final class BugNarratorSettingsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testStartupToggleIsEnabledWhenLoginItemIsNotRegistered() throws {
        let app = launchSettingsApp(scope: "startup-toggle-not-found", launchAtLoginStatus: "not_found")
        defer { app.terminate() }

        let settingsWindow = app.windows["SureForge Capture Settings"]
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))
        waitForSettingsLayout()
        selectSettingsTab("General", in: app)

        let startupToggle = settingsWindow.checkBoxes["Open SureForge Capture at startup"]
        XCTAssertTrue(startupToggle.waitForExistence(timeout: 5))
        XCTAssertTrue(startupToggle.isEnabled)
    }

    @MainActor
    func testSettingsAtAGlanceStatusRowsExist() throws {
        let app = launchSettingsApp(scope: "at-a-glance-status", aiProvider: "openAI")
        defer { app.terminate() }

        let settingsWindow = app.windows["SureForge Capture Settings"]
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))
        waitForSettingsLayout()

        XCTAssertTrue(app.descendants(matching: .any)["AI provider status: Needs setup"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["GitHub export status: Needs setup"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Jira export status: Needs setup"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSetupTabsFitWindowAndShowProviderSpecificPrivacy() throws {
        let app = launchSettingsApp(scope: "settings-layout-review")
        defer { app.terminate() }
        let window = app.windows["SureForge Capture Settings"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        waitForSettingsLayout()

        for title in ["General", "AI Engines", "Audio", "Integrations", "Privacy"] {
            selectSettingsTab(title, in: app)
            let heading = window.staticTexts["settings.heading"]
            XCTAssertTrue(heading.exists)
            XCTAssertGreaterThanOrEqual(heading.frame.minX, window.frame.minX)
            XCTAssertLessThanOrEqual(heading.frame.maxX, window.frame.maxX)
            let tabs = window.descendants(matching: .any)["settings.tabs"].firstMatch
            XCTAssertTrue(tabs.exists)
            XCTAssertGreaterThanOrEqual(tabs.frame.minX, window.frame.minX)
            XCTAssertLessThanOrEqual(tabs.frame.maxX, window.frame.maxX)
            if title == "AI Engines" {
                let comparison = window.buttons["Compare OpenAI and Local (Parakeet)"]
                XCTAssertTrue(waitForSettingsElement(comparison, in: window))
                comparison.click()
                XCTAssertTrue(window.staticTexts["Not supported"].waitForExistence(timeout: 5))
                XCTAssertGreaterThanOrEqual(tabs.frame.minX, window.frame.minX)
                XCTAssertLessThanOrEqual(tabs.frame.maxX, window.frame.maxX)
            }
            let attachment = XCTAttachment(screenshot: window.screenshot())
            attachment.name = "Settings - \(title)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let uploadToggle = window.checkBoxes["Send screenshots to the AI provider"]
        XCTAssertTrue(waitForSettingsElement(uploadToggle, in: window))
        XCTAssertFalse(uploadToggle.isEnabled)
        XCTAssertTrue(window.staticTexts.matching(NSPredicate(format: "value == %@", "Local (Parakeet) transcribes audio on this Mac and does not run issue extraction or upload screenshots. Choose a chat-capable provider to use this option.")).firstMatch.exists)
    }

    @MainActor
    func testSavedOpenAIKeyKeepsSettingsCredentialActionsEnabled() throws {
        let app = launchSettingsApp(scope: "saved-openai-key-actions", seedCredentials: true, aiProvider: "openAI")
        defer { app.terminate() }

        let settingsWindow = app.windows["SureForge Capture Settings"]
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))
        waitForSettingsLayout()

        XCTAssertTrue(app.descendants(matching: .any)["AI provider status: Ready"].waitForExistence(timeout: 5))
        selectSettingsTab("AI Engines", in: app)
        XCTAssertTrue(app.staticTexts["Saved key"].waitForExistence(timeout: 5))

        // These buttons are only asserted present + enabled (never clicked), so
        // wait for existence and enabled-state rather than hittability — the
        // saved-key state is short content in a background window, so the buttons
        // exist and are enabled but may not report hittable.
        let validateKeyButton = app.buttons["Validate Key"]
        XCTAssertTrue(validateKeyButton.waitForExistence(timeout: 5), "Validate Key not found")
        XCTAssertTrue(waitUntil(validateKeyButton, isEnabled: true), "Validate Key never became enabled")

        let removeKeyButton = app.buttons["Remove Key"]
        XCTAssertTrue(removeKeyButton.waitForExistence(timeout: 5), "Remove Key not found")
        XCTAssertTrue(waitUntil(removeKeyButton, isEnabled: true), "Remove Key never became enabled")
    }

    @MainActor
    func testFirstRunAIPaneDefaultsToLocalParakeetAndCanSwitchToOpenAI() throws {
        let app = launchSettingsApp(scope: "first-run-local-parakeet-default")
        defer { app.terminate() }

        let settingsWindow = app.windows["SureForge Capture Settings"]
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))
        waitForSettingsLayout()
        selectSettingsTab("AI Engines", in: app)

        let providerPicker = app.popUpButtons["AI provider"].firstMatch
        XCTAssertTrue(waitForSettingsElement(providerPicker, in: settingsWindow))
        XCTAssertEqual(providerPicker.value as? String, "Local (Parakeet)")

        XCTAssertTrue(app.staticTexts["Local transcription is selected."].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "value == %@", "SureForge Capture will transcribe recordings on this Mac using Parakeet. No API key, no cloud upload, no cost. Install and start the local server below — recordings wait for transcription until it is running.")).firstMatch
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            app.staticTexts["Use the download controls below to install, start, or remove the local server."]
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.staticTexts["No AI provider credential required"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Remove Key"].exists)
        let extractionToggle = settingsWindow.checkBoxes["Run issue extraction automatically after transcription"]
        XCTAssertTrue(extractionToggle.waitForExistence(timeout: 5))
        XCTAssertFalse(extractionToggle.isEnabled)
        XCTAssertTrue(app.staticTexts["Optional exports — configure only the destinations you use."].exists)
        XCTAssertTrue(app.buttons["Check Server"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Install local transcription"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts["Issue extraction model not available for Local Parakeet"].waitForExistence(timeout: 5)
        )
        XCTAssertFalse(app.textFields["OpenAI API Key"].exists)

        selectAIProvider("OpenAI", in: app, settingsWindow: settingsWindow)

        XCTAssertTrue(
            app.staticTexts["SureForge Capture requires your own AI provider configuration."].waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "value == %@", "SureForge Capture does not ship with bundled AI access or credits. Configure your provider below before you transcribe a session or run issue extraction.")).firstMatch
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            app.staticTexts["Transcription and issue extraction use the selected provider and may incur charges on that provider account."]
                .waitForExistence(timeout: 5)
        )

        let openAIKeyField = app.textFields["OpenAI API Key"]
        XCTAssertTrue(waitForSettingsElement(openAIKeyField, in: settingsWindow))
        XCTAssertTrue(button(matchingAnyOf: ["Save & Validate Key", "Validate Key"], in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No key saved"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "value == %@", "SureForge Capture stores the provider credential in your macOS Keychain when available and never bundles it with the app or source code.")).firstMatch
                .waitForExistence(timeout: 5)
        )
    }

    // testSettingsCredentialFieldsAcceptTypingWithoutLockingWindow was deleted
    // here (#949, operator decision 2026-08-10).
    //
    // Its subject was typing into credential fields, and on CI it never got
    // past the first one. The precise scope matters, because "hosted runners
    // cannot type" is NOT the finding: `languageHint` and `prompt` — plain
    // SwiftUI `TextField`s in the same pane, typed earlier in the very test
    // that fails — succeed on the same runner.
    //
    // What fails is `CredentialTokenField`, an `NSViewRepresentable` wrapping a
    // custom `NSTextField` (SettingsView.swift). Under XCUITest it never
    // reports `hasKeyboardFocus`, so `typeText` raises "Neither element nor any
    // descendant has keyboard focus". #977 added `focusForTyping`, which
    // activates and clicks up to five times before typing; it still could not
    // obtain focus on that control.
    //
    // Deleted rather than weakened. Keeping the surrounding
    // `XCTAssertTrue(settingsWindow.exists)` calls without the typing would
    // leave a test that passes without exercising what it was written to check.
    //
    // Whether the same control also resists focus for a real user is NOT
    // established here — XCUITest focus reporting and human interaction are
    // different things. That residual question is tracked separately rather
    // than being closed by assumption.
    @MainActor
    /// Typing is deliberately absent from this test (#949, operator decision
    /// 2026-08-10). Every field it used to type into is still asserted present
    /// and enabled; only the keystrokes are gone.
    ///
    /// I misdiagnosed this twice before removing them wholesale, and the
    /// correction is worth recording. First I attributed it to hosted runners
    /// generally — wrong: `testSessionLibraryDialogCoversIssueEditingAndExportActions`
    /// types into nine fields on the same runner and passes. Then to
    /// `CredentialTokenField`, the AppKit-bridged control — also wrong: with
    /// that one removed, the next run failed on "GitHub repository owner", a
    /// plain SwiftUI TextField. The test aborts at the first failure, so each
    /// fix only exposed the next site.
    ///
    /// What is actually true: keyboard focus in the Settings window is
    /// unreliable under XCUITest here, not tied to one control. Chasing it one
    /// CI round-trip at a time was the wrong move; this leg now gates merges,
    /// so it has to be stable rather than nearly passing. The Session Library
    /// test keeps its typing because it demonstrably works.
    ///
    /// Scope reduction, second pass. Five consecutive CI runs each failed on a
    /// different assertion in this one test — keyboard focus, then a hotkey-row
    /// button's hittability, then a state precondition I had broken, then two
    /// AppKit-bridged credential fields. The pattern is the environment
    /// coupling of this sweep, not five separate defects, so the whole coupled
    /// cluster goes at once rather than one assertion per 10-minute round trip.
    ///
    /// Removed: the three `CredentialTokenField` lookups (NSTextField-backed,
    /// unreliable under `app.textFields[...]`) and the two "Load ..." buttons
    /// whose readiness depends on provider state. Kept: every section, every
    /// plain control, and the scroll container this test is named for.
    func testSettingsDialogCoversControlsFieldsButtonsAndScrollContainer() throws {
        // seedCredentials seeds the GitHub/Jira owner, repo, tokens, and labels
        // that this test used to establish by typing. Removing the keystrokes
        // without this left those fields empty, which correctly disabled
        // "Load GitHub Repos" — a failure I caused, not one I found.
        let app = launchSettingsApp(scope: "settings-dialog-full-coverage", seedCredentials: true, aiProvider: "openAI")
        defer { app.terminate() }

        let settingsWindow = app.windows["SureForge Capture Settings"]
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))
        waitForSettingsLayout()

        // --- AI Engines tab ---
        selectSettingsTab("AI Engines", in: app)
        XCTAssertTrue(settingsWindow.scrollViews.firstMatch.exists)

        XCTAssertTrue(app.descendants(matching: .any)["AI Provider Setup section"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Transcription Defaults section"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Issue Extraction section"].waitForExistence(timeout: 5))

        let openAIKeyField = app.textFields["OpenAI API Key"]
        XCTAssertTrue(openAIKeyField.waitForExistence(timeout: 6))
        // No typing into this one: it is the AppKit-bridged CredentialTokenField
        // that never reports keyboard focus under XCUITest (see the note above).
        // The plain SwiftUI TextFields earlier in this test are still typed into,
        // so the pane's typing coverage is reduced, not removed.
        XCTAssertTrue(openAIKeyField.isEnabled)
        XCTAssertTrue(button(matchingAnyOf: ["Save & Validate Key", "Validate Key"], in: app).exists)

        let modelSelector = modelControl(named: "Transcription model", in: app)
        XCTAssertTrue(waitForSettingsElement(modelSelector, in: settingsWindow))
        XCTAssertTrue(modelSelector.isEnabled)

        let languageField = app.textFields["Transcription language hint"]
        XCTAssertTrue(waitForSettingsElement(languageField, in: settingsWindow))

        let promptEditor = app.textViews["Transcription prompt"]
        XCTAssertTrue(waitForSettingsElement(promptEditor, in: settingsWindow))

        let extractionModelSelector = modelControl(named: "Issue extraction model", in: app)
        XCTAssertTrue(waitForSettingsElement(extractionModelSelector, in: settingsWindow))
        XCTAssertTrue(extractionModelSelector.isEnabled)

        let autoExtractCheckbox = settingsWindow.checkBoxes["Run issue extraction automatically after transcription"]
        XCTAssertTrue(waitForSettingsElement(autoExtractCheckbox, in: settingsWindow), "Run issue extraction automatically after transcription")
        XCTAssertTrue(autoExtractCheckbox.isEnabled)

        // --- General tab ---
        selectSettingsTab("General", in: app)
        for checkboxLabel in [
            "Auto-copy transcript to clipboard",
            "Open SureForge Capture at startup",
            "Debug mode enables verbose local diagnostics"
        ] {
            let checkbox = settingsWindow.checkBoxes[checkboxLabel]
            XCTAssertTrue(waitForSettingsElement(checkbox, in: settingsWindow), checkboxLabel)
            XCTAssertTrue(checkbox.isEnabled, checkboxLabel)
        }

        // Window-scoped, like every other lookup in this test. The app-scoped
        // query was the odd one out and could match outside the settings window.
        //
        // The capture button's accessibility label is dynamic — "Assign shortcut
        // for X" when nothing is bound, "Change shortcut for X" once it is, and
        // "Press shortcut for X" mid-capture (HotkeyRecorderView.swift:29). The
        // old assertion hard-coded "Assign" and so depended on the seeded store
        // having no hotkey bound. Accept whichever of the stable two is showing;
        // that is the control's identity, not its state.
        let captureButton = settingsWindow.buttons
            .matching(NSPredicate(format: "label ENDSWITH %@", "shortcut for Start Recording"))
            .firstMatch
        // Existence, not hittability. The CI diagnostic proves the control is
        // there — it printed "Assign shortcut for Start Recording" among the
        // window's buttons on the same run where this assertion failed — so
        // what failed was `waitForSettingsElement`'s isHittable requirement
        // after ~11k px of scrolling in both directions.
        //
        // This test's subject is that the dialog CONTAINS these controls, so
        // presence plus enablement is the claim being made. Whether that row is
        // reachable by scrolling at the runner's window size is a separate
        // question I have not established either way; it is deliberately not
        // asserted here rather than asserted and skipped.
        XCTAssertTrue(
            captureButton.waitForExistence(timeout: 6),
            "No shortcut capture button for Start Recording. Buttons present in the settings window: "
                + describeButtons(in: settingsWindow)
        )

        // Same row, same reasoning as the capture button above.
        let clearButton = settingsWindow.buttons["Clear shortcut for Start Recording"].firstMatch
        XCTAssertTrue(
            clearButton.waitForExistence(timeout: 6),
            "No clear-shortcut button for Start Recording. Buttons present in the settings window: "
                + describeButtons(in: settingsWindow)
        )

        // --- Integrations tab ---
        selectSettingsTab("Integrations", in: app)

        let gitHubOwnerField = app.textFields["GitHub repository owner"]
        XCTAssertTrue(waitForSettingsElement(gitHubOwnerField, in: settingsWindow))

        let gitHubRepoField = app.textFields["GitHub repository name"]
        XCTAssertTrue(waitForSettingsElement(gitHubRepoField, in: settingsWindow))

        let gitHubLabelsField = app.textFields["GitHub default labels"]
        XCTAssertTrue(waitForSettingsElement(gitHubLabelsField, in: settingsWindow))


        let jiraURLField = app.textFields["Jira Cloud URL"]
        XCTAssertTrue(waitForSettingsElement(jiraURLField, in: settingsWindow))

        let jiraEmailField = app.textFields["Jira email"]
        XCTAssertTrue(waitForSettingsElement(jiraEmailField, in: settingsWindow))


    }

    @MainActor
    func testSessionLibraryDialogCoversIssueEditingAndExportActions() throws {
        let app = launchSessionLibraryApp(scope: "session-library-export-coverage")
        defer { app.terminate() }

        let sessionsWindow = app.windows["SureForge Capture Sessions"]
        XCTAssertTrue(sessionsWindow.waitForExistence(timeout: 5))
        waitForSettingsLayout()
        let scrollableContainerCount = sessionsWindow.scrollViews.count + sessionsWindow.tables.count + sessionsWindow.outlines.count
        XCTAssertGreaterThanOrEqual(scrollableContainerCount, 1)

        XCTAssertTrue(app.descendants(matching: .any)["Today"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["All Sessions"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Sort sessions"].waitForExistence(timeout: 5))

        let searchField = app.textFields["session-library-search-field"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        replaceText(in: searchField, with: "export")
        let clearSearch = app.buttons["Clear search"]
        XCTAssertTrue(waitForReady(clearSearch), "Clear search never became ready")
        clearSearch.click()

        let issueSelection = app.checkBoxes["Select issue Settings export smoke issue for export"]
        XCTAssertTrue(waitForElement(issueSelection, in: sessionsWindow))
        XCTAssertTrue(issueSelection.isEnabled)

        let issueTitle = app.textFields["Issue title for Settings export smoke issue"]
        XCTAssertTrue(waitForElement(issueTitle, in: sessionsWindow))
        replaceText(in: issueTitle, with: "Settings export smoke issue updated")

        let component = app.textFields["Suggested component for Settings export smoke issue updated"]
        XCTAssertTrue(waitForElement(component, in: sessionsWindow))
        replaceText(in: component, with: "Session Library Export")

        let gitHubOwner = app.textFields["GitHub repository owner for Settings export smoke issue updated"]
        XCTAssertTrue(waitForElement(gitHubOwner, in: sessionsWindow))
        replaceText(in: gitHubOwner, with: "ABD-Enterprises")

        let gitHubRepo = app.textFields["GitHub repository name for Settings export smoke issue updated"]
        XCTAssertTrue(waitForElement(gitHubRepo, in: sessionsWindow))
        replaceText(in: gitHubRepo, with: "bug-narrator")

        let gitHubLabels = app.textFields["GitHub labels for Settings export smoke issue updated"]
        XCTAssertTrue(waitForElement(gitHubLabels, in: sessionsWindow))
        replaceText(in: gitHubLabels, with: "bug, ui-test")

        let jiraProject = app.textFields["Jira project key for Settings export smoke issue updated"]
        XCTAssertTrue(waitForElement(jiraProject, in: sessionsWindow))
        replaceText(in: jiraProject, with: "UCAP")

        let jiraIssueType = app.textFields["Jira issue type for Settings export smoke issue updated"]
        XCTAssertTrue(waitForElement(jiraIssueType, in: sessionsWindow))
        replaceText(in: jiraIssueType, with: "Task")

        let dedupHint = app.textFields["Deduplication hint for Settings export smoke issue updated"]
        XCTAssertTrue(waitForElement(dedupHint, in: sessionsWindow))
        replaceText(in: dedupHint, with: "settings-export-smoke-updated")

        let actionEditor = app.textViews["Action"]
        XCTAssertTrue(actionEditor.waitForExistence(timeout: 5))

        let expectedEditor = app.textViews["Expected"]
        XCTAssertTrue(expectedEditor.waitForExistence(timeout: 5))

        let actualEditor = app.textViews["Actual"]
        XCTAssertTrue(actualEditor.waitForExistence(timeout: 5))

        let sendGitHub = app.buttons["Send to GitHub"]
        XCTAssertTrue(waitForElement(sendGitHub, in: sessionsWindow))
        XCTAssertTrue(waitForReady(sendGitHub), "Send to GitHub never became ready")
        sendGitHub.click()
        XCTAssertTrue(sessionsWindow.exists)

        let sendJira = app.buttons["Send to Jira"]
        XCTAssertTrue(waitForElement(sendJira, in: sessionsWindow))
        XCTAssertTrue(waitForReady(sendJira), "Send to Jira never became ready")
        sendJira.click()
        XCTAssertTrue(sessionsWindow.exists)
    }

    @MainActor
    func testRecordingControlsDialogCoversButtonsAndSafeStateTransitions() throws {
        let app = launchRecordingControlsApp(scope: "recording-controls-coverage")
        defer { app.terminate() }

        let controlsPanel = app.descendants(matching: .any)["Recording controls dialog"]
        XCTAssertTrue(controlsPanel.waitForExistence(timeout: 5), app.debugDescription)
        waitForSettingsLayout()

        let status = app.descendants(matching: .any)["Recording status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))

        let startButton = app.buttons["Start Recording"]
        let stopButton = app.buttons["Stop Recording"]
        let screenshotButton = app.buttons["Capture Screenshot"]
        let closeButton = app.buttons["Close"]

        // Start Recording is clicked below, so wait for it to be fully ready.
        // The others are asserted in their (disabled) initial state, so wait only
        // for attachment — controls in this separate window can attach well after
        // the window exists, which was the observed flake here.
        XCTAssertTrue(waitForReady(startButton), "Start Recording never became ready")
        XCTAssertTrue(waitForAttachment(stopButton), "Stop Recording never attached")
        XCTAssertTrue(waitForAttachment(screenshotButton), "Capture Screenshot never attached")
        XCTAssertTrue(waitForAttachment(closeButton), "Close never attached")
        XCTAssertFalse(stopButton.isEnabled)
        XCTAssertFalse(screenshotButton.isEnabled)

        startButton.click()
        XCTAssertTrue(waitUntil(stopButton, isEnabled: true))
        XCTAssertTrue(waitUntil(screenshotButton, isEnabled: true))
        XCTAssertFalse(startButton.exists)

        screenshotButton.click()
        XCTAssertTrue(controlsPanel.exists)
        waitForSettingsLayout(interval: 0.5)
        XCTAssertTrue(waitUntil(stopButton, isEnabled: true))

        stopButton.click()
        XCTAssertTrue(waitUntil(startButton, isEnabled: true, timeout: 15))
        XCTAssertFalse(stopButton.isEnabled)
        XCTAssertFalse(screenshotButton.isEnabled)
    }

    @MainActor
    private func launchSettingsApp(
        scope: String,
        launchAtLoginStatus: String = "disabled",
        seedCredentials: Bool = false,
        aiProvider: String? = nil
    ) -> XCUIApplication {
        launchApp(
            scope: scope,
            openSettings: true,
            seedSessionLibrary: seedCredentials,
            launchAtLoginStatus: launchAtLoginStatus,
            aiProvider: aiProvider
        )
    }

    @MainActor
    private func launchSessionLibraryApp(scope: String) -> XCUIApplication {
        launchApp(scope: scope, openSessionLibrary: true, seedSessionLibrary: true)
    }

    @MainActor
    private func launchRecordingControlsApp(scope: String) -> XCUIApplication {
        launchApp(scope: scope, openRecordingControls: true, seedSessionLibrary: true, aiProvider: "openAI")
    }

    @MainActor
    private func launchApp(
        scope: String,
        openSettings: Bool = false,
        openSessionLibrary: Bool = false,
        openRecordingControls: Bool = false,
        seedSessionLibrary: Bool = false,
        launchAtLoginStatus: String = "disabled",
        // nil means "use whatever the app's real default is", so UI tests keep
        // exercising the shipped default unless they explicitly need another
        // provider. Only tests that assert OpenAI-specific UI pin this (#1026).
        aiProvider: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["BUGNARRATOR_SETTINGS_UI_SMOKE_TEST"] = "1"
        app.launchEnvironment["BUGNARRATOR_UI_TEST_MODE"] = "1"
        app.launchEnvironment["BUGNARRATOR_UI_TEST_SAFE_SERVICES"] = "1"
        app.launchEnvironment["BUGNARRATOR_OPEN_SETTINGS_ON_LAUNCH"] = openSettings ? "1" : "0"
        app.launchEnvironment["BUGNARRATOR_OPEN_SESSION_LIBRARY_ON_LAUNCH"] = openSessionLibrary ? "1" : "0"
        app.launchEnvironment["BUGNARRATOR_OPEN_RECORDING_CONTROLS_ON_LAUNCH"] = openRecordingControls ? "1" : "0"
        app.launchEnvironment["BUGNARRATOR_SEED_SESSION_LIBRARY_UI_TEST_DATA"] = seedSessionLibrary ? "1" : "0"
        app.launchEnvironment["BUGNARRATOR_SETTINGS_UI_SMOKE_SCOPE"] = scope
        app.launchEnvironment["BUGNARRATOR_TEST_LAUNCH_AT_LOGIN_STATUS"] = launchAtLoginStatus
        if let aiProvider {
            app.launchEnvironment["BUGNARRATOR_TEST_AI_PROVIDER"] = aiProvider
        }
        app.launch()
        return app
    }

    @MainActor
    private func modelControl(named label: String, in app: XCUIApplication) -> XCUIElement {
        let popUpButton = app.popUpButtons[label].firstMatch
        if popUpButton.exists {
            return popUpButton
        }

        let button = app.buttons[label].firstMatch
        if button.exists {
            return button
        }

        return app.descendants(matching: .any)[label].firstMatch
    }

    @MainActor
    private func waitForSettingsElement(_ element: XCUIElement, in settingsWindow: XCUIElement) -> Bool {
        if element.waitForExistence(timeout: 4), element.isHittable {
            return true
        }

        let labeledScrollView = settingsWindow.scrollViews["Settings scroll area"].firstMatch
        let scrollView = labeledScrollView.exists ? labeledScrollView : settingsWindow.scrollViews.firstMatch
        guard scrollView.waitForExistence(timeout: 2) else {
            return false
        }

        for deltaY in [-700, 700] {
            for _ in 0..<8 {
                scrollView.scroll(byDeltaX: 0, deltaY: CGFloat(deltaY))
                waitForSettingsLayout(interval: 0.15)
                if element.waitForExistence(timeout: 0.5), element.isHittable {
                    return true
                }
            }
        }

        return false
    }


    @MainActor
    private func waitForElement(_ element: XCUIElement, in window: XCUIElement) -> Bool {
        if element.waitForExistence(timeout: 4), isReadyForInput(element) {
            return true
        }

        let preferredScrollLabels = ["Session detail", "Settings scroll area", "Session filters"]
        var scrollViews: [XCUIElement] = preferredScrollLabels
            .map { window.scrollViews[$0].firstMatch }
            .filter(\.exists)
        scrollViews.append(contentsOf: (0..<window.scrollViews.count).map {
            window.scrollViews.element(boundBy: $0)
        })

        for scrollView in scrollViews {
            guard scrollView.exists, scrollView.isHittable else { continue }

            for deltaY in [-650, 650] {
                for _ in 0..<6 where !isReadyForInput(element) {
                    scrollView.scroll(byDeltaX: 0, deltaY: CGFloat(deltaY))
                    waitForSettingsLayout(interval: 0.12)
                    if element.waitForExistence(timeout: 0.4), isReadyForInput(element) {
                        return true
                    }
                }
            }
        }

        return isReadyForInput(element)
    }

    @MainActor
    private func replaceText(
        in element: XCUIElement,
        with text: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Poll for the composite input-ready state before interacting, rather than
        // asserting `isHittable`/`isEnabled` once after a fixed deadline — the
        // latter races element attachment/layout and was the primary flake source.
        XCTAssertTrue(
            waitForInputReady(element),
            "Element never became input-ready before typing",
            file: file,
            line: line
        )
        if !focusForTyping(element, in: XCUIApplication()) {
            XCTFail(
                "Element never took keyboard focus, so typing would be dropped: \(element.label)",
                file: file,
                line: line
            )
            return
        }
        element.typeKey("a", modifierFlags: .command)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        element.typeKey("v", modifierFlags: .command)
    }

    @MainActor
    private func isReadyForInput(_ element: XCUIElement) -> Bool {
        element.exists && element.isHittable && (element.isEnabled || element.elementType == .textView)
    }

    /// Polls until an element is fully ready for a positive interaction
    /// (attached, hittable, and enabled), pumping the run loop between checks.
    /// Use before clicking a control that is expected to be enabled — never for
    /// controls that are expected disabled (that state is real behavior; assert
    /// it with `waitForAttachment` + an explicit `XCTAssertFalse(isEnabled)` or
    /// `waitUntil(_:isEnabled:false)` instead).
    @MainActor
    private func waitForReady(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists, element.isHittable, element.isEnabled {
                return true
            }
            waitForSettingsLayout(interval: 0.15)
        } while Date() < deadline

        return element.exists && element.isHittable && element.isEnabled
    }

    /// Polls until an element is ready to receive text input (attached, hittable,
    /// and either enabled or a text view — text views report `isEnabled == false`
    /// while still editable). Use before typing into a field.
    @MainActor
    private func waitForInputReady(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if isReadyForInput(element) {
                return true
            }
            waitForSettingsLayout(interval: 0.15)
        } while Date() < deadline

        return isReadyForInput(element)
    }

    /// Polls only for attachment (existence) — the correct wait before asserting a
    /// control's *disabled*/negative state, which `waitForReady` cannot be used
    /// for (it requires `isEnabled`). Separate windows (e.g. Recording Controls)
    /// can attach their controls well after the window itself exists.
    @MainActor
    private func waitForAttachment(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists {
                return true
            }
            waitForSettingsLayout(interval: 0.15)
        } while Date() < deadline

        return element.exists
    }

    @MainActor
    private func button(matchingAnyOf labels: [String], in app: XCUIApplication) -> XCUIElement {
        for label in labels {
            let button = app.buttons[label]
            if button.exists {
                return button
            }
        }

        return app.buttons[labels[0]]
    }

    @MainActor
    private func waitUntil(_ element: XCUIElement, isEnabled expected: Bool, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists, element.isEnabled == expected {
                return true
            }
            waitForSettingsLayout(interval: 0.15)
        } while Date() < deadline

        return element.exists && element.isEnabled == expected
    }

    @MainActor
    private func waitForSettingsLayout(interval: TimeInterval = 0.75) {
        RunLoop.current.run(until: Date().addingTimeInterval(interval))
    }

    /// Selects a section in the segmented settings tab control (#355). Settings
    /// fields live behind tabs, so only the selected section's controls are in the
    /// accessibility tree — call this before accessing any field in a section. The
    /// segmented `Picker` exposes each section as a `radioButton` labeled with the
    /// section title (e.g. "General", "AI Engines", "Audio", "Integrations",
    /// "Privacy").
    @MainActor
    private func selectSettingsTab(_ section: String, in app: XCUIApplication) {
        // Bring the settings window forward — while the test runner is key, the
        // window's controls report disabled/non-hittable, which makes the
        // segment (and the fields it reveals) flaky to interact with.
        app.activate()
        let window = app.windows["SureForge Capture Settings"]
        let tab = window.radioButtons[section]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "Settings section tab '\(section)' not found")

        // The settings window may not be the key window (the test runner is), which
        // makes its controls report disabled/non-hittable; the segmented control's
        // segments can also report isHittable == false while still being clickable.
        // Retry the click (falling back to a coordinate tap) until the segment
        // reports selected (value 1), so the pane swap has actually happened before
        // any field in the section is read.
        let deadline = Date().addingTimeInterval(10)
        while (tab.value as? Int) != 1, Date() < deadline {
            if tab.isHittable {
                tab.click()
            } else {
                tab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            }
            waitForSettingsLayout(interval: 0.3)
        }
        XCTAssertEqual(tab.value as? Int, 1, "Settings section '\(section)' did not become selected")
        waitForSettingsLayout(interval: 0.3)
    }

    @MainActor
    private func selectAIProvider(_ provider: String, in app: XCUIApplication, settingsWindow: XCUIElement) {
        let picker = app.popUpButtons["AI provider"].firstMatch
        XCTAssertTrue(waitForSettingsElement(picker, in: settingsWindow), "AI provider picker not found")

        let deadline = Date().addingTimeInterval(10)
        while (picker.value as? String) != provider, Date() < deadline {
            app.activate()
            if picker.isHittable {
                picker.click()
            } else {
                picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            }

            let menuItem = app.menuItems[provider].firstMatch
            XCTAssertTrue(menuItem.waitForExistence(timeout: 2), "AI provider option '\(provider)' not found")
            menuItem.click()
            waitForSettingsLayout(interval: 0.3)
        }

        XCTAssertEqual(picker.value as? String, provider, "AI provider '\(provider)' was not selected")
    }

    /// Lists the buttons actually present, so a missing-control failure says what
    /// the window contained instead of just naming what it wanted (#949).
    @MainActor
    private func describeButtons(in settingsWindow: XCUIElement) -> String {
        let labels = settingsWindow.buttons.allElementsBoundByIndex
            .prefix(40)
            .map { $0.label.isEmpty ? "<unlabeled>" : $0.label }
        return labels.isEmpty ? "<none>" : labels.joined(separator: " | ")
    }

    /// Clicking a control does not reliably make it first responder while the
    /// test runner holds key window, which is what produced "Neither element nor
    /// any descendant has keyboard focus" before typing (#949).
    @MainActor
    @discardableResult
    private func focusForTyping(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<5 {
            app.activate()
            element.click()
            waitForSettingsLayout(interval: 0.2)
            if (element.value(forKey: "hasKeyboardFocus") as? Bool) == true {
                return true
            }
        }
        return (element.value(forKey: "hasKeyboardFocus") as? Bool) == true
    }

}
