import CryptoKit
import Foundation
import HuggingFace

/// One file of a checkpoint with its size and sha256.
nonisolated struct PerfFileDigest: Codable, Equatable, Sendable {
    let name: String
    let bytes: Int
    let sha256: String
}

/// Checkpoint identity recorded in the run manifest.
nonisolated struct PerfModelManifest: Codable, Equatable, Sendable {
    let id: String
    let familyID: String
    let bits: Int
    let revision: String?
    let files: [PerfFileDigest]
}

/// Everything needed to compare two performance runs.
nonisolated struct PerfManifest: Codable, Equatable, Sendable {
    static let version = "1.1.0"

    /// Pinned in `Package.resolved`; used when the bundle has no copy.
    static let pinnedMlxSwiftVersion = "0.33.1"
    /// MLX core bundled in mlx-swift 0.33.1 (Source/Cmlx/include-framework/mlx-version.h).
    static let pinnedMlxCoreVersion = "0.32.5"
    static let pinnedMlxSwiftLMRevision =
        "dd8fa1f7219a26a2e04d18ea543ef1313d0ac41f"

    let manifestVersion: String
    let protocolVersion: String
    let runId: String
    let startedAt: String
    let appVersion: String
    let appBuild: String
    let appGitCommit: String?
    let buildConfiguration: String
    let optimizationLevel: String
    let device: String
    let os: String
    let physicalMemoryBytes: Int
    let mlxSwiftVersion: String
    let mlxCoreVersion: String
    let mlxSwiftLMRevision: String
    let models: [PerfModelManifest]
    let config: PerfRunConfig
    let preflightWarnings: [String]

    static func current(
        runId: String,
        config: PerfRunConfig,
        variants: [ModelVariant],
        warnings: [String]
    ) -> PerfManifest {
        let versions = loadPackageVersions()
        let info = Bundle.main.infoDictionary
        return PerfManifest(
            manifestVersion: version,
            protocolVersion: PerfProtocol.version,
            runId: runId,
            startedAt: ISO8601DateFormatter().string(from: Date()),
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "unknown",
            appBuild: info?["CFBundleVersion"] as? String ?? "unknown",
            appGitCommit: appGitCommit(),
            buildConfiguration: PerfBuildInfo.configuration(),
            optimizationLevel: PerfBuildInfo.optimizationLevel(),
            device: deviceIdentifier(),
            os: operatingSystem(),
            physicalMemoryBytes: Int(ProcessInfo.processInfo.physicalMemory),
            mlxSwiftVersion: versions.mlxSwift,
            mlxCoreVersion: pinnedMlxCoreVersion,
            mlxSwiftLMRevision: versions.mlxSwiftLM,
            models: variants.map(modelManifest(for:)),
            config: config,
            preflightWarnings: warnings
        )
    }

    // MARK: - Package versions

    /// Reads `mlx-swift` and `mlx-swift-lm` pins from a `Package.resolved` JSON.
    static func parsePackageResolved(
        _ data: Data
    ) -> (mlxSwift: String?, mlxSwiftLM: String?) {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let pins = root["pins"] as? [[String: Any]]
        else { return (nil, nil) }

        var mlxSwift: String?
        var mlxSwiftLM: String?
        for pin in pins {
            guard let identity = pin["identity"] as? String,
                let state = pin["state"] as? [String: Any]
            else { continue }
            if identity == "mlx-swift" {
                mlxSwift = state["version"] as? String ?? state["revision"] as? String
            } else if identity == "mlx-swift-lm" {
                mlxSwiftLM =
                    state["revision"] as? String ?? state["version"] as? String
            }
        }
        return (mlxSwift, mlxSwiftLM)
    }

    static func loadPackageVersions() -> (mlxSwift: String, mlxSwiftLM: String) {
        if let url = Bundle.main.url(forResource: "Package", withExtension: "resolved"),
            let data = try? Data(contentsOf: url)
        {
            let parsed = parsePackageResolved(data)
            return (
                parsed.mlxSwift ?? pinnedMlxSwiftVersion,
                parsed.mlxSwiftLM ?? pinnedMlxSwiftLMRevision
            )
        }
        return (pinnedMlxSwiftVersion, pinnedMlxSwiftLMRevision)
    }

    // MARK: - Checkpoint files

    /// Local snapshot directory of a downloaded checkpoint, if any.
    static func snapshotDirectory(for variant: ModelVariant) -> URL? {
        guard let repoID = Repo.ID(rawValue: variant.id) else { return nil }
        let cache = HubCache.default
        let revision = variant.revision ?? "main"
        if let config = cache.cachedFilePath(
            repo: repoID, kind: .model, revision: revision, filename: "config.json")
        {
            return config.deletingLastPathComponent()
        }
        // A pinned variant must not fall back to another snapshot.
        guard variant.revision == nil else { return nil }
        let snapshots = cache.snapshotsDirectory(repo: repoID, kind: .model)
        guard
            let commits = try? FileManager.default.contentsOfDirectory(
                at: snapshots,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        else { return nil }
        for commit in commits.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if FileManager.default.fileExists(
                atPath: commit.appendingPathComponent("config.json").path)
            {
                return commit
            }
        }
        return nil
    }

    static func modelManifest(for variant: ModelVariant) -> PerfModelManifest {
        guard let directory = snapshotDirectory(for: variant) else {
            return PerfModelManifest(
                id: variant.id, familyID: variant.familyID, bits: variant.bits,
                revision: nil, files: [])
        }
        let manager = FileManager.default
        var names: Set<String> = [
            "config.json", "tokenizer.json", "tokenizer_config.json",
            "chat_template.jinja", "model.safetensors",
        ]
        names.formUnion(variant.extraRequiredFiles)
        if let indexData = try? Data(
            contentsOf: directory.appendingPathComponent("model.safetensors.index.json")),
            let index = try? JSONSerialization.jsonObject(with: indexData) as? [String: Any],
            let map = index["weight_map"] as? [String: String]
        {
            names.formUnion(map.values)
        }
        let files = names.sorted().compactMap { name -> PerfFileDigest? in
            let url = directory.appendingPathComponent(name)
            guard manager.fileExists(atPath: url.path),
                let digest = sha256(of: url)
            else { return nil }
            let size =
                (try? manager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?
                .intValue ?? 0
            return PerfFileDigest(name: name, bytes: size, sha256: digest)
        }
        return PerfModelManifest(
            id: variant.id,
            familyID: variant.familyID,
            bits: variant.bits,
            revision: directory.lastPathComponent,
            files: files
        )
    }

    static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = (try? handle.read(upToCount: 1 << 20)) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Device

    static func deviceIdentifier() -> String {
        #if os(iOS)
            var systemInfo = utsname()
            uname(&systemInfo)
            let machine = withUnsafePointer(to: &systemInfo.machine) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: 1) {
                    String(cString: $0)
                }
            }
            return machine
        #else
            var size = 0
            if sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 {
                var buffer = [CChar](repeating: 0, count: size)
                if sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 {
                    return String(cString: buffer)
                }
            }
            return "Mac"
        #endif
    }

    static func operatingSystem() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
            return "iOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        #else
            return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        #endif
    }

    /// Best-effort app commit: environment override, then `git` next to the
    /// source tree on macOS. On iOS the build machine's tree is not present.
    static func appGitCommit() -> String? {
        if let value = ProcessInfo.processInfo.environment["LAMOMLX_GIT_COMMIT"],
            !value.isEmpty
        {
            return value
        }
        #if os(macOS)
            var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            for _ in 0..<8 {
                if FileManager.default.fileExists(
                    atPath: directory.appendingPathComponent(".git").path)
                {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                    process.arguments = ["-C", directory.path, "rev-parse", "HEAD"]
                    let pipe = Pipe()
                    process.standardOutput = pipe
                    process.standardError = FileHandle.nullDevice
                    try? process.run()
                    process.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let value = String(decoding: data, as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return value.isEmpty ? nil : value
                }
                directory.deleteLastPathComponent()
            }
        #endif
        return nil
    }
}
