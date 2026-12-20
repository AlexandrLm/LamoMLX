import AppKit
import SwiftUI
import Testing

@testable import LamoMLX

@MainActor
struct VoiceStyleSnapshot {
    @Test func render() throws {
        let draft = ModelVariant.fourBit.recommendedSettings(physicalMemory: 8 << 30)
        snapshot(
            name: "generation",
            view: SettingsGenerationView(
                draft: .constant(draft), variant: .fourBit,
                physicalMemory: 8 << 30)
        )
        snapshot(
            name: "voice-settings",
            view: SettingsVoiceView(languageCode: .constant("ru"))
        )
    }

    @MainActor
    private func snapshot<V: View>(name: String, view: V) {
        let size = CGSize(width: 390, height: 844)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            Issue.record("Could not create bitmap for \(name)")
            return
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            Issue.record("Could not encode \(name)")
            return
        }
        print("VOICE_SNAPSHOT_B64 \(name) \(png.base64EncodedString())")
    }
}
