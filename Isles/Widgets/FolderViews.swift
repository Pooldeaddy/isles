import SwiftUI

/// Una carpeta en la barra: la pila de lo primero que tiene, o su icono.
struct FolderFace: View {
    let path: String
    let options: FolderOptions
    @Environment(BarModel.self) private var model
    @Environment(\.metrics) private var metrics

    var body: some View {
        let files = options.showsContents ? Array(model.services.folders.contents(of: path).files(by: options.order).prefix(3)) : []
        if files.isEmpty {
            FileIconFace(path: path)
        } else {
            // Del primero al último llenan justo la altura de un icono.
            let side = metrics.art * 0.9, last = Double(files.count - 1)
            ZStack {
                ForEach(Array(files.enumerated().reversed()), id: \.element.id) { index, file in
                    FileThumbnail(file: file, side: side)
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                        .scaleEffect(1 - Double(index) * 0.1)
                        .offset(y: metrics.art * (0.025 * last - Double(index) * 0.095))
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .frame(width: metrics.slot, height: metrics.height)
            .animation(.snappy, value: files.map(\.id))
        }
    }
}

struct FileThumbnail: View {
    let file: FolderFile
    let side: CGFloat
    @State private var made: NSImage?

    var body: some View {
        let thumbnail = made ?? Thumbnails.cached(file)
        Image(nsImage: thumbnail ?? FileIcons.icon(at: file.url.path))
            .resizable()
            .scaledToFit()
            .clipShape(.rect(cornerRadius: thumbnail == nil ? 0 : side * 0.08))
            .overlay { if thumbnail != nil { RoundedRectangle(cornerRadius: side * 0.08).strokeBorder(.black.opacity(0.15), lineWidth: 0.5) } }
            .frame(width: side, height: side)
            .task(id: file) { made = await Thumbnails.image(for: file) }
    }
}

/// Lo que se despliega al pulsar una carpeta: un abanico, una cuadrícula o una lista.
struct FolderPopup: View {
    let item: ItemConfig
    let path: String
    /// Dónde está su icono y cuánto mide la ventana.
    let place: CGRect
    let space: CGSize
    let frames: HitFrames

    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config

    var body: some View {
        let contents = model.services.folders.contents(of: path)
        let options = item.folderOptions
        let files = contents.files(by: options.order)
        let room = (config.edge == .bottom ? place.minY : space.height - place.maxY) - 24
        Group {
            if !files.isEmpty, options.style == .fan || options.style == .automatic && files.count <= 9 {
                FolderFan(folder: contents.url, files: files, place: place, space: space, room: room, key: .panel(item.id), frames: frames)
            } else {
                FolderPanel(root: contents, options: options)
                    .modifier(Floating(size: size(count: files.count, isList: options.style == .list, room: room), place: place, space: space, key: .panel(item.id), frames: frames))
            }
        }
        // Si macOS no dejaba leerla, puede que ahora sí.
        .onAppear { if contents.state != .ready { contents.reload() } }
    }

    private func size(count: Int, isList: Bool, room: CGFloat) -> CGSize {
        if count == 0 { return CGSize(width: 340, height: min(220, room)) }
        if isList { return CGSize(width: 360, height: min(FolderPanel.chrome + CGFloat(min(count, 12)) * FolderPanel.row, room)) }
        // Con las barras de desplazamiento siempre a la vista hay que dejarles sitio.
        let scroller = NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let columns = min(max(Int((Double(count) * 1.6).squareRoot().rounded(.up)), 4), 7)
        let rows = min((count + columns - 1) / columns, 4)
        return CGSize(width: CGFloat(columns) * FolderPanel.cell.width + 32 + scroller, height: min(FolderPanel.chrome + CGFloat(rows) * FolderPanel.cell.height, room))
    }
}

// MARK: - Cuadrícula y lista

private struct FolderPanel: View {
    static let cell = CGSize(width: 96, height: 100)
    static let row: CGFloat = 38
    /// La cabecera y los márgenes.
    static let chrome: CGFloat = 78

    let root: FolderContents
    let options: FolderOptions
    /// Las carpetas en las que se ha ido entrando.
    @State private var trail: [FolderContents] = []
    @Environment(BarModel.self) private var model

    private var current: FolderContents { trail.last ?? root }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                if !trail.isEmpty {
                    Button("Volver", systemImage: "chevron.left") { trail.removeLast() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
                Text(FileManager.default.displayName(atPath: current.url.path)).font(.headline).lineLimit(1)
                Spacer()
                Button("Abrir en el Finder") {
                    model.open = nil
                    NSWorkspace.shared.open(current.url)
                }
            }
            .frame(height: 28)
            contents.id(current.url)
        }
        .padding(16)
    }

    @ViewBuilder private var contents: some View {
        let files = current.files(by: options.order)
        switch current.state {
        case .ready where !files.isEmpty:
            ScrollView {
                if options.style == .list {
                    LazyVStack(spacing: 0) { ForEach(files) { file in FileRow(file: file) { open(file) } } }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cell.width - 1), spacing: 0)], spacing: 0) {
                        ForEach(files) { file in FileCell(file: file) { open(file) } }
                    }
                }
            }
            .scrollIndicators(.automatic)
        case .ready: VistaVacia(icono: "folder", texto: "Está vacía")
        case .loading: ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .missing: VistaVacia(icono: "questionmark.folder", texto: "Ya no está donde estaba", detalle: "Quítala de la barra y añádela otra vez")
        case .denied:
            VStack(spacing: 8) {
                VistaVacia(icono: "lock", texto: "macOS no deja leerla", detalle: "Permítelo en Privacidad › Archivos y carpetas")
                Button("Abrir Ajustes del Sistema") {
                    model.open = nil
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                }
            }
        }
    }

    private func open(_ file: FolderFile) {
        if file.isFolder, !NSEvent.modifierFlags.contains(.command) {
            trail.append(FolderContents(url: file.url))
        } else {
            model.openFile(file)
        }
    }
}

