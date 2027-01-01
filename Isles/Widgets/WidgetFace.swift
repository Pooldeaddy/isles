import EventKit
import SwiftUI

/// Lo que se ve de cada widget en la barra.
struct WidgetFace: View {
    let kind: WidgetKind
    let item: ItemConfig
    @Environment(BarModel.self) private var model
    @Environment(\.metrics) private var metrics

    var body: some View {
        let width = item.compact || kind.minimumWidth == nil ? nil : item.width.map { CGFloat($0) * metrics.height / Metrics.reference }
        // Los de solo cifras no se pueden cortar: su ancho es lo mínimo que ocupan.
        face.environment(\.isStretched, width != nil && kind.fillsWidth)
            .frame(width: kind.fillsWidth ? width : nil)
            .frame(minWidth: width)
    }

    @ViewBuilder private var face: some View {
        let services = model.services
        switch kind {
        case .calendar: CalendarFace(calendar: services.calendar, compact: item.compact)
        case .clock: ClockFace(compact: item.compact, seconds: item.showsSeconds)
        case .reminders: RemindersFace(calendar: services.calendar, compact: item.compact)
        case .timer: TimerFace(timer: services.timer, compact: item.compact)
        case .music: MusicFace(media: services.media, compact: item.compact)
        case .shelf: ShelfFace(shelf: services.shelf, compact: item.compact)
        case .airdrop: AirDropFace(compact: item.compact)
        case .weather: WeatherFace(weather: services.weather, compact: item.compact)
        case .meetings: MeetingsFace(calendar: services.calendar, compact: item.compact)
        case .mail: MailFace(mail: services.mail, compact: item.compact)
        case .audio: AudioFace(audio: services.audio, compact: item.compact)
        case .plan: PlanFace(plan: services.plan, compact: item.compact)
        case .ask: Face(title: "Pregunta", subtitle: "A Claude o ChatGPT", compact: item.compact) { Image(systemName: "text.bubble") }
        case .quick: QuickFace(actions: services.quick, compact: item.compact)
        case .shortcuts: ShortcutsFace(shortcuts: services.shortcuts, compact: item.compact)
        case .clipboard: ClipboardFace(clipboard: services.clipboard, compact: item.compact)
        case .note: NoteFace(notes: services.notes, compact: item.compact)
        case .cpu: CPUFace(stats: services.stats, compact: item.compact)
        case .memory: MemoryFace(stats: services.stats, compact: item.compact)
        case .battery: BatteryFace(battery: services.battery, accessories: services.accessories, compact: item.compact)
        case .agents: AgentsFace(agents: services.agents, compact: item.compact)
        case .hydration: HydrationFace(hydration: services.hydration, compact: item.compact)
        case .launchpad: SymbolFace(symbol: "square.grid.3x3.fill")
        case .trash:
            AppIconFace(icon: NSImage(named: services.trash.isFull ? NSImage.trashFullName : NSImage.trashEmptyName) ?? NSImage(),
                        isActive: false, isRunning: false, isDimmed: false)
        case .settings: SymbolFace(symbol: "gearshape")
        case .minimized: MinimizedFace(item: item.id)
        case .openApps: EmptyView()
        }
    }
}

/// La cara común: un icono y una o dos líneas. En compacto, solo el icono.
struct Face<Icon: View>: View {
    let title: String
    var subtitle: String?
    var compact = false
    /// Con la altura de fábrica; crece con ella, igual que la letra.
    var maxWidth: CGFloat = 160
    @ViewBuilder let icon: Icon
    @Environment(\.metrics) private var metrics
    @Environment(\.isStretched) private var isStretched

    var body: some View {
        HStack(spacing: metrics.height * 0.15) {
            icon.font(.system(size: metrics.symbol, weight: .medium))
                .frame(minWidth: metrics.symbol * 1.1)
            if !compact {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: metrics.title, weight: .semibold).monospacedDigit())
                    if metrics.hasTwoLines, let subtitle {
                        Text(subtitle).font(.system(size: metrics.subtitle).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: isStretched ? .infinity : maxWidth * metrics.height / Metrics.reference, alignment: .leading)
                .fixedSize(horizontal: !isStretched, vertical: false)
            }
        }
        .padding(.horizontal, metrics.height * (compact ? 0.1 : 0.14))
        // Solo con el icono ocupa lo mismo que una app.
        .frame(minWidth: compact ? metrics.slot : nil)
        .frame(height: metrics.height)
    }
}

struct SymbolFace: View {
    let symbol: String
    @Environment(\.metrics) private var metrics

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: metrics.height * 0.42, weight: .medium))
            .frame(width: metrics.slot, height: metrics.height)
    }
}

// MARK: - Tiempo

private struct CalendarFace: View {
    @ObservedObject var calendar: ServicioCalendario
    let compact: Bool
    @Environment(\.metrics) private var metrics

