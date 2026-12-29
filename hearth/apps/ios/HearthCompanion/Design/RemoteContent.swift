import SwiftUI

/// Refresh only visible pages. A stale copy is readable, but can never authorize a write.
struct Remote<Value: Sendable, Content: View>: View {
    @Environment(Household.self) private var home
    @State private var loaded: Value?
    @State private var issue: HouseholdError?
    @State private var loadKey: String?
    @State private var attempt = 0

    let key: String
    let loader: @MainActor (Household) async throws -> Value
    let content: (Value) -> Content

    init(
        _ key: String = "", load: @escaping @MainActor (Household) async throws -> Value,
        @ViewBuilder content: @escaping (Value) -> Content
    ) {
        self.key = key
        self.loader = load
        self.content = content
    }

    init(_ type: Value.Type, _ path: String, @ViewBuilder content: @escaping (Value) -> Content)
    where Value: Decodable {
        self.init(path, load: { try await $0.get(path, as: type) }, content: content)
    }

    var body: some View {
        Group {
            if let loaded, loadKey == key {
                content(loaded)
                    .disabled(issue != nil)
                    .refreshable { await home.refresh() }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let issue, home.ready {
                            HStack {
                                IssueLabel(issue: issue)
                                Spacer()
                                Button("Retry") { attempt += 1 }
                            }.padding().background(.regularMaterial)
                        }
                    }
            } else if let failure = issue ?? home.problem {
                ContentUnavailableView {
                    Label("Can’t load this page", systemImage: "arrow.triangle.2.circlepath")
                } description: {
                    Text(failure.localizedDescription)
                } actions: {
                    Button("Try again") {
                        Task {
                            await home.refresh()
                            attempt += 1
                        }
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.task(id: "\(key):\(home.revision):\(attempt):\(home.ready)") {
            if loadKey != key {
                loaded = nil
                issue = nil
            }
            guard home.ready else { return }
            do {
                let value = try await loader(home)
                try Task.checkCancellation()
                loadKey = key
                loaded = value
                issue = nil
            } catch {
                let problem = HouseholdError.safe(error)
                if !Task.isCancelled && problem != .cancelled { issue = problem }
            }
        }
    }
}

@MainActor @Observable
final class CommandState {
    private(set) var busy = false
    private(set) var failure: HouseholdError?
    private var id = PhotoCommand().requestId

    func reset() {
        guard !busy else { return }
        failure = nil
        id = PhotoCommand().requestId
    }

    @discardableResult
    func run(
        in home: Household, refresh: Bool = true,
        _ send: @MainActor (String) async throws -> Void
    ) async -> Bool {
        guard !busy else { return false }
        guard home.ready else {
            failure = home.problem ?? .disconnected
            return false
        }
        busy = true
        failure = nil
        defer { busy = false }
        do {
            try await send(id)
            id = PhotoCommand().requestId
            if refresh { home.changed() }
            return true
        } catch {
            let issue = HouseholdError.safe(error)
            if issue != .service && issue != .disconnected && issue != .cancelled && issue != .busy {
                resetAfterRejection()
            }
            failure = issue
            return false
        }
    }

    private func resetAfterRejection() { id = PhotoCommand().requestId }
}

struct CommandButton: View {
    @Environment(Household.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State private var command = CommandState()
    @State private var confirming = false
    let label: String
    var icon: String?
    var prominent: Bool
    let destructive: Bool
    let closes: Bool
    let confirmation: String?
    let refresh: Bool
    let send: @MainActor (String) async throws -> Void

    init(
        _ label: String, icon: String? = nil, prominent: Bool = false, destructive: Bool = false,
        closes: Bool = false, confirm: String? = nil, refresh: Bool = true,
        action: @escaping @MainActor (String) async throws -> Void
    ) {
        self.label = label
        self.icon = icon
        self.prominent = prominent
        self.destructive = destructive
        self.closes = closes
        self.confirmation = confirm
        self.refresh = refresh
        self.send = action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if prominent {
                PrimaryAction(label, busy: command.busy, action: start)
            } else {
                Button(role: destructive ? .destructive : nil, action: start) {
                    HStack {
                        if command.busy { ProgressView() }
                        if let icon { Label(label, systemImage: icon) } else { Text(label) }
                    }.frame(minHeight: 34)
                }.buttonStyle(.borderless)
            }
            if let error = command.failure { IssueLabel(issue: error) }
        }
        .disabled(command.busy || !home.ready)
        .confirmationDialog(confirmation ?? label, isPresented: $confirming, titleVisibility: .visible) {
            Button(label, role: destructive ? .destructive : nil, action: execute)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func start() {
        if confirmation != nil || destructive { confirming = true } else { execute() }
    }
    private func execute() {
        Task {
            if await command.run(in: home, refresh: refresh, send), closes { dismiss() }
        }
    }
}

struct Tick: View {
    @Environment(Household.self) private var home
    @State private var command = CommandState()
    let title: String
    let done: Bool
    var locked = false
    let action: @MainActor (String) async throws -> Void
    @State private var showError = false

    var body: some View {
        Button {
            Task { if !(await command.run(in: home, action)) { showError = true } }
        } label: {
            Group {
                if command.busy {
                    ProgressView()
                } else {
                    Image(systemName: locked ? "lock.circle" : done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 27, weight: .medium))
                        .foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
            }.frame(width: 44, height: 44).contentShape(.circle)
        }.buttonStyle(.plain)
            .disabled(locked || !home.ready || command.busy)
            .accessibilityLabel((done ? "Undo " : "Complete ") + title)
            .accessibilityValue(locked ? "Locked" : done ? "Done" : "Open")
            .alert("Couldn’t update", isPresented: $showError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(command.failure?.localizedDescription ?? "Please try again.")
            }
    }
}
