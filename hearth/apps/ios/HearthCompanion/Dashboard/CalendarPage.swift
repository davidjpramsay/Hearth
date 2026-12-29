import SwiftUI

extension Wire.CalendarEvent {
    func occurs(on day: String, clock: HomeClock) -> Bool {
        if allDay { return startLocalDate <= day && endLocalDate >= day }
        guard let start = HomeClock.instant(start), let end = HomeClock.instant(end) else { return false }
        return clock.key(start) <= day && clock.key(max(start, end.addingTimeInterval(-0.001))) >= day
    }
}

struct CalendarPage: View {
    @Environment(Household.self) private var home
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: String?
    @State private var month = false
    @State private var hidden = Set<String>()
    private var day: String { selected ?? home.clock.today }
    private var week: String { home.clock.monday(day) }
    var body: some View {
        VStack(spacing: 6) {
            Picker("Calendar view", selection: $month) {
                Text("Week").tag(false)
                Text("Month").tag(true)
            }.pickerStyle(.segmented).padding(.horizontal)
            if month {
                Remote(Wire.MonthSchedule.self, "/month?month=\(day.prefix(7))") { schedule in
                    calendar(
                        title: "\(schedule.displayMonth) \(schedule.displayYear)",
                        days: schedule.days.map(\.localDate),
                        events: schedule.events, calendars: schedule.calendars,
                        refreshing: schedule.calendarRefreshing,
                        message: schedule.freshness == "current" ? nil : schedule.statusMessage)
                }
            } else {
                Remote(Wire.WeekSchedule.self, "/week?start=\(week)") { schedule in
                    calendar(
                        title: schedule.displayRange, days: schedule.days.map(\.localDate),
                        events: schedule.events, calendars: schedule.calendars,
                        refreshing: schedule.calendarRefreshing,
                        message: schedule.freshness == "current" ? nil : schedule.statusMessage)
                }
            }
        }.toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Today") { selected = nil } }
        }
    }

    private func calendar(
        title: String, days: [String], events: [Wire.CalendarEvent], calendars: [Wire.CalendarSource],
        refreshing: Bool, message: String?
    ) -> some View {
        let visible = events.filter { !hidden.contains($0.calendarId) }
        let byDay = Dictionary(
            uniqueKeysWithValues: Set(days).map { key in
                (key, visible.filter { $0.occurs(on: key, clock: home.clock) })
            })
        return HomePage {
            Panel {
                IntervalBar(title: title, unit: month ? "month" : "week") { shift in
                    let clock = home.clock
                    selected =
                        month
                        ? clock.key(
                            clock.calendar.date(byAdding: .month, value: shift, to: clock.date(day))
                                ?? clock.date(day)) : clock.adding(shift * 7, to: day)
                }
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: 2), count: 7),
                    spacing: 4
                ) {
                    ForEach(Array(days.indices.prefix(7)), id: \.self) { index in
                        Text(home.clock.format(home.clock.date(days[index]), .dateTime.weekday(.narrow)))
                            .font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    ForEach(days, id: \.self) { key in
                        DayCell(
                            key: key, selected: key == day, inMonth: !month || key.prefix(7) == day.prefix(7),
                            showTitles: month && width == .regular && typeSize <= .xxLarge,
                            events: byDay[key] ?? []
                        ) { selected = key }
                    }
                }
            }
            if let message { Quiet(message, icon: "exclamationmark.triangle") }
            HStack {
                Heading(home.clock.dayLabel(day))
                if refreshing { ProgressView().accessibilityLabel("Updating calendar") }
                if !calendars.isEmpty {
                    Menu {
                        Button("Show all") { hidden = [] }
                        ForEach(calendars) { source in
                            Button {
                                hidden.toggle(source.id)
                            } label: {
                                Label(
                                    source.displayName,
                                    systemImage: hidden.contains(source.id) ? "circle" : "checkmark.circle")
                            }
                        }
                    } label: {
                        Image(
                            systemName: hidden.isEmpty
                                ? "line.3.horizontal.decrease.circle"
                                : "line.3.horizontal.decrease.circle.fill"
                        )
                        .font(.title2).frame(width: 44, height: 44)
                    }.accessibilityLabel("Filter calendars")
                }
            }
            Panel {
                let rows = byDay[day] ?? []
                if rows.isEmpty {
                    Quiet(
                        hidden.isEmpty ? "No plans on this day" : "No events in these calendars",
                        icon: "calendar")
                }
                ForEach(rows) { event in EventRow(event: event) }
            }
            if !month {
                ForEach(days.filter { $0 != day && !(byDay[$0] ?? []).isEmpty }, id: \.self) { key in
                    Panel {
                        Heading(home.clock.dayLabel(key))
                        ForEach(byDay[key] ?? []) { event in EventRow(event: event) }
                    }
                }
            }
        }
    }
}

