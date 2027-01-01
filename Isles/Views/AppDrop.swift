import SwiftUI
import UniformTypeIdentifiers

/// Arrastrar archivos hasta el icono de una app, como en el Dock: se oscurece si puede abrirlos, y al esperar encima
/// la app viene al frente para soltarlos dentro de ella.
struct AppDrop: ViewModifier {
    let path: String?
    /// La app abierta, si lo está.
    let running: RunningApps.Entry?
    let spot: BarHover.Spot
    /// Si una app soltada encima se pone a su lado en la barra.
    var pinsApps = false
    let receive: ([URL]) -> Void

    @Environment(BarModel.self) private var model
    @State private var state = Progress()

    /// En un objeto: SwiftUI pregunta si se puede soltar nada más entrar, antes de redibujar la vista, y con el puntero
    /// quieto no vuelve a preguntar.
    @Observable
    final class Progress {
        var accepts = false
        var isBlinking = false
        @ObservationIgnored var waiting: Task<Void, Never>?
    }

    /// No solo archivos: una imagen de una web o un adjunto de Mail también pueden ir a la ventana de la app.
    private static let types: [UTType] = [.fileURL, .url, .text, .image]

    func body(content: Content) -> some View {
        content
            .colorMultiply(isDark ? Color(white: 0.55) : .white)
            .animation(.easeOut(duration: 0.1), value: isDark)
            .onDrop(of: Self.types, delegate: Target(state: state, enter: enter, leave: leave, receive: receive))
            .onDisappear { state.waiting?.cancel() }
    }

    private var isDark: Bool { state.accepts != state.isBlinking }

    private func enter() {
        state.accepts = pinsApps && DraggedFiles.hasApps || DraggedFiles.canOpen(with: path)
        model.hover.dismiss()
        model.hover.enter(spot, app: nil)
        state.waiting?.cancel()
        guard let delay = SpringLoading.delay else { return }
        // Abrir una app cerrada es más que enseñarla: se espera el doble.
        state.waiting = Task {
            try? await Task.sleep(for: .seconds(running == nil ? delay * 2 : delay))
            guard !Task.isCancelled else { return }
            model.open = nil
            if let running { model.services.apps.activate(running) } else if let path { model.services.apps.open(path: path) }
            // El parpadeo con el que macOS avisa de que se ha abierto.
            for _ in 0..<4 {
                state.isBlinking.toggle()
                try? await Task.sleep(for: .milliseconds(90))
            }
            state.isBlinking = false
        }
    }

    private func leave() {
        state.waiting?.cancel()
        (state.accepts, state.isBlinking) = (false, false)
        model.hover.leave(spot)
    }

    private struct Target: DropDelegate {
        let state: Progress
        let enter: () -> Void
        let leave: () -> Void
        let receive: ([URL]) -> Void

        // Siempre que sí: aunque la app no abra el archivo, esperar encima tiene que traerla.
        func validateDrop(info: DropInfo) -> Bool { true }
        func dropEntered(info: DropInfo) { enter() }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: state.accepts ? .copy : .cancel) }
        func dropExited(info: DropInfo) { leave() }

        func performDrop(info: DropInfo) -> Bool {
            let accepts = state.accepts
            leave()
            return accepts && info.itemProviders(for: [.fileURL]).loadFiles(receive)
        }
    }
}

/// Los archivos que se están arrastrando ahora mismo, de la app que sean.
private enum DraggedFiles {
    private static var all: [URL] {
        NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    static var hasApps: Bool { all.contains { $0.pathExtension == "app" } }

    /// Si la app los acepta todos. Con ⌥⌘ se le dan igualmente, como en el Dock.
    static func canOpen(with path: String?) -> Bool {
        let files = all
        guard let path, !files.isEmpty else { return false }
        if NSEvent.modifierFlags.isSuperset(of: [.command, .option]) { return true }
        // Basta con mirar uno de cada clase.
        let kinds = Dictionary(files.map { ("\($0.pathExtension.lowercased())\($0.hasDirectoryPath)", $0) }) { first, _ in first }
        return kinds.values.allSatisfy { file in
            // Esta cuenta también las que aceptan cualquier cosa, como Mail, que `urlsForApplications(toOpen:)` calla.
            var accepts: DarwinBoolean = false
            return LSCanURLAcceptURL(file as CFURL, URL(filePath: path) as CFURL, .all, [], &accepts) == noErr && accepts.boolValue
        }
    }
}

/// Lo que hay que esperar encima de algo para que se abra. Es un ajuste de macOS, en Accesibilidad › Control del puntero.
enum SpringLoading {
    /// `nil` si está apagado.
    static var delay: Double? {
        let defaults = UserDefaults.standard
        if let isOn = defaults.object(forKey: "com.apple.springing.enabled") as? Bool, !isOn { return nil }
        return max(0.2, defaults.object(forKey: "com.apple.springing.delay") as? Double ?? 0.5)
    }
}
