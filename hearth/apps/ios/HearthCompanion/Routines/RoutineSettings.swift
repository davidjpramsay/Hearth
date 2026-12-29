import SwiftUI

struct RoutineSetup: Sendable {
    let settings: Wire.MorningSettings
    let chores: [Wire.ChoreTemplate]
}

struct RoutineSettingsPage: View {
    @Environment(Household.self) private var home
    let afternoon: Bool
    private var path: String { afternoon ? "/afternoon-routine/settings" : "/morning-routine/settings" }
    var body: some View {
        Remote(
            path,
            load: { client in
                let settings: Wire.MorningSettings = try await client.get(path)
                let chores =
                    client.enabled.chores
                    ? try await client.get("/chore-templates", as: Wire.ChoreTemplateList.self).templates : []
                return RoutineSetup(settings: settings, chores: chores)
            }
        ) { setup in
            RoutineEditor(path: path, setup: setup)
        }.navigationBarTitleDisplayMode(.inline)
    }
}

extension Wire.MorningProfile {
    var validation: String? {
        if configuration.endTime <= configuration.startTime {
            return "Ready by must be after the start time."
        }
        for routine in configuration.routines {
            if routine.steps.contains(where: {
                $0.title.trimmed.isEmpty || $0.title.count > ($0.choreTemplateId == nil ? 80 : 140)
            }) {
                return "Each step needs a short title."
            }
            let linked = routine.steps.compactMap(\.choreTemplateId)
            if Set(linked).count != linked.count { return "Choose each linked chore once per person." }
        }
        return nil
    }
}

private struct RoutineEditor: View {
    @Environment(Household.self) private var home
    let path: String
    let setup: RoutineSetup
    @State private var revision: Int
    @State private var draft: Wire.MorningProfiles
    @State private var weekend = false
    @State private var reload = false
    init(path: String, setup: RoutineSetup) {
        self.path = path
        self.setup = setup
        _revision = State(initialValue: setup.settings.revision)
        _draft = State(initialValue: setup.settings.profiles)
    }
    private var problem: String? {
        if revision != setup.settings.revision {
            return "Another phone changed this routine. Load the current version before editing."
        }
        if !Set(draft.schoolDays.days).isDisjoint(with: draft.weekends.days) {
            return "Choose only one routine per day."
        }
        if let issue = draft.schoolDays.validation { return "School days · " + issue }
        if let issue = draft.weekends.validation { return "Weekends · " + issue }
        return nil
    }
    var body: some View {
        Form {
            Section {
                Picker("Routine", selection: $weekend) {
                    Text("School days").tag(false)
                    Text("Weekends").tag(true)
                }.pickerStyle(.segmented)
                if let problem { Quiet(problem, icon: "exclamationmark.circle") }
                if revision != setup.settings.revision {
                    Button("Load current version") { reload = true }
                }
            }
            RoutineProfileForm(
                profile: weekend ? $draft.weekends : $draft.schoolDays,
                other: weekend ? draft.schoolDays : draft.weekends,
                templates: setup.chores
            ).id(weekend)
            Section {
                CommandButton("Save routine", prominent: true, closes: true) { key in
                    let body = Wire.UpdateMorningProfiles(
                        requestId: key, expectedRevision: revision, profiles: draft)
                    try await home.save(path, body, method: "PUT")
                }.disabled(problem != nil).id(draft)
            }
        }.confirmationDialog(
            "Discard edits and load the current routine?", isPresented: $reload, titleVisibility: .visible
        ) {
            Button("Load current version", role: .destructive) {
                revision = setup.settings.revision
                draft = setup.settings.profiles
            }
        }
    }
}

