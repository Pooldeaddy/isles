import CoreGraphics
import Foundation

/// Todo lo que se puede personalizar de la barra. Cada perfil guarda uno.
struct BarConfig: Codable, Equatable {
    enum Edge: String, Codable, CaseIterable { case bottom, top }
    enum Alignment: String, Codable, CaseIterable { case leading, center, trailing }
    enum Material: String, Codable, CaseIterable { case regular, clear, solid }
    enum Theme: String, Codable, CaseIterable { case system, light, dark }
    enum Panels: String, Codable, CaseIterable { case grow, float }
    enum Motion: String, Codable, CaseIterable { case calm, normal, bouncy }
    enum Screens: String, Codable, CaseIterable { case all, main }
    /// Qué hace un clic en la app que ya está delante.
    enum ActiveClick: String, Codable, CaseIterable { case nothing, cycle, hide }
    enum FontStyle: String, Codable, CaseIterable { case rounded, standard, serif, monospaced }

    var islands: [IslandConfig] = IslandConfig.starter

    // Forma
    var height = 54.0
    var gap = 8.0
    var margin = 10.0
    var roundness = 1.0
    var edge = Edge.bottom
    var alignment = Alignment.center

    // Aspecto
    var material = Material.regular
    var theme = Theme.system
    var tint: String?
    var tintStrength = 0.35
    var accent: String?
    /// El de los globos de avisos. `nil`, rojo.
    var badgeColor: String?
    var font = FontStyle.rounded

    // Comportamiento
    var panels = Panels.grow
    var motion = Motion.normal
    var magnify = true
    var magnification = 1.18
    var showsRunning = true
    /// Los iconos saltan mientras su app se abre.
    var bouncesOnLaunch = true
    /// Los globos rojos de avisos. Los sabe el Dock, y leerlos necesita Accesibilidad.
    var showsBadges = true
    var activeClick = ActiveClick.nothing
    /// Las notificaciones de macOS, en una isla sobre la barra.
    var showsNotices = true
    /// El nombre del icono que hay bajo el puntero.
    var showsNames = true
    /// Las ventanas de la app que hay bajo el puntero. Pide Grabación de pantalla, así que nace apagado.
    var previewsWindows = false
    var autoHide = false
    var screens = Screens.all
    var avoidsOtherDocks = true

    /// Las barras de antes nacían sin las ventanas minimizadas. Van donde en el Dock: tras las apps.
    mutating func addMinimized() {
        guard !islands.contains(where: { $0.items.contains { $0.widget == .minimized } }) else { return }
        func isApp(_ item: ItemConfig) -> Bool { if case .app = item.content { true } else { false } }
        for test in [{ $0.widget == .openApps }, isApp] as [(ItemConfig) -> Bool] {
            guard let island = islands.lastIndex(where: { $0.items.contains(where: test) }), let item = islands[island].items.lastIndex(where: test) else { continue }
            return islands[island].items.insert(ItemConfig(.widget(.minimized)), at: item + 1)
        }
    }

    /// La altura de la isla más alta.
    var tallest: Double { height * max(1, islands.map(\.size).max() ?? 1) }

    init() {}

    // Lo que falte en el archivo, por ser de una versión anterior, toma su valor de fábrica.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decodeIfPresent(T.self, forKey: key) { value = v } }
        read(.islands, &islands)
        read(.height, &height); read(.gap, &gap); read(.margin, &margin); read(.roundness, &roundness)
        read(.edge, &edge); read(.alignment, &alignment)
        read(.material, &material); read(.theme, &theme); read(.font, &font); read(.tintStrength, &tintStrength)
        tint = try? c.decodeIfPresent(String.self, forKey: .tint)
        accent = try? c.decodeIfPresent(String.self, forKey: .accent)
        badgeColor = try? c.decodeIfPresent(String.self, forKey: .badgeColor)
        read(.panels, &panels); read(.motion, &motion); read(.magnify, &magnify); read(.magnification, &magnification)
        read(.showsRunning, &showsRunning); read(.autoHide, &autoHide); read(.screens, &screens)
        read(.avoidsOtherDocks, &avoidsOtherDocks); read(.showsNames, &showsNames); read(.previewsWindows, &previewsWindows)
        read(.showsBadges, &showsBadges); read(.activeClick, &activeClick); read(.showsNotices, &showsNotices)
        read(.bouncesOnLaunch, &bouncesOnLaunch)
    }
}

/// Una pieza de cristal con uno o varios elementos.
struct IslandConfig: Codable, Equatable, Identifiable {
    var id = UUID()
    var items: [ItemConfig]
    /// Más grande o más pequeña que las demás. `nil`, como la barra.
    var scale: Double?

    var size: Double { scale ?? 1 }

