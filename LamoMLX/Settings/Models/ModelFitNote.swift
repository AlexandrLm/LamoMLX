import SwiftUI

/// How a checkpoint fits this device, for the variant list.
struct ModelFitNote: Equatable {
    let text: String
    /// Even the smallest context does not fit: loading will likely fail.
    let isBlocking: Bool

    /// Nil when the variant comfortably runs the default context.
    static func make(
        for variant: ModelVariant,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> ModelFitNote? {
        // The system finds the memory for its own model.
        guard !variant.isSystem else { return nil }
        let smallest = variant.contextOptions.first ?? ModelCatalog.defaultContextTokens
        guard variant.fitsInMemory(contextTokens: smallest, physicalMemory: physicalMemory)
        else {
            return ModelFitNote(
                text: String(localized: "Слишком большая для этого устройства"),
                isBlocking: true)
        }
        let safe = variant.maxSafeContextTokens(physicalMemory: physicalMemory)
        guard safe < ModelCatalog.defaultContextTokens else { return nil }
        return ModelFitNote(
            text: String(localized: "Поместится с контекстом до \(safe / 1024)K"),
            isBlocking: false)
    }
}
