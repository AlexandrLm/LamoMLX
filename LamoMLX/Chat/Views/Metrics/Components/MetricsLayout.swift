import SwiftUI

/// Shared spacing and widths for the metrics sheet.
enum MetricsLayout {
    static let cardSpacing: CGFloat = 8
    static let cardPadding: CGFloat = 12
    static let cardHeaderSpacing: CGFloat = 10
    static let cardContentSpacing: CGFloat = 8
    /// Chart panels need room for enough columns to show a trend.
    static let chartMinimumWidth: CGFloat = 220
    static let heroCornerRadius: CGFloat = 16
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
