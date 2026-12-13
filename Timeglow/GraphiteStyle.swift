import SwiftUI
import AppKit

enum Graphite {
    static let ink = Color(white: 0.97)
    static let muted = Color(red: 0.72, green: 0.74, blue: 0.78)
    static let line = Color.white.opacity(0.105)
    static let accent = Color(red: 0.8, green: 0.84, blue: 0.9)
    static let total = Color(red: 0.64, green: 0.70, blue: 0.78)
    static let safe = Color(red: 0.35, green: 0.88, blue: 0.70)
    static let warning = Color(red: 1, green: 0.72, blue: 0.34)
    static let spent = Color(red: 1, green: 0.43, blue: 0.42)
    static let link = Color(red: 0.43, green: 0.73, blue: 1)
    static let heading = Font.system(size: 26, weight: .bold)
    static let section = Font.system(size: 15, weight: .semibold)

    static func categoryColor(_ category: String) -> Color {
        switch category {
        case "网页浏览": return Color(red: 0.32, green: 0.69, blue: 1)
        case "创作与开发": return Color(red: 0.68, green: 0.56, blue: 1)
        case "沟通": return safe
        case "影音": return Color(red: 1, green: 0.66, blue: 0.38)
        default: return Color(red: 0.54, green: 0.59, blue: 0.66)
        }
    }

    static func state(percent: Double, preferences: MonitoringPreferences) -> (String, Color) {
        if percent >= Double(preferences.spentPercent) { return ("警戒", spent) }
        if percent >= Double(preferences.warningPercent) { return ("留意", warning) }
        return ("充足", safe)
    }
}

struct GraphiteGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct GraphiteSurface: View {
    var radius: CGFloat = 22
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if !opaque { GraphiteGlass() }
            Color(red: 0.060, green: 0.067, blue: 0.085).opacity(opaque ? 1 : 0.90)
            RadialGradient(colors: [Color(red: 0.45, green: 0.57, blue: 0.75).opacity(0.15), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 740)
        }
        .clipShape(shape)
        .overlay { if radius > 0 { shape.strokeBorder(.white.opacity(0.17), lineWidth: 0.75) } }
        .accessibilityHidden(true)
    }
}

/// Content stays quiet beneath the glass navigation and action controls.
private struct GroupSurface: ViewModifier {
    var radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
            shape.fill(LinearGradient(colors: [.white.opacity(0.077), .white.opacity(0.046)],
                                      startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(.white.opacity(contrast == .increased ? 0.30 : 0.085), lineWidth: 0.75))
        }
    }
}

extension View {
    func groupSurface(radius: CGFloat = 18) -> some View { modifier(GroupSurface(radius: radius)) }
}

struct SmoothQuotaBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat = 5
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.095))
                Capsule().fill(color.gradient).frame(width: geometry.size.width * max(0, min(1, fraction)))
            }
        }.frame(height: height).accessibilityHidden(true)
    }
}

/// Always pair a ring with a numeric reading. Limit overflow only in the drawing.
struct QuotaRing: View {
    let fraction: Double
    let color: Color
    let stroke: CGFloat
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.17), lineWidth: stroke)
            if fraction > 0 {
                Circle().trim(from: 0, to: min(fraction, 1))
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(stroke / 2)
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
