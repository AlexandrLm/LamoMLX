import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A saved chat as a Markdown document: questions, answers, attachment names
/// and the pages an answer used. Reasoning is left out, as in the replayed
/// history.
nonisolated enum ChatExport {
    static func markdown(_ conversation: StoredConversation) -> String {
        var lines: [String] = ["# \(conversation.title)", ""]
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        lines.append("_\(formatter.string(from: conversation.createdAt))_")

        for message in conversation.messages {
            let isUser = message.role == "user"
            lines.append("")
            lines.append(isUser ? "## \(String(localized: "Вы"))" : "## \(String(localized: "Модель"))")
            lines.append("")
            let names = (message.attachments ?? []).map(\.name).filter { !$0.isEmpty }
            if !names.isEmpty {
                lines.append("> 📎 " + names.joined(separator: ", "))
                lines.append("")
            }
            if !message.text.isEmpty {
                lines.append(message.text)
            }
            var seen = Set<String>()
            let sources = (message.toolActivities ?? [])
                .flatMap { $0.sources ?? [] }
                .filter { seen.insert($0.canonicalKey).inserted }
            if !sources.isEmpty {
                lines.append("")
                for source in sources {
                    lines.append("- [\(source.title)](\(source.url))")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A file-safe name for the exported document.
    static func fileName(for conversation: StoredConversation) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let base = conversation.title
            .components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (base.isEmpty ? "Chat" : String(base.prefix(60))) + ".md"
    }
}

/// Shares a chat as a `.md` file. The text is built only when the user
/// actually shares, not every time the chat list renders.
nonisolated struct ChatExportDocument: Transferable {
    let conversation: StoredConversation

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(filenameExtension: "md") ?? .plainText) {
            document in
            Data(ChatExport.markdown(document.conversation).utf8)
        }
        .suggestedFileName { ChatExport.fileName(for: $0.conversation) }
    }
}
