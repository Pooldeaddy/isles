// Piezas reutilizables y utilidades de formato (todo en español).
import SwiftUI

let localeEspanol = Locale(identifier: "es_ES")

func formatoFecha(_ plantilla: String) -> DateFormatter {
    let f = DateFormatter()
    f.locale = localeEspanol
    f.setLocalizedDateFormatFromTemplate(plantilla)
    return f
}

let formatoHora = formatoFecha("HH:mm")
let formatoDia = formatoFecha("EEEEdMMMM")      // «sábado, 19 de diciembre»

/// «sábado, 19 de diciembre» → «Sábado, 19 de diciembre»
func primeraMayuscula(_ texto: String) -> String {
    texto.prefix(1).uppercased(with: localeEspanol) + texto.dropFirst()
}

/// «ahora», «en 5 min», «en 1 h 20 min», «hace 3 min»
func textoRelativo(hasta fecha: Date, desde ahora: Date = Date()) -> String {
    let minutos = Int((fecha.timeIntervalSince(ahora) / 60).rounded())
    if minutos == 0 { return "ahora" }
    if minutos < 0 { return "hace \(-minutos) min" }
    if minutos < 60 { return "en \(minutos) min" }
    let h = minutos / 60, m = minutos % 60
    return m == 0 ? "en \(h) h" : "en \(h) h \(m) min"
}

struct Caratula: View {
    let imagen: NSImage?
    var lado: CGFloat
    var radio: CGFloat = 10

    var body: some View {
        Group {
            if let imagen {
                Image(nsImage: imagen).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: lado * 0.45, weight: .bold))
                }
            }
        }
        .frame(width: lado, height: lado)
        .clipShape(RoundedRectangle(cornerRadius: radio, style: .continuous))
    }
}

/// Barras animadas tipo ecualizador.
struct Ecualizador: View {
    var activo: Bool
    var color: Color
    private let fases: [Double] = [0, 1.7, 0.8, 2.4]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !activo)) { contexto in
            let t = contexto.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                HStack(alignment: .center, spacing: geo.size.width * 0.12) {
                    ForEach(fases.indices, id: \.self) { i in
                        let nivel = activo ? 0.3 + 0.7 * abs(sin(t * (3 + Double(i) * 0.9) + fases[i])) : 0.2
                        Capsule()
                            .fill(color.gradient)
                            .frame(height: geo.size.height * nivel)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}

struct VistaVacia: View {
    let icono: String
    let texto: String
    var detalle: String? = nil

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icono).font(.system(size: 22)).foregroundStyle(.white.opacity(0.4))
            Text(texto).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            if let detalle {
                Text(detalle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Botón redondo sin bordes para la isla.
struct BotonIsla: View {
    let icono: String
    var tamano: CGFloat = 16
    var accion: () -> Void
    @State private var encima = false

    var body: some View {
        Button(action: accion) {
            Image(systemName: icono)
                .font(.system(size: tamano, weight: .semibold))
                .frame(width: tamano * 2, height: tamano * 2)
                .background(Circle().fill(.white.opacity(encima ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { encima = $0 }
    }
}

struct Tarjeta<Contenido: View>: View {
    @ViewBuilder var contenido: Contenido
    var body: some View {
        contenido
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.06)))
    }
}
