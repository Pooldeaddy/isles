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
    var accion: (() -> Void)? = nil   // lo que hace al pulsarlo, en vez de abrir la isla

    static func == (a: AvisoTemporal, b: AvisoTemporal) -> Bool { a.id == b.id }
}

enum Pestana: String, CaseIterable, Identifiable {
    case inicio, agentes, calendario, recordatorios, temporizador, bandeja, portapapeles, notas
    var id: String { rawValue }

    /// En el orden elegido en Ajustes; las que falten, al final.
    static var ordenadas: [Pestana] {
        let elegidas = (UserDefaults.standard.stringArray(forKey: Ajuste.ordenPestanas) ?? []).compactMap(Pestana.init)
        return elegidas + allCases.filter { !elegidas.contains($0) }
    }

    var titulo: String {
        switch self {
        case .inicio: "Inicio"
        case .agentes: "Agentes"
        case .calendario: "Calendario"
        case .recordatorios: "Recordatorios"
        case .temporizador: "Temporizador"
        case .bandeja: "Bandeja"
        case .portapapeles: "Portapapeles"
        case .notas: "Notas rápidas"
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
        case .notas: "note.text"
        }
    }
}

@MainActor
final class ModeloNotch: ObservableObject {
    // Servicios
    let multimedia: ServicioMultimedia
    let calendario: ServicioCalendario
    let bateria: ServicioBateria
    let temporizador: ServicioTemporizador
    let portapapeles: ServicioPortapapeles
    let bandeja: BandejaArchivos
    let agentes: ServicioAgentes
    let notas: QuickNotes
    let avisosMac: SystemNotices

    // Estado
    @Published var geometria: GeometriaNotch
    @Published private(set) var expandido = false
    @Published var pestana: Pestana = .inicio
    @Published private(set) var aviso: AvisoTemporal?
    @Published var soltandoArchivos = false

    var abrirAjustes: () -> Void = {}
    var alContraer: () -> Void = {}

    /// Lo que ocupa de fábrica cada lado de la vista compacta, y su alto.
    static let ala = CGSize(width: 76, height: 36)

    private var suscripciones = Set<AnyCancellable>()
    private var tareaRaton: Task<Void, Never>?
    private var tareaAviso: Task<Void, Never>?
    private var avisosEnCola: [(aviso: AvisoTemporal, duracion: Double)] = []
    private var eventosAvisados = Set<String>()
    private var relojEventos: Timer?

