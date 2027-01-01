// Bandeja temporal: arrastra archivos a la muesca y sácalos después donde quieras.
import AppKit

@MainActor
final class BandejaArchivos: ObservableObject {
    @Published private(set) var archivos: [URL] = []

    func anadir(_ urls: [URL]) {
        for url in urls where !archivos.contains(url) {
            archivos.append(url)
        }
    }

    func quitar(_ url: URL) { archivos.removeAll { $0 == url } }
    func vaciar() { archivos.removeAll() }

    func abrir(_ url: URL) { NSWorkspace.shared.open(url) }
    func mostrarEnFinder(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func compartirPorAirDrop() {
        guard !archivos.isEmpty, let servicio = NSSharingService(named: .sendViaAirDrop) else { return }
        servicio.perform(withItems: archivos)
    }

    func icono(de url: URL) -> NSImage { NSWorkspace.shared.icon(forFile: url.path) }
}
