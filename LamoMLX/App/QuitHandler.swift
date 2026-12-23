#if os(macOS)
    import AppKit

    /// Quitting during an answer used to end in a crash: the process destroyed
    /// MLX's global objects while the GPU work was still using them. So the
    /// answer is stopped and saved first, and the app quits after that.
    final class QuitHandler: NSObject, NSApplicationDelegate {
        private var isQuitting = false

        func applicationShouldTerminate(
            _ sender: NSApplication
        ) -> NSApplication.TerminateReply {
            if LaunchMode.current == .tests { return .terminateNow }
            guard !isQuitting else { return .terminateCancel }
            isQuitting = true

            let limit = Task {
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { Self.leaveAtOnce() }
            }
            Task {
                let isIdle = await AppServices.shared.prepareToQuit()
                limit.cancel()
                guard isIdle else { Self.leaveAtOnce() }
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }

        /// Without destroying anything: work that did not stop may be using it.
        private static func leaveAtOnce() -> Never {
            UserDefaults.standard.synchronize()
            _exit(EXIT_SUCCESS)
        }
    }
#endif
