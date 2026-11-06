#if os(iOS)
    import SwiftUI

    /// Выдвижная боковая панель для iOS.
    ///
    /// - Следует за пальцем и при отпускании продолжает его движение: пружина
    ///   получает скорость жеста, поэтому быстрый бросок закрывает или
    ///   открывает панель быстрее, а медленное протягивание — спокойнее.
    /// - Решение «открыть или закрыть» принимается по положению с учётом
    ///   скорости, а не по фиксированному порогу в точках.
    /// - Открывается свайпом от левого края, закрывается свайпом по панели или
    ///   по затемнению, тапом по затемнению, жестом VoiceOver «escape».
    /// - Если жест прервала система (звонок, жест уведомлений), панель не
    ///   застревает на полпути.
    /// - При открытой панели VoiceOver видит только её (`isModal`), а чат
    ///   скрыт. При «Уменьшении движения» чат не сдвигается, пружина
    ///   заменена коротким плавным переходом.
    struct DrawerShell<Content: View, Sidebar: View>: View {
        @Binding var isOpen: Bool
        let width: CGFloat
        /// Радиус внешних углов панели; нужен, чтобы тень повторяла её форму.
        let edgeCornerRadius: CGFloat
        /// Закрывать ли свайпом по самому содержимому панели. Если в списке
        /// внутри есть `swipeActions` (удаление свайпом влево), оба жеста могут
        /// сработать вместе; тогда выключи параметр: закрытие останется на
        /// затемнении.
        let swipesAnywhereToClose: Bool
        let onWillOpen: () -> Void
        private let content: Content
        private let sidebar: Sidebar

        /// Сдвиг пальца, пока он тянет панель.
        @State private var drag: CGFloat = 0
        /// `onWillOpen` вызывается один раз за жест, а не на каждый кадр.
        @State private var announcedOpening = false
        /// Идёт ли жест. Нужен только для того, чтобы заметить отмену: при
        /// отмене `onEnded` не вызывается, а этот флаг всё равно сбрасывается.
        @GestureState private var isDragging = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        /// Ширина зоны у левого края, с которой начинается открытие.
        private let edgeWidth: CGFloat = 28
        /// `DragGesture` срабатывает после этого смещения; его вычитаем, чтобы
        /// панель не «прыгала» на десять точек в начале жеста.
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

        /// 0 — панель закрыта, 1 — открыта полностью.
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
                    // Жест на всём чате, но реагирует только то, что началось
                    // у левого края. Прозрачная полоска поверх чата перехватывала
                    // бы обычные тапы в этой зоне, в том числе по кнопке меню.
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
                // Жест закончился, а сдвиг остался: его прервали.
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

        /// Затемнение: тап закрывает, свайп влево тоже.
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

        /// Тень отбрасывает простая форма под панелью, а не вся панель с
        /// вложенным списком: размытие целого дерева на каждом кадре жеста
        /// заметно нагружает GPU.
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

        /// Один жест на оба направления: `opening == true` тянет закрытую
        /// панель от края, `false` закрывает открытую. Координаты глобальные:
        /// панель движется вместе с пальцем, и в собственных координатах
        /// смещение измерялось бы относительно уезжающего вида.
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

                    // Вертикальный жест не должен менять состояние.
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

        /// Доводит панель до открытого или закрытого положения, передавая
        /// пружине скорость пальца.
        private func settle(toOpen: Bool, velocity: CGFloat) {
            let target: CGFloat = toOpen ? 1 : 0
            let remaining = abs(target - progress)

            withAnimation(settleAnimation(velocity: toOpen ? velocity : -velocity, remaining: remaining)) {
                isOpen = toOpen
                drag = 0
            }
        }

        /// - Parameters:
        ///   - velocity: скорость в точках в секунду, положительная — в сторону цели.
        ///   - remaining: оставшаяся доля пути, от 0 до 1.
        private func settleAnimation(velocity: CGFloat, remaining: CGFloat) -> Animation {
            guard !reduceMotion else { return .easeOut(duration: 0.18) }

            // Нормированная скорость: сколько полных путей в секунду.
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

    /// Решение «открыть или закрыть» вынесено в чистую функцию, чтобы его
    /// можно было проверить тестами без интерфейса.
    enum DrawerPhysics {
        /// Положение через короткое время инерции: панель открыта, если к тому
        /// моменту она прошла больше половины пути.
        ///
        /// - Parameters:
        ///   - progress: текущее положение, 0 закрыта, 1 открыта.
        ///   - velocity: скорость пальца по горизонтали, точек в секунду
        ///     (вправо положительная).
        ///   - width: полная ширина панели.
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