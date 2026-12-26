import Foundation

/// One fixed performance point: prefill length, decode length and KV-cache
/// quantization. Pure data; no MLX types.
nonisolated struct PerfScenario: Codable, Hashable, Sendable {
    let name: String
    let prefillTokens: Int
    let decodeTokens: Int
    let kvBits: Int?
    let kvGroupSize: Int
    let quantizedKVStart: Int
    let warmups: Int
    let reps: Int
}

/// JSON config for `--perf-bench <config.json>`. Every field is optional so a
/// short config can override only what it needs.
nonisolated struct PerfRunConfig: Codable, Equatable, Sendable {
    var variants: [String]?
    var prefillTokens: [Int]?
    var decodeTokens: Int?
    var warmups: Int?
    var reps: Int?
    var seed: UInt64?
    var longRunSeconds: Int?
    var longRunSampleSeconds: Int?
    var cooldownSeconds: Int?
    var kvBits: Int?
    var kvGroupSize: Int?
    var quantizedKVStart: Int?
    var outputDir: String?

    init() {}

    /// Config files use snake_case like the JSONL export; camelCase is also
    /// accepted so Swift-style inline configs keep working.
    private struct ConfigKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: ConfigKey.self)
        func value<T: Decodable>(_ type: T.Type, _ snake: String, _ camel: String) throws -> T? {
            if let found = try container.decodeIfPresent(
                type, forKey: ConfigKey(stringValue: snake))
            {
                return found
            }
            return try container.decodeIfPresent(
                type, forKey: ConfigKey(stringValue: camel))
        }
        variants = try value([String].self, "variants", "variants")
        prefillTokens = try value([Int].self, "prefill_tokens", "prefillTokens")
        decodeTokens = try value(Int.self, "decode_tokens", "decodeTokens")
        warmups = try value(Int.self, "warmups", "warmups")
        reps = try value(Int.self, "reps", "reps")
        seed = try value(UInt64.self, "seed", "seed")
        longRunSeconds = try value(Int.self, "long_run_seconds", "longRunSeconds")
        longRunSampleSeconds = try value(
            Int.self, "long_run_sample_seconds", "longRunSampleSeconds")
        cooldownSeconds = try value(Int.self, "cooldown_seconds", "cooldownSeconds")
        kvBits = try value(Int.self, "kv_bits", "kvBits")
        kvGroupSize = try value(Int.self, "kv_group_size", "kvGroupSize")
        quantizedKVStart = try value(
            Int.self, "quantized_kv_start", "quantizedKVStart")
        outputDir = try value(String.self, "output_dir", "outputDir")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: ConfigKey.self)
        try container.encodeIfPresent(
            variants, forKey: ConfigKey(stringValue: "variants"))
        try container.encodeIfPresent(
            prefillTokens, forKey: ConfigKey(stringValue: "prefill_tokens"))
        try container.encodeIfPresent(
            decodeTokens, forKey: ConfigKey(stringValue: "decode_tokens"))
        try container.encodeIfPresent(
            warmups, forKey: ConfigKey(stringValue: "warmups"))
        try container.encodeIfPresent(
            reps, forKey: ConfigKey(stringValue: "reps"))
        try container.encodeIfPresent(
            seed, forKey: ConfigKey(stringValue: "seed"))
        try container.encodeIfPresent(
            longRunSeconds, forKey: ConfigKey(stringValue: "long_run_seconds"))
        try container.encodeIfPresent(
            longRunSampleSeconds,
            forKey: ConfigKey(stringValue: "long_run_sample_seconds"))
        try container.encodeIfPresent(
            cooldownSeconds, forKey: ConfigKey(stringValue: "cooldown_seconds"))
        try container.encodeIfPresent(
            kvBits, forKey: ConfigKey(stringValue: "kv_bits"))
        try container.encodeIfPresent(
            kvGroupSize, forKey: ConfigKey(stringValue: "kv_group_size"))
        try container.encodeIfPresent(
            quantizedKVStart, forKey: ConfigKey(stringValue: "quantized_kv_start"))
        try container.encodeIfPresent(
            outputDir, forKey: ConfigKey(stringValue: "output_dir"))
    }

    var resolvedPrefillTokens: [Int] {
        prefillTokens ?? PerfProtocol.defaultPrefillLengths
    }

    var resolvedDecodeTokens: Int {
        max(1, decodeTokens ?? PerfProtocol.defaultDecodeTokens)
    }

    var resolvedWarmups: Int {
        max(0, warmups ?? PerfProtocol.defaultWarmups)
    }

    var resolvedReps: Int {
        max(1, reps ?? PerfProtocol.defaultReps)
    }

    var resolvedSeed: UInt64 {
        seed ?? PerfProtocol.defaultSeed
    }

    var resolvedLongRunSeconds: Int {
        max(0, longRunSeconds ?? PerfProtocol.defaultLongRunSeconds)
    }

    var resolvedLongRunSampleSeconds: Int {
        max(1, longRunSampleSeconds ?? PerfProtocol.defaultLongRunSampleSeconds)
    }

    var resolvedCooldownSeconds: Int {
        max(0, cooldownSeconds ?? PerfProtocol.defaultCooldownSeconds)
    }

    var resolvedKVGroupSize: Int {
        max(1, kvGroupSize ?? 64)
    }

    var resolvedQuantizedKVStart: Int {
        max(0, quantizedKVStart ?? 0)
    }
}

