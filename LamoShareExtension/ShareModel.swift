import Foundation
import Observation
import UniformTypeIdentifiers

@Observable
final class ShareModel {
    enum Phase: Equatable {
        case choosing
        case copying
        case failed(String)
    }

    private(set) var phase = Phase.choosing
    let notebooks: [SharedInbox.NotebookName]
    /// Nil: a new notebook.
    var selection: UUID?

    @ObservationIgnored private let items: [NSExtensionItem]
    @ObservationIgnored private let inbox: SharedInbox?
    @ObservationIgnored private let finish: () -> Void
    @ObservationIgnored let cancel: () -> Void

    init(
        items: [NSExtensionItem], inbox: SharedInbox? = .shared, finish: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) {
        self.items = items
        self.inbox = inbox
        self.finish = finish
        self.cancel = cancel
        notebooks = inbox?.notebooks() ?? []
        selection = notebooks.first?.id
    }

    func add() {
        guard phase != .copying else { return }
        phase = .copying
        Task {
            do {
                try await deliver()
                finish()
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func deliver() async throws {
        guard let inbox else { throw ShareError.noStorage }
        var delivery = SharedInbox.Delivery(notebookID: selection, title: "")
        let folder = try inbox.prepareFolder(for: delivery.id)
        var failure: (any Error)?
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            do {
                switch try await ShareLoader.load(provider, into: folder) {
                case .file(let name): delivery.files.append(name)
                case .link(let link): delivery.links.append(link)
                case .text(let text): delivery.texts.append(text)
                case nil: break
                }
            } catch {
                failure = error
            }
        }
        // Selected text may come only as the item's own text.
        if delivery.isEmpty,
            let text = items.compactMap({ $0.attributedContentText?.string }).first(where: { !$0.isEmpty })
        {
            delivery.texts.append(text)
        }
        // Safari sends the page title next to its link; it is not a source.
        if !delivery.links.isEmpty { delivery.texts.removeAll { $0.count < 200 } }
        guard !delivery.isEmpty else {
            inbox.remove(delivery)
            throw failure ?? ShareError.nothingToAdd
        }
        delivery.title = title(for: delivery)
        try inbox.send(delivery)
    }

    /// Name of the new notebook.
    private func title(for delivery: SharedInbox.Delivery) -> String {
        let given = items.compactMap { $0.attributedTitle?.string }.first { !$0.isEmpty }
        let file = delivery.files.first.map { ($0 as NSString).deletingPathExtension }
        let host = delivery.links.first.flatMap { URL(string: $0)?.host() }
        return given ?? file ?? host ?? ""
    }
}

enum ShareError: LocalizedError {
    case noStorage
    case nothingToAdd

    var errorDescription: String? {
        switch self {
        case .noStorage:
            String(localized: "Не удалось открыть общее хранилище. Откройте lam и попробуйте ещё раз.")
        case .nothingToAdd:
            String(localized: "Здесь нет файла, ссылки или текста, которые можно добавить.")
        }
    }
}

/// Turns one attachment into a file, a link or a text.
nonisolated enum ShareLoader {
    enum Loaded: Sendable {
        case file(String)
        case link(String)
        case text(String)
    }

    static func load(_ provider: NSItemProvider, into folder: URL) async throws -> Loaded? {
        let isFile = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        if !isFile, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
            let url = try await object(URL.self, from: provider)
        {
            return url.isFileURL ? .file(try copy(url, name: nil, to: folder)) : .link(url.absoluteString)
        }
        let isNamed = provider.suggestedName?.contains(".") == true
        if !isFile, !isNamed,
            provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
            let text = try await object(String.self, from: provider)
        {
            return .text(text)
        }
        let type = provider.registeredTypeIdentifiers.first {
            $0 != UTType.fileURL.identifier && UTType($0)?.conforms(to: .data) == true
        }
        if let type { return .file(try await file(type, from: provider, to: folder)) }
        if isFile, let url = try await object(URL.self, from: provider) {
            return .file(try copy(url, name: nil, to: folder))
        }
        return nil
    }

    private static func object<Value: _ObjectiveCBridgeable & Sendable>(
        _ type: Value.Type, from provider: NSItemProvider
    ) async throws -> Value? where Value._ObjectiveCType: NSItemProviderReading {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: type) { value, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: value) }
            }
        }
    }

    /// The system deletes its copy when the handler returns, so the file is
    /// taken inside it.
    private static func file(
        _ type: String, from provider: NSItemProvider, to folder: URL
    ) async throws -> String {
        let name = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                continuation.resume(
                    with: Result {
                        guard let url else { throw error ?? ShareError.nothingToAdd }
                        return try copy(url, name: name, to: folder)
                    })
            }
        }
    }

    private static func copy(_ url: URL, name: String?, to folder: URL) throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        var wanted = name ?? url.lastPathComponent
        // The suggested name often has no extension, and the app goes by it.
        if (wanted as NSString).pathExtension.lowercased() != url.pathExtension.lowercased(),
            !url.pathExtension.isEmpty
        {
            wanted += "." + url.pathExtension
        }
        let free = SharedInbox.freeName(wanted, in: folder)
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(free))
        return free
    }
}
