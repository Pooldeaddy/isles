import AppKit
import SwiftUI

/// El módulo del notch: la isla de arriba, traída de NOTCH. Al apagarlo no queda nada en marcha.
final class NotchController {
    private let services: AppServices
    private let openSettings: () -> Void
    private var running: (model: ModeloNotch, panel: PanelNotch, mouse: MonitorRaton)?
    private var openSize = Ajuste.tamanoAbierto
    private var observers: [any NSObjectProtocol] = []

    init(services: AppServices, openSettings: @escaping () -> Void) {
        self.services = services
        self.openSettings = openSettings
    }

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { start() } else { stop() }
        }
    }

    /// Hasta dónde baja la isla plegada, para que una barra en el borde de arriba empiece debajo.
    static func bottom(on screen: NSScreen) -> CGFloat {
        let geometry = GeometriaNotch.de(screen)
        guard Ajuste.texto(Ajuste.estiloIsla) == "flotante" else { return screen.frame.maxY - (geometry.altoMuesca * geometry.escala(flotante: false).height).rounded() }
        return screen.frame.maxY - Ajuste.decimal(Ajuste.separacionBorde) - (geometry.tieneMuesca ? geometry.altoMuesca : 0) - (ModeloNotch.ala.height * geometry.escala(flotante: true).height).rounded()
    }

    /// Si se está viendo. No lo está con una app a pantalla completa.
    var isShowing: Bool { running?.panel.isShowing == true }

    func open() { running?.model.expandir() }

    private func start() {
        guard let screen = GeometriaNotch.pantallaPreferida() else { return }
        let model = ModeloNotch(geometria: .de(screen), servicios: services)
        model.abrirAjustes = openSettings
        let panel = PanelNotch(contenido: VistaNotch(modelo: model))
        panel.alCancelar = { [weak model] in model?.contraer() }
        model.alContraer = { [weak panel] in panel?.devolverTeclado() }
        let mouse = MonitorRaton(modelo: model, panel: panel)
        running = (model, panel, mouse)
        place()
        panel.orderFrontRegardless()
        mouse.alCambiarPantalla = { [weak self, weak panel] in panel?.mudar { self?.place() } }
        mouse.iniciar()

        // Mover los controles de Ajustes recoloca la isla al instante.
        observers = [NSApplication.didChangeScreenParametersNotification, UserDefaults.didChangeNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.place() }
            }
        }
    }

    private func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        running?.mouse.parar()
        running?.model.cerrar()
        running?.panel.close()
        running = nil
    }

    private func place() {
        guard let running, let screen = GeometriaNotch.pantallaPreferida() else { return }
        let geometry = GeometriaNotch.de(screen)
        if running.model.geometria != geometry { running.model.geometria = geometry }
        running.panel.recolocar(en: geometry, tamano: running.model.tamanoPanel, desplazamiento: running.model.desplazamientoPanel)
        // Al cambiar en Ajustes lo que mide abierta, se abre para que se vea.
        if openSize != Ajuste.tamanoAbierto {
            openSize = Ajuste.tamanoAbierto
            running.model.ensenar()
        }
    }
}
