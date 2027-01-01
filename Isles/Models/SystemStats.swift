import AppKit
import Darwin
import Observation

/// Carga del procesador y memoria en uso. Solo mide mientras las pantallas están encendidas.
@Observable
final class SystemStats {
    private(set) var cpu = 0.0
    private(set) var cpuHistory = Array(repeating: 0.0, count: 30)
    private(set) var memoryUsed: UInt64 = 0
    let memoryTotal = ProcessInfo.processInfo.physicalMemory

    var memoryFraction: Double { Double(memoryUsed) / Double(memoryTotal) }

    @ObservationIgnored private var lastTicks: CPUTicks?
    @ObservationIgnored private var sampling: Task<Void, Never>?

    func start() {
        guard sampling == nil else { return }
        lastTicks = CPUTicks.read()
        sample()
        sampling = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(400))
                guard !Task.isCancelled, let self else { return }
                sample()
            }
        }
    }

    func stop() {
        sampling?.cancel()
        sampling = nil
    }

    private func sample() {
        if let used = Self.readMemoryUsed() { memoryUsed = used }
        guard let now = CPUTicks.read() else { return }
        if let lastTicks, let load = now.load(since: lastTicks) {
            cpu = load
            cpuHistory.removeFirst()
            cpuHistory.append(load)
        }
        lastTicks = now
    }

    /// Lo mismo que «Memoria usada» en Monitor de Actividad: apps + física fija + comprimida.
    private static func readMemoryUsed() -> UInt64? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let app = UInt64(info.internal_page_count) - min(UInt64(info.internal_page_count), UInt64(info.purgeable_count))
        return (app + UInt64(info.wire_count) + UInt64(info.compressor_page_count)) * UInt64(getpagesize())
    }
}

/// Contadores acumulados del kernel. Son de 32 bits y dan la vuelta, por eso se restan con `&-`.
struct CPUTicks {
    var busy: UInt32
    var idle: UInt32

    static func read() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks // user, system, idle, nice
        return CPUTicks(busy: t.0 &+ t.1 &+ t.3, idle: t.2)
    }

    func load(since old: CPUTicks) -> Double? {
        let busy = Double(self.busy &- old.busy), idle = Double(self.idle &- old.idle)
        return busy + idle > 0 ? busy / (busy + idle) : nil
    }
}
