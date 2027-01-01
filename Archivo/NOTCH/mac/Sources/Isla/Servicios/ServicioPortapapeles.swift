// Historial de los últimos textos copiados (solo en memoria, desactivado por defecto).
import AppKit

@MainActor
final class ServicioPortapapeles: ObservableObject {
    @Published private(set) var elementos: [String] = []

    private let maximo = 15
    private var ultimaCuenta = NSPasteboard.general.changeCount
    private var reloj: Timer?

    /// Tipos que marcan contenido sensible (gestores de contraseñas). Ver nspasteboard.org.
    private let tiposPrivados: Set<NSPasteboard.PasteboardType> = [
        .init("org.nspasteboard.ConcealedType"),
        .init("org.nspasteboard.TransientType"),
        .init("com.agilebits.onepassword")
    ]

    init() {
        reloj = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.revisar() }
        }
    }

    private func revisar() {
        let tablero = NSPasteboard.general
        guard tablero.changeCount != ultimaCuenta else { return }
        ultimaCuenta = tablero.changeCount
        guard Ajuste.bool(Ajuste.historialPortapapeles) else {
            if !elementos.isEmpty { elementos.removeAll() }
            return
        }
        if let tipos = tablero.types, !tiposPrivados.isDisjoint(with: tipos) { return }
        guard let texto = tablero.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !texto.isEmpty else { return }
        elementos.removeAll { $0 == texto }
        elementos.insert(texto, at: 0)
        if elementos.count > maximo { elementos.removeLast(elementos.count - maximo) }
    }

    func copiar(_ texto: String) {
        let tablero = NSPasteboard.general
        tablero.clearContents()
        tablero.setString(texto, forType: .string)
        ultimaCuenta = tablero.changeCount
        elementos.removeAll { $0 == texto }
        elementos.insert(texto, at: 0)
    }

    func vaciar() { elementos.removeAll() }
}
