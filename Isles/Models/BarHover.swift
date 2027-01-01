import CoreGraphics
import Observation

/// El icono que hay bajo el puntero y, si se quieren, las ventanas de su app.
@Observable
final class BarHover {
    struct Spot: Equatable {
        let source: BarDrag.Source
        let display: CGDirectDisplayID
    }

    struct Preview {
        let spot: Spot
        let app: pid_t
        let name: String
        let windows: [WindowShot]
    }

    private(set) var spot: Spot?
    private(set) var preview: Preview?
    @ObservationIgnored private var isOverPreview = false
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var closing: Task<Void, Never>?

    /// - Parameter app: la app abierta cuyas ventanas hay que enseñar, si toca.
    func enter(_ new: Spot, app: RunningApps.Entry?) {
        spot = new
        opening?.cancel()
        guard let app else { return closeSoon() }
        guard preview?.spot != new else {
            closing?.cancel()
            return
        }
        // Con una ya abierta se cambia enseguida; la primera espera, para no saltar al pasar de largo.
        let delay: Duration = preview == nil ? .milliseconds(450) : .milliseconds(120)
        opening = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let windows = await WindowShot.windows(of: app.id)
            guard !Task.isCancelled, let self, spot == new else { return }
            closing?.cancel()
            preview = windows.isEmpty ? nil : Preview(spot: new, app: app.id, name: app.name, windows: windows)
        }
    }

    func leave(_ old: Spot) {
        guard spot == old else { return }
        spot = nil
        opening?.cancel()
        closeSoon()
    }

    /// El puntero ya no está en la barra de esa pantalla, por si se fue tan rápido que ningún icono se enteró.
    func leaveBar(on display: CGDirectDisplayID) {
        if let spot, spot.display == display { leave(spot) }
        if isOverPreview, preview?.spot.display == display { previewIsHovered(false) }
    }

    func previewIsHovered(_ isHovered: Bool) {
        isOverPreview = isHovered
        if isHovered { closing?.cancel() } else { closeSoon() }
    }

    /// Al pulsar, abrir un panel o empezar a arrastrar.
    func dismiss() {
        opening?.cancel()
        closing?.cancel()
        isOverPreview = false
        if preview != nil { preview = nil }
    }

    /// Deja tiempo para llevar el puntero del icono a las ventanas.
    private func closeSoon() {
        guard preview != nil else { return }
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, !isOverPreview, preview?.spot != spot || spot == nil else { return }
            preview = nil
        }
    }
}
