import SwiftUI

/// The screen of a voice call: who answers and for how long the call goes on,
/// a field of dots that moves with the voices, what was said, and three
/// buttons. A tap on the field stops the answer.
struct VoiceCallView: View {
    let controller: VoiceCallController

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // A phone on its side has no height for a column.
            let isWide = size.width > size.height && size.height < 520
            let layout =
                isWide
                ? AnyLayout(HStackLayout(spacing: LAMSpace.section))
                : AnyLayout(VStackLayout(spacing: 12))

            VStack(spacing: 0) {
                header

                layout {
                    orb.frame(height: orbSide(in: size, isWide: isWide))
                    content.frame(maxHeight: .infinity)
                }
                .padding(.top, isWide ? 12 : 28)
                .padding(.bottom, 12)

                controls
            }
            .padding(.horizontal, LAMSpace.screen)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .frame(maxWidth: isWide ? .infinity : 720)
            .frame(width: size.width, height: size.height)
        }
        .background(Color.screenBackground.ignoresSafeArea())
        .downloadConsent()
        .sensoryFeedback(trigger: controller.phase) { old, new in
            switch new {
            case .listening where old == .preparing || old == .onHold: .success
            case .thinking: .impact(weight: .light)
            case .failed: .error
            default: nil
            }
        }
        .task {
            ScreenAwake.set(true, for: .voiceCall)
            controller.start()
        }
        .onDisappear {
            ScreenAwake.set(false, for: .voiceCall)
            controller.end()
        }
    }

    private func close() {
        controller.end()
        dismiss()
    }

    // MARK: - Header

    private var header: some View {
        LAMAdaptiveStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Голосовой режим"))
                    .font(LAMFont.heading)
                    .foregroundStyle(LAMColor.textPrimary)

                Text(verbatim: controller.modelVariantTitle)
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }

            status

            #if os(macOS)
                SheetCloseButton { close() }
            #endif
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { LAMDivider() }
    }

    private var status: some View {
        HStack(spacing: 8) {
            SettingsLight(
                isOn: ![.idle, .onHold].contains(controller.phase),
                tint: controller.phase.isFailed ? LAMColor.danger : LAMColor.accent)

            Text(statusText)
                .font(LAMFont.label)
                .contentTransition(.opacity)

            if let start = controller.connectedAt, !controller.phase.isFailed {
                Text(start, style: .timer)
                    .font(LAMFont.label)
                    .monospacedDigit()
            }
        }
        .foregroundStyle(LAMColor.textSecondary)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var statusText: String {
        switch controller.phase {
        case .idle: String(localized: "Ожидание")
        case .preparing: String(localized: "Подготовка")
        case .listening where controller.isMuted: String(localized: "Без микрофона")
        case .listening: String(localized: "Слушает")
        case .thinking: String(localized: "Думает")
        case .speaking: String(localized: "Говорит")
        case .onHold: String(localized: "Пауза")
        case .failed: String(localized: "Ошибка")
        }
    }

    // MARK: - Field of dots

    private func orbSide(in size: CGSize, isWide: Bool) -> CGFloat {
        if isWide { return max(120, size.height * 0.5) }
        // Large text needs the room more than the picture does.
        let share = typeSize.isAccessibilitySize ? 0.16 : 0.36
        return min(320, max(100, min(size.height * share, size.width - 80)))
    }

    private var orb: some View {
        Button {
            controller.interrupt()
        } label: {
            VoiceCallOrb(
                phase: controller.phase, level: controller.level, isMuted: controller.isMuted,
                progress: controller.preparationProgress
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(controller.canInterrupt)
        // The same action has a labelled button below.
        .accessibilityHidden(true)
    }

    // MARK: - Text

    @ViewBuilder
    private var content: some View {
        if case .failed(let message) = controller.phase {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(LAMFont.icon(.hero))
                    .foregroundStyle(LAMColor.warning)
                    .accessibilityHidden(true)

                Text(verbatim: message)
                    .font(LAMFont.row)
                    .foregroundStyle(LAMColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 8) {
                VoiceCallTranscript(
                    turns: controller.turns, partial: controller.partialUserText,
                    isListening: controller.phase == .listening)

                if let note {
                    Text(verbatim: note)
                        .font(LAMFont.caption)
                        .monospacedDigit()
                        .foregroundStyle(LAMColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 360)
                }
            }
        }
    }

    private var note: String? {
        controller.phase == .preparing ? controller.preparationDetail : controller.voiceNotice
    }

    // MARK: - Controls

    @ViewBuilder
    private var controls: some View {
        switch controller.phase {
        case .failed:
            pair(String(localized: "Повторить")) { controller.retry() }
        case .onHold:
            pair(String(localized: "Продолжить")) { controller.resume() }
        default:
            VoiceCallControls(
                isMuted: controller.isMuted,
                canMute: controller.connectedAt != nil,
                canInterrupt: controller.canInterrupt,
                onMute: { controller.setMuted(!controller.isMuted) },
                onEnd: close,
                onInterrupt: { controller.interrupt() })
        }
    }

    private func pair(_ title: String, action: @escaping () -> Void) -> some View {
        LAMAdaptiveStack(spacing: 12) {
            Button(title, action: action)
                .buttonStyle(LAMPrimaryButtonStyle())

            Button(String(localized: "Завершить"), action: close)
                .buttonStyle(LAMSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity)
    }
}

#if DEBUG
    #Preview("Звонок", traits: .landscapeLeft) {
        let services = AppServices.isolated()
        VoiceCallView(controller: services.voice)
            .onAppear {
                services.voice.showPreview(
                    phase: .speaking,
                    turns: [VoiceTurn(user: "А вкрутую?", lines: ["Восемь–десять минут."])])
            }
    }
#endif
