import CoreGraphics
import Foundation
import Observation

/// El borde de una isla del que se tira para cambiar su tamaño. Mientras se tira solo cambia lo que se ve;
/// la configuración, al soltar.
@Observable
final class BarResize {
    enum Edge: Hashable {
        case leading, trailing
        /// El que da al centro de la pantalla.
        case outer
    }

    /// Cómo estaba todo al empezar, en puntos.
    struct Start {
        /// La altura que se ve, que puede ser menor que la elegida si no cabía.
        let height: CGFloat
        let islandWidth: CGFloat
        let itemWidths: [UUID: CGFloat]
        /// Lo que ocupa la fila entera y lo que hay para ella.
        let row: CGFloat, available: CGFloat
        /// Solo esta isla, en vez de toda la barra.
        let isAlone: Bool
    }

    static let heights: ClosedRange<Double> = 32...96
    static let scales: ClosedRange<Double> = 0.6...1.6

    private(set) var island: UUID?
    private(set) var display: CGDirectDisplayID?
    private(set) var edge: Edge?
    /// La barra tal como quedaría al soltar.
    private(set) var preview: BarConfig?
    /// Se ha topado con el borde de la pantalla.
    private(set) var isFull = false

    @ObservationIgnored private var start: Start?
    @ObservationIgnored private var original: BarConfig?
    /// Tras Esc, hasta que se suelte el botón.
    @ObservationIgnored private var isIgnoring = false
    @ObservationIgnored private var release: Task<Void, Never>?

    var isActive: Bool { preview != nil }

    func isResizing(on screen: CGDirectDisplayID) -> Bool { isActive && display == screen }

    func begin(_ edge: Edge, of island: UUID, on display: CGDirectDisplayID, config: BarConfig, start: Start) -> Bool {
        guard !isIgnoring else { return false }
        (self.edge, self.island, self.display, self.start, original, preview, isFull) = (edge, island, display, start, config, config, false)
        return true
    }

    func move(by translation: CGSize) {
        guard let start, let original, let edge, let index = original.islands.firstIndex(where: { $0.id == island }) else { return }
        var config = original
        let spare = max(0, start.available - start.row)
        switch edge {
        case .leading, .trailing:
            // En una barra centrada cada borde se mueve la mitad de lo que crece la isla.
            let wanted = translation.width * (edge == .trailing ? 1 : -1) * (original.alignment == .center ? 2 : 1)
            isFull = wanted > spare
            config.islands[index] = Self.stretched(original.islands[index], by: min(wanted, spare), start)
        case .outer:
            let wanted = translation.height * (original.edge == .bottom ? -1 : 1)
            if start.isAlone {
                let old = original.islands[index].size
                let limit = old * (1 + spare / max(start.islandWidth, 1))
                var new = old + wanted / start.height
                isFull = new > limit
                new = min(max(min(new, limit), Self.scales.lowerBound), Self.scales.upperBound)
                config.islands[index].scale = abs(new - 1) < 0.04 ? nil : (new * 50).rounded() / 50
            } else {
                let limit = (start.height * start.available / max(start.row, 1)).rounded(.down)
                isFull = start.height + wanted > limit
                let new = min(max(start.height + wanted, min(Self.heights.lowerBound, start.height)), limit, Self.heights.upperBound).rounded()
                // Si no cabía y no se cambia nada, la elegida se conserva.
                config.height = new == start.height ? original.height : new
            }
        }
        if preview != config { preview = config }
    }

    /// Reparte el cambio entre los widgets de la isla que admiten ancho. El que se queda sin sitio para el
    /// texto pasa a compacto, y al revés.
    private static func stretched(_ island: IslandConfig, by delta: CGFloat, _ start: Start) -> IslandConfig {
        var island = island
        let stretching = island.items.indices.filter { island.items[$0].minimumWidth != nil && start.itemWidths[island.items[$0].id] != nil }
        guard !stretching.isEmpty, abs(delta) >= 1 else { return island }
        let unit = start.height * island.size / Metrics.reference
        for i in stretching {
            guard let least = island.items[i].minimumWidth, let old = start.itemWidths[island.items[i].id] else { continue }
            let new = (old / unit + delta / unit / CGFloat(stretching.count)).rounded()
            island.items[i].compact = new < least
            island.items[i].width = new < least ? nil : min(new, ItemConfig.widest)
        }
        return island
    }

    /// Al soltar.
    func finish(_ save: (BarConfig) -> Void) {
        isIgnoring = false
        if let preview, preview != original { save(preview) }
        clear()
    }

    /// Con Esc vuelve a como estaba.
    func cancel() {
        guard isActive else { return }
        isIgnoring = true
        clear()
    }

    /// Por si el gesto muere sin avisar.
    func pointerIs(pressed: Bool) {
        guard !pressed, isActive || isIgnoring else {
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
            clear()
        }
    }

    private func clear() { (island, display, edge, start, original, preview, isFull) = (nil, nil, nil, nil, nil, nil, false) }
}
