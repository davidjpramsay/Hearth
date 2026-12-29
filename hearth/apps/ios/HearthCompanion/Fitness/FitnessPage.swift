import SwiftUI

extension Wire.FitnessWorkout {
    static let activities = ["running", "swimming", "weights", "class"]
    static let weekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    static func name(_ type: String) -> String { type == "class" ? "Fitness class" : type.readable }
    var icon: String {
        switch activity {
        case "weights": "dumbbell.fill"
        case "class": "figure.mixed.cardio"
        case "swimming": "figure.pool.swim"
        default: "figure.run"
        }
    }
    var accent: Color {
        switch activity {
        case "weights": .heather
        case "class": .coral
        case "swimming": .lake
        default: .pine
        }
    }
    var summary: String {
        [
            distanceKm.map { $0.formatted() + " km" }, durationMinutes.map { "\($0) min" },
            exercises.isEmpty ? nil : exercises.count == 1 ? "1 exercise" : "\(exercises.count) exercises",
        ]
        .compactMap { $0 }.joined(separator: " · ")
    }
}

struct FitnessPage: View {
    @Environment(Household.self) private var home
    @State private var selected: String?
    var body: some View {
        Remote(Wire.FitnessOverview.self, "/fitness") { data in
            let day = selected ?? data.localDate
            HomePage {
                if data.people.isEmpty {
                    ContentUnavailableView(
                        "Ready to move?", systemImage: "figure.run",
                        description: Text("Choose people and add a weekly workout. Goals are optional."))
                } else {
                    HStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { i in
                            let key = home.clock.adding(i, to: data.weekStart)
                            Button {
                                selected = key == data.localDate ? nil : key
                            } label: {
                                VStack(spacing: 5) {
                                    Text(String(Weekdays.labels[i].prefix(1))).font(.caption.weight(.medium))
                                    Text(String(Int(key.suffix(2)) ?? 1)).font(.headline)
                                }.frame(maxWidth: .infinity, minHeight: 58)
                                    .foregroundStyle(key == day ? Color.white : Color.primary)
                                    .background(
                                        key == day ? Color.pine : Color.secondary.opacity(0.09),
                                        in: .rect(cornerRadius: 14)
                                    )
                                    .overlay {
                                        if key == data.localDate && day != key {
                                            RoundedRectangle(cornerRadius: 14).stroke(.tint)
                                        }
                                    }.contentShape(.rect)
                            }.buttonStyle(.plain)
                                .accessibilityLabel(home.clock.dayLabel(key))
                                .accessibilityAddTraits(key == day ? .isSelected : [])
                        }
                    }
                    Heading(day == data.localDate ? "Today’s workouts" : home.clock.dayLabel(day))
                    ForEach(data.people, id: \.person.id) { person in
                        FitnessPersonCard(person: person, date: day, today: data.localDate)
                    }
                    Quiet("Streaks count completed workout days. Rest days keep your streak.", icon: "flame")
                }
                NavigationLink(value: Destination.fitnessSettings) {
                    Label("Manage fitness", systemImage: "slider.horizontal.3")
                }
            }.onChange(of: data.weekStart) { selected = nil }
        }.toolbar {
            NavigationLink(value: Destination.fitnessSettings) {
                Label("Manage fitness", systemImage: "slider.horizontal.3")
            }
        }
    }
}

private struct FitnessPersonCard: View {
    @Environment(Household.self) private var home
    let person: Wire.FitnessOverviewPeopleItem
    let date: String
    let today: String
    private var profile: Wire.FitnessPerson { person.person }

