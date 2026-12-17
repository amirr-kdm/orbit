import AppKit
import SwiftUI

/// Soft light mode: no bright white anywhere. Pages, cards and the sidebar are warm, low-glare tones tinted with the theme colour,
/// and text is a soft charcoal instead of pure black. Dark mode keeps the system colours untouched.
enum SoftLight {
    /// The current theme colour (set by the main window when the theme changes)
    static var accent: NSColor = NSColor(srgbRed: 0.42, green: 0.56, blue: 0.31, alpha: 1)

    static func isDark(_ a: NSAppearance) -> Bool { a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    /// base mixed with the theme colour by k
    static func tint(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ k: CGFloat) -> NSColor {
        let a = accent.usingColorSpace(.sRGB) ?? .gray
        return NSColor(srgbRed: r * (1 - k) + a.redComponent * k, green: g * (1 - k) + a.greenComponent * k,
                       blue: b * (1 - k) + a.blueComponent * k, alpha: 1)
    }

    // light tones (warm, around 88–95% brightness instead of 100%)
    static var page: NSColor { tint(0.918, 0.910, 0.890, 0.07) }
    static var sidebar: NSColor { tint(0.885, 0.876, 0.855, 0.09) }
    static var card: NSColor { tint(0.952, 0.946, 0.930, 0.04) }
    static var ink: NSColor { NSColor(srgbRed: 0.19, green: 0.185, blue: 0.175, alpha: 1) }
}

extension Color {
    /// Cards and boxes: a soft warm tone in light mode, the usual control background in dark mode
    static let softCard = Color(nsColor: NSColor(name: nil) { SoftLight.isDark($0) ? .controlBackgroundColor : SoftLight.card })
    /// Text colour: soft charcoal in light mode
    static let softInk = Color(nsColor: NSColor(name: nil) { SoftLight.isDark($0) ? .labelColor : SoftLight.ink })
}

/// `.regularMaterial` in dark mode, a soft card colour in light mode (frosted white glares on a light page)
struct SoftMaterial: ShapeStyle {
    var thin = false
    func resolve(in env: EnvironmentValues) -> AnyShapeStyle {
        if env.colorScheme == .dark { return thin ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.regularMaterial) }
        return AnyShapeStyle(Color(nsColor: SoftLight.card).opacity(thin ? 0.7 : 0.92))
    }
}
extension ShapeStyle where Self == SoftMaterial {
    static var softRegular: SoftMaterial { SoftMaterial() }
    static var softThin: SoftMaterial { SoftMaterial(thin: true) }
}
