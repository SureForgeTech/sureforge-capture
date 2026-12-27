import AppKit
import SwiftUI

/// The session library sidebar + session-list column extracted from
/// `TranscriptView` (#631, closes #401 slice d).
///
/// Owns no `@State` itself; the filter/search/sort/date-range state lives
/// on `SessionLibraryViewModel` (a `@StateObject` on `TranscriptView`).
/// Deletion state stays on `TranscriptView`; this view calls back via the
/// `requestDeletion` closure. Selection is threaded via
/// `Binding<UUID?>` derived from `appState.selectedTranscriptID`.
///
/// Pixel-preserving: the sidebar layout (filter chip stack, custom date
/// range section, sort menu, session list header, banners) is a byte-
/// verbatim relocation of the pre-#631 code — same column widths,
/// paddings, spacings, corner radii, and backgrounds.
struct SessionListSidebar: View {
    @ObservedObject var appState: AppState
    @ObservedObject var transcriptStore: TranscriptStore
    @ObservedObject var viewModel: SessionLibraryViewModel

    let requestDeletion: (Set<UUID>) -> Void
    let requestDraftDeletion: (RecoveredRecordingDraft) -> Void

    /// Left column: session-library brand + filter chips + custom range.
    var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Session Library")
                        .font(.title3.weight(.semibold))

