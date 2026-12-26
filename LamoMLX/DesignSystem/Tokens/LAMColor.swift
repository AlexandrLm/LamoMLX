import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

/// LAM brand palette and the semantic surfaces built from it.
///
/// Black and near-white carry the interface; signal green fills active
/// controls, and its darkened light-theme twin draws lines and icons.
enum LAMColor {
    /// Brand green as a fill. It only carries content through `onSignal`, so it
    /// stays a solid block in both appearances.
    static let signal = Color(hex: 0xC7FF00)

    /// Brand green as a line, icon or small dot. Signal itself is 1.1:1 on
    /// paper, so the light appearance darkens it to 5.7:1; on black it is the
    /// signal itself.
    static let accent = Color(light: 0x3E6B00, dark: 0xC7FF00)

    /// Transcript and sheet canvas.
    static let background = Color(light: 0xF2F2F2, dark: 0x000000)
    /// Docked navigation panel.
    static let sidebar = Color(light: 0xEAEAEA, dark: 0x0A0A0A)
    /// Cards, composer and raised controls.
    static let surface = Color(light: 0xFFFFFF, dark: 0x171717)
    /// Quiet fills for code, chips and nested rows. Slightly darker than the
    /// canvas, otherwise filled cards disappear in the light appearance.
    static let surfaceMuted = Color(light: 0xECECEC, dark: 0x0A0A0A)
    /// Slightly recessed surface for code blocks.
    static let codeSurface = Color(light: 0xE6E6E6, dark: 0x1E1E1E)

    /// The face of an app: dark in both appearances, under signal dots.
    static let tile = Color(hex: 0x171717)

    static let textPrimary = Color(light: 0x000000, dark: 0xF2F2F2)
    /// 6.7:1 on the light canvas, 7.4:1 on the dark surface.
    static let textSecondary = Color(light: 0x555555, dark: 0xA6A6A6)
    /// 4.6:1 on the light canvas and on the dark surface.
    static let textTertiary = Color(light: 0x6E6E6E, dark: 0x808080)

    static let border = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.10)
    static let borderStrong = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.18)

    /// Signal stays readable as a fill in both appearances; it is never used
    /// as small text on a light background.
    static let onSignal = Color(hex: 0x000000)

    /// Marks on a dot or a circle filled with `accent`.
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x000000)

    static let warning = Color(light: 0x9A5C00, dark: 0xFFB340)
    static let danger = Color(light: 0xB00020, dark: 0xFF5C6C)
    /// A solid red button under a white icon, 4.8:1 in both appearances.
    static let dangerFill = Color(hex: 0xD92D20)

    /// Links use the signal only on black; on paper they stay black and rely
    /// on the underline for affordance.
    static let link = Color(light: 0x000000, dark: 0xC7FF00)

    /// Canonical tinted wash for status chips and banners. Badges use 10% with
    /// a 30% border, banner panels a softer 8% with a 25% border; keeping the
    /// numbers here stops every call site from inventing its own opacity.
    static func wash(_ tint: Color, _ strength: Double = 0.10) -> Color {
        tint.opacity(strength)
    }
}

// Dynamic colors are resolved by SwiftUI on its own renderer thread, not on
// the main actor. With default main-actor isolation the provider closures would
// otherwise inherit `@MainActor` and trap as soon as UIKit asks for a color off
// the main thread, so the whole chain stays `nonisolated`.
extension Color {
    nonisolated init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }

    nonisolated init(light: UInt32, dark: UInt32) {
        #if os(iOS)
            self.init(
                uiColor: UIColor { traits in
                    UIColor(lamHex: traits.userInterfaceStyle == .dark ? dark : light)
                }
            )
        #elseif os(macOS)
            self.init(
                nsColor: NSColor(name: nil) { appearance in
                    let isDark =
                        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    return NSColor(lamHex: isDark ? dark : light)
                }
            )
        #else
            self.init(hex: light)
        #endif
    }
}

#if os(iOS)
    private extension UIColor {
        nonisolated convenience init(lamHex hex: UInt32) {
            self.init(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
#elseif os(macOS)
    private extension NSColor {
        nonisolated convenience init(lamHex hex: UInt32) {
            self.init(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
#endif
