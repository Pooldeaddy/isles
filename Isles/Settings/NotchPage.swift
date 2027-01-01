import SwiftUI

struct NotchPage: View {
    @Environment(BarModel.self) private var model
    @Environment(ConfigStore.self) private var config

    @AppStorage(Ajuste.estiloIsla) private var style = "flotante"
    @AppStorage(Ajuste.materialNotch) private var material = "negro"
    @AppStorage(Ajuste.ocultarEnReposo) private var hidesAtRest = false
    @AppStorage(Ajuste.separacionBorde) private var margin = 4.0
    @AppStorage(Ajuste.anchoNotch) private var width = 1.0
    @AppStorage(Ajuste.altoNotch) private var height = 1.0
    @AppStorage(Ajuste.anchoAbierto) private var openWidth = 620.0
    @AppStorage(Ajuste.altoAbierto) private var openHeight = 262.0
    @AppStorage(Ajuste.posicionHorizontal) private var position = 0.0
    @AppStorage(Ajuste.seguirCursor) private var followsCursor = true
    @AppStorage(Ajuste.expandirAlPasar) private var opensOnHover = true
    @AppStorage(Ajuste.retardoExpansion) private var delay = 150
    @AppStorage(Ajuste.velocidadAnimacion) private var speed = "normal"
    @AppStorage(Ajuste.haptica) private var haptics = true
    @AppStorage(Ajuste.avisoCancion) private var songNotice = true
    @AppStorage(Ajuste.usarMediaRemote) private var usesMediaRemote = true
    @AppStorage(Ajuste.minutosAvisoEvento) private var eventMinutes = 10
    @AppStorage(Ajuste.avisosBateria) private var batteryNotices = true
    @AppStorage(Ajuste.avisosMac) private var systemNotices = true
    @AppStorage(Ajuste.avisosAgentes) private var agentNotices = true
    @AppStorage(Ajuste.sonidoAgentes) private var agentSound = true
    @AppStorage(Ajuste.mostrarMultimedia) private var showsMusic = true

    @State private var tabs = Pestana.ordenadas

