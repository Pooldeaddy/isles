// Vista raíz: dibuja la isla negra (píldora flotante o muesca) y elige el contenido según el estado.
import SwiftUI
import UniformTypeIdentifiers

struct VistaNotch: View {
    @ObservedObject var modelo: ModeloNotch

    var body: some View {
        let tamano = modelo.tamano
        let radios = modelo.radios

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                fondo(FormaIsla(flotante: modelo.flotante, radioSuperior: radios.superior, radioInferior: radios.inferior))
                    .overlay {
                        // Filo sutil para que la píldora flotante se distinga sobre fondos oscuros.
                        if modelo.flotante {
                            FormaIsla(flotante: true, radioSuperior: radios.superior, radioInferior: radios.inferior)
                                .stroke(.primary.opacity(0.09), lineWidth: 1)
                        }
                    }
                    .overlay {
                        if modelo.soltandoArchivos {
                            FormaIsla(flotante: modelo.flotante, radioSuperior: radios.superior, radioInferior: radios.inferior)
                                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                        }
                    }

                contenido
                    .padding(.horizontal, modelo.flotante ? 6 : radios.superior)
                    .frame(width: tamano.width, height: tamano.height, alignment: .top)
            }
            .frame(width: tamano.width, height: tamano.height)
            // Todo se compone y se recorta junto: nada asoma fuera de la forma mientras cambia de tamaño.
            .compositingGroup()
            .clipShape(FormaIsla(flotante: modelo.flotante, radioSuperior: radios.superior, radioInferior: radios.inferior))
            .shadow(color: .black.opacity(sombra), radius: modelo.estado == .expandido ? 18 : 10, y: modelo.flotante ? 5 : 6)
            .opacity(modelo.ocultaEnReposo ? 0 : 1)
            .scaleEffect(modelo.ocultaEnReposo ? 0.6 : 1, anchor: .top)
            .contentShape(FormaIsla(flotante: modelo.flotante, radioSuperior: radios.superior, radioInferior: radios.inferior))
            .onTapGesture {
                modelo.pulsar()
            }
            .onDrop(of: [.fileURL], isTargeted: $modelo.soltandoArchivos) { proveedores in
                recibir(proveedores)
                return true
            }
            .offset(x: modelo.desplazamientoIsla)
            .padding(.top, modelo.margenSuperior)

            Spacer(minLength: 0)
        }
        .frame(width: modelo.tamanoPanel.width, height: modelo.tamanoPanel.height, alignment: .top)
        .animation(modelo.animacion, value: modelo.estado)
        .animation(modelo.animacion, value: modelo.aviso)
        .foregroundStyle(.white)
    }

    /// Negro, como la muesca de verdad, o Liquid Glass.
    @ViewBuilder
    private func fondo(_ forma: FormaIsla) -> some View {
        if Ajuste.texto(Ajuste.materialNotch) == "cristal" {
            Color.clear.glassEffect(.regular, in: forma)
        } else {
            forma.fill(.black)
        }
    }

    private var sombra: Double {
        if modelo.estado == .expandido { return 0.55 }
        return modelo.flotante ? 0.35 : 0
    }

    @ViewBuilder
    private var contenido: some View {
        switch modelo.estado {
        case .cerrado:
            Color.clear
        case .compacto:
            VistaCompacta(modelo: modelo)
                .transition(transicion(escala: 0.9))
        case .aviso:
            if let aviso = modelo.aviso {
                VistaAviso(aviso: aviso, altoFila: modelo.altoFilaAviso)
                    .transition(transicion(escala: 0.85))
                    .id(aviso.id)
            }
        case .expandido:
            // Tamaño fijo: al cerrar no se recoloca, simplemente se desvanece bajo el recorte.
            VistaExpandida(modelo: modelo)
                .frame(width: modelo.tamanoExpandido.width - 2 * (modelo.flotante ? 6 : radiosExpandida),
                       height: modelo.tamanoExpandido.height)
                .transition(transicion(escala: 0.92))
        }
    }

    private let radiosExpandida: CGFloat = 16

    /// Entra creciendo; sale con un fundido más rápido que el encogimiento de la isla.
    private func transicion(escala: CGFloat) -> AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .scale(scale: escala, anchor: .top)),
                    removal: .opacity.animation(.easeOut(duration: 0.1)))
    }

    private func recibir(_ proveedores: [NSItemProvider]) {
        for proveedor in proveedores {
            _ = proveedor.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        modelo.bandeja.anadir([url])
                        modelo.expandir(pestana: .bandeja)
                    }
                }
            }
        }
    }
}
