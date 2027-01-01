import SwiftUI

/// Avisa de que el puntero está sobre un icono.
struct Hoverable: ViewModifier {
    let source: BarDrag.Source
    let display: CGDirectDisplayID
    /// La app abierta que representa, si la hay.
    let app: RunningApps.Entry?
    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config

    func body(content: Content) -> some View {
        content.onHover { isHovered in
            let spot = BarHover.Spot(source: source, display: display)
            if isHovered {
                model.hover.enter(spot, app: config.previewsWindows && model.open == nil && model.drag.source == nil ? app : nil)
            } else {
                model.hover.leave(spot)
            }
        }
    }
}

/// Encima del icono que hay bajo el puntero: su nombre o las ventanas de su app.
struct HoverOverlay: View {
    let display: CGDirectDisplayID
    let bounds: [BarDrag.Source: Anchor<CGRect>]
    let space: GeometryProxy
    let frames: HitFrames

    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @Environment(\.metrics) private var metrics

    var body: some View {
        let isBusy = model.drag.source != nil || model.open?.display == display
        ZStack {
            if !isBusy, let preview = model.hover.preview, preview.spot.display == display, let anchor = bounds[preview.spot.source] {
                let size = PreviewPanel.size(of: preview)
                PreviewPanel(preview: preview)
                    // Antes de colocarlo: después ocupa toda la ventana y el puntero estaría siempre encima.
                    .frame(width: size.width, height: size.height)
                    .contentShape(.rect)
                    .onHover { model.hover.previewIsHovered($0) }
                    .modifier(Floating(size: size, place: space[anchor], space: space.size, key: .preview, frames: frames))
                    .id(preview.spot.source)
            } else if !isBusy, config.showsNames, let spot = model.hover.spot, spot.display == display, let name = name(of: spot.source), let anchor = bounds[spot.source] {
                tag(name, over: space[anchor])
            }
        }
        .animation(.smooth(duration: 0.18), value: model.hover.preview?.spot)
    }

    private func name(of source: BarDrag.Source) -> String? {
        switch source {
        case .app(let id): model.services.apps.entries.first { $0.id == id }?.name
        case .item(let id): config.islands.lazy.flatMap(\.items).first { $0.id == id && $0.isIcon }?.title
        case .island: nil
        }
    }

    private func tag(_ name: String, over place: CGRect) -> some View {
        // El icono crece hacia fuera de la barra: el nombre se pone más allá.
        let growth = config.magnify ? max(0, 0.87 * config.magnification - 1) * metrics.height : 0
        let distance = growth + 20
        let half = CGFloat(name.count) * 4 + 16
        return Text(name)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .modifier(IslandMaterial(shape: Capsule(), config: config))
            .fixedSize()
            .position(x: min(max(place.midX, half), max(half, space.size.width - half)), y: config.edge == .bottom ? place.minY - distance : place.maxY + distance)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// El botón amarillo o el verde de las ventanas, para distinguir las minimizadas y las que están a pantalla completa.
private struct WindowMark: View {
    let state: WindowShot.State

    var body: some View {
        switch state {
        case .minimized: mark("minus", Color(.sRGB, red: 0.45, green: 0.28, blue: 0), on: Color(.sRGB, red: 1, green: 0.74, blue: 0.18))
        case .elsewhere(isFullScreen: true): mark("arrow.up.left.and.arrow.down.right", Color(.sRGB, red: 0, green: 0.3, blue: 0.05), on: Color(.sRGB, red: 0.16, green: 0.79, blue: 0.25))
        default: EmptyView()
        }
    }

    static func name(_ state: WindowShot.State) -> String? {
        switch state {
        case .visible: nil
        case .minimized: "minimizada"
        case .elsewhere(let isFullScreen): isFullScreen ? "a pantalla completa" : "en otro escritorio"
        }
    }

    private func mark(_ symbol: String, _ color: Color, on background: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 9, weight: .heavy)).foregroundStyle(color).frame(width: 16, height: 16).background(background, in: .circle)
    }
}

private struct PreviewPanel: View {
    let preview: BarHover.Preview
    @Environment(BarModel.self) private var model

    static func size(of preview: BarHover.Preview) -> CGSize {
        CGSize(width: CGFloat(preview.windows.count) * (WindowShot.size.width + 12) + 12, height: WindowShot.size.height + 46)
    }

    var body: some View {
        HStack(spacing: 12) {
            ForEach(preview.windows) { window in
                Tile(window: window, title: window.title.isEmpty ? preview.name : window.title) { model.show(window, of: preview.app) }
            }
        }
        .padding(12)
    }

    private struct Tile: View {
        let window: WindowShot
        let title: String
        let action: () -> Void
        @State private var isHovered = false

        var body: some View {
            VStack(spacing: 6) {
                Image(decorative: window.image, scale: 2)
                    .resizable()
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: 7, style: .continuous))
                    .overlay(alignment: .topLeading) { WindowMark(state: window.state).offset(x: -5, y: -5) }
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    .frame(width: WindowShot.size.width, height: WindowShot.size.height)
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle).frame(maxWidth: WindowShot.size.width - 12)
            }
            .background { if isHovered { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(0.12)).padding(-6) } }
            .contentShape(.rect)
            .onHover { isHovered = $0 }
            .onTapGesture(perform: action)
            .accessibilityElement()
            .accessibilityLabel([title, WindowMark.name(window.state)].compactMap(\.self).joined(separator: ", "))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
        }
    }
}
