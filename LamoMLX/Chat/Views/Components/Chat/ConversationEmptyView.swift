import SwiftUI

struct ConversationEmptyView: View {
    var willLoadModel = false
    var modelSummary: String?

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
                    animates: true
                )

                Text("Intelligence, locally.")
                    .font(LAMFont.micro(9.5))
                    .tracking(2.2)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.top, 24)

                LAMDivider()
                    .frame(width: 42)
                    .padding(.vertical, 26)

                VStack(spacing: 9) {
                    Text("Чем помочь?")
                        .font(LAMFont.display(25))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(
                        willLoadModel
                            ? "Напишите сообщение — модель загрузится автоматически."
                            : "Напишите сообщение — отвечу на этом устройстве."
                    )
                    .font(LAMFont.body(15))
                    .foregroundStyle(LAMColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                }

                if let modelSummary {
                    LAMStatusCaption(
                        text: modelSummary,
                        isActive: !willLoadModel
                    )
                    .padding(.top, 22)
                }
            }
            .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 92)
        .padding(.bottom, 32)
    }
}