    var body: some View {
        Panel {
            HStack {
                Avatar(profile.displayName, path: profile.avatarUrl, color: profile.color)
                Text(profile.displayName).font(.title3.bold())
                Spacer()
                Label("\(person.streak.current)", systemImage: "flame.fill").font(.headline)
                    .foregroundStyle(.orange).accessibilityLabel(
                        "Streak \(person.streak.current) scheduled days. Best \(person.streak.best).")
            }
            if !person.weeklyFocus.isEmpty {
                Text(person.weeklyFocus).font(.callout).foregroundStyle(.secondary)
            }
            if let schedule = person.days.first(where: { $0.localDate == date }), !schedule.sessions.isEmpty {
                ForEach(schedule.sessions, id: \.workout.id) { session in
                    let workout = session.workout
                    Divider()
                    HStack {
                        NavigationLink {
                            WorkoutDetail(session: session)
                        } label: {
                            Intro(
                                icon: workout.icon, title: workout.title,
                                caption: session.goal?.title ?? workout.summary.orNil, tint: workout.accent)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }.buttonStyle(.plain)
                        if date == today {
                            Tick(
                                title: workout.title, done: session.isCompleted,
                                locked: schedule.planRevision == 0
                            ) { key in
                                let command = Wire.SetFitnessCompletion(
                                    localDate: date, memberId: profile.id, workoutId: workout.id,
                                    isCompleted: !session.isCompleted, requestId: key,
                                    planRevision: schedule.planRevision,
                                    expectedVersion: session.version)
                                try await home.save("/fitness/completion", command, method: "PUT")
                            }
                        } else if session.isCompleted {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                                .accessibilityLabel("Complete")
                        }
                    }
                }
            } else {
                Quiet("Rest day", icon: "leaf")
            }
            if !person.goals.isEmpty {
                Divider()
                DisclosureGroup("Goals") {
                    ForEach(person.goals) { goal in
                        VStack(alignment: .leading, spacing: 5) {
                            Label(goal.title, systemImage: goal.achieved ? "checkmark.seal.fill" : "target")
                                .font(.headline)
                            if let focus = goal.weeklyFocus?.orNil { Text(focus) }
                            if let date = goal.targetDate {
                                Text("Target " + home.clock.dayLabel(date)).font(.subheadline)
                            }
                            ForEach(goal.routine) { item in
                                Text(item.title + " · " + Weekdays.summary(item.days)).font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                    }
                }
            }
        }
    }
}

private struct WorkoutDetail: View {
    let session: Wire.FitnessSession
    var workout: Wire.FitnessWorkout { session.workout }
    var body: some View {
        HomePage {
            Panel {
                Intro(
                    icon: workout.icon, title: Wire.FitnessWorkout.name(workout.activity),
                    caption: Weekdays.summary(workout.days), tint: workout.accent)
                if let goal = session.goal { Label(goal.title, systemImage: "target") }
                if !workout.summary.isEmpty { Text(workout.summary).font(.headline) }
                if !workout.notes.isEmpty { Text(workout.notes) }
            }
            if !workout.exercises.isEmpty {
                Heading("Exercises")
                if workout.exercises.contains(where: { $0.libraryExerciseId != nil }) {
                    Remote(Wire.FitnessLibrary.self, "/fitness/exercises") { library in
                        WorkoutSteps(workout: workout, library: library.exercises)
                    }
                } else {
                    WorkoutSteps(workout: workout, library: [])
                }
            }
        }.navigationTitle(workout.title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct WorkoutSteps: View {
    let workout: Wire.FitnessWorkout
    let library: [Wire.FitnessLibraryExercise]
    var body: some View {
        ForEach(workout.exercises) { exercise in
            let stored = library.first { $0.id == exercise.libraryExerciseId }
            Panel {
                Text(stored?.name ?? exercise.name).font(.headline)
                let numbers = [
                    exercise.weightKg.map { $0.formatted() + " kg" },
                    exercise.sets.map { "\($0) sets" }, exercise.reps.map { "\($0) reps" },
                ].compactMap { $0 }
                if !numbers.isEmpty {
                    Text(numbers.joined(separator: " · ")).font(.callout).fontWeight(.medium)
                }
                if let instructions = stored?.instructions.orNil { Text(instructions) }
                if let clip = stored?.demonstration {
                    WatchExercise(id: clip.id, instructions: stored?.instructions ?? "")
                }
            }
        }
    }
}
