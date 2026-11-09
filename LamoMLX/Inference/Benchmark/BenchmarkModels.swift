import Foundation
#if canImport(Darwin)
    import Darwin
#endif

nonisolated enum BenchmarkCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case math = "Математика"
    case reasoning = "Логика"
    case language = "Русский язык"
    case code = "Код"
    case extraction = "Извлечение"
    case knowledge = "Знания"
    case translation = "Перевод"
    case instruction = "Инструкции"

    var title: String {
        switch self {
        case .math: String(localized: "Математика")
        case .reasoning: String(localized: "Логика")
        case .language: String(localized: "Русский язык")
        case .code: String(localized: "Код")
        case .extraction: String(localized: "Извлечение")
        case .knowledge: String(localized: "Знания")
        case .translation: String(localized: "Перевод")
        case .instruction: String(localized: "Инструкции")
        }
    }
}

/// How an answer is verified. Checks are stricter than "contains a digit
/// somewhere" where that could hide a wrong final answer.
nonisolated enum BenchmarkCheck: Equatable, Sendable {
    /// Any number in the answer matches. Used when reasoning is allowed.
    case number(Int)
    /// The last number is the conclusion. Rejects a correct intermediate value.
    case finalNumber(Int)
    case contains(String)
    /// Normalized answer equals an option, or its first word does.
    case oneOf([String])
    case allWords([String])
    /// Every keyword must be present and the answer must stay within a budget,
    /// which also checks whether the model obeyed a "short answer" instruction.
    case boundedWords([String], maxWords: Int)
    /// The whole normalized answer must equal the expected value.
    case exact(String)
    case wordCount(Int)
    case json([String: String])
    /// The whole answer must be a JSON object, without prose around it.
    case jsonStrict([String: String])

    var expectedDescription: String {
        switch self {
        case .number(let value):
            return String(localized: "число \(value)")
        case .finalNumber(let value):
            return String(localized: "итоговое число \(value)")
        case .contains(let value):
            return String(localized: "«\(value)»")
        case .oneOf(let options):
            return String(localized: "один из вариантов: \(options.joined(separator: ", "))")
        case .allWords(let words):
            return String(localized: "все слова: \(words.joined(separator: ", "))")
        case .boundedWords(let words, let limit):
            return String(localized: "все слова: \(words.joined(separator: ", ")) · не больше \(limit) слов")
        case .exact(let value):
            return String(localized: "точно «\(value)»")
        case .wordCount(let count):
            return String(localized: "ровно \(count) слов")
        case .json(let fields):
            return "JSON · " + Self.jsonDescription(fields)
        case .jsonStrict(let fields):
            return "JSON без текста · " + Self.jsonDescription(fields)
        }
    }

    private static func jsonDescription(_ fields: [String: String]) -> String {
        fields.keys.sorted().map { "\($0): \(fields[$0] ?? "")" }.joined(separator: ", ")
    }
}

nonisolated struct BenchmarkCase: Identifiable, Sendable {
    let id: String
    let title: String
    let category: BenchmarkCategory
    let prompt: String
    let check: BenchmarkCheck

    var displayTitle: String { title }
}

/// Device fingerprint stored with every measurement. Results are only compared
/// when the machine, memory size and OS match, so Mac numbers never overwrite
/// iPhone numbers (and an OS upgrade can be spotted).
nonisolated struct BenchmarkDevice: Codable, Equatable, Hashable, Sendable {
    let machine: String
    let chip: String?
    let os: String
    let physicalMemoryBytes: Int

    var identifier: String {
        "\(machine)|\(physicalMemoryBytes)|\(os)"
    }

    var displayName: String {
        var parts: [String] = []
        if let chip, !chip.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(chip)
        }
        parts.append(machine)
        parts.append(os)
        return parts.joined(separator: " · ")
    }

    nonisolated static func current() -> BenchmarkDevice {
        BenchmarkDevice(
            machine: machineIdentifier(),
            chip: chipName(),
            os: operatingSystemName(),
            physicalMemoryBytes: Int(ProcessInfo.processInfo.physicalMemory))
    }

    private nonisolated static func machineIdentifier() -> String {
        #if canImport(Darwin)
            var info = utsname()
            guard uname(&info) == 0 else { return "unknown" }
            return withUnsafePointer(to: &info.machine) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: 1) { value in
                    String(cString: value)
                }
            }
        #else
            return "unknown"
        #endif
    }

    private nonisolated static func chipName() -> String? {
        #if os(macOS) && canImport(Darwin)
            var size = 0
            guard
                sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0,
                size > 0
            else { return nil }
            var buffer = [CChar](repeating: 0, count: size)
            guard
                sysctlbyname(
                    "machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0
            else { return nil }
            let value = String(
                decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                as: UTF8.self)
            return value.isEmpty ? nil : value
        #else
            return nil
        #endif
    }

    private nonisolated static func operatingSystemName() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
            let name = "iOS"
        #elseif os(macOS)
            let name = "macOS"
        #elseif os(visionOS)
            let name = "visionOS"
        #else
            let name = "OS"
        #endif
        return "\(name) \(version.majorVersion).\(version.minorVersion)"
    }
}

/// One timed generation. `timeToFirstToken` covers prefill; decode throughput
/// excludes it, so a long prompt does not look like a slow token decoder.
nonisolated struct BenchmarkSample: Codable, Equatable, Sendable {
    var timeToFirstToken: Double = 0
    var decodeTokensPerSecond: Double = 0
    var generatedTokens: Int = 0
}