                    Text("A durable archive for recorded feedback sessions, summaries, screenshots, and extracted issues.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(SessionLibraryDateFilter.allCases) { filter in
                        filterButton(for: filter)
                    }
                }

                if viewModel.selectedFilter == .customRange {
                    customRangeSection
                }

                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .accessibilityLabel("Session filters")
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Middle column: session-list header + banners + list-or-empty-state.
    var sessionListColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            sessionListHeader
            storageRecoveryBanner
            pendingTranscriptionBanner
            recoveredDraftsBanner
            issueExtractionOfferBanner

            if let emptyState = viewModel.emptyState {
                ContentUnavailableView {
                    Label(emptyState.title, systemImage: emptyState.systemImage)
                } description: {
                    Text(emptyState.description)
                } actions: {
                    if emptyState == .noSearchResults {
                        Button("Clear Search") {
                            viewModel.searchText = ""
                        }
                    } else if viewModel.selectedFilter != .allSessions {
                        Button("Show All Sessions") {
                            viewModel.selectedFilter = .allSessions
                        }
                    }

                    // Lets a brand-new user see what a session produces before
                    // configuring a provider or spending anything (#374).
                    if transcriptStore.sessions.isEmpty {
                        Button("See a Sample Session") {
                            try? transcriptStore.add(SampleSession.make())
                            appState.selectedTranscriptID = SampleSession.id
                        }
                        .accessibilityIdentifier("load-sample-session-button")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: selectionBinding) {
                    ForEach(viewModel.filteredEntries) { entry in
                        SessionRow(entry: entry, appState: appState, transcriptStore: transcriptStore)
                            .tag(Optional(entry.id))
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                            .listRowBackground(Color.clear)
                            .contextMenu {
                                Button("Copy Transcript") {
                                    appState.selectedTranscriptID = entry.id
                                    appState.copyDisplayedTranscript()
                                }

                                Divider()

                                Button("Delete Session", role: .destructive) {
                                    requestDeletion(Set([entry.id]))
                                }
                            }
                    }
                }
                .listStyle(.plain)
                .accessibilityLabel("Session list")
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var sessionListHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.selectedFilter.rawValue)
                        .font(.title3.weight(.semibold))

                    Text(viewModel.sessionCountSummary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                sortMenu
            }

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)

                    TextField("Search title, transcript, or summary", text: $viewModel.searchText)
                        .textFieldStyle(.plain)
                        .accessibilityLabel("Search sessions")
                        .accessibilityIdentifier("session-library-search-field")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                if !viewModel.searchText.isEmpty {
                    Button("Clear") {
                        viewModel.searchText = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Clear search")
                }

                Button(role: .destructive) {
                    requestDeletion(viewModel.selectedSession.map { Set([$0.id]) } ?? [])
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(viewModel.selectedSession == nil)
            }
        }
    }

    @ViewBuilder
    private var recoveredDraftsBanner: some View {
        let recoveredDrafts = appState.recoveredRecordingDrafts
        if !recoveredDrafts.isEmpty {
            RecoveredRecordingDraftsBanner(
                drafts: recoveredDrafts,
                controlsDisabled: appState.localServerControlsDisabled,
                retry: { recovered in
                    Task { await appState.retryRecoveredRecordingDraft(recovered) }
                },
                delete: requestDraftDeletion
            )
        }
    }

    @ViewBuilder
    private var pendingTranscriptionBanner: some View {
        if transcriptStore.pendingTranscriptionSessionCount > 0 {
            PendingTranscriptionBanner(
                count: transcriptStore.pendingTranscriptionSessionCount,
                // The saved reason says what the failure was, and the
                // credential available right now says whether a retry can
                // work at all (#1504).
                failureReasons: transcriptStore.pendingTranscriptionSessions
                    .compactMap(\.pendingTranscription?.failureReason),
                keyMissingNow: appState.needsAPIKeySetup,
                provider: appState.settingsStore.aiProvider,
                openLatest: viewModel.openLatestPendingTranscriptionSession,
                openSettings: { appState.openSettings(onSection: .aiEngines) }
            )
        }
    }

    @ViewBuilder
    private var issueExtractionOfferBanner: some View {
        if SettingsStore.shouldShowIssueExtractionOfferBanner(
            autoExtractIssues: appState.settingsStore.autoExtractIssues,
            hasOffered: appState.settingsStore.hasOfferedIssueExtraction,
            supportsIssueExtraction: appState.settingsStore.supportsIssueExtraction,
            hasAnySession: !transcriptStore.sessions.isEmpty
        ) {
            IssueExtractionOfferBanner(
                enable: {
                    appState.settingsStore.autoExtractIssues = true
                    appState.settingsStore.markIssueExtractionOffered()
                },
                dismiss: {
                    appState.settingsStore.markIssueExtractionOffered()
                }
            )
        }
    }

    @ViewBuilder
    private var storageRecoveryBanner: some View {
        if let message = appState.storageRecoveryMessage {
            StorageRecoveryBanner(
                message: message,
                revealInFinder: appState.storageRecoveryFileURL.map { url in { appState.revealInFinder(url) } }
            )
        }
    }

    private var sortMenu: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text("Sort")
                .font(.caption)
                .foregroundStyle(.secondary)

            Menu {
                ForEach(SessionLibrarySortOrder.allCases) { order in
                    Button {
                        viewModel.sortOrder = order
                    } label: {
                        if order == viewModel.sortOrder {
                            Label(order.rawValue, systemImage: "checkmark")
                        } else {
                            Text(order.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(viewModel.sortOrder.rawValue)
                        .lineLimit(1)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("Sort sessions")
            .accessibilityValue(viewModel.sortOrder.rawValue)
        }
    }

    private var customRangeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom Date Range")
                .font(.subheadline.weight(.semibold))

            DatePicker("Start", selection: $viewModel.customStartDate, displayedComponents: .date)
                .datePickerStyle(.field)

            DatePicker("End", selection: $viewModel.customEndDate, displayedComponents: .date)
                .datePickerStyle(.field)

            Text("\(viewModel.count(for: .customRange)) sessions in range")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func filterButton(for filter: SessionLibraryDateFilter) -> some View {
        Button {
            viewModel.selectedFilter = filter
        } label: {
            HStack(spacing: 10) {
                Image(systemName: filter.systemImage)
                    .frame(width: 18)
                    .foregroundStyle(viewModel.selectedFilter == filter ? Color.accentColor : .secondary)

                Text(filter.rawValue)
                    .foregroundStyle(.primary)

                Spacer()

                Text("\(viewModel.count(for: filter))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(viewModel.selectedFilter == filter ? Color.accentColor : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        viewModel.selectedFilter == filter
                            ? Color.accentColor.opacity(0.12)
                            : Color(nsColor: .separatorColor).opacity(0.18),
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
                .background(
                    viewModel.selectedFilter == filter
                    ? Color.accentColor.opacity(0.09)
                    : .clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(filter.rawValue)
        .accessibilityValue("\(viewModel.count(for: filter)) sessions")
        .accessibilityHint(viewModel.selectedFilter == filter ? "Current session filter." : "Filters the session list.")
        .accessibilityAddTraits(viewModel.selectedFilter == filter ? .isSelected : [])
    }

    private var selectionBinding: Binding<UUID?> {
        Binding(
            get: { appState.selectedTranscriptID },
            set: { appState.selectedTranscriptID = $0 }
        )
    }

    var body: some View {
        EmptyView()
    }
}

/// Drafts left by interrupted recordings, shown in the session library so the
/// tester can see what survived and retry when the audio is still there (#1480).
private struct RecoveredRecordingDraftsBanner: View {
    let drafts: [RecoveredRecordingDraft]
    let controlsDisabled: Bool
    let retry: (RecoveredRecordingDraft) -> Void
    let delete: (RecoveredRecordingDraft) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(drafts.count == 1 ? "1 unfinished recording" : "\(drafts.count) unfinished recordings")
                .font(.footnote.weight(.semibold))

            ForEach(drafts, id: \.draft.sessionID) { recovered in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recovered.audioAvailable ? "Audio available to transcribe" : "Audio is no longer available")
                            .font(.footnote)
                        Text("\(recovered.draft.screenshots.count) screenshot(s), \(recovered.draft.markers.count) marker(s) kept")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Retry") {
                        retry(recovered)
                    }
                    .controlSize(.small)
                    .disabled(!recovered.audioAvailable || controlsDisabled)
                    .help(recovered.audioAvailable
                          ? "Transcribe the saved audio of this unfinished recording."
                          : "The audio was not saved, so there is nothing to transcribe. Its screenshots are kept.")

                    Button("Delete", role: .destructive) {
                        delete(recovered)
                    }
                    .controlSize(.small)
                    .disabled(controlsDisabled)
                    .help("Delete this unfinished recording with its audio, screenshots and markers.")
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Unfinished recordings")
    }
}
