import Foundation
import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

/// Fetches and caches Hugging Face organization/user avatars locally on disk
/// and in memory. Single-flight deduplication ensures each author is requested
/// at most once per session, and offline/missing avatars silently fall back.
actor HFAvatarCache {
    static let shared = HFAvatarCache()

    private static let hubHost = "huggingface.co"

    private var memoryCache: [String: Data] = [:]
    private var failedAuthors: Set<String> = []
    private var inFlight: [String: Task<Data?, Never>] = [:]

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()

    private lazy var cacheDirectory: URL? = {
        guard
            let base = FileManager.default.urls(
                for: .cachesDirectory,
                in: .userDomainMask
            ).first
        else { return nil }
        let dir = base.appendingPathComponent("LamoMLX/HFAvatars", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    func avatarData(for author: String) async -> Data? {
        let trimmed = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = trimmed.lowercased()
        guard !key.isEmpty, !failedAuthors.contains(key) else { return nil }

        if let cached = memoryCache[key] {
            return cached
        }

        if let diskURL = diskURL(for: key),
            let diskData = try? Data(contentsOf: diskURL),
            isValidImage(diskData)
        {
            memoryCache[key] = diskData
            return diskData
        }

        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task<Data?, Never> {
            await fetchAvatar(author: trimmed)
        }
        inFlight[key] = task
        let data = await task.value
        inFlight[key] = nil

        if let data, isValidImage(data) {
            memoryCache[key] = data
            if let diskURL = diskURL(for: key) {
                try? data.write(to: diskURL, options: .atomic)
            }
            return data
        } else {
            failedAuthors.insert(key)
            return nil
        }
    }

    // MARK: - Network

    private func fetchAvatar(author: String) async -> Data? {
        let paths = [
            "/api/organizations/\(author)/avatar",
            "/api/users/\(author)/avatar",
        ]

        for path in paths {
            guard let url = hubURL(path: path),
                let avatarURL = await resolveAvatarURL(from: url),
                let data = await downloadImage(from: avatarURL)
            else { continue }
            return data
        }
        return nil
    }

    private func hubURL(path: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.hubHost
        components.path = path
        return components.url
    }

    private func resolveAvatarURL(from endpoint: URL) async -> URL? {
        var request = URLRequest(url: endpoint)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
            let http = response as? HTTPURLResponse,
            http.statusCode == 200,
            let payload = try? JSONDecoder().decode(AvatarResponse.self, from: data),
            let raw = payload.avatarUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        else { return nil }

        if raw.hasPrefix("/") {
            return hubURL(path: raw)
        }
        guard let parsed = URL(string: raw), parsed.scheme == "https" else {
            return nil
        }
        return parsed
    }

    private func downloadImage(from url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
            let http = response as? HTTPURLResponse,
            http.statusCode == 200,
            !data.isEmpty,
            data.count <= 2_000_000
        else { return nil }
        return data
    }

    private func diskURL(for key: String) -> URL? {
        let safe = key.map { character -> Character in
            character.isLetter || character.isNumber || character == "-" || character == "_"
                ? character : "_"
        }
        return cacheDirectory?.appendingPathComponent("\(String(safe)).img")
    }

    private func isValidImage(_ data: Data) -> Bool {
        Self.decodeImage(from: data) != nil
    }

    nonisolated static func decodeImage(from data: Data) -> Image? {
        #if os(iOS)
            guard let uiImage = UIImage(data: data) else { return nil }
            return Image(uiImage: uiImage)
        #elseif os(macOS)
            guard let nsImage = NSImage(data: data) else { return nil }
            return Image(nsImage: nsImage)
        #else
            return nil
        #endif
    }

    private struct AvatarResponse: Decodable {
        let avatarUrl: String?
    }
}

/// Small cached Hugging Face publisher avatar. The slot is always reserved:
/// a monogram stands in while the image loads or when it is unavailable
/// offline, so the author name never jumps sideways when the avatar arrives.
struct HFAvatarBadge: View {
    let author: String
    var side: CGFloat = 13

    @State private var image: Image?

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
    }

    var body: some View {
        ZStack {
            monogram

            if let image {
                image
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.5))
        .task(id: author) {
            image = nil
            if let data = await HFAvatarCache.shared.avatarData(for: author),
                let decoded = HFAvatarCache.decodeImage(from: data)
            {
                withAnimation(.easeOut(duration: 0.18)) {
                    image = decoded
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var monogram: some View {
        shape
            .fill(LAMColor.surfaceMuted)
            .overlay {
                Text(verbatim: initial)
                    .font(.system(size: side * 0.56, weight: .semibold, design: .rounded))
                    .foregroundStyle(LAMColor.textTertiary)
                    .minimumScaleFactor(0.5)
            }
    }

    private var initial: String {
        author
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .first
            .map { String($0).uppercased() } ?? ""
    }
}
