import AppKit
import Observation

/// Une los módulos: la barra, el notch y Ajustes, sobre la misma configuración y los mismos servicios.
@main
final class IslesApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let config = ConfigStore()
    private let services = AppServices()
    private lazy var model = BarModel(config: config, services: services)
    private lazy var bars = BarController(model: model)
    private lazy var notch = NotchController(services: services) { [weak self] in self?.showSettings() }
    private lazy var settings = SettingsWindow(model: model)
    private var statusItem: NSStatusItem?
    private var defaultsObserver: (any NSObjectProtocol)?
    private var signals: [any DispatchSourceSignal] = []

    static func main() {
        if CommandLine.arguments.contains(DockSwap.restoreArgument) { return DockSwap.restoreAfterExit() }
        let app = NSApplication.shared
        let delegate = IslesApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: Ajuste.valoresPorDefecto)
        model.openSettings = { [weak self] in self?.showSettings() }
        services.notices.canShow = { [weak self] in self?.showsNotice(persistent: $0) ?? false }
        addStatusItem()
        apply()

        // Con cola y no con selector: este aviso puede salir de cualquier hilo.
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.defaultsChanged() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        quitOnSignals()
    }

    func applicationWillTerminate(_ notification: Notification) {
        config.saveNow()
        services.notes.saveNow()
        bars.restoreDock()
        services.media.cerrar()
        services.notices.stop()
    }

    /// Aplica la configuración y vuelve a hacerlo cada vez que cambia.
    private func apply() {
        withObservationTracking {
            notch.isEnabled = config.notchEnabled
            bars.refresh()
            updateNeeds()
        } onChange: { [weak self] in
            Task { @MainActor in self?.apply() }
        }
    }

    /// Los ajustes del notch viven en UserDefaults: cambian qué servicios hacen falta y dónde cabe la barra.
    private func defaultsChanged() {
        updateNeeds()
        bars.refresh()
    }

    private func updateNeeds() {
        services.update(needs: model.needs.union(config.notchEnabled ? AppServices.notchNeeds() : []))
    }

    /// Las persistentes solo esperan en la barra; en el notch pasan y se van.
    private func showsNotice(persistent: Bool) -> Bool {
        if !persistent, notch.isShowing, Ajuste.bool(Ajuste.avisosMac) { return true }
        return config.barEnabled && config.bar.showsNotices && bars.isVisibleForNotices
    }

    @objc private func screensSlept() { services.isAsleep = true }
    @objc private func screensWoke() { services.isAsleep = false }

    /// `killall Isles` sale por la puerta normal, sin dejar huérfano el proceso que lee la música.
    private func quitOnSignals() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
    }

    // MARK: Barra de menús

    /// Una salida siempre a mano, aunque no se vea ningún módulo.
    private func addStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.on.capsule", accessibilityDescription: "Isles")
        item.menu = NSMenu()
        item.menu?.delegate = self
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, key: String = "", on: Bool? = nil) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            if let on { item.state = on ? .on : .off }
            return item
        }
        _ = add("Barra", #selector(toggleBar), on: config.barEnabled)
        _ = add("Notch", #selector(toggleNotch), on: config.notchEnabled)
        _ = add("Sustituir el Dock", #selector(toggleDock), on: config.replacesDock)
        if config.profiles.count > 1 {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Perfil"))
            for profile in config.profiles {
                add(profile.name, #selector(chooseProfile), on: profile.id == config.activeID).representedObject = profile.id
            }
        }
        menu.addItem(.separator())
        _ = add("Ajustes…", #selector(showSettings), key: ",")
        menu.addItem(withTitle: "Salir de Isles", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    @objc private func toggleBar() { config.barEnabled.toggle() }
    @objc private func toggleDock() { model.setReplacesDock(!config.replacesDock) }
    @objc private func toggleNotch() { config.notchEnabled.toggle() }
    @objc private func chooseProfile(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { config.activeID = id }
    }
    @objc private func showSettings() { settings.show() }
}
