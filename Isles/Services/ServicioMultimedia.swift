// «En reproducción»: estado publicado para la interfaz y controles de reproducción.
//
// Dos fuentes, elegidas automáticamente:
//  1. MediaRemote mediante `mediaremote-adapter` → cualquier app (navegadores incluidos).
//  2. AppleScript sobre Música y Spotify → plan B público y estable si la 1 no está disponible,
//     si macOS la bloquea o si el usuario la desactiva en Ajustes.
import AppKit

struct Pista: Equatable {
    var titulo: String
    var artista: String
    var album: String
    var duracion: Double      // segundos
}

enum FuenteMultimedia: Equatable {
    case ninguna, mediaRemote, appleScript

    var descripcion: String {
        switch self {
        case .ninguna: "Comprobando…"
        case .mediaRemote: "Todas las apps (MediaRemote)"
        case .appleScript: "Solo Música y Spotify (AppleScript)"
        }
    }
}

/// Reproductores que la vía AppleScript sabe controlar.
enum ReproductorScript: String, CaseIterable {
    case spotify = "com.spotify.client"
    case musica = "com.apple.Music"

    var notificacion: String { self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo" }
    var estaAbierto: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty }
}

@MainActor
final class ServicioMultimedia: ObservableObject {
    @Published private(set) var pista: Pista?
    @Published private(set) var reproduciendo = false
    @Published private(set) var caratula: NSImage?
    @Published private(set) var bundleApp: String? {
        didSet { if bundleApp != oldValue { iconoApp = icono(de: bundleApp) } }
    }
    private var iconoApp: NSImage?
    @Published private(set) var posicionBase: Double = 0
    @Published private(set) var fechaBase = Date()
    @Published private(set) var fuente: FuenteMultimedia = .ninguna

    /// Se llama cuando empieza a sonar una canción distinta.
    var alCambiarPista: ((Pista, NSImage?) -> Void)?

    private var adaptador: AdaptadorMediaRemote?
    private var scripts: [String: NSAppleScript] = [:]
    private var sondeo: Timer?
    private var urlCaratulaSpotify: String?
    private var ultimaCaratula: Data?
    private var avisoPendiente: Task<Void, Never>?
    private var observadores: [NSObjectProtocol] = []

    var activo = false {
        didSet {
            guard activo != oldValue else { return }
            if activo { Task { await elegirFuente() } } else { pararFuentes(); aplicar(nil) }
        }
    }

    /// Nombre legible de la app que está sonando («Safari», «Spotify»…).
    var nombreApp: String? {
        guard let bundleApp, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleApp) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// La carátula o, si la app no la ofrece, el icono de la propia app.
    var imagen: NSImage? { caratula ?? iconoApp }

