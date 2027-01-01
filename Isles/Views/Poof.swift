import AppKit
import SwiftUI

/// La nube en la que se esfuma lo que se quita de la barra.
struct Poof: View {
    /// Lo que mide el icono que desaparece.
    let side: CGFloat
    @State private var start = Date.now

    /// Los copos: hacia dónde va cada uno, su tamaño y cuánto se aleja. Fijos, para que la nube tenga siempre buena forma.
    private static let puffs: [(angle: Double, size: Double, reach: Double)] = [
        (0.1, 0.74, 0.58), (0.85, 0.44, 0.7), (1.45, 0.6, 0.46), (2.2, 0.46, 0.6), (2.95, 0.7, 0.62),
        (3.8, 0.5, 0.66), (4.35, 0.78, 0.42), (5.05, 0.48, 0.64), (5.6, 0.62, 0.5), (0.5, 0.82, 0.08),
    ]

    var body: some View {
        TimelineView(.animation) { context in
            let progress = min(max(context.date.timeIntervalSince(start) / BarDrag.vanishing, 0), 1)
            Canvas { canvas, size in
                let spread = 1 - pow(1 - progress, 3)
                canvas.opacity = progress < 0.12 ? progress / 0.12 : 1 - pow((progress - 0.12) / 0.88, 1.7)
                canvas.addFilter(.shadow(color: .black.opacity(0.22), radius: side * 0.06, y: side * 0.03))
                canvas.addFilter(.blur(radius: side * (0.035 + 0.07 * progress)))
                canvas.drawLayer { cloud in
                    for puff in Self.puffs {
                        // Los copos se separan, giran un poco y al final se deshacen.
                        let angle = puff.angle + 0.35 * spread
                        let reach = side * puff.reach * (0.45 + 0.85 * spread)
                        let width = side * puff.size * (0.6 + 0.65 * spread) * (1 - 0.45 * pow(progress, 3))
                        let center = CGPoint(x: size.width / 2 + cos(angle) * reach, y: size.height / 2 + sin(angle) * reach * 0.82 - side * 0.12 * progress)
                        let box = CGRect(x: center.x - width / 2, y: center.y - width / 2, width: width, height: width)
                        cloud.fill(Path(ellipseIn: box), with: .radialGradient(
                            Gradient(colors: [.white, Color(white: 0.95), Color(white: 0.8)]),
                            center: CGPoint(x: center.x - width * 0.12, y: center.y - width * 0.18), startRadius: 0, endRadius: width * 0.62))
                    }
                }
            }
        }
        .frame(width: side * 3.4, height: side * 3.4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// El sonido del Dock al quitar algo, salvo que estén apagados los de la interfaz.
    static func playSound() {
        guard UserDefaults.standard.object(forKey: "com.apple.sound.uiaudio.enabled") as? Int != 0 else { return }
        sound?.play()
    }

    private static let sound = NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/dock/poof item off dock.aif", byReference: true)
}
