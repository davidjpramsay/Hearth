import SwiftUI

struct RoutinePage: View {
    @Environment(Household.self) private var home
    let afternoon: Bool
    private var path: String { afternoon ? "/afternoon-routine" : "/morning-routine" }
    private var settings: Destination { afternoon ? .afternoonSettings : .morningSettings }
    var body: some View {
        Remote(Wire.MorningOverview.self, path) { view in
            HomePage {
                if let profile = view.profileId {
                    if view.countdownEnabled {
                        CountdownPanel(view: view, afternoon: afternoon).id(view.generatedAt)
                    } else {
                        Heading(
                            profile == "schoolDays" ? "School days" : "Weekends",
                            home.clock.dayLabel(view.localDate))
                    }
                    if view.people.isEmpty {
                        Quiet("Choose who’s getting ready in settings.", icon: "person.2")
                    }
                    ForEach(view.people, id: \.person.id) { row in
                        let steps = row.steps.filter {
                            $0.choreTemplateId == nil || ($0.chore != nil && home.enabled.chores)
                        }
                        let completed = steps.filter(\.isCompleted).count
                        Panel {
                            HStack {
                                Avatar(
                                    row.person.displayName, path: row.person.avatarUrl,
                                    color: row.person.color)
                                Heading(row.person.displayName, "\(completed) of \(steps.count)")
                                if completed == steps.count && !steps.isEmpty {
                                    Image(systemName: "star.fill").foregroundStyle(.yellow)
                                        .accessibilityLabel("Finished")
                                }
                            }
                            if steps.isEmpty {
                                Quiet("No steps scheduled")
                            } else {
                                ProgressView(value: Double(completed), total: Double(steps.count)).tint(
                                    Color(hearth: row.person.color))
                            }
                            ForEach(steps) { step in
                                HStack(spacing: 6) {
                                    Tick(
                                        title: step.title, done: step.isCompleted,
                                        locked: step.chore?.locked == true
                                    ) { key in
                                        try await home.toggleStep(
                                            step, member: row.person.id, view: view, afternoon: afternoon,
                                            requestID: key)
                                    }.id(step)
                                    Text(step.title).strikethrough(step.isCompleted).frame(
                                        maxWidth: .infinity, alignment: .leading)
                                    if step.chore != nil {
                                        Image(systemName: "link").foregroundStyle(.secondary)
                                            .accessibilityLabel("Linked chore")
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Panel { Quiet("No routine planned for today.", icon: "sun.max") }
                }
                if home.enabled.dailyVerse {
                    Remote(Wire.DailyVerseSummary?.self, "/daily-verse") { verse in
                        if let verse { VerseCard(verse: verse) }
                    }
                }
            }
        }.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: settings) { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Edit routine")
            }
        }
    }

}

private struct CountdownPanel: View {
    let view: Wire.MorningOverview
    let afternoon: Bool
    @Environment(Household.self) private var home
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var received = Date()
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let clock = home.clock
            let now = (HomeClock.instant(view.generatedAt) ?? received).addingTimeInterval(
                max(0, time.date.timeIntervalSince(received)))
            let start = clock.date(view.localDate, at: view.startTime)
            let end = clock.date(view.localDate, at: view.endTime)
            let seconds = max(0, Int(ceil(end.timeIntervalSince(now))))
            let fraction = min(1, max(0, end.timeIntervalSince(now) / max(1, end.timeIntervalSince(start))))
            HStack(spacing: 20) {
                GeometryReader { proxy in
                    ZStack(alignment: .bottom) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(.white).frame(height: proxy.size.height * fraction)
                            .animation(reduce ? nil : .linear(duration: 0.8), value: fraction)
                    }
                }.frame(width: 18, height: 94).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Label(
                        view.profileId == "schoolDays" ? "School days" : "Weekends",
                        systemImage: afternoon ? "sun.horizon.fill" : "sunrise.fill"
                    )
                    .font(.headline)
                    Text(
                        now < start
                            ? "Starts at " + clock.time(start)
                            : seconds == 0 ? "Time’s up" : "\(seconds / 60):" + HomeClock.padded(seconds % 60)
                    )
                    .font(.title.bold().monospacedDigit())
                    Text("Ready by " + clock.time(end)).font(.callout)
                }
                Spacer()
            }.foregroundStyle(.white).padding(20)
                .background((afternoon ? Color.ochre : Color.lake).gradient, in: .rect(cornerRadius: 24))
        }
    }
}
