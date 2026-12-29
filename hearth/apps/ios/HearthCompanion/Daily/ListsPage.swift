import SwiftUI

struct ListsPage: View {
    @Environment(Household.self) private var home
    @State private var selected = ""
    var body: some View {
        Remote(Wire.HouseholdLists.self, "/lists") { result in
            VStack(spacing: 6) {
                if let list = result.lists.first(where: { $0.id == selected }) ?? result.lists.first {
                    Pills(
                        values: result.lists.map(\.id),
                        label: { id in result.lists.first { $0.id == id }?.name ?? "" },
                        selected: Binding(get: { list.id }, set: { selected = $0 })
                    ).padding(.horizontal)
                    ShoppingList(list: list).id(list.id)
                } else {
                    ContentUnavailableView {
                        Label("No lists", systemImage: "list.bullet")
                    } description: {
                        Text("Create your first shared list.")
                    } actions: {
                        NavigationLink("Manage lists", value: Destination.listSettings)
                    }
                }
            }
        }.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Destination.listSettings) { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Manage lists")
            }
        }
    }
}

private struct ShoppingList: View {
    @Environment(Household.self) private var home
    let list: Wire.HouseholdList
    @State private var adding = false
    @State private var editing: Wire.ListItem?
    @State private var reordering = false
    var body: some View {
        List {
            Section {
                AddControl(label: "Add item") { adding = true }
                ForEach(list.items.filter { !$0.checked }) { row($0) }
            } header: {
                HStack {
                    Circle().fill(Color(hearth: list.color)).frame(width: 10, height: 10)
                    Text(list.name)
                    Spacer()
                    Text("\(list.remainingCount) left")
                }
            }
            if list.items.contains(where: \.checked) {
                Section("Checked") {
                    ForEach(list.items.filter(\.checked)) { row($0) }
                    CommandButton(
                        "Clear checked items", destructive: true,
                        confirm: "Clear the checked items for everyone?"
                    ) { id in
                        try await home.save(
                            "/lists/\(list.id)/checked-item-clears", Wire.PhoneCommand(requestId: id))
                    }
                }
            }
            if list.items.count > 1 {
                Button("Change order", systemImage: "arrow.up.arrow.down") { reordering = true }
            }
        }
        .sheet(isPresented: $adding) { ListItemForm(list: list) }
        .sheet(item: $editing) { ListItemForm(list: list, existing: $0) }
        .sheet(isPresented: $reordering) {
            ReorderPage(
                title: list.name, order: list.items.map(\.id),
                names: Dictionary(uniqueKeysWithValues: list.items.map { ($0.id, $0.text) })
            ) { keys, id in
                try await home.save(
                    "/lists/\(list.id)/item-order",
                    Wire.ReorderListItemsRequest(requestId: id, orderedItemIds: keys), method: "PUT")
            }
        }
    }

    private func row(_ item: Wire.ListItem) -> some View {
        HStack {
            Tick(title: item.text, done: item.checked) { id in
                let action = item.checked ? "completion-reversals" : "completions"
                try await home.save("/list-items/\(item.id)/\(action)", Wire.PhoneCommand(requestId: id))
            }.id(item)
            Button {
                editing = item
            } label: {
                HStack {
                    Text(item.text).strikethrough(item.checked).multilineTextAlignment(.leading)
                    Spacer()
                    if let qty = item.quantity { Text(qty).font(.subheadline).foregroundStyle(.secondary) }
                }.frame(minHeight: 44).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityHint("Edit this item")
        }
    }
}

private struct ListItemForm: View {
    @Environment(Household.self) private var home
    let list: Wire.HouseholdList
    let existing: Wire.ListItem?
    @State private var name: String
    @State private var quantity: String
    @FocusState private var focus: Bool
    init(list: Wire.HouseholdList, existing: Wire.ListItem? = nil) {
        self.list = list
        self.existing = existing
        _name = State(initialValue: existing?.text ?? "")
        _quantity = State(initialValue: existing?.quantity ?? "")
    }

