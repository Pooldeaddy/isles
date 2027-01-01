import SwiftUI

/// Permite coger los elementos y las islas de una barra y llevarlos a otro sitio. Es un solo gesto para
/// toda la fila: el de un elemento moriría al pasarlo a otra isla, porque allí su vista es nueva.
struct Rearrangeable: ViewModifier {
    let display: CGDirectDisplayID
    let frames: HitFrames
    let isEnabled: Bool

    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @Environment(\.metrics) private var metrics

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { value in
                    if !model.drag.isMoving {
                        let layout = layout
                        let source = BarDrag.source(at: value.startLocation, wholeIsland: NSEvent.modifierFlags.contains(.option), in: layout)
                        guard model.drag.begin(source, on: display, layout: layout) else { return }
                        model.open = nil
                        model.hover.dismiss()
                    }
                    model.drag.move(to: value.location, translation: value.translation)
                }
                .onEnded { _ in
                    if model.drag.target == .out { Poof.playSound() }
                    model.drag.drop { arrange in
                        model.config.bar.islands = arrange(model.config.bar.islands)
                    } openApps: { order in
                        model.services.apps.reorder(order)
                    }
                },
            including: isEnabled ? .all : .subviews
        )
    }

    private var layout: BarDrag.Layout {
        let islands = config.islands
        return BarDrag.Layout(
            islands: islands,
            islandFrames: islands.reduce(into: [:]) { $0[$1.id] = frames[.island($1.id)] },
            itemFrames: islands.reduce(into: [:]) { all, island in
                for item in island.items { all[item.id] = frames.items[ItemPlace(island: island.id, item: item.id)] }
            },
            openApps: model.services.apps.unpinned(in: islands).compactMap { app in
                frames.openApps[app.id].map { BarDrag.OpenApp(id: app.id, path: app.path, frame: $0) }
            },
            edge: metrics.edge(config)
        )
    }
}

/// Lo que se arrastra, bajo el puntero. Al soltarlo va hasta su hueco.
struct DragOverlay: View {
    let drag: BarDrag
    /// El centro del hueco que le han hecho.
    let slot: CGPoint?
    let space: CGSize

    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @Environment(\.metrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isLifted = false

    var body: some View {
        carried
            .fixedSize()
            .scaleEffect(drag.isVanishing ? 0.55 : 1)
            .opacity(drag.isVanishing ? 0 : 1)
            .blur(radius: drag.isVanishing ? 5 : 0)
            .animation(.easeOut(duration: 0.22), value: drag.isVanishing)
            .overlay { if drag.isVanishing, !reduceMotion { Poof(side: metrics.art * 1.1) } }
            .overlay(alignment: .top) {
                if drag.target == .out {
                    Text("Quitar")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .modifier(IslandMaterial(shape: Capsule(), config: config))
                        .fixedSize()
                        .offset(y: -28)
                }
            }
            .scaleEffect(scale, anchor: config.edge == .bottom ? .bottom : .top)
            .animation(.smooth(duration: 0.2), value: isLifted)
            .position(drag.isSettling ? slot ?? center : center)
            // Pegado al puntero mientras se lleva: la animación de los que se apartan no va con él.
            .transaction { $0.animation = drag.isSettling ? (reduceMotion ? .easeOut(duration: 0.12) : .smooth(duration: BarDrag.settling)) : nil }
            .onAppear { isLifted = true }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Al irse a otra pantalla se queda en el borde de esta, que es hasta donde llega la ventana.
    private var center: CGPoint {
        let reach = metrics.art
        return CGPoint(x: min(max(drag.center.x, reach), max(reach, space.width - reach)), y: min(max(drag.center.y, reach), max(reach, space.height - 4)))
    }

    /// Sale del tamaño que tenía bajo el puntero y acaba en el normal.
    private var scale: CGFloat {
        if drag.isSettling || reduceMotion { return 1 }
        if case .island = drag.source { return isLifted ? 1.03 : 1 }
        if isLifted { return 1.1 }
        return item?.isIcon != false && config.magnify ? config.magnification : 1
    }

    private var item: ItemConfig? { drag.item }

    private var app: RunningApps.Entry? {
        guard case .app(let id) = drag.source else { return nil }
        return model.services.apps.entries.first { $0.id == id }
    }

    @ViewBuilder private var carried: some View {
        if let item {
            ItemFace(item: item)
                .shadow(color: .black.opacity(drag.isSettling ? 0 : 0.35), radius: 8, y: 4)
        } else if let app {
            AppIconFace(icon: app.icon, isActive: app.isActive, isRunning: config.showsRunning, isDimmed: app.isHidden)
                .shadow(color: .black.opacity(drag.isSettling ? 0 : 0.35), radius: 8, y: 4)
        } else if case .island(let id) = drag.source, let island = config.islands.first(where: { $0.id == id }) {
            HStack(spacing: 0) { ForEach(island.items) { ItemFace(item: $0) } }
                .padding(.horizontal, metrics.edge(config))
                .frame(height: metrics.height)
                .modifier(IslandMaterial(shape: RoundedRectangle(cornerRadius: metrics.height / 2 * config.roundness, style: .continuous), config: config))
        }
    }
}
