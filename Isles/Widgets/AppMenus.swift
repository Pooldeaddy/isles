import SwiftUI

/// Lo que el Dock de macOS enseña arriba del todo: las ventanas de la app y sus propias órdenes.
struct DockCommands: View {
    let path: String?
    /// La app abierta, si lo está.
    let app: pid_t?
    @Environment(BarModel.self) private var model

    var body: some View {
        if let path, let commands = model.services.dockMenus.menu(of: path)?.commands, !commands.isEmpty {
            CommandList(commands: commands, path: path)
            Divider()
            // No todas las apps dan su lista de ventanas.
            if let app { MinimizedMenu(app: app, known: Set(commands.map(\.title))) }
        } else if let app {
            MinimizedMenu(app: app)
        }
    }
}

private struct CommandList: View {
    let commands: [DockMenus.Command]
    let path: String
    @Environment(BarModel.self) private var model

    var body: some View {
        ForEach(commands) { command in
            if command.isSeparator {
                Divider()
            } else if !command.children.isEmpty {
                // Dentro de sí misma: sin `AnyView`, el tipo no se acabaría nunca.
                Menu(command.title) { AnyView(CommandList(commands: command.children, path: path)) }
            } else {
                CommandButton(command: command, path: path)
            }
        }
    }
}

private struct CommandButton: View {
    let command: DockMenus.Command
    let path: String
    @Environment(BarModel.self) private var model

    var body: some View {
        Group {
            if command.isOn {
                Toggle(command.title, isOn: Binding { true } set: { _ in press() })
            } else {
                Button(command.title, action: press)
            }
        }
        .disabled(!command.isEnabled)
    }

    private func press() {
        model.open = nil
        model.services.dockMenus.press(command, of: path)
    }
}

/// «Opciones» del Dock: abrir al iniciar sesión, enseñarla en el Finder y en qué escritorio sale.
struct DockOptions: View {
    let path: String
    @Environment(BarModel.self) private var model

    var body: some View {
        let menu = model.services.dockMenus.menu(of: path)
        if let login = menu?.login { CommandButton(command: login, path: path) }
        Button("Mostrar en el Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }
        if let desktops = menu?.desktops, !desktops.isEmpty {
            Divider()
            CommandList(commands: desktops, path: path)
        }
    }
}

/// Lo último del menú del Dock: enseñar las ventanas, ocultar y salir. Con ⌥, lo mismo que allí.
struct DockActions: View {
    let entry: RunningApps.Entry
    @Environment(BarModel.self) private var model

    var body: some View {
        let apps = model.services.apps
        if let path = entry.path, model.services.dockMenus.menu(of: path) != nil {
            Button("Mostrar todas las ventanas") { model.services.dockMenus.showWindows(of: path) }
        }
        Button(entry.isHidden ? "Mostrar" : "Ocultar") { apps.setHidden(entry, !entry.isHidden) }
            .modifierKeyAlternate(.option) { Button("Ocultar otras apps") { apps.hideOthers(entry) } }
        // El Finder no se cierra.
        if entry.path != DockMenus.finder {
            Button("Salir") { apps.quit(entry) }
                .modifierKeyAlternate(.option) { Button("Forzar salida") { apps.forceQuit(entry) } }
        }
        Divider()
    }
}

/// El menú de una app fijada: lo del Dock y, aparte, lo de la barra.
struct PinnedAppMenu: View {
    let item: ItemConfig
    let path: String
    @Environment(BarModel.self) private var model

    var body: some View {
        let entry = model.services.apps.entry(at: path)
        DockCommands(path: path, app: entry?.id)
        Menu("Opciones") {
            Button("Quitar de la barra") { model.config.remove(item.id) }
            DockOptions(path: path)
            Divider()
            Button("Cambiar icono…") { model.chooseIcon(for: item.id) }
            if item.icon != nil { Button("Volver a su icono") { model.config.update(item.id) { $0.icon = nil } } }
        }
        Menu("Colocación") { PlacementMenu(item: item) }
        Divider()
        if let entry {
            DockActions(entry: entry)
        } else {
            Button("Abrir") { model.services.apps.open(path: path) }
            Divider()
        }
        Button("Personalizar Isles…") { model.openSettings() }
    }
}
