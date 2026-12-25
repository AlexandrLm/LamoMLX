import SwiftUI

enum MetricsLayout {
    /// One chart in a row on a phone, two on a wide sheet, never a third
    /// empty column.
    static let chartMinimumWidth: CGFloat = 280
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
