import EventKit
import SwiftUI

/// El panel que se abre al pulsar un elemento.
struct ItemPanel: View {
    let item: ItemConfig
    @Environment(BarModel.self) private var model

    static func size(of item: ItemConfig) -> CGSize {
        if case .widget(let kind) = item.content, let size = kind.panelSize { return size }
        return CGSize(width: 340, height: 380)
    }

    var body: some View {
        switch item.content {
        case .widget(let kind): widget(kind).padding(16)
        // Las carpetas se despliegan aparte, en `FolderPopup`.
        case .folder, .app: EmptyView()
        }
    }

    @ViewBuilder private func widget(_ kind: WidgetKind) -> some View {
        let services = model.services
        switch kind {
        case .calendar, .clock: CalendarPanel(calendar: services.calendar)
        case .cpu, .memory: SystemPanel(stats: services.stats)
        case .music: VistaReproductor(multimedia: services.media)
        case .timer: VistaTemporizador(temporizador: services.timer)
        case .reminders: titled(kind) { VistaRecordatorios(calendario: services.calendar) }
        case .shelf:
            VistaBandeja(bandeja: services.shelf, conAirDrop: false)
                .onDrop(of: [.fileURL], isTargeted: nil) { $0.loadFiles { services.shelf.anadir($0) } }
        case .airdrop: AirDropPanel(shelf: services.shelf)
        case .weather: WeatherPanel(weather: services.weather)
        case .meetings: titled(kind) { MeetingsPanel(calendar: services.calendar) }
        case .mail: titled(kind) { MailPanel(mail: services.mail) }
        case .audio: AudioPanel(audio: services.audio)
        case .plan: titled(kind) { PlanPanel(plan: services.plan) }
        case .ask: AskPanel()
        case .quick: titled(kind) { QuickPanel(actions: services.quick, audio: services.audio) }
        case .shortcuts: titled(kind) { ShortcutsPanel(shortcuts: services.shortcuts) }
        case .clipboard: ClipboardPanel(clipboard: services.clipboard, notes: services.notes)
        case .agents: titled(kind) { VistaAgentes(agentes: services.agents) }
        case .note: titled(kind) { NotesPanel(notes: services.notes) }
        case .battery: BatteryPanel(battery: services.battery, accessories: services.accessories)
        case .hydration: HydrationPanel(hydration: services.hydration)
        case .launchpad, .openApps, .minimized, .trash, .settings: EmptyView()
        }
    }

    private func titled(_ kind: WidgetKind, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(kind.title, systemImage: kind.symbol).font(.headline)
            content().frame(maxHeight: .infinity)
        }
    }
}

// MARK: - Calendario

private struct CalendarPanel: View {
    @ObservedObject var calendar: ServicioCalendario
    @Environment(BarModel.self) private var model

    var body: some View {
        VStack(spacing: 12) {
            TimelineView(.everyMinute) { context in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(greeting(at: context.date)).font(.title3.weight(.semibold))
                        Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: 34, weight: .semibold).monospacedDigit())
                }
            }
            MonthCard()
            VistaCalendario(calendario: calendar).frame(maxHeight: .infinity)
            HStack {
                Spacer()
                Button("Abrir Calendario", systemImage: "arrow.up.forward.app") { model.openCalendar() }
            }
            .font(.callout)
        }
    }

    private func greeting(at date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 6..<13: "Buenos días"
        case 13..<21: "Buenas tardes"
        default: "Buenas noches"
        }
    }
}

private struct MonthCard: View {
    @State private var month = Date.now
    @Environment(\.calendar) private var calendar

