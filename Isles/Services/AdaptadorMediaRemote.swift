// Puente con `mediaremote-adapter` (BSD‑3, © Jonas van den Berg) para leer «En reproducción»
// de CUALQUIER app (Safari, Chrome, Spotify, Música, Podcasts, VLC…).
//
// Contexto: desde macOS 15.4 el framework privado MediaRemote solo responde a procesos de Apple.
// `/usr/bin/perl` lo es, así que el adaptador carga nuestro MediaRemoteAdapter.framework dentro de
// Perl y nos devuelve el estado como JSON, una línea por cambio. Es la misma técnica que usa
// Dynamic Notch. Si Apple la cierra en el futuro, Isla vuelve sola a la vía AppleScript.
import Foundation

/// Estado normalizado que entrega el adaptador.
nonisolated struct EstadoAdaptador {
    var titulo: String
    var artista: String
    var album: String
    var duracion: Double          // segundos
    var transcurrido: Double      // segundos, medidos en `marcaTiempo`
    var marcaTiempo: Date
    var reproduciendo: Bool
    var bundleApp: String?
    var caratula: Data?
}

/// Comandos MRCommand de MediaRemote (los que usamos).
nonisolated enum OrdenMediaRemote: Int {
    case reproducir = 0, pausar = 1, alternar = 2, detener = 3, siguiente = 4, anterior = 5
}

