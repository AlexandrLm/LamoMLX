#if os(iOS)
    import SwiftUI

    /// The sliding side panel for iOS.
    ///
    /// - It follows the finger and continues its movement on release: the spring
    ///   gets the speed of the gesture, so a quick flick opens or closes the
    ///   panel faster and a slow drag more calmly.
    /// - Whether to open or close is decided by position and speed together, not
    ///   by a fixed threshold in points.
    /// - It opens with a swipe from the left edge and closes with a swipe over the
    ///   panel or the dimming, a tap on the dimming, or the VoiceOver "escape".
    /// - When the system interrupts the gesture (a call, the notification swipe),
    ///   the panel does not get stuck halfway.
    /// - While it is open, VoiceOver sees only the panel (`isModal`). With Reduce
    ///   Motion the chat does not move and a short fade replaces the spring.
    struct DrawerShell<Content: View, Sidebar: View>: View {
        @Binding var isOpen: Bool
        let width: CGFloat
        /// Radius of the panel's outer corners, so that the shadow repeats its shape.
        let edgeCornerRadius: CGFloat
        /// Whether a swipe over the panel's own content closes it. If the list inside
        /// has `swipeActions` (delete by swiping left), both gestures can fire
        /// together; turn this off then, and closing stays on the dimming.
        let swipesAnywhereToClose: Bool
        let onWillOpen: () -> Void
        private let content: Content
        private let sidebar: Sidebar

        /// How far the finger has pulled the panel.
        @State private var drag: CGFloat = 0
        /// `onWillOpen` is called once per gesture, not on every frame.
        @State private var announcedOpening = false
        /// Whether a gesture is in progress. Only needed to notice a cancellation:
        /// `onEnded` is not called then, but this flag is still reset.
        @GestureState private var isDragging = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        /// Width of the zone at the left edge where opening begins.
        private let edgeWidth: CGFloat = 28
        /// `DragGesture` starts after this distance; it is subtracted, so the panel
        /// does not jump by ten points when the gesture begins.
        private let slop: CGFloat = 10

        init(
            isOpen: Binding<Bool>,
            width: CGFloat,
            edgeCornerRadius: CGFloat = 30,
            swipesAnywhereToClose: Bool = true,
            onWillOpen: @escaping () -> Void = {},
            @ViewBuilder content: () -> Content,
            @ViewBuilder sidebar: () -> Sidebar
        ) {
            _isOpen = isOpen
            self.width = width
            self.edgeCornerRadius = edgeCornerRadius
            self.swipesAnywhereToClose = swipesAnywhereToClose
            self.onWillOpen = onWillOpen
            self.content = content()
            self.sidebar = sidebar()
        }

        /// 0 is closed, 1 is fully open.
        private var progress: CGFloat {
            let travel = max(width, 1)
            let base: CGFloat = isOpen ? 0 : -travel
            return min(1, max(0, 1 + (base + drag) / travel))
        }

        var body: some View {
            ZStack(alignment: .leading) {
                content
                    .offset(x: reduceMotion ? 0 : progress * 20)
                    .accessibilityHidden(isOpen)
                    // The gesture covers the whole chat but reacts only to what began at the left
                    // edge. A transparent strip over the chat would catch ordinary taps there,
                    // including the ones on the menu button.
                    .simultaneousGesture(
                        dragGesture(opening: true),
                        including: isOpen ? .none : .all
                    )

                scrim
                    .zIndex(1)

                sidebar
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background { shadowCaster }
                    .offset(x: (progress - 1) * width)
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isOpen)
                    .accessibilityAddTraits(isOpen ? .isModal : [])
                    .accessibilityAction(.escape) { close() }
                    .simultaneousGesture(
                        dragGesture(opening: false),
                        including: (isOpen && swipesAnywhereToClose) ? .all : .none
                    )
                    .zIndex(2)
            }
            .onChange(of: isDragging) { _, dragging in
                // The gesture is over but the offset is not: it was interrupted.
                guard !dragging else { return }
                announcedOpening = false
                if drag != 0 {
                    withAnimation(settleAnimation(velocity: 0, remaining: 1)) {
                        drag = 0
                    }
                }
            }
        }

        // MARK: - Parts

        /// The dimming: a tap closes, and so does a swipe to the left.
        private var scrim: some View {
            Color.black
                .opacity(Double(progress) * 0.34)
                .ignoresSafeArea()
                .allowsHitTesting(isOpen)
                .onTapGesture { close() }
                .simultaneousGesture(
                    dragGesture(opening: false),
                    including: isOpen ? .all : .none
                )
                .accessibilityHidden(!isOpen)
                .accessibilityLabel(String(localized: "Закрыть меню"))
                .accessibilityAddTraits(.isButton)
        }

        /// A plain shape under the panel casts the shadow, not the panel with its
        /// list: blurring the whole tree on every frame of the gesture is a visible
        /// load on the GPU.
        private var shadowCaster: some View {
            UnevenRoundedRectangle(
                bottomTrailingRadius: edgeCornerRadius,
                topTrailingRadius: edgeCornerRadius,
                style: .continuous
            )
            .fill(Color.black)
            .shadow(
                color: .black.opacity(0.28 * Double(progress)),
                radius: 24, x: 6, y: 0
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        // MARK: - Actions

        private func close() {
            guard isOpen else { return }
            withAnimation(settleAnimation(velocity: 0, remaining: 1)) {
                isOpen = false
                drag = 0
            }
        }

        /// One gesture for both directions: `opening == true` pulls the closed panel
        /// from the edge, `false` closes the open one. The coordinates are global:
        /// the panel moves with the finger, and in its own coordinates the offset
        /// would be measured against a moving view.
        private func dragGesture(opening: Bool) -> some Gesture {
            DragGesture(minimumDistance: slop, coordinateSpace: .global)
                .onChanged { value in
                    guard isOpen != opening else { return }

                    let t = value.translation
                    guard abs(t.width) > abs(t.height) else { return }

                    if opening {
                        guard value.startLocation.x <= edgeWidth, t.width > 0 else { return }

                        if !announcedOpening {
                            announcedOpening = true
                            onWillOpen()
                        }
                        drag = min(width, max(0, t.width - slop))
                    } else {
                        drag = min(0, max(-width, t.width + slop))
                    }
                }
                .onEnded { value in
                    announcedOpening = false
                    guard isOpen != opening else { return }

                    let t = value.translation
                    let velocity = value.velocity.width

                    // A vertical gesture must not change the state.
                    guard abs(t.width) > abs(t.height) else {
                        settle(toOpen: isOpen, velocity: 0)
                        return
                    }

                    settle(
                        toOpen: DrawerPhysics.shouldBeOpen(
                            progress: progress,
                            velocity: velocity,
                            width: width
                        ),
                        velocity: velocity
                    )
                }
                .updating($isDragging) { _, state, _ in
                    state = true
                }
        }

        /// Brings the panel to the open or closed position and gives the spring the
        /// speed of the finger.
        private func settle(toOpen: Bool, velocity: CGFloat) {
            let target: CGFloat = toOpen ? 1 : 0
            let remaining = abs(target - progress)

            withAnimation(settleAnimation(velocity: toOpen ? velocity : -velocity, remaining: remaining)) {
                isOpen = toOpen
                drag = 0
            }
        }

        /// - Parameters:
        ///   - velocity: points per second, positive towards the target.
        ///   - remaining: the share of the way that is left, from 0 to 1.
        private func settleAnimation(velocity: CGFloat, remaining: CGFloat) -> Animation {
            guard !reduceMotion else { return .easeOut(duration: 0.18) }

            // Normalized speed: how many full ways per second.
            let distance = max(width * remaining, 1)
            let normalized = max(0, velocity) / distance

            return .interpolatingSpring(
                mass: 1,
                stiffness: 320,
                damping: 32,
                initialVelocity: Double(min(normalized, 6))
            )
        }
    }

    /// The decision to open or close is a pure function, so tests can check it
    /// without the interface.
    enum DrawerPhysics {
        /// The position after a short time of inertia: the panel is open if it would
        /// have passed more than half of the way by then.
        ///
        /// - Parameters:
        ///   - progress: current position, 0 closed, 1 open.
        ///   - velocity: horizontal speed of the finger in points per second
        ///     (positive to the right).
        ///   - width: full width of the panel.
        static func shouldBeOpen(
            progress: CGFloat,
            velocity: CGFloat,
            width: CGFloat,
            lookahead: CGFloat = 0.12
        ) -> Bool {
            let travel = max(width, 1)
            return progress + velocity / travel * lookahead > 0.5
        }
    }
#endif