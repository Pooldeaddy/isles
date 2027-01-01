// Estado de la batería mediante IOKit Power Sources (notificaciones, sin sondeo).
import Foundation
import IOKit.ps

@MainActor
final class ServicioBateria: ObservableObject {
    @Published private(set) var nivel = 100
    @Published private(set) var cargando = false
    @Published private(set) var conectado = false
    @Published private(set) var tieneBateria = false

    var alCambiarConexion: ((Bool, Int) -> Void)?
    var alBajar: ((Int) -> Void)?
    var alCompletar: (() -> Void)?

    private var fuente: CFRunLoopSource?
    private var primeraLectura = true

    init() {
        let contexto = Unmanaged.passUnretained(self).toOpaque()
        let retrollamada: IOPowerSourceCallbackType = { contexto in
            guard let contexto else { return }
            let servicio = Unmanaged<ServicioBateria>.fromOpaque(contexto).takeUnretainedValue()
            MainActor.assumeIsolated { servicio.leer() }
        }
        if let f = IOPSNotificationCreateRunLoopSource(retrollamada, contexto)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), f, .defaultMode)
            fuente = f
        }
        leer()
    }

    func leer() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let lista = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }

        for ps in lista {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }

            let actual = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximo = max(d[kIOPSMaxCapacityKey] as? Int ?? 100, 1)
            let nuevoNivel = Int((Double(actual) / Double(maximo) * 100).rounded())
            let nuevoConectado = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let nuevoCargando = d[kIOPSIsChargingKey] as? Bool ?? false

            if !primeraLectura {
                if nuevoConectado != conectado { alCambiarConexion?(nuevoConectado, nuevoNivel) }
                if !nuevoConectado, [20, 10, 5].contains(nuevoNivel), nuevoNivel < nivel { alBajar?(nuevoNivel) }
                if nuevoConectado, nuevoNivel == 100, nivel < 100 { alCompletar?() }
            }
            tieneBateria = true
            nivel = nuevoNivel
            conectado = nuevoConectado
            cargando = nuevoCargando
        }
        primeraLectura = false
    }

    var simbolo: String {
        if cargando { return "battery.100.bolt" }
        switch nivel {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}
