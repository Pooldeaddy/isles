import Foundation
import Observation

/// Si hay algo en la Papelera, para pintar el icono que toca.
///
/// macOS no deja leerla sin acceso total al disco, pero sí preguntar por la carpeta en sí, y su número
/// de enlaces dice cuántas cosas tiene. Tampoco deja vigilarla, así que se mira cada poco.
@Observable
final class TrashState {
    private(set) var isFull = false
    @ObservationIgnored private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        look()
        let new = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        new.tolerance = 1
        RunLoop.main.add(new, forMode: .common)
        timer = new
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func look() {
        let new = Self.count(in: URL.homeDirectory.appending(path: ".Trash").path) > 0
        if new != isFull { isFull = new }
    }

    static func count(in path: String) -> Int {
        var info = stat()
        guard lstat(path, &info) == 0 else { return 0 }
        // Los dos primeros son la propia carpeta. El Finder deja además un archivo suyo que no cuenta.
        let entries = Int(info.st_nlink) - 2
        return lstat(path + "/.DS_Store", &info) == 0 ? entries - 1 : entries
    }
}
