import EventKit
import SwiftUI

// MARK: - AirDrop

struct AirDropFace: View {
    let compact: Bool
    var body: some View { Face(title: "AirDrop", subtitle: "Suelta para enviar", compact: compact) { AirDropMark() } }
}

/// Las ondas de AirDrop, que no están entre los símbolos del sistema.
private struct AirDropMark: View {
    @Environment(\.metrics) private var metrics

    var body: some View {
        let side = metrics.symbol * 1.25
        ZStack {
            ForEach(0..<3) { ring in
                // Un arco abierto por abajo.
                Circle().trim(from: 0.12, to: 0.88)
                    .stroke(style: StrokeStyle(lineWidth: side * 0.085, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: side * (0.36 + 0.29 * CGFloat(ring)), height: side * (0.36 + 0.29 * CGFloat(ring)))
            }
            Circle().frame(width: side * 0.15, height: side * 0.15)
        }
        // Abierto por abajo, su centro queda algo alto.
        .offset(y: side * 0.06)
        .frame(width: side, height: side)
    }
}

struct AirDropPanel: View {
    @ObservedObject var shelf: BandejaArchivos
    @Environment(BarModel.self) private var model
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 10) {
            VistaVacia(icono: "square.and.arrow.up", texto: "Suelta aquí lo que quieras enviar", detalle: "Después eliges a quién")
                .background {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.2)), style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                }
                .contentShape(.rect)
                .onDrop(of: [.fileURL], isTargeted: $isTargeted) { $0.loadFiles { model.airDrop($0) } }
            HStack {
                Button("Elegir archivos…") { model.chooseForAirDrop() }
                if !shelf.archivos.isEmpty { Button("Enviar la bandeja (\(shelf.archivos.count))") { model.airDrop(shelf.archivos) } }
                Spacer()
                Button("Abrir en el Finder") { model.openAirDrop() }
            }
            .font(.callout)
        }
    }
}

extension [NSItemProvider] {
    /// Todos los archivos soltados juntos, de una vez.
    func loadFiles(_ use: @escaping ([URL]) -> Void) -> Bool {
        Task {
            var files: [URL] = []
            for provider in self { if let file = await provider.file() { files.append(file) } }
            if !files.isEmpty { use(files) }
        }
        return true
    }
}

private extension NSItemProvider {
    func file() async -> URL? {
        await withCheckedContinuation { done in
            _ = loadObject(ofClass: URL.self) { @Sendable url, _ in done.resume(returning: url) }
        }
    }
}

// MARK: - Sonido

struct AudioFace: View {
    let audio: AudioOutput
    let compact: Bool

    var body: some View {
        Face(title: audio.isMuted ? "Silencio" : audio.volume.map { "\(Int(($0 * 100).rounded())) %" } ?? "Sonido", subtitle: audio.current?.name, compact: compact, maxWidth: 120) {
            Image(systemName: audio.symbol)
        }
    }
}

