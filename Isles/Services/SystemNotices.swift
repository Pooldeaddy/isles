import AppKit
import ApplicationServices
import Observation

/// El aviso de macOS del que sale, para poder pulsarlo.
nonisolated struct NoticeElement: @unchecked Sendable { let raw: AXUIElement }

/// Un botón del aviso de macOS: «Responder», «Posponer»…
nonisolated struct NoticeAction: Hashable {
    let label: String
    /// Como lo llama Accesibilidad, que es como hay que pedirlo.
    let raw: String
}

/// Una notificación de cualquier app, tal como la acaba de enseñar macOS.
struct SystemNotice: Identifiable, Equatable {
    let id = UUID()
    let app: String
    let path: String?
    let title: String
    let text: String
    /// Las de estilo «Persistente» esperan a que se las atienda.
    let isAlert: Bool
    let element: NoticeElement
    var actions: [NoticeAction] = []
    /// Lo que la cierra en macOS.
    var close: String?
    /// La de macOS está apartada y solo se ve esta.
    var isReplacing = false

    /// Sin la de macOS a la vista, una persistente se queda hasta que se la atienda.
    var waits: Bool { isAlert && isReplacing }

    var icon: NSImage? { path.map(FileIcons.icon) }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

/// Las notificaciones de macOS. No hay forma oficial de recibir las de otras apps: se leen por Accesibilidad las que
/// el Centro de notificaciones enseña. Así se respetan solos los modos de Concentración y la pantalla compartida,
/// porque de lo que macOS calla aquí no llega nada. No se guarda ninguna.
@Observable
final class SystemNotices {
    /// Las que se están viendo en la barra, de más antigua a más reciente.
    private(set) var shown: [SystemNotice] = []
    /// La pantalla del puntero cuando llegó la última.
    private(set) var display: CGDirectDisplayID?
    /// Las apps que no se quieren ver aquí.
    private(set) var muted = UserDefaults.standard.stringArray(forKey: "avisosSilenciados") ?? []
    /// Si se ven en lugar de las de macOS, y no a la vez.
    var replaces = UserDefaults.standard.bool(forKey: "avisosSustituyen") {
        didSet {
            UserDefaults.standard.set(replaces, forKey: "avisosSustituyen")
            if !replaces { giveBack() }
        }
    }
    /// Si ahora mismo Isles la puede enseñar: una que no se fuera a ver aquí no se le quita a macOS. Dice si es persistente.
    @ObservationIgnored var canShow: (Bool) -> Bool = { _ in false }
    /// Con el puntero encima no se van.
    @ObservationIgnored var isHeld = false
    @ObservationIgnored var onArrival: ((SystemNotice) -> Void)?

    static let limit = 3
    static var pointerDisplay: CGDirectDisplayID { NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.displayID ?? CGMainDisplayID() }
    private static let center = "com.apple.notificationcenterui"

    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var watched: (pid: pid_t, observer: AXObserver)?
    /// Lo que había en la última lectura. `nil` antes de la primera: lo que ya estaba al encenderse no es nuevo.
    @ObservationIgnored private var present: Set<String>?
    /// Ha cambiado algo mientras se leía.
    @ObservationIgnored private var isStale = false
    /// Las de macOS que se han apartado, por si vuelven a salir al cerrarse el Centro de notificaciones.
    @ObservationIgnored private var taken: Set<String> = []
    /// Las ventanas apartadas y dónde estaban.
    @ObservationIgnored private var away: [(window: NoticeElement, origin: CGPoint)] = []
    /// La de macOS se ha devuelto porque pide algo más: no se toca hasta que se vaya.
    @ObservationIgnored private var isLent = false

