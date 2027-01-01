import Foundation
import Observation

extension URL {
    /// Donde Isles guarda lo suyo.
    static let isles = URL.applicationSupportDirectory.appending(path: "Isles")
}

/// Guarda un archivo que solo puede leer este usuario.
func savePrivately(_ data: Data, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard (try? data.write(to: url, options: .atomic)) != nil else { return }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

/// Las notas rápidas. Se guardan siempre: se escriben para que sigan ahí.
@Observable
final class QuickNotes {
    struct Note: Codable, Identifiable, Equatable {
        var id = UUID()
        var text = ""

        var title: String { text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Nota vacía" }
    }

    private(set) var notes: [Note] = []

    @ObservationIgnored private let url: URL
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    init(url: URL = .isles.appending(path: "notas.json")) {
        self.url = url
        if let data = try? Data(contentsOf: url) {
            if let saved = try? JSONDecoder().decode([Note].self, from: data) {
                notes = saved
            } else {
                // No se entiende: se aparta en vez de pisarlo.
                try? FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appending(path: "notas.ilegible.\(Int(Date.now.timeIntervalSince1970)).json"))
            }
        } else if let old = UserDefaults.standard.string(forKey: "nota"), !old.isEmpty {
            // La nota única de la versión anterior pasa a ser la primera.
            notes = [Note(text: old)]
            saveNow()
        }
    }

    func text(of id: UUID) -> String { notes.first { $0.id == id }?.text ?? "" }

    func add() -> UUID {
        let note = Note()
        notes.insert(note, at: 0)
        return note.id
    }

    func write(_ text: String, in id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].text != text else { return }
        notes[index].text = text
        saveSoon()
    }

    func remove(_ id: UUID) {
        notes.removeAll { $0.id == id }
        saveSoon()
    }

    func removeIfEmpty(_ id: UUID) {
        if text(of: id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { remove(id) }
    }

    private func saveSoon() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    func saveNow() {
        pendingSave?.cancel()
        if let data = try? JSONEncoder().encode(notes.filter { !$0.text.isEmpty }) { savePrivately(data, to: url) }
    }
}
