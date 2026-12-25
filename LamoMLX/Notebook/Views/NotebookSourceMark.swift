import SwiftUI

extension SourceFormat {
    var icon: DotMatrixIcon.Name {
        switch self {
        case .pdf, .document, .text: .file
        case .table: .table
        case .slides: .slides
        case .book: .book
        case .web: .globe
        case .photo: .photo
        case .note: .note
        }
    }

    var title: String {
        switch self {
        case .pdf: "PDF"
        case .document: String(localized: "Документ")
        case .table: String(localized: "Таблица")
        case .slides: String(localized: "Презентация")
        case .book: String(localized: "Книга")
        case .web: String(localized: "Веб-страница")
        case .photo: String(localized: "Фото")
        case .note: String(localized: "Заметка")
        case .text: String(localized: "Текст")
        }
    }
}

extension NotebookSource {
    /// "PDF · 6 стр.": what the document is, without the figures of the model.
    var brief: String {
        var parts: [String] = []
        if format == .web, let url, let host = URL(string: url)?.host() {
            parts.append(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
        } else {
            parts.append(format.title)
        }
        if pageCount > 1 { parts.append(String(localized: "\(pageCount) стр.")) }
        return parts.joined(separator: " · ")
    }

    var statusText: String {
        switch status {
        case .queued: String(localized: "В очереди")
        case .extracting: String(localized: "Читаю документ…")
        case .recognizing: String(localized: "Распознаю страницы…")
        case .indexing: String(localized: "Индексирую…")
        case .ready: brief
        case .failed: error ?? String(localized: "Не удалось обработать")
        }
    }
}

/// The pictogram of a source on its plate: the same one in the list, on the
/// shelf and above the document.
struct NotebookSourceMark: View {
    let format: SourceFormat
    var side: CGFloat = 40
    var tint: Color = LAMColor.textPrimary

    var body: some View {
        // The widest pictogram is eleven dots and takes three fifths.
        let pitch = side * 0.6 / 11
        DotMatrixIcon(
            name: format.icon, dotSize: pitch * 0.74, spacing: pitch * 0.26, color: tint)
            .frame(width: side, height: side)
            .lamSurface(
                RoundedRectangle(cornerRadius: side * 0.28, style: .continuous),
                fill: LAMColor.surfaceMuted)
            .accessibilityHidden(true)
    }
}
