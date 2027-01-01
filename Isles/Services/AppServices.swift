import AppKit

/// Una fuente de datos que cuesta algo tener encendida.
enum ServiceNeed: Hashable {
    case stats, media, calendar, clipboard, agents, trash, weather, mail, audio, plan, dock, accessories, notices
}

/// Los servicios que comparten la barra y el notch. Cada uno solo trabaja si algo a la vista lo usa.
final class AppServices {
    let stats = SystemStats()
    let apps = RunningApps()
    let hydration = Hydration()
    let media = ServicioMultimedia()
    let calendar = ServicioCalendario()
    let battery = ServicioBateria()
    let timer = ServicioTemporizador()
    let clipboard = ServicioPortapapeles()
    let notes = QuickNotes()
    let shelf = BandejaArchivos()
    let folders = Folders()
    let trash = TrashState()
    let agents = ServicioAgentes()
    let weather = Weather()
    let mail = MailBox()
    let audio = AudioOutput()
    let plan = PlanUsage()
    let dock = DockWatch()
    let dockMenus = DockMenus()
    let accessories = Accessories()
    let notices = SystemNotices()
    let shortcuts = ShortcutList()
    private(set) lazy var quick = QuickActions(audio: audio)

    /// Con las pantallas apagadas no hace falta medir nada.
    var isAsleep = false { didSet { apply() } }
    private var needs: Set<ServiceNeed> = []

    init() {
        timer.alTerminar = { _ in NSSound(named: "Glass")?.play() }
    }

    func update(needs: Set<ServiceNeed>) {
        self.needs = needs
        apply()
    }

    private func apply() {
        if needs.contains(.stats), !isAsleep { stats.start() } else { stats.stop() }
        if needs.contains(.trash), !isAsleep { trash.start() } else { trash.stop() }
        if needs.contains(.weather), !isAsleep { weather.start() } else { weather.stop() }
        if needs.contains(.mail), !isAsleep { mail.start() } else { mail.stop() }
        if needs.contains(.plan), !isAsleep { plan.start() } else { plan.stop() }
        if needs.contains(.dock), !isAsleep { dock.start() } else { dock.stop() }
        if needs.contains(.accessories), !isAsleep { accessories.start() } else { accessories.stop() }
        if needs.contains(.notices), !isAsleep { notices.start() } else { notices.stop() }
        if needs.contains(.audio) { audio.start() } else { audio.stop() }
        media.activo = needs.contains(.media)
        calendar.activo = needs.contains(.calendar)
        clipboard.activo = needs.contains(.clipboard)
        agents.activo = needs.contains(.agents)
    }

    /// Lo que piden las pestañas y actividades encendidas del notch.
    static func notchNeeds() -> Set<ServiceNeed> {
        var needs: Set<ServiceNeed> = []
        if Ajuste.bool(Ajuste.mostrarMultimedia) { needs.insert(.media) }
        if Ajuste.bool(Ajuste.mostrarCalendario) || Ajuste.bool(Ajuste.mostrarRecordatorios) { needs.insert(.calendar) }
        if Ajuste.bool(Ajuste.mostrarAgentes) { needs.insert(.agents) }
        if Ajuste.bool(Ajuste.avisosMac) { needs.insert(.notices) }
        if Ajuste.bool(Ajuste.historialPortapapeles) { needs.insert(.clipboard) }
        return needs
    }
}
