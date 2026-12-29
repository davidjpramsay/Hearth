import SwiftUI

struct ModulesPage: View {
    @Environment(Household.self) private var home
    @State private var saving: String?
    @State private var problem: HouseholdError?
    @State private var change: Change?
    private struct Change: Identifiable {
        let id: String
        let title: String
        let value: Bool
        let game: Bool
    }

    var body: some View {
        Form {
            if let problem { IssueLabel(issue: problem) }
            Section {
                module("calendar", "Calendar", home.enabled.calendar)
                module("weather", "Weather", home.enabled.weather)
                module("chores", "Chores & pocket money", home.enabled.chores)
                module("reminders", "Reminders", home.enabled.reminders)
                module("lists", "Lists", home.enabled.lists)
                module("meals", "Meals", home.enabled.meals)
                module("morningRoutine", "Morning routine", home.enabled.morningRoutine)
                module("afternoonRoutine", "Afternoon routine", home.enabled.afternoonRoutine)
                module("fitness", "Fitness", home.enabled.fitness)
                module("photos", "Photos", home.enabled.photos)
                module("notices", "Notices", home.enabled.notices)
                module("dailyVerse", "Daily Bible verse", home.enabled.dailyVerse)
                module("home", "Home controls", home.enabled.home)
                module("nba", "NBA", home.enabled.nba)
            } header: {
                Text("Household")
            } footer: {
                Text(
                    "Turning off a module hides it on every device and stops Home Assistant accessing its data. Your data stays here."
                )
            }
            Section {
                module("games", "Games", home.enabled.games)
                if home.enabled.games {
                    module("connections", "Connections", home.games.connections, game: true)
                    module("wordGuess", "Word Guess", home.games.wordGuess, game: true)
                    module("connectFour", "Connect Four", home.games.connectFour, game: true)
                }
            } header: {
                Text("Games")
            }
        }
        .refreshable { await home.refresh() }
        .confirmationDialog(
            "Turn off \(change?.title ?? "this module") for everyone?",
            isPresented: Binding(get: { change != nil }, set: { if !$0 { change = nil } }),
            titleVisibility: .visible, presenting: change
        ) { item in
            Button("Turn off", role: .destructive) { apply(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You can turn it back on without losing data.")
        }
    }

    private func module(_ key: String, _ title: String, _ value: Bool, game: Bool = false) -> some View {
        HStack {
            if saving == key { ProgressView() }
            Toggle(
                title,
                isOn: Binding(
                    get: { value },
                    set: { enabled in
                        let item = Change(id: key, title: title, value: enabled, game: game)
                        if enabled { apply(item) } else { change = item }
                    })
            ).disabled(saving != nil || !home.ready)
        }
    }

    private func apply(_ item: Change) {
        guard saving == nil else { return }
        saving = item.id
        problem = nil
        Task {
            defer { saving = nil }
            do {
                let path = (item.game ? "/game-modules/" : "/modules/") + item.id
                try await home.save(
                    path, Wire.UpdateModuleRequest(requestId: PhotoCommand().requestId, enabled: item.value),
                    method: "PUT")
                await home.refresh()
            } catch { problem = HouseholdError.safe(error) }
        }
    }
}

struct TodaySettingsPage: View {
    var body: some View {
        Remote(Wire.TodayConfiguration.self, "/today-configuration") { record in
            TodayForm(options: record.sections).id(record.sections)
        }
    }
}

private struct TodayForm: View {
    @Environment(Household.self) private var home
    @State var options: Wire.TodaySectionVisibility
    var body: some View {
        Form {
            Section("Show on Today") {
                if home.enabled.meals { Toggle("Dinner", isOn: $options.dinner) }
                if home.enabled.lists { Toggle("List summary", isOn: $options.listSummary) }
                if home.enabled.notices { Toggle("Notice", isOn: $options.notice) }
                if home.enabled.photos { Toggle("Photo", isOn: $options.photo) }
                if home.enabled.dailyVerse { Toggle("Daily verse", isOn: $options.dailyVerse) }
                if home.enabled.reminders { Toggle("Reminders", isOn: $options.reminders) }
            }
            CommandButton("Save Today", prominent: true, closes: true) { id in
                let data = Wire.UpdateTodaySectionsRequest(
                    requestId: id, dinner: options.dinner, listSummary: options.listSummary,
                    notice: options.notice, photo: options.photo, dailyVerse: options.dailyVerse,
                    reminders: options.reminders)
                try await home.save("/today-sections", data, method: "PUT")
            }.id(options)
            if home.enabled.notices { NavigationLink("Manage notices", value: Destination.notices) }
            NavigationLink("Modules", value: Destination.modules)
        }
    }
}

struct NoticesPage: View {
    @Environment(Household.self) private var home
    @State private var editing: Wire.HouseholdNotice?
    @State private var adding = false
    var body: some View {
        Remote(Wire.TodayConfiguration.self, "/today-configuration") { record in
            List {
                AddControl(label: "Add notice") { adding = true }
                if !record.sections.notice {
                    NavigationLink("Enable notices on Today", value: Destination.todaySettings)
                }
                ForEach(record.notices) { notice in
                    Button {
                        editing = notice
                    } label: {
                        Intro(
                            icon: record.activeNoticeId == notice.id ? "megaphone.fill" : "clock",
                            title: notice.message,
                            caption: home.clock.stamp(notice.startsAt)
                                + (notice.expiresAt.map { " – " + home.clock.stamp($0) } ?? ""),
                            tint: notice.priority == "important" ? .coral : .pine)
                    }.buttonStyle(.plain)
                }
            }
        }.sheet(isPresented: $adding) { NoticeEditor(notice: nil) }
            .sheet(item: $editing) { NoticeEditor(notice: $0) }
    }
}

private struct NoticeEditor: View {
    @Environment(Household.self) private var home
    let notice: Wire.HouseholdNotice?
    @State private var text: String
    @State private var starts: Date
    @State private var end: Date
    @State private var expires: Bool
    @State private var important: Bool
    init(notice: Wire.HouseholdNotice?) {
        self.notice = notice
        _text = State(initialValue: notice?.message ?? "")
        _starts = State(initialValue: HomeClock.instant(notice?.startsAt) ?? .now)
        _end = State(initialValue: HomeClock.instant(notice?.expiresAt) ?? .now.addingTimeInterval(86400))
        _expires = State(initialValue: notice?.expiresAt != nil)
        _important = State(initialValue: notice?.priority == "important")
    }
    var body: some View {
        SheetFrame(title: notice == nil ? "Add notice" : "Edit notice") {
            Form {
                FormText(label: "Message", text: $text, max: 240, multiline: true)
                Toggle("Important", isOn: $important)
                DatePicker("Show from", selection: $starts)
                Toggle("Set end time", isOn: $expires)
                if expires { DatePicker("Until", selection: $end, in: starts...) }
                CommandButton("Save notice", prominent: true, closes: true) { key in
                    let body = Wire.CreateHouseholdNoticeRequest(
                        requestId: key, message: text.trimmed, priority: important ? "important" : "standard",
                        startsAt: HomeClock.timestamp(starts),
                        expiresAt: expires ? HomeClock.timestamp(end) : nil)
                    try await home.save(
                        "/notices" + (notice.map { "/" + $0.id } ?? ""), body,
                        method: notice == nil ? "POST" : "PATCH")
                }.disabled(!(1...240).contains(text.trimmed.count) || (expires && end <= starts))
                    .id([
                        text, HomeClock.timestamp(starts), HomeClock.timestamp(end), String(important),
                        String(expires),
                    ])
                if let notice {
                    CommandButton(
                        "Archive notice", destructive: true, closes: true,
                        confirm: "Remove this notice from Today?"
                    ) { id in
                        try await home.save(
                            "/notices/\(notice.id)/archives", Wire.PhoneCommand(requestId: id))
                    }
                }
            }
        }
    }
}