extension AudioOutput {
    var symbol: String {
        guard !isMuted, volume != 0 else { return "speaker.slash.fill" }
        return switch volume ?? 1 {
        case ..<0.34: "speaker.wave.1.fill"
        case ..<0.67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}

struct AudioPanel: View {
    let audio: AudioOutput

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button(audio.isMuted ? "Devolver el sonido" : "Silenciar", systemImage: audio.symbol) { audio.toggleMuted() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).font(.title3).frame(width: 30)
                if let volume = audio.volume {
                    LevelSlider(value: volume) { audio.setVolume($0) }.opacity(audio.isMuted ? 0.45 : 1)
                    Text("\(Int((volume * 100).rounded())) %").font(.callout.monospacedDigit()).frame(width: 46, alignment: .trailing)
                } else {
                    Text("Esta salida no se regula desde el Mac").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                }
            }
            Text("Salida").font(.callout.weight(.medium)).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(audio.devices) { device in
                        RowButton { audio.use(device) } label: {
                            HStack {
                                Image(systemName: device.symbol).frame(width: 24)
                                Text(device.name).lineLimit(1)
                                Spacer()
                                if device == audio.current { Image(systemName: "checkmark").fontWeight(.semibold) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// El `Slider` de macOS se apaga en una ventana sin foco, y la barra nunca lo tiene.
private struct LevelSlider: View {
    let value: Double
    let change: (Double) -> Void

    var body: some View {
        GeometryReader { area in
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) { Capsule().fill(.primary).frame(width: max(area.size.height, area.size.width * value)) }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { change($0.location.x / max(area.size.width, 1)) })
        }
        .frame(height: 14)
        .accessibilityElement()
        .accessibilityLabel("Volumen")
        .accessibilityValue("\(Int((value * 100).rounded())) %")
        .accessibilityAdjustableAction { change(value + ($0 == .increment ? 0.05 : -0.05)) }
    }
}

// MARK: - Videollamadas

struct MeetingsFace: View {
    @ObservedObject var calendar: ServicioCalendario
    let compact: Bool

    var body: some View {
        TimelineView(.everyMinute) { context in
            let next = calendar.meetings(at: context.date).first
            Face(title: next?.event.title ?? "Videollamadas", subtitle: next.map { when($0.event, context.date) } ?? (calendar.accesoEventos ? "Ninguna próxima" : "Falta permiso"), compact: compact) {
                Image(systemName: "video")
            }
        }
    }

    private func when(_ event: EKEvent, _ now: Date) -> String {
        event.startDate <= now ? "Ahora" : "\(event.day)\(formatoHora.string(from: event.startDate)) · \(textoRelativo(hasta: event.startDate, desde: now))"
    }
}

private extension EKEvent {
    var day: String { Calendar.current.isDateInTomorrow(startDate) ? "Mañana " : "" }
}

private extension ServicioCalendario {
    /// Las de hoy y mañana que tienen enlace.
    func meetings(at now: Date) -> [(event: EKEvent, link: URL)] {
        eventos.compactMap { event in
            guard event.endDate > now, !event.isAllDay, let link = enlaceReunion(event) else { return nil }
            return (event, link)
        }
    }
}

struct MeetingsPanel: View {
    @ObservedObject var calendar: ServicioCalendario
    @Environment(BarModel.self) private var model

    var body: some View {
        TimelineView(.everyMinute) { context in
            let meetings = calendar.meetings(at: context.date)
            if !calendar.accesoEventos {
                VStack {
                    VistaVacia(icono: "calendar.badge.exclamationmark", texto: "Falta el permiso de Calendario")
                    Button("Permitir") { Task { await calendar.solicitarAcceso() } }
                }
            } else if meetings.isEmpty {
                VistaVacia(icono: "video.slash", texto: "Sin videollamadas", detalle: "Aparecen las de hoy y mañana con enlace de Zoom, Meet, Teams, Webex o FaceTime")
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(meetings, id: \.link) { meeting in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(meeting.event.title ?? "Sin título").fontWeight(.medium).lineLimit(1)
                                    Text("\(meeting.event.day)\(formatoHora.string(from: meeting.event.startDate)) – \(formatoHora.string(from: meeting.event.endDate))")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Unirse") {
                                    model.open = nil
                                    NSWorkspace.shared.open(meeting.link)
                                }
                            }
                            .padding(10)
                            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Correo

struct MailFace: View {
    let mail: MailBox
    let compact: Bool

    var body: some View {
        Face(title: title, subtitle: subtitle, compact: compact) { Image(systemName: mail.unread > 0 ? "envelope.badge" : "envelope").badge(compact ? mail.unread : 0) }
    }

    private var title: String {
        guard mail.state == .ready else { return "Correo" }
        return mail.messages.first { !$0.isRead }?.sender ?? "Todo leído"
    }

    private var subtitle: String {
        switch mail.state {
        case .closed: "Mail está cerrado"
        case .reading: "Leyendo…"
        case .denied: "Falta permiso"
        case .failed: "Mail no contesta"
        case .ready: mail.unread == 0 ? "Sin correo nuevo" : "\(mail.unread) sin leer"
        }
    }
}

struct MailPanel: View {
    let mail: MailBox
    @Environment(BarModel.self) private var model

    var body: some View {
        VStack(spacing: 8) {
            switch mail.state {
            case .closed: VistaVacia(icono: "envelope", texto: "Mail está cerrado", detalle: "Ábrelo y aquí saldrán los últimos mensajes")
            case .reading: VistaVacia(icono: "envelope", texto: "Leyendo la bandeja…")
            case .failed: VistaVacia(icono: "envelope", texto: "Mail no contesta", detalle: "Se volverá a probar en un minuto")
            case .denied:
                VistaVacia(icono: "lock", texto: "macOS no deja leer Mail", detalle: "Permítelo en Automatización, dentro de Isles")
                Button("Abrir Ajustes del Sistema") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(url) }
                }
            case .ready where mail.messages.isEmpty: VistaVacia(icono: "tray", texto: "La bandeja está vacía")
            case .ready:
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(mail.messages) { message in
                            RowButton {
                                model.open = nil
                                mail.open(message)
                            } label: { row(message) }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Abrir Mail", systemImage: "arrow.up.forward.app") {
                    model.open = nil
                    mail.openMail()
                }
            }
            .font(.callout)
        }
        .onAppear { mail.refresh() }
    }

    private func row(_ message: MailBox.Message) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(.tint).frame(width: 7, height: 7).opacity(message.isRead ? 0 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(message.sender).fontWeight(message.isRead ? .regular : .semibold)
                    Spacer()
                    Text(message.date, format: Calendar.current.isDateInToday(message.date) ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(message.subject).font(.callout).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
    }
}

// MARK: - Acciones rápidas y atajos

struct QuickFace: View {
    let actions: QuickActions
    let compact: Bool

    var body: some View {
        Face(title: "Acciones", subtitle: actions.isAwake ? "El Mac no duerme" : "\(QuickAction.allCases.count) a mano", compact: compact) {
            Image(systemName: actions.isAwake ? "cup.and.saucer.fill" : "bolt.fill")
        }
    }
}

struct QuickPanel: View {
    let actions: QuickActions
    let audio: AudioOutput
    @Environment(BarModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                ForEach(QuickAction.allCases) { action in
                    Tile(action: action, isOn: action == .awake && actions.isAwake || action == .mute && audio.isMuted) {
                        actions.run(action) { model.open = nil }
                    }
                }
            }
            if let notice = actions.notice { Text(notice).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center) }
        }
        .onAppear { actions.clearNotice() }
    }

    private struct Tile: View {
        let action: QuickAction
        let isOn: Bool
        let run: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: run) {
                VStack(spacing: 5) {
                    Image(systemName: action.symbol).font(.system(size: 19)).frame(height: 24)
                    Text(action.title).font(.caption).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 3)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(isHovered ? 0.14 : 0.06)), in: .rect(cornerRadius: 12, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(action.help)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

struct ShortcutsFace: View {
    let shortcuts: ShortcutList
    let compact: Bool

    var body: some View {
        Face(title: "Atajos", subtitle: shortcuts.running.first.map { "En marcha: \($0)" } ?? "De la app Atajos", compact: compact) {
            Image(systemName: shortcuts.running.isEmpty ? "square.2.layers.3d.fill" : "hourglass")
        }
    }
}

struct ShortcutsPanel: View {
    let shortcuts: ShortcutList
    @Environment(BarModel.self) private var model
    @State private var search = ""

    var body: some View {
        VStack(spacing: 8) {
            if let names = shortcuts.names, !names.isEmpty {
                if names.count > 8 { TextField("Buscar", text: $search).textFieldStyle(.roundedBorder) }
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(names.filter { search.isEmpty || $0.localizedStandardContains(search) }, id: \.self) { name in
                            RowButton { shortcuts.run(name) } label: {
                                HStack {
                                    Image(systemName: "square.2.layers.3d").frame(width: 22)
                                    Text(name).lineLimit(1)
                                    Spacer()
                                    if shortcuts.running.contains(name) {
                                        Image(systemName: "hourglass")
                                    } else if shortcuts.failed == name {
                                        Text("No ha terminado bien").font(.caption).foregroundStyle(.orange)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                VistaVacia(icono: "square.2.layers.3d", texto: shortcuts.names == nil ? "Buscando tus atajos…" : "Aún no tienes atajos", detalle: shortcuts.names == nil ? nil : "Créalos en la app Atajos")
            }
            HStack {
                Spacer()
                Button("Abrir Atajos", systemImage: "arrow.up.forward.app") {
                    model.open = nil
                    shortcuts.openApp()
                }
            }
            .font(.callout)
        }
        .onAppear { shortcuts.load() }
    }
}

// MARK: - Inteligencia artificial

struct PlanFace: View {
    let plan: PlanUsage
    let compact: Bool
    @Environment(\.metrics) private var metrics

    var body: some View {
        TimelineView(.everyMinute) { context in
            let session = plan.latest?.session(at: context.date), week = plan.latest?.week(at: context.date)
            Face(title: session.map { "Sesión \(percent($0))" } ?? week.map { "Semana \(percent($0))" } ?? "Plan de Claude",
                 subtitle: session != nil ? week.map { "Semana \(percent($0))" } : week == nil ? "Sin datos" : plan.latest.map { "De \(ago($0.date, context.date))" }, compact: compact) {
                ZStack {
                    Ring(value: session ?? week ?? 0, width: metrics.line)
                    Image(systemName: "gauge.with.needle").font(.system(size: metrics.height * 0.24))
                }
                .frame(width: metrics.art, height: metrics.art)
            }
        }
    }
}

private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }
private func ago(_ date: Date, _ now: Date) -> String { now.timeIntervalSince(date) < 60 ? "ahora" : date.formatted(.relative(presentation: .numeric)) }

struct PlanPanel: View {
    let plan: PlanUsage

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let sample = plan.latest {
                VStack(alignment: .leading, spacing: 12) {
                    row("Sesión de 5 horas", sample.session(at: context.date), past: "La última ya ha terminado")
                    row("Semana", sample.week(at: context.date), past: "Sin datos recientes")
                    Text("Lo apunta la app de Claude. Dato de \(ago(sample.date, context.date)).").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                VistaVacia(icono: "gauge.with.needle", texto: "Sin datos del plan", detalle: "Los apunta la app de Claude para Mac cuando la abres con tu cuenta")
            }
        }
    }

    private func row(_ title: String, _ value: Double?, past: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(value.map(percent) ?? past).monospacedDigit().foregroundStyle(value == nil ? .secondary : .primary)
            }
            Meter(value: value ?? 0)
        }
    }
}

struct AskPanel: View {
    @Environment(BarModel.self) private var model
    @AppStorage("preguntarA") private var assistant = Assistant.claude
    @State private var question = ""
    @FocusState private var isFocused: Bool

    enum Assistant: String, CaseIterable {
        case claude = "Claude", chatGPT = "ChatGPT"

        func url(for question: String) -> URL? {
            var url: URLComponents
            switch self {
            case .claude:
                // La app, si está; si no, la web.
                let hasApp = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "claude://claude.ai/new")!) != nil
                url = URLComponents(string: hasApp ? "claude://claude.ai/new" : "https://claude.ai/new")!
            case .chatGPT: url = URLComponents(string: "https://chatgpt.com/")!
            }
            url.queryItems = [URLQueryItem(name: "q", value: question)]
            // `queryItems` deja pasar el «+», que la web lee como un espacio.
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return url.url
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Preguntar a", selection: $assistant) { ForEach(Assistant.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).labelsHidden()
            TextField("Escribe tu pregunta", text: $question, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(3, reservesSpace: true)
                .padding(10).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12, style: .continuous))
                .focused($isFocused)
                .onSubmit(ask)
            HStack {
                Text("Se abre en \(assistant.rawValue)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Preguntar", action: ask).disabled(trimmed.isEmpty)
            }
        }
        .onAppear { isFocused = true }
    }

    private var trimmed: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func ask() {
        guard !trimmed.isEmpty, let url = assistant.url(for: trimmed) else { return }
        model.open = nil
        NSWorkspace.shared.open(url)
    }
}
