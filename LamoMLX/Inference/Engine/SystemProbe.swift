import Foundation

#if canImport(Darwin)
    import Darwin
#endif

/// Process-level readings that belong neither to MLX nor to the energy API.
nonisolated enum SystemProbe {
    /// Resident memory of this process, not the whole system.
    ///
    /// Returns nil when the kernel refuses the call, so the UI can tell
    /// "unknown" from a real zero.
    static func processFootprint() -> Int? {
        #if canImport(Darwin)
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(
                MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride
            )
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
                }
            }
            guard result == KERN_SUCCESS else { return nil }
            return Int(info.phys_footprint)
        #else
            return nil
        #endif
    }
}
