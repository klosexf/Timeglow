import AppKit
import SwiftUI

enum WorkspaceStyle {
    static let toolbarHeight: CGFloat = 60
    static let cardGap: CGFloat = 16
}

// This workspace is an AppKit-owned NSWindow. Handle titlebar background
// dragging at the window boundary, before the hosting view's hit testing.
final class WorkspaceWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.clickCount == 1,
           let contentView {
            let location = event.locationInWindow
            let distanceFromTop = contentView.frame.maxY - location.y
            let width = contentView.bounds.width
            let outsideControls = location.x > 90
                && abs(location.x - width / 2) > 110
                && location.x < width - 214
            if distanceFromTop > 3 && distanceFromTop < WorkspaceStyle.toolbarHeight && outsideControls {
                performDrag(with: event)
                return
            }
        }
        super.sendEvent(event)
    }
}

struct WorkspaceToolbar: View {
    let monitor: MonitoringController
    @ObservedObject var navigation: WorkspaceNavigation

    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var status: String {
        if monitor.isPaused { return "已暂停" }
        if monitor.state == "正在记录" { return "记录中" }
        return monitor.state.contains("闲置") ? "闲置中" : "已挂起"
    }
    private var statusColor: Color {
        monitor.isPaused ? Graphite.warning : monitor.state == "正在记录" ? Graphite.safe : Graphite.muted
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                WorkspaceWindowControls().frame(width: 54, height: WorkspaceStyle.toolbarHeight)
                HStack(spacing: 8) {
                    Text("Timeglow").font(.system(size: 16, weight: .semibold))
                    if monitor.isVerification {
                        Text("开发版").font(.system(size: 10, weight: .medium)).foregroundStyle(Graphite.muted)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.white.opacity(0.075), in: Capsule())
                    }
                }.padding(.leading, 16).allowsHitTesting(false)
                Spacer(minLength: 0)
                HStack(spacing: 13) {
                    HStack(spacing: 7) {
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                        Text(status).font(.system(size: 12))
                    }
                    .foregroundStyle(Graphite.muted)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("记录状态：\(monitor.state)")
                    .help(monitor.state)
                    Button(action: monitor.togglePause) {
                        HStack(spacing: 6) {
                            Image(systemName: monitor.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 11, weight: .medium))
                            Text(monitor.isPaused ? "继续记录" : "暂停记录")
                        }.frame(width: 79)
                    }
                    .buttonStyle(.glass).controlSize(.large)
                    .foregroundStyle(monitor.isPaused ? Graphite.warning : Graphite.ink)
                    .accessibilityIdentifier("workspace.record-toggle")
                    .help(monitor.isPaused ? "恢复自动记录前台应用与已授权网站的用时。" : "暂停自动记录，已保存的统计仍可查看。")
                }
            }
            HStack(spacing: 2) {
                section("statistics", title: "使用统计", icon: "chart.bar.fill")
                section("settings", title: "设置", icon: "gearshape")
            }
            .padding(3)
            .glassEffect(.regular, in: Capsule())
            .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: navigation.section)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("主导航")
        }
        .padding(.horizontal, 20)
        .frame(height: WorkspaceStyle.toolbarHeight)
        .accessibilityIdentifier("workspace.toolbar")
    }

    private func section(_ id: String, title: String, icon: String) -> some View {
        let selected = navigation.section == id
        return Button { navigation.section = id } label: {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 13))
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? Graphite.ink : Graphite.muted)
            .frame(width: 99, height: 32)
            .background {
                if selected {
                    Capsule().fill(.white.opacity(0.16))
                        .matchedGeometryEffect(id: "selection", in: selection)
                }
            }.contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("workspace.\(id)")
    }
}

struct PeriodControl: View {
    @Binding var period: ReportPeriod
    let overview: Bool

    var body: some View {
        Picker(overview ? "应用排行的统计周期" : "统计周期", selection: $period) {
            ForEach(ReportPeriod.allCases) { item in
                Text(overview && item != .all ? (item == .week ? "本周" : "今日") : item.title)
                    .tag(item)
            }
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(.large)
    }
}

// Use AppKit's standard button factory so the system frame does not move
// the toolbar controls back into its original titlebar during a resize.
private struct WorkspaceWindowControls: NSViewRepresentable {
    func makeNSView(context: Context) -> WorkspaceControlsView { WorkspaceControlsView() }
    func updateNSView(_ view: WorkspaceControlsView, context: Context) { view.installControls() }
    static func dismantleNSView(_ view: WorkspaceControlsView, coordinator: ()) { view.restoreControls() }
}

private final class WorkspaceControlsView: NSView {
    private let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    private var buttons: [NSButton] = []
    private weak var ownerWindow: NSWindow?
    private var windowObservers: [NSObjectProtocol] = []
    private var controlsUpdateScheduled = false
    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        guard let window else { return }
        ownerWindow = window
        for name in [NSWindow.didUpdateNotification, NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleControlsUpdate() }
            })
        }
        installControls()
    }

    private func scheduleControlsUpdate() {
        guard !controlsUpdateScheduled else { return }
        controlsUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.controlsUpdateScheduled = false
            self.installControls()
        }
    }

    func installControls() {
        guard let window else { return }
        for kind in kinds { window.standardWindowButton(kind)?.isHidden = true }
        if buttons.isEmpty {
            for kind in kinds {
                guard let button = NSWindow.standardWindowButton(kind, for: window.styleMask) else { continue }
                button.target = self
                switch kind {
                case .closeButton: button.action = #selector(closeWindow(_:))
                case .miniaturizeButton: button.action = #selector(miniaturizeWindow(_:))
                default: button.action = #selector(zoomWindow(_:))
                }
                buttons.append(button)
                addSubview(button)
            }
        }
        positionControls()
    }

    override func layout() { super.layout(); positionControls() }

    private func positionControls() {
        for (index, button) in buttons.enumerated() {
            let origin = NSPoint(x: CGFloat(index) * 20, y: (bounds.height - button.frame.height) / 2)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }

    @objc private func closeWindow(_ sender: Any?) { window?.performClose(sender) }
    @objc private func miniaturizeWindow(_ sender: Any?) { window?.performMiniaturize(sender) }
    @objc private func zoomWindow(_ sender: Any?) {
        if NSEvent.modifierFlags.contains(.option) { window?.performZoom(sender) }
        else { window?.toggleFullScreen(sender) }
    }

    func restoreControls() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        for kind in kinds { ownerWindow?.standardWindowButton(kind)?.isHidden = false }
        ownerWindow = nil
    }
}
