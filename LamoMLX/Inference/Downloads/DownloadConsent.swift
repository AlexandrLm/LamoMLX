import Foundation
import Network
import Observation

/// Asks before gigabytes go over a metered connection.
@MainActor
@Observable
final class DownloadConsent {
    enum Decision: Sendable {
        case now
        /// Start, and wait for Wi-Fi.
        case onWiFi
        case cancel
    }

    struct Question: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let bytes: Int
        /// False when the download cannot be left waiting for Wi-Fi.
        var canWait = true
    }

    static let shared = DownloadConsent()
    nonisolated static let allowedKey = "meteredDownloads.v1"

    /// The question on screen, if any.
    private(set) var question: Question?
    /// Screens that can show the question, the topmost last. iOS shows no
    /// alert from a screen that is covered by a sheet, and the question would
    /// wait forever.
    private(set) var presenters: [UUID] = []
    /// The current connection is cellular or a personal hotspot.
    private(set) var isMetered = false
    /// The user allowed large downloads on any connection.
    var allowsMetered: Bool {
        didSet { defaults.set(allowsMetered, forKey: Self.allowedKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let monitor: NWPathMonitor?
    @ObservationIgnored private var answer: CheckedContinuation<Decision, Never>?

    /// `isMetered` fixes the connection for tests and previews.
    init(defaults: UserDefaults = .standard, isMetered: Bool? = nil) {
        self.defaults = defaults
        allowsMetered = defaults.bool(forKey: Self.allowedKey)
        monitor = isMetered == nil ? NWPathMonitor() : nil
        self.isMetered = isMetered ?? false
        monitor?.pathUpdateHandler = { [weak self] path in
            let metered = path.isExpensive || path.isConstrained
            Task { @MainActor [weak self] in self?.isMetered = metered }
        }
        monitor?.start(queue: .global(qos: .utility))
    }

    var needsAnswer: Bool { isMetered && !allowsMetered }

    /// Returns at once on Wi-Fi. A second question replaces the first, which
    /// counts as declined.
    func ask(title: String, bytes: Int, canWait: Bool = true) async -> Decision {
        guard needsAnswer else { return .now }
        reply(.cancel)
        return await withCheckedContinuation { continuation in
            answer = continuation
            question = Question(title: title, bytes: bytes, canWait: canWait)
        }
    }

    func presenterAppeared(_ id: UUID) {
        presenters.removeAll { $0 == id }
        presenters.append(id)
    }

    func presenterDisappeared(_ id: UUID) {
        presenters.removeAll { $0 == id }
    }

    func reply(_ decision: Decision) {
        question = nil
        answer?.resume(returning: decision)
        answer = nil
    }

    /// Tells the downloader which connections this repository may use.
    func apply(_ decision: Decision, to repository: String) {
        let anyNetwork = allowsMetered || (decision == .now && isMetered)
        ModelDownloader.shared.setNetwork(anyNetwork ? .any : .unmetered, for: repository)
    }
}
