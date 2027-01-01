// Vista expandida: cabecera con pestañas a ambos lados de la muesca y el contenido debajo.
import SwiftUI
import EventKit

struct VistaExpandida: View {
    @ObservedObject var modelo: ModeloNotch

    var body: some View {
        VStack(spacing: 8) {
            cabecera
            Group {
                switch modelo.pestana {
                case .inicio: VistaInicio(modelo: modelo)
                case .agentes: VistaAgentes(agentes: modelo.agentes)
                case .calendario: VistaCalendario(calendario: modelo.calendario)
                case .recordatorios: VistaRecordatorios(calendario: modelo.calendario)
                case .temporizador: VistaTemporizador(temporizador: modelo.temporizador)
                case .bandeja: VistaBandeja(bandeja: modelo.bandeja)
                case .portapapeles: VistaPortapapeles(portapapeles: modelo.portapapeles)
                case .notas: NotesPanel(notes: modelo.notas).padding(.horizontal, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
            .id(modelo.pestana)
        }
        .padding(.horizontal, modelo.flotante ? 14 : 6)
        .padding(.top, modelo.flotante ? 8 : 0)
        .padding(.bottom, modelo.flotante ? 16 : 14)
    }

    private var cabecera: some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(modelo.pestanasVisibles) { p in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { modelo.pestana = p }
                    } label: {
                        Image(systemName: p.icono)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 26, height: 22)
                            .background(Capsule().fill(.primary.opacity(modelo.pestana == p ? 0.18 : 0)))
                            .foregroundStyle(.primary.opacity(modelo.pestana == p ? 1 : 0.55))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(p.titulo)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: modelo.flotante ? 12 : modelo.geometria.anchoMuesca)

            HStack(spacing: 8) {
                if modelo.bateria.tieneBateria {
                    HStack(spacing: 3) {
                        Text("\(modelo.bateria.nivel) %").font(.system(size: 11, weight: .medium).monospacedDigit())
                        Image(systemName: modelo.bateria.simbolo)
                            .foregroundStyle(modelo.bateria.nivel <= 20 && !modelo.bateria.conectado ? .red : .primary)
                    }
                    .foregroundStyle(.primary.opacity(0.8))
                }
                BotonIsla(icono: "gearshape.fill", tamano: 11) { modelo.contraer(); modelo.abrirAjustes() }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: modelo.altoCabecera)
    }
}

// MARK: - Inicio

struct VistaInicio: View {
    @ObservedObject var modelo: ModeloNotch

    var body: some View {
        HStack(spacing: 10) {
            Tarjeta { VistaReproductor(multimedia: modelo.multimedia) }
                .frame(width: modelo.tamanoExpandido.width * 0.53)
            Tarjeta { VistaResumenAgenda(calendario: modelo.calendario) }
        }
    }
}

struct VistaReproductor: View {
    @ObservedObject var multimedia: ServicioMultimedia

    var body: some View {
        if let pista = multimedia.pista {
            HStack(spacing: 12) {
                Caratula(imagen: multimedia.imagen, lado: 92, radio: 14)
                    .onTapGesture { multimedia.abrirReproductor() }
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 3)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(pista.titulo).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Ecualizador(activo: multimedia.reproduciendo, color: .pink).frame(width: 16, height: 12)
                    }
                    Text([pista.artista, multimedia.nombreApp].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.6)).lineLimit(1)
                    BarraProgreso(multimedia: multimedia).padding(.top, 4)
                    HStack(spacing: 18) {
                        BotonIsla(icono: "backward.fill", tamano: 13) { multimedia.anterior() }
                        BotonIsla(icono: multimedia.reproduciendo ? "pause.fill" : "play.fill", tamano: 18) {
                            multimedia.alternarReproduccion()
                        }
                        BotonIsla(icono: "forward.fill", tamano: 13) { multimedia.siguiente() }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        } else {
            VistaVacia(icono: "music.note", texto: "Nada sonando",
                       detalle: multimedia.fuente == .appleScript ? "Reproduce algo en Música o Spotify"
                                                                   : "Reproduce algo en cualquier app")
        }
    }
}