private struct FileCell: View {
    let file: FolderFile
    let open: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            FileThumbnail(file: file, side: 54)
            Text(file.name).font(.system(size: 11)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center).truncationMode(.middle)
        }
        .padding(4)
        .frame(width: FolderPanel.cell.width, height: FolderPanel.cell.height)
        .modifier(Highlight())
        .modifier(FileActions(file: file, open: open))
    }
}

private struct FileRow: View {
    let file: FolderFile
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            FileThumbnail(file: file, side: 26)
            Text(file.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if file.isFolder { Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 6)
        .frame(height: FolderPanel.row)
        .modifier(Highlight())
        .modifier(FileActions(file: file, open: open))
    }
}

private struct Highlight: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background { if isHovered { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.1)) } }
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}

/// Lo que se puede hacer con un archivo, se vea como se vea.
private struct FileActions: ViewModifier {
    let file: FolderFile
    let open: () -> Void
    @Environment(BarModel.self) private var model

    func body(content: Content) -> some View {
        content
            .onTapGesture(perform: open)
            .onDrag { NSItemProvider(contentsOf: file.url) ?? NSItemProvider() }
            .contextMenu {
                Button("Abrir") { model.openFile(file) }
                Button("Mostrar en el Finder") { model.reveal(file) }
                Divider()
                Button("Trasladar a la Papelera") { NSWorkspace.shared.recycle([file.url]) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, open)
    }
}

// MARK: - Abanico

private extension EnvironmentValues {
    /// 0, todo recogido en el icono; 1, desplegado. Con rebote pasa un poco de 1.
    @Entry var unfolding = 1.0
}

/// Al abrirse cada archivo sale del icono, y al cerrarse vuelve a él.
private struct Unfolding: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(Unfold(progress: phase.isIdentity ? 1 : 0))
    }
}

/// Reparte el avance fotograma a fotograma: animar solo el paso de recogido a desplegado no llegaba a los archivos.
private struct Unfold: ViewModifier, Animatable {
    var progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .environment(\.unfolding, reduceMotion ? 1 : max(progress, 0))
            .opacity(min(max(progress / (reduceMotion ? 1 : 0.15), 0), 1))
    }
}

private struct FolderFan: View {
    let folder: URL
    let files: [FolderFile]
    let place: CGRect
    let space: CGSize
    let room: CGFloat
    let key: FrameKey
    let frames: HitFrames

    private static let step: CGFloat = 56
    private static let radius: CGFloat = 1700

    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config

    /// Las que caben, dejando sitio para la del Finder.
    private var shown: Int { min(files.count, max(1, min(Int(room / Self.step) - 1, 12))) }
    private var isBottom: Bool { config.edge == .bottom }
    /// Se curva hacia la derecha como en el Dock, salvo junto al borde de la pantalla.
    private var bend: CGFloat { place.midX + 180 < space.width ? 1 : -1 }
    private var hasNamesOnLeft: Bool { place.midX > 320 }