    init(_ items: [ItemConfig]) { self.items = items }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        // Un widget que esta versión no conoce se salta; los demás se quedan.
        items = try c.decode([Lossy<ItemConfig>].self, forKey: .items).compactMap(\.value)
        scale = try? c.decodeIfPresent(Double.self, forKey: .scale)
    }

    static var starter: [IslandConfig] {
        [
            IslandConfig([ItemConfig(.widget(.cpu)), ItemConfig(.widget(.memory))]),
            IslandConfig([ItemConfig(.widget(.timer), compact: true), ItemConfig(.widget(.clipboard), compact: true), ItemConfig(.widget(.shelf), compact: true)]),
            IslandConfig([ItemConfig(.widget(.calendar))]),
            IslandConfig([ItemConfig(.widget(.music))]),
            IslandConfig([ItemConfig(.widget(.launchpad))] + DockImport.pinnedApps().map { ItemConfig(.app($0)) }
                + [ItemConfig(.widget(.openApps)), ItemConfig(.widget(.minimized))] + DockImport.folders() + [ItemConfig(.widget(.trash))]),
            IslandConfig([ItemConfig(.widget(.clock))]),
        ]
    }
}

struct ItemConfig: Codable, Equatable, Identifiable {
    enum Content: Codable, Hashable {
        case widget(WidgetKind)
        case app(String)
        case folder(String)

        /// Una app, siempre por su sitio de verdad: la Safari de Aplicaciones es un enlace, que sale con la flecha de
        /// alias y no coincide con la app abierta.
        var resolved: Content {
            if case .app(let path) = self { .app(path.realPath) } else { self }
        }
    }

    var id = UUID()
    var content: Content
    var compact = false
    var color: String?
    var showsSeconds = false
    /// El ancho elegido, medido con la barra a 54 puntos para que crezca con ella. `nil`, el que pida.
    var width: Double?
    /// Solo en las apps: el icono puesto a mano.
    var icon: String?
    /// Solo en las carpetas, y solo si se ha cambiado algo.
    var folder: FolderOptions?

    var folderOptions: FolderOptions {
        get { folder ?? FolderOptions() }
        set { folder = newValue }
    }

    init(_ content: Content, compact: Bool = false) {
        self.content = content.resolved
        self.compact = compact
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        content = try c.decode(Content.self, forKey: .content).resolved
        compact = (try? c.decode(Bool.self, forKey: .compact)) ?? false
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        showsSeconds = (try? c.decode(Bool.self, forKey: .showsSeconds)) ?? false
        folder = try? c.decodeIfPresent(FolderOptions.self, forKey: .folder)
        width = try? c.decodeIfPresent(Double.self, forKey: .width)
        icon = try? c.decodeIfPresent(String.self, forKey: .icon)
    }

    static let widest = 520.0
    /// Lo mínimo para que se lea; con menos pasa a compacto. `nil` si el ancho no se puede cambiar.
    var minimumWidth: Double? { widget?.minimumWidth }

    var widget: WidgetKind? { if case .widget(let kind) = content { kind } else { nil } }
}

/// Cómo se ve y se despliega una carpeta, con las mismas opciones que en el Dock.
struct FolderOptions: Codable, Equatable {
    enum Style: String, Codable, CaseIterable { case automatic, fan, grid, list }
    enum Order: String, Codable, CaseIterable { case name, added, modified, created, kind }

    var style = Style.automatic
    var order = Order.added
    /// El icono es una pila con lo que contiene en vez de una carpeta.
    var showsContents = true

    init() {}

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = (try? c.decode(Style.self, forKey: .style)) ?? .automatic
        order = (try? c.decode(Order.self, forKey: .order)) ?? .added
        showsContents = (try? c.decode(Bool.self, forKey: .showsContents)) ?? true
    }
}

private struct Lossy<Value: Codable>: Codable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
    func encode(to encoder: any Encoder) throws { try value?.encode(to: encoder) }
}

nonisolated extension String {
    /// La ruta sin enlaces de por medio. Si no existe, la misma.
    var realPath: String {
        guard let real = realpath(self, nil) else { return self }
        defer { free(real) }
        return String(cString: real)
    }
}

/// Las apps y carpetas que ya tienes en el Dock, para no empezar de cero. Solo se leen.
enum DockImport {
    static func folders() -> [ItemConfig] {
        let tiles = UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-others") as? [[String: Any]] ?? []
        return tiles.compactMap { tile in
            guard tile["tile-type"] as? String == "directory-tile", let data = tile["tile-data"] as? [String: Any],
                  let path = path(in: data) else { return nil }
            var options = FolderOptions()
            options.style = switch data["showas"] as? Int { case 1: .fan; case 2: .grid; case 3: .list; default: .automatic }
            options.order = switch data["arrangement"] as? Int { case 1: .name; case 3: .modified; case 4: .created; case 5: .kind; default: .added }
            options.showsContents = data["displayas"] as? Int != 1
            var item = ItemConfig(.folder(path))
            item.folder = options
            return item
        }
    }

    /// Una carpeta para la barra. Si también está en el Dock, con el aspecto que tiene allí.
    static func folder(at path: String) -> ItemConfig {
        guard var known = folders().first(where: { $0.content == .folder(path) }) else { return ItemConfig(.folder(path)) }
        known.id = UUID()
        return known
    }

    private static func path(in data: [String: Any]) -> String? {
        // Una carpeta protegida existe aunque aún no se pueda leer: aquí solo se comprueba que esté.
        guard let file = data["file-data"] as? [String: Any], let string = file["_CFURLString"] as? String,
              let path = string.hasPrefix("file:") ? URL(string: string)?.path : string,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    static func pinnedApps() -> [String] {
        let tiles = UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        return tiles.compactMap { tile in
            (tile["tile-data"] as? [String: Any]).flatMap(path)
        }
    }
}
