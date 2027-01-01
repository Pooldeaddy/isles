import AudioToolbox
import Foundation
import Observation

/// Por dónde suena el Mac y a qué volumen. macOS avisa de cada cambio, así que no hay que preguntar.
@Observable
final class AudioOutput {
    struct Device: Identifiable, Equatable {
        let id: AudioObjectID
        let name: String
        let transport: UInt32

        var symbol: String {
            switch transport {
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "headphones"
            case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: "display"
            case kAudioDeviceTransportTypeAirPlay: "airplay.audio"
            case kAudioDeviceTransportTypeBuiltIn: "macmini"
            case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual: "waveform"
            default: "hifispeaker"
            }
        }
    }

    private(set) var devices: [Device] = []
    private(set) var current: Device?
    /// `nil` si esta salida no se regula desde el Mac.
    private(set) var volume: Double?
    private(set) var isMuted = false

    @ObservationIgnored private var listeners: [(object: AudioObjectID, address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    @ObservationIgnored private var isRunning = false

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let defaultOutput = address(kAudioHardwarePropertyDefaultOutputDevice)
    private static let allDevices = address(kAudioHardwarePropertyDevices)
    private static let mainVolume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
    private static let mute = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)

    func start() {
        guard !isRunning else { return }
        isRunning = true
        reload()
    }

    func stop() {
        isRunning = false
        for var listener in listeners { AudioObjectRemovePropertyListenerBlock(listener.object, &listener.address, .main, listener.block) }
        listeners = []
    }

    func setVolume(_ new: Double) {
        guard let current, volume != nil else { return }
        volume = min(max(new, 0), 1)
        Self.write(current.id, Self.mainVolume, Float32(volume ?? 0))
        if new > 0, isMuted { setMuted(false) }
    }

    func setMuted(_ muted: Bool) {
        // También para la acción rápida, aunque no haya ningún widget de sonido.
        guard let device = current?.id ?? Self.read(Self.system, Self.defaultOutput, AudioObjectID(0)) else { return }
        Self.write(device, Self.mute, UInt32(muted ? 1 : 0))
        isMuted = muted
    }

    func toggleMuted() {
        let device = current?.id ?? Self.read(Self.system, Self.defaultOutput, AudioObjectID(0))
        setMuted((device.flatMap { Self.read($0, Self.mute, UInt32(0)) } ?? 0) == 0)
    }

    func use(_ device: Device) { Self.write(Self.system, Self.defaultOutput, device.id) }

    /// Vuelve a mirar todo, y escucha a la salida que haya ahora.
    private func reload() {
        guard isRunning else { return }
        stop()
        isRunning = true
        devices = Self.outputs()
        let id = Self.read(Self.system, Self.defaultOutput, AudioObjectID(0))
        current = devices.first { $0.id == id } ?? id.flatMap(Self.device)
        listen(Self.system, Self.defaultOutput) { $0.reload() }
        listen(Self.system, Self.allDevices) { $0.reload() }
        if let current {
            listen(current.id, Self.mainVolume) { $0.readLevel() }
            listen(current.id, Self.mute) { $0.readLevel() }
        }
        readLevel()
    }

    private func readLevel() {
        volume = current.flatMap { Self.read($0.id, Self.mainVolume, Float32(0)) }.map(Double.init)
        isMuted = current.flatMap { Self.read($0.id, Self.mute, UInt32(0)) } == 1
    }

    private func listen(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ action: @escaping @MainActor @Sendable (AudioOutput) -> Void) {
        var address = address
        guard AudioObjectHasProperty(object, &address) else { return }
        let block: AudioObjectPropertyListenerBlock = { @Sendable [weak self] _, _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        if AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr { listeners.append((object, address, block)) }
    }

    // MARK: Core Audio

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<Value>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: Value) -> Value? {
        var address = address, value = initial, size = UInt32(MemoryLayout<Value>.size)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    private static func write<Value>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: Value) {
        var address = address, value = value
        guard AudioObjectHasProperty(object, &address) else { return }
        _ = withUnsafePointer(to: &value) { AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<Value>.size), $0) }
    }

    private static func outputs() -> [Device] {
        var address = allDevices, size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var streams = self.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr, size > 0 else { return false }
            // Las que macOS no ofrece como salida, como las internas de otras apps.
            return read(id, self.address(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput), UInt32(0)) != 0
                && read(id, self.address(kAudioDevicePropertyIsHidden), UInt32(0)) != 1
        }.compactMap(device)
    }

    private static func device(_ id: AudioObjectID) -> Device? {
        guard let name = read(id, address(kAudioObjectPropertyName), nil as Unmanaged<CFString>?), let name else { return nil }
        return Device(id: id, name: name.takeRetainedValue() as String, transport: read(id, address(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0)
    }
}
