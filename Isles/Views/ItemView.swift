import SwiftUI

/// Un elemento de la barra: su cara, y lo que pasa al pulsarlo, arrastrarlo o soltarle algo.
struct ItemView: View {
    let item: ItemConfig
    let island: UUID
    let display: CGDirectDisplayID
    let frames: HitFrames

    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config

    var body: some View {
        Group {
            if item.widget == .openApps {
                OpenAppsFace(place: (display, frames))
            } else {
                ItemFace(item: item)
                    .contentShape(.rect)
                    .modifier(Magnify(isIcon: item.isIcon))
                    .onTapGesture { model.press(item, on: display) }
                    .modifier(ItemDrop(item: item, display: display, app: runningApp))
                    .modifier(Hoverable(source: .item(item.id), display: display, app: runningApp))
                    // Con el nombre puesto encima, el globo de macOS sobra.
                    .help(item.isIcon && config.showsNames ? "" : title)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.press(item, on: display) }
            }
        }
        .contextMenu { ItemMenu(item: item) }
        .opacity(model.drag.isCarrying(.item(item.id), on: display) ? 0 : 1)
        // Se suma a los de las apps abiertas, que van dentro.
        .transformAnchorPreference(key: ItemBounds.self, value: .bounds) { $0[.item(item.id)] = $1 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.items[ItemPlace(island: island, item: item.id)] = $0 }
        .onDisappear { frames.items[ItemPlace(island: island, item: item.id)] = nil }
    }

    private var title: String { item.title }

    private var runningApp: RunningApps.Entry? {
        guard case .app(let path) = item.content else { return nil }
        return model.services.apps.entry(at: path)
    }
}

/// Lo que pasa al arrastrar archivos hasta un elemento.
private struct ItemDrop: ViewModifier {
    let item: ItemConfig
    let display: CGDirectDisplayID
    let app: RunningApps.Entry?
    @Environment(BarModel.self) private var model
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        if case .app(let path) = item.content {
            content.modifier(AppDrop(path: path, running: app, spot: .init(source: .item(item.id), display: display), pinsApps: true) { model.receive($0, on: item) })
        } else {
            content
                .overlay {
                    if isTargeted { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2) }
                }
                .onDrop(of: [.fileURL], isTargeted: $isTargeted) { $0.loadFiles { model.receive($0, on: item) } }
        }
    }
}

/// Lo que se ve de un elemento, sin nada que pulsar.
struct ItemFace: View {
    let item: ItemConfig
    @Environment(BarModel.self) private var model

    var body: some View {
        switch item.content {
        case .widget(.openApps): OpenAppsFace()
        case .widget(let kind):
            WidgetFace(kind: kind, item: item).foregroundStyle(Color(hex: item.color).map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
        case .app(let path): PinnedAppFace(path: path, custom: item.icon, apps: model.services.apps)
        case .folder(let path): FolderFace(path: path, options: item.folderOptions)
        }
    }
}

extension ItemConfig {
    /// Si crece bajo el puntero como en el Dock.
    var isIcon: Bool {
        switch content {
        case .app, .folder, .widget(.launchpad), .widget(.trash), .widget(.settings): true
        default: false
        }
    }

    var title: String {
        switch content {
        case .widget(let kind): kind.title
        case .app(let path), .folder(let path): FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
        }
    }
}

/// Los iconos crecen bajo el puntero.
struct Magnify: ViewModifier {
    let isIcon: Bool

    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let isBig = isIcon && isHovered && config.magnify && !reduceMotion && model.drag.source == nil
        content
            .scaleEffect(isBig ? config.magnification : 1, anchor: config.edge == .bottom ? .bottom : .top)
            .onHover { isHovered = $0 }
            .animation(.spring(duration: 0.25, bounce: 0.35), value: isBig)
    }
}

/// El menú del botón derecho: lo propio del elemento y cómo personalizarlo sin abrir Ajustes.
struct ItemMenu: View {
    let item: ItemConfig
    @Environment(BarModel.self) private var model

    var body: some View {
        if case .app(let path) = item.content { PinnedAppMenu(item: item, path: path) } else { general }
    }

    @ViewBuilder private var general: some View {
        if case .folder(let path) = item.content {
            Button("Abrir en el Finder") { NSWorkspace.shared.open(URL(filePath: path)) }
            FolderPickers(options: Binding { item.folderOptions } set: { value in model.config.update(item.id) { $0.folderOptions = value } })
                .pickerStyle(.menu)
            Divider()
        }
        if item.widget == .calendar || item.widget == .clock {
            Button("Abrir Calendario") { model.openCalendar() }
            Divider()
        }
        if item.widget?.hasCompact == true {
            Toggle("Compacto", isOn: Binding { item.compact } set: { value in model.config.update(item.id) { $0.compact = value } })
        }
        if item.widget == .trash {
            Button("Abrir") { model.press(item, on: CGMainDisplayID()) }
            if let empty = model.services.dockMenus.menu(of: DockMenus.trash)?.last {
                Button("Vaciar papelera…") { model.services.dockMenus.press(empty, of: DockMenus.trash) }.disabled(!empty.isEnabled)
            }
            Divider()
        }
        PlacementMenu(item: item)
        Button("Quitar de la barra") { model.config.remove(item.id) }
        Divider()
        Button("Personalizar Isles…") { model.openSettings() }
    }
}

/// El tamaño y el sitio de un elemento en la barra.
struct PlacementMenu: View {
    let item: ItemConfig
    @Environment(BarModel.self) private var model

    var body: some View {
        Menu("Tamaño") {
            if item.minimumWidth != nil {
                Button("Más ancho") { model.config.widen(item.id, by: 30) }
                Button("Más estrecho") { model.config.widen(item.id, by: -30) }
                Button("Ancho automático") { model.config.widen(item.id, by: nil) }.disabled(item.width == nil)
                Divider()
            }
            if let island = model.config.island(of: item.id) {
                Button("Agrandar esta isla") { model.config.resize(island, by: 0.1) }
                Button("Reducir esta isla") { model.config.resize(island, by: -0.1) }
                Button("Igualar con las demás") { model.config.resize(island, by: nil) }
            }
        }
        Button("Mover a la izquierda") { model.config.move(item.id, by: -1) }
        Button("Mover a la derecha") { model.config.move(item.id, by: 1) }
        Button("Separar en su propia isla") { model.config.detach(item.id) }
        Menu("Añadir a la derecha") {
            Button("Descargas") { model.config.add(DockImport.folder(at: URL.downloadsDirectory.path), after: item.id) }
            Button("Otra carpeta…") { model.chooseFolders(after: item.id) }
        }
    }
}
