import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

struct DevicesPage: View {
    @Environment(Household.self) private var home
    @State private var add = false
    @State private var screen = false
    var body: some View {
        Remote(Wire.PhoneConnections.self, "/phone-connections") { info in
            List {
                Section("Adult phones") {
                    Button("Add phone", systemImage: "plus.circle") { add = true }
                    ForEach(info.connections) { phone in
                        let owner = phone.source == "owner"
                        VStack(alignment: .leading, spacing: 6) {
                            Intro(
                                icon: owner ? "person.badge.shield.checkmark.fill" : "iphone",
                                title: phone.phoneName + (phone.current ? " · This phone" : ""),
                                caption: phone.adultName + (owner ? " · Owner" : " · Administrator"),
                                tint: owner ? .pine : .lake)
                            if !owner && !phone.current {
                                DisclosureGroup("Details") {
                                    LabeledContent("Last used", value: home.clock.stamp(phone.lastSeenAt))
                                    CommandButton(
                                        "Disconnect phone", destructive: true,
                                        confirm: "Disconnect \(phone.phoneName) for \(phone.adultName)?"
                                    ) { id in
                                        try await home.save(
                                            "/phone-connections/\(phone.id)/revocations",
                                            Wire.PhoneCommand(requestId: id))
                                    }
                                }.font(.callout)
                            }
                        }.padding(.vertical, 2)
                    }
                }
                Section {
                    Button("Connect a screen", systemImage: "tv.badge.wifi") { screen = true }
                    ForEach(home.context.admin.pairedDevices.filter { $0.status == "connected" }) { device in
                        DisclosureGroup {
                            LabeledContent("Last seen", value: home.clock.stamp(device.lastSeenAt))
                            CommandButton(
                                "Disconnect screen", destructive: true,
                                confirm:
                                    "Disconnect \(device.name)? The screen will need a new code to reconnect."
                            ) { key in
                                try await home.save(
                                    "/paired-devices/\(device.id)/revocations",
                                    Wire.PhoneCommand(requestId: key))
                                await home.refresh()
                            }
                        } label: {
                            Intro(icon: "tv", title: device.name, caption: "Shared screen", tint: .heather)
                        }
                    }
                } header: {
                    Text("Screens")
                } footer: {
                    Text(
                        "Screens can show your household and tick off shared tasks. Only connected adult phones can manage settings."
                    )
                }
                Section {
                    NavigationLink("Owner recovery") { RecoveryPage() }
                }
            }
            .sheet(isPresented: $add) { AddPhone(adults: info.adults) }
            .sheet(isPresented: $screen) { AddScreen() }
        }
    }
}

private struct AddScreen: View {
    @Environment(Household.self) private var home
    @State private var code = ""
    var body: some View {
        SheetFrame(title: "Connect a screen") {
            Form {
                Section {
                    TextField("Six letters", text: $code).keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .onChange(of: code) { _, text in code = text.normalisedCode }
                } footer: {
                    Text("Use the six letters shown by Hearth on your TV or shared screen.")
                }
                CommandButton(
                    "Approve screen", prominent: true, closes: true,
                    confirm: "Give this screen access to \(home.home.name)?"
                ) { id in
                    try await home.save(
                        "/pairing-approvals", Wire.ApprovePairingRequest(requestId: id, code: code))
                    await home.refresh()
                }.id(code).disabled(!code.isInvitationCode)
            }
        }
    }
}

private struct AddPhone: View {
    @Environment(Household.self) private var home
    let adults: [Wire.PhoneConnectionsAdultsItem]
    @State private var selected = ""
    @State private var invitation: Wire.PhoneInvitationReveal?
    var body: some View {
        SheetFrame(title: "Add phone", cancel: "Done") {
            if let invitation {
                InvitePanel(invitation: invitation)
            } else {
                Form {
                    Section("Who will use this phone?") {
                        ForEach(adults) { adult in
                            SelectedRow(title: adult.displayName, selected: selected == adult.id) {
                                selected = adult.id
                            }
                        }
                    }
                    Section {
                        CommandButton("Show connection QR", prominent: true, refresh: false) { id in
                            let invite = try await home.send(
                                "/phone-invitations",
                                Wire.PhoneInvitationCreate(memberId: selected, requestId: id),
                                as: Wire.PhoneInvitationReveal.self)
                            guard invite.purpose != "recover-owner" else {
                                throw HouseholdError.invalidResponse
                            }
                            invitation = invite
                        }.disabled(selected.isEmpty).id(selected)
                    } footer: {
                        Text(
                            "Only adult administrators are listed. You’ll approve the phone after it scans the QR."
                        )
                    }
                }
            }
        }
    }
}

