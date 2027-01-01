import SwiftUI

/// El catálogo. Para añadir un widget: un caso aquí, su cara en `WidgetFace` y su panel en `WidgetPanel`.
enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case calendar, clock, weather, meetings, reminders, timer
    case music, shelf, airdrop, clipboard, note, mail
    case cpu, memory, battery, audio, hydration
    case agents, plan, ask
    case quick, shortcuts
    case launchpad, openApps, minimized, trash, settings

    enum Category: String, CaseIterable {
        case time = "Tiempo", content = "Contenido", system = "Tu Mac y tú", ai = "Inteligencia artificial", tools = "Herramientas", apps = "Apps"
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calendar: "Calendario"
        case .clock: "Reloj"
        case .weather: "El tiempo"
        case .meetings: "Videollamadas"
        case .reminders: "Recordatorios"
        case .timer: "Temporizador"
        case .music: "En reproducción"
        case .shelf: "Bandeja"
        case .airdrop: "AirDrop"
        case .clipboard: "Portapapeles"
        case .note: "Notas rápidas"
        case .mail: "Correo"
        case .cpu: "Procesador"
        case .memory: "Memoria"
        case .battery: "Batería"
        case .audio: "Sonido"
        case .agents: "Agentes"
        case .plan: "Plan de Claude"
        case .ask: "Preguntar a una IA"
        case .quick: "Acciones rápidas"
        case .shortcuts: "Atajos"
        case .hydration: "Agua"
        case .launchpad: "Todas las apps"
        case .openApps: "Apps abiertas"
        case .minimized: "Ventanas minimizadas"
        case .trash: "Papelera"
        case .settings: "Ajustes de Isles"
        }
    }

    var summary: String {
        switch self {
        case .calendar: "Fecha, próximo evento y el mes completo"
        case .clock: "La hora, con segundos si quieres"
        case .weather: "Ahora, las próximas horas y la semana"
        case .meetings: "La próxima, con botón para unirte"
        case .reminders: "Pendientes que se completan aquí"
        case .timer: "Cuenta atrás y Pomodoro"
        case .music: "Lo que suena en cualquier app"
        case .shelf: "Deja archivos un momento y sácalos luego"
        case .airdrop: "Suelta archivos y elige a quién mandarlos"
        case .clipboard: "Lo último copiado y tus notas rápidas"
        case .note: "Notas siempre a mano, se guardan solas"
        case .mail: "Sin leer y últimos mensajes de Mail"
        case .cpu: "Carga del procesador con gráfica"
        case .memory: "Memoria en uso"
        case .battery: "La del Mac y la de tus accesorios"
        case .audio: "Volumen y por dónde suena"
        case .agents: "Claude Code y Codex: estado y tokens"
        case .plan: "Lo que llevas gastado de la sesión y la semana"
        case .ask: "Escribe y se abre en Claude o ChatGPT"
        case .quick: "No dormir, capturar, copiar texto o un color…"
        case .shortcuts: "Lanza los de la app Atajos"
        case .hydration: "Vasos de agua de hoy"
        case .launchpad: "Abre la cuadrícula de apps de macOS"
        case .openApps: "Las apps abiertas que no están fijadas"
        case .minimized: "Las que has guardado; un clic las recupera"
        case .trash: "Ábrela o suelta archivos encima"
        case .settings: "Abre esta ventana"
        }
    }

    var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .clock: "clock"
        case .weather: "cloud.sun"
        case .meetings: "video"
        case .reminders: "checklist"
        case .timer: "timer"
        case .music: "music.note"
        case .shelf: "tray.and.arrow.down"
        case .airdrop: "dot.radiowaves.up.forward"
        case .clipboard: "doc.on.clipboard"
        case .note: "note.text"
        case .mail: "envelope"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .battery: "battery.75"
        case .audio: "speaker.wave.2"
        case .agents: "sparkles"
        case .plan: "gauge.with.needle"
        case .ask: "text.bubble"
        case .quick: "bolt"
        case .shortcuts: "square.2.layers.3d"
        case .hydration: "drop"
        case .launchpad: "square.grid.3x3"
        case .openApps: "macwindow.on.rectangle"
        case .minimized: "dock.arrow.down.rectangle"
        case .trash: "trash"
        case .settings: "gearshape"
        }
    }

    var category: Category {
        switch self {
        case .calendar, .clock, .weather, .meetings, .reminders, .timer: .time
        case .music, .shelf, .airdrop, .clipboard, .note, .mail: .content
        case .cpu, .memory, .battery, .audio, .hydration: .system
        case .agents, .plan, .ask: .ai
        case .quick, .shortcuts: .tools
        case .launchpad, .openApps, .minimized, .trash, .settings: .apps
        }
    }

    var needs: Set<ServiceNeed> {
        switch self {
        case .calendar, .clock, .reminders, .meetings: [.calendar]
        case .weather: [.weather]
        case .mail: [.mail]
        case .audio, .quick: [.audio]
        case .plan: [.plan]
        case .trash: [.trash]
        case .minimized: [.dock]
        case .battery: [.accessories]
        case .music: [.media]
        case .clipboard: [.clipboard]
        case .cpu, .memory: [.stats]
        case .agents: [.agents]
        default: []
        }
    }

    /// El tamaño del panel que se abre al pulsarlo; `nil` si hace otra cosa.
    var panelSize: CGSize? {
        switch self {
        case .calendar, .clock: CGSize(width: 400, height: 510)
        case .reminders: CGSize(width: 340, height: 360)
        case .timer: CGSize(width: 420, height: 190)
        case .music: CGSize(width: 380, height: 150)
        case .shelf: CGSize(width: 420, height: 170)
        case .airdrop: CGSize(width: 420, height: 190)
        case .weather: CGSize(width: 420, height: 436)
        case .meetings: CGSize(width: 360, height: 260)
        case .mail: CGSize(width: 380, height: 400)
        case .audio: CGSize(width: 340, height: 260)
        case .plan: CGSize(width: 320, height: 190)
        case .ask: CGSize(width: 380, height: 190)
        case .quick: CGSize(width: 440, height: 250)
        case .shortcuts: CGSize(width: 320, height: 380)
        case .clipboard: CGSize(width: 380, height: 380)
        case .note: CGSize(width: 340, height: 320)
        case .cpu, .memory: CGSize(width: 380, height: 200)
        case .battery: CGSize(width: 320, height: 210)
        case .agents: CGSize(width: 460, height: 340)
        case .hydration: CGSize(width: 300, height: 190)
        case .launchpad, .openApps, .minimized, .trash, .settings: nil
        }
    }

    /// Lo mínimo para que se lea sin ser compacto, con la barra a 54 puntos. `nil` si su ancho no se cambia.
    var minimumWidth: Double? {
        switch self {
        case .launchpad, .openApps, .minimized, .trash, .settings: nil
        case .clock: 76
        case .music: 150
        case .cpu: 120
        default: 96
        }
    }

    /// Si su texto se corta o se alarga para llenar el ancho. En los demás es solo un mínimo.
    var fillsWidth: Bool { ![.clock, .memory].contains(self) }

    /// Si con «Compacto» cambia algo.
    var hasCompact: Bool { ![.launchpad, .openApps, .minimized, .trash, .settings].contains(self) }
}
