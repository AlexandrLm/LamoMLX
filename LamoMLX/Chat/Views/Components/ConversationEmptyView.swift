import SwiftUI

struct ConversationEmptyView: View {
    var willLoadModel = false
    var modelSummary: String?

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.tertiary)

            Text("Чем помочь?")
                .font(.title3.weight(.semibold))

            Text(
                willLoadModel
                    ? "Напишите сообщение — модель загрузится автоматически."
                    : "Напишите сообщение — отвечу на этом устройстве."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)

            if willLoadModel, let modelSummary {
                Label(modelSummary, systemImage: "arrow.down.circle")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 130)
    }
}
