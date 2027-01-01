import Foundation
import Observation

/// Los vasos de agua de hoy.
@Observable
final class Hydration {
    private(set) var glasses: Int
    var goal: Int { didSet { UserDefaults.standard.set(goal, forKey: "aguaObjetivo") } }
    @ObservationIgnored private var day: Date

    init() {
        let defaults = UserDefaults.standard
        day = defaults.object(forKey: "aguaDia") as? Date ?? .now
        glasses = Calendar.current.isDateInToday(day) ? defaults.integer(forKey: "aguaVasos") : 0
        goal = max(1, defaults.object(forKey: "aguaObjetivo") as? Int ?? 8)
    }

    var progress: Double { Double(glasses) / Double(goal) }

    func add(_ count: Int) {
        startDayIfNeeded()
        glasses = max(0, glasses + count)
        UserDefaults.standard.set(glasses, forKey: "aguaVasos")
        UserDefaults.standard.set(day, forKey: "aguaDia")
    }

    /// A medianoche se vuelve a cero.
    func startDayIfNeeded() {
        guard !Calendar.current.isDateInToday(day) else { return }
        day = .now
        if glasses != 0 { glasses = 0 }
    }
}
