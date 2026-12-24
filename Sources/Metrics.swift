import Darwin
import Foundation

struct SystemSample {
    let cpu: Double?
    let memoryUsed: UInt64?
    let memoryTotal: UInt64
    let date: Date
    var memoryPercent: Double? {
        guard let memoryUsed, memoryTotal > 0 else { return nil }
        return Double(memoryUsed) / Double(memoryTotal)
    }
}

final class SystemSampler {
    private var prior: [UInt32]?

    func sample() -> SystemSample {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        var ticks = host_cpu_load_info_data_t()
        var cpuCount = mach_msg_type_number_t(MemoryLayout.size(ofValue: ticks) / MemoryLayout<integer_t>.size)
        let cpuResult = withUnsafeMutablePointer(to: &ticks) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(cpuCount)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &cpuCount)
            }
        }
        var cpu: Double?
        if cpuResult == KERN_SUCCESS {
            let values = [ticks.cpu_ticks.0, ticks.cpu_ticks.1, ticks.cpu_ticks.2, ticks.cpu_ticks.3]
            if let prior {
                let deltas = zip(values, prior).map { UInt64($0 &- $1) }
                let total = deltas.reduce(0, +)
                if total > 0 { cpu = Double(total - deltas[Int(CPU_STATE_IDLE)]) / Double(total) }
            }
            prior = values
        }

        var memory = vm_statistics64_data_t()
        var memoryCount = mach_msg_type_number_t(MemoryLayout.size(ofValue: memory) / MemoryLayout<integer_t>.size)
        let memResult = withUnsafeMutablePointer(to: &memory) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(memoryCount)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &memoryCount)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        var used: UInt64?
        if memResult == KERN_SUCCESS {
            let resident = UInt64(memory.internal_page_count) + UInt64(memory.wire_count)
                + UInt64(memory.compressor_page_count)
            let purgeable = UInt64(memory.purgeable_count)
            used = min(total, (resident > purgeable ? resident - purgeable : 0) * UInt64(vm_kernel_page_size))
        }
        return .init(cpu: cpu, memoryUsed: used, memoryTotal: total, date: .now)
    }
}