    var body: some View {
        TimelineView(.everyMinute) { context in
            let event = calendar.eventos.first { $0.endDate > context.date }
            Face(title: event?.title ?? primeraMayuscula(formatoDia.string(from: context.date)),
                 subtitle: event.map { when($0, context.date) } ?? (calendar.accesoEventos ? "Sin eventos" : nil),
                 compact: compact) {
                VStack(spacing: metrics.stack) {
                    Figure(text: Text(context.date, format: .dateTime.month(.abbreviated)), size: metrics.height * 0.19, weight: .bold)
                        .textCase(.uppercase)
                        .foregroundStyle(.red)
                    Figure(text: Text(context.date, format: .dateTime.day()), size: metrics.height * 0.4)
                }
            }
        }
    }

    private func when(_ event: EKEvent, _ now: Date) -> String {
        if event.isAllDay { return Calendar.current.isDateInTomorrow(event.startDate) ? "Mañana, todo el día" : "Hoy, todo el día" }
        if event.startDate <= now { return "Ahora" }
        let day = Calendar.current.isDateInTomorrow(event.startDate) ? "Mañana " : ""
        return "\(day)\(formatoHora.string(from: event.startDate)) · \(textoRelativo(hasta: event.startDate, desde: now))"
    }
}

private struct ClockFace: View {
    let compact: Bool
    let seconds: Bool
    @Environment(\.metrics) private var metrics

    var body: some View {
        if seconds {
            TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: Date.now.timeIntervalSinceReferenceDate.rounded(.down)), by: 1)) { face($0.date) }
        } else {
            TimelineView(.everyMinute) { face($0.date) }
        }
    }

    private func face(_ date: Date) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            let time = Text(date, format: seconds ? .dateTime.hour().minute().second() : .dateTime.hour().minute())
            if compact || !metrics.hasTwoLines {
                Figure(text: time, size: metrics.height * 0.36)
            } else {
                time.font(.system(size: metrics.height * 0.33, weight: .semibold).monospacedDigit())
                Text(date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: metrics.subtitle)).foregroundStyle(.secondary)
            }
        }
        .fixedSize()
        .padding(.horizontal, metrics.height * 0.14)
        .frame(height: metrics.height)
    }
}

private struct RemindersFace: View {
    @ObservedObject var calendar: ServicioCalendario
    let compact: Bool

    var body: some View {
        let count = calendar.recordatorios.count
        Face(title: calendar.recordatorios.first?.title ?? (calendar.accesoRecordatorios ? "Todo hecho" : "Recordatorios"),
             subtitle: count > 0 ? "\(count) pendiente\(count == 1 ? "" : "s")" : nil, compact: compact) {
            Image(systemName: "checklist").badge(compact ? count : 0)
        }
    }
}

private struct TimerFace: View {
    @ObservedObject var timer: ServicioTemporizador
    let compact: Bool
    @Environment(\.metrics) private var metrics

    var body: some View {
        if timer.activo {
            // En pausa la cuenta no cambia y no hace falta redibujar.
            TimelineView(.animation(minimumInterval: 1, paused: timer.enPausa)) { context in
                Face(title: formatearDuracion(timer.restante(en: context.date)),
                     subtitle: timer.enPausa ? "En pausa" : timer.modo == .libre ? "Temporizador" : timer.modo == .pomodoroTrabajo ? "Concentración" : "Descanso") {
                    Ring(value: 1 - timer.progreso(en: context.date), color: .orange, width: metrics.line)
                        .frame(width: metrics.art, height: metrics.art)
                }
            }
        } else {
            Face(title: "Temporizador", subtitle: "Pulsa para empezar", compact: compact) { Image(systemName: "timer") }
        }
    }
}

// MARK: - Contenido

private struct MusicFace: View {
    @ObservedObject var media: ServicioMultimedia
    let compact: Bool
    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(spacing: 0) {
            Face(title: media.pista?.titulo ?? "Nada sonando", subtitle: media.pista.map { $0.artista.isEmpty ? media.nombreApp ?? "" : $0.artista },
                 compact: compact, maxWidth: 170) {
                if media.pista != nil {
                    Caratula(imagen: media.imagen, lado: metrics.art, radio: metrics.art * 0.24)
                } else {
                    Image(systemName: "music.note")
                }
            }
            if media.pista != nil, !compact {
                control(media.reproduciendo ? "pause.fill" : "play.fill", "Reproducir o pausar") { media.alternarReproduccion() }
                control("forward.fill", "Siguiente") { media.siguiente() }
            }
        }
    }

    private func control(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.system(size: metrics.symbol * 0.7))
            .frame(width: metrics.height * 0.46, height: metrics.height)
            .contentShape(.rect)
    }
}

private struct ShelfFace: View {
    @ObservedObject var shelf: BandejaArchivos
    let compact: Bool

    var body: some View {
        let count = shelf.archivos.count
        Face(title: "Bandeja", subtitle: count == 0 ? "Suelta archivos aquí" : "\(count) archivo\(count == 1 ? "" : "s")", compact: compact) {
            Image(systemName: count == 0 ? "tray.and.arrow.down" : "tray.full.fill")
        }
    }
}

private struct ClipboardFace: View {
    @ObservedObject var clipboard: ServicioPortapapeles
    let compact: Bool