struct BarraProgreso: View {
    @ObservedObject var multimedia: ServicioMultimedia

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { contexto in
            let duracion = max(multimedia.pista?.duracion ?? 1, 1)
            let posicion = multimedia.posicion(en: contexto.date)
            VStack(spacing: 3) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.2))
                        Capsule().fill(.primary).frame(width: geo.size.width * posicion / duracion)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { valor in
                        let fraccion = min(max(valor.location.x / geo.size.width, 0), 1)
                        multimedia.buscar(a: fraccion * duracion)
                    })
                }
                .frame(height: 5)
                HStack {
                    Text(formatearDuracion(posicion))
                    Spacer()
                    Text("-" + formatearDuracion(duracion - posicion))
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary.opacity(0.5))
            }
        }
    }
}

struct VistaResumenAgenda: View {
    @ObservedObject var calendario: ServicioCalendario

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(primeraMayuscula(formatoDia.string(from: Date())))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.55))

            if let evento = calendario.proximoEvento {
                FilaEvento(evento: evento, calendario: calendario, compacta: true)
            } else if calendario.accesoEventos {
                Label("Sin más eventos hoy", systemImage: "calendar.badge.checkmark")
                    .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.6))
            } else {
                Button("Permitir acceso al calendario") { Task { await calendario.solicitarAcceso() } }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.cyan)
            }

            if Ajuste.bool(Ajuste.mostrarRecordatorios) {
                Divider().overlay(.primary.opacity(0.1))
                ForEach(calendario.recordatorios.prefix(2), id: \.calendarItemIdentifier) { r in
                    FilaRecordatorio(recordatorio: r, calendario: calendario)
                }
                if calendario.recordatorios.isEmpty && calendario.accesoRecordatorios {
                    Text("Nada pendiente ✨").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Calendario

struct VistaCalendario: View {
    @ObservedObject var calendario: ServicioCalendario

    var body: some View {
        if !calendario.accesoEventos {
            VistaVacia(icono: "calendar.badge.exclamationmark", texto: "Sin acceso al calendario",
                       detalle: "Púlsame para permitirlo")
                .contentShape(.rect)
                .onTapGesture { Task { await calendario.solicitarAcceso() } }
        } else if calendario.eventos.isEmpty {
            VistaVacia(icono: "calendar", texto: "No hay eventos próximos")
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    seccion("Hoy", calendario.eventosDeHoy)
                    seccion("Mañana", calendario.eventosDeManana)
                }
                .padding(.horizontal, 8)
            }
        }
    }

    @ViewBuilder
    private func seccion(_ titulo: String, _ eventos: [EKEvent]) -> some View {
        if !eventos.isEmpty {
            Text(titulo.uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.primary.opacity(0.45))
                .padding(.top, 4)
            ForEach(eventos, id: \.calendarItemExternalIdentifier) { e in
                FilaEvento(evento: e, calendario: calendario, compacta: false)
            }
        }
    }
}

struct FilaEvento: View {
    let evento: EKEvent
    let calendario: ServicioCalendario
    var compacta: Bool

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(nsColor: evento.calendar.color))
                .frame(width: 4, height: compacta ? 34 : 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(evento.title ?? "Sin título").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(horario).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.6)).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let enlace = calendario.enlaceReunion(evento) {
                Button {
                    NSWorkspace.shared.open(enlace)
                } label: {
                    Label("Unirse", systemImage: "video.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(.green))
                }
                .buttonStyle(.plain)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { calendario.abrirEnCalendario(evento) }
    }

    private var horario: String {
        if evento.isAllDay { return "Todo el día" }
        let rango = "\(formatoHora.string(from: evento.startDate)) – \(formatoHora.string(from: evento.endDate))"
        return evento.startDate > Date() ? "\(rango) · \(textoRelativo(hasta: evento.startDate))" : "\(rango) · ahora"
    }
}

// MARK: - Recordatorios

struct VistaRecordatorios: View {
    @ObservedObject var calendario: ServicioCalendario
    @State private var nuevo = ""

