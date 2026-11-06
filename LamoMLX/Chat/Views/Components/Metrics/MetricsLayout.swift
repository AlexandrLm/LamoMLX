import SwiftUI

/// Shared spacing and widths for the metrics sheet.
enum MetricsLayout {
    static let cardSpacing: CGFloat = 12
    static let contentWidth: CGFloat = 720
    static let tileMinimumWidth: CGFloat = 150
    static let tileMaximumWidth: CGFloat = 320
    static let heroCornerRadius: CGFloat = 20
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
