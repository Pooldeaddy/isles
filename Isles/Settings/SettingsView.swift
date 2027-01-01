import ServiceManagement
import SwiftUI

struct SettingsView: View {
    enum Page: String, CaseIterable, Identifiable {
        case modules = "Módulos", widgets = "Widgets", look = "Apariencia", behavior = "Comportamiento", notch = "Notch", permissions = "Permisos"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .modules: "square.stack.3d.up"
            case .widgets: "square.grid.2x2"
            case .look: "paintpalette"
            case .behavior: "cursorarrow.motionlines"
            case .notch: "capsule.tophalf.filled"
            case .permissions: "lock.shield"
            }
        }
    }

    @State private var page: Page? = .modules

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { Label($0.rawValue, systemImage: $0.symbol) }
                .navigationSplitViewColumnWidth(190)
        } detail: {
            Group {
                switch page ?? .modules {
                case .modules: ModulesPage()
                case .widgets: WidgetsPage()
                case .look: LookPage()
                case .behavior: BehaviorPage()
                case .notch: NotchPage()
                case .permissions: PermissionsPage()
                }
            }
            .navigationTitle((page ?? .modules).rawValue)
        }
    }
}

// MARK: - Módulos

private struct ModulesPage: View {
    @Environment(ConfigStore.self) private var config
    @Environment(BarModel.self) private var model
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var config = config
        Form {
            Section("Módulos") {
                Toggle(isOn: $config.barEnabled) {
                    Label { Text("Barra"); Text("Islas con tus apps y widgets en el borde de la pantalla") } icon: { Image(systemName: "dock.rectangle") }
                }
                Toggle(isOn: $config.notchEnabled) {
                    Label { Text("Notch"); Text("Una isla arriba con avisos, música, agenda y agentes") } icon: { Image(systemName: "capsule.tophalf.filled") }
                }
            }
            Section {
                Toggle(isOn: Binding { config.replacesDock } set: { model.setReplacesDock($0) }) {
                    Label { Text("Sustituir el Dock"); Text("Lo esconde mientras Isles está abierto y reserva el sitio de la barra") } icon: { Image(systemName: "arrow.left.arrow.right") }
                }
                .disabled(!config.barEnabled)
                if config.replacesDock, !model.windows.isTrusted {
                    LabeledContent("Falta Accesibilidad para reservar el sitio") {
                        Button("Permitir") { model.windows.askForTrust() }
                    }
                }
            } header: {
                Text("Dock de macOS")
            } footer: {
                Text("El Dock vuelve como estaba al apagar esto, al apagar la barra o al salir de Isles, aunque se cierre de golpe. macOS lo reinicia un momento en cada cambio.")
            }
            Section {
                Picker("Perfil activo", selection: $config.activeID) {
                    ForEach(config.profiles) { Text($0.name).tag($0.id) }
                }
                if let index = config.profiles.firstIndex(where: { $0.id == config.activeID }) {
                    TextField("Nombre", text: $config.profiles[index].name)
                }
                HStack {
                    Button("Duplicar") { config.duplicateActive() }
                    Button("Eliminar", role: .destructive) { config.removeActive() }.disabled(config.profiles.count < 2)
                }
            } header: {
                Text("Perfiles")
            } footer: {
                Text("Cada perfil es una barra distinta. Cámbialo desde el icono de Isles en la barra de menús.")
            }
            Section("Sistema") {
                Toggle("Abrir al iniciar sesión", isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, on in
                        guard on != (SMAppService.mainApp.status == .enabled) else { return }
                        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch {
                            opensAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                LabeledContent("Configuración") {
                    Button("Mostrar en el Finder") {
                        config.saveNow()
                        NSWorkspace.shared.activateFileViewerSelecting([config.url])
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Apariencia

private struct LookPage: View {
    @Environment(ConfigStore.self) private var config

    var body: some View {
        @Bindable var config = config
        Form {
            Section("Material") {
                Picker("Cristal", selection: $config.bar.material) {
                    Text("Liquid Glass").tag(BarConfig.Material.regular)
                    Text("Transparente").tag(BarConfig.Material.clear)
                    Text("Sólido").tag(BarConfig.Material.solid)
                }
                .pickerStyle(.segmented)
                Picker("Tema", selection: $config.bar.theme) {
                    Text("Automático").tag(BarConfig.Theme.system)
                    Text("Claro").tag(BarConfig.Theme.light)
                    Text("Oscuro").tag(BarConfig.Theme.dark)
                }
                .pickerStyle(.segmented)
                OptionalColor("Teñir el cristal", hex: $config.bar.tint, initial: "7A5CFF")
                if config.bar.tint != nil { Amount("Intensidad", $config.bar.tintStrength, 0.05...1, step: 0.05) { "\(Int(($0 * 100).rounded())) %" } }
                OptionalColor("Color de acento propio", hex: $config.bar.accent, initial: "FF7A3D")
                OptionalColor("Color propio de los globos", hex: $config.bar.badgeColor, initial: "0A84FF")
            }
            Section("Forma") {
                Amount("Altura", $config.bar.height, BarResize.heights, step: 2, text: points)
                Amount("Esquinas", $config.bar.roundness, 0.15...1, step: 0.05) { $0 > 0.97 ? "Cápsula" : "\(Int(($0 * 100).rounded())) %" }
                Amount("Espacio entre islas", $config.bar.gap, 2...32, step: 1, text: points)
                Amount("Separación del borde", $config.bar.margin, 0...60, step: 1, text: points)
            }
            Section("Texto") {
                Picker("Letra", selection: $config.bar.font) {
                    Text("Redondeada").tag(BarConfig.FontStyle.rounded)
                    Text("Sistema").tag(BarConfig.FontStyle.standard)
                    Text("Con serifa").tag(BarConfig.FontStyle.serif)
                    Text("Monoespaciada").tag(BarConfig.FontStyle.monospaced)
                }
            }
            Section {
                Button("Restablecer la apariencia") {
                    let fresh = BarConfig()
                    var bar = config.bar
                    (bar.material, bar.theme, bar.tint, bar.tintStrength, bar.accent, bar.badgeColor) = (fresh.material, fresh.theme, fresh.tint, fresh.tintStrength, fresh.accent, fresh.badgeColor)
                    (bar.height, bar.roundness, bar.gap, bar.margin, bar.font) = (fresh.height, fresh.roundness, fresh.gap, fresh.margin, fresh.font)
                    config.bar = bar
                }
            }
        }
        .formStyle(.grouped)
    }

    private func points(_ value: Double) -> String { "\(Int(value)) pt" }
}

// MARK: - Comportamiento

private struct BehaviorPage: View {
    @AppStorage(Ajuste.avisosMac) private var showsNoticesInNotch = true
    @Environment(ConfigStore.self) private var config
    @Environment(BarModel.self) private var model

    var body: some View {
        @Bindable var config = config
        Form {
            Section("Posición") {
                Picker("Borde", selection: $config.bar.edge) {
                    Text("Abajo").tag(BarConfig.Edge.bottom)
                    Text("Arriba").tag(BarConfig.Edge.top)
                }
                .pickerStyle(.segmented)
                Picker("Alineación", selection: $config.bar.alignment) {
                    Text("Izquierda").tag(BarConfig.Alignment.leading)
                    Text("Centro").tag(BarConfig.Alignment.center)
                    Text("Derecha").tag(BarConfig.Alignment.trailing)
                }
                .pickerStyle(.segmented)
                Picker("Pantallas", selection: $config.bar.screens) {
                    Text("Todas").tag(BarConfig.Screens.all)
                    Text("Solo la principal").tag(BarConfig.Screens.main)
                }
                Toggle("Ocultar hasta tocar el borde", isOn: $config.bar.autoHide)
                Toggle("Dejar sitio a otros docks, como Dock+", isOn: $config.bar.avoidsOtherDocks)
            }
            Section("Paneles") {
                Picker("Al abrirse", selection: $config.bar.panels) {
                    Text("Crecen desde la isla").tag(BarConfig.Panels.grow)
                    Text("Flotan encima").tag(BarConfig.Panels.float)
                }
                Picker("Movimiento", selection: $config.bar.motion) {
                    Text("Tranquilo").tag(BarConfig.Motion.calm)
                    Text("Normal").tag(BarConfig.Motion.normal)
                    Text("Con rebote").tag(BarConfig.Motion.bouncy)
                }
            }
            ClipboardSection(clipboard: model.services.clipboard)
            Section {
                Toggle("Mostrarlas en una isla sobre la barra", isOn: $config.bar.showsNotices)
                Toggle("Mostrarlas en el notch", isOn: $showsNoticesInNotch).disabled(!config.notchEnabled)
                Toggle("Ocultar las de macOS", isOn: Bindable(model.services.notices).replaces).disabled(!config.bar.showsNotices && !showsNoticesInNotch)
                if config.bar.showsNotices || showsNoticesInNotch, !model.windows.isTrusted {
                    LabeledContent("Falta Accesibilidad") { Button("Permitir") { model.windows.askForTrust() } }
                }
                ForEach(model.services.notices.muted, id: \.self) { app in
                    LabeledContent("Sin avisos de \(app)") { Button("Volver a mostrar") { model.services.notices.setMuted(app, false) } }
                }
            } header: {
                Text("Notificaciones de macOS")
            } footer: {
                Text("Al ocultar las de macOS se apartan de la pantalla nada más salir, aunque alguna puede llegar a asomar, y siguen guardándose en el Centro de notificaciones. Las que aquí no se fueran a ver salen donde siempre. Lo que macOS calla, por un modo de Concentración o porque se comparte la pantalla, tampoco sale aquí. Con el botón derecho sobre una dejas de ver aquí las de esa app.")
            }
            Section {
                Toggle("Mostrar el nombre al pasar el puntero", isOn: $config.bar.showsNames)
                Toggle("Previsualizar las ventanas al pasar el puntero", isOn: Binding { config.bar.previewsWindows } set: { model.setPreviewsWindows($0) })
                if config.bar.previewsWindows, !WindowShot.isAllowed {
                    LabeledContent("Falta Grabación de pantalla") {
                        Button("Permitir") {
                            // Si ya se negó, macOS no vuelve a preguntar: solo queda su propia ventana.
                            if !CGRequestScreenCaptureAccess(), let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
                Toggle("Señalar las apps abiertas", isOn: $config.bar.showsRunning)
                Toggle("Animar los iconos al abrir una app", isOn: $config.bar.bouncesOnLaunch)
                Toggle("Mostrar los globos de avisos", isOn: $config.bar.showsBadges)
                if config.bar.showsBadges || config.bar.previewsWindows || config.bar.activeClick == .cycle, !model.windows.isTrusted {
                    LabeledContent("Falta Accesibilidad") { Button("Permitir") { model.windows.askForTrust() } }
                }
                Picker("Al pulsar la app que está delante", selection: $config.bar.activeClick) {
                    Text("Nada").tag(BarConfig.ActiveClick.nothing)
                    Text("Pasar a otra de sus ventanas").tag(BarConfig.ActiveClick.cycle)
                    Text("Ocultarla").tag(BarConfig.ActiveClick.hide)
                }
                Toggle("Aumentar los iconos al pasar el puntero", isOn: $config.bar.magnify)
                if config.bar.magnify { Amount("Aumento", $config.bar.magnification, 1.05...1.6, step: 0.05) { "\(Int(($0 * 100).rounded())) %" } }
            } header: {
                Text("Apps")
            } footer: {
                Text("La previsualización enseña también las ventanas minimizadas, las que están a pantalla completa y las de otros escritorios. macOS pide Grabación de pantalla y puede hacer falta volver a abrir Isles. Las imágenes no se guardan. Para ir a una ventana concreta usa también Accesibilidad.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct ClipboardSection: View {
    @ObservedObject var clipboard: ServicioPortapapeles

    var body: some View {
        Section {
            Toggle("Conservar el historial al cerrar Isles", isOn: Binding { clipboard.conserva } set: { clipboard.conservar($0) })
        } header: {
            Text("Portapapeles")
        } footer: {
            Text("Guarda en este Mac, sin cifrar, lo último que has copiado: hasta 150 textos, imágenes y archivos. Lo que un gestor de contraseñas marca como secreto no se guarda. Al apagarlo se borra. Las notas rápidas se conservan siempre.")
        }
    }
}

// MARK: - Permisos

private struct PermissionsPage: View {
    @Environment(BarModel.self) private var model

    var body: some View { PermissionsForm(calendar: model.services.calendar) }
}

private struct PermissionsForm: View {
    @ObservedObject var calendar: ServicioCalendario

    var body: some View {
        Form {
            Section {
                row("Calendarios", calendar.accesoEventos, "Privacy_Calendars")
                row("Recordatorios", calendar.accesoRecordatorios, "Privacy_Reminders")
            } footer: {
                Text("Isles solo los pide si usas esos widgets. Nada sale de este Mac.")
            }
            Section("Música") {
                Text("Con el adaptador de NOTCH no hace falta permiso. Si macOS lo bloquea, Isles recurre a Música y Spotify y entonces macOS pide Automatización.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { calendar.recargar() }
    }

    private func row(_ title: String, _ granted: Bool, _ pane: String) -> some View {
        LabeledContent(title) {
            if granted {
                Label("Concedido", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Permitir") {
                    Task {
                        // Si ya se negó, macOS no vuelve a preguntar: solo queda su propia ventana.
                        if await !calendar.solicitarAcceso(), let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Piezas

struct Amount: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let text: (Double) -> String

    init(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double, text: @escaping (Double) -> String) {
        (self.title, _value, self.range, self.step, self.text) = (title, value, range, step, text)
    }

    var body: some View {
        LabeledContent(title) {
            HStack {
                // El paso se aplica al redondear: con `step:` el deslizador pinta una marca por valor.
                Slider(value: Binding { value } set: { value = min(max(($0 / step).rounded() * step, range.lowerBound), range.upperBound) }, in: range) { Text(title) }
                    .labelsHidden()
                Text(text(value)).monospacedDigit().frame(width: 64, alignment: .trailing)
            }
            .frame(maxWidth: 320)
        }
    }
}

struct OptionalColor: View {
    let title: String
    @Binding var hex: String?
    let initial: String

    init(_ title: String, hex: Binding<String?>, initial: String) { (self.title, _hex, self.initial) = (title, hex, initial) }

    var body: some View {
        LabeledContent(title) {
            HStack {
                if let color = Color(hex: hex) {
                    ColorPicker(title, selection: Binding { color } set: { hex = $0.hex }, supportsOpacity: false).labelsHidden()
                }
                Toggle(title, isOn: Binding { hex != nil } set: { hex = $0 ? initial : nil }).labelsHidden()
            }
        }
    }
}
