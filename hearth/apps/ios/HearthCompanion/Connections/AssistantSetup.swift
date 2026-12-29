import SwiftUI

/// For optional, server-managed HA providers only. No token enters a navigation
/// path, saved draft, error message, background transfer, or the adult Keychain.
struct AssistantTestForm: View {
    let title: String
    let test: @MainActor (Wire.HomeAssistantConnectionTestRequest) async throws -> Void
    @Environment(Household.self) private var home
    @Environment(\.scenePhase) private var phase
    @State private var address = ""
    @State private var token = ""
    @State private var checking = false
    @State private var failure: HouseholdError?

    private var valid: Bool {
        guard let parts = URLComponents(string: address.trimmed, encodingInvalidCharacters: false),
            let host = parts.host, !host.isEmpty,
            ["http", "https"].contains(parts.scheme?.lowercased()), parts.user == nil, parts.password == nil,
            parts.query == nil, parts.fragment == nil, parts.path.isEmpty || parts.path == "/"
        else { return false }
        return address.trimmed.count <= 500 && (20...512).contains(token.trimmed.count)
    }

    var body: some View {
        Section {
            TextField("Home Assistant address", text: $address).keyboardType(.URL).machineInput()
            SecureField("Long-lived access token", text: $token).machineInput().privacySensitive()
            PrimaryAction(title, busy: checking) {
                guard valid, home.ready, !checking else { return }
                let input = Wire.HomeAssistantConnectionTestRequest(
                    serverUrl: address.trimmed, accessToken: token.trimmed)
                token = ""
                checking = true
                failure = nil
                Task {
                    defer { checking = false }
                    do { try await test(input) } catch { failure = HouseholdError.safe(error) }
                }
            }.disabled(!valid || checking || !home.ready)
            if let failure { IssueLabel(issue: failure) }
        } footer: {
            Text(
                "Only use a trusted Home Assistant address. Your private Hearth server checks the token. This device clears the field after you tap \(title)."
            )
        }.disabled(checking).onChange(of: phase) { if phase == .background { token = "" } }
    }
}

struct AssistantSetup: View {
    @Environment(Household.self) private var home
    @State private var test: Wire.HomeAssistantConnectionTestResult?
    var body: some View {
        if home.enabled.home {
            Form {
                if let test {
                    AutomationChoices(test: test)
                    Button("Start again") { self.test = nil }
                } else {
                    AssistantTestForm(title: "Test connection") { input in
                        test = try await home.send(
                            "/home-assistant-connection-tests", input,
                            as: Wire.HomeAssistantConnectionTestResult.self)
                    }
                }
            }
            .navigationTitle("Home controls").navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Module off", systemImage: "house")
        }
    }
}

private struct AutomationChoices: View {
    @Environment(Household.self) private var home
    let test: Wire.HomeAssistantConnectionTestResult
    @State private var label = "Home Assistant"
    @State private var choice = Wire.SaveHomeAssistantConnectionRequestMappings(
        occupancyId: "", televisionPowerId: "", hearthForegroundId: "", protectedMediaId: "",
        eveningScriptId: "", goodnightScriptId: "", screenOffScriptId: "")

    private var valid: Bool {
        let states = Set([
            choice.occupancyId, choice.televisionPowerId, choice.hearthForegroundId, choice.protectedMediaId,
        ])
        let scripts = Set([choice.eveningScriptId, choice.goodnightScriptId, choice.screenOffScriptId])
        return !states.contains("") && states.count == 4 && !scripts.contains("") && scripts.count == 3
            && (1...80).contains(label.trimmed.count)
    }
    var body: some View {
        Section(test.instanceName) {
            TextField("Name", text: $label)
        }
        Section("Safety signals") {
            selection("Presence", test.options.occupancy, $choice.occupancyId)
            selection("TV power", test.options.televisionPower, $choice.televisionPowerId)
            selection("Hearth visible", test.options.hearthForeground, $choice.hearthForegroundId)
            selection("Protected media", test.options.protectedMedia, $choice.protectedMediaId)
        }
        Section("Actions") {
            selection("Evening", test.options.scripts, $choice.eveningScriptId)
            selection("Goodnight", test.options.scripts, $choice.goodnightScriptId)
            selection("Screen off", test.options.scripts, $choice.screenOffScriptId)
        }
        Section {
            CommandButton(
                "Save home controls", prominent: true, closes: true,
                confirm: "Allow Hearth to read these four signals and run these three scripts?"
            ) { key in
                let request = Wire.SaveHomeAssistantConnectionRequest(
                    requestId: key, testId: test.testId, label: label.trimmed, mappings: choice)
                try await home.save("/home-assistant-connection", request, method: "PUT")
                await home.refresh()
            }.disabled(!valid).id(choice).id(label)
        } footer: {
            Text("Choose a different signal or script for each role.")
        }
    }
    private func selection(
        _ name: String, _ options: [Wire.HomeAssistantConnectionOption], _ selected: Binding<String>
    ) -> some View {
        Picker(name, selection: selected) {
            Text(options.isEmpty ? "None available" : "Choose").tag("")
            ForEach(options) { Text($0.displayName).tag($0.id) }
        }.pickerStyle(.navigationLink)
    }
}

