import AppKit
import Observation

/// Las apps abiertas que tendrían icono en el Dock, en un orden que no salta.
@Observable
final class RunningApps {
    struct Entry: Identifiable, Equatable {
        let id: pid_t
        let name: String
        let path: String?
        let icon: NSImage
        let isActive: Bool
        let isHidden: Bool
    }

    private(set) var entries: [Entry] = []
    /// Las que se están abriendo, por su ruta.
    private(set) var launching: Set<String> = []

    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init() {
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
        ]
        observers = names.map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        for (name, isStarting) in [(NSWorkspace.willLaunchApplicationNotification, true), (NSWorkspace.didLaunchApplicationNotification, false)] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let path = app?.bundleURL?.path.realPath else { return }
                MainActor.assumeIsolated {
                    if isStarting { self?.startLaunching(path) } else { self?.launching.remove(path) }
                }
            })
        }
        refresh()
    }

    private func refresh() {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier > 0
        }
        let known = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.id, $0) })
        let icons = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.icon) })
        let updated = running.enumerated()
            .sorted { (known[$0.element.processIdentifier] ?? .max, $0.offset) < (known[$1.element.processIdentifier] ?? .max, $1.offset) }
            .map { _, app in
                Entry(
                    id: app.processIdentifier,
                    name: app.localizedName ?? "App",
                    path: app.bundleURL?.path.realPath,
                    icon: icons[app.processIdentifier] ?? app.icon ?? NSWorkspace.shared.icon(for: .applicationBundle),
                    isActive: app.isActive,
                    isHidden: app.isHidden
                )
            }
        if updated != entries { entries = updated }
    }

    private func startLaunching(_ path: String) {
        guard launching.insert(path).inserted else { return }
        // Por si una no llega a avisar de que ha terminado.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.launching.remove(path)
        }
    }

    /// Las que no están fijadas en ninguna isla.
    func unpinned(in islands: [IslandConfig]) -> [Entry] {
        let pinned = Set(islands.flatMap(\.items).compactMap { if case .app(let path) = $0.content { path } else { nil } })
        return entries.filter { $0.path.map { !pinned.contains($0) } ?? true }
    }

    /// Pone estas en este orden, en los sitios que ya ocupan entre todas. Dura hasta cerrar Isles.
    func reorder(_ order: [pid_t]) {
        let moved = order.compactMap { id in entries.first { $0.id == id } }
        let ids = Set(moved.map(\.id))
        var next = moved.makeIterator()
        entries = entries.map { ids.contains($0.id) ? next.next() ?? $0 : $0 }
    }

    func entry(at path: String) -> Entry? { entries.first { $0.path == path } }

    /// Como un clic en el Dock: la trae al frente y reabre su ventana si no tiene ninguna.
    func open(path: String, files: [URL] = []) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let app = URL(filePath: path)
        if entry(at: path) == nil { startLaunching(path) }
        let done: @Sendable (NSRunningApplication?, (any Error)?) -> Void = { [weak self] _, error in
            guard error != nil else { return }
            Task { @MainActor in self?.launching.remove(path) }
        }
        if files.isEmpty {
            NSWorkspace.shared.openApplication(at: app, configuration: configuration, completionHandler: done)
        } else {
            NSWorkspace.shared.open(files, withApplicationAt: app, configuration: configuration, completionHandler: done)
        }
    }

    func activate(_ entry: Entry) {
        if let path = entry.path { open(path: path) } else { NSRunningApplication(processIdentifier: entry.id)?.activate() }
    }

    func hide(_ entry: Entry) { NSRunningApplication(processIdentifier: entry.id)?.hide() }
    func quit(_ entry: Entry) { NSRunningApplication(processIdentifier: entry.id)?.terminate() }
    func forceQuit(_ entry: Entry) { NSRunningApplication(processIdentifier: entry.id)?.forceTerminate() }

    func setHidden(_ entry: Entry, _ isHidden: Bool) {
        if isHidden { hide(entry) } else { NSRunningApplication(processIdentifier: entry.id)?.unhide() }
    }

    func hideOthers(_ entry: Entry) {
        activate(entry)
        for other in entries where other.id != entry.id && other.id != getpid() { hide(other) }
    }
}
