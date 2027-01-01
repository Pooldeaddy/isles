// Lee del disco qué están haciendo Claude Code y Codex. Todo es local: no se envía nada a ningún sitio
// y no se guarda ni se muestra el texto de las conversaciones.
//
//  · Claude Code: ~/.claude/sessions/<pid>.json (estado de cada sesión abierta) y
//    ~/.claude/projects/<proyecto>/<sesión>.jsonl (tokens y tareas).
//  · Codex: ~/.codex/sessions/AAAA/MM/DD/rollout-*.jsonl (inicio y fin de turno, tokens y plan).
//
// Los registros pueden pesar cientos de megas, así que solo se lee el final y lo que se va añadiendo.
import Foundation
import Darwin

nonisolated enum Agente: String {
    case claude, codex
    var nombre: String { self == .claude ? "Claude Code" : "Codex" }
}

nonisolated enum EstadoAgente: Int {
    case esperando, trabajando, libre      // en orden de importancia
}

nonisolated struct TareaAgente: Equatable {
    enum Estado { case pendiente, enCurso, hecha }
    var texto: String
    var estado: Estado
}

nonisolated struct SesionAgente: Identifiable, Equatable {
    var id: String
    var agente: Agente
    var titulo: String
    var proyecto: String
    var modelo: String = ""
    var estado: EstadoAgente = .libre
    var inicioTurno: Date?
    var ultimaActividad: Date
    /// Tokens que ocupa ahora la conversación en la memoria del modelo.
    var tokensContexto = 0
    /// Tokens generados en el turno actual (o en el último).
    var tokensTurno = 0
    /// El turno empezó antes de lo que se ha podido leer: el recuento es un mínimo.
    var recuentoParcial = false
    var tareas: [TareaAgente] = []
    /// El último turno acabó por sí solo (no porque el usuario lo detuviera).
    var acaboBien = true
    var esAppClaude = false

    var tareasHechas: Int { tareas.filter { $0.estado == .hecha }.count }
    var tareaActual: String? { tareas.first { $0.estado == .enCurso }?.texto }
}

/// Sigue un archivo que crece y devuelve solo las líneas nuevas completas.
nonisolated final class LectorCola {
    let ruta: String
    private let maximo: UInt64
    private var posicion: UInt64 = 0
    private var resto = Data()
    private var descartarPrimera = false
    /// `false` si se ha saltado el principio del archivo.
    private(set) var completo = true

    init(ruta: String, maximo: UInt64) {
        self.ruta = ruta
        self.maximo = maximo
    }

    func nuevasLineas() -> [Data] {
        guard let archivo = FileHandle(forReadingAtPath: ruta) else { return [] }
        defer { try? archivo.close() }
        guard let tamano = try? archivo.seekToEnd() else { return [] }
        if tamano < posicion { posicion = 0; resto = Data() }          // archivo reescrito
        guard tamano > posicion else { return [] }
        if tamano - posicion > maximo {
            posicion = tamano - maximo
            resto = Data()
            descartarPrimera = true
            completo = false
        }
        guard (try? archivo.seek(toOffset: posicion)) != nil,
              let nuevos = try? archivo.read(upToCount: Int(tamano - posicion)) else { return [] }
        posicion += UInt64(nuevos.count)

        var bloque = resto
        bloque.append(nuevos)
        var lineas: [Data] = []
        var inicio = 0
        bloque.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            guard let base = b.baseAddress else { return }
            while inicio < b.count, let fin = memchr(base + inicio, 0x0A, b.count - inicio) {
                let corte = UnsafeRawPointer(fin) - base
                if descartarPrimera { descartarPrimera = false }
                else if corte > inicio { lineas.append(Data(bytes: base + inicio, count: corte - inicio)) }
                inicio = corte + 1
            }
        }
        resto = Data(bloque.dropFirst(inicio))
        return lineas
    }
}

/// Estado que se recuerda de cada sesión entre lecturas.
nonisolated private final class Seguimiento {
    let lector: LectorCola
    var sesion: SesionAgente
    var mensajes: [String: (fecha: Date, salida: Int)] = [:]
    var primeraFecha: Date?
    var plan: [TareaAgente] = []
    var fechaPlan = Date.distantPast
    // Codex
    var salidaTotal = 0
    var salidaAlEmpezar = 0
    var ignorar = false
    var turnoAbierto: Bool?

    init(lector: LectorCola, sesion: SesionAgente) {
        self.lector = lector
        self.sesion = sesion
    }
}

