import AppKit
import Combine
import Foundation

@MainActor
final class ObservableObjectChangeForwarder {
    private var cancellables = Set<AnyCancellable>()

    func forward(_ publishers: [ObservableObjectPublisher], notify: @escaping () -> Void) {
        cancellables.removeAll()

        for publisher in publishers {
            publisher
                .sink { _ in
                    notify()
                }
                .store(in: &cancellables)
        }
    }
}

@MainActor
final class AppLifecycleNotificationBinder {
    private let notificationCenter: NotificationCenter
    private var cancellables = Set<AnyCancellable>()

    init(notificationCenter: NotificationCenter = .default) {
        self.notificationCenter = notificationCenter
    }

    func bind(didBecomeActive: @escaping () -> Void, willTerminate: @escaping () -> Void) {
        cancellables.removeAll()

        notificationCenter.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { _ in
                didBecomeActive()
            }
            .store(in: &cancellables)

        notificationCenter.publisher(for: NSApplication.willTerminateNotification)
            .sink { _ in
                willTerminate()
            }
            .store(in: &cancellables)
    }
}

@MainActor
final class AppPresentationState: ObservableObject {
    @Published private(set) var status: AppStatus
    @Published private(set) var currentError: AppError?
    @Published private(set) var transientToast: TransientToast?
    /// The provider settings the current error happened with.
    private(set) var providerSettingsAtError: SettingsStore.ProviderSettingsFingerprint?
    /// Reads the settings of now; the runtime graph connects it to the store.
    var currentProviderSettings: () -> SettingsStore.ProviderSettingsFingerprint? = { nil }
    /// A Settings pane the app was asked to open on (#1504).
    ///
    /// The provider failure decides the pane: a refused request opens the AI
    /// Engines pane, where the credential, the model and the endpoint are,
    /// and never the landing pane, which holds none of them.
    @Published var requestedSettingsSection: SettingsPaneRequest?

    init(
        status: AppStatus = .idle(),
        currentError: AppError? = nil,
        transientToast: TransientToast? = nil
    ) {
        self.status = status
        self.currentError = currentError
        self.transientToast = transientToast
    }

    func setStatus(_ status: AppStatus, error: AppError? = nil) {
        providerSettingsAtError = error == nil ? nil : currentProviderSettings()
        self.status = status
        currentError = error
    }

    func showToast(_ toast: TransientToast) {
        transientToast = toast
    }

    func dismissToast() {
        transientToast = nil
    }
}
