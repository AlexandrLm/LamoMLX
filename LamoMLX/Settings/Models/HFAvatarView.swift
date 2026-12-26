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

    /// A miss (offline launch, missing avatar) is retried after this long, so
    /// avatars appear once the network returns without spamming the Hub.
    private static let failureRetryInterval: TimeInterval = 300

    private var memoryCache: [String: Data] = [:]
    private var failedAuthors: [String: Date] = [:]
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
        guard !key.isEmpty else { return nil }
        if let failedAt = failedAuthors[key],
            Date().timeIntervalSince(failedAt) < Self.failureRetryInterval
        {
            return nil
        }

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
            failedAuthors[key] = nil
            memoryCache[key] = data
            if let diskURL = diskURL(for: key) {
                try? data.write(to: diskURL, options: .atomic)
            }
            return data
        } else {
            failedAuthors[key] = Date()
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

/// Hugging Face publisher avatar, the visual identity of a model family. Any
/// size works: a 12 pt badge beside the author name or a 44 pt tile in a list.
///
/// The slot is always reserved. Until the image arrives, or when it is
/// unavailable offline, a monogram tinted by a hue derived from the author
/// stands in, so different publishers stay distinguishable and the layout
/// never shifts when the avatar loads. The system model has no page on Hugging
/// Face and gets the symbol of Apple Intelligence.
struct HFAvatarBadge: View {
    let author: String
    var side: CGFloat = 13

    @Environment(\.colorScheme) private var colorScheme
    @State private var image: Image?

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
    }

    var body: some View {
        if author == ModelCatalog.systemFamily.author {
            LAMIconTile(systemName: "apple.intelligence", side: side)
        } else {
            avatar
        }
    }

    private var avatar: some View {
        ZStack {
            monogram

            if let image {
                // Publisher logos are usually drawn for a white page and often
                // have transparent corners; a white backing keeps dark logos
                // visible in dark mode.
                Color.white

                image
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: side >= 24 ? 0.75 : 0.5))
        .lamAnimation(LAMMotion.fade, value: image != nil)
        .task(id: author) {
            image = nil
            if let data = await HFAvatarCache.shared.avatarData(for: author),
                let decoded = HFAvatarCache.decodeImage(from: data)
            {
                image = decoded
            }
        }
        .accessibilityHidden(true)
    }

    private var monogram: some View {
        let hue = Self.hue(for: author)
        let isDark = colorScheme == .dark

        return shape
            .fill(Color(hue: hue, saturation: 0.55, brightness: isDark ? 0.55 : 0.92).opacity(isDark ? 0.45 : 0.6))
            .overlay {
                Text(verbatim: initial)
                    .font(.system(size: side * 0.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(hue: hue, saturation: 0.7, brightness: isDark ? 0.95 : 0.4))
                    .minimumScaleFactor(0.5)
            }
    }

    private var initial: String {
        author
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .first
            .map { String($0).uppercased() } ?? "?"
    }

    /// Stable across launches (FNV-1a, not `hashValue`), so a publisher keeps
    /// its colour between sessions.
    static func hue(for author: String) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in author.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return Double(hash % 360) / 360
    }
}
