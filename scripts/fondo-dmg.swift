// Dibuja el fondo de la ventana del DMG a 1x y 2x. La ventana mide 640 × 400 puntos; el lienzo es mayor
// para que el color siga si alguien la agranda o Finder la abre como pestaña de otra ventana.
// Uso: swift fondo-dmg.swift <carpeta de salida>
import SwiftUI
import AppKit

func c(_ hex: UInt32, _ a: Double = 1) -> Color {
    Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: a)
}

struct Fondo: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            // Tonos claros: Finder escribe los nombres de los iconos en negro.
            LinearGradient(stops: [.init(color: c(0xF1E9FF), location: 0), .init(color: c(0xFFE3EC), location: 0.2),
                                   .init(color: c(0xFFE9D2), location: 0.4)], startPoint: .top, endPoint: .bottom)
            ForEach(0..<4, id: \.self) { i in
                Capsule().fill(c(0xFF8A6B, 0.20 - Double(i) * 0.04))
                    .frame(width: 420 - CGFloat(i) * 95, height: 6).position(x: 320, y: 338 + CGFloat(i) * 15)
            }
            // Píldora con las instrucciones
            Text("Arrastra Isles a Aplicaciones")
                .font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                .padding(.horizontal, 24).frame(height: 38)
                .background(Capsule().fill(.black)).shadow(color: c(0x5B2A9D, 0.35), radius: 10, y: 5)
                .position(x: 320, y: 48)
            // Flecha entre los dos iconos
            Path { p in
                p.move(to: CGPoint(x: 272, y: 195)); p.addLine(to: CGPoint(x: 366, y: 195))
                p.move(to: CGPoint(x: 348, y: 177)); p.addLine(to: CGPoint(x: 367, y: 195)); p.addLine(to: CGPoint(x: 348, y: 213))
            }
            .stroke(LinearGradient(colors: [c(0x7C5CFF), c(0xFF4F87), c(0xFF9A5A)], startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 1600, height: 1000, alignment: .topLeading)
    }
}

let salida = CommandLine.arguments.dropFirst().first ?? "."
try MainActor.assumeIsolated {
    for (escala, nombre) in [(1.0, "fondo.png"), (2.0, "fondo@2x.png")] {
        let r = ImageRenderer(content: Fondo())
        r.scale = escala
        let png = NSBitmapImageRep(cgImage: r.cgImage!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: "\(salida)/\(nombre)"))
    }
}
