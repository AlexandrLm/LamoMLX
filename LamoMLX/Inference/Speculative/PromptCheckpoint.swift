import MLX
import MLXLMCommon

/// The cache as it was where the model's turn began in the latest prompt.
///
/// The next prompt leaves out the reasoning of that turn, so it parts from the
/// cached tokens there, and convolution and recurrent states cannot be cut
/// back that far. Without a drafter `ChatSession` returns to checkpoints of
/// its own. With one it takes none and starts over with an empty cache, which
/// means reading the whole chat again before every answer.
///
/// One instance belongs to one session, which prepares and runs its prompts
/// strictly in turn. Every change of settings or history makes a new one.
nonisolated final class PromptCheckpoint: @unchecked Sendable {
    struct Contents {
        let tokens: [Int32]
        fileprivate let caches: [any KVCache]
        /// Hidden states of all `tokens`, for a drafter that asks for them.
        let hidden: MLXArray?
        let state: LMOutput.State?
    }

    /// `<|im_start|>`, which opens every turn in the templates of LFM3 and Qwen.
    private let turnStart: Int32?
    private var contents: Contents?
    /// Tokens of the prompt being answered that were not read again.
    private(set) var restoredTokenCount = 0

    /// A shorter prompt is read again faster than a checkpoint pays off.
    private static let minimumTokenCount = 128

    init(turnStart: Int?) {
        self.turnStart = turnStart.map(Int32.init)
    }

    func forget() { contents = nil }

    /// Call before every prompt that is not looked up here.
    func reset() { restoredTokenCount = 0 }

    /// Brings an empty `cache` to the checkpoint when `prompt` continues it.
    func restore(for prompt: [Int32], into cache: [any KVCache]) -> Contents? {
        restoredTokenCount = 0
        guard let contents, contents.tokens.count < prompt.count,
            prompt.starts(with: contents.tokens), contents.caches.count == cache.count,
            zip(contents.caches, cache).allSatisfy({ type(of: $0) == type(of: $1) })
        else { return nil }
        for (saved, cache) in zip(contents.caches, cache) { Self.restore(saved, into: cache) }
        restoredTokenCount = contents.tokens.count
        return contents
    }

    /// Where the model's turn begins in `prompt`, if it is worth a checkpoint.
    func position(in prompt: [Int32], after start: Int) -> Int? {
        guard let turnStart, let position = prompt.lastIndex(of: turnStart),
            position > start, position >= Self.minimumTokenCount
        else { return nil }
        return position
    }

    /// Remembers `cache`, which has read exactly `tokens`.
    func save(
        _ tokens: ArraySlice<Int32>, cache: [any KVCache], hidden: MLXArray? = nil,
        state: LMOutput.State? = nil
    ) {
        guard cache.allSatisfy(Self.isSupported) else { return }
        let copies = cache.map { $0.copy() }
        eval(copies.flatMap { $0.innerState() } + [hidden].compactMap { $0 })
        contents = Contents(
            tokens: Array(tokens), caches: copies, hidden: hidden, state: state)
    }

    // MARK: - Caches

    private static func isSupported(_ cache: any KVCache) -> Bool {
        switch cache {
        case let list as CacheList: isSupported(list[0])
        case is ArraysCache, is RotatingKVCache: true
        default: type(of: cache) == KVCacheSimple.self
        }
    }

    /// Fills `cache` in place, since the session already holds it. The arrays
    /// get new handles: a cache writes into its own ones.
    private static func restore(_ saved: any KVCache, into cache: any KVCache) {
        func arrays() -> [MLXArray] { saved.state.map { $0[.ellipsis] } }
        switch (saved, cache) {
        case (let saved as CacheList, let cache as CacheList):
            // `LFM3DraftTarget` keeps one convolution state in each list.
            restore(saved[0], into: cache[0])
        case (_, let cache as ArraysCache):
            cache.state = arrays()
            cache.offset = saved.offset
        case (_, let cache as RotatingKVCache):
            cache.state = arrays()
            cache.metaState = saved.metaState
        case (_, let cache as KVCacheSimple):
            cache.state = arrays()
        default:
            preconditionFailure("checked in save(_:cache:hidden:state:)")
        }
    }
}
