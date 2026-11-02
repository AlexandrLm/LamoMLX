import SwiftUI

struct ConversationEmptyView: View {
    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.tertiary)
            Text("Чем помочь?")
                .font(.title3.weight(.semibold))
            Text("Напишите сообщение — отвечу на этом устройстве.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 130)
    }
}
