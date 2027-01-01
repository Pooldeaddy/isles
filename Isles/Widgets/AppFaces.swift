import SwiftUI

/// Los iconos de lo que hay en disco. macOS da una imagen nueva cada vez que se le pide, y al redibujar
/// la barra con animación se veía un fundido entre dos iconos iguales.
enum FileIcons {
    private final class Known {
        let date: Date?, icon: NSImage
        init(date: Date?, icon: NSImage) { (self.date, self.icon) = (date, icon) }
    }

    private static let known: NSCache<NSString, Known> = {
        let cache = NSCache<NSString, Known>()
        cache.countLimit = 1000
        return cache
    }()

    static func icon(at path: String) -> NSImage {
        // Una app actualizada puede traer otro icono.
        let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        if let found = known.object(forKey: path as NSString), found.date == date { return found.icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        known.setObject(Known(date: date, icon: icon), forKey: path as NSString)
        return icon
    }
}

/// Lo que ocupa de verdad el dibujo de un icono. Los de macOS llevan alrededor un margen transparente, y cada uno el
/// suyo: puestos al mismo tamaño, unos se ven más pequeños que otros y todos más que una carátula.
final class IconFit {
    /// Por cuánto hay que multiplicar el lado para que el dibujo lo llene.
    let scale: CGFloat
    /// Lo que se aparta del centro, en partes del lado de la imagen.
    let offset: CGSize

    private static let known: NSCache<NSImage, IconFit> = {
        let cache = NSCache<NSImage, IconFit>()
        cache.countLimit = 500
        return cache
    }()

    static func of(_ icon: NSImage) -> IconFit {
        if let found = known.object(forKey: icon) { return found }
        let fit = IconFit(icon)
        known.setObject(fit, forKey: icon)
        return fit
    }

    private init(_ icon: NSImage) {
        let side = 96
        var rect = CGRect(x: 0, y: 0, width: side, height: side)
        var left = side, right = 0, top = side, bottom = 0
        if let image = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
           let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue), let data = context.data {
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            let alpha = data.assumingMemoryBound(to: UInt8.self)
            // Lo medio transparente es sombra.
            for y in 0..<side { for x in 0..<side where alpha[y * side + x] > 128 {
                (left, right, top, bottom) = (min(left, x), max(right, x + 1), min(top, y), max(bottom, y + 1))
            } }
        }
        guard right > left, bottom > top else { (scale, offset) = (1, .zero); return }
        let whole = CGFloat(side)
        scale = min(whole / CGFloat(max(right - left, bottom - top)), 1.6)
        offset = CGSize(width: 0.5 - CGFloat(left + right) / 2 / whole, height: 0.5 - CGFloat(top + bottom) / 2 / whole)
    }
}

struct PinnedAppFace: View {
    let path: String
    /// El icono puesto a mano, si lo hay.
    let custom: String?
    let apps: RunningApps
    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config

    var body: some View {
        let entry = apps.entry(at: path)
        AppIconFace(icon: CustomIcons.image(named: custom) ?? FileIcons.icon(at: path), isActive: entry?.isActive ?? false,
                    isRunning: entry != nil && config.showsRunning, isDimmed: entry?.isHidden ?? false,
                    badge: config.showsBadges ? model.services.dock.badges[path] : nil, path: path)
    }
}

struct AppIconFace: View {
    let icon: NSImage
    let isActive: Bool
    let isRunning: Bool
    let isDimmed: Bool
    var badge: String?
    /// Para saber si se está abriendo.
    var path: String?
    @Environment(\.metrics) private var metrics

