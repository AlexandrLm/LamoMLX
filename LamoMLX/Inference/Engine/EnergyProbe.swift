import Foundation

#if canImport(Darwin)
    import Darwin
#endif

#if os(iOS)
    import UIKit
#endif

/// One reading taken from the system. `processEnergyNanojoules` is a
/// cumulative counter since process launch; it is nil when the platform does
/// not expose it (or the kernel call is refused).
struct EnergySnapshot {
    let processEnergyNanojoules: UInt64?
    let batteryLevel: Double?
    let thermalState: ProcessInfo.ThermalState
}

/// Energy and battery change measured across one model answer.
struct TurnEnergy {
    let joules: Double?
    let batteryDeltaPoints: Double?
    let thermalState: ProcessInfo.ThermalState
}

/// Reads Darwin's per-process power counter and, on iPhone, the battery level.
/// `task_energy` is documented by the SDK but not by a friendly API; when it is
/// unavailable the UI falls back to battery and thermal state instead of
/// inventing a number.
@MainActor
enum EnergyProbe {
    static func snapshot() -> EnergySnapshot {
        EnergySnapshot(
            processEnergyNanojoules: processEnergyNanojoules(),
            batteryLevel: batteryLevel(),
            thermalState: ProcessInfo.processInfo.thermalState
        )
    }

    static func turnEnergy(since start: EnergySnapshot) -> TurnEnergy {
        let end = snapshot()

        var joules: Double?
        if let first = start.processEnergyNanojoules,
            let last = end.processEnergyNanojoules,
            last >= first
        {
            // The kernel reports the counter in nanojoules.
            joules = Double(last - first) / 1_000_000_000
        }

        var batteryDelta: Double?
        if let first = start.batteryLevel, let last = end.batteryLevel {
            batteryDelta = (last - first) * 100
        }

        return TurnEnergy(
            joules: joules,
            batteryDeltaPoints: batteryDelta,
            thermalState: end.thermalState
        )
    }

    private static func processEnergyNanojoules() -> UInt64? {
        #if arch(arm64)
            var info = task_power_info_v2_data_t()
            var count = mach_msg_type_number_t(
                MemoryLayout<task_power_info_v2_data_t>.stride
                    / MemoryLayout<natural_t>.stride
            )

            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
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

    private static func batteryLevel() -> Double? {
        #if os(iOS)
            let device = UIDevice.current
            let wasEnabled = device.isBatteryMonitoringEnabled
            device.isBatteryMonitoringEnabled = true
            defer { device.isBatteryMonitoringEnabled = wasEnabled }
            let level = Double(device.batteryLevel)
            return level >= 0 ? level : nil
        #else
            return nil
        #endif
    }
}
