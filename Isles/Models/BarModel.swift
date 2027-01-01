import AppKit
import Observation
import UniformTypeIdentifiers

/// Lo que comparten las barras de todas las pantallas.
@Observable
final class BarModel {
    struct OpenPanel: Equatable {
        let display: CGDirectDisplayID
        let item: UUID
    }

    let config: ConfigStore
    @ObservationIgnored let services: AppServices
    @ObservationIgnored let windows = WindowKeeper()
    @ObservationIgnored var openSettings: () -> Void = {}

    /// El panel abierto. Solo puede haber uno entre todas las pantallas.
    var open: OpenPanel? { didSet { if open != nil { hover.dismiss() } } }
    /// Las pantallas donde la barra, con «Ocultar», ha salido.
    var revealed: Set<CGDirectDisplayID> = []
    /// Lo que se está arrastrando para cambiarlo de sitio.
    let drag = BarDrag()
    /// La isla a la que se le está cambiando el tamaño.
    let resize = BarResize()
    /// Lo que hay bajo el puntero.
    let hover = BarHover()

    init(config: ConfigStore, services: AppServices) {
        self.config = config
        self.services = services
    }

    func press(_ item: ItemConfig, on display: CGDirectDisplayID) {
        let panel = OpenPanel(display: display, item: item.id)
        hover.dismiss()
        switch item.content {
        case .app(let path):
            open = nil
            if let entry = services.apps.entry(at: path) { activate(entry) } else { services.apps.open(path: path) }
        case .folder:
            open = open == panel ? nil : panel
        case .widget(let kind):
            if kind.panelSize != nil {
                open = open == panel ? nil : panel
                return
            }
            open = nil
            switch kind {
            case .launchpad: openAppsGrid()
            case .trash: NSWorkspace.shared.open(URL.homeDirectory.appending(path: ".Trash"))
            case .settings: openSettings()
            default: break
            }
        }
    }

    /// Trae una app al frente. Si ya lo está, lo que diga su opción.
    func activate(_ entry: RunningApps.Entry) {
        guard entry.isActive else { return services.apps.activate(entry) }
        switch config.bar.activeClick {
        case .nothing: services.apps.activate(entry)
        case .hide: services.apps.hide(entry)
        case .cycle:
            // Sin otra ventana, lo de siempre: así se abre una si no tenía ninguna.
            Task { if await !DockWatch.cycleWindows(of: entry.id) { services.apps.activate(entry) } }
        }
    }

    /// Pregunta qué imagen ponerle a una app.
    func chooseIcon(for item: UUID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .icns]
        panel.prompt = "Usar"
        panel.message = "Elige el icono que quieres para esta app en Isles"
        NSApp.activate()
        panel.begin { [weak self] response in
            guard response == .OK, let file = panel.url, let name = CustomIcons.save(file) else { return }
            self?.config.update(item) { $0.icon = name }
        }
    }

    /// La opción «Sustituir el Dock». Al encenderla se pide el permiso para reservar el sitio.
    func setReplacesDock(_ on: Bool) {
        config.replacesDock = on
        if on, !windows.isTrusted { windows.askForTrust() }
    }

    /// La opción de enseñar las ventanas. Al encenderla macOS pide Grabación de pantalla.
    func setPreviewsWindows(_ on: Bool) {
        config.bar.previewsWindows = on
        if on, !WindowShot.isAllowed { CGRequestScreenCaptureAccess() }
    }

    /// Pasa a una ventana elegida en la previsualización.
    func show(_ window: WindowShot, of app: pid_t) {
        hover.dismiss()
        // Las propias, como la de Ajustes, sin Accesibilidad: sobre uno mismo solo vale en el hilo principal.
        if app == getpid() {
            NSApp.activate()
            NSApp.window(withWindowNumber: Int(window.id))?.makeKeyAndOrderFront(nil)
            return
        }
        Task {
            await window.raise(in: app)
            // Ya está delante, y repetirlo podría llevar a otra de sus ventanas.
            if case .elsewhere = window.state { return }
            NSRunningApplication(processIdentifier: app)?.activate()
        }
    }

    func openCalendar() {
        open = nil
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        services.apps.open(path: url.path)
    }

    // MARK: AirDrop

    func airDrop(_ files: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: files) else { return NSSound.beep() }
        open = nil
        // Para que la ventana de elegir a quién salga delante.
        NSApp.activate()
        service.perform(withItems: files)
    }

    func chooseForAirDrop() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Enviar"
        panel.message = "Elige lo que quieres enviar con AirDrop"
        open = nil
        NSApp.activate()
        panel.begin { [weak self] response in
            if response == .OK { self?.airDrop(panel.urls) }
        }
    }

    func openAirDrop() {
        open = nil
        services.apps.open(path: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")
    }

    // MARK: Carpetas

    /// Abre un archivo de una carpeta desplegada. Con ⌘ lo enseña en el Finder, como el Dock.
    func openFile(_ file: FolderFile) {
        if NSEvent.modifierFlags.contains(.command) { return reveal(file) }
        open = nil
        NSWorkspace.shared.open(file.url)
    }

    func reveal(_ file: FolderFile) {
        open = nil
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    /// Pregunta qué carpetas poner y las deja detrás de un elemento.
    func chooseFolders(after item: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = .homeDirectory
        panel.prompt = "Añadir"
        panel.message = "Elige las carpetas que quieres en la barra"
        NSApp.activate()
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            for url in panel.urls.reversed() { self?.config.add(DockImport.folder(at: url.path), after: item) }
        }
    }

    private func openAppsGrid() {
        let candidates = ["/System/Applications/Apps.app", "/System/Applications/Launchpad.app"]
        if let path = candidates.first(where: FileManager.default.fileExists) { services.apps.open(path: path) }
    }

    /// Archivos soltados sobre un elemento.
    func receive(_ files: [URL], on item: ItemConfig) {
        switch item.content {
        case .widget(.shelf):
            services.shelf.anadir(files)
        case .widget(.airdrop):
            airDrop(files)
        case .widget(.trash):
            // A la Papelera, de donde se pueden recuperar; nunca se borran.
            NSWorkspace.shared.recycle(files)
        case .folder(let path) where !files.contains(where: { $0.pathExtension == "app" }):
            Task { if await !Folders.move(files, to: URL(filePath: path)) { NSSound.beep() } }
        case .app(let path) where !files.contains(where: { $0.pathExtension == "app" }):
            services.apps.open(path: path, files: files)
        default:
            for file in files {
                if file.pathExtension == "app" {
                    config.add(.app(file.path), before: item.id)
                } else if file.hasDirectoryPath {
                    config.add(DockImport.folder(at: file.path), before: item.id)
                } else {
                    services.shelf.anadir([file])
                }
            }
        }
    }

    /// Lo que necesitan los widgets de la barra.
    var needs: Set<ServiceNeed> {
        guard config.barEnabled else { return [] }
        var needs = config.bar.islands.flatMap(\.items).compactMap(\.widget).reduce(into: Set<ServiceNeed>()) { $0.formUnion($1.needs) }
        if config.bar.showsBadges { needs.insert(.dock) }
        if config.bar.showsNotices { needs.insert(.notices) }
        return needs
    }
}
