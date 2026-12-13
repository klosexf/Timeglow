import AppKit
import SwiftUI

enum BookmarkLayout {
    static let size = NSSize(width: 48, height: 150)
    static let tickCount = 16
}

/// Shared by the live panel and the offline visual check, using the reference's
/// original status artwork rather than a newly drawn approximation.
struct BookmarkFace: View {
    let percent: Double
    let preferences: MonitoringPreferences
    let side: String
    var paused = false
    var recorded = true
    var scoped = true

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var right: Bool { side == "right" }
    private var hasReading: Bool { recorded && scoped }
    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: right ? 22 : 0,
            bottomLeadingRadius: right ? 22 : 0,
            bottomTrailingRadius: right ? 0 : 22,
            topTrailingRadius: right ? 0 : 22,
            style: .continuous
        )
    }

    var body: some View {
        let value = max(0, percent.isFinite ? percent : 0)
        let state = Graphite.state(percent: value, preferences: preferences)
        let status = paused ? "暂停" : !recorded ? "无记录" : !scoped ? "待选" : !preferences.notificationsEnabled ? "提醒关" : state.0
        let color = hasReading && !paused ? state.1 : Graphite.muted
        let filled = hasReading ? Int(ceil(Double(BookmarkLayout.tickCount) * min(1, value / 100))) : 0
        let reading = value >= 1000 ? ">999%" : UsageText.percent(value)
        VStack(spacing: 0) {
            symbol(value: value, color: color)
                .frame(width: 24, height: 24)
            Text(status)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .frame(height: 14)
            gauge(filled: filled, color: color)
                .padding(.vertical, 8)
            percentage(reading)
            Text(hasReading ? "已用" : "今日")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(contrast == .increased ? 1 : 0.67))
                .frame(height: 13)
        }
        .offset(x: right ? 1 : -1, y: -1)
        .frame(width: BookmarkLayout.size.width, height: BookmarkLayout.size.height)
        .foregroundStyle(.white)
        .background { surface(color: color) }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.60), .white.opacity(0.18), .white.opacity(0.095), .white.opacity(0.32)],
                               startPoint: right ? .topLeading : .topTrailing, endPoint: right ? .bottomTrailing : .bottomLeading),
                lineWidth: 0.75
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status + "，" + (hasReading ? "今日已用 " + reading : "暂无额度读数"))
    }

    @ViewBuilder private func symbol(value: Double, color: Color) -> some View {
        if paused || !hasReading {
            Image(systemName: paused ? "pause.fill" : !recorded ? "clock" : "scope")
                .font(.system(size: 13, weight: .medium))
        } else {
            let orb = value >= Double(preferences.spentPercent) ? "spent" : value >= Double(preferences.warningPercent) ? "warning" : "safe"
            Image(nsImage: BookmarkOrb.image(for: orb))
                .resizable().interpolation(.high)
                .shadow(color: color.opacity(0.32), radius: 5)
        }
    }

    private func gauge(filled: Int, color: Color) -> some View {
        VStack(spacing: 1.5) {
            ForEach((0..<BookmarkLayout.tickCount).reversed(), id: \.self) { index in
                let major = (index + 1).isMultiple(of: 4)
                let active = index < filled
                let intensity = contrast == .increased ? 1 : 1 - Double(filled - 1 - index) * 0.025
                Capsule()
                    .fill(active ? color.opacity(intensity) : .white.opacity(major ? 0.26 : 0.165))
                    .frame(width: major ? 20 : 13, height: 1.5)
                    .shadow(color: active ? color.opacity(0.36) : .clear, radius: 2)
            }
        }
    }

    private func percentage(_ reading: String) -> some View {
        let figure = hasReading ? String(reading.dropLast()) : "—"
        let size: CGFloat = figure.count > 3 ? 12 : figure.count == 3 ? 15 : 19
        return HStack(alignment: .firstTextBaseline, spacing: 0.4) {
            Text(figure)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
            if hasReading {
                Text("%")
                    .font(.system(size: figure.count >= 3 ? 10 : 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.84))
            }
        }
        .lineLimit(1).minimumScaleFactor(0.90)
        .frame(width: 42, height: 22)
    }

    @ViewBuilder private func surface(color: Color) -> some View {
        if !reduceTransparency { GraphiteGlass() }
        LinearGradient(colors: [
            Color(red: 0.225, green: 0.245, blue: 0.29),
            Color(red: 0.12, green: 0.13, blue: 0.16),
            Color(red: 0.17, green: 0.18, blue: 0.218)
        ], startPoint: right ? .topLeading : .topTrailing, endPoint: right ? .bottomTrailing : .bottomLeading)
        .opacity(reduceTransparency ? 1 : 0.94)
        RadialGradient(colors: [color.opacity(0.145), .clear],
                       center: UnitPoint(x: right ? 0.52 : 0.48, y: 0.11), startRadius: 0, endRadius: 44)
        LinearGradient(stops: [
            .init(color: .white.opacity(0.08), location: 0),
            .init(color: .clear, location: 0.12),
            .init(color: .clear, location: 0.88),
            .init(color: .white.opacity(0.045), location: 1)
        ], startPoint: right ? .leading : .trailing, endPoint: right ? .trailing : .leading)
    }
}

@MainActor
private enum BookmarkOrb {
    private static var cache: [String: NSImage] = [:]

    static func image(for state: String) -> NSImage {
        if let image = cache[state] { return image }
        let url = Bundle.main.url(forResource: state, withExtension: "webp", subdirectory: "BookmarkOrbs")
            ?? Bundle.main.url(forResource: state, withExtension: "webp")
        guard let url, let sprite = NSImage(contentsOf: url),
              let source = sprite.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let frame = source.cropping(to: .init(x: source.height * 22, y: 0, width: source.height, height: source.height)) else {
            assertionFailure("Missing original bookmark status artwork: \(state)")
            return NSImage(size: .init(width: 20, height: 20))
        }
        // Keep one original frame: restoring the artwork must not introduce a
        // perpetual animation timer into a background usage-monitoring app.
        let image = NSImage(cgImage: frame, size: .init(width: 20, height: 20))
        cache[state] = image
        return image
    }
}
