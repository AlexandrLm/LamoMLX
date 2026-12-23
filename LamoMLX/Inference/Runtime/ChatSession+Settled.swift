import MLXLMCommon

extension ChatSession {
    /// Streams one turn and returns only after the model has left the GPU.
    ///
    /// Stopping a stream merely asks the model to stop: the token in flight is
    /// still computed on the library's own thread. `GPUWorkGate` would take
    /// the GPU for idle meanwhile, and work that outlives the "did enter
    /// background" callback, or the process's exit, ends in a crash.
    nonisolated(nonsending) func streamUntilSettled(
        to prompt: String, images: [UserInput.Image] = [],
        _ handle: (Generation) throws -> Void
    ) async throws {
        do {
            for try await generation in streamDetails(to: prompt, images: images) {
                if Task.isCancelled { break }
                try handle(generation)
            }
        } catch {
            await synchronize()
            throw error
        }
        await synchronize()
    }
}
