import SwiftUI

struct WeatherFace: View {
    let weather: Weather
    let compact: Bool

    var body: some View {
        if let report = weather.report {
            Face(title: compact ? "" : "\(report.temperature.degrees) · \(weather.city?.name ?? "")",
                 subtitle: report.days.first.map { "\(report.sky.text) · \($0.high.degrees) / \($0.low.degrees)" } ?? report.sky.text, compact: compact) {
                if compact { CompactWeather(report: report) } else { SkyIcon(sky: report.sky) }
            }
        } else {
            Face(title: weather.city?.name ?? "El tiempo", subtitle: weather.city == nil ? "Elige tu ciudad" : weather.hasFailed ? "Sin conexión" : "Cargando…", compact: compact) {
                Image(systemName: "cloud.sun")
            }
        }
    }

    private struct CompactWeather: View {
        let report: Weather.Report
        @Environment(\.metrics) private var metrics

        var body: some View {
            VStack(spacing: metrics.stack) {
                SkyIcon(sky: report.sky).font(.system(size: metrics.height * 0.25)).frame(height: metrics.height * 0.25)
                Figure(text: Text(report.temperature.degrees), size: metrics.height * 0.24)
            }
        }
    }
}

private struct SkyIcon: View {
    let sky: Sky
    var body: some View { Image(systemName: sky.symbol).symbolRenderingMode(.multicolor).accessibilityLabel(sky.text) }
}

struct WeatherPanel: View {
    let weather: Weather
    @State private var isChoosing = false

    var body: some View {
        if weather.city == nil || isChoosing {
            CityPicker(canCancel: weather.city != nil) { city in
                if let city { weather.choose(city) }
                isChoosing = false
            }
        } else if let report = weather.report {
            VStack(alignment: .leading, spacing: 12) {
                header(report)
                Card { hours(report) }
                Card { days(report) }
                Link("Datos de Open-Meteo", destination: URL(string: "https://open-meteo.com/")!)
                    .font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else {
            VStack {
                VistaVacia(icono: weather.hasFailed ? "wifi.slash" : "cloud.sun", texto: weather.hasFailed ? "No se ha podido leer la previsión" : "Cargando la previsión…",
                           detalle: weather.hasFailed ? "Se volverá a probar en un minuto" : nil)
                Button("Cambiar de ciudad") { isChoosing = true }.font(.callout)
            }
        }
    }

    private func header(_ report: Weather.Report) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Button { isChoosing = true } label: {
                    HStack(spacing: 4) {
                        Text(weather.city?.name ?? "").font(.title3.weight(.semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Cambiar de ciudad")
                Text(report.sky.text)
                Text("Sensación \(report.feelsLike.degrees) · Humedad \(report.humidity) % · Viento \(wind(report.wind))")
                    .font(.caption).foregroundStyle(.secondary)
                // Sin conexión se ve la última que se leyó.
                if weather.hasFailed { Text("Sin conexión, de las \(report.date.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.orange) }
            }
            Spacer(minLength: 8)
            SkyIcon(sky: report.sky).font(.system(size: 30))
            Text(report.temperature.degrees).font(.system(size: 40, weight: .semibold).monospacedDigit())
        }
    }

    private func wind(_ speed: Double) -> String {
        Measurement(value: speed, unit: UnitSpeed.kilometersPerHour).formatted(.measurement(width: .abbreviated, usage: .general, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    private func hours(_ report: Weather.Report) -> some View {
        var hour = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .narrow))
        hour.timeZone = report.zone
        return HStack(spacing: 0) {
            ForEach(report.hours.prefix(8)) { item in
                VStack(spacing: 5) {
                    Text(item.id, format: hour).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    SkyIcon(sky: item.sky).font(.system(size: 16)).frame(height: 18)
                    Text(item.temperature.degrees).font(.callout.weight(.medium).monospacedDigit())
                    Text(item.rain >= 10 ? "\(item.rain) %" : " ").font(.caption2.monospacedDigit()).foregroundStyle(.cyan)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func days(_ report: Weather.Report) -> some View {
        let low = report.days.map(\.low).min() ?? 0, high = report.days.map(\.high).max() ?? 1
        var name = Date.FormatStyle.dateTime.weekday(.wide)
        name.timeZone = report.zone
        return VStack(spacing: 7) {
            ForEach(Array(report.days.enumerated()), id: \.element.id) { index, day in
                HStack(spacing: 8) {
                    Text(index == 0 ? "Hoy" : primeraMayuscula(day.id.formatted(name))).frame(width: 78, alignment: .leading)
                    SkyIcon(sky: day.sky).frame(width: 24)
                    Text(day.rain >= 10 ? "\(day.rain) %" : " ").font(.caption.monospacedDigit()).foregroundStyle(.cyan).frame(width: 36, alignment: .trailing)
                    Text(day.low.degrees).monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    TemperatureBar(low: day.low, high: day.high, range: low...max(high, low + 1))
                    Text(day.high.degrees).monospacedDigit().frame(width: 34, alignment: .trailing)
                }
            }
        }
    }
}

/// Las temperaturas de un día dentro de las de toda la semana.
private struct TemperatureBar: View {
    let low: Double
    let high: Double
    let range: ClosedRange<Double>

    var body: some View {
        GeometryReader { area in
            let span = range.upperBound - range.lowerBound
            let left = (low - range.lowerBound) / span * area.size.width
            Capsule().fill(.quaternary)
            Capsule().fill(LinearGradient(colors: [.cyan, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                .frame(width: max(5, (high - low) / span * area.size.width))
                .offset(x: min(left, area.size.width - 5))
        }
        .frame(height: 5)
    }
}

private struct CityPicker: View {
    let canCancel: Bool
    let choose: (City?) -> Void
    @State private var text = ""
    @State private var found: [City]?
    @State private var hasFailed = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("¿De qué ciudad?", systemImage: "mappin.and.ellipse").font(.headline)
                Spacer()
                if canCancel { Button("Cancelar") { choose(nil) }.font(.callout) }
            }
            TextField("Escribe el nombre", text: $text).textFieldStyle(.roundedBorder).focused($isFocused)
            if let found, !found.isEmpty {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(found) { city in
                            RowButton { choose(city) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(city.name).fontWeight(.medium)
                                    Text(city.region).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else {
                VistaVacia(icono: "magnifyingglass", texto: hasFailed ? "No se ha podido buscar" : found == nil ? "Busca tu ciudad" : "Ninguna se llama así",
                           detalle: hasFailed ? "Mira si tienes conexión" : found == nil ? "La previsión es de Open-Meteo, que solo recibe la posición de la ciudad" : nil)
            }
        }
        .onAppear { isFocused = true }
        .task(id: text) {
            let name = text.trimmingCharacters(in: .whitespaces)
            guard name.count > 1 else { return (found, hasFailed) = (nil, false) }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let cities = await Weather.search(name)
            if !Task.isCancelled { (found, hasFailed) = (cities, cities == nil) }
        }
    }
}

/// Una fila que se ilumina bajo el puntero.
struct RowButton<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.primary.opacity(isHovered ? 0.1 : 0), in: .rect(cornerRadius: 10, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
