import SwiftUI

struct SystemPage: View {
    @Environment(Household.self) private var home
    @State private var success = false
    var body: some View {
        Remote(Wire.SystemStatus.self, "/system-status") { status in
            List {
                Section("Your Hearth") {
                    LabeledContent("Server", value: String(status.version.prefix(12)))
                    LabeledContent("Access", value: status.mode.readable)
                    LabeledContent(
                        "iOS app",
                        value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                    NavigationLink("Check server updates") { UpdatesPage() }
                }
                Section("Database") {
                    LabeledContent("Status", value: status.database.state.readable)
                    LabeledContent("Schema", value: String(status.database.migrationVersion))
                    Text(status.database.message).font(.footnote).foregroundStyle(.secondary)
                }
                Section("Backups") {
                    LabeledContent("Last successful", value: home.clock.stamp(status.backup.lastSuccessfulAt))
                    if let bytes = status.backup.sizeBytes {
                        LabeledContent(
                            "Size",
                            value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                    }
                    LabeledContent("Scheduled", value: status.backup.scheduled ? "Yes" : "No")
                    Text(status.backup.message).font(.callout).foregroundStyle(.secondary)
                    if status.backup.state != "not-configured" {
                        CommandButton(
                            "Create server backup", confirm: "Create a backup on your Hearth server?"
                        ) { id in
                            try await home.save(
                                "/system-backups", Wire.PhoneCommand(requestId: id), timeout: 120)
                            success = true
                        }
                        if success { Quiet("Backup request accepted") }
                    }
                }
                Section("Connections") {
                    ForEach(home.context.admin.integrations, id: \.kind) { item in
                        LabeledContent(item.kind.readable, value: item.status.readable)
                    }
                }
                Section { NavigationLink("Recent activity", value: Destination.activity) }
            }
        }
    }
}

private struct UpdatesPage: View {
    @Environment(Household.self) private var home
    @Environment(\.scenePhase) private var phase
    @State private var checking = 0
    @State private var requested: String?
    @State private var deadline: Date?
    var body: some View {
        Remote(
            String(checking),
            load: { api in try await api.get("/appliance-update", as: Wire.ApplianceUpdateStatus.self) }
        ) { status in
            let busy = ["queued", "installing", "checking-health", "rolling-back"].contains(
                status.operation.phase)
            List {
                Section {
                    LabeledContent("Installed", value: String(status.installedVersion.prefix(12)))
                    LabeledContent("Checked", value: home.clock.stamp(status.checkedAt))
                    if status.supported, let next = status.availableRelease, status.updateAvailable {
                        LabeledContent("Available", value: String(next.version.prefix(12)))
                        Text(next.summary)
                    } else if !status.supported {
                        Quiet("Use your server’s installer for updates.", icon: "server.rack")
                    } else if status.availableRelease != nil {
                        Quiet("Up to date")
                    }
                }
                if status.supported {
                    Section("Checks") {
                        check("Internet", status.checks.internet)
                        check("Storage", status.checks.storage)
                        check("Power", status.checks.power)
                    }
                    Section("Installation") {
                        Text(status.operation.message)
                        if busy { ProgressView(value: Double(status.operation.progress), total: 100) }
                        if let requested, status.installedVersion == requested {
                            Quiet("New release installed")
                        } else if requested != nil && !busy && status.operation.phase != "failed" {
                            Quiet(
                                "Checking for the requested version. The server may restart.",
                                icon: "arrow.clockwise")
                        }
                        if status.canInstall, status.updateAvailable, !busy,
                            let release = status.availableRelease,
                            requested == nil || status.operation.phase == "failed"
                        {
                            CommandButton(
                                "Install server update",
                                confirm: "Update Hearth for every device? The server may restart briefly."
                            ) { id in
                                try await home.confirm()
                                requested = release.version
                                deadline = Date().addingTimeInterval(180)
                                do {
                                    try await home.save(
                                        "/appliance-updates",
                                        Wire.InstallApplianceUpdateRequest(
                                            requestId: id,
                                            targetVersion: release.version), timeout: 120)
                                } catch {
                                    if HouseholdError.safe(error) != .disconnected {
                                        requested = nil
                                        deadline = nil
                                    }
                                    throw error
                                }
                            }.id(release.version)
                        }
                    }
                }
                Button("Check again") { checking += 1 }.disabled(!home.ready)
            }.task(id: "\(phase)-\(checking)-\(busy)-\(requested ?? "")") {
                guard phase == .active, home.ready,
                    busy
                        || (requested != nil && requested != status.installedVersion
                            && (deadline ?? .distantPast) > .now && status.operation.phase != "failed")
                else { return }
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
                checking += 1
            }
        }.navigationTitle("Server updates")
    }
    private func check(_ label: String, _ item: Wire.ApplianceUpdateCheck) -> some View {
        Intro(
            icon: item.state == "ready" ? "checkmark" : "exclamationmark", title: label,
            caption: item.message, tint: item.state == "ready" ? .pine : .ochre)
    }
}

struct ActivityPage: View {
    @Environment(Household.self) private var home
    @State private var query = ""
    var body: some View {
        Remote(Wire.ActivityFeed.self, "/activity?limit=50") { feed in
            List {
                ForEach(
                    feed.entries.filter { query.isEmpty || title($0).localizedCaseInsensitiveContains(query) }
                ) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title(entry)).font(.headline)
                        Text(
                            (home.member(entry.actorId)?.displayName ?? entry.actorType.readable) + " · "
                                + home.clock.stamp(entry.occurredAt)
                        ).font(.subheadline).foregroundStyle(.secondary)
                        Text(entry.source.readable + " · " + entry.result.readable).font(.caption)
                    }.padding(.vertical, 3)
                }
                if feed.entries.isEmpty { Quiet("No recent changes", icon: "clock") }
            }
        }.searchable(text: $query, prompt: "Search recent activity")
    }
    private func title(_ item: Wire.AuditSummary) -> String {
        item.action.replacingOccurrences(of: ".", with: " · ").readable
    }
}
