// Formas de la isla.
//  · FormaIsla: píldora flotante (estilo Dynamic Island) o muesca, según el ajuste.
//  · FormaNotch: esquinas superiores cóncavas (como la muesca del hardware)
// y esquinas inferiores redondeadas. Animable para transiciones suaves.
import SwiftUI

nonisolated struct FormaNotch: Shape {
    var radioSuperior: CGFloat
    var radioInferior: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radioSuperior, radioInferior) }
        set { radioSuperior = newValue.first; radioInferior = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let sup = min(radioSuperior, r.width / 4)
        let inf = min(radioInferior, r.height / 2, r.width / 4)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        // Curva cóncava superior izquierda
        p.addQuadCurve(to: CGPoint(x: r.minX + sup, y: r.minY + sup),
                       control: CGPoint(x: r.minX + sup, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + sup, y: r.maxY - inf))
        // Esquina inferior izquierda
        p.addQuadCurve(to: CGPoint(x: r.minX + sup + inf, y: r.maxY),
                       control: CGPoint(x: r.minX + sup, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - sup - inf, y: r.maxY))
        // Esquina inferior derecha
        p.addQuadCurve(to: CGPoint(x: r.maxX - sup, y: r.maxY - inf),
                       control: CGPoint(x: r.maxX - sup, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - sup, y: r.minY + sup))
        // Curva cóncava superior derecha
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY),
                       control: CGPoint(x: r.maxX - sup, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// Forma que se usa en la interfaz: píldora flotante con esquinas continuas o muesca anclada arriba.
nonisolated struct FormaIsla: Shape {
    var flotante: Bool
    var radioSuperior: CGFloat
    var radioInferior: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radioSuperior, radioInferior) }
        set { radioSuperior = newValue.first; radioInferior = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        if flotante {
            return RoundedRectangle(cornerRadius: min(radioInferior, r.height / 2), style: .continuous).path(in: r)
        }
        return FormaNotch(radioSuperior: radioSuperior, radioInferior: radioInferior).path(in: r)
    }
}
