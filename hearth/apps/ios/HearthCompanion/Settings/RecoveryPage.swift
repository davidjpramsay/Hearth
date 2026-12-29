import SwiftUI
import UniformTypeIdentifiers

struct RecoveryPage: View {
    @Environment(Household.self) private var home
    @State private var replace: Wire.PhoneInvitationReveal?
    @State private var card: Wire.PhoneRecoveryCardReveal?

    var body: some View {
        Remote(Wire.PhoneRecoverySummary.self, "/phone-recovery") { policy in
            List {
                Section {
                    Intro(
                        icon: "lock.shield.fill",
                        title: policy.ownerName.map { $0 + " · Owner" } ?? "Owner recovery",
                        caption: policy.hasRecoveryCard ? "Recovery card active" : "No active recovery card")
                }
                if policy.canManage {
                    TrustedPhones(policy: policy).id(policy.adults)
                    Section {
                        CommandButton(
                            policy.hasRecoveryCard ? "Replace recovery card" : "Create recovery card",
                            confirm: "Create a private recovery card? You’ll need to store it safely.",
                            refresh: false
                        ) { id in
                            try await home.confirm()
                            let next = try await home.send(
                                "/phone-recovery/cards", Wire.PhoneCommand(requestId: id),
                                as: Wire.PhoneRecoveryCardReveal.self)
                            guard let link = PhoneLink(next.qrUrl), link.kind == .recovery,
                                link.origin == home.origin
                            else { throw HouseholdError.invalidResponse }
                            card = next
                        }
                    } footer: {
                        Text("A saved card can restore the owner if no trusted phone is available.")
                    }
                } else if policy.canRecoverOwner {
                    Section {
                        CommandButton(
                            "Replace a lost owner phone", destructive: true,
                            confirm: "Start owner recovery? Approve only the new owner’s device.",
                            refresh: false
                        ) { id in
                            try await home.confirm()
                            let invite = try await home.send(
                                "/phone-recovery/invitations", Wire.PhoneCommand(requestId: id),
                                as: Wire.PhoneInvitationReveal.self)
                            guard invite.purpose == "recover-owner" else {
                                throw HouseholdError.invalidResponse
                            }
                            replace = invite
                        }
                    } footer: {
                        Text("The old owner phone loses access when the replacement connects.")
                    }
                } else {
                    Text(
                        "The owner can trust another connected phone or save a recovery card from this page.")
                }
            }
        }.navigationTitle("Owner recovery").navigationBarTitleDisplayMode(.inline)
            .sheet(item: $replace) { invite in
                SheetFrame(title: "Owner recovery", cancel: "Done") { InvitePanel(invitation: invite) }
            }
            .sheet(item: $card) { record in PrivateCard(card: record) }
    }
}

private struct TrustedPhones: View {
    @Environment(Household.self) private var home
    let policy: Wire.PhoneRecoverySummary
    @State private var selected: Set<String>
    private let saved: Set<String>
    init(policy: Wire.PhoneRecoverySummary) {
        self.policy = policy
        saved = Set(policy.adults.flatMap(\.phones).filter(\.trusted).map(\.connectionId))
        _selected = State(initialValue: saved)
    }
    var body: some View {
        Section {
            if policy.adults.flatMap(\.phones).isEmpty { Text("Connect another adult phone first.") }
            ForEach(policy.adults, id: \.memberId) { adult in
                ForEach(adult.phones, id: \.connectionId) { phone in
                    SelectedRow(
                        title: adult.displayName + " · " + phone.phoneName,
                        selected: selected.contains(phone.connectionId)
                    ) {
                        selected.toggle(phone.connectionId)
                    }
                }
            }
            if selected != saved {
                CommandButton(
                    "Save trusted phones",
                    confirm: "Allow the selected phones to help replace a lost owner phone?"
                ) { id in
                    try await home.confirm()
                    try await home.save(
                        "/phone-recovery/policies",
                        Wire.PhoneRecoveryPolicyCommand(
                            requestId: id, trustedConnectionIds: selected.sorted()))
                }.id(selected)
            }
        } header: {
            Text("Trusted phones")
        } footer: {
            Text("Only trust someone who can approve a replacement if you lose your phone.")
        }
    }
}

private struct PrivateCard: View {
    @Environment(Household.self) private var home
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    let card: Wire.PhoneRecoveryCardReveal
    @State private var saved = false
    @State private var exporting = false
    @State private var failed = false

    var body: some View {
        SheetFrame(title: "Recovery card") {
            HomePage {
                Panel {
                    Text(
                        "Anyone with this QR can replace the owner phone. Store it somewhere private away from this device."
                    )
                    PrivateQR(link: card.qrUrl)
                    Button("Save private QR to Files", systemImage: "square.and.arrow.down") {
                        exporting = true
                    }
                    if failed {
                        Quiet("Couldn’t save the card. Try again.", icon: "exclamationmark.triangle")
                    }
                    Toggle("I saved this somewhere other than this phone", isOn: $saved)
                    CommandButton(
                        "Activate saved card", prominent: true, closes: true,
                        confirm: "Activate this recovery card? Any older card will stop working."
                    ) { id in
                        try await home.save(
                            "/phone-recovery/cards/\(card.id)/activations", Wire.PhoneCommand(requestId: id))
                    }.disabled(!saved)
                }
            }
            .fileExporter(
                isPresented: $exporting, document: CardFile(link: card.qrUrl), contentType: .png,
                defaultFilename: "Hearth recovery card"
            ) { result in
                if case .failure = result { failed = true }
            }
            .onChange(of: phase) { _, next in if next == .background { dismiss() } }
        }
    }
}

private struct CardFile: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    private var data: Data?
    @MainActor init(link: String) {
        if let qr = PrivateQR.qr(link) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let size = CGSize(width: 1200, height: 1200)
            data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                context.cgContext.interpolationQuality = .none
                qr.draw(in: CGRect(x: 100, y: 100, width: 1000, height: 1000))
            }
        }
    }
    init(configuration: ReadConfiguration) throws { throw HouseholdError.notAllowed }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard let data else { throw HouseholdError.invalidResponse }
        return FileWrapper(regularFileWithContents: data)
    }
}