    var body: some View {
        let height = CGFloat(shown + 1) * Self.step + 12
        let reach = Self.radius - (Self.radius * Self.radius - height * height).squareRoot() + 40
        let left = place.midX - (hasNamesOnLeft ? 290 : 40) - (bend < 0 ? reach : 0)
        let right = place.midX + (hasNamesOnLeft ? 40 : 290) + (bend > 0 ? reach : 0)
        let area = CGRect(x: left, y: isBottom ? place.minY - height - 4 : place.maxY + 4, width: right - left, height: height)
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(.rect)
                .onTapGesture { model.open = nil }
            // Sin `GlassEffectContainer`: dibuja los cristales por su cuenta y no respeta ni la opacidad ni la escala.
            ZStack {
                ForEach(Array(files.prefix(shown).enumerated()), id: \.element.id) { index, file in
                    FanPiece(name: file.name, hasNameOnLeft: hasNamesOnLeft) {
                        // Solo gira la miniatura: el cristal de los nombres no sabe girar.
                        FileThumbnail(file: file, side: 46).rotationEffect(spot(index, in: area).angle)
                    }
                    .modifier(FileActions(file: file) { model.openFile(file) })
                    .modifier(Spread(spot: spot(index, in: area)))
                }
                FanPiece(name: files.count > shown ? "\(files.count - shown) más en el Finder" : "Abrir en el Finder",
                         hasNameOnLeft: hasNamesOnLeft) {
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 42, height: 42)
                        .modifier(IslandMaterial(shape: Circle(), config: config))
                        .frame(width: 46, height: 46)
                }
                .contentShape(.rect)
                .onTapGesture {
                    model.open = nil
                    NSWorkspace.shared.open(folder)
                }
                .accessibilityAddTraits(.isButton)
                .modifier(Spread(spot: spot(shown, in: area)))
            }
            .frame(width: area.width, height: area.height)
        }
        .frame(width: area.width, height: area.height)
        .reportFrame(key, to: frames)
        .position(x: area.midX, y: area.midY)
        // Lo último: un modificador de geometría por fuera la anula, y solo se ve un fundido.
        .transition(Unfolding())
    }

    struct Spot {
        let folded: CGPoint, open: CGPoint
        let angle: Angle
    }

    /// Sobre un arco muy abierto que nace en el icono.
    private func spot(_ index: Int, in area: CGRect) -> Spot {
        let rise = 6 + Self.step * (CGFloat(index) + 0.5)
        let shift = Self.radius - (Self.radius * Self.radius - rise * rise).squareRoot()
        let base = CGPoint(x: place.midX - area.minX, y: isBottom ? area.height : 0)
        return Spot(folded: CGPoint(x: base.x, y: base.y + (isBottom ? 1 : -1) * place.height / 2),
                    open: CGPoint(x: base.x + bend * shift, y: base.y + (isBottom ? -rise : rise)),
                    angle: .radians(asin(rise / Self.radius) * bend * (isBottom ? 1 : -1)))
    }
}

/// Una pieza del abanico: la miniatura, con el nombre a un lado sin moverla de su sitio.
private struct FanPiece<Picture: View>: View {
    let name: String
    let hasNameOnLeft: Bool
    @ViewBuilder let picture: Picture
    @Environment(\.barConfig) private var config
    @Environment(\.unfolding) private var unfolding
    @State private var isHovered = false

    var body: some View {
        picture
            .contentShape(.rect)
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            .scaleEffect(isHovered ? 1.12 : 1)
            .overlay(alignment: hasNameOnLeft ? .leading : .trailing) {
                Text(short)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .modifier(IslandMaterial(shape: Capsule(), config: config))
                    .contentShape(.capsule)
                    .fixedSize()
                    // Recogidos, los nombres se amontonarían unos sobre otros.
                    .opacity(min(max((unfolding - 0.45) / 0.4, 0), 1))
                    .alignmentGuide(.leading) { $0.width + 10 }
                    .alignmentGuide(.trailing) { _ in -10 }
            }
            .onHover { isHovered = $0 }
            .animation(.snappy(duration: 0.18), value: isHovered)
    }

    private var short: String { name.count > 34 ? "\(name.prefix(20))…\(name.suffix(12))" : name }
}

private struct Spread: ViewModifier {
    let spot: FolderFan.Spot
    @Environment(\.unfolding) private var unfolding

    func body(content: Content) -> some View {
        content
            .scaleEffect(0.6 + 0.4 * unfolding)
            .position(x: spot.folded.x + (spot.open.x - spot.folded.x) * unfolding, y: spot.folded.y + (spot.open.y - spot.folded.y) * unfolding)
    }
}

// MARK: - Opciones

/// Los mismos ajustes en el menú del botón derecho y en la ventana de Ajustes.
struct FolderPickers: View {
    @Binding var options: FolderOptions

    var body: some View {
        Picker("Desplegar como", selection: $options.style) {
            Text("Automático").tag(FolderOptions.Style.automatic)
            Text("Abanico").tag(FolderOptions.Style.fan)
            Text("Cuadrícula").tag(FolderOptions.Style.grid)
            Text("Lista").tag(FolderOptions.Style.list)
        }
        Picker("Ordenar por", selection: $options.order) {
            Text("Nombre").tag(FolderOptions.Order.name)
            Text("Fecha en que se añadió").tag(FolderOptions.Order.added)
            Text("Fecha de modificación").tag(FolderOptions.Order.modified)
            Text("Fecha de creación").tag(FolderOptions.Order.created)
            Text("Tipo").tag(FolderOptions.Order.kind)
        }
        Picker("Icono", selection: $options.showsContents) {
            Text("Pila con lo que contiene").tag(true)
            Text("Carpeta").tag(false)
        }
    }
}
