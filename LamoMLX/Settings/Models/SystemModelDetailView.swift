import SwiftUI

/// The page of the model built into the system. There are no files to choose,
/// download or delete, so it says whether the model is ready, lets the chat use
/// it and lists what the system reports about it.
struct SystemModelDetailView: View {
    let model: ChatModel

    private let family = ModelCatalog.systemFamily

    var body: some View {
        SettingsScreen(title: family.title) {
            VStack(alignment: .leading, spacing: 12) {
                if model.isBusy {
                    ModelBusyBanner(model: model)
                }

                ModelFamilyHeader(
                    family: family,
                    facts: [ModelVariant.system.approximateSize, SystemModel.versionName ?? ""],
                    isInUse: isInUse)
                SystemModelNotice()
                action
                ModelFamilyAbout(family: family, facts: facts)
            }
            .lamAnimation(LAMMotion.fade, value: model.isBusy)
            .lamAnimation(LAMMotion.fade, value: isInUse)
        }
    }

    // MARK: - Action

    private var isInUse: Bool { model.variant.isSystem }

    @ViewBuilder
    private var action: some View {
        if isInUse {
            LAMInUseLabel(
                text: String(localized: "Используется в чате"),
                isBlocked: !SystemModel.isAvailable)
        } else if SystemModel.isAvailable {
            Button {
                Task { await model.activateVariant(.system) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(LAMFont.icon(.regular, .regular))
                    Text(String(localized: "Использовать"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(LAMPrimaryButtonStyle())
            .disabled(model.isBusy || model.isGenerating)

            if model.isGenerating {
                LAMBanner(
                    role: .info,
                    message: String(
                        localized: "Во время ответа модель не меняется — дождитесь завершения."),
                    icon: "hourglass",
                    style: .inline)
            }
        }
    }

    // MARK: - Facts

    /// Only what the system says itself; the window is unknown until the model
    /// is ready.
    private var facts: [ModelFact] {
        var facts: [ModelFact] = []
        if let version = SystemModel.versionName {
            facts.append(ModelFact(label: String(localized: "Версия"), value: version))
        }
        if SystemModel.isAvailable {
            facts.append(
                ModelFact(
                    label: String(localized: "Контекст"),
                    value: GenerationContextSection.tokenLabel(SystemModel.contextTokens)))
        }
        facts.append(ModelFact(label: String(localized: "Вход"), value: family.capability))
        facts.append(ModelFact(label: String(localized: "Языки"), value: languages))
        return facts
    }

    private var languages: String {
        let locale = Locale.interface
        return SystemModel.languageCodes
            .map { locale.localizedString(forLanguageCode: $0) ?? $0 }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .joined(separator: ", ")
    }
}

#if DEBUG
    #Preview("Модель Apple") {
        NavigationStack {
            SystemModelDetailView(model: .preview())
        }
    }
#endif
