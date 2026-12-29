import SwiftUI

extension Wire.FitnessWorkout {
    var issue: String? {
        if title.trimmed.count > 80 { return "Keep the workout name to 80 characters." }
        if days.isEmpty { return "Choose a workout day." }
        if let durationMinutes, !(1...1440).contains(durationMinutes) { return "Use 1–1440 minutes." }
        if let distanceKm, distanceKm <= 0 || distanceKm > 1000 {
            return "Choose a distance between 0 and 1000 km."
        }
        if notes.count > 1000 { return "Shorten the notes to 1000 characters." }
        if exercises.contains(where: { !(1...80).contains($0.name.trimmed.count) }) {
            return "Give each exercise a name."
        }
        for row in exercises {
            if let kg = row.weightKg, !(0...1000).contains(kg) { return "Check the weight for \(row.name)." }
            if let sets = row.sets, !(1...100).contains(sets) { return "Use 1–100 sets for \(row.name)." }
            if let reps = row.reps, !(1...1000).contains(reps) { return "Use 1–1000 reps for \(row.name)." }
        }
        return nil
    }
}

struct WorkoutForm: View {
    @Environment(\.dismiss) private var dismiss
    @State var workout: Wire.FitnessWorkout
    let goals: [Wire.FitnessPersonPlanGoalsItem]
    let save: (Wire.FitnessWorkout) -> Void
    @State private var showLibrary = false
    @State private var details = false
    var body: some View {
        SheetFrame(title: "Workout") {
            Form {
                Section {
                    Picker("Activity", selection: $workout.activity) {
                        ForEach(Wire.FitnessWorkout.activities, id: \.self) { type in
                            Text(Wire.FitnessWorkout.name(type)).tag(type)
                        }
                    }
                    TextField("Name (optional)", text: $workout.title)
                    if !goals.isEmpty {
                        Picker("Goal", selection: $workout.goalId) {
                            Text("General fitness").tag(nil as String?)
                            ForEach(goals) { goal in Text(goal.title).tag(Optional(goal.id)) }
                        }
                    }
                }
                Section("Every week") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 70))]) {
                        ForEach(Wire.FitnessWorkout.weekdays, id: \.self) { day in
                            let chosen = workout.days.contains(day)
                            Button {
                                var days = Set(workout.days)
                                days.toggle(day)
                                workout.days = Wire.FitnessWorkout.weekdays.filter(days.contains)
                            } label: {
                                Text(day.readable).font(.callout.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(chosen ? Color.white : Color.primary)
                                    .background(
                                        chosen ? Color.pine : Color.secondary.opacity(0.12),
                                        in: .rect(cornerRadius: 12))
                            }.buttonStyle(.plain).accessibilityAddTraits(chosen ? [.isSelected] : [])
                        }
                    }.padding(.vertical, 4)
                }
                Section {
                    DisclosureGroup("Duration, distance and notes", isExpanded: $details) {
                        LabeledContent("Minutes") {
                            TextField("Optional", value: $workout.durationMinutes, format: .number)
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                        LabeledContent("Distance (km)") {
                            TextField("Optional", value: $workout.distanceKm, format: .number)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                        FormText(label: "Notes", text: $workout.notes, max: 1000, multiline: true)
                    }
                }
                Section("Exercises") {
                    ForEach($workout.exercises) { $exercise in
                        ExerciseFields(exercise: $exercise)
                    }.onMove { workout.exercises.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { workout.exercises.remove(atOffsets: $0) }
                    if workout.exercises.count < 20 {
                        Button("Add exercise", systemImage: "plus") { add(nil) }
                        Button("From exercise library", systemImage: "books.vertical") { showLibrary = true }
                    }
                }
                if let issue = workout.issue { Quiet(issue, icon: "info.circle") }
            }
            .onAppear {
                details =
                    workout.durationMinutes != nil || workout.distanceKm != nil || !workout.notes.isEmpty
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        workout.title = workout.title.orNil ?? Wire.FitnessWorkout.name(workout.activity)
                        save(workout)
                        dismiss()
                    }.disabled(workout.issue != nil)
                }
            }
            .sheet(isPresented: $showLibrary) {
                SheetFrame(title: "Choose exercise") {
                    Remote(Wire.FitnessLibrary.self, "/fitness/exercises") { library in
                        List {
                            if library.exercises.isEmpty {
                                Quiet(
                                    "Add exercises in Manage fitness → Exercise library.",
                                    icon: "books.vertical")
                            }
                            ForEach(library.exercises) { item in
                                Button(item.name) {
                                    add(item)
                                    showLibrary = false
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func add(_ item: Wire.FitnessLibraryExercise?) {
        workout.exercises.append(
            .init(
                id: "exercise_" + UUID().uuidString.lowercased(), name: item?.name ?? "",
                libraryExerciseId: item?.id, weightKg: nil, sets: nil, reps: nil))
    }
}

private struct ExerciseFields: View {
    @Binding var exercise: Wire.FitnessExercise
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if exercise.libraryExerciseId != nil {
                Label(exercise.name, systemImage: "link").font(.headline)
                Button("Detach from library") { exercise.libraryExerciseId = nil }.buttonStyle(.borderless)
                    .font(.callout)
            } else {
                TextField("Exercise name", text: $exercise.name)
            }
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                TextField("kg", value: $exercise.weightKg, format: .number).keyboardType(.decimalPad)
                    .accessibilityLabel("Kilograms")
                TextField("Sets", value: $exercise.sets, format: .number).keyboardType(.numberPad)
                TextField("Reps", value: $exercise.reps, format: .number).keyboardType(.numberPad)
            }.textFieldStyle(.roundedBorder)
        }.padding(.vertical, 4)
    }
}
