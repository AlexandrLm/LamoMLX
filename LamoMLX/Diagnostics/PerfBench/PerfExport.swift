import Foundation

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

/// One measured repetition, written as one JSONL line. The schema is stable:
/// `PerfProtocolTests` snapshots its encoding.
nonisolated struct PerfSample: Codable, Equatable, Sendable {
    let protocolVersion: String
    let runId: String
    let device: String
    let os: String
    let model: String
    let quant: String
    let kvBits: Int?
    let scenario: String
    let rep: Int
    let warmup: Bool
    let prefillTokens: Int
    let decodeTokens: Int
    let prefillS: Double
    let ttftS: Double
    let decodeS: Double
    let mlxPeakBytes: Int
    let mlxActiveBytes: Int
    let mlxCacheBytes: Int
    let physFootprintBytes: Int?
    let energyPrefillJ: Double?
    let energyDecodeJ: Double?
    let thermalBefore: String
    let thermalAfter: String
    let cooldownWaitS: Double?
    let batteryLevel: Double?
    let lowPowerMode: Bool?
    let charging: Bool?

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case runId = "run_id"
        case device
        case os
        case model
        case quant
        case kvBits = "kv_bits"
        case scenario
        case rep
        case warmup
        case prefillTokens = "prefill_tokens"
        case decodeTokens = "decode_tokens"
        case prefillS = "prefill_s"
        case ttftS = "ttft_s"
        case decodeS = "decode_s"
        case mlxPeakBytes = "mlx_peak_bytes"
        case mlxActiveBytes = "mlx_active_bytes"
        case mlxCacheBytes = "mlx_cache_bytes"
        case physFootprintBytes = "phys_footprint_bytes"
        case energyPrefillJ = "energy_prefill_j"
        case energyDecodeJ = "energy_decode_j"
        case thermalBefore = "thermal_before"
        case thermalAfter = "thermal_after"
        case cooldownWaitS = "cooldown_wait_s"
        case batteryLevel = "battery_level"
        case lowPowerMode = "low_power_mode"
        case charging
    }

    /// Explicit nulls keep the JSONL schema stable across runs.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(protocolVersion, forKey: .protocolVersion)
        try container.encode(runId, forKey: .runId)
        try container.encode(device, forKey: .device)
        try container.encode(os, forKey: .os)
        try container.encode(model, forKey: .model)
        try container.encode(quant, forKey: .quant)
        try container.encode(kvBits, forKey: .kvBits)
        try container.encode(scenario, forKey: .scenario)
        try container.encode(rep, forKey: .rep)
        try container.encode(warmup, forKey: .warmup)
        try container.encode(prefillTokens, forKey: .prefillTokens)
        try container.encode(decodeTokens, forKey: .decodeTokens)
        try container.encode(prefillS, forKey: .prefillS)
        try container.encode(ttftS, forKey: .ttftS)
        try container.encode(decodeS, forKey: .decodeS)
        try container.encode(mlxPeakBytes, forKey: .mlxPeakBytes)
        try container.encode(mlxActiveBytes, forKey: .mlxActiveBytes)
        try container.encode(mlxCacheBytes, forKey: .mlxCacheBytes)
        try container.encode(physFootprintBytes, forKey: .physFootprintBytes)
        try container.encode(energyPrefillJ, forKey: .energyPrefillJ)
        try container.encode(energyDecodeJ, forKey: .energyDecodeJ)
        try container.encode(thermalBefore, forKey: .thermalBefore)
        try container.encode(thermalAfter, forKey: .thermalAfter)
        try container.encode(cooldownWaitS, forKey: .cooldownWaitS)
        try container.encode(batteryLevel, forKey: .batteryLevel)
        try container.encode(lowPowerMode, forKey: .lowPowerMode)
        try container.encode(charging, forKey: .charging)
    }
}

