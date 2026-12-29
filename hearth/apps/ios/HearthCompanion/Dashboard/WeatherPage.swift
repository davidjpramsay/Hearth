import Charts
import SwiftUI

struct WeatherPage: View {
    @Environment(Household.self) private var home
    @State private var inside = false
    var body: some View {
        VStack(spacing: 6) {
            Picker("Weather view", selection: $inside) {
                Text("Outdoors").tag(false)
                Text("Indoors").tag(true)
            }.pickerStyle(.segmented).padding(.horizontal)
            if inside {
                IndoorReport()
            } else {
                Remote(Wire.WeatherForecast.self, "/weather") { forecast in Outdoors(forecast: forecast) }
            }
        }.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Destination.connections) {
                    Image(systemName: "slider.horizontal.3")
                }.accessibilityLabel("Weather settings")
            }
        }
    }
}

private struct Outdoors: View {
    let forecast: Wire.WeatherForecast
    @Environment(Household.self) private var home
    @State private var selectedDay: String?
    @State private var metric = ForecastMetric.temperature
    private var day: String { selectedDay ?? home.clock.today }

    var body: some View {
        HomePage {
            if forecast.freshness != "current", let message = forecast.statusMessage {
                Quiet(message, icon: "exclamationmark.triangle")
            }
            if let current = forecast.current {
                conditions(current)
            } else if forecast.configured == false {
                Panel {
                    Intro(
                        icon: "location.fill", title: "Choose a location",
                        caption: "Pick your home town in Connections to see a forecast.", tint: .lake)
                    NavigationLink("Weather settings", value: Destination.connections)
                }
            } else {
                Quiet("No current reading", icon: "cloud")
            }

            if !forecast.hourly.isEmpty {
                Panel {
                    let days = Array(Set(forecast.hourly.map { String($0.time.prefix(10)) })).sorted()
                    if days.count > 1 {
                        Picker("Day", selection: Binding(get: { day }, set: { selectedDay = $0 })) {
                            ForEach(days, id: \.self) { value in
                                Text(value == home.clock.today ? "Today" : home.clock.dayLabel(value)).tag(
                                    value)
                            }
                        }.pickerStyle(.segmented)
                    }
                    MetricPicker(selected: $metric)
                    OutlookChart(
                        hours: forecast.hourly.filter { $0.time.hasPrefix(day) }, metric: metric, day: day)
                }
            }
            if !forecast.daily.isEmpty {
                Panel {
                    Heading("Week ahead")
                    ForEach(forecast.daily, id: \.localDate) { row in
                        DisclosureGroup {
                            LabeledContent("Chance of rain", value: "\(row.precipitationProbabilityPercent)%")
                            if let speed = row.maxWindSpeedKph {
                                LabeledContent("Wind", value: "\(speed) km/h")
                            }
                            Text(row.label).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: weatherSymbol(row.condition)).symbolRenderingMode(
                                    .multicolor
                                )
                                .font(.title3).frame(width: 32).accessibilityLabel(row.label)
                                Text(
                                    row.localDate == home.clock.today
                                        ? "Today"
                                        : home.clock.format(
                                            home.clock.date(row.localDate),
                                            .dateTime.weekday(.abbreviated).day()))
                                Spacer()
                                Text("\(row.lowTemperatureCelsius)°").foregroundStyle(.secondary)
                                Text("\(row.highTemperatureCelsius)°").fontWeight(.semibold)
                            }.frame(minHeight: 40).monospacedDigit()
                        }
                    }
                }
            }
            if forecast.source == "open-meteo"
                || forecast.daily.contains(where: { $0.source == "open-meteo" })
            {
                Link("Weather data by Open-Meteo", destination: URL(string: "https://open-meteo.com/")!).font(
                    .footnote)
            }
        }
    }

    private func conditions(_ now: Wire.WeatherCurrentConditions) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Label(forecast.locationLabel ?? home.home.name, systemImage: "location.fill").font(.headline)
            HStack {
                Text("\(now.temperatureCelsius)°").font(.system(.largeTitle, design: .rounded, weight: .bold))
                Spacer()
                Label(now.label, systemImage: weatherSymbol(now.condition)).font(.title3.bold())
                    .symbolRenderingMode(.multicolor)
            }
            Text("Feels like \(now.apparentTemperatureCelsius)°")
            Divider().overlay(.white.opacity(0.4))
            EqualPair {
                Label("\(now.precipitationProbabilityPercent)% rain", systemImage: "drop.fill")
                Label("\(now.windSpeedKph) km/h", systemImage: "wind")
            }.font(.subheadline.weight(.medium))
        }.padding(22).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [.lake, Color(red: 0.1, green: 0.24, blue: 0.34)], startPoint: .topTrailing,
                    endPoint: .bottomLeading), in: .rect(cornerRadius: 26))
    }
}