    var body: some View {
        let fit = IconFit.of(icon), side = metrics.art * fit.scale
        Image(nsImage: icon)
            .resizable()
            .frame(width: side, height: side)
            .offset(x: fit.offset.width * side, y: fit.offset.height * side)
            .frame(width: metrics.art, height: metrics.art)
            .opacity(isDimmed ? 0.5 : 1)
            .overlay(alignment: .topTrailing) { if let badge { Badge(text: badge).offset(x: metrics.art * 0.2, y: -metrics.art * 0.16) } }
            .modifier(LaunchBounce(path: path))
            .frame(width: metrics.slot, height: metrics.height)
            .overlay(alignment: .bottom) {
                if isRunning {
                    Capsule()
                        .fill(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(width: isActive ? metrics.height * 0.24 : 4, height: 3)
                        .padding(.bottom, 2)
                }
            }
            .animation(.snappy, value: isActive)
    }
}

/// El salto de un icono mientras su app se abre, como en el Dock.
private struct LaunchBounce: ViewModifier {
    let path: String?
    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @Environment(\.metrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUp = false
    @State private var jumping: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .offset(y: isUp ? metrics.height * (config.edge == .bottom ? -0.5 : 0.5) : 0)
            .onChange(of: isLaunching, initial: true) { if isLaunching { jump() } }
            .onDisappear { jumping?.cancel() }
    }

    private var isLaunching: Bool { path.map(model.services.apps.launching.contains) ?? false }

    /// Cada salto se termina aunque la app ya esté lista: cortado en el aire se vería un tirón.
    private func jump() {
        guard jumping == nil, config.bouncesOnLaunch, !reduceMotion else { return }
        jumping = Task {
            repeat {
                withAnimation(.timingCurve(0.2, 0.7, 0.5, 1, duration: 0.3)) { isUp = true }
                try? await Task.sleep(for: .milliseconds(300))
                withAnimation(.timingCurve(0.5, 0, 0.8, 0.3, duration: 0.3)) { isUp = false }
                try? await Task.sleep(for: .milliseconds(330))
            } while !Task.isCancelled && isLaunching
            jumping = nil
        }
    }
}

/// El globo de los avisos.
private struct Badge: View {
    let text: String
    @Environment(\.metrics) private var metrics
    @Environment(\.barConfig) private var config

    var body: some View {
        let size = metrics.art * 0.4
        // Un color fijo: los del sistema, como `.red`, se mezclan con lo que hay detrás del cristal.
        let color = Color(hex: config.badgeColor) ?? Color(.sRGB, red: 1, green: 0.23, blue: 0.19)
        Text(text)
            .font(.system(size: size * 0.66, weight: .semibold).monospacedDigit())
            .foregroundStyle(color.isBright ? Color(.sRGB, white: 0.1) : Color(.sRGB, white: 1))
            .lineLimit(1)
            .padding(.horizontal, size * 0.28)
            .frame(minWidth: size, minHeight: size, maxHeight: size)
            .fixedSize()
            .background(color, in: .capsule)
            .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
            .accessibilityLabel("\(text) avisos")
    }
}

/// Las ventanas minimizadas, cada una con el icono de su app.
struct MinimizedFace: View {
    let item: UUID
    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config
    @Environment(\.metrics) private var metrics

    var body: some View {
        // Las de una app que se acaba de cerrar se van con ella, sin esperar a que el Dock lo cuente.
        let running = Set(model.services.apps.entries.map(\.id))
        let windows = model.services.dock.minimized.filter { running.contains($0.app) }
        HStack(spacing: 0) {
            if windows.isEmpty, config.islands.contains(where: { $0.items.count == 1 && $0.items[0].id == item }) {
                // Sola en su isla y sin ninguna, quedaría una pieza de cristal vacía.
                Image(systemName: "macwindow").font(.system(size: metrics.height * 0.34)).foregroundStyle(.secondary).frame(width: metrics.slot, height: metrics.height)
            }
            ForEach(windows) { window in
                Tile(icon: window.path.map(FileIcons.icon) ?? NSImage())
                    .contentShape(.rect)
                    .modifier(Magnify(isIcon: true))
                    .onTapGesture {
                        model.open = nil
                        model.services.dock.restore(window)
                    }
                    .help(window.title.isEmpty ? "Recuperar la ventana" : window.title)
                    .accessibilityElement()
                    .accessibilityLabel("Recuperar \(window.title)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.services.dock.restore(window) }
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy, value: windows.map(\.id))
    }

    /// Una ventana pequeña con su barra de título.
    private struct Tile: View {
        let icon: NSImage
        @Environment(\.metrics) private var metrics

        var body: some View {
            let side = metrics.art * 1.1, shape = RoundedRectangle(cornerRadius: side * 0.14, style: .continuous)
            shape.fill(.background.opacity(0.85))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: side * 0.05) {
                        ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: side * 0.08, height: side * 0.08) }
                    }
                    .padding(side * 0.08)
                }
                .overlay { shape.strokeBorder(.separator) }
                .overlay { Image(nsImage: icon).resizable().frame(width: side * 0.46, height: side * 0.46).offset(y: side * 0.05) }
                .frame(width: side, height: side * 0.8)
                .frame(width: metrics.slot, height: metrics.height)
        }
    }
}

