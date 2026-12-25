import SwiftUI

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
