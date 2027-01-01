// Panel transparente que flota sobre la barra de menús y aloja la isla.
import AppKit
import SwiftUI

/// La isla se dibuja dentro, centrada: bajo la barra de menús (flotante) o pegada arriba (muesca).
final class PanelNotch: NSPanel {
    init<Contenido: View>(contenido: Contenido) {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true          // solo es «key» si hay que escribir (p. ej. un recordatorio)
        hidesOnDeactivate = false
        ignoresMouseEvents = true              // el MonitorRaton lo activa cuando el cursor entra en la isla
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenNone, .ignoresCycle]   // como la barra, no sale a pantalla completa
        appearance = NSAppearance(named: .darkAqua)

        let alojamiento = VistaAlojamiento(rootView: contenido.environment(\.colorScheme, .dark))
        alojamiento.sizingOptions = []
        alojamiento.autoresizingMask = [.width, .height]
        contentView = alojamiento
    }

    /// Esc mientras se escribe.
    var alCancelar: () -> Void = {}

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 { return alCancelar() }
        super.sendEvent(event)
    }

    /// Devuelve el teclado a la app de delante.
    func devolverTeclado() {
        guard isKeyWindow else { return }
        orderOut(nil)
        orderFrontRegardless()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Coloca el panel en la parte superior de la pantalla dada, apartado del centro lo que se indique.
    func recolocar(en geometria: GeometriaNotch, tamano: CGSize, desplazamiento: CGFloat) {
        let marco = geometria.marcoPantalla
        let origen = CGPoint(x: marco.midX + desplazamiento - tamano.width / 2, y: marco.maxY - tamano.height)
        let nuevo = NSRect(origin: origen, size: tamano)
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
