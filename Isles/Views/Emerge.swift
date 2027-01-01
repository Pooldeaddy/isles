import SwiftUI

/// Una pieza de cristal por encima de un icono de la barra, sin salirse de la pantalla. Nace del icono y
/// vuelve a él al cerrarse.
struct Floating: ViewModifier {
    let size: CGSize
    /// El icono o widget del que sale.
    let place: CGRect
    let space: CGSize
    let key: FrameKey
    let frames: HitFrames
    @Environment(\.barConfig) private var config

    func body(content: Content) -> some View {
        let x = min(max(place.midX - size.width / 2, 12), max(12, space.width - size.width - 12))
        let y = config.edge == .bottom ? place.minY - 12 - size.height : place.maxY + 12
        content
            .frame(width: size.width, height: size.height)
            .transition(Emerging(source: place, target: CGRect(origin: CGPoint(x: x, y: y), size: size), key: key, frames: frames))
    }
}

/// El cristal va aquí y no en el contenido: lo que cambia de tamaño y de sitio es la propia pieza.
private struct Emerging: Transition {
    let source: CGRect
    let target: CGRect
    let key: FrameKey
    let frames: HitFrames

    func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(Emerge(progress: phase.isIdentity ? 1 : 0, source: source, target: target, key: key, frames: frames))
    }
}

private struct Emerge: ViewModifier, Animatable {
    /// 0, en el icono; 1, abierto. Con rebote pasa un poco de 1.
    var progress: Double
    let source: CGRect
    let target: CGRect
    let key: FrameKey
    let frames: HitFrames

    @Environment(\.barConfig) private var config
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let growth = reduceMotion ? 1 : max(progress, 0)
        let icon = source.insetBy(dx: source.height * 0.12, dy: source.height * 0.12)
        let width = mix(icon.width, target.width, growth), height = mix(icon.height, target.height, growth)
        let radius = mix(min(icon.width, icon.height) * 0.24, 28, min(growth, 1))
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            // Se coloca siempre a su tamaño y se escala: así los textos no se recolocan mientras crece.
            .scaleEffect(max(width / target.width, height / target.height))
            .opacity(reduceMotion ? 1 : ramp(progress, from: 0.2, to: 0.65))
            .frame(width: width, height: height)
            .clipShape(shape)
            .modifier(IslandMaterial(shape: shape, config: config))
            .reportFrame(key, to: frames)
            .opacity(ramp(progress, from: 0, to: reduceMotion ? 1 : 0.14))
            .position(x: mix(icon.midX, target.midX, growth), y: mix(icon.midY, target.midY, growth))
    }

    private func mix(_ from: CGFloat, _ to: CGFloat, _ amount: Double) -> CGFloat { from + (to - from) * amount }
    private func ramp(_ value: Double, from: Double, to: Double) -> Double { min(max((value - from) / (to - from), 0), 1) }
}