    var body: some View {
        Face(title: clipboard.elementos.first.map { $0.titulo.prefix(80).replacingOccurrences(of: "\n", with: " ") } ?? "Portapapeles",
             subtitle: clipboard.elementos.isEmpty ? "Vacío" : "Último copiado", compact: compact, maxWidth: 140) {
            Image(systemName: "doc.on.clipboard")
        }
    }
}

private struct NoteFace: View {
    let notes: QuickNotes
    let compact: Bool

    var body: some View {
        Face(title: notes.notes.first?.title ?? "Notas rápidas",
             subtitle: notes.notes.isEmpty ? "Pulsa para escribir" : notes.notes.count == 1 ? "1 nota" : "\(notes.notes.count) notas",
             compact: compact, maxWidth: 140) {
            Image(systemName: "note.text")
        }
    }
}

// MARK: - Estado

private struct CPUFace: View {
    let stats: SystemStats
    let compact: Bool
    @Environment(\.metrics) private var metrics
    @Environment(\.isStretched) private var isStretched

    var body: some View {
        Meterlike(symbol: "cpu", value: stats.cpu, detail: compact ? nil : "Procesador") {
            if !compact {
                Sparkline(values: stats.cpuHistory)
                    .stroke(.primary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(minWidth: metrics.height * 0.3, idealWidth: metrics.height * 0.9, maxWidth: isStretched ? .infinity : metrics.height * 0.9)
                    .frame(height: metrics.height * 0.36)
            }
        }
    }
}

private struct MemoryFace: View {
    let stats: SystemStats
    let compact: Bool

    var body: some View {
        Meterlike(symbol: "memorychip", value: stats.memoryFraction, detail: compact ? nil : stats.memoryUsed.memoryText) { EmptyView() }
    }
}

/// Anillo con el símbolo dentro, porcentaje y un detalle.
private struct Meterlike<Extra: View>: View {
    let symbol: String
    let value: Double
    let detail: String?
    @ViewBuilder let extra: Extra
    @Environment(\.metrics) private var metrics
    @Environment(\.isStretched) private var isStretched

    var body: some View {
        HStack(spacing: metrics.height * 0.13) {
            ZStack {
                Ring(value: value, width: metrics.line)
                Image(systemName: symbol).font(.system(size: metrics.height * 0.24))
            }
            .frame(width: metrics.art, height: metrics.art)
            VStack(alignment: .leading, spacing: 0) {
                Percentage(value: value, size: metrics.title)
                if metrics.hasTwoLines, let detail {
                    Text(detail).font(.system(size: metrics.subtitle).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            extra
        }
        .fixedSize(horizontal: !isStretched, vertical: true)
        .padding(.horizontal, metrics.height * 0.14)
        .frame(height: metrics.height)
    }
}

private struct BatteryFace: View {
    @ObservedObject var battery: ServicioBateria
    let accessories: Accessories
    let compact: Bool

    var body: some View {
        if !battery.tieneBateria, let lowest = accessories.devices.first {
            // En un Mac de sobremesa interesa el accesorio al que menos le queda.
            Face(title: "\(lowest.level) %", subtitle: lowest.name, compact: compact) { Image(systemName: lowest.symbol) }
        } else {
            mac
        }
    }

    private var mac: some View {
        Face(title: battery.tieneBateria ? "\(battery.nivel) %" : "Sin batería",
             subtitle: battery.tieneBateria ? (battery.cargando ? "Cargando" : battery.conectado ? "Conectada" : "En uso") : "Corriente", compact: compact) {
            Image(systemName: battery.tieneBateria ? battery.simbolo : "powerplug")
        }
    }
}

private struct AgentsFace: View {
    @ObservedObject var agents: ServicioAgentes
    let compact: Bool
    @Environment(\.metrics) private var metrics

    var body: some View {
        Face(title: title, subtitle: subtitle, compact: compact) {
            // El indicador es el del notch, de tamaño fijo.
            if agents.activas.isEmpty { Image(systemName: "sparkles") } else {
                IndicadorAgentes(agentes: agents).scaleEffect(metrics.art / 22).frame(width: metrics.art, height: metrics.art)
            }
        }
    }

    private var title: String {
        if let waiting = agents.esperando.first { return waiting.titulo }
        return agents.trabajando.first?.titulo ?? "Agentes"
    }

    private var subtitle: String {
        if !agents.esperando.isEmpty { return "Necesita tu respuesta" }
        if !agents.trabajando.isEmpty { return "\(formatearTokens(agents.tokensEnCurso)) tokens" }
        return agents.sesiones.isEmpty ? "Ninguno abierto" : "Todo terminado"
    }
}

private struct HydrationFace: View {
    let hydration: Hydration
    let compact: Bool
    @Environment(\.metrics) private var metrics

    var body: some View {
        Face(title: "\(hydration.glasses) de \(hydration.goal)", subtitle: "Vasos de agua", compact: compact) {
            ZStack {
                Ring(value: hydration.progress, color: .cyan, width: metrics.line)
                Image(systemName: "drop.fill").font(.system(size: metrics.height * 0.3)).foregroundStyle(.cyan)
            }
            .frame(width: metrics.art, height: metrics.art)
        }
    }
}
