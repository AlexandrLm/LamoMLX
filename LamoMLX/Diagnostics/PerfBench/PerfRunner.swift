import Foundation

/// One prompt for `--parity-check`.
nonisolated struct PerfParityInput: Decodable, Sendable {
    let item_id: String
    let prompt: String
}

/// One output row of `--parity-check`.
nonisolated struct PerfParityRow: Encodable, Sendable {
    let item_id: String
    let prompt: String
    let output: String
    let token_ids: [Int]
    let prompt_tokens: Int
    let seconds: Double
}

/// Headless performance runner. It only calls the engine API and never
/// touches MLX types directly.
@MainActor
enum PerfRunner {
    // MARK: - Performance run

    static func run(configPath: String?, allowDebug: Bool = false) async {
        let config = loadConfig(configPath)
        if PerfBuildInfo.isDebug(), !allowDebug {
            fail(
                "unoptimized Debug build (-Onone) decodes about 6x slower; "
                    + "build Release or pass --allow-debug"
            )
        }
        let variants = resolveVariants(config)
        guard !variants.isEmpty else {
            fail("no variants selected")
        }

        let library = ModelLibrary()
        for variant in variants where !library.isDownloaded(variant) {
            fail(
                "model is not downloaded: \(variant.id). Download it in the app first; "
                    + "the benchmark never downloads weights."
            )
        }

        let warnings = PerfProbes.preflightWarnings()
        for warning in warnings {
            print("PERF WARNING: \(warning)")
        }

        let runId = PerfExport.makeRunId()
        let manifest = PerfManifest.current(
            runId: runId, config: config, variants: variants, warnings: warnings)
        let scenarios = PerfProtocol.scenarios(
            prefillLengths: config.resolvedPrefillTokens,
            decodeTokens: config.resolvedDecodeTokens,
            kvBits: config.kvBits,
            kvGroupSize: config.resolvedKVGroupSize,
            quantizedKVStart: config.resolvedQuantizedKVStart,
            warmups: config.resolvedWarmups,
            reps: config.resolvedReps
        )
        guard !scenarios.isEmpty else { fail("no scenarios") }

        let orderedVariants = PerfProtocol.shuffled(
            variants, seed: config.resolvedSeed)
        var samples: [PerfSample] = []
        var longRunSamples: [PerfLongRunSample] = []

        for variant in orderedVariants {
            let engine = InferenceEngine()
            let maxDecode = max(config.resolvedDecodeTokens, 128)
            let maxPrefill = scenarios.map(\.prefillTokens).max() ?? 128
            let needed = maxPrefill + maxDecode + 256
            let context =
                GenerationSettings.contextOptions.first {
                    $0 >= needed && $0 <= variant.maxContextTokens
                } ?? variant.maxContextTokens
            let settings = GenerationSettings(
                temperature: 0,
                topP: 1,
                topK: 1,
                repetitionPenalty: 1,
                maxTokens: maxDecode,
                contextTokens: context,
                systemPrompt: ""
            ).sanitized()

            do {
                try await engine.load(
                    model: variant,
                    settings: settings,
                    history: [],
                    toolsEnabled: false,
                    progress: { _ in }
                )
            } catch {
                fail("could not load \(variant.id): \(error.localizedDescription)")
            }

            let fillerTokens: [Int]
            do {
                fillerTokens = try await engine.perfTokenize(
                    PerfProtocol.neutralFiller)
            } catch {
                fail("tokenizer failed: \(error.localizedDescription)")
            }
            guard !fillerTokens.isEmpty else {
                fail("tokenizer returned no tokens for the neutral filler")
            }

            let orderedScenarios = PerfProtocol.shuffled(
                scenarios, seed: config.resolvedSeed ^ UInt64(variant.bits))
            for scenario in orderedScenarios {
                let tokens = PerfProtocol.sliceTokens(
                    fillerTokens, to: scenario.prefillTokens)
                for _ in 0..<scenario.warmups {
                    _ = try? await engine.perfMeasure(
                        prefillTokens: tokens,
                        decodeTokens: scenario.decodeTokens,
                        kvBits: scenario.kvBits,
                        kvGroupSize: scenario.kvGroupSize,
                        quantizedKVStart: scenario.quantizedKVStart
                    )
                }
                let fixedPause = config.resolvedCooldownSeconds
                for rep in 0..<scenario.reps {
                    var preWait = 0.0
                    if PerfProbes.thermalState() != "nominal" {
                        preWait = await PerfProbes.waitForCoolDown(timeout: 120)
                    }
                    let thermalBefore = PerfProbes.thermalState()
                    do {
                        let raw = try await engine.perfMeasure(
                            prefillTokens: tokens,
                            decodeTokens: scenario.decodeTokens,
                            kvBits: scenario.kvBits,
                            kvGroupSize: scenario.kvGroupSize,
                            quantizedKVStart: scenario.quantizedKVStart
                        )
                        let thermalAfter = PerfProbes.thermalState()
                        let battery = PerfProbes.batteryInfo()
                        let phys = PerfProbes.physFootprintBytes()
                        var totalCooldown = preWait
                        if thermalAfter != "nominal" {
                            totalCooldown += await PerfProbes.waitForCoolDown(
                                timeout: 120)
                        }
                        if fixedPause > 0 {
                            try? await Task.sleep(for: .seconds(fixedPause))
                            totalCooldown += Double(fixedPause)
                        }
                        let cooldown: Double? =
                            totalCooldown > 0 ? totalCooldown : nil
                        let sample = PerfSample(
                            protocolVersion: PerfProtocol.version,
                            runId: runId,
                            device: manifest.device,
                            os: manifest.os,
                            model: variant.id,
                            quant: variant.shortTitle,
                            kvBits: scenario.kvBits,
                            scenario: scenario.name,
                            rep: rep,
                            warmup: false,
                            prefillTokens: raw.prefillTokens,
                            decodeTokens: raw.decodeTokens,
                            prefillS: raw.prefillSeconds,
                            ttftS: raw.ttftSeconds,
                            decodeS: raw.decodeSeconds,
                            mlxPeakBytes: raw.mlxPeakBytes,
                            mlxActiveBytes: raw.mlxActiveBytes,
                            mlxCacheBytes: raw.mlxCacheBytes,
                            physFootprintBytes: phys,
                            energyPrefillJ: raw.energyPrefillJ,
                            energyDecodeJ: raw.energyDecodeJ,
                            thermalBefore: thermalBefore,
                            thermalAfter: thermalAfter,
                            cooldownWaitS: cooldown,
                            batteryLevel: battery.level,
                            lowPowerMode: battery.lowPowerMode,
                            charging: battery.charging
                        )
                        samples.append(sample)
                        print(
                            String(
                                format:
                                    "PERF %@ %@ rep %d: prefill %.3fs (%.1f tok/s) decode %.3fs (%.1f tok/s) peak %d MB",
                                variant.id, scenario.name, rep,
                                raw.prefillSeconds,
                                Double(raw.prefillTokens)
                                    / max(raw.prefillSeconds, 1e-9),
                                raw.decodeSeconds,
                                Double(raw.decodeTokens)
                                    / max(raw.decodeSeconds, 1e-9),
                                raw.mlxPeakBytes / (1024 * 1024)
                            )
                        )
                    } catch {
                        print(
                            "PERF ERROR \(variant.id) \(scenario.name) rep \(rep): "
                                + error.localizedDescription)
                    }
                }
            }

            if config.resolvedLongRunSeconds > 0 {
                let longTokens = PerfProtocol.sliceTokens(
                    fillerTokens, to: min(128, fillerTokens.count))
                do {
                    try await engine.perfLongRun(
                        durationSeconds: config.resolvedLongRunSeconds,
                        sampleSeconds: config.resolvedLongRunSampleSeconds,
                        prefillTokens: longTokens,
                        decodeTokens: max(
                            PerfProtocol.longRunDecodeTokens,
                            config.resolvedDecodeTokens),
                        kvBits: config.kvBits,
                        kvGroupSize: config.resolvedKVGroupSize,
                        quantizedKVStart: config.resolvedQuantizedKVStart,
                        onSample: { @MainActor raw in
                            let battery = PerfProbes.batteryInfo()
                            let sample = PerfLongRunSample(
                                protocolVersion: PerfProtocol.version,
                                runId: runId,
                                device: manifest.device,
                                os: manifest.os,
                                model: variant.id,
                                quant: variant.shortTitle,
                                elapsedS: raw.elapsedSeconds,
                                tokens: raw.tokens,
                                tokensPerSecond: raw.tokensPerSecond,
                                energyJ: raw.energyJ,
                                joulesPerToken: raw.joulesPerToken,
                                thermalState: raw.thermalState,
                                batteryLevel: battery.level,
                                lowPowerMode: battery.lowPowerMode,
                                charging: battery.charging
                            )
                            longRunSamples.append(sample)
                            print(
                                String(
                                    format: "PERF LONG %@ %.0fs: %.1f tok/s thermal %@",
                                    variant.id, raw.elapsedSeconds,
                                    raw.tokensPerSecond, raw.thermalState)
                            )
                        }
                    )
                } catch {
                    print(
                        "PERF LONG ERROR \(variant.id): \(error.localizedDescription)"
                    )
                }
            }

            // Always unload: `unload()` clears the MLX cache so the next
            // checkpoint does not start with another model's GPU buffers.
            await engine.unload()
        }

        do {
            let directory: URL
            do {
                directory = try PerfExport.writeRun(
                    runId: runId,
                    samples: samples,
                    longRun: longRunSamples,
                    manifest: manifest,
                    outputDir: config.outputDir
                )
            } catch {
                // A sandboxed app cannot write outside its container. Fall
                // back to Documents instead of losing the run.
                print(
                    "PERF WARNING: cannot write to \(config.outputDir ?? "default"): "
                        + "\(error.localizedDescription); using Documents"
                )
                directory = try PerfExport.writeRun(
                    runId: runId,
                    samples: samples,
                    longRun: longRunSamples,
                    manifest: manifest,
                    outputDir: nil
                )
            }
            print(
                "PERF OK: \(samples.count) samples, \(longRunSamples.count) long-run samples -> \(directory.path)"
            )
            #if os(macOS)
                exit(0)
            #else
                PerfExport.share(directory)
            #endif
        } catch {
            fail("could not write results: \(error.localizedDescription)")
        }
    }

