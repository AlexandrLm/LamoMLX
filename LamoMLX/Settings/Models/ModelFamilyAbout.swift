import SwiftUI

/// What is known about a model: the summary, its strong and weak sides and the
/// facts of its card.
struct ModelFamilyAbout: View {
    let family: ModelFamily
    let facts: [ModelFact]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsSectionLabel(title: String(localized: "О модели"))
                .padding(.bottom, -12)

            Text(family.summary)
                .font(LAMFont.row)
                .foregroundStyle(LAMColor.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)

            if !family.highlights.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(family.highlights, id: \.self) { highlight in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle()
                                .fill(LAMColor.accent)
                                .frame(width: 5, height: 5)
                                .alignmentGuide(.firstTextBaseline) { d in
                                    d[VerticalAlignment.center] + 3
                                }
                                .accessibilityHidden(true)

                            Text(highlight)
                                .font(LAMFont.note)
                                .foregroundStyle(LAMColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, 4)
            }

            if let caveat = family.caveat {
                LAMBanner(role: .warning, message: caveat)
            }

            if !facts.isEmpty {
                SettingsGroup {
                    ForEach(facts) { fact in
                        SettingsRow {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(fact.label)
                                    .foregroundStyle(LAMColor.textSecondary)
                                Spacer(minLength: 8)
                                Text(fact.value)
                                    .foregroundStyle(LAMColor.textPrimary)
                                    .multilineTextAlignment(.trailing)
                            }
                            .font(LAMFont.note)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}
