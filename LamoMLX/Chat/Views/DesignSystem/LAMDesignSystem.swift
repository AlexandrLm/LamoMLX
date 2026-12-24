import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

// MARK: - Color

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

// MARK: - Typography

/// The only text faces in the app, one per role. Do not use system text styles
/// or point sizes in a view: on the Mac the system styles are 2–5 pt smaller
/// than on the iPhone, and two scales side by side look like a mistake.
///
/// Sizes are those of the iOS text styles, so Dynamic Type works on its own.
/// 11 pt is the smallest readable size and the floor of the scale.
enum LAMFont {
    /// 28 pt: the headline of a whole screen, as in the onboarding.
    static let largeTitle = face(.title, 28, .semibold)
    /// 20 pt: the headline of a full-screen state.
    static let title = face(.title3, 20, .semibold)
    /// 17 pt: the subject of a sheet or of the first card.
    static let heading = face(.headline, 17, .semibold)
    /// 16 pt: messages, documents and the composer.
    static let body = face(.callout, 16)
    /// 15 pt medium: the name of a card or an object in a list.
    static let rowTitle = face(.subheadline, 15, .medium)
    /// 15 pt: the name of a parameter, text in cards.
    static let row = face(.subheadline, 15)
    /// 13 pt medium: buttons and short states.
    static let label = face(.footnote, 13, .medium)
    /// 13 pt: explanations.
    static let note = face(.footnote, 13)

    /// 16 pt monospaced: the value of a parameter, the figure of a tile.
    static let figure = face(.callout, 16, .semibold, .monospaced)
    /// 13 pt monospaced: values inside text and progress.
    static let data = face(.footnote, 13, .medium, .monospaced)
    /// 13 pt monospaced: code.
    static let code = face(.footnote, 13, .regular, .monospaced)
    /// 11 pt monospaced: technical details under a title.
    static let mono = face(.caption2, 11, .regular, .monospaced)
    /// 11 pt monospaced medium: badges and uppercase captions.
    static let micro = face(.caption2, 11, .medium, .monospaced)

    /// Symbols keep their size when the text grows: they sit in fixed frames.
    static func icon(_ size: LAMIconSize, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size.rawValue, weight: weight)
    }

    private static func face(
        _ style: Font.TextStyle,
        _ size: CGFloat,
        _ weight: Font.Weight = .regular,
        _ design: Font.Design = .default
    ) -> Font {
        #if os(macOS)
            .system(size: size, weight: weight, design: design)
        #else
            .system(style, design: design, weight: weight)
        #endif
    }
}

/// Symbol sizes. A new size is almost always a mistake.
enum LAMIconSize: CGFloat {
    /// Inside badges and 16 pt circles.
    case tiny = 8
    /// Chevrons and marks next to 11 pt text.
    case small = 10
    /// Next to labels and row titles.
    case regular = 12
    /// Icon buttons in rows and toolbars.
    case medium = 14
    /// Composer and sheet buttons.
    case large = 17
    /// The one symbol of an empty state or a call.
    case hero = 22
}

// MARK: - Metrics

enum LAMRadius {
    /// Chips, small plates, cells.
    static let chip: CGFloat = 8
    /// Fields, panels inside cards, code, notices, list rows.
    static let control: CGFloat = 12
    /// Cards.
    static let card: CGFloat = 16
    /// Message bubbles and floating glass panels.
    static let bubble: CGFloat = 20
}

/// Distances that every screen shares. Everything else sits on the even grid:
/// 2, 4, 6, 8, 10, 12, 16, 20, 24, 32.
enum LAMSpace {
    /// From the edge of the screen to its content.
    static let screen: CGFloat = 16
    /// From the edge of a card to its content.
    static let card: CGFloat = 16
    /// Between cards.
    static let cards: CGFloat = 12
    /// Between sections of a screen.
    static let section: CGFloat = 24
    /// From the edge of the screen to the text of a conversation.
    static let transcript: CGFloat = 20
    /// Between a question and its answer.
    static let answer: CGFloat = 14
    /// Between an answer and the next question.
    static let turn: CGFloat = 30
}

enum LAMStroke {
    static let hairline: CGFloat = 0.75
    /// The border of a chosen or focused object.
    static let selected: CGFloat = 1.25
}

enum LAMOpacity {
    static let disabled: Double = 0.45
}

/// A 0.75 pt hairline that matches the brand's quiet separators.
struct LAMDivider: View {
    var body: some View {
        Rectangle()
            .fill(LAMColor.border)
            .frame(height: LAMStroke.hairline)
            .accessibilityHidden(true)
    }
}