struct FileIconFace: View {
    let path: String
    var body: some View {
        AppIconFace(icon: FileIcons.icon(at: path), isActive: false, isRunning: false, isDimmed: false)
    }
}

/// Las apps abiertas que no están fijadas en ninguna isla. Cada una se coge por separado.
struct OpenAppsFace: View {
    /// Dónde está puesta. Sin él es solo la imagen que se ve al arrastrar una isla.
    var place: (display: CGDirectDisplayID, frames: HitFrames)?
    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config

    var body: some View {
        let entries = model.drag.arranged(model.services.apps.unpinned(in: config.islands), id: \.id)
        HStack(spacing: 0) {
            ForEach(entries) { entry in
                let face = AppIconFace(icon: entry.icon, isActive: entry.isActive, isRunning: config.showsRunning, isDimmed: entry.isHidden,
                                       badge: config.showsBadges ? entry.path.flatMap { model.services.dock.badges[$0] } : nil, path: entry.path)
                if let place { OpenAppView(entry: entry, face: face, display: place.display, frames: place.frames) } else { face }
            }
        }
        .animation(.snappy, value: entries.map(\.id))
    }
}

/// Las ventanas minimizadas de una app, en su menú.
struct MinimizedMenu: View {
    let app: pid_t
    /// Las que ya están en el menú.
    var known: Set<String> = []
    @Environment(BarModel.self) private var model

    var body: some View {
        let windows = model.services.dock.minimized(of: app).filter { !known.contains($0.title) }
        if !windows.isEmpty {
            ForEach(windows) { window in Button("Recuperar «\(window.title.isEmpty ? "ventana" : String(window.title.prefix(50)))»") { model.services.dock.restore(window) } }
            Divider()
        }
    }
}

private struct OpenAppView: View {
    let entry: RunningApps.Entry
    let face: AppIconFace
    let display: CGDirectDisplayID
    let frames: HitFrames
    @Environment(BarModel.self) private var model
    @Environment(\.barConfig) private var config

    var body: some View {
        let apps = model.services.apps
        face
            .contentShape(.rect)
            .modifier(Magnify(isIcon: true))
            .onTapGesture {
                model.open = nil
                model.hover.dismiss()
                model.activate(entry)
            }
            .modifier(AppDrop(path: entry.path, running: entry, spot: .init(source: .app(entry.id), display: display)) { files in
                if let path = entry.path { apps.open(path: path, files: files) }
            })
            .modifier(Hoverable(source: .app(entry.id), display: display, app: entry))
            .help(config.showsNames ? "" : entry.name)
            .accessibilityElement()
            .accessibilityLabel(entry.name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { apps.activate(entry) }
            .contextMenu {
                DockCommands(path: entry.path, app: entry.id)
                if let path = entry.path {
                    Menu("Opciones") {
                        Button("Mantener en la barra") {
                            let widget = config.islands.flatMap(\.items).first { $0.widget == .openApps }
                            model.config.add(.app(path), before: widget?.id)
                        }
                        DockOptions(path: path)
                    }
                    Divider()
                }
                DockActions(entry: entry)
                Button("Personalizar Isles…") { model.openSettings() }
            }
            .opacity(model.drag.isCarrying(.app(entry.id), on: display) ? 0 : 1)
            .anchorPreference(key: ItemBounds.self, value: .bounds) { [.app(entry.id): $0] }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.openApps[entry.id] = $0 }
            .onDisappear { frames.openApps[entry.id] = nil }
            .transition(.scale.combined(with: .opacity))
    }
}
