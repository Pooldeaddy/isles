// Vista compacta: contenido a izquierda y derecha de la muesca física.
import SwiftUI

struct VistaCompacta: View {
    @ObservedObject var modelo: ModeloNotch

    var body: some View {
        HStack(spacing: 0) {
            izquierda
                .frame(width: ModeloNotch.anchoAla - 10, alignment: .leading)
            Spacer(minLength: modelo.huecoCentral)   // hueco de la cámara (o aire en modo flotante)
            derecha
                .frame(width: ModeloNotch.anchoAla - 10, alignment: .trailing)
        }
        .frame(height: modelo.altoFila)
        .padding(.horizontal, modelo.flotante ? 8 : 4)
    }

    @ViewBuilder private var izquierda: some View {
        switch modelo.actividad {
        case .multimedia:
            Caratula(imagen: modelo.multimedia.imagen, lado: 24, radio: 7)
        case .agentes:
            // Si además suena música, la carátula se queda a la izquierda y el agente pasa a la derecha.
            if modelo.sonando {
                Caratula(imagen: modelo.multimedia.imagen, lado: 24, radio: 7)
            } else {
                IndicadorAgentes(agentes: modelo.agentes)
            }
        case .temporizador:
            Image(systemName: modelo.temporizador.modo == .libre ? "timer" : "brain.head.profile")
                .foregroundStyle(.orange)
                .font(.system(size: 14, weight: .semibold))
        case .reunion:
            Image(systemName: "calendar")
                .foregroundStyle(.cyan)
                .font(.system(size: 14, weight: .semibold))
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private var derecha: some View {
        switch modelo.actividad {
        case .multimedia:
            Ecualizador(activo: modelo.multimedia.reproduciendo, color: .pink)
                .frame(width: 20, height: 14)
        case .agentes:
            if modelo.sonando {
                IndicadorAgentes(agentes: modelo.agentes)
            } else {
                Text(formatearTokens(modelo.agentes.tokensEnCurso))
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .contentTransition(.numericText())
            }
        case .temporizador:
            TimelineView(.periodic(from: .now, by: 0.5)) { contexto in
                Text(formatearDuracion(modelo.temporizador.restante(en: contexto.date)))
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.orange)
            }
        case .reunion:
            if let evento = modelo.calendario.eventoInminente(minutos: Ajuste.entero(Ajuste.minutosAvisoEvento)) {
                TimelineView(.periodic(from: .now, by: 15)) { contexto in
                    Text(textoRelativo(hasta: evento.startDate, desde: contexto.date))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.cyan)
                }
            }
        case nil:
            EmptyView()
        }
    }
}

/// Notificación temporal: fila superior (icono y valor) + título y detalle debajo.
struct VistaAviso: View {
    let aviso: AvisoTemporal
    let altoFila: CGFloat

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                if let imagen = aviso.imagen {
                    Caratula(imagen: imagen, lado: 28, radio: 8)
                } else {
                    Image(systemName: aviso.icono)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(aviso.color)
                }
                Spacer()
                if let valor = aviso.valor {
                    Text(valor)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(aviso.color)
                } else if aviso.imagen != nil {
                    Ecualizador(activo: true, color: aviso.color).frame(width: 20, height: 14)
                }
            }
            .frame(height: altoFila)
            .padding(.horizontal, 14)

            VStack(spacing: 1) {
                Text(aviso.titulo)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(aviso.detalle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
        }
    }
}
