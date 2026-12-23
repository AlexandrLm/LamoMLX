import CryptoKit
import Foundation
import HuggingFace
import os

/// Downloads repository snapshots into the Hugging Face cache.
///
/// On iOS the transfers belong to the system: they go on while the app is
/// suspended and after it was terminated for memory. Everything needed to
/// file a finished transfer travels in its `taskDescription`, so a fresh
/// process can finish the work of the previous one.
nonisolated final class ModelDownloader: NSObject, @unchecked Sendable {
    static let shared = ModelDownloader()

    /// Which networks a transfer may use. A session per policy, because the
    /// policy of an interrupted transfer cannot be changed inside its resume
    /// data.
    enum Network: String, CaseIterable, Sendable {
        case unmetered
        case any

        var sessionIdentifier: String { "com.personalteam.LamoMLX.models.\(rawValue)" }
    }

    enum Failure: LocalizedError, Equatable {
        case damaged(String)

        var errorDescription: String? {
            switch self {
            case .damaged(let name):
                String(localized: "Файл \(name) скачался с ошибкой. Попробуйте ещё раз.")
            }
        }
    }

    private struct Transfer {
        var file: RemoteFile
        var task: URLSessionDownloadTask?
        var network: Network
        var received: Int64 = 0
        var attempts = 0
        /// Where the finished file waits to be verified.
        var staged: URL?
        var status: Int?
        var waiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
    }

    private struct Observer {
        /// Size of every file; a file that is on disk counts in full.
        var sizes: [String: Int64]
        var done: Set<String> = []
        var report: @Sendable (Int64, Int64) -> Void
    }

    private static let maxAttempts = 5

    private let lock = NSLock()
    private var transfers: [String: Transfer] = [:]
    private var observers: [UUID: Observer] = [:]
    private var networks: [String: Network] = [:]
    private var sessions: [Network: URLSession] = [:]
    private var adoption: Task<Void, Never>?
    /// Finished files still being verified and filed.
    private var storing = 0
    private var deliveredEvents: Set<String> = []
    private var idleWaiters: [(identifier: String, continuation: CheckedContinuation<Void, Never>)] = []

    private let cache: HubCache
    /// Replaces the system sessions in tests.
    private let testConfiguration: URLSessionConfiguration?
    private let retryDelay: Duration

    override convenience init() {
        self.init(cache: .default)
    }

    init(
        cache: HubCache, configuration: URLSessionConfiguration? = nil,
        retryDelay: Duration = .seconds(1)
    ) {
        self.cache = cache
        testConfiguration = configuration
        self.retryDelay = retryDelay
        super.init()
    }

    // MARK: - Snapshots

    /// Returns the folder with every file of the revision that matches
    /// `patterns`, downloading what is missing. Without a network it works
    /// for snapshots that are already complete.
    func snapshot(
        of repository: String, revision: String, matching patterns: [String],
        progress: @escaping @Sendable (_ received: Int64, _ total: Int64) -> Void
    ) async throws -> URL {
        guard let repo = Repo.ID(rawValue: repository) else {
            throw DownloaderError.invalidRepositoryID(repository)
        }
        let recorded = recordedSnapshot(repo, revision: revision, matching: patterns)
        // A branch can move, a commit cannot.
        if let recorded, HubRepositoryIndex.isCommit(revision) {
            progress(1, 1)
            return recorded
        }

        let listing: HubRepositoryIndex.Listing
        do {
            listing = try await HubRepositoryIndex.listing(
                repository: repository, revision: revision,
                session: testConfiguration.map { URLSession(configuration: $0) } ?? .shared)
        } catch {
            try Task.checkCancellation()
            if let recorded { return recorded }
            // Files that an earlier version downloaded have no record.
            if let directory = try? await HubClient(cache: cache).downloadSnapshot(
                of: repo, revision: revision, matching: patterns, localFilesOnly: true)
            {
                return directory
            }
            throw error
        }

        let files = listing.files(matching: patterns)
        guard !files.isEmpty else { throw HubRepositoryIndex.Failure.empty }
        record(listing, repo: repo, revision: revision)

        let observer = UUID()
        lock.withLock {
            observers[observer] = Observer(
                sizes: Dictionary(
                    files.map { ($0.key, $0.size) }, uniquingKeysWith: { first, _ in first }),
                report: progress)
        }
        defer { lock.withLock { observers[observer] = nil } }

        await adoptRunningTransfers()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for file in files {
                group.addTask { try await self.fetch(file, repo: repo) }
            }
            try await group.waitForAll()
        }
        return try cache.snapshotPath(repo: repo, kind: .model, commitHash: listing.commit)
    }

    /// Chooses the networks for a repository's transfers. Running ones move
    /// to the new policy and keep what they have received.
    func setNetwork(_ network: Network, for repository: String) {
        let moved: [Transfer] = lock.withLock {
            networks[repository] = network
            let affected = transfers.values.filter {
                $0.file.repository == repository && $0.network != network && $0.task != nil
            }
            for transfer in affected {
                transfers[transfer.file.key]?.task = nil
                transfers[transfer.file.key]?.network = network
            }
            return affected
        }
        for transfer in moved {
            transfer.task?.cancel { data in
                self.saveResumeData(data, for: transfer.file)
                self.lock.withLock { self.startIfNeeded(transfer.file.key) }
            }
        }
    }

    /// Keeps the process alive until everything the system finished in the
    /// background has been filed.
    func finishBackgroundEvents(identifier: String) async {
        await adoptRunningTransfers()
        await withCheckedContinuation { continuation in
            let isDone = lock.withLock {
                if deliveredEvents.contains(identifier), storing == 0 { return true }
                idleWaiters.append((identifier, continuation))
                return false
            }
            if isDone { continuation.resume() }
        }
    }

    // MARK: - Files

    private func fetch(_ file: RemoteFile, repo: Repo.ID) async throws {
        if try await linkCachedBlob(file, repo: repo) {
            finished(file)
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, any Error>) in
                let isCancelled = lock.withLock {
                    guard !Task.isCancelled else { return true }
                    let network = networks[file.repository] ?? .unmetered
                    transfers[file.key, default: Transfer(file: file, network: network)]
                        .waiters[id] = continuation
                    startIfNeeded(file.key)
                    return false
                }
                if isCancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            self.abandon(file, waiter: id)
        }
    }

    /// Another revision of the repository may already have brought the same
    /// content.
    private func linkCachedBlob(_ file: RemoteFile, repo: Repo.ID) async throws -> Bool {
        guard let blob = cache.cachedBlobPath(repo: repo, kind: .model, etag: file.etag) else {
            return false
        }
        let size = try? blob.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard size.map(Int64.init) == file.size else {
            try? FileManager.default.removeItem(at: blob)
            return false
        }
        let link = try cache.snapshotPath(repo: repo, kind: .model, commitHash: file.commit)
            .appendingPathComponent(file.path)
        if !FileManager.default.fileExists(atPath: link.path) {
            try await cache.storeFile(
                at: blob, repo: repo, kind: .model, revision: file.commit,
                filename: file.path, etag: file.etag)
        }
        return true
    }

    /// Call with the lock held.
    private func startIfNeeded(_ key: String) {
        guard let transfer = transfers[key], transfer.task == nil, transfer.staged == nil,
            let url = transfer.file.url
        else { return }
        let session = session(for: transfer.network)
        let task: URLSessionDownloadTask
        if let data = takeResumeData(for: transfer.file) {
            task = session.downloadTask(withResumeData: data)
        } else {
            task = session.downloadTask(with: url)
        }
        task.taskDescription = Self.encode(transfer.file)
        task.countOfBytesClientExpectsToReceive = transfer.file.size
        // Small files first: with them on disk the model shows up as started.
        task.priority =
            transfer.file.isLarge ? URLSessionTask.defaultPriority : URLSessionTask.highPriority
        transfers[key]?.task = task
        task.resume()
    }

    /// The last caller that leaves stops the transfer; what was received is
    /// kept for the next attempt.
    private func abandon(_ file: RemoteFile, waiter: UUID) {
        let (continuation, task) = lock.withLock {
            () -> (CheckedContinuation<Void, any Error>?, URLSessionDownloadTask?) in
            let continuation = transfers[file.key]?.waiters.removeValue(forKey: waiter)
            guard continuation != nil, let transfer = transfers[file.key],
                transfer.waiters.isEmpty, transfer.staged == nil
            else { return (continuation, nil) }
            transfers[file.key] = nil
            return (continuation, transfer.task)
        }
        task?.cancel { data in self.saveResumeData(data, for: file) }
        continuation?.resume(throwing: CancellationError())
    }

    private func finish(_ file: RemoteFile, _ result: Result<Void, any Error>) {
        if case .success = result { finished(file) }
        let waiters = lock.withLock {
            transfers.removeValue(forKey: file.key)?.waiters.values.map { $0 } ?? []
        }
        for waiter in waiters { waiter.resume(with: result) }
    }

    // MARK: - Progress

    private func finished(_ file: RemoteFile) {
        lock.withLock {
            for id in observers.keys where observers[id]?.sizes[file.key] != nil {
                observers[id]?.done.insert(file.key)
            }
        }
        reportProgress(of: file.key)
    }

    private func reportProgress(of key: String) {
        let reports = lock.withLock {
            observers.values.filter { $0.sizes[key] != nil }.map { observer in
                let total = observer.sizes.values.reduce(0, +)
                let received = observer.sizes.reduce(Int64(0)) { sum, entry in
                    sum
                        + (observer.done.contains(entry.key)
                            ? entry.value
                            : min(transfers[entry.key]?.received ?? 0, entry.value))
                }
                return (observer.report, received, max(total, 1))
            }
        }
        for (report, received, total) in reports { report(received, total) }
    }

    // MARK: - Session

    /// Call with the lock held.
    private func session(for network: Network) -> URLSession {
        if let session = sessions[network] { return session }
        let configuration: URLSessionConfiguration
        if let testConfiguration {
            configuration = testConfiguration
        } else {
            #if os(iOS)
                configuration = .background(withIdentifier: network.sessionIdentifier)
                configuration.sessionSendsLaunchEvents = true
                configuration.isDiscretionary = false
            #else
                configuration = .default
                configuration.urlCache = nil
                configuration.waitsForConnectivity = true
            #endif
        }
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForResource = 7 * 24 * 3600
        configuration.allowsExpensiveNetworkAccess = network == .any
        configuration.allowsConstrainedNetworkAccess = network == .any
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        sessions[network] = session
        return session
    }

    /// Picks up transfers that a previous process started.
    private func adoptRunningTransfers() async {
        let task = lock.withLock {
            if let adoption { return adoption }
            let sessions = Network.allCases.map { ($0, session(for: $0)) }
            let task = Task {
                for (network, session) in sessions {
                    for case let task as URLSessionDownloadTask in await session.allTasks {
                        guard task.state == .running || task.state == .suspended,
                            let file = Self.decode(task.taskDescription)
                        else { continue }
                        self.lock.withLock {
                            guard self.transfers[file.key] == nil else { return }
                            self.transfers[file.key] = Transfer(
                                file: file, task: task, network: network,
                                received: task.countOfBytesReceived)
                        }
                    }
                }
            }
            adoption = task
            return task
        }
        await task.value
    }

    private static func encode(_ file: RemoteFile) -> String? {
        (try? JSONEncoder().encode(file)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func decode(_ description: String?) -> RemoteFile? {
        description.flatMap { try? JSONDecoder().decode(RemoteFile.self, from: Data($0.utf8)) }
    }

    // MARK: - Files on disk

    private func repoDirectory(_ file: RemoteFile) -> URL? {
        Repo.ID(rawValue: file.repository).map { cache.repoDirectory(repo: $0, kind: .model) }
    }

    private func resumeURL(_ file: RemoteFile) -> URL? {
        repoDirectory(file)?.appendingPathComponent("resume/\(file.etag)")
    }

    private func saveResumeData(_ data: Data?, for file: RemoteFile) {
        guard let data, let url = resumeURL(file) else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            AppLog.downloads.error("Resume data was not saved: \(error, privacy: .public)")
        }
    }

    private func takeResumeData(for file: RemoteFile) -> Data? {
        guard let url = resumeURL(file), let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        return data
    }

    /// Checks the content hash and moves the file to its place in the cache.
    private func store(_ staged: URL, as file: RemoteFile) async throws {
        defer { try? FileManager.default.removeItem(at: staged) }
        guard let repo = Repo.ID(rawValue: file.repository) else {
            throw DownloaderError.invalidRepositoryID(file.repository)
        }
        guard try Self.matches(staged, file) else {
            throw Failure.damaged((file.path as NSString).lastPathComponent)
        }
        try await cache.storeFile(
            at: staged, repo: repo, kind: .model, revision: file.commit,
            filename: file.path, etag: file.etag)
        // Left by the downloader of earlier versions.
        if let partial = try? cache.incompleteBlobPath(repo: repo, kind: .model, etag: file.etag) {
            try? FileManager.default.removeItem(at: partial)
        }
    }

    static func matches(_ url: URL, _ file: RemoteFile) throws -> Bool {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1
        guard Int64(size) == file.size else { return false }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        func digest<H: HashFunction>(_ hash: H) throws -> String {
            var hash = hash
            while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }),
                !chunk.isEmpty
            {
                hash.update(data: chunk)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
        if file.isLarge { return try digest(SHA256()) == file.etag }
        var git = Insecure.SHA1()
        git.update(data: Data("blob \(file.size)\0".utf8))
        return try digest(git) == file.etag
    }

    // MARK: - Listings kept for offline use

    private func recordURL(_ repo: Repo.ID, revision: String) -> URL {
        cache.metadataDirectory(repo: repo, kind: .model)
            .appendingPathComponent(
                "files-\(revision.replacingOccurrences(of: "/", with: "_")).json")
    }

    /// The snapshot folder when the listing is known and every matching file
    /// is there. Files appear in the snapshot only after verification.
    private func recordedSnapshot(
        _ repo: Repo.ID, revision: String, matching patterns: [String]
    ) -> URL? {
        guard
            let data = try? Data(contentsOf: recordURL(repo, revision: revision)),
            let listing = try? JSONDecoder().decode(
                HubRepositoryIndex.Listing.self, from: data),
            case let files = listing.files(matching: patterns), !files.isEmpty,
            let directory = try? cache.snapshotPath(
                repo: repo, kind: .model, commitHash: listing.commit),
            files.allSatisfy({
                FileManager.default.fileExists(
                    atPath: directory.appendingPathComponent($0.path).path)
            })
        else { return nil }
        return directory
    }

    private func record(
        _ listing: HubRepositoryIndex.Listing, repo: Repo.ID, revision: String
    ) {
        let url = recordURL(repo, revision: revision)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(listing).write(to: url, options: .atomic)
        } catch {
            AppLog.downloads.error("File list was not saved: \(error, privacy: .public)")
        }
    }
}

