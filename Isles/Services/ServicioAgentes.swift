// Agentes de programación: publica las sesiones de Claude Code y Codex y avisa cuando terminan
// o cuando necesitan una respuesta.
import AppKit

@MainActor
final class ServicioAgentes: ObservableObject {
    @Published private(set) var sesiones: [SesionAgente] = []

    var alTerminar: ((SesionAgente) -> Void)?
    var alEsperar: ((SesionAgente) -> Void)?

    private let lector: LectorAgentes
    private let cola = DispatchQueue(label: "app.isla.agentes", qos: .utility)
    private var reloj: Timer?
    private var leyendo = false
    private var primeraLectura = true
    private var enMarcha = Set<String>()          // sesiones con un turno sin terminar
    private var posibleFin = Set<String>()        // vistas libres una vez, a falta de confirmar

    init() {
        // `--carpeta-claude=` y `--carpeta-codex=` permiten probar con datos de ejemplo.
        func carpeta(_ nombre: String) -> URL? {
            CommandLine.arguments.first { $0.hasPrefix("--\(nombre)=") }
                .map { URL(fileURLWithPath: String($0.dropFirst(nombre.count + 3))) }
        }
        lector = LectorAgentes(claude: carpeta("carpeta-claude"), codex: carpeta("carpeta-codex"))
    }

    /// Solo lee el disco mientras algún módulo lo necesita.
    var activo = false {
        didSet {
            guard activo != oldValue else { return }
            reloj?.invalidate()
            reloj = nil
            primeraLectura = true
            guard activo else { sesiones = []; return }
            reloj = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.actualizar() }
            }
            actualizar()
        }
    }

    var trabajando: [SesionAgente] { sesiones.filter { $0.estado == .trabajando } }
    var esperando: [SesionAgente] { sesiones.filter { $0.estado == .esperando } }
    var activas: [SesionAgente] { sesiones.filter { $0.estado != .libre } }
    var tokensEnCurso: Int { activas.reduce(0) { $0 + $1.tokensTurno } }

    /// Trae al frente la app de Claude (las sesiones de terminal no dicen en qué ventana están).
    func abrir(_ sesion: SesionAgente) {
        guard sesion.esAppClaude,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first
        else { return }
        app.activate()
    }

    private func actualizar() {
        guard !leyendo else { return }
        leyendo = true
        let lector = lector
        cola.async {
            let nuevas = lector.leer()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.recibir(nuevas) } }
        }
    }

    private func recibir(_ nuevas: [SesionAgente]) {
        leyendo = false
        guard activo else { return }
        let anteriores = Dictionary(sesiones.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if nuevas != sesiones { sesiones = nuevas }

        if primeraLectura {
            primeraLectura = false
            enMarcha = Set(nuevas.filter { $0.estado != .libre }.map(\.id))
            posibleFin = []
            return
        }
        for s in nuevas {
            if s.estado != .libre {
                enMarcha.insert(s.id)
                posibleFin.remove(s.id)
                if s.estado == .esperando, anteriores[s.id]?.estado != .esperando { alEsperar?(s) }
            } else if enMarcha.contains(s.id) {
                // Se confirma en la segunda lectura para no avisar por un parpadeo entre dos turnos.
                if posibleFin.remove(s.id) != nil {
                    enMarcha.remove(s.id)
                    alTerminar?(s)
                } else {
                    posibleFin.insert(s.id)
                }
            }
        }
        let vivas = Set(nuevas.map(\.id))
        enMarcha.formIntersection(vivas)
        posibleFin.formIntersection(vivas)
    }
}

/// «950», «12,4k», «1,2 M»
func formatearTokens(_ n: Int) -> String {
    func f(_ v: Double, _ sufijo: String) -> String {
        v.formatted(.number.locale(localeEspanol).precision(.fractionLength(v < 100 ? 0...1 : 0...0))) + sufijo
    }
    if n < 1000 { return "\(n)" }
    if n < 999_500 { return f(Double(n) / 1000, "k") }
    return f(Double(n) / 1_000_000, " M")
}
