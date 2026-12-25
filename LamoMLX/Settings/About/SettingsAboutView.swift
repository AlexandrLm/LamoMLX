import SwiftUI

/// Version, privacy, licenses and the crash reports kept on this device.
struct SettingsAboutView: View {
    private let crashes = CrashReportStore.shared
    @State private var notices: [ThirdPartyNotice] = []

    static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    var body: some View {
        SettingsScreen(title: String(localized: "О приложении")) {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    LAMWordmark(dotSize: 4, spacing: 3.4, animates: true)
                    Text(String(localized: "Версия \(Self.version)"))
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, LAMSpace.section)

                SettingsGroup {
                    NavigationLink {
                        PrivacyView()
                    } label: {
                        SettingsIndexRow(title: String(localized: "Конфиденциальность"))
                    }
                    .buttonStyle(.lamRow)

                    NavigationLink {
                        ThirdPartyNoticesView(notices: notices)
                    } label: {
                        SettingsIndexRow(title: String(localized: "Лицензии"))
                    }
                    .buttonStyle(.lamRow)

                    Link(destination: Self.supportURL) {
                        SettingsIndexRow(title: String(localized: "Поддержка")) {
                            Text(verbatim: "GitHub")
                        } detail: {
                            EmptyView()
                        }
                    }
                    .buttonStyle(.lamRow)
                }

                if !crashes.reports.isEmpty { crashSection }
            }
        }
        .task { notices = ThirdPartyNotice.bundled() }
    }

    static let supportURL = URL(string: "https://github.com/AlexandrLm/LamoMLX/issues")!

    @ViewBuilder
    private var crashSection: some View {
        SettingsSectionLabel(title: String(localized: "Отчёты о сбоях"))

        VStack(alignment: .leading, spacing: 12) {
            Text(
                String(
                    localized:
                        "Отчёты хранятся только на этом устройстве. В них технические данные о сбое, без текста чатов и документов. Поделитесь ими, если хотите помочь исправить ошибку."
                )
            )
            .font(LAMFont.note)
            .foregroundStyle(LAMColor.textSecondary)

            HStack(spacing: 8) {
                ShareLink(items: crashes.reports) {
                    Label(String(localized: "Поделиться"), systemImage: "square.and.arrow.up")
                }
                Button(String(localized: "Удалить"), role: .destructive) {
                    crashes.removeAll()
                }
            }
            .buttonStyle(LAMSecondaryButtonStyle())
        }
        .lamCard()
    }
}

/// The privacy policy in short. The full text is `docs/release/PRIVACY.md`;
/// keep them in step.
private struct PrivacyView: View {
    private var points: [(title: String, text: String)] {
        [
            (
                String(localized: "Всё остаётся на устройстве"),
                String(
                    localized:
                        "Модели работают на вашем устройстве. Чаты, документы, фото и голос не отправляются разработчику: у приложения нет сервера, учётных записей, рекламы и аналитики."
                )
            ),
            (
                String(localized: "Загрузка моделей"),
                String(
                    localized:
                        "Модели, их описания и значки издателей скачиваются с Hugging Face. Сервис видит ваш IP‑адрес и какой файл запрошен."
                )
            ),
            (
                String(localized: "Сетевые инструменты"),
                SearchConfiguration.offersDuckDuckGo
                    ? String(
                        localized:
                            "Если они включены, поисковый запрос уходит в DuckDuckGo или на выбранный вами сервер SearXNG, ссылки открываются напрямую, а город или координаты для погоды получает Open‑Meteo. Выключите их в настройках, и приложение будет отвечать без сети."
                    )
                    : String(
                        localized:
                            "Если они включены, поисковый запрос уходит на выбранный вами сервер SearXNG, ссылки открываются напрямую, а город или координаты для погоды получает Open‑Meteo. Выключите их в настройках, и приложение будет отвечать без сети."
                    )
            ),
            (
                String(localized: "Разрешения"),
                String(
                    localized:
                        "Микрофон нужен для звонка, камера и фото — для вложений, геопозиция — для погоды. Каждое разрешение можно не давать: остальное продолжит работать."
                )
            ),
            (
                String(localized: "Удаление данных"),
                String(
                    localized:
                        "Удалите чат, блокнот или модель в приложении. Удаление приложения стирает всё сразу."
                )
            ),
        ]
    }

    var body: some View {
        SettingsScreen(title: String(localized: "Конфиденциальность")) {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(points, id: \.title) { point in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(point.title)
                            .font(LAMFont.heading)
                            .foregroundStyle(LAMColor.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Text(point.text)
                            .font(LAMFont.row)
                            .foregroundStyle(LAMColor.textSecondary)
                    }
                }
            }
            .textSelection(.enabled)
        }
    }
}

private struct ThirdPartyNoticesView: View {
    let notices: [ThirdPartyNotice]

    var body: some View {
        SettingsScreen(title: String(localized: "Лицензии")) {
            VStack(alignment: .leading, spacing: 0) {
                Text(
                    String(
                        localized:
                            "Веса моделей распространяются по лицензиям их авторов. Лицензия указана на странице каждой модели."
                    )
                )
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textSecondary)
                .padding(.bottom, 12)

                SettingsGroup {
                    ForEach(notices) { notice in
                        NavigationLink {
                            NoticeView(notice: notice)
                        } label: {
                            SettingsIndexRow(title: notice.name) {
                                Text(notice.license)
                            } detail: {
                                EmptyView()
                            }
                        }
                        .buttonStyle(.lamRow)
                    }
                }
            }
        }
    }
}

private struct NoticeView: View {
    let notice: ThirdPartyNotice

    var body: some View {
        SettingsScreen(title: notice.name) {
            LazyVStack(alignment: .leading, spacing: 12) {
                Link(notice.url.absoluteString, destination: notice.url)
                    .font(LAMFont.note)
                ForEach(Array(notice.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(verbatim: paragraph)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                }
            }
        }
    }
}

#if DEBUG
    #Preview("О приложении") {
        NavigationStack { SettingsAboutView() }
    }
#endif