    func start() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                self?.watch()
                self?.look()
                // Los cambios los avisa el observador. Esto es por si se pierde alguno o el Centro se reinicia.
                try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(500))
            }
        }
    }

    func stop() {
        polling?.cancel()
        looking?.cancel()
        (polling, looking, present, isStale) = (nil, nil, nil, false)
        giveBack()
        unwatch()
        shown = []
    }

    // MARK: Lo que se puede hacer con una

    /// Como pulsar el aviso de macOS. Si ya se ha ido, abre la app.
    func open(_ notice: SystemNotice) {
        dismiss(notice)
        Task {
            if await !Self.press(notice.element), let path = notice.path {
                _ = try? await NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: .init())
            }
        }
    }

    /// Uno de sus botones.
    func perform(_ action: NoticeAction, on notice: SystemNotice) {
        dismiss(notice)
        Task {
            guard await Self.perform(action.raw, on: notice.element) else { return open(notice) }
            guard notice.isReplacing else { return }
            try? await Task.sleep(for: .milliseconds(500))
            // Si sigue ahí es que pide algo más, como escribir la respuesta. Eso solo se puede hacer en la suya.
            if await Self.isAlive(notice.element) {
                isLent = true
                giveBack()
            }
        }
    }

    /// La descarta quien la ve. Una persistente seguiría esperando apartada, así que se cierra también la de macOS.
    func discard(_ notice: SystemNotice) {
        dismiss(notice)
        if notice.waits, let close = notice.close { Task { await Self.perform(close, on: notice.element) } }
    }

    /// La quita de Isles. En el Centro de notificaciones sigue estando.
    func dismiss(_ notice: SystemNotice) {
        shown.removeAll { $0.id == notice.id }
        if shown.isEmpty { isHeld = false }
    }

    func setMuted(_ app: String, _ isMuted: Bool) {
        muted.removeAll { $0 == app }
        if isMuted {
            muted.append(app)
            shown.removeAll { $0.app == app }
            giveBack()
        }
        UserDefaults.standard.set(muted, forKey: "avisosSilenciados")
    }

    func add(_ notice: SystemNotice) {
        guard !muted.contains(notice.app) else { return }
        display = Self.pointerDisplay
        var all = shown + [notice]
        // Las que esperan respuesta no dejan sitio a las demás: no se ven en ninguna otra parte.
        while all.count > Self.limit, let first = all.firstIndex(where: { !$0.waits }) { all.remove(at: first) }
        shown = all.suffix(Self.limit * 2)
        onArrival?(notice)
        guard !notice.waits else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(notice.isAlert ? 15 : 5))
            while self?.isHeld == true { try? await Task.sleep(for: .seconds(1)) }
            self?.dismiss(notice)
        }
    }

    // MARK: Vigilar el Centro de notificaciones

    private func watch() {
        guard AXIsProcessTrusted(), let pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.center).first?.processIdentifier else { return unwatch() }
        guard watched?.pid != pid else { return }
        unwatch()
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, _, context in
            guard let context else { return }
            let notices = Unmanaged<SystemNotices>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { notices.look() }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        // Vive lo mismo que la app, así que el puntero sin retener siempre es válido.
        let context = Unmanaged.passUnretained(self).toOpaque(), app = AXUIElementCreateApplication(pid)
        for name in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] {
            AXObserverAddNotification(observer, app, name as CFString, context)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        watched = (pid, observer)
    }

    private func unwatch() {
        if let watched { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(watched.observer), .commonModes) }
        watched = nil
    }

    private func look() {
        guard polling != nil, let pid = watched?.pid else { return }
        guard looking == nil else { return isStale = true }
        looking = Task { [weak self] in
            // Lo primero, apartar el de macOS: cuanto antes, menos se llega a ver.
            if self?.replaces == true {
                let windows = await Self.read(pid)
                guard !Task.isCancelled else { return }
                await self?.putAway(windows)
            }
            // Recién creada, la ventana del aviso aún no tiene los textos.
            try? await Task.sleep(for: .milliseconds(120))
            let windows = await Self.read(pid)
            guard let self, !Task.isCancelled else { return }
            await putAway(windows)
            guard !Task.isCancelled else { return }
            looking = nil
            take(windows)
            if isStale {
                isStale = false
                look()
            }
        }
    }

    private func take(_ windows: [Window]) {
        let found = windows.flatMap(\.found)
        let new = found.filter { !(present?.contains($0.key) ?? true) }
        present = Set(found.map(\.key))
        taken.formIntersection(present ?? [])
        if found.isEmpty {
            (away, isLent) = ([], false)
            // Se han atendido en otra parte, como en el iPhone o en el propio Centro.
            for notice in shown where notice.waits { dismiss(notice) }
        }
        // Lo que enseña el Centro de notificaciones al abrirse no está llegando: ya estaba.
        guard !windows.contains(where: \.isCenter), new.count <= Self.limit else { return }
        for item in new { add(item) }
    }

    // MARK: En lugar de las de macOS

    /// Aparta las ventanas de las que se van a ver aquí. No las cierra: siguen su curso, se pueden pulsar y quedan en
    /// el Centro de notificaciones. Al abrirlo, macOS devuelve la ventana a su sitio.
    private func putAway(_ windows: [Window]) async {
        guard replaces, !isLent, let present else { return }
        let outside = (NSScreen.screens.map(\.frame.maxX).max() ?? 0) + 4000
        for window in windows where !window.isCenter && !window.found.isEmpty && window.found.count <= Self.limit {
            let isAway = window.origin.x > outside - 1000
            let isOurs = window.found.allSatisfy { (taken.contains($0.key) || !present.contains($0.key)) && !muted.contains($0.app) && canShow($0.isAlert) }
            if isOurs, !isAway {
                guard await Self.move(window.element, to: CGPoint(x: outside, y: window.origin.y)) else { continue }
                away.append((window.element, window.origin))
            } else if !isOurs, isAway {
                // Ha llegado a la misma ventana una que aquí no se va a ver.
                let origin = away.first { CFEqual($0.window.raw, window.element.raw) }?.origin ?? CGPoint(x: 0, y: window.origin.y)
                _ = await Self.move(window.element, to: origin)
            }
            // También si ya estaba apartada: los textos pueden haber llegado después.
            if isOurs { taken.formUnion(window.found.map(\.key)) }
        }
    }

    /// Las devuelve a su sitio. Sin esperar: también se hace al salir de Isles.
    private func giveBack() {
        for (window, origin) in away { Self.place(window.raw, at: origin) }
        (away, taken) = ([], [])
    }

    private func add(_ found: Found) {
        let path = found.bundle.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path } ?? Self.path(named: found.app)
        add(SystemNotice(app: found.app, path: path, title: found.title, text: found.text, isAlert: found.isAlert, element: NoticeElement(raw: found.element),
                         actions: found.actions.filter { !Self.ownActions.contains($0.label) }, close: found.actions.first { Self.closing.contains($0.label) }?.raw,
                         isReplacing: taken.contains(found.key)))
    }

    /// Las que tienen todas y aquí ya se hacen de otra forma. Solo se distinguen por el nombre, que va traducido.
    private static let closing: Set = ["Cerrar", "Close", "Borrar", "Clear"]
    private static let ownActions = closing.union(["Mostrar", "Show", "Mostrar detalles", "Show Details", "Borrar todo", "Clear All"])

    /// Para cuando macOS solo dice el nombre de la app, que va traducido: «Mensajes» es Messages.app.
    private static func path(named name: String) -> String? {
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name && $0.activationPolicy != .prohibited })?.bundleURL { return running.path }
        if installed[name] == nil { installed = findInstalled() }
        return installed[name]
    }

    private static var installed: [String: String] = [:]

    private static func findInstalled() -> [String: String] {
        let files = FileManager.default
        let folders = ["/System/Applications", "/System/Applications/Utilities", "/Applications", "/Applications/Utilities", URL.homeDirectory.path + "/Applications"]
        return folders.reduce(into: [:]) { found, folder in
            for app in (try? files.contentsOfDirectory(atPath: folder)) ?? [] where app.hasSuffix(".app") {
                let path = "\(folder)/\(app)"
                found[files.displayName(atPath: path).replacing(/\.app$/, with: "")] = path
            }
        }
    }

    // MARK: Accesibilidad, fuera del hilo principal

    private nonisolated struct Found: @unchecked Sendable {
        let app: String, bundle: String?, title: String, text: String, isAlert: Bool
        let element: AXUIElement
        let actions: [NoticeAction]
        var key: String { [app, title, text].joined(separator: "\u{1F}") }
    }

    private nonisolated struct Window: Sendable {
        let element: NoticeElement, origin: CGPoint
        /// El Centro de notificaciones abierto, y no un aviso suelto.
        let isCenter: Bool
        let found: [Found]
    }

    @concurrent private nonisolated static func read(_ pid: pid_t) async -> [Window] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        var left = 400
        return (value(app, kAXWindowsAttribute) as [AXUIElement]? ?? []).map { window in
            var origin = CGPoint.zero, isCenter = false
            if let position: AXValue = value(window, kAXPositionAttribute) { AXValueGetValue(position, .cgPoint, &origin) }
            let found = search(window, depth: 0, left: &left, isCenter: &isCenter)
            return Window(element: NoticeElement(raw: window), origin: origin, isCenter: isCenter, found: found)
        }
    }

    private nonisolated static func search(_ element: AXUIElement, depth: Int, left: inout Int, isCenter: inout Bool) -> [Found] {
        guard depth < 12, left > 0 else { return [] }
        left -= 1
        let id: String = value(element, kAXIdentifierAttribute) ?? ""
        // La lista y el botón de editar los widgets solo están en el Centro abierto.
        if id == "AXNotificationListItems" || id == "widget-editor-button" { isCenter = true }
        // Los widgets del escritorio son ventanas del mismo proceso.
        if id.hasPrefix("widget") { return [] }
        let kind: String = value(element, kAXSubroleAttribute) ?? ""
        let children: [AXUIElement] = value(element, kAXChildrenAttribute) ?? []
        guard kind.hasPrefix("AXNotificationCenterBanner") || kind.hasPrefix("AXNotificationCenterAlert") else {
            return children.flatMap { search($0, depth: depth + 1, left: &left, isCenter: &isCenter) }
        }
        if kind.hasSuffix("Stack") {
            let inside = children.flatMap { search($0, depth: depth + 1, left: &left, isCenter: &isCenter) }
            if !inside.isEmpty { return inside }
        }
        return parse(element, isAlert: kind.hasPrefix("AXNotificationCenterAlert")).map { [$0] } ?? []
    }

    private nonisolated static func parse(_ element: AXUIElement, isAlert: Bool) -> Found? {
        var texts: [(id: String, text: String)] = []
        func collect(_ node: AXUIElement, _ depth: Int) {
            for child in value(node, kAXChildrenAttribute) as [AXUIElement]? ?? [] where texts.count < 12 {
                if value(child, kAXRoleAttribute) == kAXStaticTextRole, let text: String = value(child, kAXValueAttribute), !text.isEmpty {
                    texts.append((value(child, kAXIdentifierAttribute) ?? "", text))
                }
                if depth < 5 { collect(child, depth + 1) }
            }
        }
        collect(element, 0)
        // La descripción empieza por el nombre de la app: «Mensajes, Ana, ¿Vienes?».
        let parts = (value(element, kAXDescriptionAttribute) as String? ?? "").components(separatedBy: ", ")
        let stack: String = value(element, "AXStackingIdentifier") ?? ""
        let bundle = stack.firstMatch(of: /bundleIdentifier=([^,;\s]+)/).map { String($0.1) }
        func text(_ id: String) -> String? { texts.first { $0.id == id }?.text }

        let title = text("title") ?? texts.first?.text ?? parts.dropFirst().first ?? ""
        var lines = [text("subtitle"), text("body")].compactMap(\.self)
        if lines.isEmpty { lines = texts.filter { $0.id.isEmpty && $0.text != title }.map(\.text) }
        if lines.isEmpty, texts.isEmpty { lines = [parts.dropFirst(2).joined(separator: ", ")].filter { !$0.isEmpty } }
        guard !title.isEmpty || !lines.isEmpty else { return nil }
        return Found(app: parts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "Notificación", bundle: bundle, title: title,
                     text: lines.joined(separator: "\n"), isAlert: isAlert, element: element, actions: actions(of: element))
    }

    @concurrent private nonisolated static func press(_ element: NoticeElement) async -> Bool {
        AXUIElementSetMessagingTimeout(element.raw, 1)
        return AXUIElementPerformAction(element.raw, kAXPressAction as CFString) == .success
    }

    /// Las propias de la app llegan como «Name:Posponer», y en otra línea datos que no interesan.
    private nonisolated static func actions(of element: AXUIElement) -> [NoticeAction] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return (names as? [String] ?? []).compactMap { raw in
            guard raw.hasPrefix("Name:"), let label = raw.dropFirst(5).split(separator: "\n").first else { return nil }
            return NoticeAction(label: String(label), raw: raw)
        }
    }

    @discardableResult
    @concurrent private nonisolated static func perform(_ action: String, on element: NoticeElement) async -> Bool {
        AXUIElementSetMessagingTimeout(element.raw, 1)
        return AXUIElementPerformAction(element.raw, action as CFString) == .success
    }

    @concurrent private nonisolated static func isAlive(_ element: NoticeElement) async -> Bool {
        (value(element.raw, kAXRoleAttribute) as String?) != nil
    }

    @concurrent private nonisolated static func move(_ window: NoticeElement, to point: CGPoint) async -> Bool { place(window.raw, at: point) }

    @discardableResult
    private nonisolated static func place(_ window: AXUIElement, at point: CGPoint) -> Bool {
        var point = point
        guard let position = AXValueCreate(.cgPoint, &point) else { return false }
        AXUIElementSetMessagingTimeout(window, 0.5)
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position) == .success
    }

    private nonisolated static func value<Value>(_ element: AXUIElement, _ name: String) -> Value? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? Value
    }
}