    var body: some View {
        VStack(spacing: 6) {
            if !calendario.accesoRecordatorios {
                VistaVacia(icono: "checklist", texto: "Sin acceso a Recordatorios",
                           detalle: "Púlsame para permitirlo")
                    .contentShape(.rect)
                    .onTapGesture { Task { await calendario.solicitarAcceso() } }
            } else {
                HStack {
                    Image(systemName: "plus.circle.fill").foregroundStyle(.orange)
                    TextField("Nuevo recordatorio para hoy", text: $nuevo)
                        .textFieldStyle(.plain)
                        .onSubmit { calendario.crearRecordatorio(nuevo); nuevo = "" }
                }
                .font(.system(size: 13))
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.08)))

                if calendario.recordatorios.isEmpty {
                    VistaVacia(icono: "checkmark.seal", texto: "Todo hecho")
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(calendario.recordatorios, id: \.calendarItemIdentifier) { r in
                                FilaRecordatorio(recordatorio: r, calendario: calendario)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
    }
}

struct FilaRecordatorio: View {
    let recordatorio: EKReminder
    let calendario: ServicioCalendario
    @State private var hecho = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation { hecho = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { calendario.completar(recordatorio) }
            } label: {
                Image(systemName: hecho ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(Color(nsColor: recordatorio.calendar.color))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(recordatorio.title ?? "").font(.system(size: 12, weight: .medium)).lineLimit(1)
                    .strikethrough(hecho)
                if let vence = recordatorio.dueDateComponents?.date {
                    Text(textoVencimiento(vence))
                        .font(.system(size: 10))
                        .foregroundStyle(vence < Calendar.current.startOfDay(for: Date()) ? .red : .primary.opacity(0.5))
                }
            }
        }
        .opacity(hecho ? 0.5 : 1)
    }

    private func textoVencimiento(_ fecha: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(fecha) { return "Hoy" }
        if cal.isDateInTomorrow(fecha) { return "Mañana" }
        if cal.isDateInYesterday(fecha) { return "Ayer" }
        return formatoFecha("dMMM").string(from: fecha)
    }
}

// MARK: - Temporizador

struct VistaTemporizador: View {
    @ObservedObject var temporizador: ServicioTemporizador

    var body: some View {
        HStack(spacing: 24) {
            TimelineView(.periodic(from: .now, by: 0.25)) { contexto in
                ZStack {
                    Circle().stroke(.primary.opacity(0.12), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: temporizador.activo ? 1 - temporizador.progreso(en: contexto.date) : 0)
                        .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 2) {
                        Text(temporizador.activo ? formatearDuracion(temporizador.restante(en: contexto.date)) : "0:00")
                            .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        Text(etiqueta).font(.system(size: 10)).foregroundStyle(.primary.opacity(0.55))
                    }
                }
                .frame(width: 130, height: 130)
            }

            VStack(alignment: .leading, spacing: 10) {
                if temporizador.activo {
                    HStack(spacing: 10) {
                        BotonIsla(icono: temporizador.enPausa ? "play.fill" : "pause.fill", tamano: 16) {
                            temporizador.enPausa ? temporizador.reanudar() : temporizador.pausar()
                        }
                        BotonIsla(icono: "stop.fill", tamano: 16) { temporizador.detener() }
                        Button("+1 min") { temporizador.sumar(minutos: 1) }.buttonStyle(.plain)
                        Button("+5 min") { temporizador.sumar(minutos: 5) }.buttonStyle(.plain)
                    }
                } else {
                    Text("Temporizador rápido").font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.6))
                    HStack(spacing: 8) {
                        ForEach([1, 5, 10, 15, 30], id: \.self) { m in
                            Button("\(m) min") { temporizador.iniciar(minutos: Double(m)) }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(.primary.opacity(0.1)))
                        }
                    }
                    Button {
                        temporizador.iniciarPomodoro()
                    } label: {
                        Label("Empezar Pomodoro (25 + 5)", systemImage: "brain.head.profile")
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(.orange.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                }
                if temporizador.pomodorosCompletados > 0 {
                    Text("🍅 × \(temporizador.pomodorosCompletados) hoy").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.6))
                }
            }
            .font(.system(size: 12, weight: .medium))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var color: Color { temporizador.modo == .pomodoroDescanso ? .green : .orange }
    private var etiqueta: String {
        switch temporizador.modo {
        case .libre: temporizador.enPausa ? "En pausa" : "Temporizador"
        case .pomodoroTrabajo: temporizador.enPausa ? "En pausa" : "Concentración"
        case .pomodoroDescanso: "Descanso"
        }
    }
}

