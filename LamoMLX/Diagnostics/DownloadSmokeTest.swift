#if DEBUG
    import Foundation

    /// Downloads a small model over the real network, breaks off part way and
    /// continues. Run with `--download-smoke-test`; exits by itself.
    enum DownloadSmokeTest {
        static func run() async {
            let repository = RerankerService.repositoryID
            let revision = RerankerService.revision
            let patterns = RerankerService.downloadPatterns
            guard !RerankerService.isDownloaded() else {
                print("SKIP \(repository) is already in the cache")
                exit(2)
            }

            let log = Log()
            let first = Task {
                try await ModelDownloader.shared.snapshot(
                    of: repository, revision: revision, matching: patterns
                ) { log.add($0, $1) }
            }
            while log.fraction < 0.4, !log.isFinished { try? await Task.sleep(for: .milliseconds(20)) }
            first.cancel()
            _ = await first.result
            let kept = log.fraction
            // The session hands over its resume data after the cancel returns.
            try? await Task.sleep(for: .seconds(1))

            log.restart()
            let started = Date.now
            do {
                let directory = try await ModelDownloader.shared.snapshot(
                    of: repository, revision: revision, matching: patterns
                ) { log.add($0, $1) }
                let resumed = log.firstLarge
                print(
                    String(
                        format: "stopped at %.0f%%, continued from %.0f%%, finished in %.1f s",
                        kept * 100, resumed * 100, Date.now.timeIntervalSince(started)))
                print("PASS complete:", RerankerService.isDownloaded(), directory.lastPathComponent)
                print(resumed >= kept * 0.8 ? "PASS resumed" : "FAIL started over")
                exit(resumed >= kept * 0.8 && RerankerService.isDownloaded() ? 0 : 1)
            } catch {
                print("FAIL \(error)")
                exit(1)
            }
        }

        nonisolated private final class Log: @unchecked Sendable {
            private let lock = NSLock()
            private var received: Int64 = 0
            private var total: Int64 = 1
            private var first: Double?

            var fraction: Double { lock.withLock { Double(received) / Double(total) } }
            var isFinished: Bool { lock.withLock { received >= total && total > 1 } }
            /// The first report that includes the weights.
            var firstLarge: Double { lock.withLock { first ?? 0 } }

            func add(_ received: Int64, _ total: Int64) {
                lock.withLock {
                    self.received = received
                    self.total = total
                    let fraction = Double(received) / Double(total)
                    if first == nil, fraction > 0.1 { first = fraction }
                }
            }

            func restart() { lock.withLock { received = 0; first = nil } }
        }
    }
#endif