/// A token source for the decode loop. `TokenIterator` conforms in
/// `InferenceEngine+Perf.swift`; tests use a fake source.
nonisolated protocol PerfTokenSource {
    mutating func next() -> Int?
}

/// Fixed protocol constants and deterministic helpers.
nonisolated enum PerfProtocol {
    // 1.1.0: TTFT ends at the first token; decode excludes it.
    // 1.2.0: long-run samples skip prompt reprocessing; fixed cooldown pause;
    // parity uses the full stop-token list from generation_config.json.
    // 1.3.0: no energy: the counter it came from does not see the GPU.
    static let version = "1.3.0"
    static let defaultPrefillLengths = [128, 1024, 4096, 8192]
    static let defaultDecodeTokens = 256
    static let defaultWarmups = 1
    static let defaultReps = 10
    static let defaultSeed: UInt64 = 2027
    static let defaultLongRunSeconds = 600
    static let defaultLongRunSampleSeconds = 5
    static let defaultCooldownSeconds = 5
    /// Long-run iterator budget: a larger budget avoids frequent prompt
    /// reprocessing, and the remaining restarts are excluded in the engine.
    static let longRunDecodeTokens = 4096

    /// Neutral prose used to build a prompt of an exact token length. It is
    /// not an instruction and never goes through `PromptComposition`.
    static let neutralFiller = """
        The river runs through the valley from the northern hills to the sea. \
        In the morning the water is calm and reflects the sky above the fields. \
        Farmers work beside the banks and children walk along the old stone path. \
        A small bridge connects the two villages near the center of the valley. \
        Every season changes the color of the trees and the sound of the wind. \
        In winter the snow covers the roofs and the roads become quiet and white. \
        In summer the market opens early and people bring fruit, bread and flowers. \
        The library stands near the square and keeps books from many years ago. \
        A clock on the tower marks the hours for everyone who passes by. \
        At night the lamps along the street cast a warm light on the pavement. \
        Trains arrive at the station on the east side of the town every hour. \
        The station has a long roof, a small cafe and a board with daily times. \
        Travelers wait on wooden benches and read newspapers or talk quietly. \
        Beyond the station the road climbs toward the forest and the high pass. \
        The forest is old and dense, with tall pines and a soft floor of needles. \
        Birds sing in the branches and small animals move through the bushes. \
        A narrow trail leads to a lake where the water is clear and cold. \
        Fishermen sit on the shore in the early hours before the sun rises. \
        The lake is deep in the middle and shallow near the reeds and stones. \
        Clouds move slowly over the mountains and change the light on the water. \
        The mountains rise above the forest and stay white for most of the year. \
        Hikers follow marked routes and carry maps, water and warm clothing. \
        From the highest ridge a person can see the valley, the river and the sea. \
        The weather changes quickly on the ridge, so groups return before evening. \
        Back in the town, the bakery closes after lunch and the streets grow calm. \
        The post office handles letters and parcels for the surrounding villages. \
        A doctor and a nurse work at the clinic near the southern road. \
        The school has a garden where students grow vegetables and herbs. \
        On weekends the sports field hosts games and the stands are full of people. \
        Music plays from open windows during the long evenings of summer. \
        The year passes with festivals, harvests, rain and the first frost. \
        People remember the old stories and tell them to the next generation. \
        The valley keeps its rhythm through work, rest and the changing seasons.
        """

    /// Build the fixed scenarios for one run.
    static func scenarios(
        prefillLengths: [Int] = defaultPrefillLengths,
        decodeTokens: Int = defaultDecodeTokens,
        kvBits: Int? = nil,
        kvGroupSize: Int = 64,
        quantizedKVStart: Int = 0,
        warmups: Int = defaultWarmups,
        reps: Int = defaultReps
    ) -> [PerfScenario] {
        prefillLengths.filter { $0 > 0 }.map { length in
            let kvSuffix = kvBits.map { "_kv\($0)" } ?? ""
            return PerfScenario(
                name: "prefill_\(length)_decode_\(decodeTokens)\(kvSuffix)",
                prefillTokens: length,
                decodeTokens: decodeTokens,
                kvBits: kvBits,
                kvGroupSize: kvGroupSize,
                quantizedKVStart: quantizedKVStart,
                warmups: warmups,
                reps: reps
            )
        }
    }

    /// Repeat or cut `tokens` to exactly `length` tokens.
    static func sliceTokens(_ tokens: [Int], to length: Int) -> [Int] {
        guard length > 0, !tokens.isEmpty else { return [] }
        return (0..<length).map { tokens[$0 % tokens.count] }
    }

    /// Deterministic Fisher-Yates shuffle with SplitMix64.
    static func shuffled<T>(_ items: [T], seed: UInt64) -> [T] {
        var result = items
        var rng = SplitMix64(state: seed)
        guard result.count > 1 else { return result }
        for index in stride(from: result.count - 1, through: 1, by: -1) {
            let pick = Int(rng.next() % UInt64(index + 1))
            result.swapAt(index, pick)
        }
        return result
    }

    /// Decode exactly `limit` tokens, or fewer if the source ends early.
    static func decodeCount<S: PerfTokenSource>(
        source: inout S, limit: Int
    ) -> Int {
        var count = 0
        for _ in 0..<max(0, limit) {
            guard source.next() != nil else { break }
            count += 1
        }
        return count
    }

    /// Runs one fixed-length generation and marks the boundary between the
    /// prompt and decode at the first generated token.
    ///
    /// `TokenIterator.init` only schedules the prompt with `asyncEval`, so a
    /// mark taken right after it lands before the GPU has finished the
    /// prompt. The first `next()` waits for the token the prompt produced, so
    /// TTFT ends there. That token belongs to the prompt pass and is not
    /// counted as decode; exactly `decodeTokens` more `next()` calls form the
    /// decode window. The source must allow `decodeTokens + 1` tokens.
    static func splitAtFirstToken<S: PerfTokenSource, Mark>(
        source: inout S,
        decodeTokens: Int,
        mark: () -> Mark
    ) -> PerfDecodeMarks<Mark>? {
        guard source.next() != nil else { return nil }
        let firstToken = mark()
        let decoded = decodeCount(source: &source, limit: decodeTokens)
        return PerfDecodeMarks(firstToken: firstToken, end: mark(), decodedTokens: decoded)
    }

    /// Seconds from a `ContinuousClock` duration.
    static func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds)
            + Double(components.attoseconds) / 1_000_000_000_000_000_000
    }
}