    var body: some View {
        SheetFrame(title: list.name) {
            Form {
                FormText(label: "Item", text: $name, max: 160).focused($focus)
                FormText(label: "Quantity", text: $quantity, max: 40)
                CommandButton(existing == nil ? "Add item" : "Save item", prominent: true, closes: true) {
                    id in
                    let input = Wire.AddListItemRequest(
                        requestId: id, text: name.trimmed, quantity: quantity.orNil)
                    if let item = existing {
                        try await home.save("/list-items/\(item.id)", input, method: "PUT")
                    } else {
                        try await home.save("/lists/\(list.id)/items", input)
                    }
                }.disabled(!(1...160).contains(name.trimmed.count) || quantity.count > 40).id([
                    name, quantity,
                ])
                if let item = existing {
                    CommandButton(
                        "Remove item", destructive: true, closes: true,
                        confirm: "Remove this item from \(list.name)?"
                    ) { id in
                        try await home.save(
                            "/list-items/\(item.id)/archives", Wire.PhoneCommand(requestId: id))
                    }
                }
            }.onAppear { if existing == nil { focus = true } }
        }
    }
}

struct ListSettingsPage: View {
    @Environment(Household.self) private var home
    @State private var adding = false
    @State private var editing: Wire.HouseholdList?
    @State private var reordering = false

    var body: some View {
        Remote(Wire.HouseholdListSettings.self, "/list-settings") { settings in
            List {
                AddControl(label: "Create list") { adding = true }
                ForEach(settings.activeLists) { list in
                    Button {
                        editing = list
                    } label: {
                        Intro(
                            icon: "list.bullet", title: list.name, caption: "\(list.remainingCount) left",
                            tint: Color(hearth: list.color))
                    }.buttonStyle(.plain)
                }
                if settings.activeLists.count > 1 {
                    Button("Change order", systemImage: "arrow.up.arrow.down") { reordering = true }
                }
                if !settings.archivedLists.isEmpty {
                    Section("Archived") {
                        ForEach(settings.archivedLists) { list in
                            HStack {
                                Text(list.name)
                                Spacer()
                                CommandButton("Restore", confirm: "Restore \(list.name)?") { id in
                                    try await home.save(
                                        "/lists/\(list.id)/restorations", Wire.PhoneCommand(requestId: id))
                                }
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $adding) { ListForm() }
            .sheet(item: $editing) { ListForm(list: $0) }
            .sheet(isPresented: $reordering) {
                ReorderPage(
                    title: "List order", order: settings.activeLists.map(\.id),
                    names: Dictionary(uniqueKeysWithValues: settings.activeLists.map { ($0.id, $0.name) })
                ) { keys, id in
                    try await home.save(
                        "/list-order", Wire.ReorderHouseholdListsRequest(requestId: id, orderedListIds: keys),
                        method: "PUT")
                }
            }
        }
    }
}

private struct ListForm: View {
    @Environment(Household.self) private var home
    let list: Wire.HouseholdList?
    @State private var draft: Wire.CreateHouseholdListRequest
    init(list: Wire.HouseholdList? = nil) {
        self.list = list
        _draft = State(
            initialValue: .init(
                requestId: "", name: list?.name ?? "", type: list?.type ?? "custom",
                color: list?.color ?? "#2f766d"))
    }
    var body: some View {
        SheetFrame(title: list == nil ? "New list" : "Edit list") {
            Form {
                FormText(label: "Name", text: $draft.name, max: 100)
                Picker("Type", selection: $draft.type) {
                    ForEach(["grocery", "packing", "shopping", "wish", "custom"], id: \.self) {
                        Text($0.readable).tag($0)
                    }
                }
                DisclosureGroup("Colour") { Swatches(chosen: $draft.color, choices: Swatches.defaults) }
                CommandButton("Save list", prominent: true, closes: true) { key in
                    var input = draft
                    input.name = draft.name.trimmed
                    input.requestId = key
                    try await home.save(
                        "/lists" + (list.map { "/" + $0.id } ?? ""), input,
                        method: list == nil ? "POST" : "PUT")
                }.disabled(!(1...100).contains(draft.name.trimmed.count)).id(draft)
                if let list {
                    CommandButton(
                        "Archive list", destructive: true, closes: true,
                        confirm: "Archive this list and keep its items?"
                    ) { key in
                        try await home.save("/lists/\(list.id)/archives", Wire.PhoneCommand(requestId: key))
                    }
                }
            }
        }
    }
}

extension Swatches {
    static let defaults = [
        "#2f766d", "#d77747", "#537abf", "#895ab7", "#ba4560", "#387341", "#584a94", "#705337", "#98761a",
        "#426978",
    ]
}
