import SwiftUI

struct FitnessSettingsPage: View {
    var body: some View {
        Remote(Wire.FitnessSettings.self, "/fitness/settings") { current in
            FitnessPlans(settings: current)
        }.navigationBarTitleDisplayMode(.inline)
    }
}

extension Wire.FitnessConfiguration {
    mutating func select(_ people: [String]) {
        for id in people where !plans.contains(where: { $0.memberId == id }) {
            plans.append(.init(memberId: id, weeklyFocus: "", goals: [], workouts: []))
        }
        selectedMemberIds = people
    }
}
extension Wire.FitnessPersonPlan {
    mutating func removeGoal(_ id: String) {
        goals.removeAll { $0.id == id }
        for i in workouts.indices where workouts[i].goalId == id { workouts[i].goalId = nil }
    }
}

private struct FitnessPlans: View {
    @Environment(Household.self) private var home
    let settings: Wire.FitnessSettings
    @State private var draft: Wire.FitnessConfiguration
    @State private var version: Int
    @State private var focused: String?
    @State private var people = false
    @State private var reset = false

    init(settings: Wire.FitnessSettings) {
        self.settings = settings
        _draft = State(initialValue: settings.configuration)
        _version = State(initialValue: settings.revision)
        _people = State(initialValue: settings.configuration.selectedMemberIds.isEmpty)
    }
    private var selection: Binding<String> {
        Binding(
            get: {
                if let focused, draft.selectedMemberIds.contains(focused) { return focused }
                return draft.selectedMemberIds.first ?? ""
            }, set: { focused = $0 })
    }
    private var changed: Bool { draft != settings.configuration }

    var body: some View {
        Form {
            Section {
                DisclosureGroup("People (\(draft.selectedMemberIds.count))", isExpanded: $people) {
                    PeoplePicker(
                        selected: Binding(get: { draft.selectedMemberIds }, set: { draft.select($0) }))
                }
                NavigationLink {
                    FitnessLibraryPage()
                } label: {
                    Label("Exercise library", systemImage: "play.rectangle")
                }
            }
            if let index = draft.plans.firstIndex(where: { $0.memberId == selection.wrappedValue }) {
                Section {
                    Pills(
                        values: draft.selectedMemberIds, label: { home.member($0)?.displayName ?? "Member" },
                        selected: selection)
                }
                FitnessPlanForm(plan: $draft.plans[index]).id(selection.wrappedValue)
            }
            if version != settings.revision {
                Section {
                    Quiet(
                        "Someone else changed Fitness. Load the latest version before making changes.",
                        icon: "exclamationmark.circle")
                    Button("Reload plans") { reset = true }
                }
            }
            Section {
                CommandButton("Save fitness", prominent: true, closes: true) { id in
                    let request = Wire.UpdateFitnessSettings(
                        requestId: id, expectedRevision: version, configuration: draft)
                    try await home.save("/fitness/settings", request, method: "PUT")
                }.disabled(
                    !changed || version != settings.revision
                        || draft.plans.contains { $0.weeklyFocus.count > 240 }
                )
                .id(draft)
            } footer: {
                Text(
                    version == 0
                        ? "Your first plan starts today."
                        : "Changes start tomorrow. Today’s checks and past streaks stay intact.")
            }
        }.confirmationDialog("Discard your edits?", isPresented: $reset, titleVisibility: .visible) {
            Button("Reload plans", role: .destructive) {
                draft = settings.configuration
                version = settings.revision
            }
        }
    }
}

private struct FitnessPlanForm: View {
    @Binding var plan: Wire.FitnessPersonPlan
    @State private var workout: Wire.FitnessWorkout?
    @State private var goal: Wire.FitnessPersonPlanGoalsItem?
    @State private var goalsExpanded = false

    var body: some View {
        Section("Weekly workouts") {
            ForEach(plan.workouts) { item in
                Button {
                    workout = item
                } label: {
                    Intro(
                        icon: item.icon, title: item.title, caption: Weekdays.summary(item.days),
                        tint: item.accent)
                }.buttonStyle(.plain)
            }.onDelete { plan.workouts.remove(atOffsets: $0) }
            if plan.workouts.count < 14 {
                Button("Add workout", systemImage: "plus") {
                    workout = .init(
                        id: "workout_" + UUID().uuidString.lowercased(), title: "", activity: "running",
                        days: [], durationMinutes: nil, distanceKm: nil, notes: "", exercises: [])
                }
            }
        }.sheet(item: $workout) { item in
            WorkoutForm(workout: item, goals: plan.goals) { next in
                if let i = plan.workouts.firstIndex(where: { $0.id == next.id }) {
                    plan.workouts[i] = next
                } else {
                    plan.workouts.append(next)
                }
            }
        }
        Section {
            DisclosureGroup("Goals · optional", isExpanded: $goalsExpanded) {
                FormText(label: "Weekly focus", text: $plan.weeklyFocus, max: 240, multiline: true)
                ForEach(plan.goals) { item in
                    Button {
                        goal = item
                    } label: {
                        Label(item.title, systemImage: item.achieved ? "checkmark.seal.fill" : "target")
                    }
                }
                if plan.goals.count < 5 {
                    Button("Add goal", systemImage: "plus") {
                        goal = .init(
                            id: "goal_" + UUID().uuidString.lowercased(), title: "", targetDate: nil,
                            achieved: false)
                    }
                }
            }
        }.sheet(item: $goal) { item in
            GoalForm(goal: item, plan: $plan)
        }
    }
}

private struct GoalForm: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Household.self) private var home
    @State var goal: Wire.FitnessPersonPlanGoalsItem
    @Binding var plan: Wire.FitnessPersonPlan
    @State private var removing = false
    var body: some View {
        SheetFrame(title: "Goal") {
            Form {
                FormText(label: "Goal", text: $goal.title, max: 160)
                FormText(
                    label: "Weekly focus",
                    text: Binding(get: { goal.weeklyFocus ?? "" }, set: { goal.weeklyFocus = $0 }),
                    max: 240, multiline: true)
                Toggle(
                    "Target date",
                    isOn: Binding(
                        get: { goal.targetDate != nil },
                        set: { goal.targetDate = $0 ? home.clock.today : nil }))
                if goal.targetDate != nil {
                    LocalDateField(
                        title: "Target",
                        value: Binding(
                            get: { goal.targetDate ?? home.clock.today }, set: { goal.targetDate = $0 }))
                }
                Toggle("Achieved", isOn: $goal.achieved)
                Button("Done") {
                    if let i = plan.goals.firstIndex(where: { $0.id == goal.id }) {
                        plan.goals[i] = goal
                    } else {
                        plan.goals.append(goal)
                    }
                    dismiss()
                }.disabled(
                    !(1...160).contains(goal.title.trimmed.count) || (goal.weeklyFocus?.count ?? 0) > 240)
                if plan.goals.contains(where: { $0.id == goal.id }) {
                    Button("Remove goal", role: .destructive) { removing = true }
                        .confirmationDialog(
                            "Remove goal and keep its workouts?", isPresented: $removing,
                            titleVisibility: .visible
                        ) {
                            Button("Remove goal", role: .destructive) {
                                plan.removeGoal(goal.id)
                                dismiss()
                            }
                        }
                }
            }
        }
    }
}
