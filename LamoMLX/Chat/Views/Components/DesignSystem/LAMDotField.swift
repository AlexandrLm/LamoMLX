import SwiftUI

// MARK: - Surface details

/// A faint dot grid for the empty transcript. It fades out toward the edges so
/// the content keeps the focus.
struct LAMDotField: View {
    var spacing: CGFloat = 22
    var dotDiameter: CGFloat = 1.4

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                var rowY: CGFloat = spacing / 2
                while rowY < size.height {
                    var columnX: CGFloat = spacing / 2
                    while columnX < size.width {
                        let rect = CGRect(
                            x: columnX - dotDiameter / 2,
                            y: rowY - dotDiameter / 2,
                            width: dotDiameter,
                            height: dotDiameter
                        )
                        context.fill(Path(ellipseIn: rect), with: .color(LAMColor.border))
                        columnX += spacing
                    }
                    rowY += spacing
                }
            }
            .mask(
                RadialGradient(
                    colors: [.black, .black.opacity(0.55), .clear],
                    center: .center,
                    startRadius: 20,
                    endRadius: max(proxy.size.width, proxy.size.height) * 0.48
                )
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