    // MARK: - Parity check

    static func runParityCheck(
        inputPath: String?,
        outputPath: String?,
        maxTokens: Int = 512
    ) async {
        guard let inputPath, !inputPath.isEmpty else {
            fail("--parity-check needs an input JSONL file")
        }
        let data: Data
        if inputPath == "-" {
            // Sandboxed macOS cannot read arbitrary paths; stdin always works.
            data = FileHandle.standardInput.readDataToEndOfFile()
        } else if let fileData = try? Data(
            contentsOf: URL(fileURLWithPath: inputPath))
        {
            data = fileData
        } else if let env = ProcessInfo.processInfo.environment["LAMOMLX_PARITY_INPUT"],
            let envData = env.data(using: .utf8)
        {
            data = envData
        } else {
            fail("cannot read parity input: \(inputPath)")
        }
        let items = String(decoding: data, as: UTF8.self)
            .split(separator: "\n")
            .compactMap { line -> PerfParityInput? in
                guard !line.trimmingCharacters(in: .whitespaces).isEmpty else {
                    return nil
                }
                return try? JSONDecoder().decode(
                    PerfParityInput.self, from: Data(line.utf8))
            }
        guard !items.isEmpty else {
            fail("no prompts in \(inputPath)")
        }

        let variant = resolveVariants(PerfRunConfig()).first
        guard let variant else { fail("no variant selected") }
        let library = ModelLibrary()
        guard library.isDownloaded(variant) else {
            fail("model is not downloaded: \(variant.id)")
        }

        let engine = InferenceEngine()
        let settings = GenerationSettings(
            temperature: 0,
            topP: 1,
            topK: 1,
            repetitionPenalty: 1,
            maxTokens: 512,
            contextTokens: 8192,
            systemPrompt: ""
        ).sanitized()
        do {
            try await engine.load(
                model: variant,
                settings: settings,
                history: [],
                toolsEnabled: false,
                progress: { _ in }
            )
        } catch {
            fail("could not load \(variant.id): \(error.localizedDescription)")
        }

        let snapshot = PerfManifest.snapshotDirectory(for: variant)
        let generationConfig = snapshot.flatMap {
            try? Data(
                contentsOf: $0.appendingPathComponent("generation_config.json"))
        }
        let stopTokenIds = generationConfig.map(
            PerfStopTokens.parseGenerationConfig) ?? []
        var rows: [PerfParityRow] = []
        for item in items {
            do {
                let result = try await engine.perfParityGenerate(
                    prompt: item.prompt,
                    maxTokens: maxTokens,
                    enableThinking: false,
                    stopTokenIds: stopTokenIds
                )
                let row = PerfParityRow(
                    item_id: item.item_id,
                    prompt: item.prompt,
                    output: result.output,
                    token_ids: result.tokenIds,
                    prompt_tokens: result.promptTokens,
                    seconds: result.seconds
                )
                rows.append(row)
                // Also print each row so a headless macOS run can capture it
                // from stdout even when the sandbox hides Documents.
                if let line = try? PerfExport.encodeLine(row) {
                    print("PARITY_ROW \(line)")
                }
                print(
                    "PARITY \(item.item_id): \(result.tokenIds.count) tokens, "
                        + String(format: "%.2fs", result.seconds)
                )
            } catch {
                print(
                    "PARITY ERROR \(item.item_id): \(error.localizedDescription)")
            }
        }
        await engine.unload()

        let outURL: URL
        if let outputPath, !outputPath.isEmpty {
            outURL = URL(fileURLWithPath: outputPath)
        } else {
            outURL = PerfExport.runsDirectory()
                .appendingPathComponent("parity-swift.jsonl")
        }
        do {
            try FileManager.default.createDirectory(
                at: outURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try PerfExport.writeJSONL(rows, to: outURL)
            print("PARITY OK: \(rows.count) outputs -> \(outURL.path)")
            #if os(macOS)
                exit(0)
            #endif
        } catch {
            // Sandboxed macOS cannot write outside the container; keep the
            // rows in Documents and still succeed.
            let fallback = PerfExport.runsDirectory()
                .appendingPathComponent("parity-swift.jsonl")
            do {
                try FileManager.default.createDirectory(
                    at: fallback.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try PerfExport.writeJSONL(rows, to: fallback)
                print(
                    "PARITY WARNING: cannot write \(outURL.path): "
                        + "\(error.localizedDescription); wrote \(fallback.path)"
                )
                #if os(macOS)
                    exit(0)
                #endif
            } catch {
                fail("could not write parity output: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Helpers

    private static func loadConfig(_ path: String?) -> PerfRunConfig {
        let environment = ProcessInfo.processInfo.environment
        if let path, path == "-" {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            return decodeConfig(data, source: "stdin")
        }
        if let path, !path.isEmpty {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                return decodeConfig(data, source: path)
            }
            // Sandboxed macOS cannot read arbitrary paths; an inline JSON
            // config in the environment is the fallback.
            if let env = environment["LAMOMLX_PERF_CONFIG"],
                let data = env.data(using: .utf8)
            {
                return decodeConfig(data, source: "LAMOMLX_PERF_CONFIG")
            }
            fail("cannot read config: \(path)")
        }
        if let env = environment["LAMOMLX_PERF_CONFIG"],
            let data = env.data(using: .utf8)
        {
            return decodeConfig(data, source: "LAMOMLX_PERF_CONFIG")
        }
        return PerfRunConfig()
    }

    private static func decodeConfig(_ data: Data, source: String) -> PerfRunConfig {
        do {
            return try JSONDecoder().decode(PerfRunConfig.self, from: data)
        } catch {
            fail("invalid config \(source): \(error.localizedDescription)")
        }
    }

    private static func resolveVariants(_ config: PerfRunConfig) -> [ModelVariant] {
        if let ids = config.variants, !ids.isEmpty {
            var variants: [ModelVariant] = []
            for id in ids {
                guard let variant = ModelCatalog.variants.first(where: { $0.id == id })
                else {
                    fail("unknown variant id: \(id)")
                }
                variants.append(variant)
            }
            return variants
        }
        if let id = ProcessInfo.processInfo.environment["LAMOMLX_VARIANT_ID"],
            let variant = ModelCatalog.variants.first(where: { $0.id == id })
        {
            return [variant]
        }
        return [ModelCatalog.defaultVariant]
    }

    private static func fail(_ message: String) -> Never {
        print("PERF FAILED: \(message)")
        exit(1)
    }
}
