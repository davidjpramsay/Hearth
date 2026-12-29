import PhotosUI
import SwiftUI

struct FamilyPage: View {
    @Environment(Household.self) private var home
    @State private var editing: Wire.Member?
    @State private var adding = false
    @State private var editHome = false

    var body: some View {
        Remote(Wire.PhoneConnections.self, "/phone-connections") { phones in
            List {
                Section("Household") {
                    Button {
                        editHome = true
                    } label: {
                        Intro(
                            icon: "house.fill", title: home.home.name,
                            caption: home.home.timezone.replacingOccurrences(of: "_", with: " "))
                    }.buttonStyle(.plain)
                }
                Section("People") {
                    ForEach(home.members) { member in
                        let owner = phones.connections.contains {
                            $0.memberId == member.id && $0.source == "owner"
                        }
                        Button {
                            editing = member
                        } label: {
                            HStack(spacing: 14) {
                                Avatar(member, size: 46)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(member.displayName).font(.headline)
                                    Text(
                                        owner
                                            ? "Owner"
                                            : member.capabilities.contains("household.admin")
                                                ? "Adult administrator" : member.role.readable
                                    ).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                            }.contentShape(.rect).padding(.vertical, 3)
                        }.buttonStyle(.plain)
                    }
                    AddControl(label: "Add person") { adding = true }
                }
                Section { NavigationLink("Phones & screens", value: Destination.phones) }
            }
            .sheet(item: $editing) { member in
                let owner = phones.connections.contains { $0.memberId == member.id && $0.source == "owner" }
                PersonForm(person: member, protected: owner || member.id == home.actor.id)
            }
            .sheet(isPresented: $adding) { PersonForm(person: nil, protected: false) }
            .sheet(isPresented: $editHome) { HouseholdEditor(name: home.home.name, zone: home.home.timezone) }
        }
    }
}

private struct HouseholdEditor: View {
    @Environment(Household.self) private var home
    @State var name: String
    @State var zone: String
    var body: some View {
        SheetFrame(title: "Household") {
            Form {
                FormText(label: "Household name", text: $name, max: 100)
                ZonePicker(zone: $zone)
                CommandButton(
                    "Save household", prominent: true, closes: true,
                    confirm: zone == home.home.timezone ? nil : "Change the time zone for all schedules?"
                ) { id in
                    try await home.save(
                        "/settings",
                        Wire.UpdateHouseholdRequest(requestId: id, name: name.trimmed, timezone: zone),
                        method: "PATCH")
                    await home.refresh()
                }.disabled(!(1...100).contains(name.trimmed.count)).id([name, zone])
            }
        }
    }
}

private struct PersonForm: View {
    @Environment(Household.self) private var home
    let person: Wire.Member?
    let protected: Bool
    @State private var draft: Wire.UpdateMemberRequest

