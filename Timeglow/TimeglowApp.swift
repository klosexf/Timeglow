import SwiftUI
import AppKit
import UserNotifications

@main
struct TimeglowApp: App {
    @NSApplicationDelegateAdaptor(TimeglowAppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MonitoringMenu(monitor: delegate.monitor, openWorkspace: delegate.presentWorkspace)
        } label: {
            Image(nsImage: TimeglowMenuBarIcon.image)
                .renderingMode(.template)
                .accessibilityLabel("Timeglow")
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { delegate.presentWorkspace("settings") }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

@MainActor
final class TimeglowAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    let monitor = MonitoringController()
    let navigation = WorkspaceNavigation()
    private var mainWindow: NSWindow?
    private var bookmarkWindows: BookmarkWindows?
    private let reminderWindow = ReminderWindowController()
    private var finishedLaunching = false
    private var pendingReminder: ReminderContext?

    override init() {
        super.init()
        // Assign before launch completes so clicks that cold-launch the app are routed too.
        UNUserNotificationCenter.current().delegate = self
        monitor.permissions.previewReminder = { [weak self] context, restore in self?.presentReminder(context, restoreEditor: restore) }
    }

    private func presentReminder(_ context: ReminderContext, restoreEditor: (() -> Void)? = nil) {
        guard finishedLaunching else {
            pendingReminder = context
            return
        }
        // Activating the app also raises an existing workspace. Order it out
        // before activation, preserving its unsaved settings draft in memory.
        let origin = restoreEditor != nil && mainWindow?.isVisible == true ? mainWindow : nil
        mainWindow?.orderOut(nil)
        reminderWindow.present(context, monitor: monitor) { [weak origin] in
            guard let origin else { return }
            NSApp.activate()
            origin.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { restoreEditor?() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            NSApp.terminate(nil)
            return
        }
        AppUpdates.shared.start(isDevelopment: monitor.isVerification)
        monitor.start()
        bookmarkWindows = BookmarkWindows(monitor: monitor, openWorkspace: { [weak self] in self?.presentWorkspace($0) })
        finishedLaunching = true
        if let pendingReminder {
            self.pendingReminder = nil
            presentReminder(pendingReminder)
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-monitoring") {
            let arguments = ProcessInfo.processInfo.arguments
            let index = arguments.firstIndex(of: "--verification-seconds")
            let value = index.flatMap { $0 + 1 < arguments.count ? Double(arguments[$0 + 1]) : nil } ?? 25
            if arguments.contains("--verification-performance") {
                // Only this opt-in benchmark opens the statistics page at launch.
                presentWorkspace("statistics")
                var testPreferences = monitor.preferences
                testPreferences.idleSeconds = 0 // Stable active/paused benchmark, independent of operator input.
                monitor.updatePreferences(testPreferences)
            }
            let started = Date()
            var phases: [[String: Any]] = []
            func phase(_ name: String) {
                let store = try? SegmentStore(url: monitor.databaseURL)
                let rows = (try? store?.segments(from: .distantPast, to: Date())) ?? []
                let seconds = rows.filter { $0.kind == .application }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
                phases.append(["name": name, "uptime": ProcessInfo.processInfo.systemUptime, "date": Date().timeIntervalSince1970,
                               "savedApplicationSeconds": seconds, "state": monitor.state])
                if let data = try? JSONSerialization.data(withJSONObject: phases, options: [.prettyPrinted]) {
                    try? data.write(to: monitor.databaseURL.deletingLastPathComponent().appendingPathComponent("phases.json"), options: .atomic)
                }
            }
            Task {
                if arguments.contains("--verification-performance") {
                    // Shared, opt-in test sequence used unchanged in the before/after builds.
                    phase("statistics")
                    try? await Task.sleep(for: .seconds(45))
                    self.mainWindow?.performClose(nil)
                    phase("background")
                    try? await Task.sleep(for: .seconds(50))
                    self.monitor.togglePause()
                    phase("paused")
                    try? await Task.sleep(for: .seconds(40))
                    self.monitor.togglePause()
                    phase("resumed-background")
                    try? await Task.sleep(for: .seconds(30))
                } else {
                    try? await Task.sleep(for: .seconds(min(180, max(5, value))))
                }
                monitor.stop()
                do {
                    let store = try SegmentStore(url: monitor.databaseURL)
                    let rows = try store.segments(from: .distantPast, to: Date())
                    let report: [String: Any] = [
                        "mode": "isolated-live-verification", "database": monitor.databaseURL.path,
                        "elapsedSeconds": Date().timeIntervalSince(started), "phases": phases,
                        "activeApplicationSeconds": UsageCalculator.summarize(rows, from: started, to: Date()).totalSeconds,
                        "segmentCount": rows.count,
                        "applications": Array(Set(rows.filter { $0.kind == .application }.map(\.label))).sorted(),
                        "presenceStates": Array(Set(rows.filter { $0.kind == .presence }.map(\.value))).sorted(),
                        "websiteSegments": rows.filter { $0.kind == .website }.count,
                        "applicationSecondsBeforeIdleFilter": rows.filter { $0.kind == .application }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) },
                        "error": monitor.error ?? NSNull()
                    ]
                    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                    try data.write(to: monitor.databaseURL.deletingLastPathComponent().appendingPathComponent("report.json"), options: .atomic)
                    print(String(decoding: data, as: UTF8.self))
                } catch { print("Verification failed: \(error)") }
                NSApp.terminate(nil)
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let content = response.notification.request.content
        let snapshot = (content.userInfo["timeglow.reminder.v1"] as? Data)
            .flatMap { try? JSONDecoder().decode(ReminderContext.self, from: $0) }
        let context = snapshot.flatMap { $0.isValid ? $0 : nil }
            ?? ReminderContext.legacy(identifier: response.notification.request.identifier, body: content.body,
                                      deliveredAt: response.notification.date)
        await MainActor.run {
            if let context {
                self.presentReminder(context)
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func presentWorkspace(_ section: String) {
        if section == "overview" { bookmarkWindows?.showOverview(); return }
        if section == "today" {
            navigation.period = .day
            navigation.anchor = Date()
            navigation.todayRequest += 1
        }
        if section == "scope" { navigation.scopeRequest += 1 }
        navigation.section = ["scope", "settings"].contains(section) ? "settings" : "statistics"
        if mainWindow == nil {
            let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let window = WorkspaceWindow(contentRect: .init(x: 0, y: 0, width: min(1060, frame.width - 80), height: min(803, frame.height)), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "Timeglow"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = false
            window.backgroundColor = .clear
            window.isOpaque = false
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.minSize = .init(width: 800, height: 620)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = NSHostingView(rootView: ContentView(monitor: monitor, navigation: navigation)
                .ignoresSafeArea(.container, edges: .top))
            window.center()
            mainWindow = window
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Launching an already-running menu bar app must not open the workspace.
        false
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        // Drop the hosting view as well as the window: an ordered-out SwiftUI
        // hierarchy otherwise keeps observing saves and recomputing reports.
        window.contentView = nil
        mainWindow = nil
    }
    func applicationWillTerminate(_ notification: Notification) { reminderWindow.close(); bookmarkWindows?.close(); monitor.stop() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

private struct MonitoringMenu: View {
    @ObservedObject private var updates = AppUpdates.shared
    let monitor: MonitoringController
    let openWorkspace: (String) -> Void
    var body: some View {
        Text(monitor.state)
        Button("今日所选已用 · \(DurationText.format(monitor.summary.scopedSeconds))") { openWorkspace("today") }
        Divider()
        Button("使用概览") { openWorkspace("overview") }
        Button("查看使用统计") { openWorkspace("statistics") }
        Divider()
        Button("设置…") { openWorkspace("settings") }
        Button(monitor.isPaused ? "继续记录" : "暂停记录") { monitor.togglePause() }
        Divider()
        if updates.available {
            Button(updates.pendingVersion.map { "查看更新 · \($0)…" } ?? "检查更新…") { updates.check() }
                .disabled(!updates.canCheck)
        }
        Divider()
        Button("退出 Timeglow") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
