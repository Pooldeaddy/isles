import SwiftUI

/// Las medidas salen todas de la altura, así la barra crece y encoge entera.
struct Metrics: Equatable {
    var height: CGFloat = 54
    /// Depende de la altura elegida y no de la encogida: si al encoger cambiara el número de líneas,
    /// la barra podría ensancharse al hacerse más baja y el ajuste no acabaría nunca.
    var hasTwoLines = true

    /// La altura con la que están pensadas las medidas fijas.
    static let reference: CGFloat = 54

    /// Las de una isla con tamaño propio. Como en la barra, las dos líneas dependen de la altura elegida.
    func scaled(by scale: Double, chosen: Double) -> Metrics {
        scale == 1 ? self : Metrics(height: (height * scale).rounded(), hasTwoLines: chosen * scale >= 44)
    }

    /// El lado de lo que se ve de un icono, una carátula o un anillo: el mismo para todos.
    var art: CGFloat { height * 0.66 }
    var slot: CGFloat { height * 0.86 }
    var symbol: CGFloat { height * 0.4 }
    /// El aire entre dos cosas apiladas que juntas no llegan a los bordes de un icono, como el mes y el día.
    var stack: CGFloat { height * 0.075 }
    /// El trazo de un anillo.
    var line: CGFloat { height * 0.06 }
    var padding: CGFloat { height * 0.26 }
    var title: CGFloat { hasTwoLines ? height * 0.25 : height * 0.33 }
    var subtitle: CGFloat { height * 0.205 }
    /// El borde de una isla a cada lado, por donde se coge para moverla.
    func edge(_ config: BarConfig) -> CGFloat { padding * (0.35 + 0.35 * config.roundness) }
}

extension EnvironmentValues {
    @Entry var metrics = Metrics()
    @Entry var barConfig = BarConfig()
    /// Si el widget tiene un ancho fijado y su texto debe llenarlo.
    @Entry var isStretched = false
}

extension Color {
    init?(hex: String?) {
        guard let hex, hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// Si encima se lee mejor en oscuro.
    var isBright: Bool {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return false }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.68
    }

    var hex: String? {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

extension BarConfig {
    func animation(reduceMotion: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.12) }
        return switch motion {
        case .calm: .smooth(duration: 0.35)
        case .normal: .spring(duration: 0.42, bounce: 0.2)
        case .bouncy: .spring(duration: 0.5, bounce: 0.4)
        }
    }

    var fontDesign: Font.Design {
        switch font {
        case .rounded: .rounded
        case .standard: .default
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

extension BarConfig {
    var systemDesign: NSFontDescriptor.SystemDesign {
        switch font {
        case .rounded: .rounded
        case .standard: .default
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

/// El material elegido para las islas y los paneles.
struct IslandMaterial<S: InsettableShape>: ViewModifier {
    let shape: S
    let config: BarConfig
    /// Deja el hueco sin pintar nada.
    var isHidden = false

    private var tint: Color? { Color(hex: config.tint)?.opacity(config.tintStrength) }

    func body(content: Content) -> some View {
        switch config.material {
        case .regular: content.glassEffect(isHidden ? .identity : .regular.tint(tint), in: shape)
        case .clear: content.glassEffect(isHidden ? .identity : .clear.tint(tint), in: shape)
        case .solid:
            content.background {
                shape.fill(Color(nsColor: .windowBackgroundColor))
                    .overlay { if let tint { shape.fill(tint) } }
                    .overlay { shape.strokeBorder(.separator) }
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                    .opacity(isHidden ? 0 : 1)
            }
        }
    }
}

/// Relleno sencillo: el cristal se queda en la pieza de fuera, nunca uno sobre otro.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 16, style: .continuous))
    }
}
