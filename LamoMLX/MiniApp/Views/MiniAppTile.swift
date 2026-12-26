import SwiftUI

/// The face of an app: a dark tile with a picture in signal dots, the same in
/// both appearances, like an icon on a home screen.
struct MiniAppTile: View {
    let icon: MiniAppIcon
    let title: String
    var size: CGFloat = 56

    init(app: MiniApp, size: CGFloat = 56) {
        self.init(icon: app.icon, title: app.title, size: size)
    }

    init(icon: MiniAppIcon, title: String, size: CGFloat = 56) {
        self.icon = icon
        self.title = title
        self.size = size
    }

    /// The grid of the icon takes a little over half of the tile.
    private var dot: CGFloat { size * 0.044 }

    private var rows: [String] {
        if let rows = icon.rows { return rows }
        let letter = title.first { $0.isLetter || $0.isNumber }.map { String($0) } ?? ""
        return DotMatrixFont.rows(letter) ?? MiniAppIcon.star.rows ?? []
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        DotMatrixText(
            text: "",
            layout: DotMatrixFont.layout(rows: rows, dotSize: dot, spacing: dot * 0.36),
            dotSize: dot, spacing: dot * 0.36, color: LAMColor.signal)
            .frame(width: size, height: size)
            .background(LAMColor.tile, in: shape)
            .overlay(shape.strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline))
            .accessibilityHidden(true)
    }
}

/// The name and the picture of an app.
struct MiniAppEditor: View {
    let app: MiniApp
    let library: MiniAppLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var icon: MiniAppIcon
    @FocusState private var isTitleFocused: Bool

    init(app: MiniApp, library: MiniAppLibrary) {
        self.app = app
        self.library = library
        _title = State(initialValue: app.title)
        _icon = State(initialValue: app.icon)
    }

    var body: some View {
        VStack(spacing: 20) {
            MiniAppTile(icon: icon, title: title, size: 88)
                .lamAnimation(LAMMotion.fade, value: icon)

            TextField(String(localized: "Название"), text: $title)
                .textFieldStyle(.plain)
                .font(LAMFont.body)
                .multilineTextAlignment(.center)
                .submitLabel(.done)
                .focused($isTitleFocused)
                .padding(12)
                .lamField(isFocused: isTitleFocused)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 10)], spacing: 10) {
                ForEach(MiniAppIcon.allCases, id: \.self) { option in
                    choice(option)
                }
            }

            Button(String(localized: "Сохранить"), action: save)
                .buttonStyle(LAMPrimaryButtonStyle(size: .large))
                .keyboardShortcut(.defaultAction)
        }
        .padding(LAMSpace.screen)
        .padding(.top, 12)
        #if os(iOS)
            .contentSheetChrome()
        #else
            .frame(width: 400)
        #endif
        .background(LAMColor.background)
    }

    private func choice(_ option: MiniAppIcon) -> some View {
        let isSelected = option == icon
        return Button {
            icon = option
        } label: {
            MiniAppTile(icon: option, title: title, size: 48)
                .padding(3)
                .overlay {
                    RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                        .strokeBorder(
                            isSelected ? LAMColor.accent : .clear, lineWidth: LAMStroke.selected)
                }
        }
        .buttonStyle(.lamIcon)
        .accessibilityLabel(option.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func save() {
        if title != app.title { library.rename(app.id, to: title) }
        if icon != app.icon { library.setIcon(icon, of: app.id) }
        dismiss()
    }
}

extension MiniAppIcon {
    /// For VoiceOver.
    var name: String {
        switch self {
        case .list: String(localized: "Список")
        case .timer: String(localized: "Таймер")
        case .drop: String(localized: "Капля")
        case .dice: String(localized: "Кубик")
        case .snake: String(localized: "Змейка")
        case .grid: String(localized: "Поле")
        case .coin: String(localized: "Монета")
        case .numbers: String(localized: "Калькулятор")
        case .arrows: String(localized: "Стрелки")
        case .smile: String(localized: "Улыбка")
        case .heart: String(localized: "Сердце")
        case .book: String(localized: "Книга")
        case .calendar: String(localized: "Календарь")
        case .sun: String(localized: "Солнце")
        case .dumbbell: String(localized: "Гантель")
        case .cup: String(localized: "Чашка")
        case .star: String(localized: "Звезда")
        case .chart: String(localized: "График")
        case .brush: String(localized: "Кисть")
        case .note: String(localized: "Заметка")
        case .question: String(localized: "Вопрос")
        case .bolt: String(localized: "Молния")
        case .home: String(localized: "Дом")
        case .plane: String(localized: "Самолёт")
        case .letter: String(localized: "Первая буква названия")
        }
    }
}
