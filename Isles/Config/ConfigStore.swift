import Foundation
import Observation

struct Profile: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var bar = BarConfig()
}

/// Los perfiles y qué módulos están encendidos. Se guarda solo, en un JSON que se puede copiar a otro Mac.
@Observable
final class ConfigStore {
    private struct File: Codable {
        var profiles: [Profile]
        var activeID: UUID
        var barEnabled: Bool
        var notchEnabled: Bool
        /// Opcional: los archivos de antes no lo llevan y tienen que seguir abriéndose.
        var replacesDock: Bool?
        /// Si ya se le han puesto las ventanas minimizadas: una sola vez, para que quien las quite no las vea volver.
        var hasMinimized: Bool?
    }

    var profiles: [Profile] { didSet { save() } }
    var activeID: UUID { didSet { save() } }
    var barEnabled: Bool { didSet { save() } }
    var notchEnabled: Bool { didSet { save() } }
    /// Esconder el Dock de macOS mientras la barra está puesta. Apagado salvo que se pida.
    var replacesDock = false { didSet { save() } }

    /// La barra del perfil activo.
    var bar: BarConfig {
        get { profiles.first { $0.id == activeID }?.bar ?? profiles[0].bar }
        set {
            let index = profiles.firstIndex { $0.id == activeID } ?? 0
            if profiles[index].bar != newValue { profiles[index].bar = newValue }
        }
    }

    @ObservationIgnored let url: URL
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    init(folder: URL = .isles) {
        url = folder.appending(path: "config.json")
        if let data = try? Data(contentsOf: url) {
            if let file = try? JSONDecoder().decode(File.self, from: data), !file.profiles.isEmpty {
                (profiles, activeID, barEnabled, notchEnabled) = (file.profiles, file.activeID, file.barEnabled, file.notchEnabled)
                replacesDock = file.replacesDock ?? false
                if file.hasMinimized != true {
                    for index in profiles.indices { profiles[index].bar.addMinimized() }
                    save()
                }
                return
            }
            // No se entiende: se aparta en vez de pisarlo.
            let aside = folder.appending(path: "config.ilegible.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
        }
        let first = Profile(name: "Principal")
        (profiles, activeID, barEnabled, notchEnabled) = ([first], first.id, true, true)
        save()
    }

    private func save() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    func saveNow() {
        pendingSave?.cancel()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(File(profiles: profiles, activeID: activeID, barEnabled: barEnabled, notchEnabled: notchEnabled, replacesDock: replacesDock, hasMinimized: true)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    // MARK: Perfiles

    func duplicateActive() {
        var copy = Profile(name: "Perfil \(profiles.count + 1)", bar: bar)
        // Identidades nuevas: cada elemento es de un solo perfil.
        copy.bar.islands = bar.islands.map { island in
            var fresh = island
            fresh.items = island.items.map { var item = $0; item.id = UUID(); return item }
            fresh.id = UUID()
            return fresh
        }
        profiles.append(copy)
        activeID = copy.id
    }

    func removeActive() {
        guard profiles.count > 1 else { return }
        let gone = activeID
        activeID = profiles.first { $0.id != gone }!.id
        profiles.removeAll { $0.id == gone }
    }

    // MARK: Elementos

    private func locate(_ id: UUID) -> (island: Int, item: Int)? {
        for (i, island) in bar.islands.enumerated() {
            if let j = island.items.firstIndex(where: { $0.id == id }) { return (i, j) }
        }
        return nil
    }

    func item(_ id: UUID) -> ItemConfig? { locate(id).map { bar.islands[$0.island].items[$0.item] } }

    func update(_ id: UUID, _ change: (inout ItemConfig) -> Void) {
        guard let at = locate(id) else { return }
        change(&bar.islands[at.island].items[at.item])
    }

    func remove(_ id: UUID) {
        guard let at = locate(id) else { return }
        var islands = bar.islands
        islands[at.island].items.remove(at: at.item)
        bar.islands = islands.filter { !$0.items.isEmpty }
    }

    /// Un paso a un lado. En el extremo de su isla pasa a la de al lado.
    func move(_ id: UUID, by step: Int) {
        guard let at = locate(id) else { return }
        var islands = bar.islands
        let item = islands[at.island].items.remove(at: at.item)
        let target = at.item + step
        if islands[at.island].items.indices.contains(target) || target == islands[at.island].items.count {
            islands[at.island].items.insert(item, at: target)
        } else if islands.indices.contains(at.island + step) {
            let next = at.island + step
            islands[next].items.insert(item, at: step > 0 ? 0 : islands[next].items.count)
        } else {
            return
        }
        bar.islands = islands.filter { !$0.items.isEmpty }
    }

    /// Saca el elemento a una isla propia, a la derecha de la suya.
    func detach(_ id: UUID) {
        guard let at = locate(id), bar.islands[at.island].items.count > 1 else { return }
        var islands = bar.islands
        let item = islands[at.island].items.remove(at: at.item)
        islands.insert(IslandConfig([item]), at: at.item == 0 ? at.island : at.island + 1)
        bar.islands = islands
    }

    func mergeWithNext(_ island: UUID) {
        guard let i = bar.islands.firstIndex(where: { $0.id == island }), i + 1 < bar.islands.count else { return }
        var islands = bar.islands
        islands[i].items += islands.remove(at: i + 1).items
        bar.islands = islands
    }

    func moveIsland(_ island: UUID, by step: Int) {
        guard let i = bar.islands.firstIndex(where: { $0.id == island }), bar.islands.indices.contains(i + step) else { return }
        bar.islands.swapAt(i, i + step)
    }

    /// Más ancho o más estrecho. `nil` lo deja en el que pida.
    func widen(_ id: UUID, by step: Double?) {
        update(id) { item in
            guard let least = item.minimumWidth else { return }
            guard let step else { return item.width = nil }
            let new = (item.width ?? (item.compact ? least - step : 160)) + step
            item.compact = new < least
            item.width = new < least ? nil : min(new, ItemConfig.widest)
        }
    }

    /// Cambia el tamaño de una isla sin tocar las demás. `nil` la iguala a la barra.
    func resize(_ island: UUID, by step: Double?) {
        guard let i = bar.islands.firstIndex(where: { $0.id == island }) else { return }
        let new = step.map { min(max(bar.islands[i].size + $0, BarResize.scales.lowerBound), BarResize.scales.upperBound) } ?? 1
        bar.islands[i].scale = abs(new - 1) < 0.01 ? nil : new
    }

    func island(of item: UUID) -> UUID? { locate(item).map { bar.islands[$0.island].id } }

    func add(_ content: ItemConfig.Content, to island: UUID? = nil, before other: UUID? = nil) {
        add(ItemConfig(content), to: island, before: other)
    }

    func add(_ item: ItemConfig, after other: UUID) {
        guard let at = locate(other) else { return add(item) }
        bar.islands[at.island].items.insert(item, at: at.item + 1)
    }

    func add(_ item: ItemConfig, to island: UUID? = nil, before other: UUID? = nil) {
        if let other, let at = locate(other) {
            bar.islands[at.island].items.insert(item, at: at.item)
        } else if let i = bar.islands.firstIndex(where: { $0.id == island }) {
            bar.islands[i].items.append(item)
        } else {
            bar.islands.append(IslandConfig([item]))
        }
    }
}