// MARK: - Bandeja

struct VistaBandeja: View {
    @ObservedObject var bandeja: BandejaArchivos
    /// En la barra AirDrop es un widget aparte.
    var conAirDrop = true

    var body: some View {
        if bandeja.archivos.isEmpty {
            VistaVacia(icono: "tray.and.arrow.down.fill", texto: "Arrastra archivos aquí",
                       detalle: "Guárdalos un momento y arrástralos luego a donde quieras")
                .background(RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1.5, dash: [6])))
                .padding(.horizontal, 8)
        } else {
            VStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(bandeja.archivos, id: \.self) { url in
                            VStack(spacing: 4) {
                                Image(nsImage: bandeja.icono(de: url)).resizable().frame(width: 54, height: 54)
                                Text(url.lastPathComponent).font(.system(size: 10)).lineLimit(2)
                                    .multilineTextAlignment(.center).frame(width: 80)
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.06)))
                            .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                            .onTapGesture(count: 2) { bandeja.abrir(url) }
                            .contextMenu {
                                Button("Abrir") { bandeja.abrir(url) }
                                Button("Mostrar en Finder") { bandeja.mostrarEnFinder(url) }
                                Button("Quitar de la bandeja") { bandeja.quitar(url) }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
                HStack {
                    Text("\(bandeja.archivos.count) archivo\(bandeja.archivos.count == 1 ? "" : "s")")
                        .foregroundStyle(.primary.opacity(0.5))
                    Spacer()
                    if conAirDrop {
                        Button { bandeja.compartirPorAirDrop() } label: { Label("AirDrop", systemImage: "airplayaudio") }
                            .buttonStyle(.plain)
                    }
                    Button { bandeja.vaciar() } label: { Label("Vaciar", systemImage: "trash") }
                        .buttonStyle(.plain)
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10)
            }
        }
    }
}

// MARK: - Portapapeles

struct VistaPortapapeles: View {
    @ObservedObject var portapapeles: ServicioPortapapeles
    var busqueda = ""
    @State private var copiado: UUID?

    private var elementos: [Recorte] {
        busqueda.isEmpty ? portapapeles.elementos : portapapeles.elementos.filter { $0.titulo.localizedStandardContains(busqueda) }
    }

    var body: some View {
        if elementos.isEmpty {
            VistaVacia(icono: "doc.on.clipboard", texto: busqueda.isEmpty ? "Aún no has copiado nada" : "Nada coincide",
                       detalle: busqueda.isEmpty ? "Lo que copies aparecerá aquí" : nil)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(elementos) { recorte in
                        HStack {
                            contenido(recorte)
                            Spacer()
                            Image(systemName: copiado == recorte.id ? "checkmark" : "doc.on.doc")
                                .foregroundStyle(copiado == recorte.id ? .green : .primary.opacity(0.4))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.06)))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            portapapeles.copiar(recorte)
                            copiado = recorte.id
                        }
                        .contextMenu { Button("Quitar del historial") { portapapeles.quitar(recorte) } }
                    }
                }
                .padding(.horizontal, 8)
            }
        }
    }

    @ViewBuilder private func contenido(_ recorte: Recorte) -> some View {
        if recorte.imagen != nil {
            if let mini = portapapeles.miniatura(de: recorte) {
                Image(nsImage: mini).resizable().scaledToFit().frame(maxWidth: 200, maxHeight: 64, alignment: .leading)
                    .clipShape(.rect(cornerRadius: 5))
                    .accessibilityLabel("Imagen")
            } else {
                Label("Imagen", systemImage: "photo").font(.system(size: 12))
            }
        } else if let ruta = recorte.rutas.first {
            HStack(spacing: 6) {
                Image(nsImage: FileIcons.icon(at: ruta)).resizable().frame(width: 18, height: 18)
                Text(recorte.titulo).font(.system(size: 12)).lineLimit(1)
            }
        } else {
            Text(recorte.texto.prefix(300).replacingOccurrences(of: "\n", with: " ⏎ ")).font(.system(size: 12)).lineLimit(1)
        }
    }
}
