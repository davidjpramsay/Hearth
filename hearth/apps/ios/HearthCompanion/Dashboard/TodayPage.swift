import SwiftUI

struct TodayPage: View {
    @Environment(Household.self) private var home
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        Remote(Wire.TodaySummary.self, "/today?date=\(home.clock.today)") { day in
            HomePage {
                DayBanner(day: day)
                if let notice = day.notice, day.sections.notice, home.enabled.notices {
                    Label(notice, systemImage: "megaphone.fill").font(.headline)
                        .padding().frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.14), in: .rect(cornerRadius: 18))
                }
                shortcuts
                if home.enabled.calendar {
                    Panel {
                        PageLink(
                            route: .calendar, title: "Up next",
                            trailing: day.calendarRefreshing ? nil : "\(day.events.count)")
                        if day.calendarRefreshing {
                            ProgressView().controlSize(.small).accessibilityLabel("Updating calendar")
                        }
                        if let status = day.statusMessage, day.freshness != "current" {
                            Quiet(status, icon: "exclamationmark.triangle")
                        }
                        if day.events.isEmpty { Quiet("No plans today", icon: "calendar") }
                        ForEach(day.events.prefix(4)) { event in EventRow(event: event) }
                    }
                }
                if home.enabled.chores {
                    let pending = day.chores.filter { $0.state == "pending" }
                    Panel {
                        PageLink(route: .chores, title: "Chores", trailing: "\(pending.count) left")
                        if pending.isEmpty { Quiet("All caught up") }
                        ForEach(pending.prefix(5)) { chore in ChoreRow(item: chore, showPerson: true) }
                    }
                }
                if home.enabled.reminders, day.sections.reminders, let reminders = day.reminderSummary {
                    Panel {
                        PageLink(
                            route: .reminders, title: "Reminders", trailing: "\(reminders.openCount) open")
                        if reminders.items.isEmpty { Quiet("Nothing due") }
                        ForEach(reminders.items) { reminder in
                            NavigationLink(value: Destination.reminders) {
                                HStack {
                                    Text(reminder.title).multilineTextAlignment(.leading)
                                    Spacer()
                                    if reminder.hasDueTime, let at = reminder.dueAt {
                                        Text(home.clock.time(at)).font(.subheadline).foregroundStyle(
                                            .secondary)
                                    }
                                }.frame(minHeight: 34).contentShape(.rect)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if home.enabled.meals, day.sections.dinner, let dinner = day.dinner {
                    link(.meals, "Dinner", dinner)
                }
                if home.enabled.lists, day.sections.listSummary, let list = day.listSummary {
                    link(.lists, list.name, "\(list.remainingCount) remaining")
                }
                if home.enabled.photos, day.sections.photo, let photo = day.photo {
                    NavigationLink(value: Destination.photos) {
                        Color.secondary.opacity(0.08)
                            .aspectRatio(photo.orientation == "portrait" ? 0.92 : 1.46, contentMode: .fit)
                            .overlay {
                                FamilyImage(path: photo.url, size: 1250) {
                                    Quiet("Open photos", icon: "photo")
                                }
                            }.clipShape(.rect(cornerRadius: 24))
                    }.buttonStyle(.plain).accessibilityLabel(photo.alt)
                }
                if home.enabled.dailyVerse, day.sections.dailyVerse, let verse = day.dailyVerse {
                    VerseCard(verse: verse)
                }
                NavigationLink(value: Destination.todaySettings) {
                    Label("Customise Today", systemImage: "slider.horizontal.3").font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Destination.family) {
                    HStack(spacing: -5) {
                        ForEach(home.members.prefix(4)) { member in
                            Avatar(member, size: 29).overlay { Circle().stroke(.background, lineWidth: 1.5) }
                        }
                    }
                }.accessibilityLabel("Household and people")
            }
        }
    }

    @ViewBuilder private var shortcuts: some View {
        let routes: [Destination] = [.morningRoutine, .afternoonRoutine, .fitness, .lists]
        let available = routes.filter { $0.available(home) }
        if !available.isEmpty {
            let wideText = typeSize.isAccessibilitySize
            let columns = wideText ? 1 : min(available.count, typeSize >= .xLarge ? 2 : 4)
            let layout = wideText ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 7))
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8
            ) {
                ForEach(available) { route in
                    NavigationLink(value: route) {
                        layout {
                            Emblem(icon: route.icon, tint: route.tint, size: 38)
                            Text(route.title).font(.caption.weight(.semibold))
                                .multilineTextAlignment(wideText ? .leading : .center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(
                            maxWidth: .infinity, minHeight: wideText ? 54 : 70,
                            alignment: wideText ? .leading : .center
                        )
                        .contentShape(.rect)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    private func link(_ route: Destination, _ name: String, _ caption: String) -> some View {
        NavigationLink(value: route) {
            Panel {
                HStack {
                    Intro(icon: route.icon, title: name, caption: caption, tint: route.tint)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
            }
        }.buttonStyle(.plain)
    }
}

private struct DayBanner: View {
    @Environment(Household.self) private var home
    let day: Wire.TodaySummary
    var body: some View {
        EqualPair {
            VStack(alignment: .leading, spacing: 6) {
                Label(home.home.name, systemImage: "house.fill").font(.subheadline.bold()).foregroundStyle(
                    .white.opacity(0.85))
                Text(home.clock.format(home.clock.date(day.localDate), .dateTime.weekday(.wide)))
                    .font(.title.weight(.bold))
                Text(home.clock.format(home.clock.date(day.localDate), .dateTime.day().month(.wide)))
                    .font(.headline.weight(.medium))
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let weather = day.weather, home.enabled.weather {
                NavigationLink(value: Destination.weather) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: weatherSymbol(weather.condition)).symbolRenderingMode(
                                .multicolor)
                            Text("\(weather.temperatureCelsius)°")
                        }.font(.title.bold())
                        Text(weather.condition.readable).font(.subheadline.weight(.medium))
                    }.padding(12).background(Color.white.opacity(0.12), in: .rect(cornerRadius: 16))
                }.buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white).padding(21).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.29, blue: 0.23), .pine,
                    Color(red: 0.17, green: 0.43, blue: 0.35),
                ], startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .overlay(alignment: .trailing) {
                Image("Fern").renderingMode(.template).resizable().scaledToFit().frame(width: 120)
                    .rotationEffect(.degrees(-20)).offset(y: 24).foregroundStyle(.white.opacity(0.07))
                    .accessibilityHidden(true)
            }
        }.clipShape(.rect(cornerRadius: 26))
    }
}

struct PageLink: View {
    let route: Destination
    let title: String
    var trailing: String?
    var body: some View {
        NavigationLink(value: route) {
            HStack {
                Text(title).font(.title3.bold()).foregroundStyle(.primary)
                Spacer()
                if let trailing { Text(trailing).font(.subheadline).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tint)
            }.frame(minHeight: 32).contentShape(.rect)
        }.buttonStyle(.plain)
    }
}

struct VerseCard: View {
    let verse: Wire.DailyVerseSummary
    @State private var expanded = false
    var body: some View {
        Button {
            expanded = true
        } label: {
            Panel {
                Label("Daily verse", systemImage: "book.fill").font(.headline).foregroundStyle(.tint)
                Text(verse.text).font(.body).lineLimit(4)
                Text(verse.reference + " · " + verse.translation).font(.footnote).foregroundStyle(.secondary)
            }.multilineTextAlignment(.leading)
        }.buttonStyle(.plain)
            .sheet(isPresented: $expanded) {
                SheetFrame(title: "Daily verse", cancel: "Done") {
                    HomePage {
                        Text(verse.text).font(.title2.weight(.medium)).lineSpacing(8)
                        Text(verse.reference + " · " + verse.translation).foregroundStyle(.secondary)
                    }
                }.presentationDetents([.medium, .large])
            }
    }
}

func weatherSymbol(_ condition: String) -> String {
    let name = condition.lowercased()
    if name.contains("storm") || name.contains("thunder") { return "cloud.bolt.rain.fill" }
    if name.contains("rain") || name.contains("drizzle") || name.contains("shower") {
        return "cloud.rain.fill"
    }
    if name.contains("partly") { return "cloud.sun.fill" }
    if name.contains("cloud") || name.contains("overcast") { return "cloud.fill" }
    if name.contains("snow") { return "cloud.snow.fill" }
    if name.contains("fog") { return "cloud.fog.fill" }
    return "sun.max.fill"
}