private struct MetricPicker: View {
    @Binding var selected: ForecastMetric
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                ForEach(ForecastMetric.allCases, id: \.self) { pill($0).fixedSize() }
            }
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible()), count: size.isAccessibilitySize ? 1 : 2)
            ) {
                ForEach(ForecastMetric.allCases, id: \.self) { pill($0) }
            }
        }.frame(maxWidth: .infinity)
    }

    private func pill(_ value: ForecastMetric) -> some View {
        let active = selected == value
        return Button {
            selected = value
        } label: {
            Text(value.rawValue).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(active ? Color.white : Color.primary)
                .background(active ? Color.pine : Color.secondary.opacity(0.12), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}

enum ForecastMetric: String, CaseIterable {
    case temperature = "Temp"
    case chance = "Rain chance"
    case amount = "Rainfall"
    case wind = "Wind"
    var unit: String {
        switch self {
        case .temperature: "°C"
        case .chance: "%"
        case .amount: " mm"
        case .wind: " km/h"
        }
    }
    var tint: Color {
        switch self {
        case .temperature: .orange
        case .chance: .blue
        case .amount: .teal
        case .wind: .purple
        }
    }
    func value(_ hour: Wire.HourlyWeatherForecast) -> Double {
        switch self {
        case .temperature: Double(hour.temperatureCelsius)
        case .chance: Double(hour.precipitationProbabilityPercent)
        case .amount: hour.precipitationMillimetres
        case .wind: Double(hour.windSpeedKph)
        }
    }
}

private struct OutlookChart: View {
    let hours: [Wire.HourlyWeatherForecast]
    let metric: ForecastMetric
    let day: String
    @Environment(Household.self) private var home
    @State private var picked: Double?
    @Environment(\.dynamicTypeSize) private var size
    private var times: [Double] { hours.map { Double($0.time.suffix(5).prefix(2)) ?? 0 } }
    private var domain: ClosedRange<Double> {
        if metric == .chance { return 0...100 }
        let values = hours.map(metric.value)
        let low = metric == .temperature ? floor((values.min() ?? 0) - 2) : 0
        return low...max(low + 1, ceil((values.max() ?? 0) + (metric == .temperature ? 2 : 0)))
    }
    var body: some View {
        if hours.isEmpty {
            Quiet("Hourly forecast unavailable", icon: "clock")
        } else {
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                let parts = home.clock.calendar.dateComponents([.hour, .minute], from: timeline.date)
                let now = Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
                let current = home.clock.key(timeline.date) == day
                let position = picked ?? (current ? now : 0)
                let nearest = times.indices.min { abs(times[$0] - position) < abs(times[$1] - position) } ?? 0
                let hour = hours[nearest]
                HStack {
                    Text(home.clock.time(String(hour.time.suffix(5)))).font(.subheadline)
                    Spacer()
                    Text(
                        metric.value(hour).formatted(.number.precision(.fractionLength(0...1))) + metric.unit
                    )
                    .font(.headline.monospacedDigit())
                }
                chart(now: current ? now : nil, chosen: picked == nil ? nil : nearest)
            }
            DisclosureGroup("Hourly details") {
                ForEach(hours, id: \.time) { hour in
                    LabeledContent(
                        home.clock.time(String(hour.time.suffix(5))),
                        value: metric.value(hour).formatted() + metric.unit
                    ).font(.callout)
                }
            }
        }
    }

    private func chart(now: Double?, chosen: Int?) -> some View {
        let values = times
        return Chart {
            ForEach(hours.indices, id: \.self) { index in
                let x = values[index]
                let y = metric.value(hours[index])
                if metric == .amount {
                    BarMark(x: .value("Hour", x), y: .value(metric.rawValue, y)).foregroundStyle(metric.tint)
                } else {
                    LineMark(x: .value("Hour", x), y: .value(metric.rawValue, y))
                        .foregroundStyle(metric.tint).lineStyle(.init(lineWidth: 3, lineCap: .round))
                }
            }
            if let chosen, hours.indices.contains(chosen) {
                RuleMark(x: .value("Selected", values[chosen])).foregroundStyle(.secondary)
                PointMark(
                    x: .value("Selected", values[chosen]),
                    y: .value(metric.rawValue, metric.value(hours[chosen]))
                )
                .symbolSize(80).foregroundStyle(metric.tint)
            } else if let now,
                let y = PlotMath.interpolate(time: now, keys: values, values: hours.map(metric.value))
            {
                PointMark(x: .value("Now", now), y: .value(metric.rawValue, y)).symbolSize(130)
                    .foregroundStyle(.primary)
                PointMark(x: .value("Now", now), y: .value(metric.rawValue, y)).symbolSize(64)
                    .foregroundStyle(metric.tint)
            }
        }
        .chartXScale(domain: 0.0...24.0)
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: size.isAccessibilitySize ? [0, 12, 24] : [0, 6, 12, 18, 24]) { point in
                AxisGridLine()
                if let n = point.as(Int.self) {
                    AxisValueLabel(anchor: n == 0 ? .topLeading : n == 24 ? .topTrailing : .top) {
                        Text(["12am", "6am", "12pm", "6pm", "12am"][n / 6]).font(.caption2)
                    }
                }
            }
        }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) }
        .chartXSelection(value: $picked)
        .frame(height: 185)
        .accessibilityLabel(metric.rawValue + " by hour")
    }
}

enum PlotMath {
    static func interpolate(time: Double, keys: [Double], values: [Double]) -> Double? {
        guard keys.count == values.count, let first = keys.first, let last = keys.last, time >= first,
            time <= last, let upper = keys.firstIndex(where: { $0 >= time })
        else { return nil }
        if upper == 0 || keys[upper] == time { return values[upper] }
        let delta = keys[upper] - keys[upper - 1]
        guard delta > 0 && delta <= 1 else { return nil }
        return values[upper - 1] + (values[upper] - values[upper - 1]) * (time - keys[upper - 1]) / delta
    }
}
