import SwiftUI

struct ReorderPage: View {
    let title: String
    @State var order: [String]
    let names: [String: String]
    let save: @MainActor ([String], String) async throws -> Void
    var body: some View {
        SheetFrame(title: title) {
            List {
                ForEach(order, id: \.self) { id in Text(names[id] ?? "Unavailable") }
                    .onMove { order.move(fromOffsets: $0, toOffset: $1) }
                Section {
                    CommandButton("Save order", prominent: true, closes: true) { id in
                        try await save(order, id)
                    }.id(order)
                }
            }.environment(\.editMode, .constant(.active))
        }
    }
}

struct ChoreSettingsPage: View {
    @Environment(Household.self) private var home
    @State private var adding = false
    @State private var editing: Wire.ChoreTemplate?
    @State private var reordering = false
    @State private var query = ""
    var body: some View {
        Remote(Wire.ChoreTemplateList.self, "/chore-templates") { result in
            let active = result.templates.filter { !$0.archived }
            let archived = result.templates.filter(\.archived)
            List {
                if query.isEmpty {
                    AddControl(label: "Add chore") { adding = true }
                    if active.count > 1 {
                        Button("Change order", systemImage: "arrow.up.arrow.down") { reordering = true }
                    }
                }
                Section("Scheduled") {
                    if active.isEmpty { Quiet("Add a chore and choose who it’s for.", icon: "list.bullet") }
                    ForEach(active.filter(matches)) { item in
                        Button {
                            editing = item
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.title).font(.headline)
                                    Text(
                                        item.assignees.map(\.displayName).joined(separator: ", ") + " · "
                                            + item.routineLabel
                                    )
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    Text(
                                        item.repeat == "once"
                                            ? home.clock.dayLabel(item.activeFrom)
                                            : Weekdays.summary(item.repeatDays)
                                    ).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                            }.frame(minHeight: 44).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                }
                if !archived.isEmpty {
                    DisclosureGroup("Archived (\(archived.count))") {
                        ForEach(archived.filter(matches)) { item in
                            VStack(alignment: .leading) {
                                Text(item.title)
                                CommandButton("Restore", confirm: "Resume \(item.title) from today?") { key in
                                    try await home.save(
                                        "/chore-templates/\(item.id)/restorations",
                                        Wire.RestoreChoreTemplateRequest(
                                            requestId: key, resumeFrom: home.clock.today))
                                }
                            }
                        }
                    }
                }
            }.searchable(text: $query, prompt: "Chore or person")
                .sheet(isPresented: $adding) { ChoreEditor(today: home.clock.today) }
                .sheet(item: $editing) { ChoreEditor(today: home.clock.today, item: $0) }
                .sheet(isPresented: $reordering) {
                    ReorderPage(
                        title: "Chore order", order: active.map(\.id),
                        names: Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0.title) })
                    ) { keys, id in
                        try await home.save(
                            "/chore-template-order",
                            Wire.ReorderChoreTemplatesRequest(requestId: id, orderedTemplateIds: keys),
                            method: "PUT")
                    }
                }
        }
    }
    private func matches(_ item: Wire.ChoreTemplate) -> Bool {
        query.isEmpty || item.title.localizedCaseInsensitiveContains(query)
            || item.assignees.contains { $0.displayName.localizedCaseInsensitiveContains(query) }
    }
}

struct ChoreEditor: View {
    @Environment(Household.self) private var home
    let item: Wire.ChoreTemplate?
    @State private var draft: Wire.CreateChoreTemplateRequest

    init(today: String, item: Wire.ChoreTemplate? = nil) {
        self.item = item
        _draft = State(
            initialValue: .init(
                requestId: "", title: item?.title ?? "", description: item?.description,
                assigneeIds: item?.assignees.map(\.id) ?? [], routineLabel: item?.routineLabel ?? "Anytime",
                availableFromTime: item?.availableFromTime, dueTime: item?.dueTime,
                repeat: item?.repeat ?? "weekdays",
                repeatDays: item?.repeatDays ?? Array(Weekdays.keys.prefix(5)),
                activeFrom: item?.activeFrom ?? today))
    }

    private var problem: String? {
        if draft.assigneeIds.isEmpty { return "Choose at least one person." }
        if draft.repeat != "once" && draft.repeatDays.isEmpty { return "Choose at least one day." }
        if let start = draft.availableFromTime, let end = draft.dueTime, start >= end {
            return "Choose a later due time."
        }
        return nil
    }

    var body: some View {
        SheetFrame(title: item == nil ? "Add chore" : "Edit chore") {
            Form {
                Section {
                    FormText(label: "Chore", text: $draft.title, max: 140)
                    FormText(
                        label: "Instructions",
                        text: Binding(get: { draft.description ?? "" }, set: { draft.description = $0 }),
                        max: 320, multiline: true)
                }
                Section("People") { PeoplePicker(selected: $draft.assigneeIds) }
                Section("Schedule") {
                    Picker("When", selection: $draft.routineLabel) {
                        ForEach(["Morning", "After school", "Evening", "Bedtime", "Anytime"], id: \.self) {
                            Text($0).tag($0)
                        }
                    }
                    LocalDateField(title: draft.repeat == "once" ? "Date" : "From", value: $draft.activeFrom)
                    Picker("Repeat", selection: $draft.repeat) {
                        Text("Once").tag("once")
                        Text("Every day").tag("daily")
                        Text("Weekdays").tag("weekdays")
                        Text("Choose days").tag("weekly")
                    }.onChange(of: draft.repeat) { _, next in
                        switch next {
                        case "once": draft.repeatDays = []
                        case "daily": draft.repeatDays = Weekdays.keys
                        case "weekdays": draft.repeatDays = Array(Weekdays.keys.prefix(5))
                        default: break
                        }
                    }
                    if draft.repeat == "weekly" { DaysPicker(days: $draft.repeatDays) }
                    OptionalTimeField(
                        title: "Available from", value: $draft.availableFromTime, initial: "07:00")
                    OptionalTimeField(title: "Due by", value: $draft.dueTime)
                }
                Section {
                    if let problem { Quiet(problem, icon: "info.circle") }
                    CommandButton("Save chore", prominent: true, closes: true) { key in
                        var request = draft
                        request.title = draft.title.trimmed
                        request.description = draft.description?.orNil
                        request.requestId = key
                        try await home.save(
                            "/chore-templates" + (item.map { "/" + $0.id } ?? ""),
                            request, method: item == nil ? "POST" : "PATCH")
                    }.id(draft)
                        .disabled(
                            problem != nil || !(1...140).contains(draft.title.trimmed.count)
                                || (draft.description?.count ?? 0) > 320)
                }
                if let item {
                    Section {
                        CommandButton(
                            "Archive chore", destructive: true, closes: true,
                            confirm: "Stop scheduling \(item.title)? Chore history stays in Hearth."
                        ) { key in
                            try await home.save(
                                "/chore-templates/\(item.id)/archivals", Wire.PhoneCommand(requestId: key))
                        }
                    }
                }
            }
        }
    }
}
