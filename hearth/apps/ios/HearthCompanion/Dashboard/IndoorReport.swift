import Charts
import SwiftUI

struct IndoorReport: View {
    @State private var period = "day"
    var body: some View {
        VStack(spacing: 6) {
            Picker("History", selection: $period) {
                ForEach(["day", "week", "month", "year"], id: \.self) { Text($0.readable).tag($0) }
            }.pickerStyle(.segmented).padding(.horizontal)
            Remote(Wire.IndoorClimate.self, "/indoor-climate?period=" + period) { report in
                HomePage {
                    if report.rooms.isEmpty {
                        Panel {
                            Intro(
                                icon: "sensor.fill", title: "No indoor readings",
                                caption: report.status == "not-configured"
                                    ? "Choose your sensors in Connections."
                                    : "Check your sensors in Home Assistant.")
                            NavigationLink("Connections", value: Destination.connections)
                        }
                    }
                    ForEach(report.rooms) { room in
                        Heading(room.label)
                        if let value = room.temperature {
                            RoomChart(report: report, reading: value, temperature: true)
                        }
                        if let value = room.humidity {
                            RoomChart(report: report, reading: value, temperature: false)
                        }
                    }
                    if let stamp = HomeClock.instant(report.fetchedAt) {
                        Text("Home Assistant · \(stamp.formatted(.relative(presentation: .named)))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct IndoorPoint: Identifiable {
    let id: Date
    let mean: Double
    let low: Double
    let high: Double
    let segment: Int

    static func points(_ samples: [Wire.IndoorSample], interval: Int) -> [IndoorPoint] {
        var segment = 0
        var previous: Date?
        return samples.compactMap { sample in
            guard let time = HomeClock.instant(sample.at), let mean = sample.mean else {
                segment += 1
                return nil
            }
            if let previous, time.timeIntervalSince(previous) > Double(interval) * 1.6 { segment += 1 }
            previous = time
            return .init(
                id: time, mean: mean, low: sample.min ?? mean, high: sample.max ?? mean, segment: segment)
        }
    }
}

private struct RoomChart: View {
    let report: Wire.IndoorClimate
    let reading: Wire.IndoorReading
    let temperature: Bool
    @Environment(Household.self) private var home
    @State private var chosen: Date?
    private var label: String { temperature ? "Temperature" : "Humidity" }
    private var unit: String { temperature ? "°C" : "%" }
    private var tint: Color { temperature ? .orange : .blue }

    var body: some View {
        let points = IndoorPoint.points(reading.samples, interval: report.intervalSeconds)
        let selected = chosen.flatMap { time in
            points.min { abs($0.id.timeIntervalSince(time)) < abs($1.id.timeIntervalSince(time)) }
        }
        Panel {
            HStack {
                Label(label, systemImage: temperature ? "thermometer.medium" : "drop.fill")
                    .font(.headline).foregroundStyle(tint)
                Spacer()
                if let value = selected?.mean ?? reading.value {
                    Text(format(value)).font(.title3.bold().monospacedDigit())
                }
            }
            if let selected {
                Text(home.clock.format(selected.id, .dateTime.day().month().hour().minute()))
                    .font(.caption).foregroundStyle(.secondary)
            } else if reading.status != "current" {
                Quiet(
                    "Reading \(reading.status.readable.lowercased()) · \(home.clock.stamp(reading.reportedAt))",
                    icon: "clock")
            }
            if let start = HomeClock.instant(report.start), let end = HomeClock.instant(report.end),
                start < end, !points.isEmpty
            {
                plot(points, selected: selected, start: start, end: end)
                if let low = points.map(\.low).min(), let high = points.map(\.high).max() {
                    LabeledContent("Range", value: format(low) + " – " + format(high)).font(.callout)
                }
            } else {
                Quiet("No recorded history for this period.", icon: "chart.xyaxis.line")
            }
        }
    }
    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + unit
    }

    private func plot(_ points: [IndoorPoint], selected: IndoorPoint?, start: Date, end: Date) -> some View {
        let bottom = floor((points.map(\.low).min() ?? 0) - 0.3)
        let top = max(bottom + 2, ceil((points.map(\.high).max() ?? 1) + 0.3))
        return Chart {
            ForEach(points) { p in
                AreaMark(
                    x: .value("Time", p.id), yStart: .value("Low", p.low), yEnd: .value("High", p.high),
                    series: .value("Readings", p.segment)
                ).foregroundStyle(tint.opacity(0.12))
                LineMark(
                    x: .value("Time", p.id), y: .value(label, p.mean), series: .value("Readings", p.segment)
                )
                .foregroundStyle(tint).lineStyle(.init(lineWidth: 2))
            }
            if let spot = selected ?? (points.count == 1 ? points.first : nil) {
                RuleMark(x: .value("Selected", spot.id)).foregroundStyle(.secondary)
                PointMark(x: .value("Time", spot.id), y: .value(label, spot.mean)).foregroundStyle(tint)
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: bottom...top)
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 6)) }
        .chartXAxis {
            AxisMarks(values: labels(start: start, end: end)) { value in
                AxisGridLine()
                if let date = value.as(Date.self) {
                    AxisValueLabel { Text(tick(date)).font(.caption2) }
                }
            }
        }
        .chartXSelection(value: $chosen)
        .frame(height: 190)
        .accessibilityLabel(label + " history")
    }

    private func tick(_ date: Date) -> String {
        switch report.period {
        case "day": home.clock.format(date, .dateTime.hour())
        case "week": home.clock.format(date, .dateTime.weekday(.abbreviated))
        case "month": home.clock.format(date, .dateTime.day().month(.abbreviated))
        default: home.clock.format(date, .dateTime.month(.abbreviated))
        }
    }
    private func labels(start: Date, end: Date) -> [Date] {
        let cal = home.clock.calendar
        let component: Calendar.Component =
            report.period == "day" ? .hour : report.period == "year" ? .month : .day
        let distance = ["day": 4, "week": 1, "month": 7, "year": 2][report.period] ?? 1
        var next =
            component == .month
            ? cal.dateInterval(of: .month, for: start)?.start ?? start : cal.startOfDay(for: start)
        var labels: [Date] = []
        for _ in 0..<16 {
            if next > end { break }
            if next >= start { labels.append(next) }
            guard let increment = cal.date(byAdding: component, value: distance, to: next) else { break }
            next = increment
        }
        return labels
    }
}
