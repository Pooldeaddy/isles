import SwiftUI
import UniformTypeIdentifiers

/// Qué lleva la barra: las islas a la izquierda y, a la derecha, lo que se puede añadir.
struct WidgetsPage: View {
    @Environment(ConfigStore.self) private var config
    @State private var selection: UUID?
    @State private var isChoosing = false
    @State private var choosesFolder = false

    var body: some View {
        HSplitView {
            islands.frame(minWidth: 270, idealWidth: 310)
            VStack(spacing: 0) {
                if let selection, let item = config.item(selection) {
                    ItemInspector(item: item)
                    Divider()
                }
                gallery
            }
            .frame(minWidth: 280, maxHeight: .infinity)
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: choosesFolder ? [.folder] : [.application], allowsMultipleSelection: true) { result in
            for url in (try? result.get()) ?? [] { add(choosesFolder ? DockImport.folder(at: url.path) : ItemConfig(.app(url.path))) }
        }
        .fileDialogDefaultDirectory(choosesFolder ? .homeDirectory : .applicationDirectory)
    }

    private var islands: some View {
        List(selection: $selection) {
            ForEach(Array(config.bar.islands.enumerated()), id: \.element.id) { index, island in
                Section {
                    ForEach(island.items) { item in
                        Label { Text(item.title) } icon: { ItemIcon(content: item.content) }
                            .tag(item.id)
                            .contextMenu {
                                Button("Separar en su propia isla") { config.detach(item.id) }.disabled(island.items.count < 2)
                                Button("Quitar") { config.remove(item.id) }
                            }
                    }
                    .onMove { from, to in
                        config.bar.islands[index].items.move(fromOffsets: from, toOffset: to)
                    }
                } header: {
                    HStack {
                        Text("Isla \(index + 1)")
                        Spacer()
                        Menu("Opciones de la isla", systemImage: "ellipsis.circle") {
                            Button("Mover a la izquierda") { config.moveIsland(island.id, by: -1) }.disabled(index == 0)
                            Button("Mover a la derecha") { config.moveIsland(island.id, by: 1) }.disabled(index == config.bar.islands.count - 1)
                            Divider()
                            Button("Agrandar") { config.resize(island.id, by: 0.1) }
                            Button("Reducir") { config.resize(island.id, by: -0.1) }
                            Button("Igualar con las demás") { config.resize(island.id, by: nil) }.disabled(island.scale == nil)
                            Divider()
                            Button("Unir con la siguiente") { config.mergeWithNext(island.id) }.disabled(index == config.bar.islands.count - 1)
                        }
                        .labelStyle(.iconOnly)
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }
        }
        .onDeleteCommand { if let selection { config.remove(selection) } }
    }

    private var gallery: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(selection == nil ? "Pulsa para añadir en una isla nueva." : "Pulsa para añadir en la isla del elemento elegido.")
                    .font(.callout).foregroundStyle(.secondary)
                Label("En la barra, arrastra un icono para moverlo. Para mover la isla entera, cógela por el borde o arrastra con ⌥.", systemImage: "hand.draw")
                    .font(.callout).foregroundStyle(.secondary)
                Label("Tira de los lados de una isla para cambiar su ancho, y del borde de arriba para el tamaño de la barra. Con ⌥, solo el de esa isla. Doble clic lo deja como estaba.", systemImage: "arrow.left.and.right")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(WidgetKind.Category.allCases, id: \.self) { category in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(category.rawValue).font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8, alignment: .top)], spacing: 8) {
                            ForEach(WidgetKind.allCases.filter { $0.category == category }) { kind in
                                tile(kind.title, kind.summary, kind.symbol) { add(ItemConfig(.widget(kind))) }
                            }
                            if category == .apps {
                                tile("App…", "Fija cualquier app", "plus.app") { choosesFolder = false; isChoosing = true }
                                tile("Descargas", "Despliega lo último que ha llegado", "arrow.down.circle") { add(DockImport.folder(at: URL.downloadsDirectory.path)) }
                                tile("Carpeta…", "Despliega su contenido en abanico, cuadrícula o lista", "folder.badge.plus") { choosesFolder = true; isChoosing = true }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func add(_ item: ItemConfig) {
        let island = config.bar.islands.first { $0.items.contains { $0.id == selection } }
        config.add(item, to: island?.id)
    }

    private func tile(_ title: String, _ summary: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title3).frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.medium)
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct ItemIcon: View {
    let content: ItemConfig.Content
    var body: some View {
        switch content {
        case .widget(let kind): Image(systemName: kind.symbol)
        case .app(let path), .folder(let path): Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 18, height: 18)
        }
    }
}

/// Las opciones de un solo elemento.
private struct ItemInspector: View {
    let item: ItemConfig
    @Environment(ConfigStore.self) private var config

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ItemIcon(content: item.content)
                Text(item.title).font(.headline)
                Spacer()
                Button("Separar") { config.detach(item.id) }
                Button("Quitar", role: .destructive) { config.remove(item.id) }
            }
            if let kind = item.widget {
                if kind.hasCompact { Toggle("Compacto", isOn: binding(\.compact)) }
                if let least = kind.minimumWidth, !(config.item(item.id) ?? item).compact {
                    Toggle("Ancho propio", isOn: Binding { (config.item(item.id) ?? item).width != nil } set: { on in config.update(item.id) { $0.width = on ? 160 : nil } })
                    if (config.item(item.id) ?? item).width != nil {
                        Amount("Ancho", Binding { (config.item(item.id) ?? item).width ?? 160 } set: { value in config.update(item.id) { $0.width = value } }, least...ItemConfig.widest, step: 4) { "\(Int($0)) pt" }
                    }
                }
                if kind == .clock { Toggle("Mostrar los segundos", isOn: binding(\.showsSeconds)) }
                OptionalColor("Color propio", hex: binding(\.color), initial: "34C759")
            }
            if case .folder = item.content { FolderPickers(options: binding(\.folderOptions)) }
        }
        .padding(16)
    }

    private func binding<Value>(_ path: WritableKeyPath<ItemConfig, Value>) -> Binding<Value> {
        Binding { (config.item(item.id) ?? item)[keyPath: path] } set: { value in config.update(item.id) { $0[keyPath: path] = value } }
    }
}