nonisolated struct BenchmarkCategoryScore: Codable, Equatable, Identifiable, Sendable {
    let category: BenchmarkCategory
    let passed: Int
    let total: Int

    var id: String { category.rawValue }

    var ratio: Double {
        total > 0 ? Double(passed) / Double(total) : 0
    }
}

/// Aggregated performance of one checkpoint on one device. Quality lives in
/// `BenchmarkResult.caseResults`; these numbers describe how it runs.
nonisolated struct BenchmarkStats: Codable, Equatable, Sendable {
    var loadSeconds: Double = 0
    var warmupSeconds: Double = 0
    var timeToFirstTokenMedian: Double = 0
    var timeToFirstTokenP90: Double = 0
    var decodeTokensPerSecondMedian: Double = 0
    var decodeTokensPerSecondP90: Double = 0
    var decodeTokensPerSecondMin: Double = 0
    var decodeTokensPerSecondMax: Double = 0
    /// Stddev / mean over the short-context samples. Above ~0.1 the phone is
    /// thermally throttling or the run is noisy, so the median alone misleads.
    var decodeVariability: Double = 0
    var longContextTimeToFirstToken: Double = 0
    var longContextDecodeTokensPerSecond: Double = 0
    var longContextCharacters: Int = 0
    var peakMemoryBytes: Int = 0
    var energyJoules: Double? = nil
    var speedSamples: [BenchmarkSample] = []
    var categoryScores: [BenchmarkCategoryScore] = []

    init(
        loadSeconds: Double = 0,
        warmupSeconds: Double = 0,
        timeToFirstTokenMedian: Double = 0,
        timeToFirstTokenP90: Double = 0,
        decodeTokensPerSecondMedian: Double = 0,
        decodeTokensPerSecondP90: Double = 0,
        decodeTokensPerSecondMin: Double = 0,
        decodeTokensPerSecondMax: Double = 0,
        decodeVariability: Double = 0,
        longContextTimeToFirstToken: Double = 0,
        longContextDecodeTokensPerSecond: Double = 0,
        longContextCharacters: Int = 0,
        peakMemoryBytes: Int = 0,
        energyJoules: Double? = nil,
        speedSamples: [BenchmarkSample] = [],
        categoryScores: [BenchmarkCategoryScore] = []
    ) {
        self.loadSeconds = loadSeconds
        self.warmupSeconds = warmupSeconds
        self.timeToFirstTokenMedian = timeToFirstTokenMedian
        self.timeToFirstTokenP90 = timeToFirstTokenP90
        self.decodeTokensPerSecondMedian = decodeTokensPerSecondMedian
        self.decodeTokensPerSecondP90 = decodeTokensPerSecondP90
        self.decodeTokensPerSecondMin = decodeTokensPerSecondMin
        self.decodeTokensPerSecondMax = decodeTokensPerSecondMax
        self.decodeVariability = decodeVariability
        self.longContextTimeToFirstToken = longContextTimeToFirstToken
        self.longContextDecodeTokensPerSecond = longContextDecodeTokensPerSecond
        self.longContextCharacters = longContextCharacters
        self.peakMemoryBytes = peakMemoryBytes
        self.energyJoules = energyJoules
        self.speedSamples = speedSamples
        self.categoryScores = categoryScores
    }
}

nonisolated struct BenchmarkCaseResult: Identifiable, Codable, Sendable {
    let id: String
    let title: String
    let category: BenchmarkCategory
    let passed: Bool
    let answer: String
    let durationSeconds: Double
    let timeToFirstToken: Double
    /// Decode-only throughput; the first token is counted in TTFT.
    let tokensPerSecond: Double
    let generatedTokens: Int
    let error: String?

    var displayTitle: String { title }

    init(
        id: String,
        title: String,
        category: BenchmarkCategory,
        passed: Bool,
        answer: String,
        durationSeconds: Double,
        timeToFirstToken: Double,
        tokensPerSecond: Double,
        generatedTokens: Int = 0,
        error: String?
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.passed = passed
        self.answer = answer
        self.durationSeconds = durationSeconds
        self.timeToFirstToken = timeToFirstToken
        self.tokensPerSecond = tokensPerSecond
        self.generatedTokens = generatedTokens
        self.error = error
    }
}

nonisolated struct BenchmarkResult: Identifiable, Sendable {
    let id: UUID
    let model: ModelVariant
    let suiteVersion: String
    let score: Int
    let caseCount: Int
    let stats: BenchmarkStats
    let caseResults: [BenchmarkCaseResult]
    let device: BenchmarkDevice
    let createdAt: Date
    let error: String?

    // Compact summaries used by rows and exports.
    var tokensPerSecond: Double { stats.decodeTokensPerSecondMedian }
    var timeToFirstToken: Double { stats.timeToFirstTokenMedian }
    var loadSeconds: Double { stats.loadSeconds }

    init(
        id: UUID = UUID(),
        model: ModelVariant,
        suiteVersion: String,
        score: Int,
        caseCount: Int,
        stats: BenchmarkStats,
        caseResults: [BenchmarkCaseResult] = [],
        device: BenchmarkDevice = .current(),
        createdAt: Date = Date(),
        error: String? = nil
    ) {
        self.id = id
        self.model = model
        self.suiteVersion = suiteVersion
        self.score = score
        self.caseCount = caseCount
        self.stats = stats
        self.caseResults = caseResults
        self.device = device
        self.createdAt = createdAt
        self.error = error
    }
}
