#if os(iOS)
    import SwiftUI

    /// Выдвижная боковая панель для iOS: следует за пальцем, закрывается тапом
    /// по затемнению и свайпом влево, при открытии слегка сдвигает чат вправо,
    /// чтобы у панели была глубина.
    ///
    /// Если жест прервала система (звонок, жест уведомлений), панель не
    /// застревает на полпути: состояние перетаскивания сбрасывается само.
    struct DrawerShell<Content: View, Sidebar: View>: View {
        @Binding var isOpen: Bool
        let width: CGFloat
        let onWillOpen: () -> Void
        private let content: Content
        private let sidebar: Sidebar

        /// Сдвиг пальца, пока он тянет панель.
        @State private var drag: CGFloat = 0
        /// Идёт ли жест. Нужен только для того, чтобы заметить отмену: при
        /// отмене `onEnded` не вызывается, а этот флаг всё равно сбрасывается.
        @GestureState private var isDragging = false

        init(
            isOpen: Binding<Bool>,
            width: CGFloat,
            onWillOpen: @escaping () -> Void = {},
            @ViewBuilder content: () -> Content,
            @ViewBuilder sidebar: () -> Sidebar
        ) {
            _isOpen = isOpen
            self.width = width
            self.onWillOpen = onWillOpen
            self.content = content()
            self.sidebar = sidebar()
        }

        /// 0 — панель закрыта, 1 — открыта полностью.
        private var progress: CGFloat {
            let base: CGFloat = isOpen ? 0 : -width
            return min(1, max(0, 1 + (base + drag) / width))
        }

        var body: some View {
            ZStack(alignment: .leading) {
                content
                    .offset(x: progress * 20)
                    .overlay(alignment: .leading) {
                        if !isOpen {
                            edgeSwipeCatcher
                        }
                    }

                Color.black
                    .opacity(Double(progress) * 0.34)
                    .ignoresSafeArea()
                    .allowsHitTesting(isOpen)
                    .onTapGesture { close() }
                    .accessibilityHidden(!isOpen)
                    .accessibilityLabel(String(localized: "Закрыть меню"))
                    .accessibilityAddTraits(.isButton)
                    .zIndex(1)

                sidebar
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .offset(x: (progress - 1) * width)
                    .shadow(
                        color: .black.opacity(0.28 * Double(progress)),
                        radius: 28, x: 6, y: 0
                    )
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isOpen)
                    .accessibilityAction(.escape) { close() }
                    .zIndex(2)
                    .simultaneousGesture(dragGesture(opening: false))
            }
            .onChange(of: isDragging) { _, dragging in
                // Жест закончился, а сдвиг остался: его прервали.
                if !dragging, drag != 0 {
                    withAnimation(.snappy(duration: 0.26)) {
                        drag = 0
                    }
                }
            }
        }

        private var edgeSwipeCatcher: some View {
            Color.clear
                .frame(width: 24)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(dragGesture(opening: true))
                .accessibilityHidden(true)
        }

        private func close() {
            guard isOpen else { return }
            withAnimation(.snappy(duration: 0.26)) {
                isOpen = false
                drag = 0
            }
        }

        /// Один жест на оба направления: `opening == true` тянет закрытую
        /// панель от края, `false` закрывает открытую.
        private func dragGesture(opening: Bool) -> some Gesture {
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard isOpen != opening else { return }

                    let t = value.translation
                    guard abs(t.width) > abs(t.height) else { return }

                    if opening {
                        guard t.width > 0 else { return }
                        onWillOpen()
                        drag = min(width, t.width)
                    } else {
                        drag = min(0, max(-width, t.width))
                    }
                }
                .onEnded { value in
                    guard isOpen != opening else { return }

                    let t = value.translation
                    let isHorizontal = abs(t.width) > abs(t.height)
                    let predicted = value.predictedEndTranslation.width
                    let shouldToggle =
                        opening
                        ? (t.width > 72 || predicted > 180)
                        : (t.width < -72 || predicted < -180)

                    withAnimation(.snappy(duration: 0.26)) {
                        if isHorizontal, shouldToggle {
                            isOpen = opening
                        }
                        drag = 0
                    }
                }
                .updating($isDragging) { _, state, _ in
                    state = true
                }
        }
    }
#endif