    init(geometria: GeometriaNotch, servicios: AppServices) {
        self.geometria = geometria
        multimedia = servicios.media
        calendario = servicios.calendar
        bateria = servicios.battery
        temporizador = servicios.timer
        portapapeles = servicios.clipboard
        bandeja = servicios.shelf
        agentes = servicios.agents
        notas = servicios.notes
        avisosMac = servicios.notices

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

    /// Suelta los servicios compartidos cuando se apaga el módulo.
    func cerrar() {
        relojEventos?.invalidate()
        tareaRaton?.cancel()
        tareaAviso?.cancel()
        suscripciones.removeAll()
        bateria.alCambiarConexion = nil
        bateria.alBajar = nil
        bateria.alCompletar = nil
        multimedia.alCambiarPista = nil
        agentes.alTerminar = nil
        agentes.alEsperar = nil
        avisosMac.onArrival = nil
        temporizador.alTerminar = { _ in NSSound(named: "Glass")?.play() }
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
        posicionHorizontal * max(0, geometria.marcoPantalla.width - tamanoExpandido.width - 16) / 2
    }

    /// Dentro del panel, la isla se arrima al mismo lado: así crece desde el borde y no se sale.
    var desplazamientoIsla: CGFloat {
        posicionHorizontal * (tamanoExpandido.width - tamano.width) / 2
    }

    /// El tamaño elegido en Ajustes. El alto agranda también lo que hay dentro.
    var escala: CGSize { geometria.escala(flotante: flotante) }

    /// Cada lado de la vista compacta. Por debajo del 100 % pierde el aire que le sobra, hasta quedarse con lo que enseña.
    var anchoAla: CGFloat { Self.ala.width * escala.height * min(1, 0.3 + 0.7 * escala.width) }

    /// La cámara, o lo que hace de ella en una pantalla que no la tiene. La de verdad no se puede estrechar.
    private var anchoMuesca: CGFloat { geometria.anchoMuesca * (geometria.tieneMuesca ? max(1, escala.width) : escala.width) }

    /// Alto de la cabecera de la vista expandida, que no cambia con el tamaño elegido.
    var altoCabecera: CGFloat { flotante ? Self.ala.height : geometria.altoMuesca }

    /// Alto de las alas compactas.
    var altoFila: CGFloat { (altoCabecera * escala.height).rounded() }

    /// El aviso lleva dos líneas de texto: no encoge.
    var altoFilaAviso: CGFloat { max(altoCabecera, altoFila) }

    /// Hueco central de la vista compacta: la cámara en modo muesca; aire en modo flotante.
    var huecoCentral: CGFloat { flotante ? max(8, 216 * escala.width - 2 * anchoAla) : anchoMuesca }

    /// La isla sin nada que enseñar.
    private var tamanoCerrado: CGSize {
        let ancho = flotante ? 124 * escala.width : anchoMuesca, alto = flotante ? 34 : geometria.altoMuesca
        return CGSize(width: ancho.rounded(), height: (alto * escala.height).rounded())
    }

    private var tamanoCompacto: CGSize { CGSize(width: 2 * anchoAla + huecoCentral, height: altoFila) }
    private var tamanoAviso: CGSize { CGSize(width: max(tamanoCompacto.width + 40, 360), height: altoFilaAviso + 46) }

    /// El panel con pestañas. Nunca más estrecho que un aviso ni más grande que la pantalla.
    var tamanoExpandido: CGSize {
        let elegido = Ajuste.tamanoAbierto, pantalla = geometria.marcoPantalla
        return CGSize(width: min(max(elegido.width, tamanoAviso.width), pantalla.width - 16), height: min(elegido.height, pantalla.height - margenSuperior - 80))
    }

    /// La ventana: cabe la isla abierta con margen para la sombra y la separación del borde.
    var tamanoPanel: CGSize { CGSize(width: tamanoExpandido.width + 100, height: tamanoExpandido.height + margenSuperior + 60) }

    /// En modo flotante se puede ocultar la píldora cuando no hay nada que mostrar.
    var ocultaEnReposo: Bool { flotante && estado == .cerrado && Ajuste.bool(Ajuste.ocultarEnReposo) }

    var tamano: CGSize {
        switch estado {
        case .cerrado: tamanoCerrado
        case .compacto: tamanoCompacto
        case .aviso: tamanoAviso
        case .expandido: tamanoExpandido
        }
    }

    var radios: (superior: CGFloat, inferior: CGFloat) {
        if flotante {
            switch estado {
            case .cerrado, .compacto: return (tamano.height / 2, tamano.height / 2)
            case .aviso: return (32, 32)
            case .expandido: return (38, 38)
            }
        }
        return switch estado {
        case .cerrado, .compacto: (6, 12 * escala.height)
        case .aviso: (10, 22)
        case .expandido: (16, 32)
        }
    }

    var pestanasVisibles: [Pestana] {
        Pestana.ordenadas.filter { p in
            switch p {
            case .agentes: Ajuste.bool(Ajuste.mostrarAgentes)
            case .calendario: Ajuste.bool(Ajuste.mostrarCalendario)
            case .recordatorios: Ajuste.bool(Ajuste.mostrarRecordatorios)
            case .portapapeles: Ajuste.bool(Ajuste.historialPortapapeles)
            case .temporizador: Ajuste.bool(Ajuste.mostrarTemporizador)
            case .bandeja: Ajuste.bool(Ajuste.mostrarBandeja)
            case .notas: Ajuste.bool(Ajuste.mostrarNotas)
            case .inicio: true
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
        alContraer()
    }

    /// Se abre un momento para ver cómo queda al cambiar su tamaño en Ajustes.
    func ensenar() {
        if !expandido { expandir() }
        tareaRaton?.cancel()
        tareaRaton = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, !rectanguloEnPantalla.contains(NSEvent.mouseLocation) else { return }
            contraer()
        }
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
            // Una notificación se pulsa para abrirla: si la isla creciera debajo del puntero, no se podría.
            guard Ajuste.bool(Ajuste.expandirAlPasar), aviso?.accion == nil else { return }
            let retardo = Ajuste.entero(Ajuste.retardoExpansion)
            tareaRaton = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(retardo))
                guard !Task.isCancelled else { return }
                self?.expandir()
            }
        } else if expandido, !soltandoArchivos, !((NSApp.keyWindow as? PanelNotch)?.firstResponder is NSTextView) {
            // Mientras se escribe no se cierra por mover el ratón: solo con Esc o un clic fuera.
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
        if let accion = aviso?.accion {
            tareaAviso?.cancel()
            withAnimation(animacion) { aviso = nil }
            siguienteAviso()
            return accion()
        }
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
            self.siguienteAviso()
        }
    }

    private func siguienteAviso() {
        guard !avisosEnCola.isEmpty else { return }
        let siguiente = avisosEnCola.removeFirst()
        mostrarAviso(siguiente.aviso, duracion: siguiente.duracion)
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

        avisosMac.onArrival = { [weak self] notificacion in
            guard let self, Ajuste.bool(Ajuste.avisosMac) else { return }
            let titulo = notificacion.title.isEmpty ? notificacion.app : notificacion.title
            self.mostrarAviso(AvisoTemporal(icono: "bell.fill", titulo: titulo,
                                            detalle: notificacion.text.replacingOccurrences(of: "\n", with: " · "),
                                            color: .white.opacity(0.7), valor: notificacion.app, imagen: notificacion.icon, importante: true,
                                            accion: { [weak self] in self?.avisosMac.open(notificacion) }), duracion: 5)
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
