import SwiftUI

/// Los bordes de una isla de los que se tira: los lados cambian su ancho y el de fuera el tamaño de la barra,
/// o solo el de esa isla con ⌥. Doble clic lo devuelve a su medida.
struct ResizeHandles: View {
    let island: IslandConfig
    let display: CGDirectDisplayID
    let frames: HitFrames
    /// El ancho de la pantalla.
    let space: CGFloat
    let isIslandHovered: Bool

    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @Environment(\.metrics) private var metrics
    @State private var hovered: BarResize.Edge?

    /// Lo que sobresale de la isla, y lo que entra en ella sin llegar a los iconos.
    static let outside: CGFloat = 5
    private static let inside: CGFloat = 4

    private var resize: BarResize { model.resize }
    private var active: BarResize.Edge? { resize.island == island.id && resize.display == display ? resize.edge : nil }

    var body: some View {
        ZStack {
            if island.items.contains(where: { $0.minimumWidth != nil }) {
                handle(.leading)
                handle(.trailing)
            }
            handle(.outer)
        }
        .overlay(alignment: config.edge == .bottom ? .top : .bottom) {
            if active != nil { tag.offset(y: config.edge == .bottom ? -38 : 38) }
        }
    }

    private func handle(_ edge: BarResize.Edge) -> some View {
        let isSide = edge != .outer
        let isBottom = config.edge == .bottom
        let depth = Self.outside + Self.inside
        let length = isSide ? metrics.height * 0.36 : min(metrics.height * 0.7, 44)
        let isLit = active == edge || (active == nil && hovered == edge)
        let alignment: SwiftUI.Alignment = switch edge {
        case .leading: .leading
        case .trailing: .trailing
        case .outer: isBottom ? .top : .bottom
        }
        let position: FrameResizePosition = switch edge {
        case .leading: .leading
        case .trailing: .trailing
        case .outer: isBottom ? .top : .bottom
        }
        return Capsule()
            .fill(.primary.opacity(isLit ? 0.85 : isIslandHovered && active == nil ? 0.28 : 0))
            .frame(width: isSide ? 4 : length, height: isSide ? length : 4)
            .animation(.smooth(duration: 0.15), value: isLit)
            .animation(.smooth(duration: 0.15), value: isIslandHovered)
            .frame(width: isSide ? depth : nil, height: isSide ? metrics.height * 0.7 : depth)
            .frame(maxWidth: isSide ? nil : .infinity)
            .contentShape(.rect)
            .onHover { inside in
                if inside { hovered = edge } else if hovered == edge { hovered = nil }
            }
            .pointerStyle(.frameResize(position: position))
            .onTapGesture(count: 2) { reset(edge) }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if !resize.isActive {
                            guard let start, resize.begin(edge, of: island.id, on: display, config: model.config.bar, start: start) else { return }
                            model.hover.dismiss()
                        }
                        resize.move(by: value.translation)
                    }
                    .onEnded { _ in resize.finish { model.config.bar = $0 } }
            )
            // En una cápsula los extremos de arriba ya son curva: ahí se cogería el aire.
            .padding(.horizontal, isSide ? 0 : metrics.height * 0.35)
            .offset(x: edge == .leading ? -Self.outside : edge == .trailing ? Self.outside : 0,
                    y: isSide ? 0 : isBottom ? -Self.outside : Self.outside)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .accessibilityHidden(true)
    }

    private var start: BarResize.Start? {
        let all = config.islands.compactMap { frames[.island($0.id)] }
        guard all.count == config.islands.count, let own = frames[.island(island.id)],
              let left = all.map(\.minX).min(), let right = all.map(\.maxX).max() else { return nil }
        return BarResize.Start(
            height: metrics.height / island.size,
            islandWidth: own.width,
            itemWidths: island.items.reduce(into: [:]) { $0[$1.id] = frames.items[ItemPlace(island: island.id, item: $1.id)]?.width },
            row: right - left, available: space - 24,
            isAlone: NSEvent.modifierFlags.contains(.option)
        )
    }

    private func reset(_ edge: BarResize.Edge) {
        var bar = model.config.bar
        guard let index = bar.islands.firstIndex(where: { $0.id == island.id }) else { return }
        if edge == .outer {
            bar.islands[index].scale = nil
        } else {
            for i in bar.islands[index].items.indices { bar.islands[index].items[i].width = nil }
        }
        model.config.bar = bar
    }

    private var tag: some View {
        Text(resize.isFull ? "No cabe más" : text)
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            .padding(.horizontal, 11).padding(.vertical, 5)
            .modifier(IslandMaterial(shape: Capsule(), config: config))
            .fixedSize()
            .allowsHitTesting(false)
    }

    private var text: String {
        if active == .outer {
            return island.scale == nil ? "\(Int(metrics.height)) pt" : "Esta isla, \(Int((island.size * 100).rounded())) %"
        }
        let stretching = island.items.filter { $0.minimumWidth != nil }
        return stretching.allSatisfy(\.compact) ? "Compacto" : "Ancho"
    }
}