nonisolated final class AdaptadorMediaRemote: @unchecked Sendable {
    private let script: URL
    private let framework: URL
    private let clientePrueba: URL?

    private var proceso: Process?
    private var bufer = Data()
    private var estadoCrudo: [String: Any] = [:]
    private var reintentos = 0
    private var detenido = false
    private let cola = DispatchQueue(label: "isla.adaptador")

    /// Se llama en el hilo principal con cada cambio (nil = no suena nada).
    var alCambiar: (@MainActor (EstadoAdaptador?) -> Void)?
    /// Se llama en el hilo principal si el adaptador deja de funcionar de forma definitiva.
    var alFallar: (@MainActor () -> Void)?

    // MARK: Localización de los recursos

    /// Busca el script y el framework dentro de Isles.app o, al desarrollar, en `.build/adapter`.
    static func localizar() -> AdaptadorMediaRemote? {
        let fm = FileManager.default
        var candidatos: [(script: URL, framework: URL, cliente: URL?)] = []

        if let recursos = Bundle.main.resourceURL, let marcos = Bundle.main.privateFrameworksURL {
            candidatos.append((recursos.appending(path: "mediaremote-adapter.pl"),
                               marcos.appending(path: "MediaRemoteAdapter.framework"),
                               recursos.appending(path: "MediaRemoteAdapterTestClient")))
        }
        // Desarrollo: <paquete>/.build/debug/Isla → <paquete>/.build/adapter
        let ejecutable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        var carpeta = ejecutable.deletingLastPathComponent()
        for _ in 0..<4 {
            let adapter = carpeta.appending(path: "adapter")
            if fm.fileExists(atPath: adapter.path) {
                let paquete = adapter.deletingLastPathComponent().deletingLastPathComponent()
                candidatos.append((paquete.appending(path: "Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl"),
                                   adapter.appending(path: "MediaRemoteAdapter.framework"),
                                   adapter.appending(path: "MediaRemoteAdapterTestClient")))
                break
            }
            carpeta = carpeta.deletingLastPathComponent()
        }

        guard let c = candidatos.first(where: { fm.fileExists(atPath: $0.script.path) && fm.fileExists(atPath: $0.framework.path) })
        else { return nil }
        return AdaptadorMediaRemote(script: c.script, framework: c.framework,
                                    clientePrueba: c.cliente.flatMap { fm.isExecutableFile(atPath: $0.path) ? $0 : nil })
    }

    private init(script: URL, framework: URL, clientePrueba: URL?) {
        self.script = script
        self.framework = framework
        self.clientePrueba = clientePrueba
    }

    // MARK: Comprobación

    /// Comprueba que macOS deja usar MediaRemote por esta vía (código de salida 0).
    func comprobar() async -> Bool {
        guard let clientePrueba else { return true }   // sin cliente de prueba, lo intentamos igualmente
        return await withCheckedContinuation { continuacion in
            let p = crearProceso(["test"], cliente: clientePrueba)
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { continuacion.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch { continuacion.resume(returning: false) }
        }
    }

    // MARK: Flujo de datos

    func iniciar() {
        cola.async { self.lanzarFlujo() }
    }

    func detener() {
        cola.async {
            self.detenido = true
            self.proceso?.terminate()
            self.proceso = nil
        }
    }

    /// Al salir de la app: espera a que el proceso auxiliar reciba la orden, para que no quede huérfano.
    func detenerAlSalir() {
        cola.sync {
            detenido = true
            proceso?.terminate()
            proceso = nil
        }
    }

    private func lanzarFlujo() {
        guard !detenido else { return }
        let p = crearProceso(["stream", "--micros", "--debounce=80"])
        let salida = Pipe()
        p.standardOutput = salida
        p.standardError = FileHandle.nullDevice

        salida.fileHandleForReading.readabilityHandler = { [weak self] manejador in
            let datos = manejador.availableData
            guard !datos.isEmpty else { return }
            self?.cola.async { self?.recibir(datos) }
        }
        p.terminationHandler = { [weak self] _ in
            salida.fileHandleForReading.readabilityHandler = nil
            self?.cola.async { self?.alTerminarFlujo() }
        }
        do {
            try p.run()
            proceso = p
        } catch {
            alTerminarFlujo()
        }
    }

    /// Si el proceso muere, lo relanzamos con espera creciente; tras 5 fallos seguidos, nos rendimos.
    private func alTerminarFlujo() {
        guard !detenido else { return }
        reintentos += 1
        if reintentos > 5 {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.alFallar?() } }
            return
        }
        cola.asyncAfter(deadline: .now() + Double(reintentos * reintentos)) { self.lanzarFlujo() }
    }

    private func recibir(_ datos: Data) {
        bufer.append(datos)
        while let fin = bufer.firstIndex(of: 0x0A) {
            let linea = bufer[bufer.startIndex..<fin]
            bufer.removeSubrange(bufer.startIndex...fin)
            procesar(linea)
        }
    }

    private func procesar(_ linea: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: linea) as? [String: Any],
              let carga = json["payload"] as? [String: Any] else { return }
        reintentos = 0

        if json["diff"] as? Bool == true {
            for (clave, valor) in carga {
                if valor is NSNull { estadoCrudo.removeValue(forKey: clave) } else { estadoCrudo[clave] = valor }
            }
        } else {
            estadoCrudo = carga
        }

        let estado = normalizar(estadoCrudo)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.alCambiar?(estado) } }
    }

    private func normalizar(_ d: [String: Any]) -> EstadoAdaptador? {
        guard let titulo = d["title"] as? String, !titulo.isEmpty else { return nil }
        func segundos(_ clave: String) -> Double { ((d[clave] as? NSNumber)?.doubleValue ?? 0) / 1_000_000 }
        let marca = (d["timestampEpochMicros"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1_000_000) } ?? Date()
        return EstadoAdaptador(
            titulo: titulo,
            artista: d["artist"] as? String ?? "",
            album: d["album"] as? String ?? "",
            duracion: segundos("durationMicros"),
            transcurrido: segundos("elapsedTimeMicros"),
            marcaTiempo: marca,
            reproduciendo: d["playing"] as? Bool ?? false,
            bundleApp: (d["parentApplicationBundleIdentifier"] as? String) ?? (d["bundleIdentifier"] as? String),
            caratula: (d["artworkData"] as? String).flatMap { Data(base64Encoded: $0) }
        )
    }

    // MARK: Órdenes

    func enviar(_ orden: OrdenMediaRemote) { ejecutarSuelto(["send", String(orden.rawValue)]) }

    func buscar(a segundos: Double) { ejecutarSuelto(["seek", String(Int64(max(segundos, 0) * 1_000_000))]) }

    private func ejecutarSuelto(_ argumentos: [String]) {
        let p = crearProceso(argumentos)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    private func crearProceso(_ argumentos: [String], cliente: URL? = nil) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        var args = [script.path, framework.path]
        if let cliente { args.append(cliente.path) }
        p.arguments = args + argumentos
        return p
    }
}