    var body: some View {
        Form {
            Section("Aspecto") {
                Picker("Forma", selection: $style) {
                    Text("Isla flotante").tag("flotante")
                    Text("Muesca").tag("muesca")
                }
                .pickerStyle(.segmented)
                Picker("Material", selection: $material) {
                    Text("Negro").tag("negro")
                    Text("Liquid Glass").tag("cristal")
                }
                .pickerStyle(.segmented)
                if style == "flotante" {
                    Amount("Separación del borde", $margin, 0...80, step: 1) { "\(Int($0)) pt" }
                    Amount("Posición", $position, -1...1, step: 0.05) { abs($0) < 0.01 ? "Centro" : "\(Int((abs($0) * 100).rounded())) \($0 < 0 ? "izq." : "der.")" }
                    Toggle("Ocultar cuando no hay actividad", isOn: $hidesAtRest)
                }
            }
            Section {
                Amount("Ancho", $width, Ajuste.anchosNotch, step: 0.05) { "\(Int(($0 * 100).rounded())) %" }
                Amount("Alto", $height, Ajuste.altosNotch, step: 0.05) { "\(Int(($0 * 100).rounded())) %" }
                Amount("Ancho al abrirse", $openWidth, Ajuste.anchosAbierto, step: 10) { "\(Int($0)) pt" }
                Amount("Alto al abrirse", $openHeight, Ajuste.altosAbierto, step: 2) { "\(Int($0)) pt" }
                if width != 1 || height != 1 || openWidth != 620 || openHeight != 262 {
                    Button("Volver al tamaño de fábrica") { (width, height, openWidth, openHeight) = (1, 1, 620, 262) }
                }
            } header: {
                Text("Tamaño")
            } footer: {
                if style == "muesca", NSScreen.screens.contains(where: { $0.safeAreaInsets.top > 0 }) { Text("En la pantalla con cámara, por debajo del 100 % se estrechan los lados: sin nada que enseñar, la muesca mide lo que la cámara.") }
            }
            Section {
                ForEach(tabs) { tab in
                    if let key = tab.ajuste {
                        TabToggle(tab: tab, key: key)
                    } else {
                        Label(tab.titulo, systemImage: tab.icono)
                    }
                }
                .onMove { from, to in
                    tabs.move(fromOffsets: from, toOffset: to)
                    UserDefaults.standard.set(tabs.map(\.rawValue), forKey: Ajuste.ordenPestanas)
                }
            } header: {
                Text("Pestañas")
            } footer: {
                Text("Arrástralas para cambiar el orden.")
            }
            Section("Comportamiento") {
                Toggle("Seguir al cursor entre pantallas", isOn: $followsCursor)
                Toggle("Abrir al pasar el cursor", isOn: $opensOnHover)
                if opensOnHover {
                    Picker("Retardo", selection: $delay) {
                        Text("Inmediato").tag(0)
                        Text("Corto").tag(150)
                        Text("Medio").tag(350)
                        Text("Largo").tag(600)
                    }
                }
                Picker("Animación", selection: $speed) {
                    Text("Rápida").tag("rapida")
                    Text("Normal").tag("normal")
                    Text("Lenta").tag("lenta")
                }
                Toggle("Respuesta háptica", isOn: $haptics)
            }
            Section("Avisos") {
                Toggle("Mostrar la música", isOn: $showsMusic)
                Toggle("Canción nueva", isOn: $songNotice).disabled(!showsMusic)
                Picker("Antes de un evento", selection: $eventMinutes) {
                    ForEach([1, 5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
                }
                Toggle("Batería", isOn: $batteryNotices)
                Toggle("Notificaciones de otras apps", isOn: $systemNotices)
                Toggle("Claude Code y Codex", isOn: $agentNotices)
                Toggle("Con sonido", isOn: $agentSound).disabled(!agentNotices)
            }
            Section {
                Toggle("Detectar cualquier app, navegadores incluidos", isOn: $usesMediaRemote)
                    .onChange(of: usesMediaRemote) { Task { await model.services.media.elegirFuente() } }
                MediaSourceRow(media: model.services.media)
            } header: {
                Text("Música")
            } footer: {
                Text("Vale también para el widget de la barra. Usa mediaremote-adapter (BSD-3).")
            }
        }
        .formStyle(.grouped)
        .disabled(!config.notchEnabled)
        .overlay(alignment: .bottom) {
            if !config.notchEnabled {
                Button("Encender el notch") { config.notchEnabled = true }.buttonStyle(.glassProminent).controlSize(.large).padding()
            }
        }
    }
}

private struct MediaSourceRow: View {
    @ObservedObject var media: ServicioMultimedia
    var body: some View { LabeledContent("Fuente activa", value: media.activo ? media.fuente.descripcion : "Ningún módulo la usa") }
}

private struct TabToggle: View {
    let tab: Pestana
    @AppStorage private var isOn: Bool

    init(tab: Pestana, key: String) {
        self.tab = tab
        _isOn = AppStorage(wrappedValue: Ajuste.bool(key), key)
    }

    var body: some View { Toggle(isOn: $isOn) { Label(tab.titulo, systemImage: tab.icono) } }
}

extension Pestana {
    /// La clave que la enciende; Inicio está siempre.
    var ajuste: String? {
        switch self {
        case .inicio: nil
        case .agentes: Ajuste.mostrarAgentes
        case .calendario: Ajuste.mostrarCalendario
        case .recordatorios: Ajuste.mostrarRecordatorios
        case .temporizador: Ajuste.mostrarTemporizador
        case .bandeja: Ajuste.mostrarBandeja
        case .portapapeles: Ajuste.historialPortapapeles
        case .notas: Ajuste.mostrarNotas
        }
    }
}