/// Se usa siempre desde una única cola en segundo plano.
nonisolated final class LectorAgentes: @unchecked Sendable {
    private let carpetaClaude: URL
    private let carpetaCodex: URL
    private var seguimientos: [String: Seguimiento] = [:]
    private var archivosCodex: [URL] = []
    private var ultimaBusquedaCodex = Date.distantPast
    private let fm = FileManager.default

    init(claude: URL? = nil, codex: URL? = nil) {
        let casa = FileManager.default.homeDirectoryForCurrentUser
        let entorno = ProcessInfo.processInfo.environment
        carpetaClaude = claude ?? entorno["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? casa.appendingPathComponent(".claude")
        carpetaCodex = codex ?? entorno["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? casa.appendingPathComponent(".codex")
    }

    func leer() -> [SesionAgente] {
        let sesiones = leerClaude() + leerCodex()
        let vigentes = Set(sesiones.map(\.id))
        seguimientos = seguimientos.filter { vigentes.contains($0.key) || $0.value.ignorar }
        return sesiones.sorted {
            $0.estado != $1.estado ? $0.estado.rawValue < $1.estado.rawValue : $0.ultimaActividad > $1.ultimaActividad
        }
    }

    // MARK: Claude Code

    private func leerClaude() -> [SesionAgente] {
        let carpeta = carpetaClaude.appendingPathComponent("sessions")
        let archivos = (try? fm.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: nil)) ?? []
        // Solo los .json de estado; en la misma carpeta hay claves que no se tocan.
        return archivos.filter { $0.pathExtension == "json" }.compactMap(leerSesionClaude)
    }

    private func leerSesionClaude(_ archivo: URL) -> SesionAgente? {
        guard let datos = try? Data(contentsOf: archivo), let o = objeto(datos),
              let pid = o["pid"] as? Int, let idSesion = o["sessionId"] as? String,
              procesoVivo(Int32(pid), desde: fechaMs(o["startedAt"])) else { return nil }

        let id = "claude-" + idSesion
        let cwd = o["cwd"] as? String ?? ""
        let estadoTexto = o["status"] as? String
        var estado: EstadoAgente = switch estadoTexto {
        case "busy": .trabajando
        case "waiting": .esperando
        default: .libre
        }

        let s: Seguimiento
        if let previo = seguimientos[id] {
            s = previo
        } else {
            guard let ruta = registroClaude(idSesion) else { return nil }     // sesión sin estrenar
            s = Seguimiento(lector: LectorCola(ruta: ruta, maximo: estado == .libre ? 2 << 20 : 24 << 20),
                            sesion: SesionAgente(id: id, agente: .claude, titulo: "", proyecto: "", ultimaActividad: .distantPast))
            seguimientos[id] = s
            if estado != .libre {
                // Ya estaba trabajando al abrir Isla: la mejor referencia es cuándo se le escribió.
                s.sesion.inicioTurno = [fechaMs(o["promptedAt"]), fechaMs(o["statusUpdatedAt"])].compactMap { $0 }.min()
            }
        }

        for linea in s.lector.nuevasLineas() { procesarClaude(linea, en: s) }

        if estadoTexto == nil {
            // Versiones antiguas no publican el estado: se deduce del registro.
            let modificado = fechaModificacion(s.lector.ruta) ?? .distantPast
            estado = !s.sesion.acaboBien && Date().timeIntervalSince(modificado) < 180 ? .trabajando : .libre
        }
        if s.sesion.estado == .libre, estado != .libre, s.sesion.inicioTurno == nil || s.sesion.titulo != "" {
            s.sesion.inicioTurno = fechaMs(o["statusUpdatedAt"]) ?? Date()
        }

        let proyecto = (cwd as NSString).lastPathComponent
        s.sesion.proyecto = proyecto
        s.sesion.titulo = (o["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? proyecto
        s.sesion.estado = estado
        s.sesion.ultimaActividad = fechaMs(o["statusUpdatedAt"]) ?? fechaMs(o["updatedAt"]) ?? .distantPast
        s.sesion.esAppClaude = (o["entrypoint"] as? String) == "claude-desktop"

        // Tokens y tareas del turno en curso. Margen de 2 s: el estado puede publicarse algo después.
        let inicio = s.sesion.inicioTurno?.addingTimeInterval(-2)
        if let inicio {
            s.mensajes = s.mensajes.filter { $0.value.fecha >= inicio }
            s.sesion.recuentoParcial = !s.lector.completo && (s.primeraFecha ?? .distantFuture) > inicio
        }
        s.sesion.tokensTurno = inicio == nil ? 0 : s.mensajes.values.reduce(0) { $0 + $1.salida }
        var tareas = s.fechaPlan >= (inicio ?? .distantPast) ? s.plan : []
        if tareas.isEmpty { tareas = tareasEnDisco(idSesion) }
        if estado == .libre, s.sesion.acaboBien, tareas.filter({ $0.estado != .hecha }).count == 1,
           let ultima = tareas.firstIndex(where: { $0.estado == .enCurso }) {
            tareas[ultima].estado = .hecha          // el último paso se da por hecho al terminar el turno
        }
        s.sesion.tareas = tareas
        return s.sesion
    }

    private func procesarClaude(_ linea: Data, en s: Seguimiento) {
        guard linea.range(of: Self.marcaAsistente) != nil, let o = objeto(linea),
              o["type"] as? String == "assistant", o["isSidechain"] as? Bool != true,
              let m = o["message"] as? [String: Any] else { return }
        let fecha = fechaISO(o["timestamp"]) ?? Date()
        if s.primeraFecha == nil { s.primeraFecha = fecha }
        guard let modelo = m["model"] as? String, modelo != "<synthetic>" else { return }
        s.sesion.modelo = Self.nombreModelo(modelo)
        s.sesion.acaboBien = m["stop_reason"] as? String == "end_turn"

        if let uso = m["usage"] as? [String: Any], let id = m["id"] as? String {
            func n(_ clave: String) -> Int { uso[clave] as? Int ?? 0 }
            s.sesion.tokensContexto = n("input_tokens") + n("cache_read_input_tokens")
                + n("cache_creation_input_tokens") + n("output_tokens")
            // Un mismo mensaje ocupa varias líneas y repite su consumo: se cuenta una sola vez.
            s.mensajes[id] = (fecha, max(n("output_tokens"), s.mensajes[id]?.salida ?? 0))
        }
        for bloque in m["content"] as? [[String: Any]] ?? [] where bloque["type"] as? String == "tool_use" {
            guard let nombre = bloque["name"] as? String, let entrada = bloque["input"] as? [String: Any] else { continue }
            if nombre == "TodoWrite", let lista = entrada["todos"] as? [[String: Any]] {
                s.plan = Self.tareas(lista, clave: "content"); s.fechaPlan = fecha
            } else if nombre.hasSuffix("__update_plan") {
                if let lista = entrada["items"] as? [[String: Any]] {
                    s.plan = Self.tareas(lista, clave: "content")
                } else {
                    Self.avanzar(&s.plan, con: entrada)
                }
                s.fechaPlan = fecha
            }
        }
    }

    /// Órdenes cortas del plan: `advance`, o `done`/`start` con posiciones que empiezan en 1.
    private static func avanzar(_ plan: inout [TareaAgente], con entrada: [String: Any]) {
        if entrada["advance"] as? Bool == true {
            if let i = plan.firstIndex(where: { $0.estado == .enCurso }) { plan[i].estado = .hecha }
            if let i = plan.firstIndex(where: { $0.estado == .pendiente }) { plan[i].estado = .enCurso }
        }
        for n in entrada["done"] as? [Int] ?? [] where plan.indices.contains(n - 1) { plan[n - 1].estado = .hecha }
        if let n = entrada["start"] as? Int, plan.indices.contains(n - 1) { plan[n - 1].estado = .enCurso }
    }

    private static func tareas(_ lista: [[String: Any]], clave: String) -> [TareaAgente] {
        lista.compactMap { t in
            guard let texto = t[clave] as? String else { return nil }
            return TareaAgente(texto: texto, estado: estadoTarea(t["status"]))
        }
    }

    private static func estadoTarea(_ valor: Any?) -> TareaAgente.Estado {
        switch valor as? String {
        case "completed": .hecha
        case "in_progress": .enCurso
        default: .pendiente
        }
    }

    /// La versión de terminal guarda sus tareas en ~/.claude/tasks/<sesión>/<n>.json.
    private func tareasEnDisco(_ idSesion: String) -> [TareaAgente] {
        let carpeta = carpetaClaude.appendingPathComponent("tasks").appendingPathComponent(idSesion)
        guard let archivos = try? fm.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: nil) else { return [] }
        return archivos.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { url in
                guard let d = try? Data(contentsOf: url), let o = objeto(d), let texto = o["subject"] as? String,
                      o["status"] as? String != "deleted" else { return nil }
                return TareaAgente(texto: texto, estado: Self.estadoTarea(o["status"]))
            }
    }

    private func registroClaude(_ idSesion: String) -> String? {
        let proyectos = carpetaClaude.appendingPathComponent("projects")
        let carpetas = (try? fm.contentsOfDirectory(at: proyectos, includingPropertiesForKeys: nil)) ?? []
        return carpetas.map { $0.appendingPathComponent(idSesion + ".jsonl") }
            .filter { fm.fileExists(atPath: $0.path) }
            .max { (fechaModificacion($0.path) ?? .distantPast) < (fechaModificacion($1.path) ?? .distantPast) }?.path
    }

    // MARK: Codex

    private func leerCodex() -> [SesionAgente] {
        // Buscar archivos es lo más caro: cada 10 s basta.
        if Date().timeIntervalSince(ultimaBusquedaCodex) > 10 {
            ultimaBusquedaCodex = Date()
            let limite = Date().addingTimeInterval(-12 * 3600)
            var recientes: [(URL, Date)] = []
            let raiz = carpetaCodex.appendingPathComponent("sessions")
            let recorrido = fm.enumerator(at: raiz, includingPropertiesForKeys: [.contentModificationDateKey])
            while let url = recorrido?.nextObject() as? URL {
                guard url.pathExtension == "jsonl", url.lastPathComponent.hasPrefix("rollout-"),
                      let f = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      f > limite else { continue }
                recientes.append((url, f))
            }
            archivosCodex = recientes.sorted { $0.1 > $1.1 }.prefix(12).map(\.0)
        }
        return archivosCodex.compactMap(leerSesionCodex)
    }

    private func leerSesionCodex(_ archivo: URL) -> SesionAgente? {
        let id = "codex-" + archivo.deletingPathExtension().lastPathComponent
        let s: Seguimiento
        if let previo = seguimientos[id] {
            s = previo
        } else {
            s = Seguimiento(lector: LectorCola(ruta: archivo.path, maximo: 16 << 20),
                            sesion: SesionAgente(id: id, agente: .codex, titulo: "Codex", proyecto: "", ultimaActividad: .distantPast))
            leerCabeceraCodex(archivo, en: s)
            seguimientos[id] = s
        }
        if s.ignorar { return nil }
        for linea in s.lector.nuevasLineas() { procesarCodex(linea, en: s) }

        let modificado = fechaModificacion(archivo.path) ?? .distantPast
        s.sesion.ultimaActividad = modificado
        // Codex no publica si sigue abierto: tras 30 min sin escribir se da por parado.
        let activo = (s.turnoAbierto ?? !s.lector.completo) && Date().timeIntervalSince(modificado) < 1800
        s.sesion.estado = activo ? .trabajando : .libre
        if !activo, s.turnoAbierto == true { s.sesion.acaboBien = false }
        s.sesion.recuentoParcial = s.turnoAbierto == nil
        s.sesion.tokensTurno = max(0, s.salidaTotal - s.salidaAlEmpezar)
        s.sesion.tareas = s.plan
        return s.sesion
    }

    private func leerCabeceraCodex(_ archivo: URL, en s: Seguimiento) {
        guard let h = try? FileHandle(forReadingFrom: archivo) else { return }
        defer { try? h.close() }
        guard let inicio = try? h.read(upToCount: 1 << 20),
              let primera = inicio.split(separator: 0x0A, maxSplits: 1).first,
              let o = objeto(Data(primera)), o["type"] as? String == "session_meta",
              let meta = o["payload"] as? [String: Any] else { return }
        if let cwd = meta["cwd"] as? String, !cwd.isEmpty {
            s.sesion.proyecto = (cwd as NSString).lastPathComponent
            s.sesion.titulo = s.sesion.proyecto
        }
        // Los subagentes llevan su origen como objeto; solo interesan las sesiones principales.
        s.ignorar = meta["source"] is [String: Any]
    }

    private func procesarCodex(_ linea: Data, en s: Seguimiento) {
        guard Self.marcasCodex.contains(where: { linea.range(of: $0) != nil }), let o = objeto(linea),
              let p = o["payload"] as? [String: Any] else { return }
        let fecha = fechaISO(o["timestamp"]) ?? Date()
        switch (o["type"] as? String, p["type"] as? String) {
        case ("event_msg", "task_started"), ("event_msg", "turn_started"):
            s.turnoAbierto = true
            s.sesion.inicioTurno = fecha
            s.salidaAlEmpezar = s.salidaTotal
            s.plan = []
        case ("event_msg", "task_complete"), ("event_msg", "turn_complete"):
            s.turnoAbierto = false
            s.sesion.acaboBien = !(p["error"] is [String: Any])
        case ("event_msg", "turn_aborted"):
            s.turnoAbierto = false
            s.sesion.acaboBien = false
        case ("event_msg", "token_count"):
            guard let info = p["info"] as? [String: Any] else { return }
            if let total = info["total_token_usage"] as? [String: Any] {
                let salida = total["output_tokens"] as? Int ?? 0
                if s.salidaTotal == 0, !s.lector.completo { s.salidaAlEmpezar = salida }
                s.salidaTotal = salida
            }
            if let ultimo = info["last_token_usage"] as? [String: Any] {
                s.sesion.tokensContexto = ultimo["total_tokens"] as? Int ?? s.sesion.tokensContexto
            }
        case ("turn_context", _):
            if let modelo = p["model"] as? String { s.sesion.modelo = modelo }
        case ("response_item", "function_call"):
            guard p["name"] as? String == "update_plan", let texto = p["arguments"] as? String,
                  let args = objeto(Data(texto.utf8)), let lista = args["plan"] as? [[String: Any]] else { return }
            s.plan = Self.tareas(lista, clave: "step")
        default: break
        }
    }

    // MARK: Utilidades

    private static let marcaAsistente = Data(#""type":"assistant""#.utf8)
    private static let marcasCodex = ["\"task_started\"", "\"turn_started\"", "\"task_complete\"", "\"turn_complete\"",
                                      "\"turn_aborted\"", "\"token_count\"", "\"turn_context\"", "\"update_plan\""].map { Data($0.utf8) }

    /// «claude-opus-5-6» → «Opus 5.6»
    static func nombreModelo(_ id: String) -> String {
        let partes = id.replacingOccurrences(of: "claude-", with: "").split(separator: "-").map(String.init)
        let numeros = partes.filter { Int($0) != nil && $0.count < 4 }
        let nombre = partes.first { Int($0) == nil } ?? id
        return ([nombre.capitalized] + (numeros.isEmpty ? [] : [numeros.joined(separator: ".")])).joined(separator: " ")
    }

    private func objeto(_ datos: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: datos)) as? [String: Any]
    }

    private func fechaMs(_ valor: Any?) -> Date? {
        (valor as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    private static let isoFraccion = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private func fechaISO(_ valor: Any?) -> Date? {
        guard let texto = valor as? String else { return nil }
        return (try? Self.isoFraccion.parse(texto)) ?? (try? Date.ISO8601FormatStyle().parse(texto))
    }

    private func fechaModificacion(_ ruta: String) -> Date? {
        (try? fm.attributesOfItem(atPath: ruta))?[.modificationDate] as? Date
    }

    /// Comprueba que el proceso existe y que no es otro que ha heredado el mismo número.
    private func procesoVivo(_ pid: Int32, desde inicio: Date?) -> Bool {
        var info = proc_bsdinfo()
        let tamano = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, tamano) == tamano else { return false }
        guard let inicio else { return true }
        return Double(info.pbi_start_tvsec) <= inicio.timeIntervalSince1970 + 5
    }
}
