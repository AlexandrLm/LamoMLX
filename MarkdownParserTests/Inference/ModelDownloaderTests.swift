import CryptoKit
import Foundation
import HuggingFace
import Testing

@testable import LamoMLX

/// The downloader against a stand-in for huggingface.co.
@Suite(.serialized)
nonisolated struct ModelDownloaderTests {
    private let commit = String(repeating: "a", count: 40)

    @Test func aSnapshotIsVerifiedAndWorksOfflineAfterwards() async throws {
        let hub = try StubHub(files: ["config.json": Data("{}".utf8), "model.safetensors": weights()])
        defer { hub.remove() }

        let progress = ProgressLog()
        let directory = try await hub.downloader.snapshot(
            of: "team/model", revision: commit, matching: ["*.json", "*.safetensors"]
        ) { progress.add($0, $1) }

        #expect(try Data(contentsOf: directory.appendingPathComponent("config.json")) == Data("{}".utf8))
        #expect(
            try Data(contentsOf: directory.appendingPathComponent("model.safetensors")) == weights())
        #expect(progress.last.map { $0.received == $0.total } == true)
        // Nothing but blobs is left beside the snapshot.
        let staged = hub.repoDirectory.appendingPathComponent("staged")
        #expect((try? FileManager.default.contentsOfDirectory(atPath: staged.path))?.isEmpty != false)

        StubProtocol.respond = { _ in .failure(URLError(.notConnectedToInternet)) }
        let offline = try await hub.downloader.snapshot(
            of: "team/model", revision: commit, matching: ["*.json"]
        ) { _, _ in }
        #expect(offline == directory)
    }

    @Test func onlyMissingFilesAreRequested() async throws {
        let hub = try StubHub(files: ["config.json": Data("{}".utf8), "model.safetensors": weights()])
        defer { hub.remove() }

        _ = try await hub.downloader.snapshot(
            of: "team/model", revision: commit, matching: ["*.json"]) { _, _ in }
        _ = try await hub.downloader.snapshot(
            of: "team/model", revision: commit, matching: ["*.json", "*.safetensors"]) { _, _ in }

        #expect(hub.requests.filter { $0.hasSuffix("config.json") }.count == 1)
        #expect(hub.requests.filter { $0.hasSuffix("model.safetensors") }.count == 1)
    }

    @Test func aDamagedFileNeverReachesTheCache() async throws {
        let hub = try StubHub(files: ["model.safetensors": weights()])
        defer { hub.remove() }
        hub.serve("model.safetensors", instead: Data(repeating: 9, count: weights().count))

        await #expect(throws: ModelDownloader.Failure.damaged("model.safetensors")) {
            try await hub.downloader.snapshot(
                of: "team/model", revision: commit, matching: []) { _, _ in }
        }
        let snapshot = hub.repoDirectory.appendingPathComponent("snapshots/\(commit)")
        #expect(
            !FileManager.default.fileExists(
                atPath: snapshot.appendingPathComponent("model.safetensors").path))
    }

    @Test func aLostConnectionIsRetried() async throws {
        let hub = try StubHub(files: ["config.json": Data("{}".utf8)])
        defer { hub.remove() }
        hub.failNext("config.json", with: .networkConnectionLost, times: 2)

        _ = try await hub.downloader.snapshot(
            of: "team/model", revision: commit, matching: []) { _, _ in }
        #expect(hub.requests.filter { $0.hasSuffix("config.json") }.count == 3)
    }

    @Test func aMissingRepositoryFailsAtOnce() async throws {
        let hub = try StubHub(files: [:])
        defer { hub.remove() }
        StubProtocol.respond = { _ in .success((404, Data())) }

        await #expect(throws: HubRepositoryIndex.Failure.status(404)) {
            try await hub.downloader.snapshot(
                of: "team/model", revision: commit, matching: []) { _, _ in }
        }
    }

    @Test func cancellingLeavesNoTransferBehind() async throws {
        let hub = try StubHub(files: ["model.safetensors": weights()])
        defer { hub.remove() }
        hub.stall("model.safetensors")

        let download = Task {
            try await hub.downloader.snapshot(
                of: "team/model", revision: commit, matching: []) { _, _ in }
        }
        await hub.waitForRequest("model.safetensors")
        download.cancel()
        await #expect(throws: CancellationError.self) { try await download.value }

        // The next attempt starts anew and succeeds.
        hub.release("model.safetensors")
        _ = try await hub.downloader.snapshot(
            of: "team/model", revision: commit, matching: []) { _, _ in }
    }

    @Test func theCacheMovesInOnePiece() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXCacheMove-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("Caches/huggingface/hub")
        let new = root.appendingPathComponent("Support/Models/hub")
        let blobs = old.appendingPathComponent("models--a--b/blobs")
        let snapshot = old.appendingPathComponent("models--a--b/snapshots/c")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        try Data("w".utf8).write(to: blobs.appendingPathComponent("e"))
        try FileManager.default.createSymbolicLink(
            atPath: snapshot.appendingPathComponent("model.safetensors").path,
            withDestinationPath: "../../blobs/e")

        try ModelCacheLocation.move(from: old, to: new)

        let moved = new.appendingPathComponent("models--a--b/snapshots/c/model.safetensors")
        #expect(try Data(contentsOf: moved) == Data("w".utf8))
        #expect(!FileManager.default.fileExists(atPath: old.path))
        let values = try new.deletingLastPathComponent().resourceValues(
            forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    private func weights() -> Data {
        Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    }
}