    private func icono(de bundle: String?) -> NSImage? {
        guard let bundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    /// Posición actual estimada sin preguntar al reproductor cada segundo.
    func posicion(en fecha: Date = Date()) -> Double {
        guard let pista else { return 0 }
        let p = reproduciendo ? posicionBase + fecha.timeIntervalSince(fechaBase) : posicionBase
        return pista.duracion > 0 ? min(max(p, 0), pista.duracion) : max(p, 0)
    }

    func cerrar() { adaptador?.detenerAlSalir() }

    // MARK: Elección de fuente

    /// Vuelve a elegir fuente (p. ej. al cambiar el ajuste).
    func elegirFuente() async {
        pararFuentes()
        guard activo else { return }
        if Ajuste.bool(Ajuste.usarMediaRemote), let candidato = AdaptadorMediaRemote.localizar(), await candidato.comprobar() {
            // Mientras se comprobaba pueden haberlo parado, o haber elegido otra vez.
            guard activo, adaptador == nil else { return }
            usarAdaptador(candidato)
        } else if activo, fuente == .ninguna {
            usarAppleScript()
        }
    }

    private func pararFuentes() {
        adaptador?.detener()
        adaptador = nil
        sondeo?.invalidate()
        sondeo = nil
        observadores.forEach(DistributedNotificationCenter.default().removeObserver)
        observadores.removeAll()
        fuente = .ninguna
    }

    private func usarAdaptador(_ a: AdaptadorMediaRemote) {
        fuente = .mediaRemote
        adaptador = a
        a.alCambiar = { [weak self] estado in if self?.activo == true { self?.aplicar(estado) } }
        a.alFallar = { [weak self] in if self?.activo == true { self?.usarAppleScript() } }
        a.iniciar()
    }

    private func usarAppleScript() {
        adaptador?.detener()
        adaptador = nil
        fuente = .appleScript
        for reproductor in ReproductorScript.allCases {
            let token = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(reproductor.notificacion), object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { if self?.fuente == .appleScript { self?.actualizarPorScript() } }
            }
            observadores.append(token)
        }
        sondeo = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.actualizarPorScript() }
        }
        actualizarPorScript()
    }

    // MARK: Fuente 1 · MediaRemote

    private func aplicar(_ estado: EstadoAdaptador?) {
        guard let estado else {
            pista = nil; reproduciendo = false; caratula = nil; bundleApp = nil; ultimaCaratula = nil
            return
        }
        let nueva = Pista(titulo: estado.titulo, artista: estado.artista, album: estado.album, duracion: estado.duracion)
        let cambio = nueva.titulo != pista?.titulo || nueva.artista != pista?.artista

        reproduciendo = estado.reproduciendo
        bundleApp = estado.bundleApp
        posicionBase = estado.transcurrido
        fechaBase = estado.marcaTiempo
        pista = nueva

        let llegaCaratula = estado.caratula != ultimaCaratula
        if llegaCaratula {
            ultimaCaratula = estado.caratula
            caratula = estado.caratula.flatMap(NSImage.init(data:))
        }
        if cambio, reproduciendo {
            avisoPendiente?.cancel()
            // La carátula suele llegar un instante después del título: se le da un margen antes de avisar.
            avisoPendiente = Task { [weak self] in
                if !llegaCaratula || estado.caratula == nil { try? await Task.sleep(for: .milliseconds(900)) }
                guard !Task.isCancelled, let self, self.pista == nueva else { return }
                self.alCambiarPista?(nueva, self.imagen)
            }
        }
    }

    // MARK: Fuente 2 · AppleScript (Música y Spotify)

    func actualizarPorScript() {
        // Prioridad: el que esté sonando; si ninguno suena, el que esté en pausa.
        var mejor: (ReproductorScript, NSAppleEventDescriptor)?
        for r in ReproductorScript.allCases where r.estaAbierto {
            guard let d = leerEstado(de: r) else { continue }
            if d.atIndex(1)?.stringValue == "playing" { mejor = (r, d); break }
            if mejor == nil, d.atIndex(1)?.stringValue == "paused" { mejor = (r, d) }
        }
        guard let (r, d) = mejor, d.numberOfItems >= 6 else {
            if pista != nil { pista = nil; reproduciendo = false; caratula = nil; bundleApp = nil }
            return
        }

        let nueva = Pista(
            titulo: d.atIndex(2)?.stringValue ?? "Sin título",
            artista: d.atIndex(3)?.stringValue ?? "",
            album: d.atIndex(4)?.stringValue ?? "",
            duracion: d.atIndex(5)?.doubleValue ?? 0
        )
        let cambio = nueva != pista || r.rawValue != bundleApp
        bundleApp = r.rawValue
        reproduciendo = d.atIndex(1)?.stringValue == "playing"
        posicionBase = d.atIndex(6)?.doubleValue ?? 0
        fechaBase = Date()

        if cambio {
            pista = nueva
            cargarCaratula(de: r, descriptor: d, pista: nueva)
        }
    }

    private func leerEstado(de r: ReproductorScript) -> NSAppleEventDescriptor? {
        switch r {
        case .spotify:
            ejecutar("""
            tell application id "com.spotify.client"
                if player state is stopped then return {"stopped"}
                set t to current track
                return {(player state as string), name of t, artist of t, album of t, (duration of t) / 1000, player position, artwork url of t}
            end tell
            """)
        case .musica:
            ejecutar("""
            tell application id "com.apple.Music"
                if player state is stopped then return {"stopped"}
                set t to current track
                return {(player state as string), name of t, artist of t, album of t, duration of t, player position}
            end tell
            """)
        }
    }

    private func cargarCaratula(de r: ReproductorScript, descriptor d: NSAppleEventDescriptor, pista nueva: Pista) {
        switch r {
        case .spotify:
            guard let enlace = d.atIndex(7)?.stringValue, let url = URL(string: enlace) else {
                caratula = nil; avisarCambio(nueva); return
            }
            urlCaratulaSpotify = enlace
            Task {
                let datos = try? await URLSession.shared.data(from: url).0
                guard self.urlCaratulaSpotify == enlace else { return }
                self.caratula = datos.flatMap(NSImage.init(data:))
                self.avisarCambio(nueva)
            }
        case .musica:
            caratula = ejecutar("""
            tell application id "com.apple.Music"
                try
                    return raw data of artwork 1 of current track
                end try
            end tell
            """).flatMap { NSImage(data: $0.data) }
            avisarCambio(nueva)
        }
    }

    private func avisarCambio(_ nueva: Pista) {
        if reproduciendo { alCambiarPista?(nueva, caratula) }
    }

    private func ejecutar(_ fuente: String) -> NSAppleEventDescriptor? {
        let script = scripts[fuente] ?? {
            let s = NSAppleScript(source: fuente)!
            scripts[fuente] = s
            return s
        }()
        var error: NSDictionary?
        let resultado = script.executeAndReturnError(&error)
        return error == nil ? resultado : nil
    }

    // MARK: Controles

    func alternarReproduccion() {
        if let adaptador { adaptador.enviar(.alternar) } else { mandarScript("playpause") }
        // Respuesta inmediata en la interfaz; la fuente confirma el estado real enseguida.
        posicionBase = posicion()
        fechaBase = Date()
        reproduciendo.toggle()
    }

    func siguiente() { if let adaptador { adaptador.enviar(.siguiente) } else { mandarScript("next track") } }
    func anterior() { if let adaptador { adaptador.enviar(.anterior) } else { mandarScript("previous track") } }

    func buscar(a segundos: Double) {
        if let adaptador {
            adaptador.buscar(a: segundos)
        } else {
            mandarScript("set player position to \(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), segundos))")
        }
        posicionBase = segundos
        fechaBase = Date()
    }

    func abrirReproductor() {
        guard let bundleApp, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleApp) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func mandarScript(_ orden: String) {
        guard let bundleApp, let r = ReproductorScript(rawValue: bundleApp), r.estaAbierto else { return }
        _ = ejecutar("tell application id \"\(r.rawValue)\" to \(orden)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated { self?.actualizarPorScript() }
        }
    }
}