struct InvitePanel: View {
    @Environment(Household.self) private var home
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    let invitation: Wire.PhoneInvitationReveal
    @State private var update: Wire.PhoneInvitationState?
    @State private var failure: HouseholdError?
    private var path: String { "/phone-invitations/" + invitation.id }
    private var state: String { update?.state ?? invitation.state }

    var body: some View {
        HomePage {
            if let failure { IssueLabel(issue: failure) }
            Panel {
                Heading(
                    invitation.adultName,
                    invitation.purpose == "recover-owner" ? "Owner recovery" : "Adult phone")
                switch state {
                case "waiting":
                    Text("Open Hearth on the other phone and scan this QR or enter these six letters.")
                    if let link = PhoneLink(invitation.qrUrl), link.kind == .invitation,
                        link.origin == home.origin
                    {
                        PrivateQR(link: invitation.qrUrl)
                    }
                    if let code = invitation.code, code.isInvitationCode {
                        Text(code).font(.largeTitle.monospaced().bold()).tracking(4).frame(
                            maxWidth: .infinity
                        )
                        .accessibilityLabel(code.map(String.init).joined(separator: " ")).privacySensitive()
                    }
                    Text("Expires at " + home.clock.time(invitation.expiresAt)).font(.caption)
                        .foregroundStyle(.secondary)
                case "scanned":
                    let name = update?.phoneName ?? "New phone"
                    Text("Check that **\(name)** is the device you expect.")
                    CommandButton(
                        "Approve \(name)", prominent: true,
                        confirm: invitation.purpose == "recover-owner"
                            ? "Allow this phone to replace the owner?"
                            : "Connect this phone for \(invitation.adultName)?",
                        refresh: false
                    ) { id in
                        update = try await home.send(
                            path + "/approvals", Wire.PhoneCommand(requestId: id),
                            as: Wire.PhoneInvitationState.self)
                    }
                case "approved": ProgressView("Waiting for the other phone…")
                case "connected":
                    Label("Phone connected", systemImage: "checkmark.circle.fill").foregroundStyle(.tint)
                default: Quiet("This invitation has ended.", icon: "clock")
                }
                if ["waiting", "scanned", "approved"].contains(state) {
                    CommandButton(
                        "Cancel invitation", destructive: true, closes: true,
                        confirm: "Cancel this invitation?"
                    ) { id in
                        try await home.save(path + "/cancellations", Wire.PhoneCommand(requestId: id))
                    }
                }
            }
        }.task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled, ["waiting", "scanned", "approved"].contains(state) {
                do {
                    let info: Wire.PhoneInvitationState = try await home.get(path)
                    guard !Task.isCancelled, info.id == invitation.id else { return }
                    update = info
                    failure = nil
                    if info.state == "connected" {
                        await home.refresh()
                        break
                    }
                } catch {
                    if !Task.isCancelled { failure = HouseholdError.safe(error) }
                }
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
            }
        }
    }
}

struct PrivateQR: View {
    let link: String
    var body: some View {
        Group {
            if let image = Self.qr(link) {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                    .padding(20).background(.white, in: .rect(cornerRadius: 16)).frame(maxWidth: 310)
                    .accessibilityLabel("Private connection QR")
            } else {
                Quiet("Couldn’t display this QR.", icon: "exclamationmark.triangle")
            }
        }.frame(maxWidth: .infinity).privacySensitive()
    }

    static func qr(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
            let raw = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: raw)
    }
}
