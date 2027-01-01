import SwiftUI

/// Un porcentaje que siempre ocupa lo mismo, para que la isla no tiemble con cada cifra.
struct Percentage: View {
    let value: Double
    var size: CGFloat = 13

    var body: some View {
        ZStack(alignment: .leading) {
            Text(1.0, format: .percent.precision(.fractionLength(0))).hidden()
            Text(value, format: .percent.precision(.fractionLength(0)))
        }
        .font(.system(size: size, weight: .semibold).monospacedDigit())
    }
}

/// Cifras o mayúsculas que ocupan solo lo que se ve de ellas. La caja normal de un texto guarda sitio para acentos y para
/// las letras que bajan, y al centrarla junto a los iconos el texto quedaba subido.
struct Figure: View {
    let text: Text
    let size: CGFloat
    var weight: NSFont.Weight = .semibold
    @Environment(\.barConfig) private var config

    var body: some View {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let drawn = font.fontDescriptor.withDesign(config.systemDesign).flatMap { NSFont(descriptor: $0, size: size) } ?? font
        text.font(Font(drawn).monospacedDigit())
            .fixedSize()
            .padding(.top, drawn.capHeight - drawn.ascender)
            .padding(.bottom, drawn.descender)
    }
}

struct Ring: View {
    let value: Double
    var color: Color?
    var width: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: width)
            Circle()
                .trim(from: 0, to: min(max(value, 0), 1))
                .stroke(color.map(AnyShapeStyle.init) ?? (value > 0.9 ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary)),
                        style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(width / 2)
    }
}

/// `ProgressView` se ve apagada en una ventana sin foco, y la barra nunca lo tiene.
struct Meter: View {
    let value: Double

    var body: some View {
        Capsule().fill(.quaternary)
            .overlay(alignment: .leading) {
                GeometryReader { area in
                    Capsule().fill(.primary).frame(width: area.size.width * min(max(value, 0), 1))
                }
            }
            .frame(height: 6)
    }
}

/// Valores de 0 a 1 como una línea.
nonisolated struct Sparkline: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        guard values.count > 1 else { return Path() }
        let step = rect.width / CGFloat(values.count - 1)
        return Path { path in
            path.addLines(values.enumerated().map { index, value in
                CGPoint(x: rect.minX + CGFloat(index) * step, y: rect.maxY - rect.height * min(max(value, 0), 1))
            })
        }
    }
}

extension UInt64 {
    /// Siempre con un decimal, para que el ancho no cambie.
    var memoryText: String {
        (Double(self) / 1_073_741_824).formatted(.number.precision(.fractionLength(1))) + " GB"
    }
}