private struct DayCell: View {
    @Environment(Household.self) private var home
    let key: String
    let selected: Bool
    let inMonth: Bool
    let showTitles: Bool
    let events: [Wire.CalendarEvent]
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(String(Int(key.suffix(2)) ?? 1))
                    .font(.callout.weight(key == home.clock.today || selected ? .heavy : .medium))
                    .lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(
                        selected ? Color.white : Color.primary)
                if showTitles {
                    MonthPreview(events: events, selected: selected)
                } else {
                    HStack(spacing: 2) {
                        ForEach(events.prefix(3)) { event in
                            Circle().fill(selected ? .white : Color(hearth: event.color)).frame(
                                width: 5, height: 5)
                        }
                    }.frame(height: 6)
                }
            }
            .padding(.vertical, showTitles ? 7 : 0)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                selected ? Color.pine : Color.secondary.opacity(showTitles ? 0.07 : 0),
                in: .rect(cornerRadius: 12)
            )
            .overlay {
                if !selected && key == home.clock.today {
                    RoundedRectangle(cornerRadius: 12).stroke(.tint)
                }
            }
            .opacity(inMonth ? 1 : 0.55)
            .contentShape(.rect)
        }.buttonStyle(.plain)
            .accessibilityLabel(home.clock.dayLabel(key))
            .accessibilityValue(events.count == 1 ? "1 event" : "\(events.count) events")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// Keep all cells the same height, even when calendars are filtered or a day is empty.
private struct MonthPreview: View {
    let events: [Wire.CalendarEvent]
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(0..<2, id: \.self) { index in
                if events.indices.contains(index) {
                    let event = events[index]
                    HStack(spacing: 4) {
                        Circle().fill(selected ? .white : Color(hearth: event.color)).frame(
                            width: 5, height: 5)
                        Text(event.title)
                    }
                } else {
                    Text(" ")
                }
            }
            Text(events.count > 2 ? "+\(events.count - 2) more" : " ").fontWeight(.semibold)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .font(.caption).lineLimit(1).padding(.horizontal, 5)
    }
}

struct IntervalBar: View {
    let title: String
    let unit: String
    let move: (Int) -> Void
    var body: some View {
        HStack(spacing: 4) {
            Button {
                move(-1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous \(unit)")
            Text(title).font(.headline).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            Button {
                move(1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next \(unit)")
        }.buttonStyle(.borderless)
    }
}

struct EventRow: View {
    @Environment(Household.self) private var home
    let event: Wire.CalendarEvent
    @State private var showing = false
    var body: some View {
        Button {
            showing = true
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 3).fill(Color(hearth: event.color)).frame(width: 5)
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.title).font(.body.weight(.medium))
                    Text(
                        event.allDay
                            ? "All day" : home.clock.time(event.start) + " – " + home.clock.time(event.end)
                    )
                    .font(.subheadline).foregroundStyle(.secondary)
                }.multilineTextAlignment(.leading)
                Spacer()
                if let member = event.owner { Avatar(member, size: 32) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }.frame(minHeight: 44).fixedSize(horizontal: false, vertical: true).contentShape(.rect)
        }.buttonStyle(.plain).sheet(isPresented: $showing) {
            SheetFrame(title: "Event", cancel: "Done") {
                HomePage {
                    Text(event.title).font(.title.bold())
                    Panel {
                        if event.allDay {
                            Label(
                                home.clock.dayLabel(event.startLocalDate) + " · All day",
                                systemImage: "calendar")
                            if event.startLocalDate != event.endLocalDate {
                                Text("Through " + home.clock.dayLabel(event.endLocalDate))
                            }
                        } else {
                            LabeledContent("Starts", value: home.clock.stamp(event.start))
                            LabeledContent("Ends", value: home.clock.stamp(event.end))
                        }
                        if let location = event.location {
                            Label(location, systemImage: "mappin.and.ellipse")
                        }
                        Label(event.sourceLabel, systemImage: "calendar")
                        if let owner = event.owner {
                            HStack {
                                Avatar(owner)
                                Text(owner.displayName)
                            }
                        }
                    }
                }
            }.presentationDetents([.medium, .large])
        }
    }
}

extension Set {
    mutating func toggle(_ choice: Element) {
        if !insert(choice).inserted { remove(choice) }
    }
}