    var body: some View {
        Card {
            HStack {
                Text(month, format: .dateTime.month(.wide).year()).font(.headline)
                Spacer()
                Button("Mes anterior", systemImage: "chevron.left") { move(-1) }
                Button("Hoy", systemImage: "circle.fill") { month = .now }
                    .imageScale(.small)
                    .disabled(calendar.isDate(month, equalTo: .now, toGranularity: .month))
                Button("Mes siguiente", systemImage: "chevron.right") { move(1) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)

            Grid(horizontalSpacing: 0, verticalSpacing: 2) {
                GridRow {
                    ForEach(Array(MonthGrid.weekdaySymbols(calendar: calendar).enumerated()), id: \.offset) { _, symbol in
                        Text(symbol).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                }
                ForEach(Array(MonthGrid(containing: month, calendar: calendar).weeks.enumerated()), id: \.offset) { _, week in
                    GridRow {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in DayCell(day: day) }
                    }
                }
            }
        }
    }

    private func move(_ months: Int) {
        month = calendar.date(byAdding: .month, value: months, to: month) ?? month
    }
}

private struct DayCell: View {
    let day: Date?
    @Environment(\.calendar) private var calendar
    @Environment(\.barConfig) private var config

    var body: some View {
        let isToday = day.map(calendar.isDateInToday) ?? false
        Text(day.map { "\(calendar.component(.day, from: $0))" } ?? " ")
            .font(.callout.monospacedDigit().weight(isToday ? .bold : .regular))
            .foregroundStyle(isToday ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(width: 26, height: 26)
            .background { if isToday { Circle().fill(Color(hex: config.accent) ?? .red) } }
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Sistema

private struct SystemPanel: View {
    let stats: SystemStats

    var body: some View {
        VStack(spacing: 10) {
            Card {
                HStack {
                    Label("Procesador", systemImage: "cpu").foregroundStyle(.secondary)
                    Spacer()
                    Percentage(value: stats.cpu, size: 13)
                }
                Sparkline(values: stats.cpuHistory)
                    .stroke(.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(maxHeight: .infinity)
            }
            Card {
                HStack {
                    Label("Memoria", systemImage: "memorychip").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(stats.memoryUsed.memoryText) de \(stats.memoryTotal.memoryText)").monospacedDigit()
                }
                Meter(value: stats.memoryFraction)
            }
        }
    }
}

private struct BatteryPanel: View {
    @ObservedObject var battery: ServicioBateria
    let accessories: Accessories

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if battery.tieneBateria { mac }
            if accessories.devices.isEmpty {
                if !battery.tieneBateria {
                    VistaVacia(icono: "powerplug", texto: "Este Mac no tiene batería", detalle: "Aquí saldrá la de los ratones, teclados y auriculares que la comuniquen")
                }
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(accessories.devices) { device in
                            HStack(spacing: 10) {
                                Image(systemName: device.symbol).frame(width: 24)
                                Text(device.name).lineLimit(1)
                                Spacer()
                                Meter(value: Double(device.level) / 100).frame(width: 60)
                                Text("\(device.level) %").monospacedDigit().foregroundStyle(device.level <= 15 ? .orange : .primary).frame(width: 46, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
        .onAppear { accessories.refresh() }
    }

    private var mac: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Batería", systemImage: battery.simbolo).font(.headline)
                    Spacer()
                    Text("\(battery.nivel) %").font(.title2.weight(.semibold).monospacedDigit())
                }
                Meter(value: Double(battery.nivel) / 100)
                Text(battery.cargando ? "Cargando" : battery.conectado ? "Conectada a la corriente" : "Usando la batería")
                    .font(.callout).foregroundStyle(.secondary)
            }
    }
}

private struct HydrationPanel: View {
    @Bindable var hydration: Hydration

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                ZStack {
                    Ring(value: hydration.progress, color: .cyan, width: 8)
                    Text("\(hydration.glasses)").font(.system(size: 26, weight: .bold).monospacedDigit())
                }
                .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 8) {
                    Text(hydration.glasses >= hydration.goal ? "¡Objetivo cumplido!" : "Faltan \(hydration.goal - hydration.glasses)")
                        .font(.headline)
                    HStack {
                        Button("Quitar un vaso", systemImage: "minus") { hydration.add(-1) }.disabled(hydration.glasses == 0)
                        Button("Añadir un vaso", systemImage: "plus") { hydration.add(1) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                Spacer(minLength: 0)
            }
            Stepper("Objetivo: \(hydration.goal) vasos", value: $hydration.goal, in: 1...20)
        }
        .onAppear { hydration.startDayIfNeeded() }
    }
}
