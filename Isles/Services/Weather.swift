import Foundation
import Observation

/// Una ciudad elegida para el tiempo.
struct City: Codable, Equatable, Identifiable {
    let id: Int
    let name: String
    let region: String
    let latitude: Double
    let longitude: Double
}

/// La previsión de una ciudad, de Open-Meteo: gratis y sin cuenta. Solo se le manda la posición de la ciudad.
@Observable
final class Weather {
    struct Hour: Identifiable {
        let id: Date
        let temperature: Double
        let sky: Sky
        let rain: Int
    }

    struct Day: Identifiable {
        let id: Date
        let low: Double
        let high: Double
        let sky: Sky
        let rain: Int
    }

    struct Report {
        let date: Date
        let temperature: Double
        let feelsLike: Double
        let humidity: Int
        let wind: Double
        let sky: Sky
        let hours: [Hour]
        let days: [Day]
        /// Las horas se enseñan con el reloj de la ciudad.
        let zone: TimeZone
    }

    private(set) var city: City?
    private(set) var report: Report?
    /// El último intento no ha podido leer la previsión.
    private(set) var hasFailed = false
    @ObservationIgnored private var updating: Task<Void, Never>?

    private static let key = "tiempoCiudad"

    init() {
        city = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(City.self, from: $0) }
    }

    func start() {
        guard updating == nil else { return }
        updating = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await load()
                // Tras un fallo, como estar sin red, se vuelve a probar antes.
                try? await Task.sleep(for: .seconds(hasFailed ? 60 : 900), tolerance: .seconds(15))
            }
        }
    }

    func stop() {
        updating?.cancel()
        updating = nil
    }

    func choose(_ new: City) {
        guard new != city else { return }
        (city, report, hasFailed) = (new, nil, false)
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: Self.key)
        stop()
        start()
    }

    private func load() async {
        guard let city else { return }
        var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        url.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", city.latitude)),
            .init(name: "longitude", value: String(format: "%.2f", city.longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "timezone", value: "auto"), .init(name: "timeformat", value: "unixtime"), .init(name: "forecast_days", value: "7"),
        ]
        let answer: Answer? = await Self.get(url.url!)
        guard !Task.isCancelled, city == self.city else { return }
        hasFailed = answer == nil
        // Si falla se queda la última, que lleva su hora.
        if let answer { report = Self.report(answer, now: .now) }
    }

    static func search(_ text: String) async -> [City]? {
        var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        url.queryItems = [.init(name: "name", value: text), .init(name: "count", value: "8"), .init(name: "language", value: "es"), .init(name: "format", value: "json")]
        guard let found: Places = await get(url.url!) else { return nil }
        return (found.results ?? []).map { place in
            City(id: place.id, name: place.name, region: [place.admin1, place.country].compactMap(\.self).filter { $0 != place.name }.joined(separator: ", "),
                 latitude: place.latitude, longitude: place.longitude)
        }
    }

    private static func get<Value: Decodable>(_ url: URL) async -> Value? {
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    // MARK: Lo que contesta

    private struct Places: Decodable {
        struct Place: Decodable {
            let id: Int, name: String, latitude: Double, longitude: Double, country: String?, admin1: String?
        }
        let results: [Place]?
    }

    struct Answer: Decodable {
        struct Current: Decodable {
            let time: Double, temperature_2m: Double, apparent_temperature: Double, relative_humidity_2m: Double, wind_speed_10m: Double, weather_code: Int, is_day: Int
        }
        // Al final de la previsión puede faltar algún valor.
        struct Hourly: Decodable {
            let time: [Double], temperature_2m: [Double?], weather_code: [Int?], precipitation_probability: [Int?], is_day: [Int?]
        }
        struct Daily: Decodable {
            let time: [Double], weather_code: [Int?], temperature_2m_max: [Double?], temperature_2m_min: [Double?], precipitation_probability_max: [Int?]
        }
        let timezone: String, current: Current, hourly: Hourly, daily: Daily
    }

    static func report(_ answer: Answer, now: Date) -> Report {
        let hourly = answer.hourly, daily = answer.daily, current = answer.current
        let hours: [Hour] = hourly.time.indices.compactMap { i in
            let date = Date(timeIntervalSince1970: hourly.time[i])
            guard date > now, let temperature = hourly.temperature_2m[i], let code = hourly.weather_code[i] else { return nil }
            return Hour(id: date, temperature: temperature, sky: Sky(code: code, isDay: hourly.is_day[i] != 0), rain: hourly.precipitation_probability[i] ?? 0)
        }
        let days: [Day] = daily.time.indices.compactMap { i in
            guard let low = daily.temperature_2m_min[i], let high = daily.temperature_2m_max[i], let code = daily.weather_code[i] else { return nil }
            return Day(id: Date(timeIntervalSince1970: daily.time[i]), low: low, high: high, sky: Sky(code: code, isDay: true), rain: daily.precipitation_probability_max[i] ?? 0)
        }
        return Report(date: Date(timeIntervalSince1970: current.time), temperature: current.temperature_2m, feelsLike: current.apparent_temperature,
                      humidity: Int(current.relative_humidity_2m), wind: current.wind_speed_10m, sky: Sky(code: current.weather_code, isDay: current.is_day != 0),
                      hours: Array(hours.prefix(12)), days: days,
                      zone: TimeZone(identifier: answer.timezone) ?? .current)
    }
}

/// El estado del cielo, a partir de los códigos de la OMM que usa Open-Meteo.
struct Sky: Equatable {
    let text: String
    let symbol: String

    init(code: Int, isDay: Bool) {
        (text, symbol) = switch code {
        case 0: ("Despejado", isDay ? "sun.max.fill" : "moon.stars.fill")
        case 1: ("Casi despejado", isDay ? "sun.max.fill" : "moon.stars.fill")
        case 2: ("Intervalos nubosos", isDay ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: ("Nublado", "cloud.fill")
        case 45, 48: ("Niebla", "cloud.fog.fill")
        case 51, 53, 55: ("Llovizna", "cloud.drizzle.fill")
        case 56, 57, 66, 67: ("Lluvia helada", "cloud.sleet.fill")
        case 61, 63: ("Lluvia", "cloud.rain.fill")
        case 65: ("Lluvia fuerte", "cloud.heavyrain.fill")
        case 71, 73, 75, 77: ("Nieve", "cloud.snow.fill")
        case 80, 81: ("Chubascos", isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill")
        case 82: ("Chubascos fuertes", "cloud.heavyrain.fill")
        case 85, 86: ("Chubascos de nieve", "cloud.snow.fill")
        case 95: ("Tormenta", "cloud.bolt.rain.fill")
        case 96, 99: ("Tormenta con granizo", "cloud.bolt.rain.fill")
        default: ("Sin datos", "cloud.fill")
        }
    }
}

extension Double {
    /// Grados, en la unidad que use este Mac.
    var degrees: String {
        let celsius = Measurement(value: self, unit: UnitTemperature.celsius)
        let isFahrenheit = UnitTemperature(forLocale: .current) == .fahrenheit
        let value = isFahrenheit ? celsius.converted(to: .fahrenheit).value : self
        // Sin esto, -0,3 saldría como «-0°».
        return "\(Int(value.rounded()))°"
    }
}
