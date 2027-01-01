import AppKit
import ApplicationServices
import Observation

/// Lo que ocupa la barra en una pantalla, con el origen arriba a la izquierda como en Accesibilidad.
nonisolated struct ReservedArea: Equatable, Sendable {
    let screen: CGRect
    /// Dónde acaba una ventana maximizada en el borde de la barra.
    let edge: CGFloat
    /// Hasta dónde llega lo reservado, contando desde su borde.
    let limit: CGFloat
    let isBottom: Bool

    /// Cómo tiene que quedar una ventana, o `nil` si no estorba.
    ///
    /// Solo cuentan las pegadas al borde, que son las que macOS ha maximizado o puesto en mosaico. Las
    /// que alguien deja a medias debajo de la barra se quedan ahí, igual que con el Dock.
    func fitted(_ window: CGRect) -> CGRect? {
        let snap: CGFloat = 14
        var new = window
        if isBottom {
            guard abs(window.maxY - edge) <= snap, window.minY < limit else { return nil }
            new.size.height = limit - window.minY
        } else {
            guard abs(window.minY - edge) <= snap, window.maxY > limit else { return nil }
            new.origin.y = limit
            new.size.height = window.maxY - limit
        }
        return new.height >= 120 ? new : nil
    }
}

/// Reserva el sitio de la barra. macOS solo descuenta el de su propio Dock, así que aquí se encogen las
/// ventanas que se pegan al borde. Necesita el permiso de Accesibilidad.
@Observable
final class WindowKeeper {
    private(set) var isTrusted = AXIsProcessTrusted()

    @ObservationIgnored private var areas: [ReservedArea] = []
    @ObservationIgnored private var watched: [pid_t: AXObserver] = [:]
    @ObservationIgnored private var running: [any NSObjectProtocol] = []
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var pending: [pid_t: Task<Void, Never>] = [:]
    @ObservationIgnored private let worker = WindowWorker()
    /// Para las pruebas: limita a qué apps se les tocan las ventanas.
    @ObservationIgnored var allows: (pid_t) -> Bool = { _ in true }

    /// Pide a macOS que muestre su aviso, que lleva a la página de Accesibilidad de Ajustes del Sistema.
    func askForTrust() {
        if !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) { waitForTrust() }
    }

    /// Vacío: deja de vigilar.
    func reserve(_ new: [ReservedArea]) {
        guard new != areas else { return }
        let wasEmpty = areas.isEmpty
        areas = new
        if new.isEmpty { return stop() }
        isTrusted = AXIsProcessTrusted()
        guard isTrusted else { return waitForTrust() }
        if wasEmpty || running.isEmpty { start() } else { watched.keys.forEach(check) }
    }

    /// macOS no avisa cuando se concede el permiso.
    private func waitForTrust() {
        guard waiting == nil else { return }
        waiting = Task { [weak self] in
            while !Task.isCancelled, !AXIsProcessTrusted() { try? await Task.sleep(for: .seconds(2)) }
            guard !Task.isCancelled, let self else { return }
            waiting = nil
            isTrusted = true
            if !areas.isEmpty { start() }
        }
    }

    private func start() {
        guard running.isEmpty else { return }
        // Al frente también: una app puede haber nacido sin icono y tenerlo después.
        running = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.watchApps() }
            }
        }
        watchApps()
    }

    private func stop() {
        waiting?.cancel()
        waiting = nil
        running.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        running = []
        pending.values.forEach { $0.cancel() }
        pending = [:]
        for observer in watched.values {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        watched = [:]
    }

    private func watchApps() {
        guard !running.isEmpty else { return }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() && $0.processIdentifier > 0 && allows($0.processIdentifier)
        }
        let alive = Set(apps.map(\.processIdentifier))
        for (pid, observer) in watched where !alive.contains(pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            watched[pid] = nil
        }
        for pid in alive where watched[pid] == nil {
            var observer: AXObserver?
            let callback: AXObserverCallback = { _, element, _, context in
                guard let context else { return }
                var pid: pid_t = 0
                AXUIElementGetPid(element, &pid)
                let keeper = Unmanaged<WindowKeeper>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { keeper.check(pid) }
            }
            guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { continue }
            watched[pid] = observer
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            // Vive lo mismo que la app, así que el puntero sin retener siempre es válido.
            worker.subscribe(observer, pid: pid, context: Unmanaged.passUnretained(self).toOpaque()) { [weak self] in
                Task { @MainActor in self?.check(pid) }
            }
        }
    }

    /// Mira las ventanas de una app cuando dejan de moverse y se ha soltado el ratón.
    private func check(_ pid: pid_t) {
        pending[pid]?.cancel()
        pending[pid] = Task { [weak self] in
            repeat { try? await Task.sleep(for: .milliseconds(200)) }
            while !Task.isCancelled && NSEvent.pressedMouseButtons != 0
            guard !Task.isCancelled, let self, !areas.isEmpty else { return }
            pending[pid] = nil
            worker.fit(pid, into: areas)
        }
    }
}

/// Habla con las otras apps fuera del hilo principal: si una no responde, la barra no se queda parada.
private nonisolated final class WindowWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.isles.ventanas", qos: .userInitiated)
    /// Solo se toca dentro de `queue`.
    private var attempts: [CFHashCode: [Date]] = [:]

    private struct Box<Value>: @unchecked Sendable { let value: Value }

    /// Una app recién abierta tarda en contestar a Accesibilidad: se insiste durante unos segundos.
    func subscribe(_ observer: AXObserver, pid: pid_t, context: UnsafeMutableRawPointer, tries: Int = 20, ready: @escaping @Sendable () -> Void) {
        let box = Box(value: (observer, context))
        queue.async { [self] in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            let names = [kAXWindowCreatedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowDeminiaturizedNotification]
            let results = names.map { AXObserverAddNotification(box.value.0, app, $0 as CFString, box.value.1) }
            if results.contains(.cannotComplete), tries > 1, kill(pid, 0) == 0 {
                queue.asyncAfter(deadline: .now() + 0.5) { [self] in
                    subscribe(box.value.0, pid: pid, context: box.value.1, tries: tries - 1, ready: ready)
                }
            } else {
                ready()
            }
        }
    }

    func fit(_ pid: pid_t, into areas: [ReservedArea]) {
        queue.async { [self] in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            guard let windows: [AXUIElement] = read(app, kAXWindowsAttribute) else { return }
            for window in windows { fit(window, into: areas) }
        }
    }

    private func fit(_ window: AXUIElement, into areas: [ReservedArea]) {
        AXUIElementSetMessagingTimeout(window, 0.5)
        guard read(window, kAXSubroleAttribute) == kAXStandardWindowSubrole,
              read(window, kAXMinimizedAttribute) != true, read(window, "AXFullScreen") != true,
              let frame = frame(of: window),
              let area = areas.first(where: { $0.screen.contains(CGPoint(x: frame.midX, y: frame.midY)) }),
              let new = area.fitted(frame)
        else { return }
        // Una app empeñada en su tamaño no entra en una pelea sin fin.
        let key = CFHash(window), now = Date.now
        let recent = (attempts[key] ?? []).filter { now.timeIntervalSince($0) < 10 }
        guard recent.count < 4 else { return }
        attempts[key] = recent + [now]

        // Primero encoge: si bajara antes, se saldría por abajo y macOS la recolocaría.
        var size = new.size, origin = new.origin
        if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) }
        if !area.isBottom, let value = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) }
    }

    private func read<Value>(_ element: AXUIElement, _ name: String) -> Value? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? Value
    }

    private func frame(of window: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }
}
