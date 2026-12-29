import SwiftUI

struct CalendarConnectionPage: View {
    @Environment(Household.self) private var home
    @State private var selection: Wire.CalendarConnectionTestResult?
    @State private var editing = false

    var body: some View {
        Remote(Wire.CalendarConnectionSettings?.self, "/calendar-connection") { current in
            Form {
                if let current {
                    Section {
                        Intro(icon: "calendar", title: current.label, caption: current.message, tint: .coral)
                        LabeledContent("Last checked", value: home.clock.stamp(current.lastCheckedAt))
                    }
                    Section("Calendars") {
                        ForEach(current.calendars) { calendar in
                            HStack {
                                Circle().fill(Color(hearth: calendar.color)).frame(width: 12, height: 12)
                                LabeledContent(
                                    calendar.displayName, value: calendar.owner?.displayName ?? "Everyone")
                            }
                        }
                        Button("Change people") { editing = true }
                        CommandButton("Choose calendars", icon: "calendar.badge.plus", refresh: false) { _ in
                            selection = try await home.send(
                                "/calendar-connection-selection-tests", EmptyBody(),
                                as: Wire.CalendarConnectionTestResult.self)
                        }
                    }
                    .sheet(isPresented: $editing) { CalendarAssignments(current: current, test: nil) }
                    .sheet(
                        isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })
                    ) {
                        if let selection { CalendarAssignments(current: current, test: selection) }
                    }
                }
                Section {
                    Link(destination: home.origin.appending(path: "admin/connections/calendar")) {
                        Label(
                            current == nil ? "Set up calendar in browser" : "Replace sign-in in browser",
                            systemImage: "arrow.up.right.square")
                    }
                    if current != nil {
                        CommandButton(
                            "Disconnect calendar", destructive: true,
                            confirm:
                                "Stop showing these calendars in Hearth? The originals stay with your calendar provider."
                        ) { id in
                            try await home.save("/calendar-connection/removals", PhotoCommand(requestId: id))
                            await home.refresh()
                        }
                    }
                } footer: {
                    Text(
                        "Hearth reads your calendar. New provider sign-ins go through your connected web app. No provider password is saved in this app."
                    )
                }
            }
        }
    }
}

private struct CalendarAssignments: View {
    @Environment(Household.self) private var home
    let current: Wire.CalendarConnectionSettings
    let test: Wire.CalendarConnectionTestResult?
    let calendars: [Wire.CalendarConnectionOption]
    @State private var chosen: Set<String>
    @State private var owners: [String: String]

    init(current: Wire.CalendarConnectionSettings, test: Wire.CalendarConnectionTestResult?) {
        self.current = current
        self.test = test
        let calendars =
            test?.availableCalendars
            ?? current.calendars.map {
                .init(id: $0.id, displayName: $0.displayName, color: $0.color)
            }
        self.calendars = calendars
        var selected = Set<String>()
        var people: [String: String] = [:]
        for item in calendars {
            // Discovery IDs may change. Only infer a mapping from a unique existing name.
            let old = current.calendars.filter { $0.displayName == item.displayName }
            let unique = old.count == 1 && calendars.filter { $0.displayName == item.displayName }.count == 1
            if let match = current.calendars.first(where: { $0.id == item.id }) ?? (unique ? old.first : nil)
            {
                selected.insert(item.id)
                people[item.id] = match.owner?.id
            }
        }
        _chosen = State(initialValue: selected)
        _owners = State(initialValue: people)
    }
    var body: some View {
        SheetFrame(title: test == nil ? "Change people" : "Choose calendars") {
            Form {
                ForEach(calendars) { item in
                    Section {
                        if test != nil {
                            SelectedRow(title: item.displayName, selected: chosen.contains(item.id)) {
                                chosen.toggle(item.id)
                            }
                        } else {
                            Text(item.displayName).font(.headline)
                        }
                        if chosen.contains(item.id) {
                            Picker(
                                "For",
                                selection: Binding(
                                    get: { owners[item.id] ?? "" }, set: { owners[item.id] = $0 })
                            ) {
                                Text("Everyone").tag("")
                                ForEach(home.members) { Text($0.displayName).tag($0.id) }
                            }
                        }
                    }
                }
                let ids = calendars.map(\.id).filter(chosen.contains)
                Section {
                    CommandButton("Save calendars", prominent: true, closes: true) { key in
                        if let test {
                            let command = Wire.SaveCalendarConnectionRequest(
                                requestId: key, testId: test.testId, label: current.label,
                                calendars: ids.map { .init(calendarId: $0, ownerMemberId: owners[$0]?.orNil) }
                            )
                            try await home.save("/calendar-connection", command, method: "PUT")
                        } else {
                            let command = Wire.UpdateCalendarMappingsRequest(
                                requestId: key,
                                calendars: ids.map { .init(calendarId: $0, ownerMemberId: owners[$0]?.orNil) }
                            )
                            try await home.save("/calendar-connection/mappings", command, method: "PATCH")
                        }
                    }.disabled(ids.isEmpty).id(ids.map { $0 + ":" + (owners[$0] ?? "") })
                } footer: {
                    if test != nil { Text("Only selected calendars appear on your family screens.") }
                }
            }
        }
    }
}
