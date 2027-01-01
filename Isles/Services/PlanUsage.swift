import Foundation
import Observation

/// Cuánto llevas gastado del plan de Claude. Lo apunta la propia app de Claude en un archivo de este Mac;
/// aquí solo se lee, así que el dato es de la última vez que ella lo miró.
@Observable
final class PlanUsage {
    struct Sample: Equatable {
        let date: Date
        /// De 0 a 1: la sesión de 5 horas y la semana.
        let session: Double?
        let week: Double?
    }

    private(set) var latest: Sample?
    @ObservationIgnored private var polling: Task<Void, Never>?
    private static let url = URL.applicationSupportDirectory.appending(path: "Claude/plan-usage-history.json")

    func start() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                let sample = (try? Data(contentsOf: Self.url)).flatMap(Self.read)
                if let self, sample != latest { latest = sample }
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
            }
        }
    }

    func stop() {
        polling?.cancel()
        polling = nil
    }

    static func read(_ data: Data) -> Sample? {
        struct File: Decodable {
            struct Entry: Decodable { let t: Double, u: [String: Double?] }
            let samples: [Entry]
        }
        guard let last = (try? JSONDecoder().decode(File.self, from: data))?.samples.max(by: { $0.t < $1.t }) else { return nil }
        func part(_ key: String) -> Double? { (last.u[key] ?? nil).map { $0 / 100 } }
        return Sample(date: Date(timeIntervalSince1970: last.t / 1000), session: part("fh"), week: part("sd"))
    }
}

extension PlanUsage.Sample {
    /// Pasadas cinco horas, aquella sesión ya ha terminado.
    func session(at now: Date) -> Double? { now.timeIntervalSince(date) < 5 * 3600 ? session : nil }
    func week(at now: Date) -> Double? { now.timeIntervalSince(date) < 7 * 86400 ? week : nil }
}
