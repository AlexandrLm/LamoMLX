import Foundation

/// The model has no clock of its own. Session instructions are built once, so
/// a fresh line is prepended to every prompt instead of being baked into the
/// system message, where it would go stale during a long conversation.
nonisolated enum PromptClock {
    static func context(
        now: Date = .now,
        timeZone: TimeZone = .current
    ) -> String {
        let formatter = DateFormatter()
        // Model-facing text is always English; the user's system locale must
        // not leak into the prompt.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEEE, d MMMM yyyy, HH:mm"

        let offset = timeZone.secondsFromGMT(for: now)
        let absolute = abs(offset)
        let sign = offset < 0 ? "-" : "+"
        let zone = String(
            format: "UTC%@%02d:%02d",
            sign,
            absolute / 3600,
            (absolute % 3600) / 60
        )

        return "[Now: \(formatter.string(from: now))."
            + " Time zone: \(timeZone.identifier) (\(zone)).]"
    }
}