// MARK: - URLSessionDownloadDelegate

nonisolated extension ModelDownloader: URLSessionDownloadDelegate {
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let file = Self.decode(downloadTask.taskDescription) else { return }
        lock.withLock {
            transfers[file.key]?.received = totalBytesWritten
            // Bytes are arriving: earlier failures no longer count.
            transfers[file.key]?.attempts = 0
        }
        reportProgress(of: file.key)
    }

    /// The temporary file is gone when this returns, so it only moves the
    /// file aside; hashing gigabytes happens later.
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let file = Self.decode(downloadTask.taskDescription) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            lock.withLock { transfers[file.key]?.status = status }
            return
        }
        guard let folder = repoDirectory(file)?.appendingPathComponent("staged") else { return }
        let staged = folder.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: location, to: staged)
        } catch {
            AppLog.downloads.error("Finished file was not kept: \(error, privacy: .public)")
            return
        }
        lock.withLock {
            // No transfer: the previous process asked for this file.
            let network = network(of: session)
            transfers[file.key, default: Transfer(file: file, network: network)].staged = staged
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
    ) {
        guard let file = Self.decode(task.taskDescription) else { return }
        let (staged, status) = lock.withLock { () -> (URL?, Int?) in
            defer { transfers[file.key]?.status = nil }
            return (transfers[file.key]?.staged, transfers[file.key]?.status)
        }
        if let staged {
            lock.withLock { storing += 1 }
            Task.detached(priority: .utility) {
                do {
                    try await self.store(staged, as: file)
                    self.finish(file, .success(()))
                } catch {
                    self.finish(file, .failure(error))
                }
                self.storeEnded()
            }
            return
        }

        let resumeData = (error as? URLError)?.downloadTaskResumeData
        let isCurrent = lock.withLock {
            guard transfers[file.key]?.task === task else { return false }
            transfers[file.key]?.task = nil
            transfers[file.key]?.attempts += 1
            return true
        }
        // Cancelled or moved to another session on purpose.
        guard isCurrent else { return }
        saveResumeData(resumeData, for: file)

        let attempts = lock.withLock { transfers[file.key]?.attempts ?? Self.maxAttempts }
        let failure: any Error =
            status.map { HubRepositoryIndex.Failure.status($0) } ?? error ?? URLError(.unknown)
        guard attempts < Self.maxAttempts, Self.isWorthRetrying(status: status, error: error) else {
            finish(file, .failure(failure))
            return
        }
        AppLog.downloads.notice(
            "Retrying \(file.path, privacy: .public): \(failure, privacy: .public)")
        Task {
            try? await Task.sleep(for: self.retryDelay * (1 << attempts))
            self.lock.withLock { self.startIfNeeded(file.key) }
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        if let identifier = session.configuration.identifier {
            lock.withLock { _ = deliveredEvents.insert(identifier) }
        }
        releaseIdleWaiters()
    }

    private func storeEnded() {
        lock.withLock { storing -= 1 }
        releaseIdleWaiters()
    }

    private func releaseIdleWaiters() {
        let ready = lock.withLock {
            () -> [(identifier: String, continuation: CheckedContinuation<Void, Never>)] in
            guard storing == 0 else { return [] }
            let ready = idleWaiters.filter { deliveredEvents.contains($0.identifier) }
            idleWaiters.removeAll { deliveredEvents.contains($0.identifier) }
            for waiter in ready { deliveredEvents.remove(waiter.identifier) }
            return ready
        }
        for waiter in ready { waiter.continuation.resume() }
    }

    /// Call with the lock held.
    private func network(of session: URLSession) -> Network {
        sessions.first { $0.value === session }?.key ?? .unmetered
    }

    /// An expired link or stale resume data answers with a status and works
    /// from the start; a missing or closed repository will not.
    private static func isWorthRetrying(status: Int?, error: (any Error)?) -> Bool {
        if let status { return ![401, 404].contains(status) }
        guard let error = error as? URLError else { return true }
        switch error.code {
        case .cancelled, .cannotCreateFile, .cannotWriteToFile, .cannotMoveFile, .dataNotAllowed,
            .badURL, .unsupportedURL:
            return false
        default:
            return true
        }
    }
}
