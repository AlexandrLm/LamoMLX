import SwiftUI

/// Call-like voice screen in the settings generation style: a flat page with
/// a monospaced model header and status dot, the dot-matrix orb, a quiet
/// centered transcript, and a control row whose end button stays on the
/// screen's center line.
struct VoiceCallView: View {
    let controller: VoiceCallController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let orbSide = min(250, max(152, min(height * 0.29, width - 96)))

            VStack(spacing: 0) {
                header

                Spacer(minLength: 12)

                orbArea(orbSide: orbSide)

                Spacer(minLength: 12)

                transcript

                Spacer(minLength: 16)

                controls
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 18)
            .frame(maxWidth: 720)
            .frame(width: width, height: height)
        }
        .background(Color.screenBackground.ignoresSafeArea())
        .downloadConsent()
        .task {
            controller.start()
        }
        .onDisappear {
            controller.end()
        }
    }

    // MARK: - Header

    /// Model identity and call state, on one hairline row like the generation
    /// settings header.
    private var header: some View {
        GenerationRow {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(controller.modelFamilyTitle)
                        .font(.system(.headline, design: .monospaced, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(controller.modelVariantTitle)
                        .font(LAMFont.mono(11))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 8)

                statusBadge

                #if os(macOS)
                    Button {
                        controller.end()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LAMColor.textSecondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(String(localized: "Закрыть"))
                #endif
            }
        }
    }

    /// Filled signal dot while the call works, a ring before it starts, and a
    /// danger dot on failure.
    private var statusBadge: some View {
        HStack(spacing: 6) {
            Group {
                switch controller.phase {
                case .failed:
                    Circle()
                        .fill(LAMColor.danger)
                case .preparing, .listening, .thinking, .speaking:
                    Circle()
                        .fill(LAMColor.accent)
                case .idle:
                    Circle()
                        .strokeBorder(LAMColor.accent, lineWidth: 1.2)
                }
            }
            .frame(width: 7, height: 7)

            GenerationLabel(title: statusText, isSecondary: true)
        }
        .contentTransition(.opacity)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        switch controller.phase {
        case .idle:
            String(localized: "Ожидание")
        case .preparing:
            String(localized: "Подготовка")
        case .listening:
            String(localized: "Слушаю")
        case .thinking:
            String(localized: "Думаю")
        case .speaking:
            String(localized: "Говорю")
        case .failed:
            String(localized: "Ошибка")
        }
    }

    // MARK: - Orb and detail

    private func orbArea(orbSide: CGFloat) -> some View {
        VStack(spacing: 12) {
            VoiceCallOrb(phase: controller.phase)
                .frame(width: orbSide, height: orbSide)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: controller.phase)

            orbDetail
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var orbDetail: some View {
        if controller.phase == .preparing {
            VStack(spacing: 8) {
                if let detail = controller.preparationDetail {
                    Text(verbatim: detail)
                        .font(LAMFont.mono(11))
                        .monospacedDigit()
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                if let progress = controller.preparationProgress {
                    LAMDotMeter(
                        value: min(max(progress, 0), 1),
                        tint: LAMColor.accent,
                        dotDiameter: 2.6,
                        dotSpacing: 3.6,
                        label: String(localized: "Загрузка модели")
                    )
                    .frame(width: 150)
                } else {
                    LAMActivityDots(active: true)
                }
            }
        } else if controller.canInterruptByVoice {
            Text(String(localized: "Скажите, чтобы перебить"))
                .font(LAMFont.mono(11))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
        } else if let notice = controller.voiceNotice, !controller.phase.isFailed {
            Text(verbatim: notice)
                .font(LAMFont.mono(11))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
        }
    }

    // MARK: - Transcript

    @ViewBuilder
    private var transcript: some View {
        VStack(spacing: 12) {
            if case .failed(let message) = controller.phase {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(LAMColor.warning)

                    Text(verbatim: message)
                        .font(.system(.footnote))
                        .foregroundStyle(LAMColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 420)
            } else {
                if let userText = currentUserText, !userText.isEmpty {
                    Text(verbatim: userText)
                        .font(.system(.callout))
                        .foregroundStyle(LAMColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }

                if let assistantText = currentAssistantText, !assistantText.isEmpty {
                    Text(verbatim: assistantText)
                        .font(.system(.title3))
                        .foregroundStyle(LAMColor.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .lineLimit(7)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                } else if controller.phase == .listening, controller.turns.isEmpty,
                    controller.partialUserText.isEmpty
                {
                    DotMatrixText(
                        text: String(localized: "Скажите что-нибудь"),
                        dotSize: 1.6,
                        spacing: 0.75,
                        color: LAMColor.textTertiary
                    )
                }
            }
        }
        .frame(maxWidth: 460)
        .frame(minHeight: 108, alignment: .center)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: controller.phase)
    }

    private var currentUserText: String? {
        switch controller.phase {
        case .listening, .preparing:
            controller.partialUserText
        default:
            controller.turns.last?.user
        }
    }

    private var currentAssistantText: String? {
        controller.turns.last?.assistant
    }

    // MARK: - Controls

    @ViewBuilder
    private var controls: some View {
        if case .failed = controller.phase {
            HStack(spacing: 12) {
                Button(String(localized: "Повторить")) {
                    controller.retry()
                }
                .buttonStyle(LAMPrimaryButtonStyle(compact: true))

                Button(String(localized: "Закрыть")) {
                    controller.end()
                    dismiss()
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            }
            .frame(maxWidth: .infinity)
        } else {
            // The end button is always centered on its own layer. The interrupt
            // button appears at the left of the same fixed-width area and never
            // moves the end button.
            ZStack {
                endCallButton

                if controller.canInterrupt {
                    HStack {
                        interruptButton
                        Spacer(minLength: 0)
                    }
                    .frame(width: 260)
                    .transition(.scale(scale: 0.88).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: controller.canInterrupt)
        }
    }

    private var interruptButton: some View {
        VStack(spacing: 8) {
            Button {
                controller.interrupt()
            } label: {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .frame(width: 60, height: 60)
                    .background(LAMColor.surfaceMuted, in: Circle())
                    .overlay(Circle().strokeBorder(LAMColor.border, lineWidth: 0.75))
                    .contentShape(Circle())
            }
            .buttonStyle(LAMPressableStyle(shape: .circle, scale: 0.94, pressedOpacity: 0.8))
            .accessibilityLabel(String(localized: "Перебить"))
            .accessibilityHint(String(localized: "Остановить ответ и начать говорить"))

            controlLabel(String(localized: "Перебить"))
        }
    }

    private var endCallButton: some View {
        VStack(spacing: 8) {
            Button {
                controller.end()
                dismiss()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 60, height: 60)
                    .background(Color(hex: 0xD92D20), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(LAMPressableStyle(shape: .circle, scale: 0.94, pressedOpacity: 0.85))
            .accessibilityLabel(String(localized: "Завершить звонок"))

            controlLabel(String(localized: "Завершить звонок"))
        }
    }

    private func controlLabel(_ text: String) -> some View {
        Text(text)
            .font(LAMFont.mono(11))
            .foregroundStyle(LAMColor.textTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }
}

// MARK: - Orb

/// Dot-matrix voice orb. Its rings drift while the call prepares, breathe
/// while listening, drift faster while the model thinks, and ripple while it
/// speaks.
private struct VoiceCallOrb: View {
    let phase: VoiceCallController.Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isAnimating: Bool {
        guard !reduceMotion else { return false }
        switch phase {
        case .preparing, .listening, .thinking, .speaking: return true
        default: return false
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isAnimating)) { context in
            let time = isAnimating ? context.date.timeIntervalSinceReferenceDate : 0
            Canvas { canvas, size in
                draw(in: &canvas, size: size, time: time)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let cx = Double(size.width / 2)
        let cy = Double(size.height / 2)
        let minSide = Double(min(size.width, size.height))
        let motion: Double = isAnimating ? 1 : 0

        let haloRadius = minSide * 0.29 * (1 + 0.02 * sin(time * 2) * motion)
        let haloRect = CGRect(
            x: cx - haloRadius, y: cy - haloRadius, width: haloRadius * 2,
            height: haloRadius * 2)
        canvas.stroke(
            Path(ellipseIn: haloRect),
            with: .color(LAMColor.accent.opacity(0.22)),
            lineWidth: 1)

        let radii: [Double] = [0.15, 0.23, 0.31]
        let counts = [12, 20, 28]
        let dotSize = minSide * 0.016

        for (ringIndex, fraction) in radii.enumerated() {
            let baseRadius = minSide * fraction
            let count = counts[ringIndex]
            let spin = rotation(ring: ringIndex, time: time)
            for dotIndex in 0..<count {
                let baseAngle = Double(dotIndex) / Double(count) * 2 * Double.pi
                let angle = baseAngle + spin
                var radius = baseRadius
                var diameter = dotSize
                var color = LAMColor.textPrimary
                var opacity = 0.85

                switch phase {
                case .listening:
                    let wave = sin(time * 2.4 + Double(ringIndex) * 0.9 + baseAngle * 2)
                    radius += minSide * 0.012 * motion * wave
                    diameter = dotSize * (0.85 + 0.25 * (wave + 1) / 2 * motion)
                    opacity = 0.55 + 0.3 * (wave + 1) / 2 * motion
                    if ringIndex == 2, dotIndex % 7 == 0, motion > 0 {
                        color = LAMColor.accent
                    }
                case .preparing:
                    let wave =
                        (sin(time * 2 + Double(dotIndex) * 0.45 + Double(ringIndex) * 1.1)
                            + 1) / 2
                    opacity = 0.25 + 0.35 * wave * motion
                    diameter = dotSize * (0.75 + 0.15 * wave * motion)
                case .thinking:
                    let wave =
                        (sin(time * 3 + Double(dotIndex) * 0.6 + Double(ringIndex) * 1.1) + 1)
                        / 2
                    opacity = 0.35 + 0.55 * wave * motion
                    diameter = dotSize * (0.8 + 0.25 * wave * motion)
                case .speaking:
                    let wave = abs(
                        sin(time * 7 + baseAngle * 3 + Double(ringIndex) * 1.3))
                    radius += minSide * 0.028 * motion * wave
                    diameter = dotSize * (0.85 + 1.1 * wave * motion)
                    opacity = 0.55 + 0.45 * wave * motion
                    if ringIndex == 2, wave > 0.45, motion > 0 {
                        color = LAMColor.accent
                    }
                default:
                    opacity = 0.35
                    diameter = dotSize * 0.8
                }

                let x = cx + cos(angle) * radius
                let y = cy + sin(angle) * radius
                let rect = CGRect(
                    x: x - diameter / 2, y: y - diameter / 2,
                    width: diameter, height: diameter)
                canvas.fill(Path(ellipseIn: rect), with: .color(color.opacity(opacity)))
            }
        }

        let pulse: Double
        switch phase {
        case .preparing:
            pulse = 0.9 + 0.1 * sin(time * 3.5) * motion
        case .listening:
            pulse = 1 + 0.16 * sin(time * 3.2) * motion
        case .thinking:
            pulse = 0.88 + 0.16 * sin(time * 6) * motion
        case .speaking:
            pulse = 1 + 0.3 * abs(sin(time * 8)) * motion
        default:
            pulse = 1
        }
        let centerDiameter = minSide * 0.105 * pulse
        let centerRect = CGRect(
            x: cx - centerDiameter / 2, y: cy - centerDiameter / 2,
            width: centerDiameter, height: centerDiameter)
        let centerColor: Color
        if case .failed = phase {
            centerColor = LAMColor.danger
        } else {
            centerColor = LAMColor.accent
        }
        canvas.fill(Path(ellipseIn: centerRect), with: .color(centerColor))
    }

    private func rotation(ring: Int, time: TimeInterval) -> Double {
        guard isAnimating else { return 0 }
        let direction = ring % 2 == 0 ? 1.0 : -1.0
        switch phase {
        case .preparing: return time * 0.25 * direction
        case .thinking: return time * 0.55 * direction
        case .listening: return time * 0.1 * direction
        case .speaking: return time * 0.18 * direction
        default: return 0
        }
    }
}
