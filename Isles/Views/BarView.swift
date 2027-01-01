import SwiftUI

/// Lo que recibe clics en la ventana de la barra.
enum FrameKey: Hashable {
    case island(UUID), panel(UUID), preview, notice(UUID)
}

/// La barra de una pantalla.
struct BarView: View {
    let display: CGDirectDisplayID
    let frames: HitFrames

    @Environment(BarModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// La altura con la que cabe todo. `nil` mientras quepa con la elegida.
    @State private var fittedHeight: CGFloat?
    /// Lo que ocupa la barra con todo cerrado.
    @State private var rowWidth: CGFloat = 0
    @State private var screenWidth: CGFloat = 0

    private var config: BarConfig { model.config.bar }
    /// Mientras se arrastra algo, el orden que quedaría al soltarlo.
    private var islands: [IslandConfig] { model.drag.display == display ? model.drag.arranged(config.islands) : resized?.islands ?? config.islands }
    /// Mientras se tira de un borde, cómo quedaría al soltarlo.
    private var resized: BarConfig? { model.resize.isResizing(on: display) ? model.resize.preview : nil }
    private var shown: BarConfig {
        var shown = resized ?? config
        shown.islands = islands
        return shown
    }
    private var isRearranging: Bool { model.drag.display == display && model.drag.isMoving }
    private var hasGrown: Bool { model.open?.display == display && floating == nil }
    private var isHidden: Bool { config.autoHide && !model.revealed.contains(display) && model.open?.display != display }

    /// El elemento cuyo panel sale aparte, por encima de la barra.
    private var floating: ItemConfig? {
        guard let open = model.open, open.display == display, let item = model.config.item(open.item) else { return nil }
        return grows(item) ? nil : item
    }

    private func grows(_ item: ItemConfig) -> Bool {
        // Si al crecer echara a otras islas de la pantalla, el panel flota.
        if case .folder = item.content { return false }
        return config.panels == .grow && rowWidth + ItemPanel.size(of: item).width <= screenWidth
            && config.islands.contains { $0.items.count == 1 && $0.items[0].id == item.id }
    }

    var body: some View {
        GeometryReader { screen in
            let height = resized?.height ?? config.height
            // Tirando del borde, lo que cabe ya lo mira `BarResize`.
            let isTaller = height != config.height
            let metrics = Metrics(height: isTaller ? height : min(height, fittedHeight ?? height), hasTwoLines: height >= 44)
            let vertical: VerticalAlignment = config.edge == .bottom ? .bottom : .top

            GlassEffectContainer(spacing: config.gap / 2) {
                HStack(alignment: vertical, spacing: config.gap) {
                    ForEach(islands) { island in
                        let open = island.items.first { $0.id == model.open?.item && model.open?.display == display && grows($0) }
                        IslandView(island: island, open: open, display: display, frames: frames, space: screen.size.width)
                            .environment(\.metrics, metrics.scaled(by: island.size, chosen: height))
                            .reportFrame(.island(island.id), to: frames)
                    }
                }
                .modifier(Rearrangeable(display: display, frames: frames, isEnabled: !hasGrown))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    // Una isla crecida no cuenta; un panel flotante o el de otra pantalla no cambian la fila.
                    guard model.open?.display != display || floating != nil else { return }
                    rowWidth = width
                    // Encoger a medio arrastre movería los sitios bajo el puntero: se ajusta al soltar.
                    guard !isRearranging, resized == nil else { return }
                    fit(width, at: metrics.height, in: screen.size.width - 24)
                }
            }
            .padding(config.edge == .bottom ? .bottom : .top, config.margin)
            .padding(.horizontal, 12)
            .offset(y: isHidden ? (config.edge == .bottom ? 1 : -1) * (metrics.height * config.tallest / config.height + config.margin + 24) : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .overlayPreferenceValue(ItemBounds.self) { bounds in
                GeometryReader { space in
                    if let floating, let anchor = bounds[.item(floating.id)] {
                        if case .folder(let path) = floating.content {
                            FolderPopup(item: floating, path: path, place: space[anchor], space: space.size, frames: frames).id(floating.id)
                        } else {
                            ItemPanel(item: floating)
                                .modifier(Floating(size: ItemPanel.size(of: floating), place: space[anchor], space: space.size, key: .panel(floating.id), frames: frames))
                                .id(floating.id)
                        }
                    }
                    HoverOverlay(display: display, bounds: bounds, space: space, frames: frames)
                    if config.showsNotices {
                        // Siempre puesta: si se creara con la primera notificación ya dentro, esa saldría de golpe.
                        NoticeStack(isHere: config.screens == .main || model.services.notices.display == display, frames: frames, clearance: isHidden ? 0 : config.margin + metrics.height * config.tallest / config.height)
                    }
                    if model.drag.display == display, let source = model.drag.source {
                        DragOverlay(drag: model.drag, slot: bounds[model.drag.slot ?? source].map { CGPoint(x: space[$0].midX, y: space[$0].midY) }, space: space.size)
                            .id(source)
                            .environment(\.metrics, metrics.scaled(by: scale(of: source), chosen: config.height))
                    }
                }
            }
            .environment(\.metrics, metrics)
            .onChange(of: isRearranging || resized != nil) { _, isBusy in
                if !isBusy, rowWidth > 0 { fit(rowWidth, at: metrics.height, in: screen.size.width - 24) }
            }
            .onChange(of: screen.size.width, initial: true) { _, width in
                screenWidth = width
                if rowWidth > 0 { fit(rowWidth, at: metrics.height, in: width - 24) }
            }
        }
        .environment(\.barConfig, shown)
        .fontDesign(config.fontDesign)
        .tint(Color(hex: config.accent))
        .animation(config.animation(reduceMotion: reduceMotion), value: model.open)
        .animation(config.animation(reduceMotion: reduceMotion), value: isHidden)
        .animation(config.animation(reduceMotion: reduceMotion), value: model.drag.target)
        .animation(config.animation(reduceMotion: reduceMotion), value: config)
    }

    /// El tamaño de la isla de la que sale lo que se arrastra.
    private func scale(of source: BarDrag.Source) -> Double {
        config.islands.first { island in
            switch source {
            case .island(let id): island.id == id
            case .item(let id): island.items.contains { $0.id == id }
            case .app: island.items.contains { $0.widget == .openApps }
            }
        }?.size ?? 1
    }

    private var alignment: SwiftUI.Alignment {
        let horizontal: HorizontalAlignment = switch config.alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        return Alignment(horizontal: horizontal, vertical: config.edge == .bottom ? .bottom : .top)
    }

    /// Encoge en cuanto algo no cabe, pero solo vuelve a crecer si gana al menos 2 puntos. Ese margen
    /// evita que el redondeo de los textos la tenga encogiendo y creciendo sin parar.
    private func fit(_ width: CGFloat, at height: CGFloat, in available: CGFloat) {
        guard width > 0, available > 0 else { return }
        let ideal = min(config.height, max(22, (height * available / width).rounded(.down)))
        if (width > available && ideal < height) || ideal >= height + 2 || (ideal == config.height && ideal > height) {
            fittedHeight = ideal == config.height ? nil : ideal
        }
    }
}

/// Una pieza de cristal: sus elementos en fila o, si crece, el panel del único que tiene.
private struct IslandView: View {
    let island: IslandConfig
    let open: ItemConfig?
    let display: CGDirectDisplayID
    let frames: HitFrames
    /// El ancho de la pantalla.
    let space: CGFloat

    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @Environment(\.metrics) private var metrics
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: open == nil ? metrics.height / 2 * config.roundness : 28, style: .continuous)
        let size = open.map(ItemPanel.size)
        let isCarried = model.drag.isCarrying(.island(island.id), on: display)
        ZStack(alignment: config.edge == .bottom ? .bottom : .top) {
            if let open, let size {
                ItemPanel(item: open)
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    ForEach(island.items) { ItemView(item: $0, island: island.id, display: display, frames: frames) }
                }
                .padding(.horizontal, metrics.edge(config))
                .frame(height: metrics.height)
                .contentShape(.rect)
                .transition(.opacity)
            }
        }
        .fixedSize()
        .clipShape(shape.inset(by: open == nil ? -metrics.height * 0.6 : 0))
        .opacity(isCarried ? 0 : 1)
        .modifier(IslandMaterial(shape: shape, config: config, isHidden: isCarried))
        .onHover { isHovered = $0 }
        .overlay {
            if open == nil, model.drag.source == nil {
                ResizeHandles(island: island, display: display, frames: frames, space: space, isIslandHovered: isHovered)
            }
        }
        // Se suma a los de dentro, que `anchorPreference` borraría.
        .transformAnchorPreference(key: ItemBounds.self, value: .bounds) { $0[.island(island.id)] = $1 }
    }
}

/// Dónde está cada elemento y cada isla, para poner su panel encima o dejar ahí lo que se arrastra.
struct ItemBounds: PreferenceKey {
    static let defaultValue: [BarDrag.Source: Anchor<CGRect>] = [:]
    static func reduce(value: inout [BarDrag.Source: Anchor<CGRect>], nextValue: () -> [BarDrag.Source: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    func reportFrame(_ key: FrameKey, to frames: HitFrames) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames[key] = $0 }
            .onDisappear { frames[key] = nil }
    }
}
