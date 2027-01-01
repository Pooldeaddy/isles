// Claves de ajustes (UserDefaults) y ventana de Ajustes.
import SwiftUI
import EventKit
import ServiceManagement

enum Ajuste {
    static let estiloIsla = "estiloIsla"                    // "flotante" | "muesca"
    static let ocultarEnReposo = "ocultarEnReposo"
    static let separacionBorde = "separacionBorde"          // puntos desde el borde superior
    static let posicionHorizontal = "posicionHorizontal"    // -1 izquierda … 0 centro … 1 derecha
    static let seguirCursor = "seguirCursor"
    static let mostrarAgentes = "mostrarAgentes"
    static let avisosAgentes = "avisosAgentes"
    static let sonidoAgentes = "sonidoAgentes"
    static let expandirAlPasar = "expandirAlPasar"
    static let retardoExpansion = "retardoExpansion"        // milisegundos
    static let velocidadAnimacion = "velocidadAnimacion"    // "rapida" | "normal" | "lenta"
    static let haptica = "haptica"
    static let mostrarMultimedia = "mostrarMultimedia"
    static let avisoCancion = "avisoCancion"
    static let usarMediaRemote = "usarMediaRemote"
    static let mostrarCalendario = "mostrarCalendario"
    static let minutosAvisoEvento = "minutosAvisoEvento"
    static let mostrarRecordatorios = "mostrarRecordatorios"
    static let avisosBateria = "avisosBateria"
    static let historialPortapapeles = "historialPortapapeles"

    /// Valores por defecto: se registran al arrancar.
    static let valoresPorDefecto: [String: Any] = [
        estiloIsla: "flotante",
        ocultarEnReposo: false,
        separacionBorde: 4.0,
        posicionHorizontal: 0.0,
        seguirCursor: true,
        mostrarAgentes: true,
        avisosAgentes: true,
        sonidoAgentes: true,
        expandirAlPasar: true,
        retardoExpansion: 150,
        velocidadAnimacion: "normal",
        haptica: true,
        mostrarMultimedia: true,
        avisoCancion: true,
        usarMediaRemote: true,
        mostrarCalendario: true,
        minutosAvisoEvento: 10,
        mostrarRecordatorios: true,
        avisosBateria: true,
        historialPortapapeles: false
    ]

    static func bool(_ clave: String) -> Bool { UserDefaults.standard.bool(forKey: clave) }
    static func entero(_ clave: String) -> Int { UserDefaults.standard.integer(forKey: clave) }
    static func decimal(_ clave: String) -> Double { UserDefaults.standard.double(forKey: clave) }
    static func texto(_ clave: String) -> String { UserDefaults.standard.string(forKey: clave) ?? "" }
}

// MARK: - Ventana de Ajustes

struct VistaAjustes: View {
    @ObservedObject var calendario: ServicioCalendario
    @ObservedObject var multimedia: ServicioMultimedia

    @AppStorage(Ajuste.estiloIsla) private var estilo = "flotante"
    @AppStorage(Ajuste.ocultarEnReposo) private var ocultarEnReposo = false
    @AppStorage(Ajuste.separacionBorde) private var separacion = 4.0
    @AppStorage(Ajuste.posicionHorizontal) private var horizontal = 0.0
    @AppStorage(Ajuste.seguirCursor) private var seguirCursor = true
    @AppStorage(Ajuste.mostrarAgentes) private var mostrarAgentes = true
    @AppStorage(Ajuste.avisosAgentes) private var avisosAgentes = true
    @AppStorage(Ajuste.sonidoAgentes) private var sonidoAgentes = true
    @AppStorage(Ajuste.expandirAlPasar) private var expandirAlPasar = true
    @AppStorage(Ajuste.retardoExpansion) private var retardoExpansion = 150
    @AppStorage(Ajuste.velocidadAnimacion) private var velocidad = "normal"
    @AppStorage(Ajuste.haptica) private var haptica = true
    @AppStorage(Ajuste.mostrarMultimedia) private var mostrarMultimedia = true
    @AppStorage(Ajuste.avisoCancion) private var avisoCancion = true
    @AppStorage(Ajuste.usarMediaRemote) private var usarMediaRemote = true
    @AppStorage(Ajuste.mostrarCalendario) private var mostrarCalendario = true
    @AppStorage(Ajuste.minutosAvisoEvento) private var minutosAviso = 10
    @AppStorage(Ajuste.mostrarRecordatorios) private var mostrarRecordatorios = true
    @AppStorage(Ajuste.avisosBateria) private var avisosBateria = true
    @AppStorage(Ajuste.historialPortapapeles) private var portapapeles = false
    @State private var abrirAlIniciar = SMAppService.mainApp.status == .enabled

