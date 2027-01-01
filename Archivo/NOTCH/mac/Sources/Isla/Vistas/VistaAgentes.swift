// Pestaña «Agentes» e indicador compacto: qué están haciendo Claude Code y Codex.
import SwiftUI

extension Agente {
    var color: Color { self == .claude ? Color(red: 0.87, green: 0.49, blue: 0.35) : Color(red: 0.36, green: 0.80, blue: 0.68) }
    var icono: String { self == .claude ? "sparkle" : "chevron.left.forwardslash.chevron.right" }
}

/// Anillo que gira mientras trabaja, con el número de sesiones si hay varias.
/// Si alguna necesita respuesta, una mano amarilla.
struct IndicadorAgentes: View {
    @ObservedObject var agentes: ServicioAgentes

    var body: some View {
        if !agentes.esperando.isEmpty {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.yellow)
        } else if let primera = agentes.trabajando.first {
            AnilloGiratorio(color: primera.agente.color) {
                if agentes.trabajando.count > 1 {
                    Text("\(agentes.trabajando.count)").font(.system(size: 11, weight: .bold, design: .rounded))
                } else {
                    Image(systemName: primera.agente.icono).font(.system(size: 8, weight: .bold))
                }
            }
            .frame(width: 22, height: 22)
        }
    }
}

struct AnilloGiratorio<Centro: View>: View {
    var color: Color
    @ViewBuilder var centro: Centro

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { contexto in
            let giro = contexto.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            ZStack {
                Circle().stroke(color.opacity(0.25), lineWidth: 2)
                Circle().trim(from: 0, to: 0.3)
                    .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(giro * 360))
                centro.foregroundStyle(color)
            }
            .padding(1)
        }
    }
}

struct VistaAgentes: View {
    @ObservedObject var agentes: ServicioAgentes
    /// Sesión desplegada; si no se elige ninguna, la primera que esté activa.
    @State private var elegida: String?

    var body: some View {
        if agentes.sesiones.isEmpty {
            VistaVacia(icono: "sparkles", texto: "Ningún agente abierto",
                       detalle: "Abre Claude Code o Codex y aparecerá aquí")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(resumen)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                    .padding(.horizontal, 10)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(agentes.sesiones) { s in
                            FilaAgente(sesion: s, desplegada: s.id == desplegada) {
                                withAnimation(.easeInOut(duration: 0.2)) { elegida = s.id == desplegada ? "" : s.id }
                            } abrir: { agentes.abrir(s) }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private var desplegada: String? { elegida ?? agentes.activas.first?.id }

    private var resumen: String {
        var partes: [String] = []
        if !agentes.esperando.isEmpty { partes.append("\(agentes.esperando.count) esperando respuesta") }
        if !agentes.trabajando.isEmpty { partes.append("\(agentes.trabajando.count) trabajando") }
        if partes.isEmpty { return "Todo terminado" }
        partes.append("\(formatearTokens(agentes.tokensEnCurso)) tokens generados")
        return partes.joined(separator: " · ")
    }
}

struct FilaAgente: View {
    let sesion: SesionAgente
    let desplegada: Bool
    let alternar: () -> Void
    let abrir: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                icono.frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(sesion.titulo).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(subtitulo).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) {
                    estado.font(.system(size: 11, weight: .semibold))
                    if sesion.tokensContexto > 0 {
                        Text(textoTokens)
                            .font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                            .help("Tokens generados en este turno · tokens que ocupa la conversación")
                    }
                }
                if sesion.esAppClaude {
                    BotonIsla(icono: "arrow.up.forward.app", tamano: 11, accion: abrir).help("Abrir Claude")
                }
            }
            if desplegada, !sesion.tareas.isEmpty { listaTareas }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(.white.opacity(sesion.estado == .libre ? 0.04 : 0.08)))
        .contentShape(Rectangle())
        .onTapGesture(perform: alternar)
    }

    @ViewBuilder private var icono: some View {
        switch sesion.estado {
        case .trabajando:
            AnilloGiratorio(color: sesion.agente.color) {
                Image(systemName: sesion.agente.icono).font(.system(size: 9, weight: .bold))
            }
        case .esperando:
            Image(systemName: "hand.raised.fill").font(.system(size: 15)).foregroundStyle(.yellow)
        case .libre:
            Image(systemName: sesion.agente.icono).font(.system(size: 11, weight: .bold))
                .foregroundStyle(sesion.agente.color.opacity(0.7))
        }
    }

    private var subtitulo: String {
        if sesion.estado != .libre, let actual = sesion.tareaActual {
            return "\(min(sesion.tareasHechas + 1, sesion.tareas.count)) de \(sesion.tareas.count) · \(actual)"
        }
        return [sesion.agente.nombre, sesion.proyecto == sesion.titulo ? "" : sesion.proyecto, sesion.modelo]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var estado: some View {
        switch sesion.estado {
        case .trabajando:
            TimelineView(.periodic(from: .now, by: 1)) { contexto in
                Text(sesion.inicioTurno.map { formatearDuracion(max(0, contexto.date.timeIntervalSince($0))) } ?? "Trabajando")
                    .monospacedDigit().foregroundStyle(sesion.agente.color)
            }
        case .esperando:
            Text("Te necesita").foregroundStyle(.yellow)
        case .libre:
            Text(hace(sesion.ultimaActividad)).foregroundStyle(.white.opacity(0.45))
        }
    }

    private var textoTokens: String {
        let contexto = "\(formatearTokens(sesion.tokensContexto)) contexto"
        guard sesion.tokensTurno > 0 else { return contexto }
        return "\(sesion.recuentoParcial ? "+" : "")\(formatearTokens(sesion.tokensTurno)) generados · \(contexto)"
    }

    private var listaTareas: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(sesion.tareas.enumerated()), id: \.offset) { _, t in
                HStack(spacing: 7) {
                    Image(systemName: t.estado == .hecha ? "checkmark.circle.fill" : t.estado == .enCurso ? "circle.dotted" : "circle")
                        .font(.system(size: 11))
                        .foregroundStyle(t.estado == .pendiente ? .white.opacity(0.35) : sesion.agente.color)
                    Text(t.texto).font(.system(size: 11, weight: t.estado == .enCurso ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(t.estado == .enCurso ? 1 : 0.55))
                        .lineLimit(1)
                }
            }
        }
        .padding(.leading, 34)
    }

    private func hace(_ fecha: Date) -> String {
        let minutos = max(0, Int(Date().timeIntervalSince(fecha) / 60))
        if minutos < 1 { return "Terminado ahora" }
        if minutos < 60 { return "hace \(minutos) min" }
        if minutos < 48 * 60 { return "hace \(minutos / 60) h" }
        return "hace \(minutos / 1440) días"
    }
}
