import SwiftUI

struct RemindersPage: View {
    @Environment(Household.self) private var home
    @State private var adding = false
    @State private var editing: Wire.HearthReminder?
    @State private var showCompleted = false
    @State private var query = ""

    var body: some View {
        Remote(Wire.ReminderOverview.self, "/reminders?includeCompleted=\(showCompleted)") { overview in
            let rows = overview.reminders.filter {
                query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
            }
            List {
                Toggle("Show completed", isOn: $showCompleted)
                if rows.isEmpty {
                    Quiet(query.isEmpty ? "No reminders here yet." : "No matching reminders", icon: "bell")
                }
                ForEach(overview.lists) { list in
                    let reminders = rows.filter { $0.listId == list.id }
                    if !reminders.isEmpty {
                        Section(list.title) {
                            ForEach(reminders) { item in row(item) }
                        }
                    }
                }
                if overview.hasMore == true {
                    Quiet(
                        "Hearth is showing a limited set. Hide completed reminders to see the open ones.",
                        icon: "info.circle")
                }
            }.searchable(text: $query, prompt: "Find a reminder")
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { AddControl(label: "New reminder") { adding = true } }
        }
        .sheet(isPresented: $adding) { ReminderEditor(clock: home.clock) }
        .sheet(item: $editing) { ReminderEditor(clock: home.clock, existing: $0) }
    }

    private func row(_ item: Wire.HearthReminder) -> some View {
        HStack(spacing: 8) {
            Tick(title: item.title, done: item.isCompleted) { id in
                try await home.save(
                    "/reminders/\(item.id)/completion",
                    Wire.SetReminderCompletionRequest(requestId: id, isCompleted: !item.isCompleted),
                    method: "PUT")
            }.id(item)
            Button {
                editing = item
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).strikethrough(item.isCompleted)
                    if let day = item.dueLocalDate {
                        let time = item.hasDueTime ? item.dueAt.map { " · " + home.clock.time($0) } ?? "" : ""
                        Text((day == home.clock.today ? "Today" : home.clock.dayLabel(day)) + time)
                            .font(.subheadline)
                            .foregroundStyle(
                                day < home.clock.today && !item.isCompleted ? Color.red : Color.secondary)
                    } else if item.dueDateUnavailable == true {
                        Text("Date unavailable").font(.caption)
                    }
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).multilineTextAlignment(
                    .leading
                ).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityHint("Edit reminder")
        }
    }
}

struct ReminderDraft: Hashable {
    var title: String
    var day: String?
    var time: String?
    init(_ item: Wire.HearthReminder?, clock: HomeClock) {
        title = item?.title ?? ""
        day = item?.dueLocalDate
        if let date = HomeClock.instant(item?.dueAt), item?.hasDueTime == true { time = clock.timeKey(date) }
    }
    func fields(_ clock: HomeClock, key: String) throws -> Wire.CreateReminderRequest {
        var dueAt: String?
        if let day, let time {
            let date = clock.date(day, at: time)
            guard clock.key(date) == day, clock.timeKey(date) == time else {
                throw HouseholdError.invalidInput
            }
            dueAt = HomeClock.timestamp(date)
        }
        return .init(
            requestId: key, title: title.trimmed, dueLocalDate: day, dueAt: dueAt, hasDueTime: dueAt != nil)
    }
}

private struct ReminderEditor: View {
    @Environment(Household.self) private var home
    let existing: Wire.HearthReminder?
    @State private var draft: ReminderDraft

    init(clock: HomeClock, existing: Wire.HearthReminder? = nil) {
        self.existing = existing
        _draft = State(initialValue: ReminderDraft(existing, clock: clock))
    }
    var body: some View {
        SheetFrame(title: existing == nil ? "New reminder" : "Edit reminder") {
            Form {
                Section {
                    FormText(label: "Reminder", text: $draft.title, max: 240, multiline: true)
                    if existing?.dueDateUnavailable == true {
                        Quiet(
                            "The original date is unavailable. Check the date before saving.",
                            icon: "exclamationmark.triangle")
                    }
                    Toggle(
                        "Due date",
                        isOn: Binding(
                            get: { draft.day != nil },
                            set: {
                                draft.day = $0 ? home.clock.today : nil
                                if !$0 { draft.time = nil }
                            }))
                    if draft.day != nil {
                        LocalDateField(
                            title: "Date",
                            value: Binding(get: { draft.day ?? home.clock.today }, set: { draft.day = $0 }))
                        OptionalTimeField(title: "Due time", value: $draft.time)
                    }
                }
                Section {
                    CommandButton("Save reminder", prominent: true, closes: true) { key in
                        let details = try draft.fields(home.clock, key: key)
                        if let item = existing {
                            let original = ReminderDraft(item, clock: home.clock)
                            let sameDate = draft.day == original.day && draft.time == original.time
                            let edit = Wire.UpdateReminderRequest(
                                requestId: key, title: details.title, dueLocalDate: details.dueLocalDate,
                                dueAt: sameDate ? item.dueAt : details.dueAt,
                                hasDueTime: sameDate ? item.hasDueTime : details.hasDueTime,
                                expectedDetails: .init(
                                    title: item.title, dueLocalDate: item.dueLocalDate, dueAt: item.dueAt,
                                    hasDueTime: item.hasDueTime))
                            try await home.save("/reminders/\(item.id)", edit, method: "PUT")
                        } else {
                            try await home.save("/reminders", details)
                        }
                    }.disabled(!(1...240).contains(draft.title.trimmed.count)).id(draft)
                    if let item = existing {
                        CommandButton(
                            "Delete reminder", destructive: true, closes: true,
                            confirm: "Delete this reminder for everyone?"
                        ) { id in
                            try await home.save(
                                "/reminders/\(item.id)/deletions", Wire.PhoneCommand(requestId: id))
                        }
                    }
                } footer: {
                    Text("Shared with your household in Hearth. Dates use your home time zone.")
                }
            }
        }
    }
}