/// One sample of the 10-minute continuous decode test.
nonisolated struct PerfLongRunSample: Codable, Equatable, Sendable {
    let protocolVersion: String
    let runId: String
    let device: String
    let os: String
    let model: String
    let quant: String
    let elapsedS: Double
    let tokens: Int
    let tokensPerSecond: Double
    let energyJ: Double?
    let joulesPerToken: Double?
    let thermalState: String
    let batteryLevel: Double?
    let lowPowerMode: Bool
    let charging: Bool

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case runId = "run_id"
        case device
        case os
        case model
        case quant
        case elapsedS = "elapsed_s"
        case tokens
        case tokensPerSecond = "tokens_per_second"
        case energyJ = "energy_j"
        case joulesPerToken = "joules_per_token"
        case thermalState = "thermal_state"
        case batteryLevel = "battery_level"
        case lowPowerMode = "low_power_mode"
        case charging
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(protocolVersion, forKey: .protocolVersion)
        try container.encode(runId, forKey: .runId)
        try container.encode(device, forKey: .device)
        try container.encode(os, forKey: .os)
        try container.encode(model, forKey: .model)
        try container.encode(quant, forKey: .quant)
        try container.encode(elapsedS, forKey: .elapsedS)
        try container.encode(tokens, forKey: .tokens)
        try container.encode(tokensPerSecond, forKey: .tokensPerSecond)
        try container.encode(energyJ, forKey: .energyJ)
        try container.encode(joulesPerToken, forKey: .joulesPerToken)
        try container.encode(thermalState, forKey: .thermalState)
        try container.encode(batteryLevel, forKey: .batteryLevel)
        try container.encode(lowPowerMode, forKey: .lowPowerMode)
        try container.encode(charging, forKey: .charging)
    }
}

/// Writes JSONL and the manifest to `Documents/PerfRuns/<run_id>/`.
nonisolated enum PerfExport {
    static func encodeLine<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        return String(decoding: data, as: UTF8.self)
    }

    static func writeJSONL<T: Encodable>(_ values: [T], to url: URL) throws {
        var lines = ""
        for value in values {
            lines += try encodeLine(value) + "\n"
        }
        try lines.write(to: url, atomically: true, encoding: .utf8)
    }

    static func runsDirectory() -> URL {
        let documents =
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return documents.appendingPathComponent("PerfRuns", isDirectory: true)
    }

    static func runDirectory(runId: String, outputDir: String? = nil) -> URL {
        if let outputDir, !outputDir.isEmpty {
            return URL(fileURLWithPath: outputDir, isDirectory: true)
                .appendingPathComponent(runId, isDirectory: true)
        }
        return runsDirectory().appendingPathComponent(runId, isDirectory: true)
    }

    static func makeRunId() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return "perf-\(formatter.string(from: Date()))"
    }

    /// Writes `samples.jsonl`, `long_run.jsonl` and `manifest.json`.
    @discardableResult
    static func writeRun(
        runId: String,
        samples: [PerfSample],
        longRun: [PerfLongRunSample],
        manifest: PerfManifest,
        outputDir: String? = nil
    ) throws -> URL {
        let directory = runDirectory(runId: runId, outputDir: outputDir)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        try writeJSONL(samples, to: directory.appendingPathComponent("samples.jsonl"))
        try writeJSONL(longRun, to: directory.appendingPathComponent("long_run.jsonl"))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(
            to: directory.appendingPathComponent("manifest.json"), options: .atomic)
        return directory
    }

    /// Opens the share sheet on iOS or reveals the folder in Finder on macOS.
    @MainActor
    static func share(_ url: URL) {
        #if os(iOS)
            guard
                let scene = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .first(where: { $0.activationState == .foregroundActive })
                    ?? UIApplication.shared.connectedScenes
                        .compactMap({ $0 as? UIWindowScene }).first,
                let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController
                    ?? scene.windows.first?.rootViewController
            else { return }
            var presenter = root
            while let next = presenter.presentedViewController {
                presenter = next
            }
            let controller = UIActivityViewController(
                activityItems: [url], applicationActivities: nil)
            presenter.present(controller, animated: true)
        #elseif os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }
}
