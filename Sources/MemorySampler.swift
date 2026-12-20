import Foundation
import Darwin

enum MemorySampler {
    static let totalMemory: UInt64 = {
        var size: UInt64 = 0
        var len = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &size, &len, nil, 0)
        return size
    }()

    static func sample() -> MemoryReading? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }
        let used = memoryUsedBytes(
            active: UInt64(stats.active_count),
            inactive: UInt64(stats.inactive_count),
            speculative: UInt64(stats.speculative_count),
            wire: UInt64(stats.wire_count),
            compressor: UInt64(stats.compressor_page_count),
            purgeable: UInt64(stats.purgeable_count),
            external: UInt64(stats.external_page_count),
            pageSize: UInt64(pageSize)
        )
        return MemoryReading(used: used, total: totalMemory)
    }

    static func memoryUsedBytes(active: UInt64, inactive: UInt64, speculative: UInt64, wire: UInt64, compressor: UInt64, purgeable: UInt64, external: UInt64, pageSize: UInt64) -> UInt64 {
        let positive = active + inactive + speculative + wire + compressor
        let negative = purgeable + external
        let pages = positive > negative ? positive - negative : 0
        return pages * pageSize
    }
}
