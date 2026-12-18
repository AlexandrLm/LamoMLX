import Foundation

#if canImport(Darwin)
    import Darwin
#endif

#if os(iOS)
    import UIKit
#endif

/// Battery and power state recorded with long-run samples.
nonisolated struct PerfBatteryInfo: Codable, Equatable, Sendable {
    let level: Double?
    let lowPowerMode: Bool
    let charging: Bool
}

/// System probes that do not touch MLX: energy counter, thermal state,
/// process footprint and battery. MLX memory lives in the engine.
nonisolated enum PerfProbes {
    /// Darwin's per-process energy counter in nanojoules, or nil when the
    /// platform does not expose it.
    static func energyNanojoules() -> UInt64? {
        #if arch(arm64)
            var info = task_power_info_v2_data_t()
            var count = mach_msg_type_number_t(
                MemoryLayout<task_power_info_v2_data_t>.stride
                    / MemoryLayout<natural_t>.stride
            )
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    rebound in
                    task_info(
                        mach_task_self_,
                        task_flavor_t(TASK_POWER_INFO_V2),
                        rebound,
                        &count
                    )
                }
            }
            guard result == KERN_SUCCESS else { return nil }
            return info.task_energy
        #else
            return nil
        #endif
    }

    /// Joules between two counter readings. A missing, equal or negative
    /// delta gives nil, never 0: an empty window is not a zero-energy window.
    static func joulesDelta(start: UInt64?, end: UInt64?) -> Double? {
        guard let start, let end, end > start else { return nil }
        return Double(end - start) / 1_000_000_000
    }

    /// `task_vm_info.phys_footprint`: the number iOS Jetsam uses.
    static func physFootprintBytes() -> Int? {
        #if canImport(Darwin)
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(
                MemoryLayout<task_vm_info_data_t>.size
                    / MemoryLayout<natural_t>.size
            )
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    rebound in
                    task_info(
                        mach_task_self_,
                        task_flavor_t(TASK_VM_INFO),
                        rebound,
                        &count
                    )
                }
            }
            guard result == KERN_SUCCESS else { return nil }
            return Int(info.phys_footprint)
        #else
            return nil
        #endif
    }

    static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    static func thermalState() -> String {
        thermalStateName(ProcessInfo.processInfo.thermalState)
    }

    static func isLowPowerModeEnabled() -> Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    @MainActor
    static func batteryInfo() -> PerfBatteryInfo {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        #if os(iOS)
            let device = UIDevice.current
            let wasEnabled = device.isBatteryMonitoringEnabled
            device.isBatteryMonitoringEnabled = true
            defer { device.isBatteryMonitoringEnabled = wasEnabled }
            let rawLevel = Double(device.batteryLevel)
            let charging =
                device.batteryState == .charging || device.batteryState == .full
            return PerfBatteryInfo(
                level: rawLevel >= 0 ? rawLevel : nil,
                lowPowerMode: lowPower,
                charging: charging
            )
        #else
            return PerfBatteryInfo(
                level: nil, lowPowerMode: lowPower, charging: false)
        #endif
    }

    /// Waits until the thermal state returns to `.nominal` or the timeout
    /// ends. Returns the seconds spent waiting.
    static func waitForCoolDown(
        timeout: TimeInterval,
        poll: TimeInterval = 5
    ) async -> Double {
        let start = ContinuousClock.now
        let deadline = start + .seconds(timeout)
        while ProcessInfo.processInfo.thermalState != .nominal {
            if ContinuousClock.now >= deadline { break }
            try? await Task.sleep(for: .seconds(poll))
        }
        return PerfProtocol.seconds(ContinuousClock.now - start)
    }

    /// Conditions that make runs incomparable. They are warnings, not
    /// blockers, and are written to the manifest.
    @MainActor
    static func preflightWarnings() -> [String] {
        var warnings: [String] = []
        if isLowPowerModeEnabled() {
            warnings.append("Low Power Mode is on; turn it off for comparable runs.")
        }
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal != .nominal {
            warnings.append(
                "Thermal state is \(thermalStateName(thermal)); wait for cool-down."
            )
        }
        let battery = batteryInfo()
        if let level = battery.level, level < 0.2, !battery.charging {
            warnings.append("Battery is below 20% and not charging.")
        }
        #if os(iOS)
            let windowScenes = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
            let activeScene =
                windowScenes.first { $0.activationState == .foregroundActive }
                ?? windowScenes.first
            if let brightness = activeScene?.screen.brightness, brightness < 0.99 {
                warnings.append(
                    String(
                        format: "Screen brightness is %.0f%%; keep it fixed across runs.",
                        brightness * 100
                    )
                )
            }
        #endif
        return warnings
    }
}
