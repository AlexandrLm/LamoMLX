import SwiftUI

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

    /// 13 pt semibold: the caption of a group of rows or cards.
    static let section = face(.footnote, 13, .semibold)
    /// 12 pt: details under a title, figures in passing.
    static let caption = face(.caption, 12)
    /// 11 pt medium: badges.
    static let badge = face(.caption2, 11, .medium)

    /// 16 pt: the value of a parameter. Digits have one width, so a value that
    /// changes does not shake.
    static let figure = face(.callout, 16, .semibold).monospacedDigit()
    /// 13 pt: values inside text and progress.
    static let data = face(.footnote, 13, .medium).monospacedDigit()
    /// 13 pt monospaced: code, and only code.
    static let code = face(.footnote, 13, .regular, .monospaced)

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
