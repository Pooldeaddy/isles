// Delegado de la aplicación: crea el panel de la isla, el icono de la barra de menús y los Ajustes.
import AppKit
import SwiftUI

@MainActor
final class DelegadoApp: NSObject, NSApplicationDelegate {
    private var modelo: ModeloNotch!
    private var panel: PanelNotch!
    private var monitor: MonitorRaton!
    private var itemEstado: NSStatusItem?
    private var ventanaAjustes: NSWindow?
    private var senales: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: Ajuste.valoresPorDefecto)

        guard let pantalla = GeometriaNotch.pantallaPreferida() else { return NSApp.terminate(nil) }
        modelo = ModeloNotch(geometria: GeometriaNotch.de(pantalla))
        modelo.abrirAjustes = { [weak self] in self?.mostrarAjustes() }

        panel = PanelNotch(contenido: VistaNotch(modelo: modelo))
        panel.recolocar(en: modelo.geometria, desplazamiento: modelo.desplazamientoPanel)
        panel.orderFrontRegardless()

        monitor = MonitorRaton(modelo: modelo, panel: panel)
        monitor.alCambiarPantalla = { [weak self] in
            self?.panel.mudar { self?.pantallasCambiadas() }
        }
        monitor.iniciar()

        crearIconoBarraMenus()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.pantallasCambiadas() }
        }

        // Mover los controles de posición en Ajustes recoloca la isla al instante.
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.pantallasCambiadas() }
        }

        Task { await modelo.calendario.solicitarAcceso() }
        atenderSenales()
        modoPrueba()
    }

    func applicationWillTerminate(_ notification: Notification) {
        modelo?.multimedia.cerrar()
    }

    /// Cerrar desde la terminal (`pkill Isla`) pasa por la salida normal y limpia igual que «Salir».
    private func atenderSenales() {
        for numero in [SIGTERM, SIGINT, SIGHUP] {
            signal(numero, SIG_IGN)
            let fuente = DispatchSource.makeSignalSource(signal: numero, queue: .main)
            fuente.setEventHandler { NSApp.terminate(nil) }
            fuente.resume()
            senales.append(fuente)
        }
    }

    /// Argumentos para probar estados sin interacción: `--expandida[=pestana]`, `--aviso`.
    private func modoPrueba() {
        for argumento in CommandLine.arguments {
            if argumento.hasPrefix("--expandida") {
                let nombre = argumento.split(separator: "=").dropFirst().first.map(String.init) ?? ""
                modelo.expandir(pestana: Pestana(rawValue: nombre))
            } else if argumento == "--abrir-cerrar" {
                modelo.expandir()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [modelo] in modelo?.contraer() }
            } else if argumento == "--ajustes" {
                mostrarAjustes()
            } else if argumento == "--temporizador" {
                modelo.temporizador.iniciar(minutos: 25)
            } else if argumento == "--aviso" {
                modelo.mostrarAviso(AvisoTemporal(icono: "bolt.fill", titulo: "Cargando",
                                                  detalle: "Batería al 82 %", color: .green, valor: "82 %"), duracion: 30)
            }
        }
    }

    private func pantallasCambiadas() {
        guard let pantalla = GeometriaNotch.pantallaPreferida() else { return }
        let geometria = GeometriaNotch.de(pantalla)
        if modelo.geometria != geometria { modelo.geometria = geometria }
        panel.recolocar(en: geometria, desplazamiento: modelo.desplazamientoPanel)
    }

    // MARK: Barra de menús

    private func crearIconoBarraMenus() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Isla")
        let menu = NSMenu()
        menu.addItem(withTitle: "Abrir la isla", action: #selector(abrirIsla), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Ajustes…", action: #selector(mostrarAjustes), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Salir de Isla", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        itemEstado = item
    }

    @objc private func abrirIsla() {
        modelo.expandir()
    }

    @objc func mostrarAjustes() {
        if ventanaAjustes == nil {
            let ventana = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
                styleMask: [.titled, .closable],
                backing: .buffered, defer: false
            )
            ventana.title = "Ajustes de Isla"
            ventana.isReleasedWhenClosed = false
            ventana.contentView = NSHostingView(rootView: VistaAjustes(calendario: modelo.calendario, multimedia: modelo.multimedia))
            ventana.center()
            ventanaAjustes = ventana
        }
        NSApp.activate(ignoringOtherApps: true)
        ventanaAjustes?.makeKeyAndOrderFront(nil)
    }
}
