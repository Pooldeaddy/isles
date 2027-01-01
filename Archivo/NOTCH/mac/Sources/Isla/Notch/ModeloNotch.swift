// Cerebro de la isla: combina todos los servicios, decide qué se muestra
// (por prioridad) y gestiona expansión, avisos temporales y pestañas.
import SwiftUI
import Combine
import EventKit

enum EstadoNotch: Equatable {
    case cerrado      // solo la muesca
    case compacto     // actividad a izquierda y derecha de la muesca
    case aviso        // notificación temporal (más alta)
    case expandido    // panel completo con pestañas
}

/// Actividad persistente que ocupa la vista compacta, de mayor a menor prioridad.
enum ActividadCompacta: Equatable {
    case temporizador
    case reunion(idEvento: String)
    case agentes
    case multimedia
}

/// Notificación breve que aparece unos segundos y desaparece sola.
struct AvisoTemporal: Identifiable, Equatable {
    let id = UUID()
    var icono: String
    var titulo: String
    var detalle: String
    var color: Color = .white
    var valor: String? = nil          // texto corto en el ala derecha (p. ej. «82 %»)
    var imagen: NSImage? = nil        // p. ej. la carátula de la canción
    var importante = false            // no lo pisa un aviso normal; si coinciden varios, hacen cola
    var pestana: Pestana? = nil       // pestaña que se abre al pulsarlo
}

enum Pestana: String, CaseIterable, Identifiable {
    case inicio, agentes, calendario, recordatorios, temporizador, bandeja, portapapeles
    var id: String { rawValue }

    var titulo: String {
        switch self {
        case .inicio: "Inicio"
        case .agentes: "Agentes"
        case .calendario: "Calendario"
        case .recordatorios: "Recordatorios"
        case .temporizador: "Temporizador"
        case .bandeja: "Bandeja"
        case .portapapeles: "Portapapeles"
        }
    }

    var icono: String {
        switch self {
        case .inicio: "house.fill"
        case .agentes: "sparkles"
        case .calendario: "calendar"
        case .recordatorios: "checklist"
        case .temporizador: "timer"
        case .bandeja: "tray.full.fill"
        case .portapapeles: "doc.on.clipboard"
        }
    }
}

@MainActor
final class ModeloNotch: ObservableObject {
    // Servicios
    let multimedia = ServicioMultimedia()
    let calendario = ServicioCalendario()
    let bateria = ServicioBateria()
    let temporizador = ServicioTemporizador()
    let portapapeles = ServicioPortapapeles()
    let bandeja = BandejaArchivos()
    let agentes = ServicioAgentes()

    // Estado
    @Published var geometria: GeometriaNotch
    @Published private(set) var expandido = false
    @Published var pestana: Pestana = .inicio
    @Published private(set) var aviso: AvisoTemporal?
    @Published var soltandoArchivos = false

    var abrirAjustes: () -> Void = {}

    static let anchoAla: CGFloat = 76
    static let tamanoExpandido = CGSize(width: 620, height: 262)

    private var suscripciones = Set<AnyCancellable>()
    private var tareaRaton: Task<Void, Never>?
    private var tareaAviso: Task<Void, Never>?
    private var avisosEnCola: [(aviso: AvisoTemporal, duracion: Double)] = []
    private var eventosAvisados = Set<String>()
    private var relojEventos: Timer?

    init(geometria: GeometriaNotch) {
        self.geometria = geometria

        // Cualquier cambio en un servicio refresca la isla.
        let cambios: [ObservableObjectPublisher] = [
            multimedia.objectWillChange, calendario.objectWillChange, bateria.objectWillChange,
            temporizador.objectWillChange, portapapeles.objectWillChange, bandeja.objectWillChange,
            agentes.objectWillChange
        ]
        Publishers.MergeMany(cambios)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &suscripciones)

        // Un cambio de ajustes (estilo, velocidad…) redibuja la isla al momento.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &suscripciones)