    var body: some View {
        TabView {
            Form {
                Section("Apariencia") {
                    Picker("Estilo", selection: $estilo) {
                        Text("Isla flotante").tag("flotante")
                        Text("Muesca").tag("muesca")
                    }
                    .pickerStyle(.segmented)
                    Text(estilo == "flotante"
                         ? "Una píldora que flota junto al borde superior, como la Dynamic Island."
                         : "Pegada al borde superior; se funde con la muesca de los MacBook.")
                        .font(.caption).foregroundStyle(.secondary)
                    if estilo == "flotante" {
                        Toggle("Ocultar la isla cuando no hay actividad", isOn: $ocultarEnReposo)
                    }
                }
                Section("Posición") {
                    if estilo == "flotante" {
                        LabeledContent("Separación del borde") {
                            HStack {
                                Slider(value: $separacion, in: 0...80)
                                Text("\(Int(separacion.rounded())) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                            }
                        }
                        LabeledContent("Posición horizontal") {
                            HStack {
                                Slider(value: $horizontal, in: -1...1) { editando in
                                    // Al soltar cerca del centro, se queda centrada.
                                    if !editando, abs(horizontal) < 0.04 { horizontal = 0 }
                                }
                                Text(textoHorizontal).frame(width: 44, alignment: .trailing)
                            }
                        }
                        Button("Restablecer posición") { separacion = 4; horizontal = 0 }
                            .disabled(separacion == 4 && horizontal == 0)
                    }
                    Toggle("Seguir al cursor entre pantallas", isOn: $seguirCursor)
                }
                Section("Comportamiento") {
                    Toggle("Expandir al pasar el cursor", isOn: $expandirAlPasar)
                    if expandirAlPasar {
                        Picker("Retardo", selection: $retardoExpansion) {
                            Text("Inmediato").tag(0)
                            Text("Corto").tag(150)
                            Text("Medio").tag(350)
                            Text("Largo").tag(600)
                        }
                    }
                    Picker("Velocidad de animación", selection: $velocidad) {
                        Text("Rápida").tag("rapida")
                        Text("Normal").tag("normal")
                        Text("Lenta").tag("lenta")
                    }
                    Toggle("Respuesta háptica al entrar", isOn: $haptica)
                }
                Section("Sistema") {
                    Toggle("Abrir al iniciar sesión", isOn: $abrirAlIniciar)
                        .onChange(of: abrirAlIniciar) { _, activo in
                            do {
                                if activo { try SMAppService.mainApp.register() }
                                else { try SMAppService.mainApp.unregister() }
                            } catch {
                                abrirAlIniciar = SMAppService.mainApp.status == .enabled
                            }
                        }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section("En reproducción") {
                    Toggle("Mostrar la música en la isla", isOn: $mostrarMultimedia)
                    Toggle("Avisar al cambiar de canción", isOn: $avisoCancion)
                    Toggle("Detectar cualquier app (navegadores, Podcasts, VLC…)", isOn: $usarMediaRemote)
                        .onChange(of: usarMediaRemote) { _, _ in Task { await multimedia.elegirFuente() } }
                    LabeledContent("Fuente activa", value: multimedia.fuente.descripcion)
                    Text("Usa el adaptador libre mediaremote-adapter (BSD‑3). Si macOS lo bloquea, Isla vuelve a Música y Spotify mediante AppleScript, que pide permiso de Automatización.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Agentes de programación") {
                    Toggle("Mostrar Claude Code y Codex", isOn: $mostrarAgentes)
                    Toggle("Avisar al terminar o si necesitan respuesta", isOn: $avisosAgentes).disabled(!mostrarAgentes)
                    Toggle("Con sonido", isOn: $sonidoAgentes).disabled(!mostrarAgentes || !avisosAgentes)
                    Text("Isla lee en este Mac los registros de ~/.claude y ~/.codex para conocer el estado, los tokens y las tareas. No envía nada.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Calendario") {
                    Toggle("Mostrar eventos", isOn: $mostrarCalendario)
                    Picker("Avisar antes de un evento", selection: $minutosAviso) {
                        ForEach([1, 5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    Toggle("Mostrar recordatorios", isOn: $mostrarRecordatorios)
                }
                Section("Batería") {
                    Toggle("Avisos de carga y batería baja", isOn: $avisosBateria)
                }
                Section("Portapapeles") {
                    Toggle("Guardar historial del portapapeles", isOn: $portapapeles)
                    Text("Se guardan los últimos 15 textos copiados, solo en memoria. Se ignoran las contraseñas de los gestores de contraseñas.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Actividades", systemImage: "square.stack.3d.up") }

            Form {
                Section("Permisos") {
                    filaPermiso("Calendarios", concedido: calendario.accesoEventos) {
                        Task { await calendario.solicitarAcceso() }
                    }
                    filaPermiso("Recordatorios", concedido: calendario.accesoRecordatorios) {
                        Task { await calendario.solicitarAcceso() }
                    }
                    HStack {
                        Text("Automatización (Música y Spotify)")
                        Spacer()
                        Button("Abrir Ajustes") {
                            abrir("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Permisos", systemImage: "lock.shield") }

            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
                Text("Isla").font(.title.bold())
                Text("Versión \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1")")
                    .foregroundStyle(.secondary)
                Text("Una isla viva en tu pantalla: música, calendario, recordatorios, Claude Code, Codex y más.")
                    .multilineTextAlignment(.center).frame(maxWidth: 320)
            }
            .padding()
            .tabItem { Label("Acerca de", systemImage: "info.circle") }
        }
        .frame(width: 520, height: 520)
    }

    private var textoHorizontal: String {
        let p = Int((horizontal * 100).rounded())
        return p == 0 ? "Centro" : "\(abs(p)) \(p < 0 ? "izq." : "der.")"
    }

    private func filaPermiso(_ titulo: String, concedido: Bool, accion: @escaping () -> Void) -> some View {
        HStack {
            Text(titulo)
            Spacer()
            if concedido {
                Label("Concedido", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Conceder", action: accion)
            }
        }
    }

    private func abrir(_ enlace: String) {
        if let url = URL(string: enlace) { NSWorkspace.shared.open(url) }
    }
}
