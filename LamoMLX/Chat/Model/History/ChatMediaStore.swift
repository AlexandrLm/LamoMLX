import CryptoKit
import Foundation
import os

/// Image files of the chat history, named by content: one photo sent to
/// several chats is stored once and never rewritten.
nonisolated struct ChatMediaStore: Sendable {
    let directory: URL

    /// Collects the files one encoded value refers to.
    fileprivate final class Recorder: @unchecked Sendable {
        let store: ChatMediaStore
        private let lock = NSLock()
        private var names = Set<String>()

        init(store: ChatMediaStore) { self.store = store }

        var files: Set<String> { lock.withLock { names } }

        func save(_ data: Data) throws -> String {
            let name = try store.save(data)
            lock.withLock { _ = names.insert(name) }
            return name
        }
    }

    /// JSON of `value` with every image replaced by its file name.
    func encode<T: Encodable>(_ value: T) throws -> (payload: Data, files: Set<String>) {
        let recorder = Recorder(store: self)
        let encoder = JSONEncoder()
        encoder.userInfo[.chatMediaRecorder] = recorder
        let payload = try encoder.encode(value)
        return (payload, recorder.files)
    }

    func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.userInfo[.chatMediaStore] = self
        return decoder
    }

    /// Memory-mapped: the pages are read when the image is shown and can be
    /// dropped by the system at any time.
    func data(named name: String) -> Data? {
        // The name comes from the database; it must stay inside the folder.
        guard name == (name as NSString).lastPathComponent, !name.hasPrefix(".") else { return nil }
        return try? Data(contentsOf: directory.appendingPathComponent(name), options: .alwaysMapped)
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    private func save(_ data: Data) throws -> String {
        let name =
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + ".jpg"
        let url = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return name }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return name
    }
}

extension CodingUserInfoKey {
    nonisolated fileprivate static let chatMediaRecorder =
        CodingUserInfoKey(rawValue: "chatMediaRecorder")!
    nonisolated fileprivate static let chatMediaStore =
        CodingUserInfoKey(rawValue: "chatMediaStore")!
}

// MARK: - ChatImage coding

extension ChatImage: Codable {
    nonisolated private enum CodingKeys: String, CodingKey {
        case id, data, file, pixelWidth, pixelHeight
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let data: Data
        if let file = try container.decodeIfPresent(String.self, forKey: .file) {
            let store = decoder.userInfo[.chatMediaStore] as? ChatMediaStore
            if let loaded = store?.data(named: file) {
                data = loaded
            } else {
                // A lost photo must not take the whole chat with it.
                AppLog.history.error("Image \(file, privacy: .public) is missing")
                data = Data()
            }
        } else {
            data = try container.decode(Data.self, forKey: .data)
        }
        self.init(
            id: try container.decode(UUID.self, forKey: .id), data: data,
            pixelWidth: try container.decodeIfPresent(Int.self, forKey: .pixelWidth),
            pixelHeight: try container.decodeIfPresent(Int.self, forKey: .pixelHeight))
    }

    nonisolated func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        if let recorder = encoder.userInfo[.chatMediaRecorder] as? ChatMediaStore.Recorder {
            try container.encode(recorder.save(data), forKey: .file)
        } else {
            try container.encode(data, forKey: .data)
        }
        try container.encodeIfPresent(pixelWidth, forKey: .pixelWidth)
        try container.encodeIfPresent(pixelHeight, forKey: .pixelHeight)
    }
}