    init(person: Wire.Member?, protected: Bool) {
        self.person = person
        self.protected = protected
        _draft = State(
            initialValue: .init(
                requestId: "", displayName: person?.displayName ?? "", role: person?.role ?? "child",
                color: person?.color ?? "#2f766d",
                administrator: person?.capabilities.contains("household.admin") == true))
    }
    private var permissionChange: String? {
        if draft.administrator != (person?.capabilities.contains("household.admin") == true) {
            return draft.administrator
                ? "Allow this adult to manage your household and connect phones?"
                : "Remove this adult’s administrator access?"
        }
        return nil
    }
    var body: some View {
        SheetFrame(title: person == nil ? "Add person" : "Edit person") {
            Form {
                Section {
                    FormText(label: "Name", text: $draft.displayName, max: 80)
                    Picker("Role", selection: $draft.role) {
                        Text("Child").tag("child")
                        Text("Adult").tag("adult")
                    }.disabled(protected).onChange(of: draft.role) { _, new in
                        if new == "child" { draft.administrator = false }
                    }
                    if draft.role == "adult" {
                        Toggle("Administrator", isOn: $draft.administrator).disabled(protected)
                    }
                    DisclosureGroup {
                        Swatches(chosen: $draft.color, choices: Swatches.defaults)
                    } label: {
                        HStack {
                            Circle().fill(Color(hearth: draft.color)).frame(width: 18, height: 18)
                            Text("Colour")
                        }
                    }
                } footer: {
                    if protected {
                        Text("Your own administrator role and the owner’s role are protected.")
                    } else if draft.role == "adult" {
                        Text("Administrators can connect phones and change household settings.")
                    }
                }
                CommandButton("Save person", prominent: true, closes: true, confirm: permissionChange) {
                    key in
                    var request = draft
                    request.requestId = key
                    request.displayName = draft.displayName.trimmed
                    try await home.save(
                        "/members" + (person.map { "/" + $0.id } ?? ""), request,
                        method: person == nil ? "POST" : "PATCH")
                    await home.refresh()
                }.disabled(!(1...80).contains(draft.displayName.trimmed.count)).id(draft)
                if let person {
                    ProfilePhoto(person: home.member(person.id) ?? person)
                    if !protected {
                        Section {
                            CommandButton(
                                "Archive person", destructive: true, closes: true,
                                confirm: "Archive \(person.displayName) and end their phone access?"
                            ) { key in
                                try await home.save(
                                    "/members/\(person.id)/archives", Wire.PhoneCommand(requestId: key))
                                await home.refresh()
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct ProfilePhoto: View {
    @Environment(Household.self) private var home
    let person: Wire.Member
    @State private var picked: PhotosPickerItem?
    @State private var preview: UIImage?
    @State private var preparing = false
    @State private var failed = false

    var body: some View {
        Section("Profile photo") {
            HStack(spacing: 16) {
                if let preview {
                    Image(uiImage: preview).resizable().scaledToFill().frame(width: 74, height: 74).clipShape(
                        .circle
                    )
                    .accessibilityLabel("New profile picture")
                } else {
                    Avatar(person, size: 74)
                }
                PhotosPicker(selection: $picked, matching: .images, photoLibrary: .shared()) {
                    Label("Choose picture", systemImage: "photo")
                }.disabled(preparing)
            }
            if preparing { ProgressView() }
            if failed { Quiet("Choose a different picture.", icon: "exclamationmark.circle") }
            if let preview {
                CommandButton(
                    "Save picture", confirm: "Use this as \(person.displayName)’s household picture?"
                ) { id in
                    guard let bytes = preview.jpegData(compressionQuality: 0.85), bytes.count < 1_000_000
                    else { throw HouseholdError.tooLarge }
                    try await home.save(
                        "/members/\(person.id)/avatar",
                        Wire.UpdateMemberAvatarRequest(
                            requestId: id,
                            mimeType: "image/jpeg", dataBase64: bytes.base64EncodedString()), method: "PUT")
                    picked = nil
                    await home.refresh()
                }.id(picked)
            }
            if person.avatarUrl.hasPrefix(home.base + "/members/") {
                CommandButton(
                    "Reset picture", destructive: true, confirm: "Restore the original profile picture?"
                ) { id in
                    try await home.save(
                        "/members/\(person.id)/avatar-resets", Wire.PhoneCommand(requestId: id))
                    picked = nil
                    await home.refresh()
                }
            }
        }
        .task(id: picked) {
            preview = nil
            failed = false
            guard let picked else { return }
            preparing = true
            defer { preparing = false }
            guard let data = try? await picked.loadTransferable(type: Data.self),
                let image = await HomeImages.sample(data, size: 1152)
            else {
                failed = true
                return
            }
            guard !Task.isCancelled else { return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let size = CGSize(width: 512, height: 512)
            let scale = 512 / min(image.size.width, image.size.height)
            let width = image.size.width * scale
            let height = image.size.height * scale
            preview = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(
                    in: CGRect(x: (512 - width) / 2, y: (512 - height) / 2, width: width, height: height))
            }
        }
    }
}