        conectarAvisos()
    }

    // MARK: Qué se muestra

    var actividad: ActividadCompacta? {
        if temporizador.activo { return .temporizador }
        if Ajuste.bool(Ajuste.mostrarCalendario),
           let evento = calendario.eventoInminente(minutos: Ajuste.entero(Ajuste.minutosAvisoEvento)) {
            return .reunion(idEvento: evento.eventIdentifier ?? "")
        }
        if Ajuste.bool(Ajuste.mostrarAgentes), !agentes.activas.isEmpty { return .agentes }
        if sonando { return .multimedia }
        return nil
    }

    var sonando: Bool {
        Ajuste.bool(Ajuste.mostrarMultimedia) && multimedia.pista != nil && multimedia.reproduciendo
    }

    var estado: EstadoNotch {
        if expandido { return .expandido }
        if aviso != nil { return .aviso }
        if actividad != nil { return .compacto }
        return .cerrado
    }

    // MARK: Estilo (píldora flotante o muesca)

    /// Píldora flotante bajo la barra de menús (por defecto) o muesca pegada al borde superior.
    var flotante: Bool { Ajuste.texto(Ajuste.estiloIsla) != "muesca" }

    /// Separación entre el borde superior de la pantalla y la isla (se elige en Ajustes).
    /// Si hay cámara, se cuenta desde debajo de ella para que no la tape.
    var margenSuperior: CGFloat {
        guard flotante else { return 0 }
        return CGFloat(Ajuste.decimal(Ajuste.separacionBorde)) + (geometria.tieneMuesca ? geometria.altoMuesca : 0)
    }

    /// Posición horizontal elegida: -1 (izquierda) … 0 (centro) … 1 (derecha).
    var posicionHorizontal: CGFloat {
        flotante ? CGFloat(min(max(Ajuste.decimal(Ajuste.posicionHorizontal), -1), 1)) : 0
    }

    /// Cuánto se aparta el panel entero del centro de la pantalla.
    var desplazamientoPanel: CGFloat {
        posicionHorizontal * max(0, geometria.marcoPantalla.width - Self.tamanoExpandido.width - 16) / 2
    }

    /// Dentro del panel, la isla se arrima al mismo lado: así crece desde el borde y no se sale.
    var desplazamientoIsla: CGFloat {
        posicionHorizontal * (Self.tamanoExpandido.width - tamano.width) / 2
    }

    /// Alto de la fila superior (alas compactas, cabecera del aviso y de la vista expandida).
    var altoFila: CGFloat { flotante ? 36 : geometria.altoMuesca }

    /// Hueco central de la vista compacta: la cámara en modo muesca; aire en modo flotante.
    var huecoCentral: CGFloat { flotante ? 64 : geometria.anchoMuesca }

    /// En modo flotante se puede ocultar la píldora cuando no hay nada que mostrar.
    var ocultaEnReposo: Bool { flotante && estado == .cerrado && Ajuste.bool(Ajuste.ocultarEnReposo) }

    var tamano: CGSize {
        if flotante {
            switch estado {
            case .cerrado: return CGSize(width: 124, height: 34)
            case .compacto: return CGSize(width: 2 * Self.anchoAla + huecoCentral, height: 36)
            case .aviso: return CGSize(width: 360, height: 82)
            case .expandido: return Self.tamanoExpandido
            }
        }
        let g = geometria
        switch estado {
        case .cerrado:
            return CGSize(width: g.anchoMuesca, height: g.altoMuesca)
        case .compacto:
            return CGSize(width: g.anchoMuesca + 2 * Self.anchoAla, height: g.altoMuesca)
        case .aviso:
            return CGSize(width: max(g.anchoMuesca + 2 * Self.anchoAla + 40, 360), height: g.altoMuesca + 46)
        case .expandido:
            return Self.tamanoExpandido
        }
    }

    var radios: (superior: CGFloat, inferior: CGFloat) {
        if flotante {
            switch estado {
            case .cerrado: return (17, 17)
            case .compacto: return (18, 18)
            case .aviso: return (32, 32)
            case .expandido: return (38, 38)
            }
        }
        return switch estado {
        case .cerrado, .compacto: (6, 12)
        case .aviso: (10, 22)
        case .expandido: (16, 32)
        }
    }

    var pestanasVisibles: [Pestana] {
        Pestana.allCases.filter { p in
            switch p {
            case .agentes: Ajuste.bool(Ajuste.mostrarAgentes)
            case .calendario: Ajuste.bool(Ajuste.mostrarCalendario)
            case .recordatorios: Ajuste.bool(Ajuste.mostrarRecordatorios)
            case .portapapeles: Ajuste.bool(Ajuste.historialPortapapeles)
            default: true
            }
        }
    }

    var animacion: Animation {
        switch Ajuste.texto(Ajuste.velocidadAnimacion) {
        case "rapida": .spring(response: 0.28, dampingFraction: 0.82)
        case "lenta": .spring(response: 0.6, dampingFraction: 0.8)
        default: .spring(response: 0.4, dampingFraction: 0.8)
        }
    }

    /// Rectángulo de la isla en coordenadas de pantalla (para el monitor del ratón).
    var rectanguloEnPantalla: CGRect {
        let t = tamano
        let m = geometria.marcoPantalla
        var r = CGRect(x: m.midX + desplazamientoPanel + desplazamientoIsla - t.width / 2, y: m.maxY - margenSuperior - t.height, width: t.width, height: t.height)
        if estado == .cerrado { r = r.insetBy(dx: -12, dy: flotante ? -6 : 0) }   // más fácil de alcanzar
        return r
    }

    // MARK: Interacción

    func expandir(pestana nueva: Pestana? = nil) {
        tareaRaton?.cancel()
        if let nueva { pestana = nueva }
        if !pestanasVisibles.contains(pestana) { pestana = .inicio }
        withAnimation(animacion) { expandido = true }
    }

    func contraer() {
        tareaRaton?.cancel()
        withAnimation(animacion) { expandido = false }
    }

    func alternar() { expandido ? contraer() : expandir() }

    /// Llamado por MonitorRaton cuando el cursor entra o sale de la isla.
    func ratonCambio(dentro: Bool, arrastrandoArchivos: Bool) {
        tareaRaton?.cancel()
        if dentro {
            guard !expandido else { return }
            if arrastrandoArchivos { expandir(pestana: .bandeja); return }
            if Ajuste.bool(Ajuste.haptica) {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            guard Ajuste.bool(Ajuste.expandirAlPasar) else { return }
            let retardo = Ajuste.entero(Ajuste.retardoExpansion)
            tareaRaton = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(retardo))
                guard !Task.isCancelled else { return }
                self?.expandir()
            }
        } else if expandido, !soltandoArchivos {
            tareaRaton = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                self?.contraer()
            }
        }
    }

    /// Pulsar la isla: si hay un aviso con pestaña propia, se abre esa.
    func pulsar() {
        guard !expandido else { return }
        expandir(pestana: aviso?.pestana)
    }

    func mostrarAviso(_ nuevo: AvisoTemporal, duracion: Double = 3.5) {
        if let actual = aviso, actual.importante {
            if nuevo.importante { avisosEnCola.append((nuevo, duracion)) }
            return
        }
        tareaAviso?.cancel()
        withAnimation(animacion) { aviso = nuevo }
        tareaAviso = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duracion))
            guard !Task.isCancelled, let self else { return }
            withAnimation(self.animacion) { self.aviso = nil }
            if !self.avisosEnCola.isEmpty {
                let siguiente = self.avisosEnCola.removeFirst()
                self.mostrarAviso(siguiente.aviso, duracion: siguiente.duracion)
            }
        }
    }

    // MARK: Avisos automáticos

    private func conectarAvisos() {
        bateria.alCambiarConexion = { [weak self] conectado, nivel in
            guard let self, Ajuste.bool(Ajuste.avisosBateria) else { return }
            if conectado {
                self.mostrarAviso(AvisoTemporal(icono: "bolt.fill", titulo: "Cargando",
                                                detalle: "Batería al \(nivel) %", color: .green, valor: "\(nivel) %"))
            }
        }
        bateria.alBajar = { [weak self] nivel in
            guard let self, Ajuste.bool(Ajuste.avisosBateria) else { return }
            self.mostrarAviso(AvisoTemporal(icono: "battery.25", titulo: "Batería baja",
                                            detalle: "Queda un \(nivel) %. Conecta el cargador.",
                                            color: .red, valor: "\(nivel) %"), duracion: 6)
        }
        bateria.alCompletar = { [weak self] in
            guard let self, Ajuste.bool(Ajuste.avisosBateria) else { return }
            self.mostrarAviso(AvisoTemporal(icono: "battery.100.bolt", titulo: "Batería cargada",
                                            detalle: "Ya puedes desconectar el cargador.", color: .green, valor: "100 %"))
        }
        temporizador.alTerminar = { [weak self] modo in
            guard let self else { return }
            NSSound(named: "Glass")?.play()
            let (titulo, detalle) = switch modo {
            case .pomodoroTrabajo: ("¡Pomodoro completado!", "Tómate 5 minutos de descanso.")
            case .pomodoroDescanso: ("Descanso terminado", "¿Otro pomodoro?")
            case .libre: ("Temporizador terminado", "Se ha acabado el tiempo.")
            }
            self.mostrarAviso(AvisoTemporal(icono: "timer", titulo: titulo, detalle: detalle, color: .orange), duracion: 6)
        }
        multimedia.alCambiarPista = { [weak self] pista, caratula in
            guard let self, Ajuste.bool(Ajuste.mostrarMultimedia), Ajuste.bool(Ajuste.avisoCancion),
                  !self.expandido else { return }
            self.mostrarAviso(AvisoTemporal(icono: "music.note", titulo: pista.titulo,
                                            detalle: pista.artista, color: .pink, imagen: caratula))
        }

        agentes.alTerminar = { [weak self] s in
            guard let self, Ajuste.bool(Ajuste.avisosAgentes) else { return }
            if s.acaboBien, Ajuste.bool(Ajuste.sonidoAgentes) { NSSound(named: "Hero")?.play() }
            self.mostrarAviso(AvisoTemporal(
                icono: s.acaboBien ? "checkmark.circle.fill" : "stop.circle.fill",
                titulo: s.titulo,
                detalle: s.acaboBien ? "\(s.agente.nombre) ha terminado" : "\(s.agente.nombre) se ha detenido",
                color: s.acaboBien ? .green : .gray,
                valor: s.tokensTurno > 0 ? "\(formatearTokens(s.tokensTurno)) tokens" : nil,
                importante: true, pestana: .agentes), duracion: 6)
        }
        agentes.alEsperar = { [weak self] s in
            guard let self, Ajuste.bool(Ajuste.avisosAgentes) else { return }
            if Ajuste.bool(Ajuste.sonidoAgentes) { NSSound(named: "Ping")?.play() }
            self.mostrarAviso(AvisoTemporal(icono: "hand.raised.fill", titulo: s.titulo,
                                            detalle: "\(s.agente.nombre) necesita tu respuesta", color: .yellow,
                                            importante: true, pestana: .agentes), duracion: 8)
        }

        // Comprueba cada 20 s si empieza algún evento pronto.
        relojEventos = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.revisarEventos() }
        }
    }

    private func revisarEventos() {
        guard Ajuste.bool(Ajuste.mostrarCalendario),
              let evento = calendario.eventoInminente(minutos: Ajuste.entero(Ajuste.minutosAvisoEvento)),
              let id = evento.eventIdentifier, !eventosAvisados.contains(id),
              evento.startDate > Date() else { return }
        eventosAvisados.insert(id)
        let minutos = max(1, Int(evento.startDate.timeIntervalSinceNow / 60))
        mostrarAviso(AvisoTemporal(icono: "calendar", titulo: evento.title ?? "Evento",
                                   detalle: "Empieza en \(minutos) min",
                                   color: Color(nsColor: evento.calendar.color), valor: "\(minutos) min"),
                     duracion: 6)
    }
}
