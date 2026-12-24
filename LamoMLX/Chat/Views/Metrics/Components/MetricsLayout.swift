import SwiftUI

/// Shared spacing and widths for the metrics sheet.
enum MetricsLayout {
    static let cardSpacing = LAMSpace.cards
    static let cardPadding = LAMSpace.card
    static let cardHeaderSpacing: CGFloat = 10
    static let cardContentSpacing: CGFloat = 8
    /// Chart panels need room for enough columns to show a trend.
    static let chartMinimumWidth: CGFloat = 220
    static let heroCornerRadius = LAMRadius.card
}

extension MetricsFormatter.Pressure {
    var tint: Color {
        switch self {
        case .normal: LAMColor.accent
        case .elevated: LAMColor.warning
        case .critical: LAMColor.danger
        }
    }
}
