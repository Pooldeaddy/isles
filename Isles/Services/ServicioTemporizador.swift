// Temporizador libre y Pomodoro (25 min de trabajo + 5 de descanso).
import Foundation

@MainActor
final class ServicioTemporizador: ObservableObject {
    enum Modo: Equatable { case libre, pomodoroTrabajo, pomodoroDescanso }

    @Published private(set) var modo: Modo = .libre
    @Published private(set) var fin: Date?
    @Published private(set) var restanteEnPausa: TimeInterval?
    @Published private(set) var duracion: TimeInterval = 0
    @Published private(set) var pomodorosCompletados = 0

    var alTerminar: ((Modo) -> Void)?
    private var reloj: Timer?

    var activo: Bool { fin != nil || restanteEnPausa != nil }
    var enPausa: Bool { restanteEnPausa != nil }

    func restante(en fecha: Date = Date()) -> TimeInterval {
        if let restanteEnPausa { return restanteEnPausa }
        guard let fin else { return 0 }
        return max(0, fin.timeIntervalSince(fecha))
    }

    func progreso(en fecha: Date = Date()) -> Double {
        guard duracion > 0 else { return 0 }
        return 1 - restante(en: fecha) / duracion
    }

    func iniciar(minutos: Double, modo nuevo: Modo = .libre) {
        modo = nuevo
        duracion = minutos * 60
        restanteEnPausa = nil
        fin = Date().addingTimeInterval(duracion)
        programarReloj()
    }

    func iniciarPomodoro() { iniciar(minutos: 25, modo: .pomodoroTrabajo) }

    func sumar(minutos: Double) {
        let extra = minutos * 60
        if let r = restanteEnPausa { restanteEnPausa = max(0, r + extra) }
        else if let f = fin { fin = f.addingTimeInterval(extra) }
        duracion = max(duracion + extra, 1)
    }

    func pausar() {
        guard let fin else { return }
        restanteEnPausa = max(0, fin.timeIntervalSinceNow)
        self.fin = nil
        reloj?.invalidate()
    }

    func reanudar() {
        guard let r = restanteEnPausa else { return }
        fin = Date().addingTimeInterval(r)
        restanteEnPausa = nil
        programarReloj()
    }

    func detener() {
        fin = nil
        restanteEnPausa = nil
        reloj?.invalidate()
    }

    private func programarReloj() {
        reloj?.invalidate()
        reloj = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.comprobar() }
        }
    }

    private func comprobar() {
        guard let fin, fin <= Date() else { return }
        let terminado = modo
        detener()
        if terminado == .pomodoroTrabajo {
            pomodorosCompletados += 1
            iniciar(minutos: 5, modo: .pomodoroDescanso)
        }
        alTerminar?(terminado)
    }
}

/// «1:05:09», «24:59», «0:07»
func formatearDuracion(_ segundos: TimeInterval) -> String {
    let s = Int(segundos.rounded(.up))
    let h = s / 3600, m = (s % 3600) / 60, seg = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, seg) : String(format: "%d:%02d", m, seg)
}
