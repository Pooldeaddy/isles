import Foundation
import IOKit
import Observation

/// La batería de ratones, teclados y auriculares, si la comunican a macOS.
@Observable
final class Accessories {
    struct Device: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let level: Int
        let kind: String

        var symbol: String {
            let text = (kind + " " + name).lowercased()
            for (word, symbol) in [("airpods", "airpods"), ("head", "headphones"), ("auric", "headphones"), ("mouse", "magicmouse"), ("ratón", "magicmouse"),
                                   ("trackpad", "rectangle.and.hand.point.up.left"), ("keyboard", "keyboard"), ("teclado", "keyboard"), ("game", "gamecontroller"), ("speaker", "hifispeaker")] where text.contains(word) {
                return symbol
            }
            return "dot.radiowaves.left.and.right"
        }
    }

    private(set) var devices: [Device] = []
    @ObservationIgnored private var polling: Task<Void, Never>?

    func start() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                let report = await Shell.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"])
                guard let self, !Task.isCancelled else { return }
                let found = Self.merged(Self.registry(), Self.parse(Data(report.output.utf8)))
                if found != devices { devices = found }
                try? await Task.sleep(for: .seconds(300), tolerance: .seconds(30))
            }
        }
    }

    func stop() {
        polling?.cancel()
        polling = nil
    }

    func refresh() {
        guard polling != nil else { return }
        stop()
        start()
    }

    static func merged(_ first: [Device], _ second: [Device]) -> [Device] {
        let known = Set(first.map(\.name))
        return (first + second.filter { !known.contains($0.name) }).sorted { $0.level < $1.level }
    }

    /// Los de Apple lo dejan en el registro del sistema.
    private static func registry() -> [Device] {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [Device] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            func read(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            if let level = read("BatteryPercent") as? Int, let name = read("Product") as? String { found.append(Device(name: name, level: level, kind: name)) }
            IOObjectRelease(service)
        }
        return found
    }

    static func parse(_ data: Data) -> [Device] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let parts = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        return parts.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }.flatMap { $0 }.compactMap { name, value in
            guard let info = value as? [String: Any] else { return nil }
            // En unos auriculares cuenta el que antes se va a apagar; el estuche, no.
            let levels = ["device_batteryLevelMain", "device_batteryLevelLeft", "device_batteryLevelRight"]
                .compactMap { (info[$0] as? String).flatMap { Int($0.filter(\.isNumber)) } }
            guard let level = levels.min() else { return nil }
            return Device(name: name, level: level, kind: info["device_minorType"] as? String ?? "")
        }
    }
}
