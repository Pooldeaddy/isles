import AppKit

/// Dice dónde está el puntero a todos los módulos. Lo mira en vez de recibir cada `mouseMoved`: un ratón
/// de juego manda más de 300 por segundo y macOS los entregaba uno a uno a la barra y al notch.
final class PointerWatcher {
    static let shared = PointerWatcher()

    typealias Handler = (_ point: NSPoint, _ isPressed: Bool) -> Void

    private static let fast = 1.0 / 60, slow = 1.0 / 10
    private var handlers: [UUID: Handler] = [:]
    private var timer: Timer?
    private var last = NSPoint.zero
    private var lastMove = TimeInterval.zero
    private var isAsleep = false
    private var observers: [any NSObjectProtocol] = []

    private init() {
        let center = NSWorkspace.shared.notificationCenter
        observers = [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)].map { name, asleep in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isAsleep = asleep
                    self?.restart()
                }
            }
        }
    }

    func add(_ handler: @escaping Handler) -> UUID {
        let id = UUID()
        handlers[id] = handler
        restart()
        return id
    }

    func remove(_ id: UUID) {
        handlers[id] = nil
        restart()
    }

    private func restart() {
        timer?.invalidate()
        timer = nil
        if !handlers.isEmpty, !isAsleep { schedule(Self.slow) }
    }

    private func schedule(_ interval: TimeInterval) {
        timer?.invalidate()
        let new = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        new.tolerance = interval / 5
        // `.common`: también mientras hay un menú abierto o se arrastra algo.
        RunLoop.main.add(new, forMode: .common)
        timer = new
    }

    private func look() {
        let point = NSEvent.mouseLocation, now = ProcessInfo.processInfo.systemUptime
        if point != last { (last, lastMove) = (point, now) }
        let wanted = now - lastMove < 0.5 ? Self.fast : Self.slow
        if let timer, timer.timeInterval != wanted { schedule(wanted) }
        let isPressed = NSEvent.pressedMouseButtons & 1 != 0
        handlers.values.forEach { $0(point, isPressed) }
    }
}
