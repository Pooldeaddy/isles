import AppKit
import Observation

/// Los atajos de la app Atajos, con la herramienta que trae macOS.
@Observable
final class ShortcutList {
    private(set) var names: [String]?
    private(set) var running: Set<String> = []
    /// El último que ha acabado mal.
    private(set) var failed: String?

    func load() {
        Task {
            let result = await Shell.run("/usr/bin/shortcuts", ["list"])
            names = result.output.split(separator: "\n").map(String.init).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    func run(_ name: String) {
        guard running.insert(name).inserted else { return }
        failed = nil
        Task {
            // «--» para que un nombre con guion no parezca una opción.
            let result = await Shell.run("/usr/bin/shortcuts", ["run", "--", name])
            running.remove(name)
            if result.status != 0 { failed = name }
        }
    }

    func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
