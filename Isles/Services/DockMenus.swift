import AppKit
import ApplicationServices
import Observation

/// El menú que el Dock de macOS daría a una app o a la papelera: sus ventanas y sus propias órdenes, como «Nueva nota».
/// Las pone cada app y solo las sabe el Dock, que las cuenta por Accesibilidad al abrir el menú. Se abre, se lee y se
/// cierra en unas centésimas, al pulsar el botón derecho.
@Observable
final class DockMenus {
    nonisolated struct Command: Identifiable, Sendable {
        /// Dónde está, menú a menú.
        let id: [Int]
        let title: String
        let isOn: Bool
        let isEnabled: Bool
        let children: [Command]
        var isSeparator: Bool { title.isEmpty && children.isEmpty }
    }

    struct Menu {
        /// Las ventanas y lo propio de la app.
        var commands: [Command] = []
        var login: Command?
        /// En qué escritorio sale, si hay varios.
        var desktops: [Command] = []
        /// Lo último: en la papelera, vaciarla.
        var last: Command?
    }

    nonisolated static let trash = "trash"
    /// El último leído, y de quién es.
    private(set) var path: String?
    private(set) var menu: Menu?

    func menu(of path: String) -> Menu? { path == self.path ? menu : nil }

    /// Lo lee antes de enseñar el menú de Isles. Si el Dock tarda, sale sin él.
    func load(_ path: String) async {
        (self.path, menu) = (path, nil)
        guard AXIsProcessTrusted(), let dock = Self.dock else { return }
        guard let found = await Self.read(path, dock: dock), self.path == path else { return }
        menu = Self.sort(found, isFinder: path == Self.finder)
    }

    func press(_ command: Command, of path: String) {
        guard let dock = Self.dock else { return }
        Task { await Self.press(command, path: path, dock: dock) }
    }

    /// «Mostrar todas las ventanas», que lo hace el propio Dock.
    func showWindows(of path: String) {
        guard let dock = Self.dock else { return }
        Task { await Self.expose(path, dock: dock) }
    }

    private static var dock: pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier }
    nonisolated static let finder = "/System/Library/CoreServices/Finder.app"

    /// Separa lo de la app de lo que el Dock pone en todas, que Isles ya tiene. Va por su sitio: los textos cambian con el idioma.
    private static func sort(_ found: [Command], isFinder: Bool) -> Menu {
        var menu = Menu(last: found.last), groups = found.split(whereSeparator: \.isSeparator).map(Array.init)
        // Mostrar las ventanas, ocultar y salir.
        if !groups.isEmpty { groups.removeLast() }
        // «Opciones»: mantener en el Dock, abrir al iniciar sesión, mostrar en el Finder y, con varios escritorios, en cuál sale.
        if !isFinder, let options = groups.last?.last, options.children.count >= 3 {
            groups[groups.count - 1].removeLast()
            menu.login = options.children[1]
            menu.desktops = options.children.dropFirst(3).filter { !$0.isSeparator }
        }
        for group in groups where !group.isEmpty {
            if let last = menu.commands.last { menu.commands.append(Command(id: last.id + [-1], title: "", isOn: false, isEnabled: false, children: [])) }
            menu.commands += group
        }
        return menu
    }

    // MARK: Accesibilidad, fuera del hilo principal

    @concurrent private nonisolated static func read(_ path: String, dock: pid_t) async -> [Command]? {
        guard let item = item(path, dock: dock), let menu = open(item) else { return nil }
        defer { AXUIElementPerformAction(menu, kAXCancelAction as CFString) }
        return commands(in: menu, at: [])
    }

    @concurrent private nonisolated static func press(_ command: Command, path: String, dock: pid_t) async {
        guard let item = item(path, dock: dock), let menu = open(item) else { return }
        var level = menu, target: AXUIElement?
        for (depth, index) in command.id.enumerated() {
            let entries = value(level, kAXChildrenAttribute) as [AXUIElement]? ?? []
            let isLast = depth == command.id.count - 1
            // Puede haber cambiado desde que se leyó: la orden tiene que ser la misma.
            let entry = isLast ? (entries.indices.contains(index) && title(entries[index]) == command.title ? entries[index] : entries.first { title($0) == command.title })
                : (entries.indices.contains(index) ? entries[index] : nil)
            guard let entry else { break }
            if isLast { target = entry } else if let next = (value(entry, kAXChildrenAttribute) as [AXUIElement]?)?.first { level = next } else { break }
        }
        if let target { AXUIElementPerformAction(target, kAXPressAction as CFString) } else { AXUIElementPerformAction(menu, kAXCancelAction as CFString) }
    }

    @concurrent private nonisolated static func expose(_ path: String, dock: pid_t) async {
        if let item = item(path, dock: dock) { AXUIElementPerformAction(item, "AXShowExpose" as CFString) }
    }

    private nonisolated static func item(_ path: String, dock: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(dock)
        // Con una app que no responde, el Dock también se queda esperando.
        AXUIElementSetMessagingTimeout(app, 0.4)
        let items = (value(app, kAXChildrenAttribute) as [AXUIElement]? ?? []).flatMap { value($0, kAXChildrenAttribute) as [AXUIElement]? ?? [] }
        return items.first {
            if path == trash { return value($0, kAXSubroleAttribute) == kAXTrashDockItemSubrole }
            return value($0, kAXSubroleAttribute) == kAXApplicationDockItemSubrole && (value($0, kAXURLAttribute) as URL?)?.path.realPath == path
        }
    }

    private nonisolated static func open(_ item: AXUIElement) -> AXUIElement? {
        AXUIElementSetMessagingTimeout(item, 0.4)
        guard AXUIElementPerformAction(item, kAXShowMenuAction as CFString) == .success else { return nil }
        for _ in 0..<100 {
            if let menu = (value(item, kAXChildrenAttribute) as [AXUIElement]?)?.first { return menu }
            usleep(1000)
        }
        return nil
    }

    private nonisolated static func commands(in menu: AXUIElement, at place: [Int]) -> [Command] {
        (value(menu, kAXChildrenAttribute) as [AXUIElement]? ?? []).enumerated().map { index, entry in
            // Todo de una vez: cada pregunta alarga lo que el menú del Dock está a la vista.
            let names = [kAXTitleAttribute, kAXMenuItemMarkCharAttribute, kAXEnabledAttribute, kAXChildrenAttribute] as CFArray
            var found: CFArray?
            AXUIElementCopyMultipleAttributeValues(entry, names, [], &found)
            let values = found as? [Any] ?? []
            func at<Value>(_ index: Int) -> Value? { values.indices.contains(index) ? values[index] as? Value : nil }
            let id = place + [index], submenu = (at(3) as [AXUIElement]?)?.first
            return Command(id: id, title: at(0) ?? "", isOn: (at(1) as String?).map { !$0.isEmpty } ?? false, isEnabled: at(2) ?? true,
                           children: place.count < 3 ? submenu.map { commands(in: $0, at: id) } ?? [] : [])
        }
    }

    private nonisolated static func title(_ entry: AXUIElement) -> String { value(entry, kAXTitleAttribute) ?? "" }

    private nonisolated static func value<Value>(_ element: AXUIElement, _ name: String) -> Value? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? Value
    }
}
