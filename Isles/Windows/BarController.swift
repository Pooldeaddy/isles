import AppKit
import Observation

/// El módulo de la barra: una ventana por pantalla y cuándo se cierran los paneles.
final class BarController: NSObject {
    private let model: BarModel
    private var panels: [CGDirectDisplayID: BarPanel] = [:]
    private var monitors: [Any] = []
    private var pointer: UUID?
    private let escape = EscapeKey()
    private var isRunning = false
    private let dock = DockSwap()
    private var dockGuard: Process?

    init(model: BarModel) {
        self.model = model
        super.init()
        escape.action = { [weak model] in
            model?.open = nil
            model?.drag.cancel()
            model?.resize.cancel()
        }

        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(appsChanged), name: name, object: nil)
        }
        watchOpenPanel()
    }

    /// Pone las barras como dice la configuración. Se puede llamar las veces que haga falta.
    @objc func refresh() {
        guard model.config.barEnabled else { return stop() }
        if !isRunning {
            isRunning = true
            watchPointer()
        }
        let wanted = model.config.bar.screens == .all ? NSScreen.screens : Array(NSScreen.screens.prefix(1))
        let screens = Dictionary(wanted.compactMap { s in s.displayID.map { ($0, s) } }, uniquingKeysWith: { a, _ in a })
        for (id, panel) in panels where screens[id] == nil {
            panel.close()
            panels[id] = nil
            if model.open?.display == id { model.open = nil }
        }
        for (id, screen) in screens {
            let isNew = panels[id] == nil
            let panel = panels[id] ?? BarPanel(display: id, model: model)
            panels[id] = panel
            panel.place(on: screen)
            if isNew { panel.orderFrontRegardless() }
        }
        updateDock()
    }

    // MARK: En lugar del Dock

    private func updateDock() {
        guard isRunning, model.config.replacesDock else {
            model.windows.reserve([])
            if dock.isHidden {
                dock.restore()
                refreshSoon()
            }
            return
        }
        let wasHidden = dock.isHidden
        // Primero el vigilante: sin él, un cierre brusco dejaría el Dock escondido hasta volver a abrir Isles.
        if dockGuard?.isRunning != true { dockGuard = DockSwap.startGuard() }
        guard dockGuard != nil, dock.hide() else {
            model.config.replacesDock = false
            return
        }
        if !wasHidden { refreshSoon() }
        // Una barra que se esconde sola no ocupa sitio.
        model.windows.reserve(model.config.bar.autoHide ? [] : panels.values.compactMap(\.reservedArea)
            .sorted { $0.screen.minX < $1.screen.minX })
    }

    /// Si la barra en la que saldría ahora una notificación está a la vista. No lo está con una app a pantalla completa.
    var isVisibleForNotices: Bool {
        let display = model.config.bar.screens == .main ? NSScreen.screens.first?.displayID : SystemNotices.pointerDisplay
        return display.flatMap { panels[$0] }?.isShowing == true
    }

    /// Al salir de Isles.
    func restoreDock() { dock.restore() }

    private func stop() {
        // También sin barra: puede quedar escondido de una sesión que acabó mal.
        guard isRunning else { return updateDock() }
        isRunning = false
        model.open = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let pointer { PointerWatcher.shared.remove(pointer) }
        pointer = nil
        panels.values.forEach { $0.close() }
        panels = [:]
        updateDock()
    }

    @objc private func spaceChanged() { model.open = nil }

    /// Puede ser otro dock que llega o se va. Se le da tiempo a poner su ventana.
    @objc private func appsChanged() {
        if isRunning, model.config.bar.avoidsOtherDocks { refreshSoon() }
    }

    private func refreshSoon() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.refresh()
        }
    }

    /// El aviso global es de los clics en otras apps, que cierran el panel abierto.
    private func watchPointer() {
        pointer = PointerWatcher.shared.add { [weak self] point, isPressed in
            self?.model.drag.pointerIs(pressed: isPressed)
            self?.model.resize.pointerIs(pressed: isPressed)
            self?.panels.values.forEach { $0.pointerMoved(to: point) }
        }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.model.open = nil
            },
        ].compactMap(\.self)
    }

    /// Esc solo se toma prestada mientras hay un panel abierto o se arrastra algo.
    private func watchOpenPanel() {
        let (isOpen, isDragging) = withObservationTracking { (model.open != nil, model.drag.isMoving || model.resize.isActive) } onChange: { [weak self] in
            Task { @MainActor in self?.watchOpenPanel() }
        }
        escape.isEnabled = isOpen || isDragging
        if !isOpen { panels.values.forEach { $0.giveBackKeyboard() } }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
