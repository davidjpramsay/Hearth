import SwiftUI

extension Wire.BridgePairingApproval {
    /// This list is the scope described to the adult. A new server module needs a fresh decision.
    static let disclosedModules = [
        "calendar", "weather", "reminders", "chores", "lists", "meals", "home", "photos", "games", "notices",
        "dailyVerse", "nba", "morningRoutine", "afternoonRoutine", "fitness",
    ]
    static func make(code: String, screens: [Wire.PairedDevice], key: String) throws -> Self {
        let ids = screens.filter(\.canPairBridge).map(\.id)
        guard code.isInvitationCode, ids.count <= 20, Set(ids).count == ids.count else {
            throw HouseholdError.invalidInput
        }
        return .init(
            requestId: key, screenIds: ids, shareChores: true, shareCalendar: true, controlChores: true,
            controlModules: true, moduleIds: disclosedModules, code: code)
    }
}
extension Wire.PairedDevice {
    var canPairBridge: Bool { type == "television" && status == "connected" && revokedAt == nil }
}

struct AssistantPage: View {
    @Environment(Household.self) private var home
    var body: some View {
        HomePage {
            Heading("Home Assistant controls Hearth")
            Remote(Wire.BridgeConnection?.self, "/home-assistant-bridge") { connection in
                BridgeApproval(connection: connection)
            }
            if home.enabled.home {
                Heading("Hearth controls Home Assistant")
                Remote(Wire.HomeAssistantConnectionSettings?.self, "/home-assistant-connection") { settings in
                    Panel {
                        if let settings {
                            Intro(icon: "house.fill", title: settings.label, caption: settings.message)
                            LabeledContent("Last checked", value: home.clock.stamp(settings.lastCheckedAt))
                            DisclosureGroup("Safety signals and scripts") {
                                LabeledContent("Presence", value: settings.stateMappings.occupancy)
                                LabeledContent("TV power", value: settings.stateMappings.televisionPower)
                                LabeledContent(
                                    "Hearth on screen", value: settings.stateMappings.hearthForeground)
                                LabeledContent(
                                    "Media protection", value: settings.stateMappings.protectedMedia)
                                LabeledContent("Evening", value: settings.actionMappings.evening)
                                LabeledContent("Goodnight", value: settings.actionMappings.goodnight)
                                LabeledContent("Screen off", value: settings.actionMappings.screenOff)
                            }
                            NavigationLink(value: Destination.home) {
                                Label("Home controls", systemImage: "switch.2")
                            }
                        } else {
                            Quiet(
                                "Optional. Run your chosen Evening, Goodnight and Screen off scripts from Hearth.",
                                icon: "house")
                        }
                        NavigationLink(settings == nil ? "Set up home controls" : "Replace home controls") {
                            AssistantSetup()
                        }
                        if settings != nil {
                            CommandButton(
                                "Disconnect home controls", destructive: true,
                                confirm:
                                    "Remove the saved home controls connection? Your automations in Home Assistant will stay in place."
                            ) { id in
                                try await home.save(
                                    "/home-assistant-connection/removals", PhotoCommand(requestId: id))
                                await home.refresh()
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct BridgeApproval: View {
    let connection: Wire.BridgeConnection?
    @Environment(Household.self) private var home
    @Environment(\.scenePhase) private var phase
    @State private var code = ""
    @State private var waiting = false
    @State private var timeout = false
    @State private var frozen: Wire.BridgePairingApproval?
    @State private var exchanging = false
    private var path: String { "/home-assistant-bridge" }
    private var screens: [Wire.PairedDevice] { home.context.admin.pairedDevices.filter(\.canPairBridge) }

    var body: some View {
        Panel {
            if let grant = connection, grant.revokedAt == nil {
                let enabled = screens.filter { grant.screenIds.contains($0.id) }
                Intro(
                    icon: "link.circle.fill", title: "Connected",
                    caption: "Since " + home.clock.stamp(grant.createdAt))
                LabeledContent("Screens", value: enabled.map(\.name).joined(separator: ", ").orNil ?? "None")
                LabeledContent("Calendar", value: grant.shareCalendar ? "Read" : "No access")
                LabeledContent(
                    "Chores",
                    value: grant.controlChores ? "Read & complete" : grant.shareChores ? "Read" : "No access")
                LabeledContent(
                    "Module switches", value: grant.controlModules ? String(grant.moduleIds.count) : "None")
                if enabled.count < screens.count || !grant.controlChores || !grant.shareCalendar
                    || !grant.controlModules
                    || !Set(Wire.BridgePairingApproval.disclosedModules).isSubset(of: grant.moduleIds)
                {
                    Quiet("Reconnect to include new screens or modules.", icon: "info.circle")
                }
                revoke("Disconnect Home Assistant")
            } else if waiting {
                if timeout {
                    Quiet("Still waiting. Check the setup window in Home Assistant.", icon: "hourglass")
                } else {
                    ProgressView("Approved. Waiting for Home Assistant…")
                }
                Button("Check connection") { home.changed() }
                revoke("Cancel approval")
            } else {
                Text(
                    "Add the Hearth integration in Home Assistant. Type the six letters it shows into the box below."
                )
                let names = screens.map(\.name).joined(separator: ", ")
                Quiet(names.isEmpty ? "No paired screens yet." : "Screens · " + names, icon: "tv")
                Text(
                    "Allows screen navigation, reading Calendar and Chores, completing or reopening chores, and switching the current household modules on and off."
                ).font(.callout)
                if screens.count > 20 {
                    Quiet("Pair up to 20 screens before approving.", icon: "exclamationmark.circle")
                }
                TextField("Six letters", text: $code).textFieldStyle(.roundedBorder)
                    .keyboardType(.asciiCapable).textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .onChange(of: code) { _, text in code = text.normalisedCode }.disabled(
                        frozen != nil || exchanging)
                CommandButton(
                    frozen == nil ? "Approve Home Assistant" : "Retry approval", prominent: true,
                    confirm: "Allow Home Assistant to use the screens and permissions shown?"
                ) { key in
                    let request =
                        try frozen ?? Wire.BridgePairingApproval.make(code: code, screens: screens, key: key)
                    exchanging = true
                    defer { exchanging = false }
                    frozen = request
                    do {
                        let ack = try await home.send(
                            path + "/pairing-approvals", request, as: Wire.BridgePairingApprovalResult.self)
                        guard ack.approved else { throw HouseholdError.invalidResponse }
                        code = ""
                        frozen = nil
                        timeout = false
                        waiting = true
                    } catch {
                        let issue = HouseholdError.safe(error)
                        if [.invalidInput, .notAllowed, .conflict, .notFound].contains(issue) {
                            frozen = nil
                        }
                        throw issue
                    }
                }.id(code).disabled(!code.isInvitationCode || screens.count > 20 || exchanging)
                if frozen != nil && !exchanging { revoke("Cancel approval") }
            }
        }
        .onChange(of: connection?.id) { _, next in
            if next != nil {
                waiting = false
                frozen = nil
                code = ""
            }
        }
        .task(id: waiting && phase == .active && connection == nil) {
            guard waiting, phase == .active, connection == nil else { return }
            for _ in 0..<100 {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard home.ready else { continue }
                if let _: Wire.BridgeConnection = try? await home.get(path, as: Wire.BridgeConnection?.self) {
                    home.changed()
                    return
                }
            }
            timeout = true
        }
    }
    private func revoke(_ title: String) -> some View {
        CommandButton(
            title, destructive: true, confirm: "Revoke Home Assistant’s permission to control Hearth?"
        ) { key in
            try await home.save(path + "/revocations", PhotoCommand(requestId: key))
            code = ""
            waiting = false
            frozen = nil
        }
    }
}
