import CoreGraphics
import Foundation
import Observation

/// Un elemento, una app abierta o una isla que se lleva a otro sitio de la barra. Mientras se mueve, los demás se apartan;
/// la configuración no cambia hasta soltar.
@Observable
final class BarDrag {
    enum Source: Hashable {
        case item(UUID), island(UUID)
        /// Una app abierta sin fijar. No está en la configuración: si sale de su grupo, se fija.
        case app(pid_t)
    }

    /// Las posiciones cuentan con lo arrastrado todavía en su sitio.
    enum Target: Equatable {
        /// Dentro de una isla, delante del elemento que ocupa esa posición.
        case inside(UUID, Int)
        /// Entre islas, delante de la que ocupa esa posición: lo que se suelte tendrá la suya.
        case gap(Int)
        /// Entre las apps abiertas sin fijar, delante de la que ocupa esa posición.
        case openApps(Int)
        /// Lejos de la barra: al soltarlo se quita.
        case out
    }

    struct OpenApp {
        let id: pid_t
        let path: String?
        let frame: CGRect
    }

    /// Cómo estaba la barra al empezar. Se decide siempre sobre esta foto y no sobre lo que se ve: si
    /// contara lo que se va apartando, dos sitios podrían alternarse sin mover el ratón.
    struct Layout {
        let islands: [IslandConfig]
        let islandFrames: [UUID: CGRect]
        let itemFrames: [UUID: CGRect]
        /// Las que se ven en el grupo de apps abiertas, en orden.
        let openApps: [OpenApp]
        /// Cuánto del borde de cada isla cuenta como «entre islas».
        let edge: CGFloat
    }

    /// Lo que tarda lo soltado en llegar a su hueco.
    static let settling = 0.3
    /// Lo que tarda en esfumarse lo que se quita.
    static let vanishing = 0.55

    private(set) var source: Source?
    /// Lo que se lleva, si es un elemento. Aparte de la configuración, porque puede haber salido ya de ella.
    private(set) var item: ItemConfig?
    private(set) var display: CGDirectDisplayID?
    /// `nil` si se quedaría donde estaba.
    private(set) var target: Target?
    /// Ya se ha soltado y va camino de su hueco.
    private(set) var isSettling = false
    /// Se ha soltado fuera y se está esfumando.
    private(set) var isVanishing = false
    /// El centro de lo que se arrastra. Aparte de lo demás: cambia con cada movimiento.
    private(set) var center = CGPoint.zero

    @ObservationIgnored private var layout: Layout?
    @ObservationIgnored private var frame = CGRect.zero
    @ObservationIgnored private var newIsland = UUID()
    /// La identidad que tendrá una app abierta si se fija.
    @ObservationIgnored private var newItem = UUID()
    /// Dónde está el hueco al que va lo soltado.
    private(set) var slot: Source?
    /// Hasta que se suelte el botón no empieza otro arrastre.
    @ObservationIgnored private var isIgnoring = false
    @ObservationIgnored private var ending: Task<Void, Never>?
    @ObservationIgnored private var release: Task<Void, Never>?

    var isMoving: Bool { source != nil && !isSettling && !isVanishing }

    /// Si es lo que se lleva, o el hueco que le han hecho.
    func isCarrying(_ other: Source, on screen: CGDirectDisplayID) -> Bool {
        guard display == screen, let source else { return false }
        if case .app = source, other == .item(newItem) { return true }
        return source == other
    }

    /// - Returns: si el gesto sigue sirviendo para algo.
    func begin(_ new: Source?, on screen: CGDirectDisplayID, layout: Layout) -> Bool {
        guard !isIgnoring else { return false }
        guard let new, let frame = Self.frame(of: new, in: layout) else {
            isIgnoring = true
            return false
        }
        clear()
        (self.layout, self.frame, newIsland, newItem) = (layout, frame, UUID(), UUID())
        center = CGPoint(x: frame.midX, y: frame.midY)
        (source, display) = (new, screen)
        if case .item(let id) = new { item = layout.islands.lazy.flatMap(\.items).first { $0.id == id } }
        return true
    }

    func move(to pointer: CGPoint, translation: CGSize) {
        guard isMoving, let source, let layout else { return }
        let moved = frame.offsetBy(dx: translation.width, dy: translation.height)
        center = CGPoint(x: moved.midX, y: moved.midY)
        let new = Self.target(of: source, carried: moved, pointer: pointer, in: layout)
        if target != new { target = new }
    }

