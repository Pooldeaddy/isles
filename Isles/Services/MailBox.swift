import AppKit
import Observation

/// La bandeja de entrada de la app Mail, leída con AppleScript. No se guarda nada, y Mail no se abre sola.
@Observable
final class MailBox {
    enum State { case closed, reading, denied, failed, ready }

    struct Message: Identifiable, Equatable {
        let id: String
        let sender: String
        let subject: String
        let date: Date
        let isRead: Bool
    }

    private(set) var state = State.closed
    private(set) var unread = 0
    private(set) var messages: [Message] = []
    @ObservationIgnored private var polling: Task<Void, Never>?

    func start() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.read()
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
            }
        }
    }

    func stop() {
        polling?.cancel()
        polling = nil
    }

    func refresh() {
        guard polling != nil else { return }
        stop()
        start()
    }

    func open(_ message: Message) {
        guard let id = "<\(message.id)>".addingPercentEncoding(withAllowedCharacters: .alphanumerics), let url = URL(string: "message://\(id)") else { return openMail() }
        NSWorkspace.shared.open(url)
    }

    func openMail() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mail") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func read() async {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty else {
            (state, unread, messages) = (.closed, 0, [])
            return
        }
        if state == .closed { state = .reading }
        let result = await Shell.script(Self.source)
        guard !Task.isCancelled else { return }
        if result.status == 0, let inbox = Self.parse(result.output, now: .now) {
            (state, unread, messages) = (.ready, inbox.unread, inbox.messages)
        } else {
            // -1743: falta el permiso de Automatización.
            state = result.error.contains("-1743") ? .denied : .failed
        }
    }

    // Los campos y los mensajes van separados por caracteres que no salen en un correo. La fecha, como los
    // segundos que han pasado, para no depender de cómo la escriba cada idioma.
    static let source = """
    with timeout of 20 seconds
        tell application id "com.apple.mail"
            set f to character id 31
            set r to character id 30
            set out to (unread count of inbox) as text
            repeat with i from 1 to 8
                try
                    set m to message i of inbox
                    set out to out & r & (message id of m) & f & (sender of m) & f & (subject of m) & f & (((current date) - (date received of m)) as integer) & f & (read status of m)
                on error
                    exit repeat
                end try
            end repeat
            return out
        end tell
    end timeout
    """

    static func parse(_ output: String, now: Date) -> (unread: Int, messages: [Message])? {
        let records = output.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1E}")
        guard let unread = records.first.flatMap({ Int($0) }) else { return nil }
        let messages: [Message] = records.dropFirst().compactMap { record in
            let fields = record.components(separatedBy: "\u{1F}")
            // Con más de 2^29 segundos AppleScript los escribe con decimales y coma.
            guard fields.count == 5, let age = Double(fields[3].replacingOccurrences(of: ",", with: ".")) else { return nil }
            // «Ana Ruiz <ana@example.com>» → «Ana Ruiz»
            let name = fields[1].components(separatedBy: " <")[0].trimmingCharacters(in: CharacterSet(charactersIn: " \"<>"))
            return Message(id: fields[0], sender: name, subject: fields[2].isEmpty ? "Sin asunto" : fields[2], date: now.addingTimeInterval(-age), isRead: fields[4] == "true")
        }
        return (unread, messages)
    }
}
