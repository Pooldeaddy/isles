// Eventos del calendario y recordatorios mediante EventKit.
import EventKit
import AppKit

@MainActor
final class ServicioCalendario: ObservableObject {
    let almacen = EKEventStore()

    @Published private(set) var eventos: [EKEvent] = []          // hoy y mañana
    @Published private(set) var recordatorios: [EKReminder] = []  // pendientes
    @Published private(set) var accesoEventos = false
    @Published private(set) var accesoRecordatorios = false

    private var reloj: Timer?

    init() {
        actualizarEstadoAcceso()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: almacen, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recargar() }
        }
        reloj = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.recargar() }
        }
        recargar()
    }

    func solicitarAcceso() async {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            _ = try? await almacen.requestFullAccessToEvents()
        }
        if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined {
            _ = try? await almacen.requestFullAccessToReminders()
        }
        actualizarEstadoAcceso()
        recargar()
    }

    private func actualizarEstadoAcceso() {
        accesoEventos = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        accesoRecordatorios = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    func recargar() {
        actualizarEstadoAcceso()
        if accesoEventos {
            let cal = Calendar.current
            let inicio = cal.startOfDay(for: Date())
            let fin = cal.date(byAdding: .day, value: 2, to: inicio)!
            let predicado = almacen.predicateForEvents(withStart: inicio, end: fin, calendars: nil)
            eventos = almacen.events(matching: predicado)
                .filter { $0.endDate > Date() && $0.status != .canceled }
                .sorted { $0.startDate < $1.startDate }
        }
        if accesoRecordatorios {
            let predicado = almacen.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            almacen.fetchReminders(matching: predicado) { [weak self] resultado in
                let ordenados = (resultado ?? []).sorted { a, b in
                    switch (a.dueDateComponents?.date, b.dueDateComponents?.date) {
                    case let (x?, y?): return x < y
                    case (_?, nil): return true
                    case (nil, _?): return false
                    default: return (a.creationDate ?? .distantPast) > (b.creationDate ?? .distantPast)
                    }
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.recordatorios = ordenados }
                }
            }
        }
    }

    // MARK: Consultas

    var proximoEvento: EKEvent? { eventos.first { !$0.isAllDay } }

    var eventosDeHoy: [EKEvent] { eventos.filter { Calendar.current.isDateInToday($0.startDate) || $0.startDate < Date() } }
    var eventosDeManana: [EKEvent] { eventos.filter { Calendar.current.isDateInTomorrow($0.startDate) } }

    /// Evento que empieza en los próximos `minutos` o que empezó hace menos de 5 minutos.
    func eventoInminente(minutos: Int) -> EKEvent? {
        let ahora = Date()
        return eventos.first { e in
            !e.isAllDay
                && e.startDate.timeIntervalSince(ahora) <= Double(minutos * 60)
                && ahora.timeIntervalSince(e.startDate) < 5 * 60
        }
    }

    /// Busca un enlace de videollamada (Zoom, Meet, Teams, Webex, FaceTime…) en el evento.
    func enlaceReunion(_ evento: EKEvent) -> URL? {
        let dominios = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                        "webex.com", "facetime.apple.com", "whereby.com", "meet.jit.si"]
        if let url = evento.url, dominios.contains(where: { url.absoluteString.contains($0) }) { return url }
        let texto = [evento.location, evento.notes].compactMap { $0 }.joined(separator: " ")
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let rango = NSRange(texto.startIndex..., in: texto)
        return detector.matches(in: texto, range: rango)
            .compactMap(\.url)
            .first { url in dominios.contains { url.absoluteString.contains($0) } }
    }

    // MARK: Acciones

    func completar(_ recordatorio: EKReminder) {
        recordatorio.isCompleted = true
        try? almacen.save(recordatorio, commit: true)
        recordatorios.removeAll { $0.calendarItemIdentifier == recordatorio.calendarItemIdentifier }
    }

    func crearRecordatorio(_ titulo: String) {
        let limpio = titulo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpio.isEmpty, let lista = almacen.defaultCalendarForNewReminders() else { return }
        let r = EKReminder(eventStore: almacen)
        r.title = limpio
        r.calendar = lista
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        try? almacen.save(r, commit: true)
        recargar()
    }

    func abrirEnCalendario(_ evento: EKEvent) {
        let marca = Int(evento.startDate.timeIntervalSinceReferenceDate)
        if let url = URL(string: "ical://ekevent/\(evento.calendarItemIdentifier)?method=show&options=more&startDate=\(marca)") {
            NSWorkspace.shared.open(url)
        }
    }
}
