import SwiftUI

/// Las notificaciones de macOS en la barra: cada una sube desde el borde de la pantalla, pasa por delante de las islas
/// y se queda encima de ellas.
struct NoticeStack: View {
    /// Si salen en esta pantalla.
    let isHere: Bool
    let frames: HitFrames
    /// Lo que ocupa la barra desde el borde, o 0 si está escondida.
    let clearance: CGFloat
    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let notices = isHere ? model.services.notices.shown : []
        let isBottom = config.edge == .bottom
        VStack(spacing: 8) {
            // La última, siempre junto a la barra.
            ForEach(isBottom ? notices : notices.reversed()) { notice in
                NoticeIsland(notice: notice, frames: frames)
                    .transition(Rising(distance: (isBottom ? 1 : -1) * (clearance + 110), reduceMotion: reduceMotion))
            }
        }
        .padding(isBottom ? .bottom : .top, clearance + 10)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .animation(config.animation(reduceMotion: reduceMotion), value: notices.map(\.id))
    }

    private var alignment: SwiftUI.Alignment {
        let horizontal: HorizontalAlignment = switch config.alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        return Alignment(horizontal: horizontal, vertical: config.edge == .bottom ? .bottom : .top)
    }
}

/// Sube desde fuera de la pantalla y se va por donde vino.
private struct Rising: Transition {
    let distance: CGFloat
    let reduceMotion: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        let isAway = !phase.isIdentity
        content
            .scaleEffect(isAway && !reduceMotion ? 0.85 : 1)
            .offset(y: isAway && !reduceMotion ? distance : 0)
            .opacity(isAway && reduceMotion ? 0 : 1)
    }
}

private struct NoticeIsland: View {
    let notice: SystemNotice
    let frames: HitFrames
    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @State private var isHovered = false

    var body: some View {
        let notices = model.services.notices
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            summary
            if !notice.actions.isEmpty, isHovered || notice.waits {
                HStack(spacing: 6) {
                    ForEach(notice.actions.prefix(3), id: \.self) { action in
                        Button(action.label) { notices.perform(action, on: notice) }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6).padding(.horizontal, 8)
                            .background(.quaternary, in: .capsule)
                            .contentShape(.capsule)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: isHovered)
        .padding(.leading, 12).padding(.trailing, 16).padding(.vertical, 11)
        .frame(width: 390)
        .frame(minHeight: 62)
        .contentShape(shape)
        .onTapGesture { notices.open(notice) }
        .contextMenu {
            Button("Abrir \(notice.app)") { notices.open(notice) }
            ForEach(notice.actions, id: \.self) { action in Button(action.label) { notices.perform(action, on: notice) } }
            Button("No mostrar aquí las de \(notice.app)") { notices.setMuted(notice.app, true) }
            Divider()
            Button("Personalizar Isles…") { model.openSettings() }
        }
        .modifier(IslandMaterial(shape: shape, config: config))
        .onHover {
            isHovered = $0
            notices.isHeld = $0
        }
        .reportFrame(.notice(notice.id), to: frames)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { notices.open(notice) }
        .accessibilityAction(named: "Descartar") { notices.discard(notice) }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            Group {
                if let icon = notice.icon { Image(nsImage: icon).resizable() } else { Image(systemName: "bell.fill").font(.system(size: 20)) }
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(notice.title.isEmpty ? notice.app : notice.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    if !notice.title.isEmpty { Text(notice.app).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1) }
                }
                if !notice.text.isEmpty { Text(notice.text).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.8)).lineLimit(2) }
            }
            if isHovered {
                Button("Descartar", systemImage: "xmark") { model.services.notices.discard(notice) }
                    .labelStyle(.iconOnly)
                    .font(.system(size: 11, weight: .bold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
        }
    }
}
