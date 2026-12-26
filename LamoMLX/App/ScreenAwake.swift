#if os(iOS)
    import UIKit
#endif

/// Keeps the iPhone from locking itself: once the screen is off, iOS stops the
/// GPU work, and an answer that takes a minute never gets finished.
enum ScreenAwake {
    enum Reason {
        case answer
        case audioOverview
        case voiceCall
        case miniApp
    }

    private static var reasons: Set<Reason> = []

    static func set(_ isNeeded: Bool, for reason: Reason) {
        if isNeeded { reasons.insert(reason) } else { reasons.remove(reason) }
        #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
        #endif
    }
}
