import AppKit
import Combine
import Sparkle

/// One Sparkle session shared by the menu bar and the settings window.
@MainActor
final class AppUpdates: NSObject, ObservableObject, SPUStandardUserDriverDelegate {
    static let shared = AppUpdates()

    private var controller: SPUStandardUpdaterController?
    private var observations = Set<AnyCancellable>()
    @Published private(set) var unavailableReason: String?
    @Published private(set) var pendingVersion: String?

    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    var available: Bool { controller != nil }
    var canCheck: Bool { controller?.updater.canCheckForUpdates == true }
    var lastCheck: Date? { controller?.updater.lastUpdateCheckDate }
    var automatic: Bool {
        guard let updater = controller?.updater else { return false }
        return updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
    }

    func start(isDevelopment: Bool) {
        guard !isDevelopment else {
            unavailableReason = "请在正式版中检查更新。"
            return
        }
        guard controller == nil else { return }
        let service = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
        let updater = service.updater
        do {
            try updater.start()
            controller = service
            unavailableReason = nil
        } catch {
            unavailableReason = "更新服务未能启动。请重新打开 Timeglow 后再试。"
            return
        }
        // Sparkle also exposes an opt-out checkbox in its update sheet.
        updater.publisher(for: \.automaticallyDownloadsUpdates, options: [.new])
            .sink { [weak self] downloads in
                if !downloads && updater.automaticallyChecksForUpdates {
                    updater.automaticallyChecksForUpdates = false
                }
                self?.objectWillChange.send()
            }.store(in: &observations)
        updater.publisher(for: \.canCheckForUpdates).sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &observations)
        updater.publisher(for: \.lastUpdateCheckDate).sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &observations)
        objectWillChange.send()
    }

    func setAutomatic(_ enabled: Bool) {
        guard let updater = controller?.updater else { return }
        // Sparkle only allows setting downloads once automatic checks are on.
        if enabled {
            updater.automaticallyChecksForUpdates = true
            updater.automaticallyDownloadsUpdates = true
        } else {
            updater.automaticallyDownloadsUpdates = false
            updater.automaticallyChecksForUpdates = false
        }
        objectWillChange.send()
    }

    func check() {
        guard let updater = controller?.updater, updater.canCheckForUpdates else { return }
        NSApp.activate()
        updater.checkForUpdates()
    }

    // Keep scheduled prompts discoverable even without a Dock icon.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !state.userInitiated { pendingVersion = update.displayVersionString }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        pendingVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        pendingVersion = nil
    }
}
