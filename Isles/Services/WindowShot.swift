import AppKit
import ApplicationServices
import ScreenCaptureKit

/// La imagen de una ventana, abierta o minimizada. Solo vive en memoria, mientras se enseña.
nonisolated struct WindowShot: Identifiable, Sendable {
    let id: CGWindowID
    let title: String
    let frame: CGRect
    let image: CGImage
    var state = State.visible

    enum State {
        case visible, minimized
        /// En otro espacio: un escritorio distinto o una app a pantalla completa.
        case elsewhere(isFullScreen: Bool)
    }

    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Las que se ven en el espacio actual, aunque otra las tape; detrás, las de otros espacios y las minimizadas.
    @concurrent static func windows(of app: pid_t, limit: Int = 5) async -> [WindowShot] {
        guard isAllowed, let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return [] }
        let found = content.windows.filter {
            $0.owningApplication?.processID == app && $0.windowLayer == 0 && $0.frame.width >= 100 && $0.frame.height >= 80
        }
        // Con una app a pantalla completa en otro monitor, su barra de herramientas también está a la vista.
        let full = WindowServer.fullScreen(found.map(\.windowID))
        let windows = found.filter { window in
            !full.contains(window.windowID) || !found.contains { full.contains($0.windowID) && isToolbar(window.frame, title: window.title ?? "", of: $0.frame) }
        }
        var shots: [WindowShot] = []
        for window in windows.prefix(limit) {
            let scale = min(2 * WindowShot.size.width / window.frame.width, 2 * WindowShot.size.height / window.frame.height, 2)
            let options = SCStreamConfiguration()
            options.width = max(1, Int(window.frame.width * scale))
            options.height = max(1, Int(window.frame.height * scale))
            options.showsCursor = false
            options.ignoreShadowsSingleWindow = true
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: options) else { continue }
            shots.append(WindowShot(id: window.windowID, title: window.title ?? "", frame: window.frame, image: image))
        }
        guard shots.count < limit else { return shots }
        let minimized = await minimized(of: app).map { (id: $0.id, title: $0.title, state: State.minimized) }
        let known = Set(shots.map(\.id) + minimized.map(\.id))
        let elsewhere = WindowServer.elsewhere(of: app).filter { !known.contains($0.id) }.map { (id: $0.id, title: $0.title, state: State.elsewhere(isFullScreen: $0.isFullScreen)) }
        for window in (elsewhere + minimized).prefix(limit - shots.count) {
            guard let image = WindowServer.image(of: window.id) else { continue }
            shots.append(WindowShot(id: window.id, title: window.title, frame: .zero, image: image, state: window.state))
        }
        return shots
    }

    /// A pantalla completa macOS saca la barra de herramientas a una ventana aparte, pegada al borde de arriba de la principal
    /// y casi siempre sin título.
    fileprivate static func isToolbar(_ frame: CGRect, title: String, of window: CGRect) -> Bool {
        guard window.contains(frame), frame.height < window.height else { return false }
        return title.isEmpty || frame.minY == window.minY && frame.width == window.width && frame.height < window.height / 2
    }

    private static func minimized(of app: pid_t) async -> [(id: CGWindowID, title: String)] {
        // A uno mismo no se le puede preguntar por Accesibilidad desde otro hilo.
        if app == getpid() { return await MainActor.run { NSApp.windows.filter(\.isMiniaturized).map { (CGWindowID($0.windowNumber), $0.title) } } }
        return elements(of: app).compactMap { window in
            var isMinimized: CFTypeRef?, title: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &isMinimized) == .success, isMinimized as? Bool == true,
                  let id = WindowServer.id(of: window) else { return nil }
            AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
            return (id, title as? String ?? "")
        }
    }

    private static func elements(of app: pid_t) -> [AXUIElement] {
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 1)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    /// Lo que ocupa cada una en el panel.
    static let size = CGSize(width: 210, height: 132)

    /// Trae esta ventana delante de las demás de su app, y la recupera si estaba minimizada. Sin Accesibilidad no hace nada, y sale la que estuviera primero.
    @concurrent func raise(in app: pid_t) async {
        if case .elsewhere = state {
            // macOS solo cambia de espacio si la app pasa delante con esta ventana en concreto.
            WindowServer.bringForward(app, window: id)
            if let window = WindowServer.element(of: id, in: app) { AXUIElementPerformAction(window, kAXRaiseAction as CFString) }
            return
        }
        let windows = Self.elements(of: app)
        let match = windows.first { WindowServer.id(of: $0) == id } ?? windows.first { window in
            guard let place = Self.frame(of: window) else { return false }
            return abs(place.minX - frame.minX) < 2 && abs(place.minY - frame.minY) < 2 && abs(place.width - frame.width) < 2 && abs(place.height - frame.height) < 2
        }
        guard let match else { return }
        if case .minimized = state { AXUIElementSetAttributeValue(match, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        AXUIElementSetAttributeValue(match, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(match, kAXRaiseAction as CFString)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var place: CFTypeRef?, extent: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &place) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &extent) == .success,
              let place, let extent, CFGetTypeID(place) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(place as! AXValue, .cgPoint, &origin)
        AXValueGetValue(extent as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }
}

/// Lo que macOS no ofrece de forma oficial: ScreenCaptureKit da error con una ventana que no está en pantalla. Se busca al
/// usarlo, así que si un día desaparece solo dejan de verse las minimizadas y las de otros espacios.
private nonisolated enum WindowServer {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Capture = @convention(c) (Int32, UnsafePointer<CGWindowID>, UInt32, UInt32) -> Unmanaged<CFArray>?
    private typealias WindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let connection: Int32? = find("CGSMainConnectionID", as: Connection.self)?()
    private static let capture = find("CGSHWCaptureWindowList", as: Capture.self)
    private static let windowID = find("_AXUIElementGetWindow", as: WindowID.self)

    private typealias Spaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias WindowSpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias ProcessOf = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias Front = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> Int32
    private typealias Element = @convention(c) (CFData) -> Unmanaged<AXUIElement>?

    private static let spaces = find("CGSCopyManagedDisplaySpaces", as: Spaces.self)
    private static let windowSpaces = find("CGSCopySpacesForWindows", as: WindowSpaces.self)
    private static let process = find("GetProcessForPID", as: ProcessOf.self)
    private static let front = find("_SLPSSetFrontProcessWithOptions", as: Front.self)
    private static let element = find("_AXUIElementCreateWithRemoteToken", as: Element.self)

    /// Las ventanas de una app que están en otro espacio. Accesibilidad no las cuenta.
    static func elsewhere(of app: pid_t) -> [(id: CGWindowID, title: String, isFullScreen: Bool)] {
        guard let connection, let windowSpaces, let displays = spaces?(connection)?.takeRetainedValue() as? [[String: Any]] else { return [] }
        let current = Set(displays.compactMap { ($0["Current Space"] as? [String: Any])?["id64"] as? Int })
        let fullScreen = fullScreenSpaces(displays)
        let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        let found = windows.compactMap { window -> (id: CGWindowID, title: String, frame: CGRect, isFullScreen: Bool)? in
            guard window[kCGWindowOwnerPID] as? pid_t == app, window[kCGWindowLayer] as? Int == 0, window[kCGWindowIsOnscreen] as? Bool != true,
                  let id = window[kCGWindowNumber] as? CGWindowID, let bounds = window[kCGWindowBounds], let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary),
                  frame.width >= 100, frame.height >= 80 else { return nil }
            // Sin espacio es una ventana cerrada que la app se guarda.
            let places = windowSpaces(connection, 7, [id] as CFArray)?.takeRetainedValue() as? [Int] ?? []
            guard !places.isEmpty, current.isDisjoint(with: places) else { return nil }
            return (id, window[kCGWindowName] as? String ?? "", frame, !fullScreen.isDisjoint(with: places))
        }
        return found.filter { window in
            !window.isFullScreen || !found.contains { $0.isFullScreen && WindowShot.isToolbar(window.frame, title: window.title, of: $0.frame) }
        }.map { ($0.id, $0.title, $0.isFullScreen) }
    }

    /// De estas, las que están en el espacio de una app a pantalla completa.
    static func fullScreen(_ windows: [CGWindowID]) -> Set<CGWindowID> {
        guard let connection, let windowSpaces, let displays = spaces?(connection)?.takeRetainedValue() as? [[String: Any]] else { return [] }
        let full = fullScreenSpaces(displays)
        guard !full.isEmpty else { return [] }
        return Set(windows.filter { !full.isDisjoint(with: windowSpaces(connection, 7, [$0] as CFArray)?.takeRetainedValue() as? [Int] ?? []) })
    }

    private static func fullScreenSpaces(_ displays: [[String: Any]]) -> Set<Int> {
        // 4: el espacio propio de una app a pantalla completa.
        Set(displays.flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }.filter { $0["type"] as? Int == 4 }.compactMap { $0["id64"] as? Int })
    }

    static func bringForward(_ app: pid_t, window: CGWindowID) {
        var number = ProcessSerialNumber()
        // 0x200: lo ha pedido el usuario.
        guard let process, let front, process(app, &number) == noErr else { return }
        _ = front(&number, window, 0x200)
    }

    /// Una ventana de otro espacio solo se alcanza por su número dentro de la app, que hay que ir probando.
    static func element(of window: CGWindowID, in app: pid_t) -> AXUIElement? {
        guard let element else { return nil }
        let limit = ContinuousClock.now + .milliseconds(200)
        for number in UInt64(0)..<2000 {
            var token = Data()
            withUnsafeBytes(of: app) { token.append(contentsOf: $0) }
            withUnsafeBytes(of: Int32(0)) { token.append(contentsOf: $0) }
            withUnsafeBytes(of: Int32(0x636f_636f)) { token.append(contentsOf: $0) }
            withUnsafeBytes(of: number) { token.append(contentsOf: $0) }
            if let found = element(token as CFData)?.takeRetainedValue(), id(of: found) == window {
                // Los botones de dentro dan el número de su ventana: hace falta ella.
                var role: CFTypeRef?
                if AXUIElementCopyAttributeValue(found, kAXRoleAttribute as CFString, &role) == .success, role as? String == kAXWindowRole { return found }
            }
            if ContinuousClock.now > limit { return nil }
        }
        return nil
    }

    private static func find<Function>(_ name: String, as type: Function.Type) -> Function? {
        // RTLD_DEFAULT: en cualquiera de las bibliotecas que ya están cargadas.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }

    static func id(of window: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard let windowID, windowID(window, &id) == .success, id != 0 else { return nil }
        return id
    }

    /// La imagen que macOS guarda de una ventana, al tamaño al que se va a ver.
    static func image(of window: CGWindowID) -> CGImage? {
        var id = window
        // Entera, sin el recorte de la pantalla, y con toda su resolución.
        guard let connection, let image = (capture?(connection, &id, 1, 1 << 11 | 1 << 8)?.takeRetainedValue() as? [CGImage])?.first else { return nil }
        let scale = min(2 * WindowShot.size.width / CGFloat(image.width), 2 * WindowShot.size.height / CGFloat(image.height), 1)
        let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }
}
