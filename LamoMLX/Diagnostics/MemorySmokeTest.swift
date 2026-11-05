#if DEBUG
    import Foundation
    import HuggingFace
    #if canImport(Darwin)
        import Darwin
    #endif

    /// `--memory-smoke-test`: checks the real SQLite/FTS pipeline without
    /// loading an LLM. If the embedding checkpoint is already in the Hugging
    /// Face cache, it also checks that the text encoder loads and produces
    /// normalized vectors; otherwise that part is skipped with a clear notice.
    enum MemorySmokeTest {
        private struct SmokeExit: Error {}

        static func downloadOnly() async {
            do {
                let reporter = ProgressReporter()
                let directory = try await MemoryEmbeddingService().download { progress in
                    reporter.report(progress)
                }
                print("MEMORY DOWNLOAD OK: \(directory.path)")
                exit(0)
            } catch {
                print("MEMORY DOWNLOAD FAILED: \(error)")
                exit(1)
            }
        }

        static func run() async {
            var failures: [String] = []
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "LamoMLXMemorySmoke-\(UUID().uuidString)", isDirectory: true)

            do {
                let store = try MemoryStore(directory: directory)
                let conversationID = UUID()
                let facts: [(MemoryKind, String)] = [
                    (.semantic, "Пользователь предпочитает краткие ответы"),
                    (.semantic, "Пользователь работает над проектом LAM"),
                    (.semantic, "Пользователь любит зелёный чай"),
                    (.episodic, "Обсуждали переход проекта на локальный инференс MLX"),
                    (.episodic, "Выбрали MLX для inference на устройстве"),
                ]
                for (kind, text) in facts {
                    let item = MemoryItem(
                        kind: kind, text: text, conversationID: conversationID)
                    try await store.insert(
                        item,
                        sources: [
                            MemorySource(
                                memoryID: item.id,
                                conversationID: conversationID,
                                quote: text)
                        ])
                }

                let hits = try await store.searchFTS("инференс")
                guard !hits.isEmpty else {
                    print("MEMORY SMOKE FAILED: FTS did not find the inference memory")
                    throw SmokeExit()
                }

                let chunk = ConversationChunk(
                    conversationID: conversationID,
                    messageIDs: ["smoke-user", "smoke-assistant"],
                    text: """
                        Пользователь: Обсуждали локальный инференс
                        Ассистент: Выбрали MLX
                        """)
                guard try await store.insertChunk(chunk) else {
                    print("MEMORY SMOKE FAILED: chunk was not inserted")
                    throw SmokeExit()
                }
                guard try await store.searchChunksFTS("инференс").count == 1 else {
                    print("MEMORY SMOKE FAILED: chunk FTS did not find the turn")
                    throw SmokeExit()
                }
                let historyBlock = ConversationContextBuilder.build(
                    ConversationRanker().rank(
                        query: "инференс",
                        chunks: try await store.chunks(excluding: UUID()),
                        vectors: [:],
                        queryVector: nil,
                        keywordScores: Dictionary(
                            uniqueKeysWithValues: try await store.searchChunksFTS(
                                "инференс"
                            ).map { ($0.chunk.id, $0.rawBM25) }),
                        mode: .keywordOnly),
                    budgetTokens: 300)
                guard historyBlock?.contains("MLX") == true else {
                    print("MEMORY SMOKE FAILED: history context was empty")
                    throw SmokeExit()
                }

                let active = try await store.activeMemories()
                let keywordScores = Dictionary(
                    uniqueKeysWithValues: hits.map { ($0.memory.id, $0.rawBM25) })
                let ranked = MemoryRanker().rank(
                    query: "инференс",
                    memories: active,
                    vectors: [:],
                    queryVector: nil,
                    keywordScores: keywordScores,
                    mode: .keywordOnly)
                guard let block = MemoryContextBuilder.build(ranked, budgetTokens: 500)
                else {
                    print("MEMORY SMOKE FAILED: context block was empty")
                    throw SmokeExit()
                }
                if !block.contains("MLX") {
                    failures.append("context block lost the relevant fact")
                }

                print(
                    "MEMORY SMOKE CACHE: \(HubCache.default.cacheDirectory.path)")
                if MemoryEmbeddingService.isDownloaded() {
                    print("MEMORY SMOKE: embedding checkpoint found, checking encoder")
                    do {
                        let service = MemoryEmbeddingService()
                        try await service.loadIfNeeded()
                        let vectors = try await service.embed(
                            ["Пользователь любит чай", "Пользователь обожает чай"],
                            as: .document)
                        await service.unload()
                        guard vectors.count == 2,
                            vectors[0].count == MemoryEmbeddingModel.fullDimension
                        else {
                            print("MEMORY SMOKE FAILED: embedding dimension mismatch")
                            throw SmokeExit()
                        }
                        let similarity = MemoryVectorCodec.cosine(
                            vectors[0], vectors[1])
                        print(
                            String(
                                format: "MEMORY SMOKE: cosine %.3f", similarity))
                        if similarity <= 0.5 {
                            failures.append("related sentences are not similar")
                        }
                    } catch {
                        failures.append("embedding encoder failed: \(error)")
                    }
                } else {
                    print(
                        "MEMORY SMOKE: embedding checkpoint is not cached; "
                            + "primary semantic channel skipped (FTS/NL path verified)"
                    )
                }

                // The queue must survive a crash and deduplicate a replay.
                let job = MemoryJob(kind: .extraction, payload: #"{"smoke":true}"#)
                _ = try await store.enqueue(job)
                guard try await store.nextJob() != nil else {
                    print("MEMORY SMOKE FAILED: job queue did not return the pending job")
                    throw SmokeExit()
                }
                try await store.resetRunningJobs()
                try await store.finishJob(job.id)
                if try await store.pendingJobCount() != 0 {
                    failures.append("job queue did not finish the job")
                }
            } catch is SmokeExit {
                try? FileManager.default.removeItem(at: directory)
                exit(1)
            } catch {
                failures.append("storage threw: \(error)")
            }

            report(failures, directory: directory)
        }

        /// Called from the downloader's background progress handler.
        private nonisolated final class ProgressReporter: @unchecked Sendable {
            private let lock = NSLock()
            private var lastBucket = -1

            func report(_ progress: Double) {
                let bucket = Int(progress * 10)
                lock.lock()
                let isNew = bucket != lastBucket
                lastBucket = bucket
                lock.unlock()
                guard isNew else { return }
                print("MEMORY DOWNLOAD: \(bucket * 10)%")
            }
        }

        private static func report(_ failures: [String], directory: URL) -> Never {
            try? FileManager.default.removeItem(at: directory)
            if failures.isEmpty {
                print("MEMORY SMOKE OK")
                exit(0)
            }
            for failure in failures {
                print("MEMORY SMOKE FAILED: \(failure)")
            }
            exit(1)
        }
    }
#endif
