import AppKit
import ApplicationServices
import Observation

/// Una ventana guardada en el Dock.
nonisolated struct MinimizedWindow: Identifiable, Equatable, @unchecked Sendable {
    let id: CFHashCode
    let title: String
    let app: pid_t
    let path: String?
    let element: AXUIElement
}

/// Lo que solo sabe el Dock de macOS: los globos de las apps y las ventanas minimizadas. Sigue abierto aunque
/// esté escondido, y lo cuenta por Accesibilidad. No avisa de los cambios, así que se mira cada poco; al minimizar sí avisan las apps.
@Observable
final class DockWatch {
    /// El texto del globo de cada app, por su ruta.
    private(set) var badges: [String: String] = [:]
    private(set) var minimized: [MinimizedWindow] = []
    @ObservationIgnored private var titles: [String] = []
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var observers: [pid_t: WindowObserver] = [:]

    func start() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: .seconds(2.5), tolerance: .milliseconds(500))
            }
        }
    }

    func stop() {
        polling?.cancel()
        polling = nil
        observers.values.forEach { $0.stop() }
        observers = [:]
        (badges, minimized, titles) = ([:], [], [])
    }

    func minimized(of app: pid_t) -> [MinimizedWindow] { minimized.filter { $0.app == app } }

    func restore(_ window: MinimizedWindow) {
        minimized.removeAll { $0.id == window.id }
        Task {
            await Self.restore(window.element)
            NSRunningApplication(processIdentifier: window.app)?.activate()
        }
    }

    private func look() async {
        guard AXIsProcessTrusted(), let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier,
              let found = await Self.read(dock), !Task.isCancelled else { return }
        if badges != found.badges { badges = found.badges }
        // El Dock no dice de qué app es cada ventana. Preguntarlo a todas cuesta más: solo si hay cambios.
        // Con «Minimizar ventanas en el icono de la aplicación» el Dock no cuenta ninguna, y se pregunta mientras las haya.
        if titles != found.titles || minimized.count != found.titles.count {
            await scan()
            titles = found.titles
        }
        await observeApps()
    }

    private var apps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() && !$0.isTerminated }
    }

    private func scan() async {
        let windows = await Self.windows(of: apps.map { ($0.processIdentifier, $0.bundleURL?.path.realPath) })
        guard !Task.isCancelled else { return }
        let kept = minimized.filter(windows.contains)
        let updated = kept + windows.filter { !kept.contains($0) }
        if minimized != updated { minimized = updated }
    }

    private func observeApps() async {
        let running = Set(apps.map(\.processIdentifier))
        for app in observers.keys where !running.contains(app) { observers.removeValue(forKey: app)?.stop() }
        for app in running where observers[app] == nil {
            // Una app que no responde no se vuelve a intentar hasta la próxima vuelta.
            guard let observer = await WindowObserver.make(for: app, watch: Unmanaged.passUnretained(self).toOpaque()) else { continue }
            guard polling != nil, observers[app] == nil else { continue }
            observer.start()
            observers[app] = observer
        }
    }

    /// Una app ha minimizado o recuperado una ventana. Se le pregunta solo a ella, para que salga enseguida.
    fileprivate func windowsChanged(in app: pid_t) {
        let path = NSRunningApplication(processIdentifier: app)?.bundleURL?.path.realPath
        Task {
            let windows = await Self.windows(of: [(app, path)])
            guard polling != nil else { return }
            // En su sitio las que ya estaban; las nuevas, al final.
            let kept = minimized.filter { old in old.app != app || windows.contains(old) }
            let updated = kept + windows.filter { !kept.contains($0) }
            if minimized != updated { minimized = updated }
        }
    }

    // MARK: Accesibilidad, fuera del hilo principal

    @concurrent private nonisolated static func read(_ dock: pid_t) async -> (badges: [String: String], titles: [String])? {
        let app = AXUIElementCreateApplication(dock)
        AXUIElementSetMessagingTimeout(app, 1)
        guard let lists: [AXUIElement] = value(app, kAXChildrenAttribute) else { return nil }
        var badges: [String: String] = [:], titles: [String] = []
        for item in lists.flatMap({ value($0, kAXChildrenAttribute) as [AXUIElement]? ?? [] }) {
            switch value(item, kAXSubroleAttribute) as String? {
            case kAXApplicationDockItemSubrole:
                guard let label: String = value(item, "AXStatusLabel"), !label.isEmpty, let url: URL = value(item, kAXURLAttribute) else { continue }
                badges[url.path.realPath] = label
            case kAXMinimizedWindowDockItemSubrole:
                titles.append(value(item, kAXTitleAttribute) ?? "")
            default: break
            }
        }
        return (badges, titles)
    }

    @concurrent private nonisolated static func windows(of apps: [(pid_t, String?)]) async -> [MinimizedWindow] {
        apps.flatMap { pid, path -> [MinimizedWindow] in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            return (value(app, kAXWindowsAttribute) as [AXUIElement]? ?? []).compactMap { window -> MinimizedWindow? in
                guard value(window, kAXMinimizedAttribute) == true else { return nil }
                return MinimizedWindow(id: CFHash(window), title: value(window, kAXTitleAttribute) ?? "", app: pid, path: path, element: window)
            }
        }
    }

    @concurrent private nonisolated static func restore(_ window: AXUIElement) async {
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    /// Trae al frente la ventana de más atrás de una app, para ir pasando por todas.
    /// - Returns: `false` si no hay otra a la que pasar.
    @concurrent nonisolated static func cycleWindows(of app: pid_t) async -> Bool {
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 1)
        let windows = (value(element, kAXWindowsAttribute) as [AXUIElement]? ?? []).filter {
            value($0, kAXSubroleAttribute) == kAXStandardWindowSubrole && value($0, kAXMinimizedAttribute) != true
        }
        guard windows.count > 1, let last = windows.last else { return false }
        AXUIElementSetAttributeValue(last, kAXMainAttribute as CFString, kCFBooleanTrue)
        return AXUIElementPerformAction(last, kAXRaiseAction as CFString) == .success
    }

    private nonisolated static func value<Value>(_ element: AXUIElement, _ name: String) -> Value? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? Value
    }
}

/// Avisa en cuanto una app minimiza o recupera una ventana, sin esperar a la siguiente vuelta.
private nonisolated struct WindowObserver: @unchecked Sendable {
    private let observer: AXObserver

    /// - Parameter watch: el `DockWatch` que escucha. Los suelta todos al parar, y vive lo que la app.
    @concurrent static func make(for app: pid_t, watch: sending UnsafeMutableRawPointer) async -> WindowObserver? {
        var observer: AXObserver?
        let changed: AXObserverCallback = { _, window, _, watch in
            var app: pid_t = 0
            guard let watch, AXUIElementGetPid(window, &app) == .success else { return }
            let found = Unmanaged<DockWatch>.fromOpaque(watch).takeUnretainedValue()
            MainActor.assumeIsolated { found.windowsChanged(in: app) }
        }
        guard AXObserverCreate(app, changed, &observer) == .success, let observer else { return nil }
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.5)
        guard AXObserverAddNotification(observer, element, kAXWindowMiniaturizedNotification as CFString, watch) == .success else { return nil }
        AXObserverAddNotification(observer, element, kAXWindowDeminiaturizedNotification as CFString, watch)
        return WindowObserver(observer: observer)
    }

    func start() { CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
    func stop() { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
}
