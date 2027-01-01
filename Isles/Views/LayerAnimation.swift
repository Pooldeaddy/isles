import AppKit
import SwiftUI

/// Animaciones que no paran mientras dura algo. Las mueve Core Animation fuera de la app: con
/// `TimelineView` cada fotograma volvía a evaluar SwiftUI, un 15 % de un núcleo por un anillo de 22 puntos.
struct LayerAnimation: NSViewRepresentable {
    enum Kind { case ring, equalizer }

    let kind: Kind
    let color: Color
    var isActive = true

    func makeNSView(context: Context) -> LayerAnimationView { LayerAnimationView(kind: kind) }

    func updateNSView(_ view: LayerAnimationView, context: Context) {
        view.update(color: NSColor(color), isActive: isActive)
    }
}

final class LayerAnimationView: NSView {
    private let kind: LayerAnimation.Kind
    private let shapes: [CAShapeLayer]
    private var color = NSColor.white
    private var isActive = false

    init(kind: LayerAnimation.Kind) {
        self.kind = kind
        shapes = (0..<(kind == .ring ? 1 : 4)).map { _ in CAShapeLayer() }
        super.init(frame: .zero)
        wantsLayer = true
        shapes.forEach { layer?.addSublayer($0) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(color: NSColor, isActive: Bool) {
        guard color != self.color || isActive != self.isActive else { return }
        (self.color, self.isActive) = (color, isActive)
        rebuild()
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        rebuild()
    }

    /// Una capa que sale de la ventana pierde sus animaciones: al volver se ponen otra vez.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        rebuild()
    }

    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        shapes.forEach { $0.removeAllAnimations() }
        guard window != nil, bounds.width > 0, bounds.height > 0 else { return }
        kind == .ring ? buildRing() : buildBars()
    }

    private func buildRing() {
        let ring = shapes[0]
        ring.frame = bounds
        ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = color.cgColor
        ring.lineWidth = 2
        ring.lineCap = .round
        ring.strokeEnd = 0.3
        guard isActive else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = 1.2
        turn.repeatCount = .infinity
        ring.add(turn, forKey: "turn")
    }

    private func buildBars() {
        let width = bounds.width * 0.16
        for (index, bar) in shapes.enumerated() {
            let rest = bounds.height * (isActive ? 0.3 : 0.2)
            bar.backgroundColor = color.cgColor
            bar.cornerRadius = min(width, rest) / 2
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: rest)
            bar.position = CGPoint(x: width / 2 + CGFloat(index) * bounds.width * 0.28, y: bounds.midY)
            guard isActive else { continue }
            let bounce = CABasicAnimation(keyPath: "bounds.size.height")
            bounce.fromValue = rest
            bounce.toValue = bounds.height
            bounce.duration = [0.52, 0.4, 0.33, 0.45][index]
            bounce.timeOffset = [0, 0.3, 0.15, 0.4][index]
            bounce.autoreverses = true
            bounce.repeatCount = .infinity
            bounce.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bar.add(bounce, forKey: "bounce")
        }
    }
}
