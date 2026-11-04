import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

// MARK: - Color

/// LAM brand palette and the semantic surfaces built from it.
///
/// Black and near-white carry the interface; signal green is reserved for
/// active state, selection and the single brand accent.
enum LAMColor {
    static let black = Color(hex: 0x000000)
    static let white = Color(hex: 0xF2F2F2)
    static let signal = Color(hex: 0xC7FF00)
    static let gray = Color(hex: 0x777777)

    static let deepBlack = Color(hex: 0x0A0A0A)
    static let darkSurface = Color(hex: 0x171717)
    static let midGray = Color(hex: 0xA6A6A6)
    static let lightGray = Color(hex: 0xD9D9D9)
    static let pureWhite = Color(hex: 0xFFFFFF)

    /// Transcript and sheet canvas.
    static let background = Color(light: 0xF2F2F2, dark: 0x000000)
    /// Docked navigation panel.
    static let sidebar = Color(light: 0xEAEAEA, dark: 0x0A0A0A)
    /// Cards, composer and raised controls.
    static let surface = Color(light: 0xFFFFFF, dark: 0x171717)
    /// Quiet fills for code, chips and nested rows.
    static let surfaceMuted = Color(light: 0xF2F2F2, dark: 0x0A0A0A)
    /// Slightly recessed surface for code blocks.
    static let codeSurface = Color(light: 0xE6E6E6, dark: 0x1E1E1E)

    static let textPrimary = Color(light: 0x000000, dark: 0xF2F2F2)
    static let textSecondary = Color(light: 0x777777, dark: 0xA6A6A6)
    static let textTertiary = Color(light: 0x777777, dark: 0x777777)

    static let border = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.10)
    static let borderStrong = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.18)

    /// Signal stays readable as a fill in both appearances; it is never used
    /// as small text on a light background.
    static let onSignal = Color(hex: 0x000000)

    static let warning = Color(light: 0x9A5C00, dark: 0xFFB340)
    static let danger = Color(light: 0xB00020, dark: 0xFF5C6C)

    /// Links use the signal only on black; on paper they stay black and rely
    /// on the underline for affordance.
    static let link = Color(light: 0x000000, dark: 0xC7FF00)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }

    init(light: UInt32, dark: UInt32) {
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
        convenience init(lamHex hex: UInt32) {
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
        convenience init(lamHex hex: UInt32) {
            self.init(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
#endif

// MARK: - Typography

enum LAMFont {
    static func display(_ size: CGFloat = 34) -> Font {
        .system(size: size, weight: .semibold, design: .default)
    }

    static func heading(_ size: CGFloat = 22) -> Font {
        .system(size: size, weight: .semibold, design: .default)
    }

    static func body(_ size: CGFloat = 16) -> Font {
        .system(size: size, weight: .regular, design: .default)
    }

    static func label(_ size: CGFloat = 13) -> Font {
        .system(size: size, weight: .medium, design: .default)
    }

    static func mono(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .regular, design: .monospaced)
    }

    static func data(_ size: CGFloat = 13) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }

    static func micro(_ size: CGFloat = 10) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }
}

// MARK: - Metrics

enum LAMSpace {
    static let x1: CGFloat = 4
    static let x2: CGFloat = 8
    static let x3: CGFloat = 12
    static let x4: CGFloat = 16
    static let x5: CGFloat = 20
    static let x6: CGFloat = 24
    static let x8: CGFloat = 32
    static let x12: CGFloat = 48
    static let x16: CGFloat = 64
}

enum LAMRadius {
    static let chip: CGFloat = 8
    static let control: CGFloat = 12
    static let card: CGFloat = 16
    static let composer: CGFloat = 20
}

// MARK: - Text helpers

extension View {
    /// Small technical caption: monospaced, uppercase and tracked out.
    func lamMicroLabel(_ color: Color = LAMColor.textSecondary) -> some View {
        self.font(LAMFont.micro())
            .tracking(1.1)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }

    func lamCardSurface(
        cornerRadius: CGFloat = LAMRadius.card,
        fill: Color = LAMColor.surface
    ) -> some View {
        self
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(LAMColor.border, lineWidth: 0.75)
            }
    }
}

/// A 1 px rule that matches the brand's quiet separators.
struct LAMDivider: View {
    var body: some View {
        Rectangle()
            .fill(LAMColor.border)
            .frame(height: 0.75)
            .accessibilityHidden(true)
    }
}
