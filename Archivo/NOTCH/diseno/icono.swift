// Dibuja el icono de Isla con código: una píldora flotando sobre el mar al atardecer.
// Uso: swift icono.swift <carpeta de salida>
// Genera icono-mac-<n>.png (con el margen estándar de macOS) e icono-win-<n>.png (a sangre).
import SwiftUI
import AppKit

func c(_ hex: UInt32, _ a: Double = 1) -> Color {
    Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: a)
}

/// Lienzo de 824 × 824. `simple` quita el detalle que no se distingue en tamaños pequeños.
struct Dibujo: View {
    var simple: Bool
    let horizonte: CGFloat = 540

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Cielo
            LinearGradient(stops: [.init(color: c(0x1B1147), location: 0), .init(color: c(0x5B2A9D), location: 0.34),
                                   .init(color: c(0xD9427F), location: 0.72), .init(color: c(0xFF9A5A), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: 824, height: horizonte)
            // Resplandor y sol
            Circle().fill(RadialGradient(colors: [c(0xFFB46B, 0.75), c(0xFF6F91, 0)], center: .center, startRadius: 60, endRadius: 400))
                .frame(width: 800, height: 800).position(x: 412, y: 385)
                .frame(width: 824, height: horizonte).clipped()
            Circle().fill(LinearGradient(colors: [c(0xFFF3B8), c(0xFFC15E), c(0xFF7A59)], startPoint: .top, endPoint: .bottom))
                .frame(width: 430, height: 430).position(x: 412, y: 385)
                .frame(width: 824, height: horizonte).clipped()
            // Mar
            LinearGradient(colors: [c(0x8A2C86), c(0x3A1A74), c(0x150D3A)], startPoint: .top, endPoint: .bottom)
                .frame(width: 824, height: 824 - horizonte).offset(y: horizonte)
            // Reflejo del sol en el agua
            ForEach(Array(reflejos.enumerated()), id: \.offset) { _, r in
                Capsule().fill(LinearGradient(colors: [c(0xFFD27A), c(0xFF7E6B)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: r.ancho, height: simple ? 30 : 20).opacity(r.opacidad)
                    .position(x: 412 + r.dx, y: r.y)
            }
            pildora.position(x: 412, y: 400)
        }
        .frame(width: 824, height: 824)
    }

    private var reflejos: [(y: CGFloat, ancho: CGFloat, dx: CGFloat, opacidad: Double)] {
        simple ? [(600, 380, 0, 0.95), (675, 240, 0, 0.75), (745, 120, 0, 0.5)]
               : [(582, 430, 0, 0.95), (624, 330, 22, 0.85), (666, 260, -18, 0.7), (708, 170, 14, 0.55), (748, 90, -4, 0.4)]
    }

    private var pildora: some View {
        ZStack {
            Capsule().fill(LinearGradient(colors: [c(0x1C1B22), .black], startPoint: .top, endPoint: .bottom))
            Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                                   lineWidth: simple ? 0 : 4)
            HStack {
                Circle().fill(AngularGradient(colors: [c(0xFF5F8F), c(0xFFB84D), c(0x7C5CFF), c(0xFF5F8F)], center: .center))
                    .frame(width: 104, height: 104)
                    .overlay { if !simple { Circle().fill(.black).frame(width: 30, height: 30) } }
                Spacer()
                HStack(spacing: simple ? 20 : 15) {
                    ForEach(simple ? [58, 104, 72] : [44, 98, 66, 34], id: \.self) { alto in
                        Capsule().fill(LinearGradient(colors: [c(0xFFC15E), c(0xFF4F87)], startPoint: .top, endPoint: .bottom))
                            .frame(width: simple ? 26 : 18, height: CGFloat(alto))
                    }
                }
            }
            .padding(.leading, 38).padding(.trailing, 56)
        }
        .frame(width: 600, height: 180)
        .shadow(color: c(0x12062E, 0.55), radius: 26, y: 18)
    }
}

struct IconoMac: View {
    var simple: Bool
    var body: some View {
        Dibujo(simple: simple)
            .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 3))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 10)
            .frame(width: 1024, height: 1024)
    }
}

struct IconoWindows: View {
    var simple: Bool
    var body: some View { Dibujo(simple: simple).clipShape(RoundedRectangle(cornerRadius: 170, style: .continuous)) }
}

@MainActor func guardar(_ vista: some View, base: CGFloat, lado: Int, en ruta: String) throws {
    let r = ImageRenderer(content: vista)
    r.scale = CGFloat(lado) / base
    guard let imagen = r.cgImage, let png = NSBitmapImageRep(cgImage: imagen).representation(using: .png, properties: [:]) else {
        fatalError("No se pudo dibujar \(ruta)")
    }
    try png.write(to: URL(fileURLWithPath: ruta))
}

let salida = CommandLine.arguments.dropFirst().first ?? "."
try MainActor.assumeIsolated {
    for lado in [16, 32, 64, 128, 256, 512, 1024] {
        try guardar(IconoMac(simple: lado <= 64), base: 1024, lado: lado, en: "\(salida)/icono-mac-\(lado).png")
    }
    for lado in [16, 24, 32, 48, 64, 128, 256] {
        try guardar(IconoWindows(simple: lado <= 64), base: 824, lado: lado, en: "\(salida)/icono-win-\(lado).png")
    }
}
