import AppKit
import SwiftUI

/// La ventana transparente de una pantalla. Ocupa siempre todo el alto, así las islas crecen y los iconos
/// se arrastran lejos sin que la ventana cambie de tamaño, y solo recibe el ratón cuando está encima de una isla.
final class BarPanel: NSPanel {
    let display: CGDirectDisplayID
    private let model: BarModel
    private let frames = HitFrames()
    private var hiding: Task<Void, Never>?
    /// Lo que se levanta la barra por un dock de terceros.
    private var lift: CGFloat = 0

    init(display: CGDirectDisplayID, model: BarModel) {
        self.display = display
        self.model = model
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Por encima de las ventanas y justo por debajo del Dock, que así puede salir delante.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        // Con `.fullScreenNone` macOS la esconde cuando hay una app a pantalla completa. Sin ella, la de una app sin icono en el Dock se queda.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenNone, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        // Solo toma el teclado al pulsar un campo de texto. Lo demás no molesta a quien está escribiendo.
        becomesKeyOnlyIfNeeded = true
        allowsToolTipsWhenApplicationIsInactive = true
        title = "Isles"

        let host = FirstMouseHostingView(rootView: BarView(display: display, frames: frames).environment(model))
        host.sizingOptions = []
        contentView = host
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func place(on screen: NSScreen) {
        let config = model.config.bar
        var area = screen.visibleFrame
        lift = config.edge == .bottom && config.avoidsOtherDocks && OtherDock.isPresent(on: display) ? OtherDock.clearance : 0
        area.origin.y += lift
        area.size.height -= lift
        if config.edge == .top, model.config.notchEnabled {
            area.size.height = min(area.maxY, NotchController.bottom(on: screen)) - area.minY
        }
        if area != frame { setFrame(area, display: true) }
        appearance = switch config.theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// El sitio que quita a las ventanas: la barra, su separación del borde y un respiro.
    var reservedArea: ReservedArea? {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == display }), let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let config = model.config.bar
        let depth = config.margin + config.tallest + min(config.margin, 8)
        func flipped(_ rect: NSRect) -> CGRect { CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height) }
        let whole = flipped(screen.frame)
        // Abajo se cuenta desde el borde de la pantalla y no desde la barra: recién encendida la opción,
        // el Dock aún no se ha ido, la barra sigue subida y las ventanas encogerían de más.
        if config.edge == .bottom { return ReservedArea(screen: whole, edge: whole.maxY, limit: whole.maxY - lift - depth, isBottom: true) }
        return ReservedArea(screen: whole, edge: flipped(screen.visibleFrame).minY, limit: flipped(frame).minY + depth, isBottom: false)
    }

    func pointerMoved(to point: NSPoint) {
        // Lo que se arrastra puede salirse de las islas: la ventana no puede soltar el ratón a medias.
        guard !(model.drag.isMoving && model.drag.display == display), !model.resize.isResizing(on: display) else { return }
        let local = CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
        let inside = frame.contains(point) && frames.contains(local)
        if ignoresMouseEvents == inside { ignoresMouseEvents = !inside }
        if !inside { model.hover.leaveBar(on: display) }
        if model.config.bar.autoHide { updateReveal(point, inside: inside) }
    }

    /// Sale al tocar el borde y se va poco después de que el puntero se aleje.
    private func updateReveal(_ point: NSPoint, inside: Bool) {
        let isBottom = model.config.bar.edge == .bottom
        let reach = frame.insetBy(dx: 0, dy: -3).contains(point) ? (isBottom ? point.y - frame.minY : frame.maxY - point.y) : .infinity
        let isRevealed = model.revealed.contains(display)
        let stays = inside || reach < (isRevealed ? model.config.bar.tallest + model.config.bar.margin + 12 : 3)
        if stays {
            hiding?.cancel()
            hiding = nil
            if !isRevealed { model.revealed.insert(display) }
        } else if isRevealed, hiding == nil {
            hiding = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, let self else { return }
                hiding = nil
                model.revealed.remove(display)
            }
        }
    }

    /// El botón derecho espera unas centésimas a que el Dock diga qué lleva el menú de esa app.
    override func sendEvent(_ event: NSEvent) {
        let isMenu = event.type == .rightMouseDown || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
        guard isMenu, let path = menuPath(at: CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)) else { return super.sendEvent(event) }
        model.hover.dismiss()
        Task {
            await model.services.dockMenus.load(path)
            // SwiftUI prepara el menú al redibujar, no al abrirlo.
            try? await Task.sleep(for: .milliseconds(30))
            contentView?.rightMouseDown(with: event)
        }
    }

    /// La app, o la papelera, que hay en ese punto.
    private func menuPath(at point: CGPoint) -> String? {
        if let app = frames.openApps.first(where: { $0.value.contains(point) })?.key { return model.services.apps.entries.first { $0.id == app }?.path }
        guard let place = frames.items.first(where: { $0.value.contains(point) })?.key, let item = model.config.item(place.item) else { return nil }
        if case .app(let path) = item.content { return path }
        return item.widget == .trash ? DockMenus.trash : nil
    }

    /// Devuelve el teclado a la app de delante cuando se cierra un panel en el que se escribía.
    func giveBackKeyboard() {
        guard isKeyWindow else { return }
        orderOut(nil)
        orderFrontRegardless()
    }
}

extension NSWindow {
    /// Si se está viendo. macOS la esconde, sin cerrarla, mientras hay una app a pantalla completa.
    var isShowing: Bool {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowNumber)) as? [[String: Any]]
        return info?.first?[kCGWindowIsOnscreen as String] as? Bool == true
    }
}

/// Un elemento en una isla. Con la isla incluida, la vista que se va de una no borra lo que anota la de la otra.
struct ItemPlace: Hashable {
    let island: UUID, item: UUID
}

/// Dónde hay algo que pulsar, en coordenadas de la ventana con el origen arriba a la izquierda.
final class HitFrames {
    private var frames: [FrameKey: CGRect] = [:]
    /// Los elementos, para saber dónde cae lo que se arrastra. No cuentan como zona pulsable.
    var items: [ItemPlace: CGRect] = [:]
    /// Lo mismo, de las apps abiertas sin fijar.
    var openApps: [pid_t: CGRect] = [:]

    subscript(key: FrameKey) -> CGRect? {
        get { frames[key] }
        set { frames[key] = newValue }
    }

    func contains(_ point: CGPoint) -> Bool {
        frames.contains { key, frame in
            // Los bordes de los que se tira sobresalen un poco.
            if case .island = key { return frame.insetBy(dx: -ResizeHandles.outside, dy: -ResizeHandles.outside).contains(point) }
            return frame.contains(point)
        }
    }
}

/// El primer clic ya cuenta, aunque la ventana no tenga el foco.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
