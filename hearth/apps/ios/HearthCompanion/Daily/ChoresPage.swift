import SwiftUI

struct ChoresPage: View {
    @Environment(Household.self) private var home
    @State private var date: String?
    @State private var hideDone = false

    var body: some View {
        let day = date ?? home.clock.today
        VStack(spacing: 0) {
            IntervalBar(title: day == home.clock.today ? "Today" : home.clock.dayLabel(day), unit: "day") {
                move in
                date = home.clock.adding(move, to: day)
            }.padding(.horizontal)
            Remote(Wire.ChoreList.self, "/chore-occurrences?date=\(day)") { list in
                HomePage {
                    Panel {
                        Heading(list.displayDate, "\(list.completedCount)/\(list.totalCount)")
                        ProgressView(
                            value: Double(list.completedCount), total: Double(max(list.totalCount, 1)))
                        Toggle("Only show open chores", isOn: $hideDone).font(.callout)
                    }
                    if list.totalCount == 0 {
                        Quiet("No chores scheduled", icon: "calendar")
                    } else if hideDone
                        && list.groups.allSatisfy({ group in
                            !group.occurrences.contains { $0.state == "pending" }
                        })
                    {
                        Quiet("All caught up")
                    }
                    ForEach(list.groups, id: \.member.id) { group in
                        let tasks = group.occurrences.filter { !hideDone || $0.state == "pending" }
                        if !tasks.isEmpty {
                            Panel {
                                HStack {
                                    Avatar(group.member)
                                    Heading(group.member.displayName)
                                }
                                ForEach(tasks) { task in
                                    ChoreRow(item: task)
                                }
                            }
                        }
                    }
                    NavigationLink(value: Destination.choreSettings) {
                        Label("Manage chores", systemImage: "slider.horizontal.3")
                    }
                }
            }
        }.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Jump to today", systemImage: "calendar") { date = nil }
                    NavigationLink("Manage chores", value: Destination.choreSettings)
                    NavigationLink("Pocket money", value: Destination.pocketMoney)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }.accessibilityLabel("Chore options")
            }
        }
    }
}

extension Wire.ChoreOccurrence {
    var done: Bool { state == "completed" }
    var canToggle: Bool {
        !locked && (state == "pending" || (done && completionId != nil))
    }
    @MainActor func toggle(_ home: Household, requestID: String) async throws {
        guard canToggle else { throw HouseholdError.notAllowed }
        try await home.toggleChore(id: id, completion: done ? completionId : nil, requestID: requestID)
    }
}

struct ChoreRow: View {
    @Environment(Household.self) private var home
    let item: Wire.ChoreOccurrence
    var showPerson = false
    @State private var show = false
    var body: some View {
        HStack(spacing: 10) {
            Button {
                show = true
            } label: {
                HStack {
                    if showPerson { Avatar(item.assignee, size: 34) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.body.weight(.medium)).strikethrough(item.done)
                        Text(
                            (showPerson ? item.assignee.displayName + " · " : "")
                                + (item.state == "pending"
                                    ? item.routineLabel : item.completedLabel ?? item.state.readable)
                        )
                        .font(.subheadline).foregroundStyle(.secondary)
                        if let due = item.dueTime, item.state == "pending" {
                            Text("By " + home.clock.time(due)).font(.caption).foregroundStyle(.tint)
                        }
                    }
                    Spacer()
                }.frame(minHeight: 44).multilineTextAlignment(.leading).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityHint("Show chore details")
            Tick(title: item.title, done: item.done, locked: !item.canToggle) { id in
                try await item.toggle(home, requestID: id)
            }.id(item)
        }
        .sheet(isPresented: $show) { ChoreDetails(id: item.id) }
    }
}

private struct ChoreDetails: View {
    @Environment(Household.self) private var home
    let id: String
    @State private var reason = ""
    @State private var change = "skips"
    @State private var other = ""
    @State private var editing = false

    var body: some View {
        SheetFrame(title: "Chore details", cancel: "Done") {
            Remote(Wire.ChoreOccurrenceDetail.self, "/chore-occurrences/\(id)") { detail in
                let item = detail.occurrence
                Form {
                    Section {
                        Intro(
                            icon: "checklist", title: item.title,
                            caption: item.assignee.displayName + " · " + item.routineLabel)
                        if let description = detail.description { Text(description) }
                        LabeledContent("Day", value: home.clock.dayLabel(item.localDate))
                        if let from = item.availableFromTime {
                            LabeledContent("Available", value: home.clock.time(from))
                        }
                        if let due = item.dueTime { LabeledContent("Due", value: home.clock.time(due)) }
                        LabeledContent("Status", value: item.state.readable)
                        if item.canToggle {
                            CommandButton(item.done ? "Undo completion" : "Mark done", closes: true) { key in
                                try await item.toggle(home, requestID: key)
                            }
                        }
                    }
                    if !item.locked && item.state == "pending" {
                        Section {
                            DisclosureGroup("Change just this day", isExpanded: $editing) {
                                Picker("Action", selection: $change) {
                                    Text("Skip").tag("skips")
                                    Text("Excuse").tag("excuses")
                                    Text("Reassign").tag("reassignments")
                                }
                                if change == "reassignments" {
                                    Picker("Assign to", selection: $other) {
                                        Text("Choose a person").tag("")
                                        ForEach(home.members.filter { $0.id != item.assignee.id }) {
                                            Text($0.displayName).tag($0.id)
                                        }
                                    }
                                }
                                TextField("Reason", text: $reason, axis: .vertical)
                                CommandButton(
                                    "Apply change", closes: true, confirm: "Change this chore for this day?"
                                ) { key in
                                    let path = "/chore-occurrences/\(id)/\(change)"
                                    if change == "reassignments" {
                                        try await home.save(
                                            path,
                                            Wire.ChoreReassignmentRequest(
                                                requestId: key, reason: reason.trimmed, assigneeId: other))
                                    } else {
                                        try await home.save(
                                            path,
                                            Wire.ChoreExceptionRequest(requestId: key, reason: reason.trimmed)
                                        )
                                    }
                                }.disabled(
                                    !(2...240).contains(reason.trimmed.count)
                                        || (change == "reassignments" && other.isEmpty))
                            }
                        }
                    }
                    if !detail.history.isEmpty {
                        Section("History") {
                            ForEach(detail.history) { row in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.label)
                                    if let reason = row.reason { Text(reason).font(.subheadline) }
                                    Text(row.actorLabel + " · " + home.clock.stamp(row.occurredAt)).font(
                                        .caption
                                    ).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
