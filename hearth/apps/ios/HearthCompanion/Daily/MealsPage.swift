import SwiftUI

struct MealsPage: View {
    @Environment(Household.self) private var home
    @State private var week: String?
    @State private var edit: MealSlot?
    @State private var copyWeek = false
    private var start: String { week ?? home.clock.weekStart }
    var body: some View {
        VStack(spacing: 0) {
            IntervalBar(
                title:
                    "\(home.clock.dayLabel(start)) – \(home.clock.dayLabel(home.clock.adding(6, to: start)))",
                unit: "week"
            ) {
                week = home.clock.adding($0 * 7, to: start)
            }.padding(.horizontal)
            Remote(Wire.MealPlan.self, "/meal-plan?start=" + start) { plan in
                List {
                    ForEach(plan.days, id: \.localDate) { day in
                        Section(
                            day.isToday ? "Today · \(day.dateLabel)" : "\(day.dayLabel) · \(day.dateLabel)"
                        ) {
                            ForEach(["breakfast", "lunch", "dinner"], id: \.self) { slot in
                                let entry = day.entries.first { $0.slot == slot }
                                Button {
                                    edit = MealSlot(day: day.localDate, slot: slot, entry: entry, plan: plan)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(
                                            systemName: slot == "breakfast"
                                                ? "cup.and.saucer"
                                                : slot == "lunch" ? "sun.max" : "fork.knife"
                                        )
                                        .frame(width: 28).foregroundStyle(.tint)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(slot.readable).font(.caption).foregroundStyle(.secondary)
                                            if let entry {
                                                Text(entry.mealName).font(.body.weight(.medium))
                                                if let note = entry.note {
                                                    Text(note).font(.subheadline).foregroundStyle(.secondary)
                                                }
                                            } else {
                                                Text("Add meal").foregroundStyle(.tint)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: entry == nil ? "plus" : "chevron.right").font(
                                            .footnote
                                        ).foregroundStyle(.secondary)
                                    }.frame(minHeight: 44).contentShape(.rect)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    Section("Plan this week") {
                        NavigationLink("Saved meals", value: Destination.mealSettings)
                        Button("Copy from another week") { copyWeek = true }
                        if plan.days.contains(where: { !$0.entries.isEmpty }) {
                            CommandButton(
                                "Clear this week", destructive: true,
                                confirm:
                                    "Clear the meals for \(plan.displayRange)? Saved meals stay in your library."
                            ) { id in
                                try await plan.checkUnchanged(home)
                                try await home.save(
                                    "/meal-plan-week-clears",
                                    Wire.ClearMealPlanWeekRequest(requestId: id, startDate: plan.startDate))
                            }
                        }
                    }
                }
                .sheet(item: $edit) { MealEditor(slot: $0) }
                .sheet(isPresented: $copyWeek) {
                    CopyMeals(plan: plan, source: home.clock.adding(-7, to: start))
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("This week") { week = nil }
                    NavigationLink("Saved meals", value: Destination.mealSettings)
                    Button("Copy another week") { copyWeek = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }.accessibilityLabel("Meal options")
            }
        }
    }
}

extension Wire.MealPlan {
    @MainActor func checkUnchanged(_ home: Household) async throws {
        let latest: Wire.MealPlan = try await home.get("/meal-plan?start=" + startDate)
        guard latest.days == days else { throw HouseholdError.conflict }
    }
}

private struct MealSlot: Identifiable {
    let day: String
    let slot: String
    let entry: Wire.MealPlanEntry?
    let plan: Wire.MealPlan
    var id: String { day + slot }
}

private struct MealEditor: View {
    @Environment(Household.self) private var home
    let slot: MealSlot
    @State private var choice: String
    @State private var name: String
    @State private var note: String
    init(slot: MealSlot) {
        self.slot = slot
        _choice = State(
            initialValue: slot.plan.savedMeals.first { $0.id == slot.entry?.savedMealId }?.id ?? "")
        _name = State(initialValue: slot.entry?.mealName ?? "")
        _note = State(initialValue: slot.entry?.note ?? "")
    }
    var body: some View {
        SheetFrame(title: slot.slot.readable) {
            Form {
                Section(home.clock.dayLabel(slot.day)) {
                    if !slot.plan.savedMeals.isEmpty {
                        Picker("Saved meal", selection: $choice) {
                            Text("Enter a meal").tag("")
                            ForEach(slot.plan.savedMeals) { meal in Text(meal.name).tag(meal.id) }
                        }.onChange(of: choice) { _, value in
                            if let chosen = slot.plan.savedMeals.first(where: { $0.id == value }) {
                                name = chosen.name
                            }
                        }
                    }
                    if choice.isEmpty { FormText(label: "Meal", text: $name, max: 160) }
                    FormText(label: "Note", text: $note, max: 240, multiline: true)
                }
                Section {
                    CommandButton("Save meal", prominent: true, closes: true) { key in
                        try await home.save(
                            "/meal-plan-entries",
                            Wire.UpsertMealPlanRequest(
                                requestId: key, localDate: slot.day,
                                slot: slot.slot, mealName: name.trimmed, savedMealId: choice.orNil,
                                note: note.orNil), method: "PUT")
                    }.disabled(!(1...160).contains(name.trimmed.count) || note.count > 240).id([
                        choice, name, note,
                    ])
                    if let entry = slot.entry {
                        CommandButton(
                            "Remove meal", destructive: true, closes: true,
                            confirm: "Remove this meal from the week?"
                        ) { key in
                            try await slot.plan.checkUnchanged(home)
                            let other = slot.plan.days.flatMap(\.entries).filter { $0.id != entry.id }
                            if other.isEmpty {
                                try await home.save(
                                    "/meal-plan-week-clears",
                                    Wire.ClearMealPlanWeekRequest(
                                        requestId: key, startDate: slot.plan.startDate))
                            } else {
                                let entries = other.map {
                                    Wire.MealPlanEntryInput(
                                        localDate: $0.localDate, slot: $0.slot, mealName: $0.mealName,
                                        savedMealId: $0.savedMealId, note: $0.note)
                                }
                                try await home.save(
                                    "/meal-plan-weeks",
                                    Wire.UpdateMealPlanWeekRequest(
                                        requestId: key, startDate: slot.plan.startDate, entries: entries),
                                    method: "PUT")
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct CopyMeals: View {
    @Environment(Household.self) private var home
    let plan: Wire.MealPlan
    @State var source: String
    @State private var replace = false
    var body: some View {
        SheetFrame(title: "Copy meals") {
            Form {
                Section("Choose a day in the source week") {
                    LocalDateField(title: "From", value: $source)
                    LabeledContent("Week starting", value: home.clock.dayLabel(home.clock.monday(source)))
                    LabeledContent("Copy into", value: plan.displayRange)
                    Toggle("Replace existing meals", isOn: $replace)
                }
                CommandButton(
                    "Copy meals", closes: true,
                    confirm: replace ? "Replace the plan for \(plan.displayRange)?" : "Copy these meals?"
                ) { id in
                    try await plan.checkUnchanged(home)
                    try await home.save(
                        "/meal-plan-week-copies",
                        Wire.CopyMealPlanWeekRequest(
                            requestId: id, sourceStartDate: home.clock.monday(source),
                            targetStartDate: plan.startDate, replaceExisting: replace))
                }.disabled(home.clock.monday(source) == plan.startDate).id(source + String(replace))
            }
        }
    }
}

struct SavedMealsPage: View {
    @Environment(Household.self) private var home
    @State private var adding = false
    @State private var selected: Wire.SavedMeal?
    @State private var query = ""
    var body: some View {
        Remote(Wire.SavedMealLibrary.self, "/saved-meal-library") { library in
            List {
                AddControl(label: "Add saved meal") { adding = true }
                ForEach(
                    library.activeMeals.filter {
                        query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
                    }
                ) { meal in
                    Button {
                        selected = meal
                    } label: {
                        Intro(
                            icon: meal.favourite ? "heart.fill" : "fork.knife", title: meal.name,
                            caption: meal.preparationMinutes.map { "\($0) minutes" } ?? meal.description,
                            tint: meal.favourite ? .coral : .pine)
                    }.buttonStyle(.plain)
                }
                if !library.archivedMeals.isEmpty {
                    Section("Archived") {
                        ForEach(library.archivedMeals) { meal in
                            HStack {
                                Text(meal.name)
                                Spacer()
                                CommandButton("Restore", confirm: "Restore \(meal.name)?") { key in
                                    try await home.save(
                                        "/saved-meals/\(meal.id)/restorations",
                                        Wire.PhoneCommand(requestId: key))
                                }
                            }
                        }
                    }
                }
            }
        }.searchable(text: $query, prompt: "Find a meal")
            .sheet(isPresented: $adding) { SavedMealForm() }
            .sheet(item: $selected) { SavedMealForm(existing: $0) }
    }
}

private struct SavedMealForm: View {
    @Environment(Household.self) private var home
    let existing: Wire.SavedMeal?
    @State private var draft: Wire.CreateSavedMealRequest
    @State private var minutes: String
    @State private var detail: String
    init(existing: Wire.SavedMeal? = nil) {
        self.existing = existing
        _draft = State(
            initialValue: .init(
                requestId: "", name: existing?.name ?? "", description: nil, preparationMinutes: nil,
                favourite: existing?.favourite ?? false))
        _minutes = State(initialValue: existing?.preparationMinutes.map(String.init) ?? "")
        _detail = State(initialValue: existing?.description ?? "")
    }
    var body: some View {
        SheetFrame(title: "Saved meal") {
            Form {
                FormText(label: "Name", text: $draft.name, max: 140)
                FormText(label: "Description", text: $detail, max: 320, multiline: true)
                TextField("Preparation time in minutes", text: $minutes).keyboardType(.numberPad)
                Toggle("Favourite", isOn: $draft.favourite)
                CommandButton("Save meal", prominent: true, closes: true) { key in
                    var input = draft
                    input.requestId = key
                    input.name = input.name.trimmed
                    input.description = detail.orNil
                    input.preparationMinutes = Int(minutes)
                    try await home.save(
                        "/saved-meals" + (existing.map { "/" + $0.id } ?? ""), input,
                        method: existing == nil ? "POST" : "PUT")
                }.disabled(
                    !(1...140).contains(draft.name.trimmed.count) || detail.count > 320
                        || (!minutes.isEmpty && !(1...600).contains(Int(minutes) ?? 0))
                )
                .id([draft.name, detail, minutes, String(draft.favourite)])
                if let existing {
                    CommandButton(
                        "Archive meal", destructive: true, closes: true,
                        confirm: "Move this meal to the archive?"
                    ) { key in
                        try await home.save(
                            "/saved-meals/\(existing.id)/archives", Wire.PhoneCommand(requestId: key))
                    }
                }
            }
        }
    }
}
