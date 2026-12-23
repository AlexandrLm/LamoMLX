import Foundation

/// One file of a repository at a fixed commit.
nonisolated struct RemoteFile: Codable, Hashable, Sendable {
    var repository: String
    var commit: String
    var path: String
    /// Content address: SHA-256 for large files, the git blob hash for others.
    var etag: String
    var size: Int64
    var isLarge: Bool

    var key: String { "\(repository)@\(commit)/\(path)" }

    var url: URL? {
        let path = path.split(separator: "/").map(String.init)
            .compactMap { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) }
            .joined(separator: "/")
        return URL(string: "https://huggingface.co/\(repository)/resolve/\(commit)/\(path)")
    }
}

/// Reads what a repository contains, with content hashes, in one request.
nonisolated enum HubRepositoryIndex {
    struct Listing: Codable, Sendable {
        var commit: String
        /// The whole repository; callers pick what they need.
        var files: [RemoteFile]

        func files(matching patterns: [String]) -> [RemoteFile] {
            files.filter { file in
                patterns.isEmpty || patterns.contains { fnmatch($0, file.path, 0) == 0 }
            }
        }
    }

    enum Failure: LocalizedError, Equatable {
        case status(Int)
        case empty

        var errorDescription: String? {
            switch self {
            case .status(401), .status(403):
                String(localized: "Hugging Face не даёт доступ к этой модели.")
            case .status(404):
                String(localized: "Модель не найдена на Hugging Face.")
            case .status(429):
                String(localized: "Hugging Face просит подождать: слишком много запросов. Попробуйте через несколько минут.")
            case .status(let code):
                String(localized: "Hugging Face ответил ошибкой \(code). Попробуйте позже.")
            case .empty:
                String(localized: "В репозитории модели нет нужных файлов.")
            }
        }
    }

    static func listing(
        repository: String, revision: String, session: URLSession = .shared
    ) async throws -> Listing {
        var commit = revision
        if !isCommit(revision) {
            struct Info: Decodable { var sha: String }
            let info: Info = try await get("models/\(repository)/revision/\(revision)", session)
            commit = info.sha
        }
        let entries: [Entry] = try await get(
            "models/\(repository)/tree/\(commit)?recursive=true", session)
        return Listing(
            commit: commit, files: files(entries, repository: repository, commit: commit))
    }

    struct Entry: Decodable {
        struct Large: Decodable {
            var oid: String
            var size: Int64
        }

        var type: String
        var path: String
        var oid: String
        var size: Int64
        var lfs: Large?
    }

    static func files(
        _ entries: [Entry], repository: String, commit: String
    ) -> [RemoteFile] {
        entries.filter { $0.type == "file" }.map { entry in
            RemoteFile(
                repository: repository, commit: commit, path: entry.path,
                etag: entry.lfs?.oid ?? entry.oid, size: entry.lfs?.size ?? entry.size,
                isLarge: entry.lfs != nil)
        }
    }

    static func isCommit(_ revision: String) -> Bool {
        revision.count == 40 && revision.allSatisfy(\.isHexDigit)
    }

    private static func get<T: Decodable>(
        _ path: String, _ session: URLSession
    ) async throws -> T {
        guard let url = URL(string: "https://huggingface.co/api/\(path)") else {
            throw Failure.status(400)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else { throw Failure.status(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
