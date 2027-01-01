import AppKit

/// Esconde el Dock de macOS y lo deja como estaba.
///
/// Lo original se guarda en disco antes de cambiar nada, así se puede restaurar aunque Isles muera de
/// golpe: de eso se ocupa un vigilante aparte y, si también faltara, el siguiente arranque.
struct DockSwap {
    /// Lo que esconde el Dock: se oculta solo, tarda en salir más de lo que nadie espera en el borde y
    /// los iconos que reclaman atención no asoman.
    static let hidden: [String: NSNumber] = [
        "autohide": true,
        "autohide-delay": 100_000.0,
        "no-bouncing": true,
    ]

    var domain = "com.apple.dock"
    var record = URL.isles.appending(path: "dock-original.plist")
    var restart: () -> Void = { DockSwap.restartDock() }

    var isHidden: Bool { FileManager.default.fileExists(atPath: record.path) }

    /// `false` si no se pudo guardar lo original; en ese caso no cambia nada.
    @discardableResult
    func hide() -> Bool {
        // Si ya hay un original guardado es de una sesión que acabó mal: ese es el bueno.
        if !isHidden {
            var original: [String: Any] = [:]
            for key in Self.hidden.keys { original[key] = value(key) }
            guard let data = try? PropertyListSerialization.data(fromPropertyList: original, format: .xml, options: 0) else { return false }
            do {
                try FileManager.default.createDirectory(at: record.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: record, options: .atomic)
            } catch { return false }
        }
        let pending = Self.hidden.filter { !isOurs($0.key) }
        guard !pending.isEmpty else { return true }
        for (key, new) in pending { set(key, new) }
        CFPreferencesAppSynchronize(domain as CFString)
        restart()
        return true
    }

    func restore() {
        guard isHidden else { return }
        let data = try? Data(contentsOf: record)
        // Si el archivo se estropeó queda vacío, y borrar las claves deja los valores de fábrica.
        let original = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any] ?? [:]
        // Lo que alguien haya cambiado entretanto, como tú en Ajustes del Sistema, se respeta.
        let ours = Self.hidden.keys.filter(isOurs)
        for key in ours { set(key, original[key]) }
        // Si no se pudo escribir, el original se conserva para intentarlo en el próximo arranque.
        guard CFPreferencesAppSynchronize(domain as CFString) else { return }
        try? FileManager.default.removeItem(at: record)
        if !ours.isEmpty { restart() }
    }

    private func value(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, domain as CFString) }

    private func set(_ key: String, _ value: Any?) {
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList?, domain as CFString)
    }

    private func isOurs(_ key: String) -> Bool {
        CFPreferencesAppSynchronize(domain as CFString)
        return (value(key) as? NSNumber) == Self.hidden[key]
    }

    /// macOS lo vuelve a abrir al momento, ya con los valores nuevos.
    private static func restartDock() {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        try? process.run()
        process.waitUntilExit()
    }

    // MARK: Vigilante

    static let restoreArgument = "--restaurar-dock"

    /// Espera a que Isles termine y abre otra vez el ejecutable, solo para restaurar. Es un `sh` y no
    /// otro Isles para que `killall -9 Isles` no se lo lleve también.
    static func startGuard() -> Process? {
        guard let executable = Bundle.main.executablePath else { return nil }
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 2; done; exec \"$2\" \"$3\"",
                             "isles-dock", "\(getpid())", executable, restoreArgument]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        return process
    }

    /// Lo que hace el ejecutable cuando lo abre el vigilante.
    static func restoreAfterExit() {
        // Si Isles ya se ha vuelto a abrir, el Dock es cosa suya.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        guard !others.contains(where: { $0.processIdentifier != getpid() }) else { return }
        DockSwap().restore()
    }
}
