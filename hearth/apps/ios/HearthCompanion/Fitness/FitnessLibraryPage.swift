import SwiftUI
import UniformTypeIdentifiers

struct FitnessLibraryPage: View {
    @State private var edit: Wire.FitnessLibraryExercise?
    @State private var query = ""

    var body: some View {
        Remote(Wire.FitnessLibrary.self, "/fitness/exercises") { library in
            let matches = library.exercises.filter {
                query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
            }
            List {
                ForEach(matches) { exercise in
                    Button {
                        edit = exercise
                    } label: {
                        Intro(
                            icon: exercise.demonstration == nil
                                ? "figure.strengthtraining.traditional" : "play.rectangle",
                            title: exercise.name,
                            caption: exercise.demonstration == nil ? "Instructions" : "Includes a video",
                            tint: .heather)
                    }.buttonStyle(.plain)
                }
                if matches.isEmpty {
                    if !query.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        Quiet("Create an exercise once, then use it in anyone’s workouts.", icon: "dumbbell")
                    }
                }
            }
            .toolbar {
                AddControl(label: "New exercise") {
                    edit = .init(
                        id: "library_" + UUID().uuidString.lowercased(), name: "", instructions: "",
                        version: 0, demonstration: nil)
                }.disabled(library.exercises.count >= 100)
            }
        }
        .navigationTitle("Exercise library").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query)
        .sheet(item: $edit) { exercise in ExerciseEditor(original: exercise) }
    }
}

private struct ExerciseEditor: View {
    @Environment(Household.self) private var home
    let original: Wire.FitnessLibraryExercise
    @State private var name: String
    @State private var notes: String
    @State private var picking = false
    @State private var reading = false
    @State private var clip: Data?
    @State private var selection = UUID()
    @State private var issue: String?
    private var path: String { "/fitness/exercises/" + original.id }
    private var editing: Bool { original.name != name || original.instructions != notes }
    private func command(_ id: String) -> Wire.FitnessLibraryCommand {
        Wire.FitnessLibraryCommand(requestId: id, expectedVersion: original.version)
    }
    init(original: Wire.FitnessLibraryExercise) {
        self.original = original
        _name = State(initialValue: original.name)
        _notes = State(initialValue: original.instructions)
    }

    var body: some View {
        SheetFrame(title: original.version == 0 ? "New exercise" : original.name) {
            Form {
                Section {
                    FormText(label: "Name", text: $name, max: 80)
                    FormText(label: "Instructions", text: $notes, max: 2000, multiline: true)
                    CommandButton("Save exercise", prominent: true, closes: true) { id in
                        let body = Wire.SaveFitnessLibraryExercise(
                            requestId: id, expectedVersion: original.version,
                            name: name.trimmed, instructions: notes.trimmed)
                        try await home.save(path, body, method: "PUT")
                    }.disabled(!editing || !(1...80).contains(name.trimmed.count) || notes.count > 2000)
                        .id([name, notes])
                } footer: {
                    if original.version == 0 {
                        Text("Save the exercise first, then reopen it to add a video.")
                    } else if editing {
                        Text("Save your changes before editing the video.")
                    }
                }.disabled(clip != nil || reading)
                if original.version > 0 {
                    Section {
                        if let demo = original.demonstration {
                            WatchExercise(id: demo.id, instructions: original.instructions)
                        }
                        if let clip {
                            CommandButton(
                                original.demonstration == nil ? "Upload video" : "Replace video",
                                icon: "arrow.up.circle", closes: true,
                                confirm: "Share this video with every workout that uses \(original.name)?"
                            ) { key in
                                try await home.uploadVideo(clip, exercise: original.id, command: command(key))
                            }.id(selection)
                            Button("Discard selection", role: .cancel) { self.clip = nil }
                        } else if reading {
                            ProgressView("Reading video…")
                        } else {
                            Button("Choose MP4", systemImage: "folder") { picking = true }
                            if original.demonstration != nil {
                                CommandButton(
                                    "Remove video", destructive: true, closes: true,
                                    confirm: "Remove this video from every linked workout?"
                                ) { id in
                                    try await home.save(path + "/remove-video", command(id))
                                }
                            }
                        }
                        if let issue { Quiet(issue, icon: "exclamationmark.circle") }
                    } header: {
                        Text("Demonstration")
                    } footer: {
                        Text(
                            "H.264 MP4 · up to 10 minutes and 25 MB. Use a clip you have permission to share. Videos play silently."
                        )
                    }
                    .disabled(editing)
                    Section {
                        CommandButton(
                            "Archive exercise", destructive: true, closes: true,
                            confirm:
                                "Remove this exercise from the library? Existing workouts keep their written steps."
                        ) { id in
                            try await home.save(path + "/archive", command(id))
                        }.disabled(editing || reading || clip != nil)
                    }
                }
            }.fileImporter(isPresented: $picking, allowedContentTypes: [.mpeg4Movie]) { result in
                guard case .success(let url) = result else {
                    issue = "Choose a readable MP4."
                    return
                }
                reading = true
                issue = nil
                Task {
                    defer { reading = false }
                    do {
                        clip = try await PrivateClip.read(url)
                        selection = UUID()
                    } catch { issue = "Choose a readable MP4 under 25 MB." }
                }
            }
        }
        .interactiveDismissDisabled(editing || reading || clip != nil)
    }
}
