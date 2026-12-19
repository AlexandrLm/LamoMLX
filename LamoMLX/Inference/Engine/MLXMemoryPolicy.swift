import MLX

/// Process-wide limits for MLX's reusable buffer cache.
///
/// By default the cache may grow to the whole GPU memory limit. Every model
/// in the app (the chat model, EmbeddingGemma, the reranker, the OCR model)
/// allocates through the same pool, and batches of different shapes never
/// reuse each other's buffers: indexing a 300-page scan with EmbeddingGemma
/// left ~16 GB of freed buffers cached on a 24 GB Mac, and the app was
/// killed. The cap keeps reuse for steady decoding and returns the rest.
nonisolated enum MLXMemoryPolicy {
    static let cacheLimitBytes: Int = {
        #if os(iOS)
            20 * 1024 * 1024
        #else
            1024 * 1024 * 1024
        #endif
    }()

    /// Idempotent; call before any model loads.
    static func apply() {
        Memory.cacheLimit = cacheLimitBytes
    }
}