struct IndoorSettingsPage: View {
    @Environment(Household.self) private var home
    @State private var discovery: Wire.IndoorDiscovery?
    @State private var replace = false
    private let path = "/indoor-climate-settings"

    var body: some View {
        Remote(Wire.IndoorSettings.self, path) { saved in
            Form {
                if let discovery {
                    SensorRooms(discovery: discovery, initial: saved, replace: replace)
                    Button("Cancel changes", role: .cancel) {
                        self.discovery = nil
                        replace = false
                    }
                } else if !saved.configured || replace {
                    AssistantTestForm(title: "Find sensors") { request in
                        discovery = try await home.send(
                            path + "/tests", request, as: Wire.IndoorDiscovery.self)
                    }
                    if saved.configured { Button("Cancel", role: .cancel) { replace = false } }
                } else {
                    Section {
                        ForEach(saved.rooms) { room in
                            let metrics = [
                                room.temperatureId != nil ? "Temperature" : nil,
                                room.humidityId != nil ? "Humidity" : nil,
                            ]
                            Intro(
                                icon: "thermometer.medium", title: room.label,
                                caption: metrics.compactMap { $0 }.joined(separator: " · "), tint: .lake)
                        }
                        CommandButton("Choose sensors", icon: "sensor", refresh: false) { _ in
                            discovery = try await home.send(
                                path + "/discoveries", EmptyBody(), as: Wire.IndoorDiscovery.self)
                        }
                        Button("Replace source") { replace = true }
                    } footer: {
                        Text("Home Assistant keeps the history. Hearth reads the selected rooms for Weather.")
                    }
                }
            }
        }
    }
}

extension Wire.IndoorRoomSelection {
    static func isValid(_ rooms: [Self], options: [Wire.IndoorDiscoveryOptionsItem]) -> Bool {
        let ids = rooms.flatMap { [$0.temperatureId, $0.humidityId].compactMap { $0 } }
        guard rooms.count <= 8, ids.count == Set(ids).count, Set(rooms.map(\.id)).count == rooms.count else {
            return false
        }
        for room in rooms {
            guard (1...60).contains(room.label.trimmed.count),
                room.temperatureId != nil || room.humidityId != nil
            else { return false }
            if let id = room.temperatureId,
                !options.contains(where: { $0.id == id && $0.metric == "temperature" })
            {
                return false
            }
            if let id = room.humidityId, !options.contains(where: { $0.id == id && $0.metric == "humidity" })
            {
                return false
            }
        }
        return true
    }
}

private struct SensorRooms: View {
    @Environment(Household.self) private var home
    let discovery: Wire.IndoorDiscovery
    let initial: Wire.IndoorSettings
    let replace: Bool
    @State private var rooms: [Wire.IndoorRoomSelection]
    @State private var revision: Int
    init(discovery: Wire.IndoorDiscovery, initial: Wire.IndoorSettings, replace: Bool) {
        self.discovery = discovery
        self.initial = initial
        self.replace = replace
        _revision = State(initialValue: initial.revision)
        _rooms = State(initialValue: replace ? [] : initial.rooms)
    }

    var body: some View {
        if discovery.options.isEmpty {
            Quiet("No compatible measurement sensors found.", icon: "info.circle")
        }
        ForEach($rooms) { $room in
            Section {
                TextField("Room name", text: $room.label)
                sensor("temperature", selection: $room.temperatureId)
                sensor("humidity", selection: $room.humidityId)
                let id = room.id
                Button("Remove room", role: .destructive) { rooms.removeAll { $0.id == id } }
            }
        }
        Section {
            if rooms.count < 8 {
                Button("Add room", systemImage: "plus") {
                    rooms.append(
                        .init(
                            id: "room_" + UUID().uuidString.lowercased(), label: "", temperatureId: nil,
                            humidityId: nil))
                }
            }
            CommandButton(
                "Save indoor sensors", prominent: true, closes: true,
                confirm: rooms.isEmpty ? "Stop showing indoor readings for all rooms?" : nil
            ) { id in
                let input = Wire.SaveIndoorSettings(
                    requestId: id, testId: discovery.testId, revision: revision, rooms: rooms)
                try await home.save("/indoor-climate-settings", input, method: "PUT")
            }.id(rooms).disabled(
                initial.revision != revision
                    || !Wire.IndoorRoomSelection.isValid(rooms, options: discovery.options)
                    || (replace && rooms.isEmpty))
        } footer: {
            if initial.revision != revision {
                Text("Another phone changed the rooms. Cancel and reload before editing.")
            } else {
                Text("Name each room and select at least one sensor. Use each sensor once.")
            }
        }
    }
    private func sensor(_ metric: String, selection: Binding<String?>) -> some View {
        let options = discovery.options.filter { $0.metric == metric }
        return Picker(metric.capitalized, selection: selection) {
            Text("None").tag(nil as String?)
            if let current = selection.wrappedValue, !options.contains(where: { $0.id == current }) {
                Text("Unavailable").tag(Optional(current))
            }
            ForEach(options) { option in Text(option.label).tag(Optional(option.id)) }
        }.pickerStyle(.navigationLink)
    }
}
