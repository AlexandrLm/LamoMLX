import Foundation

/// Shared state for the two places that touch model storage: the settings
/// downloader and the chat engine. Both run on the main actor, so plain static
/// properties are enough and no lock is needed.
@MainActor
enum ModelActivity {
    /// The repository currently downloaded from Settings, if any.
    static var libraryDownloadID: String?
    /// The chat engine is loading weights into memory.
    static var isEngineLoading = false
    /// The checkpoint the engine is loading (and maybe downloading).
    static var engineLoadingID: String?
}
