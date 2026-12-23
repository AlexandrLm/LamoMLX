import Foundation

import MLX
import MLXLMCommon

/// A drafter in memory together with the container that runs with it.
nonisolated struct LoadedDraft: Sendable {
    /// Carries the non-Sendable module between the containers. Only code
    /// that holds the engine for a generation or a rebuild touches it.
    nonisolated final class Box: @unchecked Sendable {
        let drafter: any MTPDrafterModel
        init(_ drafter: any MTPDrafterModel) { self.drafter = drafter }
    }

    let model: DraftModel
    let box: Box
    /// Same weights as the engine's container; see `LFM3DraftTarget` and
    /// `Qwen35DraftTarget`.
    let target: ModelContainer
    let checkpoint: PromptCheckpoint
    let speculation: SpeculativeDecodingConfig
}

extension InferenceEngine {
    func draftState() async -> DraftRuntimeState { draftRuntimeState }

    /// Makes `draft` match the settings: loads, swaps or releases the
    /// drafter. A drafter only makes answers faster, so a problem with it is
    /// reported through `draftState()` and never fails the chat.
    ///
    /// The caller must own the engine: this suspends while files are read.
    func prepareDraft(
        settings: GenerationSettings, variant: ModelVariant?, container: ModelContainer
    ) async {
        guard let model = DraftModel.withID(settings.draftModelID), let variant,
            model.familyID == variant.familyID
        else {
            releaseDraft(.off)
            return
        }
        guard let directory = model.cachedDirectory else {
            releaseDraft(.unavailable(DrafterError.notDownloaded.localizedDescription))
            return
        }
        let loaded = draft?.model == model ? draft?.box : nil
        if loaded == nil {
            // Two drafters must not be in memory at once.
            releaseDraft(.off)
        }
        guard
            Self.draftFitsInMemory(
                model, variant: variant, contextTokens: settings.contextTokens,
                isLoaded: loaded != nil)
        else {
            releaseDraft(
                .unavailable(
                    String(
                        localized: "Не хватает памяти. Уменьшите окно контекста.")))
            return
        }
        do {
            let box: LoadedDraft.Box
            if let loaded {
                box = loaded
            } else {
                box = try await GPUWorkGate.shared.perform { _ in
                    try await Self.readDrafter(model, from: directory)
                }
            }
            // Rebuilt every time: it remembers the penalty of one session.
            let (target, checkpoint) = try await Self.draftTarget(
                container: container, box: box, settings: settings)
            draft = LoadedDraft(
                model: model, box: box, target: target, checkpoint: checkpoint,
                speculation: try Self.speculation(model: model, box: box))
            draftRuntimeState = .active(model.id)
        } catch {
            releaseDraft(.unavailable(error.localizedDescription))
        }
    }

    private func releaseDraft(_ state: DraftRuntimeState) {
        draftRuntimeState = state
        guard draft != nil else { return }
        // The session keeps the drafter alive; the caller replaces it next.
        session = nil
        draft = nil
        Memory.clearCache()
    }

    @concurrent
    private nonisolated static func readDrafter(
        _ model: DraftModel, from directory: URL
    ) async throws -> LoadedDraft.Box {
        switch model.architecture {
        case .dspark, .dflash2:
            return LoadedDraft.Box(try LFM3Drafter.load(from: directory))
        case .mtp:
            // Qwen3.5 is loaded as a vision model, and so must be its head.
            let context = try await MTPDrafterModelFactory.visionLanguage.load(
                from: directory, using: HuggingFaceTokenizerLoader())
            return LoadedDraft.Box(try Qwen35Drafter(context.model))
        }
    }

    /// Drafts are shortened, or skipped, while the model keeps rejecting them:
    /// a full block on free-form text can cost more than it saves.
    private nonisolated static func speculation(
        model: DraftModel, box: LoadedDraft.Box
    ) throws -> SpeculativeDecodingConfig {
        try SpeculativeDecodingConfig(
            mtpDrafter: MTPDrafterContainer(
                context: MTPDrafterContext(
                    configuration: ModelConfiguration(id: model.repositoryID),
                    model: box.drafter)),
            blockSize: model.architecture.draftTokens + 1,
            blockSizing: .adaptive)
    }

    /// A second container over the loaded weights, for sessions that draft.
    nonisolated static func draftTarget(
        container: ModelContainer, box: LoadedDraft.Box, settings: GenerationSettings
    ) async throws -> (ModelContainer, PromptCheckpoint) {
        try await container.perform { context in
            let checkpoint = PromptCheckpoint(
                turnStart: context.tokenizer.convertTokenToId("<|im_start|>"))
            let target: any LanguageModel
            var processor = context.processor
            if let drafter = box.drafter as? LFM3Drafter {
                let wrapper = try LFM3DraftTarget(
                    base: context.model, drafter: drafter,
                    repetitionPenalty: settings.repetitionPenalty,
                    repetitionContextSize: repetitionContextSize, checkpoint: checkpoint)
                processor = DraftMediaProcessor(base: processor, media: wrapper.media)
                target = wrapper
            } else {
                target = try Qwen35DraftTarget(base: context.model, checkpoint: checkpoint)
                try box.drafter.validateCompatibility(with: target)
            }
            let session = ModelContainer(
                context: ModelContext(
                    configuration: context.configuration, model: target, processor: processor,
                    tokenizer: context.tokenizer))
            return (session, checkpoint)
        }
    }

    /// Whether the drafter fits beside the model. On a phone the system
    /// reports what the process may still take; the chat's own cache is not
    /// allocated yet, so it is counted too.
    private nonisolated static func draftFitsInMemory(
        _ model: DraftModel, variant: ModelVariant, contextTokens: Int, isLoaded: Bool
    ) -> Bool {
        #if os(iOS)
            if let available = GenerationMemoryBudget.availableBytes {
                let needed =
                    model.memoryBytes(contextTokens: contextTokens)
                    - (isLoaded ? model.weightsBytes : 0)
                    + variant.geometry.kvCacheBytes(contextTokens: contextTokens)
                    + GenerationMemoryBudget.runtimeReserveBytes
                return available >= needed
            }
        #endif
        return model.fits(
            beside: variant, contextTokens: contextTokens,
            physicalMemory: Int(ProcessInfo.processInfo.physicalMemory))
    }
}

extension InferenceInfo {
    /// Counts the prompt tokens `PromptCheckpoint` restored as cached: the
    /// session does not know about them and reports a full prompt.
    nonisolated func counting(restored count: Int) -> InferenceInfo {
        var info = self
        let restored = min(count, promptTokens)
        info.promptTokens -= restored
        info.cachedPromptTokens += restored
        return info
    }
}