private struct RoutineProfileForm: View {
    @Environment(Household.self) private var home
    @Binding var profile: Wire.MorningProfile
    let other: Wire.MorningProfile
    let templates: [Wire.ChoreTemplate]
    private var config: Wire.MorningConfiguration { profile.configuration }
    private let days = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    private var people: Binding<[String]> {
        Binding(
            get: { config.selectedMemberIds },
            set: { new in
                for id in new where !config.routines.contains(where: { $0.memberId == id }) {
                    profile.configuration.routines.append(.init(memberId: id, steps: []))
                }
                profile.configuration.selectedMemberIds = new
            })
    }
    var body: some View {
        Section {
            DisclosureGroup(Weekdays.summary(profile.days).orNil ?? "Choose days") {
                DaysPicker(days: $profile.days, values: days, exclusions: other.days)
                if !other.days.isEmpty {
                    Text("Untick a day in the other routine to move it here.").font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle("Countdown", isOn: $profile.countdownEnabled)
            if profile.countdownEnabled {
                LocalTimeField(title: "Start time", value: $profile.configuration.startTime)
                LocalTimeField(title: "Ready by", value: $profile.configuration.endTime)
            }
        } header: {
            Text("When")
        }
        Section("Who’s getting ready?") { PeoplePicker(selected: people) }
        ForEach(config.selectedMemberIds, id: \.self) { id in
            if let member = home.member(id), let entry = config.routines.first(where: { $0.memberId == id }) {
                Section {
                    NavigationLink {
                        RoutineSteps(steps: steps(id), templates: available(id))
                            .navigationTitle(member.displayName)
                    } label: {
                        HStack {
                            Avatar(member)
                            Text(member.displayName)
                            Spacer()
                            Text("\(entry.steps.count) steps").foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    if !entry.steps.isEmpty {
                        Text(
                            entry.steps.map {
                                $0.choreTemplateId != nil && !home.enabled.chores ? "Linked step" : $0.title
                            }.joined(separator: " · ")
                        ).lineLimit(2)
                    }
                }
            }
        }
    }
    private func steps(_ person: String) -> Binding<[Wire.MorningStep]> {
        Binding(
            get: { config.routines.first { $0.memberId == person }?.steps ?? [] },
            set: { next in
                if let index = config.routines.firstIndex(where: { $0.memberId == person }) {
                    profile.configuration.routines[index].steps = next
                }
            })
    }
    private func available(_ person: String) -> [Wire.ChoreTemplate] {
        guard home.enabled.chores else { return [] }
        return templates.filter { !$0.archived && $0.assignees.contains(where: { $0.id == person }) }
    }
}

private struct RoutineSteps: View {
    @Environment(Household.self) private var home
    @Binding var steps: [Wire.MorningStep]
    let templates: [Wire.ChoreTemplate]
    @State private var title = ""
    @State private var linking = false
    private var choices: [Wire.ChoreTemplate] {
        templates.filter { item in !steps.contains(where: { $0.choreTemplateId == item.id }) }
    }
    var body: some View {
        Form {
            Section {
                ForEach($steps) { $step in
                    if let chore = step.choreTemplateId {
                        let label =
                            templates.first { $0.id == chore }?.title
                            ?? (home.enabled.chores ? "Unavailable chore" : "Linked step")
                        Label(label, systemImage: "link")
                    } else {
                        TextField("Step", text: $step.title, axis: .vertical)
                    }
                }.onDelete { steps.remove(atOffsets: $0) }
                    .onMove { steps.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                Text("Steps · \(steps.count) of 12")
            }
            if steps.count < 12 {
                Section {
                    HStack {
                        TextField("New step", text: $title)
                        Button("Add") {
                            steps.append(
                                .init(id: "step_" + UUID().uuidString.lowercased(), title: title.trimmed))
                            title = ""
                        }.disabled(!(1...80).contains(title.trimmed.count))
                    }
                    if home.enabled.chores {
                        DisclosureGroup(isExpanded: $linking) {
                            ForEach(choices) { chore in
                                Button(chore.title) {
                                    steps.append(
                                        .init(
                                            id: "step_" + UUID().uuidString.lowercased(), title: chore.title,
                                            choreTemplateId: chore.id))
                                    linking = false
                                }
                            }
                        } label: {
                            Label("Link a chore", systemImage: "link")
                        }.disabled(choices.isEmpty)
                    }
                } footer: {
                    Text(
                        "Linked chores appear only on scheduled days. Completing one updates both places. Return to the routine to save changes."
                    )
                }
            }
        }.toolbar { EditButton() }.navigationBarTitleDisplayMode(.inline)
    }
}