/// Marks taken by `PerfProtocol.splitAtFirstToken`: at the first generated
/// token (end of TTFT) and after the decode window.
nonisolated struct PerfDecodeMarks<Mark> {
    let firstToken: Mark
    let end: Mark
    /// Tokens in the decode window, without the first token.
    let decodedTokens: Int
}

/// Build settings recorded in the manifest and checked before performance runs.
nonisolated enum PerfBuildInfo {
    /// Debug builds run at `-Onone` and decode about six times slower.
    static func isDebug() -> Bool {
        _isDebugAssertConfiguration()
    }

    static func configuration() -> String {
        isDebug() ? "Debug" : "Release"
    }

    static func optimizationLevel() -> String {
        if isDebugAssertConfiguration() { return "-Onone" }
        if isFastAssertConfiguration() { return "-Ounchecked" }
        return "-O"
    }

    // The compiler folds the assertion-configuration builtins into constants,
    // which makes the other branches trigger "will never be executed" warnings.
    // Wrapping them in non-inlined helpers keeps the checks runtime-visible.
    @inline(never)
    private static func isDebugAssertConfiguration() -> Bool {
        _isDebugAssertConfiguration()
    }

    @inline(never)
    private static func isFastAssertConfiguration() -> Bool {
        _isFastAssertConfiguration()
    }
}

/// Stop tokens shared by the parity check and the Python runner.
nonisolated enum PerfStopTokens {
    static let imEndToken = "<|im_end|>"

    /// Reads `eos_token_id` (int or list) from `generation_config.json`.
    static func parseGenerationConfig(_ data: Data) -> Set<Int> {
        guard
            let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
            let raw = object["eos_token_id"]
        else { return [] }
        if let single = raw as? Int { return [single] }
        if let list = raw as? [Any] {
            var ids: Set<Int> = []
            for value in list {
                if let id = value as? Int {
                    ids.insert(id)
                } else if let number = value as? NSNumber {
                    ids.insert(number.intValue)
                }
            }
            return ids
        }
        if let number = raw as? NSNumber { return [number.intValue] }
        return []
    }

    /// Combines the generation config list with tokenizer stop tokens.
    static func resolve(
        generationConfig: Data?,
        tokenizerEosId: Int?,
        imEndId: Int?
    ) -> Set<Int> {
        var ids = generationConfig.map(parseGenerationConfig) ?? []
        if let tokenizerEosId { ids.insert(tokenizerEosId) }
        if let imEndId, imEndId >= 0 { ids.insert(imEndId) }
        return ids
    }
}

/// Small deterministic generator so scenario order is reproducible.
nonisolated struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
