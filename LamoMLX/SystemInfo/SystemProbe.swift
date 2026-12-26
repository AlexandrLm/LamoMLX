import Foundation

#if canImport(Darwin)
    import Darwin
#endif

/// Readings of the process and the device that do not come from MLX.
nonisolated enum SystemProbe {
    /// Free pages and those the system gives up at once: cached files and
    /// purgeable memory. The free list alone is close to zero on any Mac that
    /// has been running for a while.
    static func freeMemory() -> Int? {
        #if canImport(Darwin)
            var stats = vm_statistics64()
            var count = mach_msg_type_number_t(
                MemoryLayout<vm_statistics64_data_t>.stride
                    / MemoryLayout<natural_t>.stride
            )
            let result = withUnsafeMutablePointer(to: &stats) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    host_statistics64(
                        mach_host_self(),
                        HOST_VM_INFO64,
                        $0,
                        &count
                    )
                }
            }
            guard result == KERN_SUCCESS else { return nil }
            let pages =
                Int(stats.free_count) + Int(stats.external_page_count)
                + Int(stats.purgeable_count)
            // `vm_page_size` is a mutable global; `sysconf` is the safe read.
            return pages * sysconf(_SC_PAGESIZE)
        #else
            return nil
        #endif
    }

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
