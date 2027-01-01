// Vigila el ratón en todo el sistema para:
//  · expandir/contraer la isla al entrar o salir,
//  · dejar pasar los clics a la barra de menús cuando el cursor no está sobre la isla,
//  · detectar que se están arrastrando archivos hacia la muesca.
import AppKit

@MainActor
final class MonitorRaton {
    private let modelo: ModeloNotch
    private let panel: PanelNotch
    private var monitores: [Any] = []
    private var vigilante: UUID?
    private var estabaDentro = false
    private var cuentaArrastreAlPulsar = 0
    private var cambioPantalla: Task<Void, Never>?

    /// Se llama cuando el cursor se queda en otra pantalla.
    var alCambiarPantalla: () -> Void = {}

    init(modelo: ModeloNotch, panel: PanelNotch) {
        self.modelo = modelo
        self.panel = panel
    }

    func iniciar() {
        let tipos: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp]
        vigilante = PointerWatcher.shared.add { [weak self] _, pulsado in
            self?.procesar(pulsado ? .leftMouseDragged : .mouseMoved)
        }
        // Clics que van a otras apps…
        if let global = NSEvent.addGlobalMonitorForEvents(matching: tipos, handler: { [weak self] evento in
            MainActor.assumeIsolated { self?.procesar(evento.type) }
        }) { monitores.append(global) }
        // …y clics que llegan a nuestro propio panel.
        if let local = NSEvent.addLocalMonitorForEvents(matching: tipos, handler: { [weak self] evento in
            MainActor.assumeIsolated { self?.procesar(evento.type) }
            return evento
        }) { monitores.append(local) }
    }

    func parar() {
        monitores.forEach(NSEvent.removeMonitor)
        monitores.removeAll()
        if let vigilante { PointerWatcher.shared.remove(vigilante) }
        vigilante = nil
        cambioPantalla?.cancel()
    }

    private func procesar(_ tipo: NSEvent.EventType) {
        let tablero = NSPasteboard(name: .drag)
        if tipo == .leftMouseDown { cuentaArrastreAlPulsar = tablero.changeCount }
        if tipo == .leftMouseUp { modelo.soltandoArchivos = false }

        vigilarPantalla()

        // Solo es un arrastre de archivos si el tablero de arrastre cambió tras pulsar y trae URLs.
        let arrastrandoArchivos = tipo == .leftMouseDragged
            && tablero.changeCount != cuentaArrastreAlPulsar
            && (tablero.types?.contains(.fileURL) ?? false)

        let dentro = modelo.rectanguloEnPantalla.contains(NSEvent.mouseLocation) && (estabaDentro || panel.isShowing)
        if panel.ignoresMouseEvents == dentro { panel.ignoresMouseEvents = !dentro }

        // Un clic fuera de la isla la cierra.
        if tipo == .leftMouseDown, !dentro, modelo.expandido {
            modelo.contraer()
        }

        if dentro != estabaDentro || (dentro && arrastrandoArchivos && !modelo.expandido) {
            estabaDentro = dentro
            modelo.ratonCambio(dentro: dentro, arrastrandoArchivos: arrastrandoArchivos)
        }
    }

    /// La isla se muda cuando el cursor lleva un momento en otra pantalla (no si solo pasa por ella).
    private func vigilarPantalla() {
        guard Ajuste.bool(Ajuste.seguirCursor), let actual = GeometriaNotch.pantallaDelCursor(),
              actual.frame != modelo.geometria.marcoPantalla else {
            cambioPantalla?.cancel()
            cambioPantalla = nil
            return
        }
        guard cambioPantalla == nil else { return }
        cambioPantalla = Task { [weak self] in
            // Espera a que se cierre si estaba abierta.
            repeat { try? await Task.sleep(for: .milliseconds(250)) }
            while !Task.isCancelled && self?.modelo.expandido == true
            guard !Task.isCancelled, let self else { return }
            self.cambioPantalla = nil
            self.alCambiarPantalla()
        }
    }
}