    /// Al soltar. Guarda el orden nuevo, si lo hay.
    func drop(islands: (([IslandConfig]) -> [IslandConfig]) -> Void, openApps: ([pid_t]) -> Void) {
        isIgnoring = false
        guard isMoving else { return }
        var landing = source
        switch target {
        case nil: break
        case .out:
            islands(arranged)
            return vanish()
        case .openApps: openApps(arranged(layout?.openApps ?? [], id: \.id).map(\.id))
        case .inside, .gap:
            islands(arranged)
            if case .app = source { landing = .item(newItem) }
        }
        settle(in: landing)
    }

    /// Con Esc todo vuelve a como estaba, aunque se siga moviendo el ratón hasta soltar.
    func cancel() {
        guard isMoving else { return }
        isIgnoring = true
        settle(in: source)
    }

    /// Por si el gesto muere sin avisar.
    func pointerIs(pressed: Bool) {
        guard !pressed, isMoving || isIgnoring else {
            release?.cancel()
            release = nil
            return
        }
        guard release == nil else { return }
        release = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            release = nil
            isIgnoring = false
            if isMoving { settle(in: source) }
        }
    }

    private func settle(in landing: Source?) {
        slot = landing
        target = nil
        isSettling = true
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.settling + 0.05))
            guard !Task.isCancelled else { return }
            self?.clear()
        }
    }

    private func vanish() {
        target = nil
        isVanishing = true
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.vanishing))
            guard !Task.isCancelled else { return }
            self?.clear()
        }
    }

    private func clear() {
        ending?.cancel()
        ending = nil
        layout = nil
        (source, item, display, target, slot, isSettling, isVanishing) = (nil, nil, nil, nil, nil, false, false)
    }

    // MARK: El orden

    /// Las islas tal como quedarían al soltar ahora.
    func arranged(_ original: [IslandConfig]) -> [IslandConfig] {
        guard let source, let target else { return original }
        var islands = original
        switch (source, target) {
        case (.item(let id), .inside(let island, let index)):
            guard let from = Self.locate(id, in: islands), let to = islands.firstIndex(where: { $0.id == island }) else { return original }
            let item = islands[from.island].items.remove(at: from.item)
            let shifted = to == from.island && from.item < index ? index - 1 : index
            islands[to].items.insert(item, at: min(max(shifted, 0), islands[to].items.count))
        case (.item(let id), .gap(let index)):
            guard let from = Self.locate(id, in: islands) else { return original }
            // Si iba sola se mueve su isla, que así conserva la identidad y se anima.
            if islands[from.island].items.count == 1 {
                Self.moveIsland(from.island, to: index, in: &islands)
            } else {
                var island = IslandConfig([islands[from.island].items.remove(at: from.item)])
                island.id = newIsland
                islands.insert(island, at: min(max(index, 0), islands.count))
            }
        case (.island(let id), .gap(let index)):
            guard let from = islands.firstIndex(where: { $0.id == id }) else { return original }
            Self.moveIsland(from, to: index, in: &islands)
        case (.app(let id), .inside(let island, let index)):
            guard let item = pinned(id), let to = islands.firstIndex(where: { $0.id == island }) else { return original }
            islands[to].items.insert(item, at: min(max(index, 0), islands[to].items.count))
        case (.app(let id), .gap(let index)):
            guard let item = pinned(id) else { return original }
            var island = IslandConfig([item])
            island.id = newIsland
            islands.insert(island, at: min(max(index, 0), islands.count))
        case (.item(let id), .out):
            guard let from = Self.locate(id, in: islands) else { return original }
            islands[from.island].items.remove(at: from.item)
        case (.island, .inside), (_, .openApps), (_, .out):
            return original
        }
        return islands.filter { !$0.items.isEmpty }
    }

    /// Las apps abiertas tal como quedarían al soltar ahora.
    func arranged<App>(_ apps: [App], id: (App) -> pid_t) -> [App] {
        guard case .app(let carried) = source, case .openApps(let index) = target, let from = apps.firstIndex(where: { id($0) == carried }) else { return apps }
        var apps = apps
        let app = apps.remove(at: from)
        apps.insert(app, at: min(max(from < index ? index - 1 : index, 0), apps.count))
        return apps
    }

    private func pinned(_ id: pid_t) -> ItemConfig? {
        guard let path = layout?.openApps.first(where: { $0.id == id })?.path else { return nil }
        var item = ItemConfig(.app(path))
        item.id = newItem
        return item
    }

    private static func moveIsland(_ from: Int, to index: Int, in islands: inout [IslandConfig]) {
        let island = islands.remove(at: from)
        islands.insert(island, at: min(max(from < index ? index - 1 : index, 0), islands.count))
    }

    private static func locate(_ id: UUID, in islands: [IslandConfig]) -> (island: Int, item: Int)? {
        for (index, island) in islands.enumerated() {
            if let item = island.items.firstIndex(where: { $0.id == id }) { return (index, item) }
        }
        return nil
    }

    // MARK: Dónde cae

    /// Lo que hay bajo el puntero. Los bordes de una isla, y con `wholeIsland` toda ella, son la isla entera.
    static func source(at point: CGPoint, wholeIsland: Bool, in layout: Layout) -> Source? {
        guard let island = layout.islands.first(where: { layout.islandFrames[$0.id]?.contains(point) == true }) else { return nil }
        let item = island.items.first { item in
            guard let frame = layout.itemFrames[item.id] else { return false }
            return point.x >= frame.minX && point.x < frame.maxX
        }
        guard let item, !wholeIsland else { return .island(island.id) }
        if item.widget == .openApps, let app = layout.openApps.first(where: { point.x >= $0.frame.minX && point.x < $0.frame.maxX }) { return .app(app.id) }
        return .item(item.id)
    }

    private static func frame(of source: Source, in layout: Layout) -> CGRect? {
        switch source {
        case .item(let id): layout.itemFrames[id]
        case .island(let id): layout.islandFrames[id]
        case .app(let id): layout.openApps.first { $0.id == id }?.frame
        }
    }

    /// - Returns: `nil` si se quedaría donde está. Lejos de la barra, un elemento se quita; una isla entera
    ///   o una app abierta sin fijar vuelven a su sitio.
    static func target(of source: Source, carried: CGRect, pointer: CGPoint, in layout: Layout) -> Target? {
        let islands = layout.islands
        let frames = islands.compactMap { layout.islandFrames[$0.id] }
        guard frames.count == islands.count, let first = frames.first else { return nil }
        guard pointer.y > first.minY - 90, pointer.y < first.maxY + 90 else {
            // El último se queda: una barra vacía no tendría de dónde cogerla.
            guard case .item = source, islands.flatMap(\.items).count > 1 else { return nil }
            return .out
        }

        switch source {
        case .island(let id):
            guard let from = islands.firstIndex(where: { $0.id == id }) else { return nil }
            return passed(from, carried: carried, by: frames).map { .gap($0) }
        case .app(let id):
            guard let from = layout.openApps.firstIndex(where: { $0.id == id }) else { return nil }
            if let first = layout.openApps.first?.frame, let last = layout.openApps.last?.frame, pointer.x >= first.minX, pointer.x <= last.maxX {
                return passed(from, carried: carried, by: layout.openApps.map(\.frame)).map { .openApps($0) }
            }
            // Fuera del grupo se fija, y para eso hace falta saber dónde está la app.
            guard layout.openApps[from].path != nil else { return nil }
            if let over = island(under: pointer, frames, edge: layout.edge) {
                let places = islands[over].items.compactMap { layout.itemFrames[$0.id] }
                guard places.count == islands[over].items.count else { return nil }
                return .inside(islands[over].id, places.count { $0.midX < pointer.x })
            }
            return .gap(frames.count { $0.midX < pointer.x })
        case .item(let id):
            if let over = island(under: pointer, frames, edge: layout.edge) {
                let items = islands[over].items, places = items.compactMap { layout.itemFrames[$0.id] }
                guard places.count == items.count else { return nil }
                if let from = items.firstIndex(where: { $0.id == id }) {
                    return passed(from, carried: carried, by: places).map { .inside(islands[over].id, $0) }
                }
                return .inside(islands[over].id, places.count { $0.midX < pointer.x })
            }
            let index = frames.count { $0.midX < pointer.x }
            // Un elemento solo en su isla es, a estos efectos, la isla.
            if let from = islands.firstIndex(where: { $0.items.count == 1 && $0.items[0].id == id }), index == from || index == from + 1 { return nil }
            return .gap(index)
        }
    }

    private static func island(under pointer: CGPoint, _ frames: [CGRect], edge: CGFloat) -> Int? {
        frames.firstIndex { frame in
            let border = min(edge, frame.width / 4)
            return pointer.x >= frame.minX + border && pointer.x <= frame.maxX - border
        }
    }

    /// Entre hermanos cuenta el canto de lo arrastrado y no el puntero: así, algo ancho aparta a lo
    /// estrecho en cuanto lo tapa a medias, se coja por donde se coja.
    private static func passed(_ from: Int, carried: CGRect, by frames: [CGRect]) -> Int? {
        let after = frames[(from + 1)...].count { carried.maxX > $0.midX }
        if after > 0 { return from + 1 + after }
        let before = frames[..<from].count { carried.minX < $0.midX }
        return before > 0 ? from - before : nil
    }
}