nonisolated struct DownloadQueueTests {
    @Test func targetsSurviveARelaunch() throws {
        let targets: [ModelLibrary.DownloadTarget] = [
            .variant(ModelCatalog.defaultVariant.id), .companion(.reranker),
            .draft(try #require(DraftModel.all.first)),
        ]
        #expect(targets.compactMap { .init(storageKey: $0.storageKey) } == targets)
        #expect(ModelLibrary.DownloadTarget(storageKey: "variant:gone/model") == nil)
    }

    @MainActor
    @Test func meteredNetworksAskFirst() async {
        let consent = DownloadConsent(defaults: .scratch(), isMetered: true)
        let asking = Task { await consent.ask(title: "LFM3", bytes: 1) }
        while consent.question == nil { await Task.yield() }
        consent.reply(.onWiFi)
        #expect(await asking.value == .onWiFi)
        #expect(consent.question == nil)

        consent.allowsMetered = true
        #expect(await consent.ask(title: "LFM3", bytes: 1) == .now)
    }

    @MainActor
    @Test func wiFiNeedsNoQuestion() async {
        let consent = DownloadConsent(defaults: .scratch(), isMetered: false)
        #expect(await consent.ask(title: "LFM3", bytes: 1) == .now)
    }
}

// MARK: - Stub

nonisolated private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(received: Int64, total: Int64)] = []
    var last: (received: Int64, total: Int64)? { lock.withLock { values.last } }
    func add(_ received: Int64, _ total: Int64) {
        lock.withLock { values.append((received, total)) }
    }
}

nonisolated private final class StubProtocol: URLProtocol, @unchecked Sendable {
    typealias Answer = Result<(Int, Data), URLError>
    /// Nil means "never answer".
    nonisolated(unsafe) static var respond: (URL) -> Answer? = { _ in nil }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let answer = Self.respond(url) else { return }
        switch answer {
        case .success(let (status, data)):
            guard
                let response = HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Length": "\(data.count)"])
            else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

nonisolated private final class StubHub: @unchecked Sendable {
    let downloader: ModelDownloader
    let repoDirectory: URL
    private let root: URL
    private let lock = NSLock()
    private var bodies: [String: Data]
    private var failures: [String: (URLError.Code, Int)] = [:]
    private var stalled: Set<String> = []
    private var log: [String] = []

    var requests: [String] { lock.withLock { log } }

    init(files: [String: Data]) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXHub-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cache = HubCache(cacheDirectory: root)
        repoDirectory = cache.repoDirectory(repo: "team/model", kind: .model)
        bodies = files
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        downloader = ModelDownloader(
            cache: cache, configuration: configuration, retryDelay: .milliseconds(1))

        let tree = files.map { path, data -> [String: Any] in
            let isLarge = path.hasSuffix(".safetensors")
            var git = Insecure.SHA1()
            git.update(data: Data("blob \(data.count)\0".utf8))
            git.update(data: data)
            var entry: [String: Any] = [
                "type": "file", "path": path, "size": data.count, "oid": Self.hex(git.finalize()),
            ]
            if isLarge {
                entry["lfs"] = ["oid": Self.hex(SHA256.hash(data: data)), "size": data.count]
            }
            return entry
        }
        let listing = try JSONSerialization.data(withJSONObject: tree)
        StubProtocol.respond = { [weak self] url in
            guard let self else { return nil }
            if url.path.contains("/tree/") { return .success((200, listing)) }
            return self.answer(url.lastPathComponent)
        }
    }

    func serve(_ name: String, instead data: Data) { lock.withLock { bodies[name] = data } }
    func failNext(_ name: String, with code: URLError.Code, times: Int) {
        lock.withLock { failures[name] = (code, times) }
    }
    func stall(_ name: String) { lock.withLock { _ = stalled.insert(name) } }
    func release(_ name: String) { lock.withLock { _ = stalled.remove(name) } }

    func waitForRequest(_ name: String) async {
        while !requests.contains(name) { await Task.yield() }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    private func answer(_ name: String) -> StubProtocol.Answer? {
        lock.withLock {
            log.append(name)
            if stalled.contains(name) { return nil }
            if let (code, left) = failures[name], left > 0 {
                failures[name] = (code, left - 1)
                return .failure(URLError(code))
            }
            return bodies[name].map { .success((200, $0)) } ?? .success((404, Data()))
        }
    }

    private static func hex(_ digest: some Sequence<UInt8>) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
struct DownloadConsentTests {
    @Test func onlyTheTopmostScreenAsks() {
        let consent = DownloadConsent(defaults: .scratch(), isMetered: true)
        let (window, sheet) = (UUID(), UUID())
        consent.presenterAppeared(window)
        consent.presenterAppeared(sheet)
        #expect(consent.presenters.last == sheet)
        // SwiftUI may report the same screen twice.
        consent.presenterAppeared(window)
        #expect(consent.presenters == [sheet, window])
        consent.presenterDisappeared(window)
        #expect(consent.presenters == [sheet])
    }

    @Test func aSecondQuestionDeclinesTheFirst() async {
        let consent = DownloadConsent(defaults: .scratch(), isMetered: true)
        async let first = consent.ask(title: "A", bytes: 1)
        while consent.question?.title != "A" { await Task.yield() }
        async let second = consent.ask(title: "B", bytes: 1, canWait: false)
        #expect(await first == .cancel)
        while consent.question?.title != "B" { await Task.yield() }
        #expect(consent.question?.canWait == false)
        consent.reply(.now)
        #expect(await second == .now)
        #expect(consent.question == nil)
    }
}
