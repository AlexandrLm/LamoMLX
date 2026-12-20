import SwiftUI

/// Call-like voice screen: model identity, a live dot orb, the current
/// exchange, an interrupt button while the model answers, and the button to
/// end the call. Listening, thinking and speaking are phases of the same call.
struct VoiceCallView: View {
    let controller: VoiceCallController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let orbSide = min(260, max(156, min(height * 0.30, width - 96)))

            ZStack {
                ambientGlow
                    .frame(width: width, height: height)
                    .clipped()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: controller.phase)

                LAMDotField()
                    .frame(width: width, height: height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                VStack(spacing: 0) {
                    header

                    Spacer(minLength: 12)

                    orbArea(orbSide: orbSide)

                    Spacer(minLength: 12)

                    transcript

                    Spacer(minLength: 16)

                    controls
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
                .frame(maxWidth: 560)
                .frame(width: width, height: height)
            }
            .frame(width: width, height: height)
        }
        .background(LAMColor.background.ignoresSafeArea())
        .task {
            controller.start()
        }
        .onDisappear {
            controller.end()
        }
    }

    /// Soft accent glow behind the orb; brighter while the call is active.
    /// The caller clips it to the screen so it never changes the layout size.
    private var ambientGlow: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        LAMColor.accent.opacity(isActivePhase ? 0.14 : 0.05),
                        .clear,
                    ],
                    center: .center,
                    startRadius: 10,
                    endRadius: 230
                )
            )
            .frame(width: 460, height: 460)
    }

    // MARK: - Header

    /// Avatar and model names centered as one group at the top of the call.
    private var header: some View {
        HStack(spacing: 10) {
            HFAvatarBadge(author: controller.modelAuthor, side: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(controller.modelFamilyTitle)
                    .font(.system(.headline, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(controller.modelVariantTitle)
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .overlay(alignment: .topTrailing) {
            #if os(macOS)
                Button {
                    controller.end()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LAMColor.textSecondary)
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .floatingGlass(in: Circle(), interactive: true)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(String(localized: "Закрыть"))
            #endif
        }
    }

    // MARK: - Orb and status

    private func orbArea(orbSide: CGFloat) -> some View {
        VStack(spacing: 12) {
            VoiceCallOrb(phase: controller.phase)
                .frame(width: orbSide, height: orbSide)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: controller.phase)

            LAMStatusCaption(text: statusText, isActive: isActivePhase)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(statusText)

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
                        .font(LAMFont.mono(10))
                        .monospacedDigit()
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                if let progress = controller.preparationProgress {
                    ProgressView(value: min(max(progress, 0), 1))
                        .progressViewStyle(.linear)
                        .tint(LAMColor.accent)
                        .frame(width: 170)
                        .scaleEffect(y: 0.7)
                        .accessibilityLabel(String(localized: "Загрузка модели"))
                } else {
                    LAMActivityDots(active: true)
                }
            }
        } else if controller.canInterruptByVoice {
            Text(String(localized: "Скажите, чтобы перебить"))
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
        } else if let notice = controller.voiceNotice, !controller.phase.isFailed {
            Text(verbatim: notice)
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
        }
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

    private var isActivePhase: Bool {
        switch controller.phase {
        case .preparing, .listening, .thinking, .speaking: true
        default: false
        }
    }

    // MARK: - Transcript

    @ViewBuilder
    private var transcript: some View {
        VStack(spacing: 12) {
            if case .failed(let message) = controller.phase {
                LAMBanner(role: .danger, message: message)
            } else {
                if let userText = currentUserText, !userText.isEmpty {
                    Text(verbatim: userText)
                        .font(.system(.footnote))
                        .foregroundStyle(LAMColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            LAMColor.surfaceMuted,
                            in: RoundedRectangle(
                                cornerRadius: LAMRadius.control, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(
                                cornerRadius: LAMRadius.control, style: .continuous)
                                .strokeBorder(LAMColor.border, lineWidth: 0.75)
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }

                if let assistantText = currentAssistantText, !assistantText.isEmpty {
                    Text(verbatim: assistantText)
                        .font(LAMFont.body(18))
                        .foregroundStyle(LAMColor.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .lineLimit(7)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                } else if controller.phase == .listening, controller.turns.isEmpty,
                    controller.partialUserText.isEmpty
                {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(LAMColor.textTertiary)

                        Text(String(localized: "Скажите что-нибудь"))
                            .font(LAMFont.body(16))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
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
                    .frame(width: 64, height: 64)
                    .background(LAMColor.surfaceMuted, in: Circle())
                    .overlay(
                        Circle().strokeBorder(
                            LAMColor.textTertiary.opacity(0.35), lineWidth: 0.75))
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
                    .frame(width: 64, height: 64)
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
            .font(LAMFont.micro(10))
            .tracking(0.8)
            .textCase(.uppercase)
            .foregroundStyle(LAMColor.textTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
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
