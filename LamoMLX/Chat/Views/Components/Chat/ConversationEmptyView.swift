import SwiftUI

struct ConversationEmptyView: View {
    var willLoadModel = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            LAMDotField()
                .frame(height: 340)
                .offset(y: -24)

            VStack(spacing: 0) {
                LAMWordmark(
                    dotSize: 5,
                    spacing: 4.4,
                    isLive: willLoadModel,
                    animates: !reduceMotion
                )

                Text("Intelligence, locally.")
                    .font(LAMFont.micro(9.5))
                    .tracking(2.2)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.top, 24)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 92)
            .padding(.bottom, 32)
        }
        // Точечное поле и логотип — декор. VoiceOver читает один понятный
        // элемент вместо россыпи точек.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Чат пуст. Напишите сообщение, чтобы начать."))
    }
}