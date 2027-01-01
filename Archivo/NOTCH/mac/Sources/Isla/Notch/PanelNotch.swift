// Panel transparente que flota sobre la barra de menús y aloja la isla.
import AppKit
import SwiftUI

/// Tamaño fijo del panel: cabe la isla expandida con margen para la sombra.
/// La isla se dibuja dentro, centrada: bajo la barra de menús (flotante) o pegada arriba (muesca).
let tamanoPanel = CGSize(width: 720, height: 380)

final class PanelNotch: NSPanel {
    init<Contenido: View>(contenido: Contenido) {
        super.init(
            contentRect: NSRect(origin: .zero, size: tamanoPanel),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true          // solo es «key» si hay que escribir (p. ej. un recordatorio)
        hidesOnDeactivate = false
        ignoresMouseEvents = true              // el MonitorRaton lo activa cuando el cursor entra en la isla
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)

        let alojamiento = VistaAlojamiento(rootView: contenido.environment(\.colorScheme, .dark))
        alojamiento.frame = NSRect(origin: .zero, size: tamanoPanel)
        alojamiento.autoresizingMask = [.width, .height]
        contentView = alojamiento
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Coloca el panel en la parte superior de la pantalla dada, apartado del centro lo que se indique.
    func recolocar(en geometria: GeometriaNotch, desplazamiento: CGFloat) {
        let marco = geometria.marcoPantalla
        let origen = CGPoint(x: marco.midX + desplazamiento - tamanoPanel.width / 2, y: marco.maxY - tamanoPanel.height)
        let nuevo = NSRect(origin: origen, size: tamanoPanel)
        if nuevo != frame { setFrame(nuevo, display: true) }
    }

    /// Cambia de pantalla con un fundido corto para que no se vea el salto.
    func mudar(_ cambio: @escaping @MainActor () -> Void) {
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.12
            animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                cambio()
                NSAnimationContext.runAnimationGroup { c in
                    c.duration = 0.18
                    self.animator().alphaValue = 1
                }
            }
        }
    }

    /// El panel puede sobresalir (solo su parte transparente) sin que macOS lo recoloque.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// NSHostingView que acepta el primer clic aunque la app no esté activa.
final class VistaAlojamiento<Contenido: View>: NSHostingView<Contenido> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
